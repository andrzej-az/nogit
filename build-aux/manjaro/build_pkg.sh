#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "Usage: $0 <build-root> <pkgbuild-path>" >&2
  exit 1
fi

BUILD_ROOT="$1"
PKGBUILD_SRC="$2"
PKG_WORK_DIR="$BUILD_ROOT/manjaro-pkg"

mkdir -p "$PKG_WORK_DIR/makepkg-build"
cp "$PKGBUILD_SRC" "$PKG_WORK_DIR/PKGBUILD"

cd "$PKG_WORK_DIR"
export PKGDEST="$PKG_WORK_DIR"
export BUILDDIR="$PKG_WORK_DIR/makepkg-build"

makepkg -f --clean --noconfirm

echo
echo "Manjaro package built in: $PKG_WORK_DIR"
ls -lh "$PKG_WORK_DIR"/*.pkg.tar.* 2>/dev/null || true
