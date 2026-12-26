#!/usr/bin/env bash
# Builds the NoGit .deb for the Debian or Ubuntu release this runs on.
#   build-aux/debian/build-deb.sh [--deps] <output-dir>
#   --deps  install the build dependencies first (apt, needs root; for a fresh container)
#
# Locally, in a container (the source is mounted read-only):
#   docker run --rm -v "$PWD:/src:ro" -v "$PWD/dist:/out" debian:trixie \
#     /src/build-aux/debian/build-deb.sh --deps /out
#
# The package version is <meson version>-1~<distro><release> (0.9.5-1~deb13, 0.9.5-1~ubuntu24.04),
# so one release can carry a .deb per distribution. The file is copied out as
# nogit_<version>_<distro><release>_<arch>.deb, a name GitHub release assets keep as it is.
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

export DEBIAN_FRONTEND=noninteractive
if [[ "$deps" == 1 ]]; then
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends ca-certificates dpkg-dev git >/dev/null
fi

VERSION="$(sed -n "s/^[[:space:]]*version: '\([^']*\)',.*/\1/p" "${SRC}/meson.build" | head -n1)"
[[ -n "${VERSION}" ]] || { echo "build-deb.sh: no version in meson.build" >&2; exit 1; }
# os-release sets VERSION too: read the fields it's needed for in a subshell.
# shellcheck source=/dev/null
os_field() { (. /etc/os-release && printf '%s' "${!1:-}"); }
os_id="$(os_field ID)"
os_version_id="$(os_field VERSION_ID)"
os_codename="$(os_field VERSION_CODENAME)"
case "${os_id}" in
  debian) dist_tag="deb${os_version_id:-sid}" ;;
  ubuntu) dist_tag="ubuntu${os_version_id}" ;;
  *) dist_tag="${os_id}${os_version_id}" ;;
esac
deb_version="${VERSION}-1~${dist_tag}"

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
"${SRC}/build-aux/source-tarball.sh" "${VERSION}" "${WORK}" >/dev/null
tar -C "${WORK}" -xzf "${WORK}/nogit-${VERSION}.tar.gz"
TREE="${WORK}/nogit-${VERSION}"
cp -r "${SRC}/build-aux/debian/debian" "${TREE}/debian"
cat > "${TREE}/debian/changelog" <<EOF
nogit (${deb_version}) ${os_codename:-unstable}; urgency=medium

  * Release ${VERSION}.

 -- NoGit Contributors <nogit@users.noreply.github.com>  $(date -R)
EOF

if [[ "$deps" == 1 ]]; then
  # apt reads Build-Depends from the unpacked tree's debian/control.
  apt-get build-dep -y -qq --no-install-recommends "${TREE}" >/dev/null
fi

(cd "${TREE}" && dpkg-buildpackage -b -us -uc)

arch="$(dpkg --print-architecture)"
deb="${WORK}/nogit_${deb_version}_${arch}.deb"
[[ -f "${deb}" ]] || { echo "build-deb.sh: ${deb} was not built" >&2; ls "${WORK}" >&2; exit 1; }
dpkg-deb --info "${deb}"
dpkg-deb --contents "${deb}"
target="${OUT}/nogit_${VERSION}_${dist_tag}_${arch}.deb"
cp -f "${deb}" "${target}"
echo "${target}"
