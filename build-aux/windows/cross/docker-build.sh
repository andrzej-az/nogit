#!/usr/bin/env bash
# Builds the cross-compile image (cached after the first time) and runs it on this source tree.
#
#   build-aux/windows/cross/docker-build.sh [cross-build.sh options]   (default: --installer)
#
# Output: build-win-cross/ in the source tree (src/app/nogit.exe, bundle/,
# nogit-<version>-setup.exe), owned by you.
# Set DOCKER=podman to use Podman instead. Without membership of the docker group, run it with
# sudo: the container still runs as you (SUDO_UID/SUDO_GID), so the output stays yours.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DOCKER="${DOCKER:-docker}"
IMAGE="${NOGIT_CROSS_IMAGE:-nogit-win-cross}"

"${DOCKER}" build -t "${IMAGE}" "${SRC}/build-aux/windows/cross"
args=("$@")
[[ ${#args[@]} -gt 0 ]] || args=(--installer)
owner="${SUDO_UID:-$(id -u)}:${SUDO_GID:-$(id -g)}"
"${DOCKER}" run --rm -u "${owner}" -v "${SRC}:/src" "${IMAGE}" "${args[@]}"
