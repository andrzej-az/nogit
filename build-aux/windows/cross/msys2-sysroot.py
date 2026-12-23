#!/usr/bin/env python3
"""Unpack MSYS2 packages and their dependencies into a sysroot, on any Linux machine.

  msys2-sysroot.py <sysroot> <package> [<package> ...]

Packages are names without the environment prefix (gtk4, libgee, ...). The sysroot ends up
like an MSYS2 install: <sysroot>/ucrt64/{bin,include,lib,share}. Each package is checked
against the SHA-256 in the repository database, which is fetched over HTTPS. Packages already
unpacked at the same version are skipped, so rerunning only adds what is missing.

Needs only python3, and tar with zstd support.
"""

import hashlib
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import urllib.request

ENV = os.environ.get("MSYS2_ENV", "ucrt64")
PREFIX = {"ucrt64": "mingw-w64-ucrt-x86_64-", "clang64": "mingw-w64-clang-x86_64-",
          "mingw64": "mingw-w64-x86_64-"}[ENV]
MIRROR = os.environ.get("MSYS2_MIRROR", "https://mirror.msys2.org/mingw").rstrip("/") + "/" + ENV

# Never needed to build against the libraries or to run the app: interpreters and tools that
# MSYS2 packages pull in for their own scripts.
SKIP = {PREFIX + n for n in ("python", "python-packaging", "python-gobject", "python-cairo",
                             "perl", "tcl", "tk", "ncurses", "readline", "sqlite3", "gdb",
                             "gdbm", "mpdecimal", "tzdata", "libffi-docs")}


def fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "nogit-cross-sysroot"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        return resp.read()


def read_db(tmp: pathlib.Path) -> dict:
    db_file = tmp / f"{ENV}.db"
    db_file.write_bytes(fetch(f"{MIRROR}/{ENV}.db"))
    db_dir = tmp / "db"
    db_dir.mkdir()
    subprocess.run(["tar", "-xf", str(db_file), "-C", str(db_dir)], check=True)
    packages, provides = {}, {}
    for desc in db_dir.glob("*/desc"):
        fields, key = {}, None
        for line in desc.read_text(encoding="utf-8").splitlines():
            if line.startswith("%") and line.endswith("%"):
                key = line.strip("%")
                fields[key] = []
            elif line and key:
                fields[key].append(line)
        name = fields["NAME"][0]
        packages[name] = fields
        for p in fields.get("PROVIDES", []):
            provides.setdefault(re.split(r"[<>=]", p)[0], name)
    return packages, provides


def resolve(wanted, packages, provides):
    order, seen = [], set()
    stack = list(wanted)
    while stack:
        dep = re.split(r"[<>=]", stack.pop())[0]
        name = dep if dep in packages else provides.get(dep)
        if name is None:
            if dep.startswith(PREFIX):
                sys.exit(f"msys2-sysroot: no package provides {dep}")
            continue  # an MSYS (non-mingw) runtime dependency such as `sh`: not for Windows
        if name in seen or name in SKIP:
            continue
        seen.add(name)
        order.append(name)
        stack.extend(packages[name].get("DEPENDS", []))
    return sorted(order)


def main() -> None:
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sysroot = pathlib.Path(sys.argv[1]).resolve()
    sysroot.mkdir(parents=True, exist_ok=True)
    stamps = sysroot / ".msys2-packages"
    stamps.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp_name:
        tmp = pathlib.Path(tmp_name)
        packages, provides = read_db(tmp)
        names = resolve([PREFIX + p for p in sys.argv[2:]], packages, provides)
        print(f"msys2-sysroot: {len(names)} packages for {', '.join(sys.argv[2:])}")
        for name in names:
            fields = packages[name]
            version = fields["VERSION"][0]
            stamp = stamps / name
            if stamp.is_file() and stamp.read_text() == version:
                continue
            filename = fields["FILENAME"][0]
            data = fetch(f"{MIRROR}/{filename}")
            digest = hashlib.sha256(data).hexdigest()
            if digest != fields["SHA256SUM"][0]:
                sys.exit(f"msys2-sysroot: checksum mismatch for {filename}")
            pkg = tmp / filename
            pkg.write_bytes(data)
            subprocess.run(["tar", "-xf", str(pkg), "-C", str(sysroot),
                            "--exclude=.BUILDINFO", "--exclude=.PKGINFO", "--exclude=.MTREE",
                            "--exclude=.INSTALL"], check=True)
            pkg.unlink()
            stamp.write_text(version)
            print(f"  {name} {version}")


if __name__ == "__main__":
    main()
