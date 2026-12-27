# Release Checklist

Use this checklist before cutting a versioned NoGit release.

[build-aux/release.sh](../build-aux/release.sh) automates sections 1, 2 and 5: it bumps the version, README status and metainfo release entry, refreshes `po/nogit.pot`, runs CI, checks `nogit --version`, then commits and tags. It pushes only with `--push` and a confirmation:

```bash
build-aux/release.sh 0.9.8 --notes "What changed, one paragraph per line." --dry-run
build-aux/release.sh 0.9.8 --notes-file notes.txt --push
```

Sections 3 and 4 (packaging, Flatpak and manual checks) stay manual.

## 1. Version & Metadata Bump

- [ ] Bump `version:` in [meson.build](../meson.build).
- [ ] Add a new `<release version="..." date="YYYY-MM-DD">` block in [data/dev.nogit.NoGit.metainfo.xml.in](../data/dev.nogit.NoGit.metainfo.xml.in).
- [ ] Refresh [po/nogit.pot](../po/nogit.pot) (`meson compile -C build-ci nogit-pot`) (the test-only `en@pseudo` catalogue is generated from it at build time by `build-aux/pseudo_locale.py` and checked with `msgfmt -c`).
- [ ] Verify `./build-ci/src/app/nogit --version` prints the new version and commit hash.

## 2. Automated Verification

- [ ] Run full CI suite with scale tests enabled:
  ```bash
  ./ci.sh --headless --scale --git238
  ```
- [ ] Confirm all automated suites pass with `G_DEBUG=fatal-warnings` and `-Dfatal_vala_warnings=true`:
  - `desktop_validate` (`desktop-file-validate`)
  - `metainfo_validate` (`appstreamcli validate --no-net`)
  - `pot_currency` and `i18n` (pseudo-locale)
  - `install_layout` (`meson install --destdir` verification)
  - `accessibility` (shortcut conflict check + unlabeled icon/DrawingArea audit + keyboard workflows)
  - `visual_baseline` (28/28 PNG parity)
  - `scale_workflow`

## 3. Packaging & Flatpak Check

- [ ] Build cleanly:
  ```bash
  meson setup build-rel --buildtype=release
  meson compile -C build-rel
  meson test -C build-rel --suite unit
  ```
- [ ] Test Flatpak build from [build-aux/flatpak/dev.nogit.NoGit.json](../build-aux/flatpak/dev.nogit.NoGit.json) using `flatpak-builder` on a host with the GNOME 51 SDK installed (`org.gnome.Sdk//51`). Check clone over HTTPS and SSH (agent), push, GPG signing and the secret-service credential dialog inside the sandbox.

## 4. Manual Checklists & Smoke Test

- [ ] Run live-host remote tests from Stage 6 checklist (real SSH + HTTPS credential/host-key prompts via `nogit-askpass`).
- [ ] Run real AI CLI tests from Stage 8 checklist (`claude` and `codex` session turns + worktree merge-back).
- [ ] Execute all steps in [docs/smoke-test.md](smoke-test.md) on:
  1. This NoGit repository
  2. A large public repository (100k+ commits)
- [ ] Spot-check Keyboard Shortcuts (`Ctrl+?`), `About NoGit`, and screen reader / keyboard-only navigation in Working Tree, Log, and Conflict Solver windows.

## 5. Tag & Publish

- [ ] Record verification results in the stage plan log.
- [ ] Commit release metadata bump cleanly.
- [ ] Create annotated/signed tag:
  ```bash
  git tag -s v0.9.0 -m "NoGit 0.9.0"
  ```
- [ ] Push the tag (`git push origin v0.9.0`). The [Packages workflow](../.github/workflows/packages.yml) checks that the tag matches the `meson.build` version, builds the Windows installer, the `.deb` (Debian 13, Ubuntu 24.04), `.rpm` (Fedora) and Arch/Manjaro packages, and attaches them with a `SHA256SUMS` file to the tag's GitHub release. Edit the generated release notes once it finishes.
