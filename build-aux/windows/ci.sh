#!/usr/bin/env bash
# NoGit Windows CI: build with fatal warnings, run the test suites, then bundle the app, check
# the bundle and, when Inno Setup is installed, build the installer. The Windows counterpart
# of ./ci.sh.
#
# Run in an MSYS2 UCRT64 shell, with Git for Windows (or MSYS2's git) on PATH:
#   build-aux/windows/ci.sh [--quick] [--no-installer]
#   --quick         run only the unit and git suites (skip integration and ui)
#   --no-installer  stop after checking the bundle
#
# MSYS2 packages (pacman -S --needed):
#   mingw-w64-ucrt-x86_64-{toolchain,meson,ninja,vala,pkgconf,gtk4,libgee,json-glib,gettext,
#   libxml2,librsvg,adwaita-icon-theme,python} git
# Installer: Inno Setup 6 (iscc.exe on PATH, or in its default folder).
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD="${SRC}/build-win-ci"
BUNDLE_BUILD="${SRC}/build-win"
BUNDLE="${BUNDLE_BUILD}/bundle"
: "${MINGW_PREFIX:?run this in an MSYS2 UCRT64 shell}"

quick=0
installer=1
for arg in "$@"; do
  case "$arg" in
    --quick) quick=1 ;;
    --no-installer) installer=0 ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "ci.sh: unknown argument '$arg'" >&2; exit 2 ;;
  esac
done

step() { printf '\n==> %s\n' "$*"; }

step "Configure (${BUILD})"
setup_args=(-Dfatal_vala_warnings=true --buildtype=debug)
meson setup --wipe "${BUILD}" "${SRC}" "${setup_args[@]}" 2>/dev/null \
  || meson setup "${BUILD}" "${SRC}" "${setup_args[@]}"

step "Build"
meson compile -C "${BUILD}"

step "Test"
suites=(--suite unit --suite git)
if [[ "$quick" == 0 ]]; then
  suites+=(--suite integration --suite ui)
fi
G_DEBUG=fatal-warnings meson test -C "${BUILD}" --print-errorlogs "${suites[@]}"

step "CLI smoke (build tree)"
"${BUILD}/src/app/nogit.exe" --version
"${BUILD}/src/app/nogit.exe" --list >/dev/null
echo "nogit --version & --list OK"

step "Bundle"
"${SRC}/build-aux/windows/bundle.sh" "${BUNDLE_BUILD}" "${BUNDLE}"

step "Check bundle layout"
missing=0
for rel in \
  bin/nogit.exe bin/nogit-askpass.exe bin/gdbus.exe \
  bin/libgtk-4-1.dll bin/libglib-2.0-0.dll bin/librsvg-2-2.dll \
  lib/gdk-pixbuf-2.0/2.10.0/loaders.cache \
  share/glib-2.0/schemas/gschemas.compiled \
  share/glib-2.0/schemas/dev.nogit.NoGit.gschema.xml \
  share/icons/Adwaita/index.theme \
  share/icons/hicolor/scalable/apps/dev.nogit.NoGit.svg; do
  if [[ ! -e "${BUNDLE}/${rel}" ]]; then
    echo "missing from bundle: ${rel}" >&2
    missing=1
  fi
done
compgen -G "${BUNDLE}/bin/gspawn-win64-helper*.exe" >/dev/null \
  || { echo "missing from bundle: bin/gspawn-win64-helper*.exe" >&2; missing=1; }
[[ "$missing" == 0 ]] || exit 1
if [[ -d "${BUNDLE}/share/locale/en@pseudo" ]]; then
  echo "test pseudo-locale must not be bundled" >&2
  exit 1
fi

step "CLI smoke (bundle, without MSYS2 on PATH)"
# Proves every DLL the app loads is in the bundle and that it finds its own files from there.
win_path="$(cygpath -u "${SYSTEMROOT:-C:/Windows}")/System32:$(cygpath -u "${SYSTEMROOT:-C:/Windows}")"
env -i PATH="${win_path}" SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" "${BUNDLE}/bin/nogit.exe" --version
env -i PATH="${win_path}" SYSTEMROOT="${SYSTEMROOT:-C:\\Windows}" "${BUNDLE}/bin/nogit.exe" --list >/dev/null
echo "bundled nogit --version & --list OK"

if [[ "$installer" == 1 ]]; then
  step "Installer"
  iscc="$(command -v iscc || true)"
  for candidate in "/c/Program Files (x86)/Inno Setup 6/ISCC.exe" "/c/Program Files/Inno Setup 6/ISCC.exe" \
                   "$(cygpath -u "${LOCALAPPDATA:-C:/}")/Programs/Inno Setup 6/ISCC.exe"; do
    [[ -z "$iscc" && -x "$candidate" ]] && iscc="$candidate"
  done
  if [[ -z "$iscc" ]]; then
    echo "Inno Setup not found: installer skipped (pass --no-installer to silence)" >&2
  else
    version="$(meson introspect --projectinfo "${BUNDLE_BUILD}" | python -c 'import json,sys; print(json.load(sys.stdin)["version"])')"
    # MSYS2 rewrites /X arguments as paths; // keeps them as Inno Setup switches.
    "$iscc" //Q "//DVersion=${version}" "//DBundleDir=$(cygpath -w "${BUNDLE}")" \
      "//DOutputDir=$(cygpath -w "${BUNDLE_BUILD}")" "$(cygpath -w "${SRC}/build-aux/windows/nogit.iss")"
    ls -l "${BUNDLE_BUILD}"/nogit-*-setup.exe
  fi
fi

step "Windows CI passed"
