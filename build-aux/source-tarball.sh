#!/usr/bin/env bash
# Writes a source tarball of the NoGit tree for the Linux packages (rpm, deb):
#   build-aux/source-tarball.sh <version> <output-dir>
# -> <output-dir>/nogit-<version>.tar.gz, unpacking to nogit-<version>/.
#
# In a git checkout it packs the files git tracks plus untracked ones that aren't ignored, as
# they are in the working tree, so build folders, logs and editor files stay out. Without git
# (a tarball, or a checkout made without it) it packs the tree minus the build folders.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <version> <output-dir>" >&2
  exit 2
fi
VERSION="$1"
OUT_DIR="$2"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
TARBALL="${OUT_DIR}/nogit-${VERSION}.tar.gz"
prefix="nogit-${VERSION}"

# CI containers check the tree out as another user than the one running this: allow it.
git_src() { git -C "${SRC}" -c safe.directory='*' "$@"; }

if command -v git >/dev/null 2>&1 && git_src rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  # Tracked files deleted in the working tree are listed too; tar skips them.
  git_src ls-files -z --cached --others --exclude-standard \
    | tar -C "${SRC}" --null -T - --ignore-failed-read --warning=no-failed-read \
          --transform "flags=rh;s,^,${prefix}/," --owner=0 --group=0 --numeric-owner -czf "${TARBALL}"
else
  tar -C "${SRC}" --exclude-vcs --exclude='./build' --exclude='./build-*' \
      --exclude='./.weston-ci.log' --exclude='./render' --exclude='./dist' \
      --transform "flags=rh;s,^\./,${prefix}/," --owner=0 --group=0 --numeric-owner -czf "${TARBALL}" .
fi
echo "${TARBALL}"
