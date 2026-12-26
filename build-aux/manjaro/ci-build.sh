#!/usr/bin/env bash
# Builds the NoGit Arch/Manjaro package in a fresh archlinux container, as CI does.
#   build-aux/manjaro/ci-build.sh <output-dir>
# Runs as root: installs the build dependencies with pacman, then runs makepkg as an
# unprivileged "builder" user (makepkg refuses root) on a copy of the source tree.
#
# Locally (the source is mounted read-only):
#   docker run --rm -v "$PWD:/src:ro" -v "$PWD/dist:/out" archlinux:latest \
#     /src/build-aux/manjaro/ci-build.sh /out
# On an Arch or Manjaro machine, `meson compile -C build manjaro-pkg` builds it without a container.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <output-dir>" >&2
  exit 2
fi
[[ "$(id -u)" == 0 ]] || { echo "ci-build.sh: run as root in a container" >&2; exit 1; }
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"

VERSION="$(sed -n "s/^[[:space:]]*version: '\([^']*\)',.*/\1/p" "${SRC}/meson.build" | head -n1)"
[[ -n "${VERSION}" ]] || { echo "ci-build.sh: no version in meson.build" >&2; exit 1; }

pacman -Syu --noconfirm --needed base-devel git >/dev/null

id builder >/dev/null 2>&1 || useradd --create-home --shell /bin/bash builder
HOME_B="/home/builder"
WORK="${HOME_B}/nogit-pkg"
rm -rf "${WORK}"
mkdir -p "${WORK}"
"${SRC}/build-aux/source-tarball.sh" "${VERSION}" "${WORK}" >/dev/null
tar -C "${WORK}" -xzf "${WORK}/nogit-${VERSION}.tar.gz"
sed -e "s|@VERSION@|${VERSION}|g" -e "s|@SRC_ROOT@|${WORK}/nogit-${VERSION}|g" \
  "${SRC}/build-aux/manjaro/PKGBUILD.in" > "${WORK}/PKGBUILD"
chown -R builder:builder "${WORK}"

# Install what the PKGBUILD asks for as root, so makepkg needs no sudo.
mapfile -t pkg_deps < <(su builder -c "cd '${WORK}' && source PKGBUILD && printf '%s\n' \"\${depends[@]}\" \"\${makedepends[@]}\"")
pacman -S --noconfirm --needed "${pkg_deps[@]}" >/dev/null

su builder -c "cd '${WORK}' && PKGDEST='${WORK}/out' makepkg --force --noconfirm --nodeps"

shopt -s nullglob
pkgs=("${WORK}"/out/nogit-"${VERSION}"-*.pkg.tar.*)
[[ ${#pkgs[@]} -gt 0 ]] || { echo "ci-build.sh: no package was built" >&2; ls -l "${WORK}/out" >&2; exit 1; }
for pkg in "${pkgs[@]}"; do
  pacman -Qip "${pkg}"
  pacman -Qlp "${pkg}"
  cp -f "${pkg}" "${OUT}/"
  echo "${OUT}/$(basename "${pkg}")"
done
