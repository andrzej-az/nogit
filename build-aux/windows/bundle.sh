#!/usr/bin/env bash
# Builds NoGit and lays it out as a self-contained Windows folder, ready for the installer.
#
# Run in an MSYS2 UCRT64 (or MINGW64 / CLANG64) shell from anywhere:
#   build-aux/windows/bundle.sh [build-dir] [bundle-dir]
# Defaults: build-win/ and build-win/bundle/ under the source tree.
#
# Cross builds on Linux (build-aux/windows/cross/cross-build.sh --bundle) set
# NOGIT_CROSS_SYSROOT to the MSYS2 prefix in their sysroot (<sysroot>/ucrt64) and pass a build
# folder they already configured with their cross file.
#
# Layout (relocatable; NoGit finds its files from bin\nogit.exe, see InstallPaths):
#   bin\        nogit.exe, nogit-askpass.exe, gdbus.exe, gspawn helpers, every DLL they need
#   lib\gdk-pixbuf-2.0\  image loaders (SVG icons need the librsvg one) + loaders.cache
#   share\glib-2.0\schemas\  NoGit's and GTK's compiled GSettings schemas
#   share\icons\  Adwaita and hicolor icon themes
#   share\locale\ NoGit's catalogs (+ GTK/GLib ones for the languages NoGit ships)
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD="${1:-${SRC}/build-win}"
OUT="${2:-${BUILD}/bundle}"
CROSS_PREFIX="${NOGIT_CROSS_SYSROOT:-}"
if [[ -n "${CROSS_PREFIX}" ]]; then
  MINGW_PREFIX="${CROSS_PREFIX}"
  OBJDUMP="${OBJDUMP:-llvm-objdump}"
  STRIP="${STRIP:-llvm-strip}"
else
  : "${MINGW_PREFIX:?run this in an MSYS2 UCRT64, MINGW64 or CLANG64 shell}"
  OBJDUMP="${OBJDUMP:-objdump}"
  STRIP="${STRIP:-strip}"
fi

step() { printf '\n== %s\n' "$*"; }

step "Configure and build (release; the install is relocatable)"
rm -rf "${OUT}"
mkdir -p "${OUT}"
OUT="$(cd "${OUT}" && pwd)"
if [[ -n "${CROSS_PREFIX}" ]]; then
  [[ -f "${BUILD}/build.ninja" ]] || { echo "bundle.sh: ${BUILD} is not a configured cross build" >&2; exit 1; }
  # The cross build uses prefix /, so DESTDIR is the bundle folder itself.
  meson configure "${BUILD}" --buildtype=release
  meson compile -C "${BUILD}"
  meson install -C "${BUILD}" --skip-subprojects --destdir "${OUT}"
else
  if [[ ! -f "${BUILD}/build.ninja" ]]; then
    meson setup "${BUILD}" "${SRC}" --buildtype=release -Dtests=false --prefix="$(cygpath -m "${OUT}")"
  else
    meson configure "${BUILD}" --buildtype=release -Dtests=false --prefix="$(cygpath -m "${OUT}")"
  fi
  meson compile -C "${BUILD}"
  meson install -C "${BUILD}" --skip-subprojects
fi

step "GLib/GTK runtime pieces"
# gspawn helpers: GLib starts every child process (git, agents) through them.
cp -f "${MINGW_PREFIX}"/bin/gspawn-win*-helper*.exe "${OUT}/bin/"
# gdbus.exe runs the session bus GApplication uses for single-instance activation.
cp -f "${MINGW_PREFIX}/bin/gdbus.exe" "${OUT}/bin/"

# Image loaders: GTK draws the SVG icons through gdk-pixbuf + librsvg. MSYS2 builds gdk-pixbuf
# relocatable, so its loaders.cache names the loaders relative to the install root and works
# copied as it is (MSYS2 shell only; see below for cross builds).
mkdir -p "${OUT}/lib"
cp -rf "${MINGW_PREFIX}/lib/gdk-pixbuf-2.0" "${OUT}/lib/"
rm -f "${OUT}"/lib/gdk-pixbuf-2.0/2.10.0/loaders/*.a
if [[ -n "${CROSS_PREFIX}" ]]; then
  # MSYS2 writes loaders.cache when the package is installed, so a sysroot has none, and the
  # loaders can't be queried without running Windows code. Write the one entry GTK needs, for
  # librsvg's SVG loader (what gdk-pixbuf-query-loaders reports for it on any platform), with
  # the module path relative to the install root, which works because gdk-pixbuf is
  # relocatable there (build_module_path () in gdk-pixbuf-io.c). GTK 4 loads PNG, JPEG and
  # TIFF itself, so the other loaders are left out.
  loaders_dir="${OUT}/lib/gdk-pixbuf-2.0/2.10.0/loaders"
  [[ -f "${loaders_dir}/pixbufloader_svg.dll" ]] || {
    echo "bundle.sh: pixbufloader_svg.dll missing; is librsvg in the sysroot?" >&2
    exit 1
  }
  find "${loaders_dir}" -type f ! -name pixbufloader_svg.dll -delete
  cat > "${OUT}/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache" <<'CACHE'
# GdkPixbuf Image Loader Modules file
# Written by build-aux/windows/bundle.sh (cross build)
#
"lib/gdk-pixbuf-2.0/2.10.0/loaders/pixbufloader_svg.dll"
"svg" 6 "gdk-pixbuf" "Scalable Vector Graphics" "LGPL"
"image/svg+xml" "image/svg" "image/svg-xml" "image/vnd.adobe.svg+xml" "text/xml-svg" "image/svg+xml-compressed" ""
"svg" "svgz" "svg.gz" ""
" <svg" "*    " 100
" <!DOCTYPE svg" "*             " 100

CACHE
fi

# GSettings: GTK's own schemas next to NoGit's (meson installed that one), compiled together.
SCHEMAS="${OUT}/share/glib-2.0/schemas"
mkdir -p "${SCHEMAS}"
cp -f "${MINGW_PREFIX}"/share/glib-2.0/schemas/org.gtk.gtk4.*.gschema.xml "${SCHEMAS}/"
glib-compile-schemas "${SCHEMAS}"

# Icon themes: Adwaita (GTK's symbolic icons) and the hicolor fallback index.
mkdir -p "${OUT}/share/icons"
cp -rf "${MINGW_PREFIX}/share/icons/Adwaita" "${OUT}/share/icons/"
mkdir -p "${OUT}/share/icons/hicolor"
cp -f "${MINGW_PREFIX}/share/icons/hicolor/index.theme" "${OUT}/share/icons/hicolor/"
for theme in Adwaita hicolor; do
  gtk4-update-icon-cache -q -t -f "${OUT}/share/icons/${theme}" || true
done

# GTK/GLib translations for the languages NoGit ships (po/LINGUAS).
# (grep finds nothing, and fails, while LINGUAS lists no language yet.)
{ grep -v '^[[:space:]]*#' "${SRC}/po/LINGUAS" || true; } | tr -s ' \n' '\n' | while read -r lang; do
  [[ -z "${lang}" ]] && continue
  for domain in gtk40 glib20; do
    mo="${MINGW_PREFIX}/share/locale/${lang}/LC_MESSAGES/${domain}.mo"
    if [[ -f "${mo}" ]]; then
      mkdir -p "${OUT}/share/locale/${lang}/LC_MESSAGES"
      cp -f "${mo}" "${OUT}/share/locale/${lang}/LC_MESSAGES/"
    fi
  done
done

step "DLL dependencies"
# Read each binary's import table and copy the DLLs it names from the MSYS2 prefix, then do the
# same for those, until nothing new turns up. Windows' own DLLs aren't in the prefix and stay
# out. objdump works the same in MSYS2 and on Linux, unlike ldd.
declare -A prefix_dlls=() copied=()
while IFS= read -r -d '' dll; do
  name="$(basename "${dll}")"
  prefix_dlls["${name,,}"]="${dll}"
done < <(find "${MINGW_PREFIX}/bin" -maxdepth 1 -iname '*.dll' -print0)
queue=()
while IFS= read -r -d '' f; do
  queue+=("${f}")
done < <(find "${OUT}" -type f \( -iname '*.exe' -o -iname '*.dll' \) -print0)
while [[ ${#queue[@]} -gt 0 ]]; do
  f="${queue[0]}"
  queue=("${queue[@]:1}")
  while IFS= read -r dep; do
    key="${dep,,}"
    [[ -n "${key}" && -n "${prefix_dlls[${key}]:-}" && -z "${copied[${key}]:-}" ]] || continue
    copied["${key}"]=1
    cp -f "${prefix_dlls[${key}]}" "${OUT}/bin/"
    queue+=("${OUT}/bin/$(basename "${prefix_dlls[${key}]}")")
  done < <("${OBJDUMP}" -p "${f}" 2>/dev/null | sed -n 's/^[[:space:]]*DLL Name: *//p' | tr -d '\r')
done
echo "${#copied[@]} DLLs from ${MINGW_PREFIX}/bin"

step "Trim"
rm -rf "${OUT}/include" "${OUT}/lib/pkgconfig" "${OUT}/share/vala" "${OUT}/share/gir-1.0"
find "${OUT}/bin" -type f \( -iname '*.exe' -o -iname '*.dll' \) -exec "${STRIP}" --strip-unneeded {} + 2>/dev/null || true

step "Bundle ready"
echo "${OUT}"
du -sh "${OUT}" 2>/dev/null || true
