#!/usr/bin/env bash
# Cuts a NoGit release (docs/release-checklist.md, sections 1, 2 and 5):
#
#   build-aux/release.sh <version> (--notes "<text>" | --notes-file <file>) [options]
#
#   <version>           X.Y.Z (a leading v is accepted); the tag is v<version>
#   --notes "<text>"    release notes for the metainfo <release> entry (plain text; one
#                       paragraph per line)
#   --notes-file <file> the same, read from a file
#   --date YYYY-MM-DD   release date (default: today)
#   --full-ci           run ./ci.sh --headless --scale --git238 (default: ./ci.sh --headless)
#   --no-ci             skip CI (the release commit is still checked to build)
#   --sign              sign the tag (default: signed when git has user.signingkey)
#   --push              push main and the tag after asking; pushing the tag starts the
#                       Packages workflow, which builds the packages and the GitHub release
#   --dry-run           show what would change and stop before writing anything
#
# Steps: check the tree (on main, clean, up to date with origin, tag unused, version newer),
# bump meson.build, README.md and the metainfo releases, refresh po/nogit.pot, run CI, check
# `nogit --version`, commit "release v<version>" and create the annotated tag "NoGit <version>".
# Nothing leaves the machine without --push and a yes at the prompt.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MESON_BUILD="${ROOT}/meson.build"
README="${ROOT}/README.md"
METAINFO="${ROOT}/data/dev.nogit.NoGit.metainfo.xml.in"
POT="${ROOT}/po/nogit.pot"
BRANCH="main"
REMOTE="origin"

usage() { sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "release.sh: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
g() { git -C "${ROOT}" "$@"; }
# Runs a command quietly; shows its output only when it fails.
quiet() {
  local log
  log="$(mktemp)"
  if ! "$@" >"${log}" 2>&1; then
    cat "${log}" >&2
    rm -f "${log}"
    die "failed: $*"
  fi
  rm -f "${log}"
}

version=""
notes=""
notes_file=""
release_date="$(date +%F)"
ci_mode="normal"
sign=""
push=0
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --notes) [[ $# -ge 2 ]] || die "--notes needs text"; notes="$2"; shift 2 ;;
    --notes-file) [[ $# -ge 2 ]] || die "--notes-file needs a file"; notes_file="$2"; shift 2 ;;
    --date) [[ $# -ge 2 ]] || die "--date needs YYYY-MM-DD"; release_date="$2"; shift 2 ;;
    --full-ci) ci_mode="full"; shift ;;
    --no-ci) ci_mode="none"; shift ;;
    --sign) sign=1; shift ;;
    --push) push=1; shift ;;
    --dry-run) dry_run=1; shift ;;
    -*) die "unknown option '$1' (see --help)" ;;
    *) [[ -z "${version}" ]] || die "more than one version given"; version="${1#v}"; shift ;;
  esac
done

# --- Arguments -------------------------------------------------------------------------------
[[ -n "${version}" ]] || { usage >&2; exit 2; }
[[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version '${version}' is not X.Y.Z"
meson_version="${version}"
tag="v${version}"
[[ "${release_date}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "date '${release_date}' is not YYYY-MM-DD"
if [[ -n "${notes_file}" ]]; then
  [[ -z "${notes}" ]] || die "give --notes or --notes-file, not both"
  [[ -f "${notes_file}" ]] || die "notes file '${notes_file}' not found"
  notes="$(cat "${notes_file}")"
fi
[[ -n "${notes//[[:space:]]/}" ]] || die "release notes are required (--notes or --notes-file)"
if [[ -z "${sign}" ]]; then
  sign=0
  [[ -n "$(g config --get user.signingkey || true)" ]] && sign=1
fi

# --- Tree checks -----------------------------------------------------------------------------
step "Checking the tree"
current_branch="$(g rev-parse --abbrev-ref HEAD)"
[[ "${current_branch}" == "${BRANCH}" ]] || die "on '${current_branch}', not '${BRANCH}'"
[[ -z "$(g status --porcelain)" ]] || die "the working tree has uncommitted changes"
g rev-parse -q --verify "refs/tags/${tag}" >/dev/null && die "tag ${tag} already exists"

g fetch --quiet "${REMOTE}" "${BRANCH}" --tags || die "could not fetch ${REMOTE}"
g rev-parse -q --verify "refs/tags/${tag}" >/dev/null && die "tag ${tag} already exists on ${REMOTE}"
behind="$(g rev-list --count "HEAD..${REMOTE}/${BRANCH}")"
[[ "${behind}" == 0 ]] || die "${BRANCH} is ${behind} commit(s) behind ${REMOTE}/${BRANCH}; pull first"

old_version="$(sed -n "s/^[[:space:]]*version: '\([^']*\)',.*/\1/p" "${MESON_BUILD}" | head -n1)"
[[ -n "${old_version}" ]] || die "no version found in meson.build"
[[ "${version}" != "${old_version}" ]] || die "meson.build is already at ${old_version}; give a newer version"
newest="$(printf '%s\n%s\n' "${old_version}" "${version}" | sort -V | tail -n1)"
[[ "${newest}" == "${version}" ]] || die "${version} is older than the current ${old_version}"
grep -q "<release version=\"${meson_version}\"" "${METAINFO}" \
  && die "the metainfo already has a <release version=\"${meson_version}\"> entry"
echo "NoGit ${old_version} -> ${version} (tag ${tag}, date ${release_date}, signed: $([[ ${sign} == 1 ]] && echo yes || echo no))"

# --- Metadata bump ---------------------------------------------------------------------------
xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
release_block() {
  printf '    <release version="%s" date="%s">\n      <description>\n' "${meson_version}" "${release_date}"
  while IFS= read -r line; do
    line="$(printf '%s' "${line}" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -n "${line}" ]] || continue
    printf '        <p>%s</p>\n' "$(printf '%s' "${line}" | xml_escape)"
  done <<< "${notes}"
  printf '      </description>\n    </release>\n'
}
block="$(release_block)"

if [[ "${dry_run}" == 1 ]]; then
  step "Dry run: would make these changes"
  echo "meson.build:  version: '${old_version}' -> '${meson_version}'"
  echo "README.md:    Current status: **${old_version} beta** -> **${version} beta**"
  echo "metainfo:     new entry at the top of <releases>:"
  echo "${block}"
  echo "po/nogit.pot: refreshed"
  case "${ci_mode}" in
    normal) echo "CI:           ./ci.sh --headless" ;;
    full) echo "CI:           ./ci.sh --headless --scale --git238" ;;
    none) echo "CI:           skipped (build check only)" ;;
  esac
  echo "commit:       release ${tag}"
  echo "tag:          ${tag} \"NoGit ${version}\""
  [[ "${push}" == 1 ]] && echo "push:         ${REMOTE} ${BRANCH} and ${tag} (after asking)"
  exit 0
fi

# Undo the bump if a later step fails before the commit.
committed=0
restore() {
  if [[ "${committed}" == 0 ]]; then
    echo "release.sh: failed; restoring the release files" >&2
    g checkout -- "${MESON_BUILD}" "${README}" "${METAINFO}" "${POT}" 2>/dev/null || true
  fi
}
trap restore EXIT

step "Bumping the version"
sed -i "0,/^\([[:space:]]*version: '\)[^']*\(',\)/s//\1${meson_version}\2/" "${MESON_BUILD}"
grep -q "version: '${meson_version}'," "${MESON_BUILD}" || die "could not update meson.build"

if grep -q "Current status: \*\*${old_version} beta\*\*" "${README}"; then
  sed -i "s/Current status: \*\*${old_version} beta\*\*/Current status: **${version} beta**/" "${README}"
else
  echo "warning: README.md has no 'Current status: **${old_version} beta**' line; left as is" >&2
fi

block_file="$(mktemp)"
printf '%s\n' "${block}" > "${block_file}"
grep -q '^  <releases>$' "${METAINFO}" || die "no '  <releases>' line in the metainfo"
sed -i "/^  <releases>\$/r ${block_file}" "${METAINFO}"
rm -f "${block_file}"
g --no-pager diff --stat

step "Refreshing po/nogit.pot"
[[ -f "${ROOT}/build/build.ninja" ]] || quiet meson setup "${ROOT}/build" "${ROOT}"
quiet meson compile -C "${ROOT}/build" nogit-pot

# --- Verification ----------------------------------------------------------------------------
case "${ci_mode}" in
  normal) step "Running CI (./ci.sh --headless)"; "${ROOT}/ci.sh" --headless ;;
  full) step "Running full CI (./ci.sh --headless --scale --git238)"; "${ROOT}/ci.sh" --headless --scale --git238 ;;
  none)
    step "CI skipped: building only"
    [[ -f "${ROOT}/build-ci/build.ninja" ]] || quiet meson setup "${ROOT}/build-ci" "${ROOT}" -Dfatal_vala_warnings=true
    quiet meson compile -C "${ROOT}/build-ci"
    ;;
esac

step "Checking nogit --version"
version_out="$("${ROOT}/build-ci/src/app/nogit" --version)"
echo "${version_out}"
[[ "${version_out}" == *"${meson_version}"* ]] || die "--version does not show ${meson_version}"

# --- Commit and tag --------------------------------------------------------------------------
step "Committing and tagging"
g add -- "${MESON_BUILD}" "${README}" "${METAINFO}" "${POT}"
g commit --quiet -m "release ${tag}"
committed=1
if [[ "${sign}" == 1 ]]; then
  g tag -s "${tag}" -m "NoGit ${version}"
else
  g tag -a "${tag}" -m "NoGit ${version}"
fi
g --no-pager log --oneline -1 --decorate

# --- Publish ---------------------------------------------------------------------------------
if [[ "${push}" == 1 ]]; then
  echo
  echo "Pushing ${BRANCH} and ${tag} to ${REMOTE} starts the Packages workflow and the GitHub release."
  read -r -p "Push now? [y/N] " answer
  if [[ "${answer}" == [yY] || "${answer}" == [yY][eE][sS] ]]; then
    g push "${REMOTE}" "${BRANCH}"
    g push "${REMOTE}" "${tag}"
    echo "Pushed. Edit the generated release notes once the Packages workflow finishes."
    exit 0
  fi
  echo "Not pushed."
fi
echo
echo "Release ${tag} is committed and tagged locally. To publish it:"
echo "  git push ${REMOTE} ${BRANCH} && git push ${REMOTE} ${tag}"
echo "To undo it instead:"
echo "  git tag -d ${tag} && git reset --hard HEAD~1"
