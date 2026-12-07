# NoGit

A desktop git client for Linux, built with **Vala + GTK 4 + Meson**.

Current status: **full local and remote git client** (roadmap Stage 6 done). NoGit clones, fetches,
pulls, pushes, syncs, and opens or initializes real repositories through the git CLI and keeps Working Tree, Log, and Standard windows live across concurrent operations: virtualised history graph (100 000+ commits, recyclable commits), branches, tags, stashes and reflog, commit details, file diffs, working-tree status, the journal of the current branch against its upstream, and live editing in Compare and the Index Editor. Local and remote operations work end-to-end: stage/unstage/discard files and hunks/lines with trash support, commit and Commit & Push with amend/sign-off/author/no-verify/hook retry, branch add/switch/rename/delete with stash-and-retry, tag create/push/delete, stash save/apply/pop/drop/inspect, soft/mixed/hard reset, revert, undo last commit, local config/remote settings, background metered auto-fetch, `fetch`/`pull` (merge/rebase/ff-only/autostash)/`push`/`--force-with-lease`/`sync`/remote branch & tag deletion, Clone Wizard (`clone_wizard`), and `nogit-askpass` Unix-socket credential & host-key prompts backed by `libsecret` (`CredentialService` / `--credential-helper`). Conflict Solver/generic merge-rebase-cherrypick, Investigate, the agents panels, and hosting-provider APIs arrive in Stages 7–8. The roadmap is in
[git-backend.md](git-backend.md); the Stage 6 plan and its measurements are in
[docs/plans/stage-6-remotes.md](docs/plans/stage-6-remotes.md) (Stage 5:
[docs/plans/stage-5-local-writes.md](docs/plans/stage-5-local-writes.md); Stage 4:
[docs/plans/stage-4-viewmodels-read-only.md](docs/plans/stage-4-viewmodels-read-only.md)).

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

## Requirements

- Vala ≥ 0.56, Meson ≥ 0.62, a C compiler
- GTK 4 ≥ 4.12, GLib/GIO, Cairo, Pango, json-glib-1.0, gee-0.8
- `gtksourceview-5` and `libsecret-1` (checked at configure time; `libsecret-1` backs Stage 6 credentials)
- git ≥ 2.38 (the backend will drive the git CLI)
- `xmllint` and `gtk4-builder-tool` (UI file validation tests)
- Optional: libgit2 ≥ 1.5 (`-Dlibgit2=enabled`), Weston (headless CI)

## Build and run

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
./nogit --gallery
```

`--gallery` opens the developer launcher with one button per screen.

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
| `demo` | `true` | Build the sample-data demo mode (defines `NOGIT_DEMO`) |
| `libgit2` | `disabled` | Optional libgit2 read adapter (defines `NOGIT_LIBGIT2`) |
| `fatal_vala_warnings` | `false` | Treat Vala warnings as errors (CI turns this on) |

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

`tests/baseline/` holds one PNG per screen (plus the launcher), rendered with the default dock
layouts. The `visual` suite fails when more than 0.2 % of a screen's pixels differ, and writes
the actual render and a diff image (differences in red) to `build/tests/visual-out/`.

After an intended UI change, refresh the baselines and commit the new PNGs:

```bash
meson compile -C build update-baseline
```

Tuning: `NOGIT_VISUAL_MAX_DIFF` (fraction of pixels, default `0.002`) and
`NOGIT_VISUAL_CHANNEL_TOL` (per-channel tolerance 0–255, default `24`). The baselines depend
on installed fonts; on a machine with different fonts, skip the suite with `--no-suite visual`.

## CI

```bash
./ci.sh
```

Builds in `build-ci/` with `-Dfatal_vala_warnings=true`, runs all suites with
`G_DEBUG=fatal-warnings`, then smoke-tests the CLI. Without a display (or with `--headless`)
it starts a private headless Weston compositor. `--no-visual` skips the visual suite, `--keep`
reuses the existing `build-ci/`.

## Environment variables

| Variable | Purpose |
|---|---|
| `NOGIT_LAYOUT_DIR` | Directory for saved dock layouts (tests point it at a temp dir) |
| `NOGIT_LOG_LAYOUT_PATH` | Explicit path for the Log window layout file |
| `NOGIT_DEBUG=perf` | Logs every main-loop stall longer than 50 ms (performance checks) |

## Architecture

MVVM on top of a layered core; each layer is a Meson static library that links only the layers
below it, and only `ui` and `app` use GTK. Details and the roadmap: [git-backend.md](git-backend.md).

| Layer | Namespace | Contents |
|---|---|---|
| `src/core/` | `NoGit.Core` | app identity, `GitError`, `Oid`, `GitVersion`, path/async/`LruCache`/`JsonStore`/`Debouncer` utilities, immutable domain models |
| `src/git/` | `NoGit.Git` | `GitBackend`/`GitOperations` interfaces, `GitRunner`, `BatchReader`, `CliBackend`, parsers, `GraphLayout` |
| `src/services/` | `NoGit.Services` | `AppServices`, `SettingsService`, `SessionManager`, `RepositorySession`, `RepositoryWatcher`, `JobQueue`/`JobCenter`, `RepositoryRegistry`, `RepositoryDiscovery`, `CachedGitBackend` |
| `src/fixtures/` | `NoGit.Fixtures` | `SampleData`, `SampleRepository`, `FakeGitBackend` for demo mode and tests |
| `src/viewmodels/` | `NoGit.ViewModels` | `ViewModel` / `RepositoryViewModel` bases and one view model per panel or window: start-up (wizard, repository selection), side panels (repositories, branches, journal, reflog), graph, commit details, files, changes, working tree, repository status, tools (compare, index editor, blame), commit dialog. No GTK; depends on `services` / `git` / `core` only |
| `src/ui/` | `NoGit.UI` | theme, renderers, docking, widgets (graph canvas, diff panes, journal canvas), factories that bind lists to view models, `View` / `ViewContext` and one view per screen |
| `src/app/` | `NoGit.App` | `Application`, `Navigator`, `ScreenRegistry`, `Cli`, gallery, `main.vala` |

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
docs/       earlier design specs and implementation plans
```
