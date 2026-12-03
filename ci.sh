#!/usr/bin/env bash
# NoGit CI: configure, build and run every test suite in a separate build directory.
#
# Usage: ./ci.sh [--headless] [--no-visual] [--keep]
#   --headless   run GTK against a private headless Weston compositor
#                (default when neither WAYLAND_DISPLAY nor DISPLAY is set)
#   --no-visual  skip the visual baseline suite (useful on machines whose fonts differ
#                from the ones the baselines were captured with)
#   --keep       reuse an existing build-ci/ instead of wiping it
#
# The build uses -Dfatal_vala_warnings=true, and tests run with G_DEBUG=fatal-warnings,
# so any Vala warning or GLib/GTK warning/critical fails the run.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="${ROOT}/build-ci"

headless=0
visual=1
keep=0
for arg in "$@"; do
  case "$arg" in
    --headless) headless=1 ;;
    --no-visual) visual=0 ;;
    --keep) keep=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "ci.sh: unknown argument '$arg'" >&2; exit 2 ;;
  esac
done
if [[ -z "${WAYLAND_DISPLAY:-}" && -z "${DISPLAY:-}" ]]; then
  headless=1
fi

step() { printf '\n==> %s\n' "$*"; }

weston_pid=""
cleanup() {
  if [[ -n "$weston_pid" ]]; then
    kill "$weston_pid" 2>/dev/null || true
    wait "$weston_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT

if [[ "$headless" == 1 ]]; then
  command -v weston >/dev/null || { echo "ci.sh: --headless needs weston" >&2; exit 1; }
  step "Starting headless Weston"
  export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-$(mktemp -d)}"
  socket="nogit-ci-$$"
  # A large virtual output: Weston's default (1024x640) constrains window sizes and breaks
  # the paned-geometry and visual tests.
  weston --backend=headless --width=2560 --height=1440 --socket="$socket" --idle-time=0 >"${ROOT}/.weston-ci.log" 2>&1 &
  weston_pid=$!
  for _ in $(seq 50); do
    [[ -S "${XDG_RUNTIME_DIR}/${socket}" ]] && break
    sleep 0.1
  done
  [[ -S "${XDG_RUNTIME_DIR}/${socket}" ]] || { echo "ci.sh: weston did not start (see .weston-ci.log)" >&2; exit 1; }
  export WAYLAND_DISPLAY="$socket" GDK_BACKEND=wayland GSK_RENDERER=cairo
  unset DISPLAY
fi

step "Configure (${BUILD})"
setup_args=(-Dfatal_vala_warnings=true -Ddemo=true --buildtype=debug)
if [[ "$keep" == 1 && -f "${BUILD}/build.ninja" ]]; then
  meson setup --reconfigure "${BUILD}" "${ROOT}" "${setup_args[@]}"
else
  meson setup --wipe "${BUILD}" "${ROOT}" "${setup_args[@]}" 2>/dev/null \
    || meson setup "${BUILD}" "${ROOT}" "${setup_args[@]}"
fi

step "Build"
meson compile -C "${BUILD}"

step "Test"
test_args=(--print-errorlogs)
if [[ "$visual" == 0 ]]; then
  test_args+=(--no-suite visual)
fi
G_DEBUG=fatal-warnings meson test -C "${BUILD}" "${test_args[@]}"

step "CLI smoke"
"${BUILD}/src/app/nogit" --list >/dev/null
echo "nogit --list OK"

step "CI passed"
