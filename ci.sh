#!/usr/bin/env bash
# NoGit CI: configure, build and run every test suite in a separate build directory.
#
# Usage: ./ci.sh [--headless] [--no-visual] [--no-perf] [--scale] [--git238] [--keep]
#   --headless   run GTK against a private headless Weston compositor
#                (default when neither WAYLAND_DISPLAY nor DISPLAY is set)
#   --no-visual  skip the visual baseline suite (useful on machines whose fonts differ
#                from the ones the baselines were captured with)
#   --no-perf    skip the serial performance-budget suite (meson test --suite perf)
#   --scale      include the slow scale_workflow suite (1M-commit repo, 50k status)
#   --git238     run git suites inside a git 2.38 Docker container if Docker is reachable
#                (prints "skipped (no Docker)" otherwise)
#   --keep       reuse an existing build-ci/ instead of wiping it
#
# The build uses -Dfatal_vala_warnings=true, and tests run with G_DEBUG=fatal-warnings,
# so any Vala warning or GLib/GTK warning/critical fails the run.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="${ROOT}/build-ci"

headless=0
visual=1
perf=1
scale=0
git238=0
keep=0
for arg in "$@"; do
  case "$arg" in
    --headless) headless=1 ;;
    --no-visual) visual=0 ;;
    --no-perf) perf=0 ;;
    --scale) scale=1 ;;
    --git238) git238=1 ;;
    --keep) keep=1 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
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
  for _ in $(seq 1 50); do
    [[ -S "${XDG_RUNTIME_DIR}/${socket}" ]] && break
    sleep 0.1
  done
  [[ -S "${XDG_RUNTIME_DIR}/${socket}" ]] || { echo "ci.sh: weston did not start (see .weston-ci.log)" >&2; exit 1; }
  export WAYLAND_DISPLAY="$socket" GDK_BACKEND=wayland GSK_RENDERER=cairo
  unset DISPLAY
fi

step "Configure (${BUILD})"
setup_args=(-Dfatal_vala_warnings=true --buildtype=debug)
if [[ "$keep" == 1 && -f "${BUILD}/build.ninja" ]]; then
  meson setup --reconfigure "${BUILD}" "${ROOT}" "${setup_args[@]}"
else
  meson setup --wipe "${BUILD}" "${ROOT}" "${setup_args[@]}" 2>/dev/null \
    || meson setup "${BUILD}" "${ROOT}" "${setup_args[@]}"
fi

step "Build"
meson compile -C "${BUILD}"

step "Test"
test_args=(--print-errorlogs --no-suite perf)
if [[ "$visual" == 0 ]]; then
  test_args+=(--no-suite visual)
fi
if [[ "$scale" == 0 ]]; then
  test_args+=(--no-suite scale)
fi
# CI renders in the environment the baselines were captured in, so it is strict: 0.01 % of a
# 1600x900 screen is about 140 pixels, less than any new control. The test's own default (0.2 %)
# stays for local runs on machines whose fonts differ. Override with NOGIT_VISUAL_MAX_DIFF.
export NOGIT_VISUAL_MAX_DIFF="${NOGIT_VISUAL_MAX_DIFF:-0.0001}"
# A failing functional test must not hide the performance budgets, so record the result,
# run the perf suite, and only then stop.
test_rc=0
G_DEBUG=fatal-warnings meson test -C "${BUILD}" "${test_args[@]}" || test_rc=$?

if [[ "$perf" == 1 ]]; then
  step "Performance budgets"
  perf_rc=0
  G_DEBUG=fatal-warnings meson test -C "${BUILD}" --suite perf --num-processes 1 --print-errorlogs || perf_rc=$?
  if [[ "$test_rc" == 0 && "$perf_rc" != 0 ]]; then
    exit "$perf_rc"
  fi
fi
if [[ "$test_rc" != 0 ]]; then
  echo "ci.sh: functional tests failed (meson exit $test_rc)" >&2
  exit "$test_rc"
fi

step "Packaging, i18n, and install-layout verification"
G_DEBUG=fatal-warnings meson test -C "${BUILD}" --print-errorlogs \
  nogit:desktop_validate nogit:metainfo_validate nogit:pot_currency nogit:i18n nogit:install_layout

step "CLI smoke"
"${BUILD}/src/app/nogit" --version
"${BUILD}/src/app/nogit" --list >/dev/null
echo "nogit --version & --list OK"

if [[ "$git238" == 1 ]]; then
  step "Old-git compatibility suite (--git238)"
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    # Distribution images don't ship exactly git 2.38 alongside GTK >= 4.12, so build git
    # 2.38.5 from the kernel.org tarball (checksum-verified) on a supported Debian image and
    # put it first on PATH for the git suite.
    docker run --rm -v "${ROOT}:/src:ro" -w /tmp debian:trixie bash -lc '
      set -euo pipefail
      apt-get update -qq
      apt-get install -y -qq --no-install-recommends build-essential meson valac pkg-config \
        libgtk-4-dev libgtk-4-bin libgee-0.8-dev libjson-glib-dev libsecret-1-dev gettext python3 \
        ca-certificates curl xz-utils libcurl4-openssl-dev zlib1g-dev libexpat1-dev git >/dev/null
      curl -fsSL -o /tmp/git-2.38.5.tar.xz https://www.kernel.org/pub/software/scm/git/git-2.38.5.tar.xz
      echo "f1b3d39684545a1954a3ab6e11972405c8eb2cf16ae069e96d0502d97843aea5  /tmp/git-2.38.5.tar.xz" | sha256sum -c -
      tar -C /tmp -xf /tmp/git-2.38.5.tar.xz
      make -C /tmp/git-2.38.5 -j"$(nproc)" prefix=/opt/git238 NO_TCLTK=1 NO_GETTEXT=1 NO_PERL=1 NO_PYTHON=1 install >/dev/null
      export PATH=/opt/git238/bin:$PATH
      git --version | grep -qx "git version 2.38.5"
      git --version
      meson setup /tmp/b238 /src -Dfatal_vala_warnings=true
      meson test -C /tmp/b238 --suite git --print-errorlogs
    '
  else
    echo "git 2.38 container suite: skipped (no Docker)"
  fi
fi

step "CI passed"
