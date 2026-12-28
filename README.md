# NoGit

A desktop git client for Linux, built with **Vala + GTK 4 + Meson**.

Current status: **0.9.8 beta** — full local, remote, conflict, submodule, hardening, accessibility, i18n, and packaging support ([stage-10-hardening-release.md](docs/archive/plans/stage-10-hardening-release.md)). NoGit clones, fetches, pulls, pushes, syncs, merges, rebases (including interactive rebase), cherry-picks, reverts, resolves conflicts visually, manages Git-Flow workflows, and opens or initializes real repositories through the git CLI while keeping Working Tree, Log, and Standard windows live across concurrent operations: virtualized history graph (`CommitStore` + `LogStream` streaming 100 000+ commits cleanly), submodules & LFS cards, branches (with optional glob-based tag grouping), tags, stashes and reflog for arbitrary refs, commit details, file diffs & image previews, working-tree status, the journal of the current branch against its upstream, live editing in Compare and the Index Editor, **Investigate** (line history + moved/copied origin similarity search across 5 perspectives), **Worktrees** (switcher, colors, a Worktrees panel, create, check-out handoff and safe removal), **AI Agents** (`agent_window` and Standard Agents mode with isolated worktrees and prompt presets), **Preferences** (9 persisted GSettings + global git config categories), Searchable **Keyboard Shortcuts** (`Ctrl+?` / `F1`), and full 3-step **Welcome Wizard**. Documentation: [Architecture](docs/architecture.md), [Contributing](CONTRIBUTING.md), [Release Checklist](docs/release-checklist.md), and [Manual Smoke Test](docs/smoke-test.md).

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

### AI Agents & Privacy Defaults

- **Off by default:** Both AI providers (`claude` for Claude Code and `codex` for experimental Codex CLI) are disabled until explicitly turned on in **Preferences → AI Integration**. While disabled, NoGit never spawns provider binaries.
- **Explicit consent:** Starting the first agent session or triggering a prompt preset (including Commit Dialog **Generate…**, which uses staged diffs only) displays a confirmation showing the exact command, working directory, or diff size and file list (capped at 200 KiB; binary files send filename only). `Full Access` sandbox mode requires confirmation on every turn (both composer turns and worktree presets).
- **Worktree isolation & cleanup:** Sessions always execute inside their own linked git worktree on a `nogit/agent/<slug>-<id>` branch rather than the user's main working tree. Deleting a session refuses to force-remove dirty worktrees or unmerged branches without a separate explicit confirmation naming them.
- **Scrubbed environment:** Provider subprocesses strip `NOGIT_*`, `GIT_ASKPASS`, `SSH_ASKPASS`, `SSH_ASKPASS_REQUIRE`, `GIT_EDITOR`, and `GIT_SEQUENCE_EDITOR` and set `GIT_TERMINAL_PROMPT=0` (while preserving normal SSH agent variables such as `SSH_AUTH_SOCK` so authorized pushes work), and clear `agent_transcripts` on demand in **Preferences → Privacy**.

### Submodules

- **Recursive panel & lazy status:** The Repositories panel displays nested repository groups, registered repositories, and recursive submodules with branch/tag/describe/uninitialised labels, bold dirty indicators (lazy-loaded in parallel for nested trees), and one-click open/focus.
- **Safety & sync:** Head-moving submodule operations run a detached-work guard (`status` + unreachable commits with one-click branch creation); out-of-sync pointers after switch, pull, or watcher updates show an inline banner governed by **Preferences → Commands → Submodules**; pushing warns before pushing pointers to submodule commits not yet on any remote-tracking branch.
- **Diffs, conflicts, settings, and agents:** Mode-`160000` pointer changes render structured commit cards ("Brings in" / "Drops") and a dedicated **Conflict Solver** submodule resolution page with a Commit Picker; **Repository Settings → Submodules** manages URLs, tracked branches, sync, and two-step removal; **Add Submodule** clones with Stage 6 credentials; AI agent worktrees optionally initialise submodules recursively on creation.

### Worktrees

A linked worktree is a second folder of the same repository with its own branch checked out, so two branches can be open at once.

- **Switcher.** **Repository → Switch Worktree…** (`Ctrl+Alt+W`), the button next to the repository button in the Standard window, or the "Worktree: <folder>" chip in the status bar opens a list of every worktree with its branch, folder, changed files, ahead/behind and badges (AGENT, missing, locked). Enter switches this window to it; Ctrl+Enter opens it in a new window. Its footer has **New Worktree…** and **Prune Stale**.
- **Colors.** Each worktree has a color (the main worktree is blue). It shows in the switcher, the status bar chip, the Worktrees and Repositories panels, the Branches panel (a dot and the folder after a branch open elsewhere, "here" for this one) and the graph and journal pills (a folder mark on a branch open in another worktree, a dot on HEAD). Colors are kept in the repository's git config, so every window agrees. **Change Color** is in the worktree menus. With more than one worktree, the window title also names the worktree's folder.
- **Worktrees panel.** A tab next to Branches in the Log, Working Tree and Standard History windows. It has **New Worktree…**, **Prune (n)** and a filter. Double-click or Return switches; Ctrl+double-click or Ctrl+Return opens a new window. The right-click menu has Switch Here, Open in New Window, Reveal in File Manager, Rename / Move…, Change Color, Lock… / Unlock and Remove Worktree…. The Repositories panel lists worktrees under their repository too (the **Group by Worktree** toggle turns that off); opening a linked worktree folder never adds a second repository entry.
- **New Worktree.** From **Repository → New Worktree…**, the Worktrees panel, the switcher, a branch's **Check Out in New Worktree…** (or dragging the branch from the Branches panel onto the Worktrees panel) or a commit's **New Worktree from Here…**. Three modes: a new branch, an existing branch (a remote branch gets a local tracking branch), or a commit or tag (detached). The folder is suggested, a color picked, submodules can be initialised, and untracked files such as `.env` copied. It shows the exact `git worktree add` command, and then switches this window, opens a new one, or stays.
- **Check-out handoff.** Checking out a branch that is open in another worktree offers **Switch to <folder>**, **Open in New Window** or **Check Out Detached Here** instead of git's error. "Always switch without asking" can be undone with **Preferences → User Interface → Restore all confirmation dialogs**.
- **Safe removal.** **Remove Worktree…** lists the changed and untracked files that would be lost (with **Stash them first**), says whether the branch has commits on no remote, can also delete the branch and its remote branch, and says where this window goes when it shows the removed worktree. Locked worktrees can be unlocked first; agent worktrees are removed through their agent session.
- **Settings.** **Preferences → Commands → Worktrees**: new worktrees go next to the repository (`{repo}-{branch}`, the pattern can be changed) or into one folder (`~/worktrees/<repo>/<branch>` by default), and what to do after creating one. **Repository Settings → Worktrees**: the untracked files to copy into new worktrees (one pattern per line) and the default color.

### Setup and switching repositories

- **Setup runs once.** The welcome wizard appears on the first start. Finishing, skipping or closing it saves the choices (window style, theme, Git executable). **Preferences → User Interface → Run Setup Again…** opens it again without changing the first-run result.
- **Start-up.** NoGit opens the last used repository directly. With no repository to open, the start window appears, with **Repository → Open…**, **Clone…** and **Init…** and the reason when a repository failed to open.
- **Repository menu.** **Open…**, **Clone…**, **Init…** and **Add Group…** are in the Repository menu of every window. **Open…** (`Ctrl+O`) in a main window shows the chosen repository in that window.
- **Switch in place.** Choosing another repository in the Repositories panel shows it in the same window. Ctrl+double-click or Ctrl+Return in the panel, and **Open in New Window** in the menus, open a second window instead.
- **Standard window.** The repository button at the top shows the repository and branch; its popover lists recent repositories.
- **Window type in place.** **Window → Standard / Log / Working Tree** changes the current window to that type, on the same repository. No second window opens. The Standard page you left, and the Log repositories filter, come back when you return. **Window → New Window** (`Ctrl+Alt+N`) opens another window of the same type.

## System Requirements

- Vala ≥ 0.56, Meson ≥ 0.62, a C compiler
- GTK 4 ≥ 4.12, GLib/GIO ≥ 2.76, Cairo, Pango, `json-glib-1.0`, `gee-0.8`, `libsecret-1` ≥ 0.20 (optional on Windows)
- `git` ≥ 2.38 (runtime backend), `gettext` (`xgettext`, `msgfmt`)
- Validation / CI tools: `xmllint`, `gtk4-builder-tool`, `desktop-file-validate`, `appstreamcli`, `weston` (headless CI)
- Windows (MSYS2 UCRT64 + Git for Windows): port written but not yet built on Windows; `build-aux/windows/ci.sh` builds, tests, bundles and makes the installer; on Linux, `build-aux/windows/cross/docker-build.sh` cross-compiles the bundle and installer in Docker. See [docs/plans/windows-port.md](docs/plans/windows-port.md)

## Install

### Build from source (Meson)

```bash
meson setup build-rel --prefix=/usr --buildtype=release
meson compile -C build-rel
sudo meson install -C build-rel
```

### Distribution packages & Flatpak

- **Distribution package:** install `nogit`, `nogit-askpass`, GSettings schema (`dev.nogit.NoGit`), desktop entry (`dev.nogit.NoGit.desktop`), AppStream metainfo, and icons from your distribution package when available.
- **Release packages:** the [Packages workflow](.github/workflows/packages.yml) (run on a `v*` tag or by hand) builds a Windows installer, `.deb` packages for Debian 13 and Ubuntu 24.04, a Fedora `.rpm` and an Arch/Manjaro `.pkg.tar.zst`, and attaches them to the tag's GitHub release. The scripts it runs (`build-aux/debian/build-deb.sh`, `build-aux/rpm/build-rpm.sh`, `build-aux/manjaro/ci-build.sh`) also build each package locally in a container; their headers show the `docker run` line. Packages configure with `-Dtests=false`, which skips building the test suites.
- **Flatpak:** build locally from the bundled manifest ([build-aux/flatpak/dev.nogit.NoGit.json](build-aux/flatpak/dev.nogit.NoGit.json)):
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
below it, and only `ui` and `app` use GTK. Details: [docs/architecture.md](docs/architecture.md).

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
docs/       earlier design specs and implementation plans
```

## Helper binary (`nogit-askpass`)

NoGit spawns `nogit-askpass` (resolved from `NOGIT_ASKPASS_BIN`, falling back to `<libexecdir>/nogit-askpass`, or `nogit-askpass.exe` next to `nogit.exe` on Windows) for non-interactive git helper hooks without shell scripts or editor GUIs:

- **Askpass (`nogit-askpass <prompt>`)**: used via `GIT_ASKPASS` and `SSH_ASKPASS` (`SSH_ASKPASS_REQUIRE=force`) to relay password, token, passphrase, and SSH host-key prompts to the running `AskpassServer` over `$NOGIT_ASKPASS_SOCKET`.
- **Credential helper (`nogit-askpass credential [--read-only] <get|store|erase>`)**: bridges git credential storage to `CredentialService` (`libsecret`). `--read-only` (or `NOGIT_CREDENTIAL_READ_ONLY=1`) prevents interactive keyring unlock during background auto-fetch.
- **Sequence editor (`nogit-askpass sequence-editor <plan-path> <todo-file>`)**: used via `GIT_SEQUENCE_EDITOR` during interactive rebase to validate the commit OIDs against git's initial todo list and write the user's pre-edited plan cleanly without editor round-trips.
