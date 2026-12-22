#!/usr/bin/env python3
"""Import SmartGit repositories and groups into NoGit's repositories.json.

SmartGit keeps its Repositories view in `<smartgit-dir>/<version>/repository-grouping.yml`:
a tree of groups ("folders") and repositories, plus a `recentlyUsed` list.  This script
merges that tree into NoGit's registry (`$NOGIT_CONFIG_DIR` or `$XDG_CONFIG_HOME/nogit`):

* groups are matched by name under the same parent, missing ones are created;
* repositories are deduplicated by canonical path (symlinks resolved, like NoGit does);
  a repository already in NoGit keeps its group unless it has none (or --regroup is given);
* SmartGit's recently-used order becomes `last_opened` of newly imported repositories,
  so NoGit's recent list shows them in the same order (always older than anything
  already opened in NoGit);
* repositories whose directory does not exist are skipped unless --keep-missing is given;
  a `~` in SmartGit paths means the current user's home.

The existing repositories.json is backed up next to it before it is rewritten.
Quit NoGit first: a running instance overwrites the file when it next saves.

Requires PyYAML (python-yaml).
"""

import argparse
import datetime
import json
import os
import shutil
import subprocess
import sys
import tempfile
import uuid

try:
    import yaml
except ImportError:
    sys.exit("PyYAML is required: install python-yaml (pacman) or python3-yaml (apt).")

GROUPING_FILE = "repository-grouping.yml"
DEFAULT_SMARTGIT_DIRS = ("~/.config/smartgit", "~/.smartgit")


def version_key(name):
    return tuple(int(p) if p.isdigit() else 0 for p in name.split("."))


def find_grouping_file(smartgit_dir):
    """Accepts the grouping file itself, a version dir (21.2) or the smartgit config dir."""
    path = os.path.expanduser(smartgit_dir)
    if os.path.isfile(path):
        return path
    direct = os.path.join(path, GROUPING_FILE)
    if os.path.isfile(direct):
        return direct
    if not os.path.isdir(path):
        return None
    candidates = [d for d in os.listdir(path)
                  if os.path.isfile(os.path.join(path, d, GROUPING_FILE))]
    if not candidates:
        return None
    newest = max(candidates, key=version_key)
    return os.path.join(path, newest, GROUPING_FILE)


def nogit_config_dir(override):
    if override:
        return os.path.expanduser(override)
    env = os.environ.get("NOGIT_CONFIG_DIR")
    if env:
        return env
    xdg = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    return os.path.join(xdg, "nogit")


def resolve_repo_path(node):
    """SmartGit stores both `path` (with ~) and `path.absolute`; prefer `path` so the
    import follows the current home directory."""
    raw = node.get("path") or node.get("path.absolute")
    if not raw:
        return None
    return os.path.realpath(os.path.expanduser(str(raw)))


def is_submodule(path):
    """A submodule checkout has a `.git` file pointing into the superproject's modules dir."""
    dotgit = os.path.join(path, ".git")
    if not os.path.isfile(dotgit):
        return False
    try:
        with open(dotgit, encoding="utf-8") as f:
            line = f.readline().strip()
    except OSError:
        return False
    return line.startswith("gitdir:") and "/modules/" in line.replace(os.sep, "/")


def nogit_running():
    try:
        return subprocess.run(["pgrep", "-x", "nogit"], stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL).returncode == 0
    except FileNotFoundError:
        return False


class Importer:
    def __init__(self, registry, args):
        self.registry = registry
        self.args = args
        self.groups = registry.setdefault("groups", [])
        self.repos = registry.setdefault("repositories", [])
        self.by_path = {}
        for repo in self.repos:
            if repo.get("path"):
                self.by_path.setdefault(os.path.realpath(repo["path"]), repo)
        self.new_groups = []
        self.new_repos = []
        self.regrouped = []
        self.skipped_missing = []
        self.unchanged = []

    def find_or_create_group(self, name, parent_id, expanded):
        for g in self.groups:
            if g.get("name") == name and g.get("parent_id") == parent_id:
                return g["id"]
        group = {"id": str(uuid.uuid4()), "name": name}
        if parent_id:
            group["parent_id"] = parent_id
        group["expanded"] = expanded
        self.groups.append(group)
        self.new_groups.append(self.group_label(group))
        return group["id"]

    def group_label(self, group):
        parts = [group["name"]]
        pid = group.get("parent_id")
        seen = set()
        while pid and pid not in seen:
            seen.add(pid)
            parent = next((g for g in self.groups if g["id"] == pid), None)
            if parent is None:
                break
            parts.append(parent["name"])
            pid = parent.get("parent_id")
        return "/".join(reversed(parts))

    def label_for(self, group_id):
        if not group_id:
            return "(top level)"
        group = next((g for g in self.groups if g["id"] == group_id), None)
        return self.group_label(group) if group else "(unknown group)"

    def add_repo(self, node, group_id):
        path = resolve_repo_path(node)
        if path is None:
            return
        if not os.path.isdir(path) and not self.args.keep_missing:
            self.skipped_missing.append(path)
            return
        name = str(node.get("name") or os.path.basename(path))
        existing = self.by_path.get(path)
        if existing is not None:
            if group_id and (self.args.regroup or not existing.get("group_id")) \
                    and existing.get("group_id") != group_id:
                existing["group_id"] = group_id
                self.regrouped.append((path, self.label_for(group_id)))
            else:
                self.unchanged.append(path)
            return
        repo = {"id": str(uuid.uuid4()), "path": path, "name": name}
        if group_id:
            repo["group_id"] = group_id
        if os.path.isdir(path) and is_submodule(path):
            repo["explicit_submodule"] = True
        self.repos.append(repo)
        self.by_path[path] = repo
        self.new_repos.append((path, self.label_for(group_id)))

    def walk(self, nodes, parent_id):
        for node in nodes or []:
            if not isinstance(node, dict):
                continue
            if "children" in node or ("path" not in node and "path.absolute" not in node):
                if not node.get("name"):
                    continue
                gid = self.find_or_create_group(str(node["name"]), parent_id,
                                                bool(node.get("expanded", True)))
                self.walk(node.get("children"), gid)
            else:
                self.add_repo(node, parent_id)

    def apply_recent(self, recently_used, base_time):
        """Gives newly imported repositories a last_opened in SmartGit's recent order."""
        new_paths = {p for p, _ in self.new_repos}
        for index, raw in enumerate(recently_used or []):
            path = os.path.realpath(os.path.expanduser(str(raw)))
            if path not in new_paths:
                continue
            stamp = base_time - datetime.timedelta(minutes=index)
            self.by_path[path]["last_opened"] = stamp.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


def oldest_last_opened(repos):
    stamps = []
    for repo in repos:
        value = repo.get("last_opened")
        if not value:
            continue
        try:
            stamps.append(datetime.datetime.fromisoformat(value.replace("Z", "+00:00")))
        except ValueError:
            pass
    return min(stamps) if stamps else None


def write_atomic(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".repositories.", suffix=".json",
                               dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def main():
    parser = argparse.ArgumentParser(
        description="Import SmartGit repositories and groups into NoGit.")
    parser.add_argument("smartgit", nargs="?",
                        help="SmartGit config dir (e.g. /mnt/old/home/me/.config/smartgit), "
                             "a version dir inside it, or repository-grouping.yml itself "
                             "(default: ~/.config/smartgit)")
    parser.add_argument("--config-dir",
                        help="NoGit config dir (default: $NOGIT_CONFIG_DIR or "
                             "$XDG_CONFIG_HOME/nogit)")
    parser.add_argument("-n", "--dry-run", action="store_true",
                        help="show what would be imported without writing anything")
    parser.add_argument("--keep-missing", action="store_true",
                        help="also import repositories whose directory does not exist")
    parser.add_argument("--regroup", action="store_true",
                        help="move repositories already in NoGit into SmartGit's group")
    parser.add_argument("--force", action="store_true",
                        help="write even when NoGit appears to be running")
    args = parser.parse_args()

    sources = [args.smartgit] if args.smartgit else list(DEFAULT_SMARTGIT_DIRS)
    grouping = None
    for src in sources:
        grouping = find_grouping_file(src)
        if grouping:
            break
    if not grouping:
        sys.exit(f"No {GROUPING_FILE} found in: {', '.join(sources)}")

    with open(grouping, encoding="utf-8") as f:
        smartgit = yaml.safe_load(f) or {}

    target = os.path.join(nogit_config_dir(args.config_dir), "repositories.json")
    if os.path.exists(target):
        with open(target, encoding="utf-8") as f:
            try:
                registry = json.load(f)
            except json.JSONDecodeError as e:
                sys.exit(f"{target} is not valid JSON ({e}); fix or move it first.")
        if not isinstance(registry, dict):
            sys.exit(f"{target}: unexpected JSON root; fix or move it first.")
    else:
        registry = {}
    registry.setdefault("version", 1)

    importer = Importer(registry, args)
    importer.walk(smartgit.get("structure"), None)

    now = datetime.datetime.now(datetime.timezone.utc)
    oldest = oldest_last_opened(r for r in importer.repos
                                if r["path"] not in {p for p, _ in importer.new_repos})
    base = min(now, oldest) - datetime.timedelta(minutes=1) if oldest else now
    importer.apply_recent(smartgit.get("recentlyUsed"), base)

    print(f"Source: {grouping}")
    print(f"Target: {target}")
    for label in importer.new_groups:
        print(f"  + group  {label}")
    for path, label in importer.new_repos:
        print(f"  + repo   {path}  [{label}]")
    for path, label in importer.regrouped:
        print(f"  ~ moved  {path}  -> [{label}]")
    for path in importer.skipped_missing:
        print(f"  - missing, skipped  {path}")
    print(f"{len(importer.new_groups)} groups and {len(importer.new_repos)} repositories added, "
          f"{len(importer.regrouped)} moved, {len(importer.unchanged)} already present, "
          f"{len(importer.skipped_missing)} missing.")

    changed = importer.new_groups or importer.new_repos or importer.regrouped
    if args.dry_run:
        print("Dry run: nothing written.")
        return
    if not changed:
        print("Nothing to import.")
        return
    if nogit_running() and not args.force:
        sys.exit("NoGit is running and would overwrite the import when it saves. "
                 "Quit it and run again (or pass --force).")

    if os.path.exists(target):
        backup = f"{target}.{now.strftime('%Y%m%d-%H%M%S')}.bak"
        shutil.copy2(target, backup)
        print(f"Backup: {backup}")
    write_atomic(target, registry)
    print("Done.")


if __name__ == "__main__":
    main()
