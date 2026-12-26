#!/usr/bin/env bash
# Builds the NoGit .rpm for the Fedora (or RHEL-like) release this runs on.
#   build-aux/rpm/build-rpm.sh [--deps] <output-dir>
#   --deps  install the build dependencies first (dnf, needs root; for a fresh container)
#
# Locally, in a container (the source is mounted read-only):
#   docker run --rm -v "$PWD:/src:ro" -v "$PWD/dist:/out" fedora:latest \
#     /src/build-aux/rpm/build-rpm.sh --deps /out
set -euo pipefail

deps=0
if [[ "${1:-}" == "--deps" ]]; then
  deps=1
  shift
fi
if [[ $# -ne 1 ]]; then
  echo "Usage: $0 [--deps] <output-dir>" >&2
  exit 2
fi
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
SPEC="${SRC}/build-aux/rpm/nogit.spec"

if [[ "$deps" == 1 ]]; then
  dnf -y -q install rpm-build 'dnf-command(builddep)' git-core tar gzip
fi

VERSION="$(sed -n "s/^[[:space:]]*version: '\([^']*\)',.*/\1/p" "${SRC}/meson.build" | head -n1)"
[[ -n "${VERSION}" ]] || { echo "build-rpm.sh: no version in meson.build" >&2; exit 1; }

TOP="$(mktemp -d)"
trap 'rm -rf "${TOP}"' EXIT
mkdir -p "${TOP}"/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
"${SRC}/build-aux/source-tarball.sh" "${VERSION}" "${TOP}/SOURCES" >/dev/null

if [[ "$deps" == 1 ]]; then
  dnf -y -q builddep "${SPEC}"
fi

rpmbuild -bb --define "_topdir ${TOP}" --define "nogit_version ${VERSION}" "${SPEC}"

shopt -s nullglob
rpms=("${TOP}"/RPMS/*/nogit-"${VERSION}"-*.rpm)
[[ ${#rpms[@]} -gt 0 ]] || { echo "build-rpm.sh: no rpm was built" >&2; exit 1; }
for rpm in "${rpms[@]}"; do
  case "${rpm}" in *-debuginfo-*|*-debugsource-*) continue ;; esac
  rpm -qip "${rpm}"
  rpm -qlp "${rpm}"
  rpm -qRp "${rpm}"
  cp -f "${rpm}" "${OUT}/"
  echo "${OUT}/$(basename "${rpm}")"
done
