# Development Guide

How to build, run, test and package NoGit. See also [Architecture](architecture.md), [Contributing](../CONTRIBUTING.md), the [Release Checklist](release-checklist.md) and the [Manual Smoke Test](smoke-test.md).

## Identity

| Item | Value |
|---|---|
| Product name | NoGit |
| Application ID | `dev.nogit.NoGit` |
| GResource prefix | `/dev/nogit/NoGit` |
| Vala namespace | `NoGit` |
| Executable | `nogit` |
| GSettings schema | `dev.nogit.NoGit` (`data/dev.nogit.NoGit.gschema.xml`) |
| Config directory | `$NOGIT_CONFIG_DIR` or `$XDG_CONFIG_HOME/nogit` (dock layouts, `repositories.json`) |
| Agent data | `$XDG_DATA_HOME/nogit/agents/` (sessions & 50 MiB-capped `events.jsonl`); agent worktrees in `$XDG_DATA_HOME/nogit/worktrees/` (or **Preferences → AI Integration** worktree root) |
| Worktree settings | Colors, copy-file patterns and default color in the repository's git config (`nogit.worktree.*`); folder and naming rules in GSettings (`worktree-*`) |

## System Requirements

- Vala ≥ 0.56, Meson ≥ 0.62, a C compiler
- GTK 4 ≥ 4.12, GLib/GIO ≥ 2.76, Cairo, Pango, `json-glib-1.0`, `gee-0.8`, `libsecret-1` ≥ 0.20 (optional on Windows)
- `git` ≥ 2.38 (runtime backend), `gettext` (`xgettext`, `msgfmt`)
- Validation / CI tools: `xmllint`, `gtk4-builder-tool`, `desktop-file-validate`, `appstreamcli`, `weston` (headless CI)
- Windows (MSYS2 UCRT64 + Git for Windows): `build-aux/windows/ci.sh` builds, tests, bundles and makes the installer; on Linux, `build-aux/windows/cross/docker-build.sh` cross-compiles the bundle and installer in Docker. See [docs/plans/windows-port.md](plans/windows-port.md)

## Install

### Build from source (Meson)

```bash
meson setup build-rel --prefix=/usr --buildtype=release
meson compile -C build-rel
sudo meson install -C build-rel
```

### Distribution packages & Flatpak

- **Distribution package:** install `nogit`, `nogit-askpass`, GSettings schema (`dev.nogit.NoGit`), desktop entry (`dev.nogit.NoGit.desktop`), AppStream metainfo, and icons from your distribution package when available.
- **Release packages:** the [Packages workflow](../.github/workflows/packages.yml) (run on a `v*` tag or by hand) builds a Windows installer, `.deb` packages for Debian 13 and Ubuntu 24.04, a Fedora `.rpm` and an Arch/Manjaro `.pkg.tar.zst`, and attaches them to the tag's GitHub release. The scripts it runs (`build-aux/debian/build-deb.sh`, `build-aux/rpm/build-rpm.sh`, `build-aux/manjaro/ci-build.sh`) also build each package locally in a container; their headers show the `docker run` line. Packages configure with `-Dtests=false`, which skips building the test suites.
- **Flatpak:** build locally from the bundled manifest ([build-aux/flatpak/dev.nogit.NoGit.json](../build-aux/flatpak/dev.nogit.NoGit.json)):
  ```bash
  flatpak-builder --user --install --force-clean build-flatpak build-aux/flatpak/dev.nogit.NoGit.json
  ```
  The manifest builds on the GNOME 51 runtime and bundles its own git (the runtime has none). It passes through the SSH agent (`--socket=ssh-auth`), the GPG agent socket and the secret service.
  Known limitations of the Flatpak build: AI coding agents (`claude`, `codex`) are host programs and are shown as "Not available in the Flatpak build" (the manifest deliberately doesn't grant `org.freedesktop.Flatpak`, which would allow running any host command); git hooks and credential helpers that call host-only tools don't run.

## Build and run (development)

```bash
./nogit
```

The `nogit` wrapper configures `build/` on first use, recompiles when needed and starts the app
(the binary itself is `build/src/app/nogit`). Without arguments it runs the start-up flow: the
welcome wizard on first run, then repository selection. Pass a path to open a repository directly:

```bash
./nogit ~/src/some-repository
```

`--demo` uses sample data instead of git (nothing on disk is read or changed).
Useful flags:

```bash
./nogit --list
```

```bash
./nogit --screen log_window
```

```bash
./nogit --demo
```

`--demo` backs `AppServices` with `FakeGitBackend` sample data instead of spawning git.
When running `build/src/app/nogit` directly without the `./nogit` wrapper, set
`GSETTINGS_SCHEMA_DIR=build/data` (or `NOGIT_SCHEMA_DIR=build/data`) if the schema is not
installed system-wide.

```bash
./nogit --render-all /tmp/nogit-shots
```

Plain Meson works too:

```bash
meson setup build
```

```bash
meson compile -C build
```

### Build options (`meson_options.txt`)

| Option | Default | Meaning |
|---|---|---|
| `fatal_vala_warnings` | `false` | Treat Vala warnings as errors (CI turns this on) |
| `tests` | `true` | Build the test suites and UI validation tests (packages turn this off) |

Check installed binary version:

```bash
./nogit --version
```

## Tests

```bash
meson test -C build --print-errorlogs
```

| Suite | Contents |
|---|---|
| `ui` | `xmllint` and `gtk4-builder-tool validate` for every `.ui` file |
| `unit` | core models, git parsers, graph layout, fake backend, services, view models (headless, over `FakeGitBackend`), layering, theme/icons, renderers, dock layout |
| `git` | real `git` CLI runner, streaming, cancellation, error mapping, `CliBackend` scenarios, watcher, and view models over real repositories (`services_integration`) |
| `integration` | instantiation of all screens, widget IDs, docking in every main window, windows bound to their view models, tool windows opened for the selected file |
| `visual` | renders every screen and compares it with `tests/baseline/*.png` |

### Visual baselines

`tests/baseline/` holds one PNG per screen, rendered with the default dock
layouts. The `visual` suite fails when more than 0.2 % of a screen's pixels differ, and writes
the actual render and a diff image (differences in red) to `build/tests/visual-out/`.

After an intended UI change, refresh the baselines and commit the new PNGs:

```bash
meson compile -C build update-baseline
```

Tuning: `NOGIT_VISUAL_MAX_DIFF` (fraction of pixels, default `0.002`) and
`NOGIT_VISUAL_CHANNEL_TOL` (per-channel tolerance 0–255, default `24`). The baselines depend
on installed fonts; on a machine with different fonts, skip the suite with `--no-suite visual`.

### README screenshots

The images in `docs/screenshots/` show NoGit on a local clone of
[PowerShell](https://github.com/PowerShell/PowerShell), with example branches, uncommitted edits, a merge
conflict and agent conversations added to the clone. They are not the `--demo` sample data, so
`--render-all` does not refresh them. After a visible UI change, retake them on a similar clone. Use a
neutral git identity and home folder, so that no personal names or paths show.

## CI

```bash
./ci.sh
```

Builds in `build-ci/` with `-Dfatal_vala_warnings=true`, runs all suites with
`G_DEBUG=fatal-warnings`, validates desktop/metainfo/`.pot`/pseudo-locale/install layout, then smoke-tests the CLI. Without a display (or with `--headless`)
it starts a private headless Weston compositor. `--no-visual` skips the visual suite, `--scale` runs the 1M-commit scale tests, `--git238` runs git suites against Git 2.38 in Docker when available, and `--keep` reuses the existing `build-ci/`.

## Environment variables

| Variable | Purpose |
|---|---|
| `NOGIT_LAYOUT_DIR` | Directory for saved dock layouts (tests point it at a temp dir) |
| `NOGIT_LOG_LAYOUT_PATH` | Explicit path for the Log window layout file |
| `NOGIT_DEBUG=perf` | Logs every main-loop stall longer than 50 ms (performance checks) |

## Architecture

MVVM on top of a layered core; each layer is a Meson static library that links only the layers
below it, and only `ui` and `app` use GTK. Details: [docs/architecture.md](architecture.md).

| Layer | Namespace | Contents |
|---|---|---|
| `src/core/` | `NoGit.Core` | app identity, `GitError`, `Oid`, `GitVersion`, path/async/`LruCache`/`JsonStore`/`Debouncer` utilities, immutable domain models |
| `src/git/` | `NoGit.Git` | `GitBackend`/`GitOperations` interfaces, `GitRunner`, `BatchReader`, `CliBackend`, parsers, `GraphLayout` |
| `src/services/` | `NoGit.Services` | `AppServices`, `SettingsService`, `SessionManager`, `RepositorySession`, `RepositoryWatcher`, `JobQueue`/`JobCenter`, `RepositoryRegistry`, `RepositoryDiscovery`, `CachedGitBackend` |
| `src/fixtures/` | `NoGit.Fixtures` | `SampleData`, `SampleRepository`, `FakeGitBackend` for demo mode and tests |
| `src/viewmodels/` | `NoGit.ViewModels` | `ViewModel` / `RepositoryViewModel` bases and one view model per panel or window: start-up (wizard, repository selection), side panels (repositories, branches, journal, reflog), graph, commit details, files, changes, working tree, repository status, tools (compare, index editor, blame), commit dialog. No GTK; depends on `services` / `git` / `core` only |
| `src/ui/` | `NoGit.UI` | theme, renderers, docking, widgets (graph canvas, diff panes, journal canvas), factories that bind lists to view models, `View` / `ViewContext` and one view per screen |
| `src/app/` | `NoGit.App` | `Application`, `Navigator`, `ScreenRegistry`, `Cli`, `main.vala` |

Menu actions use five prefixes: `app.` (application), `win.` (window and dock panels),
`window.close` (GTK), `repo.` (repository commands, per window) and `view.` (editor/diff commands,
per window); dialogs add `dialog.`.

When writing views: Vala lambdas inside instance methods capture `this`, so wire signals in static
methods and hold widgets through weak references (see `src/ui/views/view.vala`). The finalization
tests fail if a window, builder, view or view model is leaked.

## Repository layout

```text
src/        layer libraries (see Architecture)
data/       GSettings schema (`dev.nogit.NoGit.gschema.xml`)
ui/         GtkBuilder .ui files, one per window family
styles/     nogit-dark.css
icons/      symbolic action and status icons (hicolor theme)
resources/  nogit.gresource.xml (bundles ui/, styles/, icons/)
tests/      GLib.Test suites and visual baselines
docs/       user guide, developer docs, README screenshots and implementation plans
```

## Helper binary (`nogit-askpass`)

NoGit spawns `nogit-askpass` (resolved from `NOGIT_ASKPASS_BIN`, falling back to `<libexecdir>/nogit-askpass`, or `nogit-askpass.exe` next to `nogit.exe` on Windows) for non-interactive git helper hooks without shell scripts or editor GUIs:

- **Askpass (`nogit-askpass <prompt>`)**: used via `GIT_ASKPASS` and `SSH_ASKPASS` (`SSH_ASKPASS_REQUIRE=force`) to relay password, token, passphrase, and SSH host-key prompts to the running `AskpassServer` over `$NOGIT_ASKPASS_SOCKET`.
- **Credential helper (`nogit-askpass credential [--read-only] <get|store|erase>`)**: bridges git credential storage to `CredentialService` (`libsecret`). `--read-only` (or `NOGIT_CREDENTIAL_READ_ONLY=1`) prevents interactive keyring unlock during background auto-fetch.
- **Sequence editor (`nogit-askpass sequence-editor <plan-path> <todo-file>`)**: used via `GIT_SEQUENCE_EDITOR` during interactive rebase to validate the commit OIDs against git's initial todo list and write the user's pre-edited plan cleanly without editor round-trips.
