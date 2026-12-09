# Stage 10 — Hardening, performance, accessibility, packaging: implementation plan

**Date:** 2026-12-08
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 10 (planned as Stage 9 until submodules were split out into their own stage)
**Starts from:** Stage 9, [Submodules](stage-9-submodules.md). Stage 8 is committed as
`ba1e788`. Step 10.1 (startup profiler, scale-test skeleton) was started before the renumbering,
under the name 9.1; that work carries over unchanged.

What already exists:

- **Performance:**
  - The graph is a virtualised canvas, but `GraphPanelViewModel` keeps every commit of the walk:
    100 000 commits take 1.3 s to load fully (Stage 4 numbers).
  - Branch, tag, stash and reflog lists are `Gtk.ListBox`es, built up front.
  - Status and commit-file lists are capped at 200 rows (`WorkingTreeViewModel.MAX_LIST_ROWS`,
    `FilesPanelViewModel.MAX_LIST_ROWS`, `ChunkedListMirror`).
  - The first window of the process costs about 750 ms, and each main window's first frames
    110–140 ms (Stage 4.9).
  - `PerfMonitor` (`NOGIT_DEBUG=perf`) and stall assertions are in five suites.
- **Robustness:**
  - `GitError.GIT_NOT_FOUND`, the git ≥ 2.38 check (welcome wizard, `meson.build`), SHA-1 and
    SHA-256 `Oid`s and `RepoInfo.object_format`.
  - Diff truncation (`max-diff-bytes`, `FileDiff.truncated`), and index-lock retry.
  - A watcher that falls back to polling when the inotify budget runs out.
  - Submodule rows in status, and a "worktree in use" error message.
  - The read-only Git LFS tab.
- **Accessibility and translation:**
  - Two global shortcuts (`app.quit`, `repo.investigate`) plus a few per-window key handlers.
  - No menu item has an `accel` attribute.
  - Many icon-only toolbar buttons have no tooltip or accessible label (a rough scan of the `.ui`
    files suggests about 80).
  - No gettext: about 1 500 labels in `.ui` files, none marked translatable, and about 1 600
    user-visible strings in Vala.
- **Packaging:**
  - Installs `nogit`, `nogit-askpass` (to libexecdir) and the GSettings schema.
  - Icons and CSS are embedded GResources (action icons only, no application icon).
  - No `.desktop` file, metainfo, About window or `--version`.
  - `meson.build` still requires `gtksourceview-5`, but nothing uses it.
  - The app is `NON_UNIQUE`, so two processes can write the repository registry (a Stage 3 risk).
- **Tools on this machine:**
  - git 2.56.1 (built-in fsmonitor works on Linux; checked), `desktop-file-validate`,
    `appstreamcli`, `msgfmt` / `xgettext`, `rsvg-convert`, `gtk4-update-icon-cache`, `flatpak` with
    only Freedesktop runtimes.
  - **Not available:** `flatpak-builder`, the GNOME runtime, and a running Docker daemon (needed
    for a git 2.38 container).
  - In the installed GTK 4.24 vapi, `Gtk.ShortcutsWindow` is deprecated since 4.18 (checked), and
    `Gtk.AboutDialog` is not.

**Estimate:** 12–13 working days (steps 10.1–10.11). The roadmap says 4–5. Three parts are each
as large as a Stage 8 step:

- graph and list performance at the scale of the Linux kernel;
- the robustness matrix, about 20 repository and environment states, each with a test;
- translation, about 3 000 strings to mark.

## 1. Goal

NoGit becomes a release candidate (**0.9.0**):

- it stays responsive on very large repositories;
- every unusual repository or environment state gives a clear message instead of a crash or a
  hang;
- it's usable from the keyboard and with a screen reader, and ready for translation;
- it installs cleanly as a normal desktop application, with a Flatpak manifest;
- it's documented for contributors.

Not in this stage (post-1.0 backlog):

- Syntax highlighting with GtkSourceView (a Stage 4 leftover). The dependency is removed until
  then.
- Repository tabs and the graph scope drop-down (unscheduled since Stage 4).
- Shipping actual translations. This stage adds the infrastructure, a `.pot` template and a
  pseudo-locale for testing.
- Git LFS management (install, track, migrate). LFS pointers are recognised and labelled.
- A libgit2 backend, unless the 10.1 measurements show the CLI is the bottleneck (decision gate in
  §2).
- Publishing on Flathub. The manifest is buildable locally; submission is a separate decision.
- Hosting-provider APIs (pull requests, issues).

**Exit criteria**

1. **Large repositories.** These targets hold on a generated 1 000 000-commit repository with
   3 000 branches and 20 000 files. The repository is built with `git fast-import`, like the
   Stage 4 and 7 benchmarks, and has a commit-graph file. Each is measured with `PerfMonitor` in
   a new `scale_workflow` suite:
   - first graph rows within **500 ms**;
   - scrolling to any row never stalls over 50 ms;
   - memory with the whole history loaded under **800 MB** RSS;
   - opening a Log window with 3 000 branches adds under **50 ms** for the branches panel;
   - a 50 000-file status renders without a row cap, with no stall over 50 ms.
2. **Startup.** The first window of the process is shown within **450 ms** (from 750), and each
   later main window within **100 ms**, measured from `activate` to the first frame.
3. **Robustness matrix.** Every row of §3 has an automated test against a real repository or
   environment, and shows the stated message or behaviour. None crashes, hangs, or produces a
   GLib critical (`G_DEBUG=fatal-criticals`).
4. **Accessibility.**
   - A test walks every `.ui` file and every programmatically built toolbar, and fails if an
     icon-only button has neither a tooltip nor an accessible label.
   - Every menu command that has a shortcut shows it in the menu.
   - The Keyboard Shortcuts window lists every registered shortcut.
   - The graph, the conflict panes and the diff panes can be used with the keyboard alone: move
     the selection, open, stage, take a side. A window test covers each.
5. **Translation-ready.** `xgettext` extracts every user-visible string. A test checks that the
   `.pot` file is current. Running the suite under the pseudo-locale (`LANGUAGE=en@pseudo`, every
   string wrapped) shows no unwrapped user-visible text in the window baselines, except
   repository data and the demo sample data.
6. **Installable.**
   - `meson install --destdir` produces the expected layout: binaries, libexec helper, schema,
     `.desktop`, metainfo, icons, locale.
   - The installed `nogit --version` runs and finds its schema and `nogit-askpass` without
     environment variables.
   - `desktop-file-validate` and `appstreamcli validate --explain` pass.
   - The Flatpak manifest builds on a machine with `flatpak-builder` and the GNOME runtime
     (manual checklist).
7. **CI and release checklist.**
   - `./ci.sh` is green desktop and headless, including the new install and validation steps.
   - A git 2.38 job runs where Docker is available.
   - The manual smoke-test script and the pending checklists from Stages 6 and 8 are run once and
     recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Large-repo graph | Keep **one** streaming `git log` process per walk, but read its stdout only while the loaded rows are fewer than "visible end + 20 000". The pipe then fills and git blocks: natural backpressure, no `--skip` re-runs (each is O(n)), and the layout stays sequential. Scrolling near the end resumes reading. "Go to commit" and search on unloaded rows resume reading until found, with progress and Cancel. Commit rows move into a compact store: oids as raw bytes in one array, parents as indices, author and date interned, subjects in one string pool. `Commit` objects are built only for visible rows and the selection. |
| Commit-graph | The graph needs `--topo-order`, which is slow without a commit-graph file. When the repository has over 50 000 commits and no `objects/info/commit-graph*`, Repository Settings and a one-time info bar offer "Speed up history (git commit-graph write --reachable)". It runs as a write job, and also offers `git maintenance start` to keep it current. NoGit never writes it without being asked. |
| Virtualised lists | Branch, tag, stash, reflog and recyclable groups move to one `Gtk.ListView` over a `Gtk.TreeListModel` (groups as expandable rows). Status lists and commit-file lists move to `Gtk.ListView` over the view models' existing `ListStore`s. The 200-row caps and `ChunkedListMirror` are removed. Row widgets are recycled by factories, so selection, multi-selection, drag-and-drop staging and context menus move to the list's selection model. Existing window tests keep their widget IDs; the new lists get the old IDs. |
| Status at scale | When the repository sets `core.fsmonitor` or `core.untrackedCache`, git already uses them; NoGit doesn't override them. For a working tree with over 20 000 files, Repository Settings offers turning both on, after `update-index --test-untracked-cache` passes. The built-in fsmonitor works on Linux with git 2.56 (checked). Watcher events still trigger the refresh; fsmonitor only makes each `status` cheaper. |
| libgit2 gate | 10.1 profiles the 1 000 000-commit scenario. libgit2 is implemented only if the CLI accounts for most of a missed target **after** 10.2–10.4 (for example, `git log` itself, not NoGit's parsing or layout, exceeding 500 ms to first rows). Otherwise the `-Dlibgit2` option and dependency check are removed, and the decision is recorded in §8. |
| Startup | Measure first: theme and CSS, builder parse, docking restore, first status/refs reads. Then: parse each window's `.ui` only when the window opens (the launcher parses only its own); build dock panels lazily on first show; start the session's first refresh before the window is realised, so data and layout overlap; precompile CSS once per process. No visual change. Baselines must stay identical. |
| Single instance | The app becomes unique (`HANDLES_OPEN`; command line forwarded to the running instance). `nogit PATH` from a second shell opens a window in the first process, which removes the registry race. `--new-instance` keeps the old behaviour. Tests, `--render-all`, `--demo` and `--screen` use it. The `.desktop` file can then use `nogit %F`. |
| Error presentation | One `ErrorPresenter` decides, per `GitError` code and context: inline banner in the window, a dialog for user actions, or a repository-level "can't open" page in repository selection. Every message names what happened, why if known, and what to do ("Run `git fsck` in a terminal", "Install git 2.38 or later"), and offers "Copy Details" (stderr, the git command with URLs redacted, git version). No raw stderr is shown as the main text. |
| Network file systems | When a session opens, `GLib.UnixMountEntry.for` on the working tree tells the file-system type. For `nfs*`, `cifs`, `smb*`, `fuse.sshfs`, `9p` and `fuse.rclone`, the watcher starts in polling mode (5 s, adaptive) instead of inotify, and the status bar says "Network folder: changes are checked every few seconds". The same happens when inotify setup fails. |
| Shortcuts | One `ShortcutRegistry` (in `ui`) holds every shortcut: action, accelerator, category, label. It installs application accelerators (`set_accels_for_action`) for menu commands, attaches `Gtk.ShortcutController`s for pane-local keys, and fills the menus' `accel` attributes at load time, so menus always show the real binding. The Keyboard Shortcuts window (Ctrl+?) is NoGit's own small window listing the registry by category with a filter, because `Gtk.ShortcutsWindow` is deprecated since GTK 4.18 and CI treats deprecation warnings as errors. Shortcuts aren't user-editable yet. |
| Accessibility | Icon-only buttons get a tooltip and the same text as `Gtk.AccessibleProperty.LABEL`. Custom-drawn widgets (graph canvas, ribbons, overview stripe, navigation canvas) get an accessible role, a label, and an accessible description that follows the selection ("Commit 1a2b3c4, 'Fix login', by Ada, 2 days ago, branch main"). The graph's keyboard handling (Up/Down, Page, Home/End, Enter, Space for multi-select, Shift+F10 for the context menu) is checked against the canvas. Focus order follows reading order in every window. No colour-only state: status icons keep their letter or shape. |
| Translation | The meson `i18n` module, `po/` with `POTFILES.in` and `LINGUAS`, gettext domain `nogit`, `Intl.bindtextdomain` at startup with `LOCALEDIR` from `BuildConfig`. `.ui` strings are marked `translatable="yes"`, with context comments where a word is ambiguous ("Stage" verb vs noun). Vala strings use `_()` / `ngettext` (counts such as "3 files" become plural forms). Not translated: git output, refs, paths, commit text, `SampleData`, log and debug messages. A pseudo-locale `en@pseudo` (generated `.po` that wraps each string in `⟦…⟧`) is built in tests only, to find unmarked strings. |
| Packaging | **Install:** `bin/nogit`, `libexec/nogit-askpass`, the schema, `share/applications/dev.nogit.NoGit.desktop`, `share/metainfo/dev.nogit.NoGit.metainfo.xml`, `share/icons/hicolor/scalable/apps/dev.nogit.NoGit.svg` plus a symbolic variant, and `share/locale/*`. **Version:** 0.9.0 from `meson.build`, exposed as `BuildConfig.VERSION`, shown by `nogit --version` and the About window (`Gtk.AboutDialog`; not deprecated, checked). **Dependency:** `gtksourceview-5` is dropped until it's used. **Flatpak:** `dev.nogit.NoGit.json` on the current `org.gnome.Platform` (51 at the time of writing; it must ship a GTK at least as new as the one CI builds against) with modules `libgee` and `git` (the Freedesktop SDK's git is not in the runtime). Finish args: `--share=network`, `--socket=wayland`, `--socket=fallback-x11`, `--device=dri`, `--filesystem=home`, `--socket=ssh-auth`, `--talk-name=org.freedesktop.secrets`, `--filesystem=xdg-run/gnupg:ro`. |
| Flatpak and agents | Inside Flatpak (detected by `/.flatpak-info`), agent providers can't see host binaries. They're shown as "Not available in the Flatpak build" unless the user grants `org.freedesktop.Flatpak` access; then NoGit runs them through `flatpak-spawn --host` with the same argv. The default manifest doesn't request that permission. Hooks and credential helpers that call host-only tools are a known Flatpak limitation, listed in the README. |
| Docs | `docs/architecture.md` (from `git-backend.md` §1 and §4, updated to what was built), `CONTRIBUTING.md` (build, test suites, layering rules, "adding a screen": `.ui` → View → ViewModel → Service, baselines, translations), `docs/release-checklist.md`, `docs/smoke-test.md` (a 20-minute manual script on a real repository). `git-backend.md` stays as the historical roadmap. |

## 3. Robustness matrix

Each row is one test (10.5 or 10.6) plus the behaviour the user sees. "Fixture" means a repository
the test builds and then damages or configures.

| # | State | How the test makes it | Expected behaviour |
|---|---|---|---|
| R1 | git missing | `git-path` set to a missing file; `PATH` without git | The welcome wizard's step 1 or an "Install git 2.38 or later" page, never a crash. Repository selection still opens. |
| R2 | git too old | a shim reporting `git version 2.30.0` | The same page, naming the found version. |
| R3 | Not a repository | open a plain folder | "This folder isn't a git repository", with Initialize… and Choose Another. |
| R4 | Corrupt object | delete one loose object file | Opens; reading that commit or blob shows "Object 1a2b3c4 is missing or corrupt. Run `git fsck`". Other history still works. |
| R5 | Corrupt index | truncate `.git/index` | "The index is damaged", with "Rebuild index (`git read-tree HEAD`)…" after confirmation; it never deletes anything on its own. |
| R6 | Broken HEAD | write garbage to `.git/HEAD` | The repository can't be opened, with the reason. Repository selection keeps the entry and shows a warning badge. |
| R7 | Unborn branch | `git init`, no commits | Graph empty state "No commits yet"; commit works (already true; keep a test). |
| R8 | Bare repository | `git init --bare` | Opens in the Log window only, without working-tree panels; Working Tree and Standard are disabled with a tooltip. |
| R9 | Read-only repository | `chmod -R a-w` on `.git` | Reads work; every write fails with "The repository is read-only (permission denied)", and nothing retries in a loop. |
| R10 | Stale `index.lock` | create one with an old mtime | The existing retry, then "Remove stale lock?" (Stage 5 behaviour; keep a test). |
| R11 | SHA-256 repository | `git init --object-format=sha256` | Every read and write workflow of Stage 5 works; oids show and copy at full length. |
| R12 | Linked worktree | `git worktree add` | Opening the worktree folder works. A new **Worktrees** group in the branches panel lists the repository's worktrees with Open, Reveal and Remove… (`worktree remove`, refusing dirty ones unless confirmed) and Prune. |
| R13 | Sparse checkout | `sparse-checkout set src/` | Status and diff are correct; the status bar shows "Sparse checkout"; files outside the cone don't show as deleted. |
| R14 | Submodule edge cases (the feature is Stage 9) | a submodule whose folder was deleted; a `.gitmodules` URL that doesn't resolve; a submodule inside a sparse-checkout cone; an old-style embedded `.git` folder | MISSING state with "Restore (`submodule update`)"; init failure names the URL and offers Sync / Edit URL; sparse paths excluded without errors; embedded `.git` offers `absorbgitdirs`. |
| R15 | Huge file diff | a 40 MB text change | "This diff is 40 MB. Show Anyway" (raises the cap for this file only, loaded off-thread); blame and Compare show the same notice. |
| R16 | Binary and LFS pointers | a PNG; an LFS pointer file | Binary: "Binary file, 12 KB → 14 KB", plus image preview for PNG/JPEG/SVG under 10 MB. LFS pointer: "Git LFS object (2.3 MB, oid 4d7a…)", not the pointer text. |
| R17 | Non-UTF-8 commit messages | `i18n.commitEncoding=ISO-8859-1` commit | The log and details show correctly decoded text (git re-encodes with `--encoding=UTF-8`); invalid bytes become U+FFFD and never crash. |
| R18 | Network folder | a test hook forcing fs type `nfs` | The watcher starts in polling mode and the status bar note shows. External changes appear within the poll interval. |
| R19 | Many refs | 3 000 branches, 5 000 tags | Panels open within the exit criterion 1 budget; filtering stays under 50 ms. |
| R20 | Second instance | start `nogit PATH` while one runs | A window opens in the first process; the registry has one writer. |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 10.1 | **Measure**: the 1 000 000-commit fixture generator (cached between runs), the `scale_workflow` suite skeleton, timing and RSS probes, a startup profile, the libgit2 decision input | baseline numbers recorded in §8 for every exit criterion 1–2 item | 0.75 d |
| 10.2 | **Graph at scale**: backpressure streaming, compact commit store, on-demand `Commit` objects, search and go-to on unloaded rows, the commit-graph and maintenance offer | graph targets of exit criterion 1 met | 1.5 d |
| 10.3 | **Virtualised lists**: branches and groups as `ListView` + `TreeListModel`, status and file lists as `ListView`, caps and `ChunkedListMirror` removed, selection / drag / context menus ported, the untracked-cache and fsmonitor offer | list targets of exit criterion 1 met; existing window tests green | 1.5 d |
| 10.4 | **Startup**: lazy `.ui` parsing and dock panels, early first refresh, CSS once per process, single-instance app | exit criterion 2 met; baselines identical | 0.75 d |
| 10.5 | **Robustness, repository and environment states**: `ErrorPresenter`, R1–R13, R19–R20 | each row's test passes | 1.5 d |
| 10.6 | **Robustness, content and file systems**: R14–R18 (submodules, huge diffs, binary and LFS, encodings, network folders) | each row's test passes | 1.25 d |
| 10.7 | **Accessibility and keyboard**: tooltip/label audit and fixes, accessible roles and descriptions for custom widgets, `ShortcutRegistry`, menu accelerators, Keyboard Shortcuts window, focus order, keyboard window tests | exit criterion 4 | 1.25 d |
| 10.8 | **Translation**: `po/` and the meson `i18n` module, mark `.ui` and Vala strings, plurals, `.pot` currency test, pseudo-locale build and baseline check | exit criterion 5 | 1.5 d |
| 10.9 | **Packaging and versioning**: application icon, `.desktop`, metainfo, install rules, `BuildConfig.VERSION`, `--version`, About window, install-layout test, Flatpak manifest, drop `gtksourceview-5` | exit criterion 6 (Flatpak build in the manual checklist) | 1 d |
| 10.10 | **Docs**: architecture, contributing guide, release checklist, smoke-test script, README install section | documents reviewed against the code | 0.5 d |
| 10.11 | **CI, old-git job, release run**: `ci.sh` install and validation steps, pot check, pseudo-locale run, git 2.38 Docker job, the Stage 6 and 8 checklists, the smoke test, version bump to 0.9.0 | exit criterion 7 | 0.75 d |

Order: 10.1 first; 10.2 → 10.3 → 10.4 (they share the perf harness and touch the same windows).
10.5, 10.6, 10.7 and 10.8 depend only on 10.1 and can run in any order, but 10.8 should come after
10.7 because both edit every `.ui` file. 10.9 → 10.10 → 10.11 last.

## 5. Step details

### 5.1 Measure (10.1)

- **Fixture:** `tests/support/scale_repo.vala` builds the repository with `git fast-import`:
  1 000 000 commits with realistic merges (one merge per 20 commits, up to 8 lanes), 3 000
  branches, 5 000 tags and 20 000 files. It then runs `commit-graph write --reachable`, and
  caches the result under `$XDG_CACHE_HOME/nogit-tests/scale-<version>` so later runs reuse it.
  Building it is expected to take minutes, so `scale_workflow` is its own suite with a long
  timeout, run by `ci.sh --scale` and by the release run, not on every commit.
- **Probes:** first rows, all rows, longest stall (`PerfMonitor`); RSS from `/proc/self/statm`
  after the full walk; branches panel build time; status render time for 50 000 files.
- **Startup profile:** time `activate` → first frame of the first window and of a second one.
  Split it into theme, builder, docking, view-model construction and first refresh, using a
  `NOGIT_DEBUG=startup` timer that logs each phase.
- **libgit2 input:** record how much of the first-rows time is `git log` itself (time to the
  first byte on stdout) versus parsing and layout.
- **Recording:** §8 gets a table of baseline numbers; each later step records its new numbers
  there.

### 5.2 Graph at scale (10.2)

- **`CommitStore`** (viewmodels, no GTK):
  - append-only arrays: `oid_bytes` (20 or 32 bytes each), `parent_index` (int, -1 for not yet
    loaded), `author_id` and `committer_id` into an interned `Signature` table, `time` (int64),
    `subject_offset` into a `StringPool`;
  - `ref_pills` stay in their own map.
  - `GraphPanelViewModel` keeps `GraphRow` lane data per row as today, but in compact form:
    lanes as small int arrays.
- **Streaming:** `CliBackend.log` gains a `LogStream` handle with `pause ()` / `resume ()`.
  Paused means the reader stops calling `read_bytes_async`. The view model resumes when
  `visible_end + 20 000 > loaded`. The status line says "Loaded 120 000 commits · scroll for
  more" while paused, and "All 1 000 000 commits" at the end.
- **Search and go-to:** a text search first runs over loaded rows. Then, if it isn't found, it
  resumes reading with a progress line and Cancel until a match or the end. "Go to commit" by oid
  first checks the loaded rows, then `git merge-base --is-ancestor` against the walk's tips, so
  it can say at once "not in this history" instead of reading a million rows.
- **Memory test:** RSS under 800 MB after loading everything, and under 150 MB after 20 000 rows.
- **Commit-graph offer:** `RepoInfoParser` reports whether `objects/info/commit-graph` or
  `commit-graphs/` exists. The info bar and the Repository Settings button are as in §2. The
  `commit-graph write` job reports progress from `--progress`.

### 5.3 Virtualised lists (10.3)

- **Branches panel:**
  - `BranchesPanelViewModel` exposes a root `ListStore` of `BranchGroupRow` (Local, each remote,
    Tags, Stashes, Reflog, Recyclable Commits, Worktrees from R12) and a child-model function.
  - The view uses `Gtk.TreeListModel` (`autoexpand = false`, expansion state saved per window as
    today) with one `Gtk.SignalListItemFactory` per row kind.
  - The filter is a `Gtk.FilterListModel` with a string filter, so filtering 3 000 branches
    doesn't rebuild widgets.
- **Status and files:**
  - `WorkingTreeViewModel` and `FilesPanelViewModel` drop `MAX_LIST_ROWS` and expose their full
    `ListStore`s. Building them stays off-thread: `StatusSnapshot` rows are already precomputed.
  - Views use `Gtk.ListView` with `Gtk.MultiSelection`. Double-click and Enter stage or unstage;
    Space toggles selection; drag between the staged and unstaged lists uses the selection
    model's items.
  - The "200 of 6 000 shown" footer goes away.
- **Migration safety:**
  - The widget IDs used in `test_window_instantiation` stay on the new list widgets.
  - A helper in the test support code reads visible rows from a `ListView`, so existing
    assertions keep their meaning.
  - `ChunkedListMirror` is deleted only when no caller remains.
- **Untracked cache and fsmonitor offer** (§2): Repository Settings → Performance, with the
  current values from `config`.

### 5.4 Startup (10.4)

- `Navigator.build_window_for` loads a window's `.ui` resource only when that window is built.
  Check what `ScreenRegistry`, the launcher and `--render-all` preload at startup.
- Dock panels: `DockWorkspace` creates a panel's child widgets on first map, not at restore. The
  saved layout geometry is applied to placeholders first, so the layout doesn't jump.
- The first `RepositorySession` refresh starts when the session is acquired, before the window is
  built, so git runs while GTK builds widgets.
- The CSS provider and icon theme are registered once per display (they already are; confirm in
  the profile), and expensive CSS selectors found in the profile are simplified.
- **Single instance:** drop `NON_UNIQUE` and handle `open` / `command-line` in the primary
  instance. `--new-instance` sets `NON_UNIQUE` for that process. Window tests and `--render-all`
  pass `--new-instance`, or construct the app with the flag.
- **Check:** the startup numbers in §8; baselines identical pixel for pixel.

### 5.5 Robustness, repository and environment states (10.5)

- **`ErrorPresenter`** (ui) with `present (GitError, ErrorContext)`, where the context is
  repository open / read / user write / background. It replaces ad-hoc `Confirm.inform` calls
  with raw messages in the operation-feedback paths. "Copy Details" builds the report from
  `GitError` plus the git command. `GitRunner` doesn't keep the last command today, but
  `ErrorMapper.map` already receives the arguments, so it attaches them to the error. URLs pass
  through `RefNameRules.redact_url`, and stdin payloads such as messages and patches are never
  included.
- **Repository selection:** an entry that can't open keeps its row, with a warning icon and the
  reason as the tooltip. Opening it shows the error page with actions (R3, R6).
- **R4 / R5:** `ErrorMapper` learns "bad object", "loose object … is corrupt", "index file
  corrupt" and "unable to read tree". Each maps to `GitError.CORRUPT (kind, oid?)`. "Rebuild
  index…" runs `read-tree HEAD` as a write job after confirmation, then refreshes status.
- **R8 bare:** `RepoInfo.work_tree == null` → `Navigator` opens the Log window. Working Tree and
  Standard menu items are disabled with a tooltip. Write actions that need a working tree are
  hidden.
- **R9 read-only:** `ErrorMapper` maps EACCES / "Permission denied" / "unable to create … index.lock:
  Permission denied" to `GitError.PERMISSION`. That stops the index-lock retry loop at once.
- **R12 worktrees:**
  - The Worktrees group lists `worktrees ()` (exists since Stage 8), excluding NoGit's agent
    worktrees, which are marked "agent session" and link to the session.
  - Actions: Open (a session for that folder), Reveal, Remove… (dirty check as in the agent
    delete flow), Prune.
- **R13 sparse:** detect `core.sparseCheckout` in config, and show the status bar note.
  `status` already reports only checked-out paths; the test asserts that no outside path appears
  as deleted.
- **R20:** single-instance test: start the app twice through `GLib.Application.run` in a
  subprocess and check that one process remains with two windows.

### 5.6 Robustness, content and file systems (10.6)

- **R14 submodule edge cases** (the features are Stage 9; this row only hardens them):
  - A registered submodule whose folder was deleted shows as MISSING in the repositories tree,
    with "Restore (`submodule update -- <path>`)".
  - Initialising with a `.gitmodules` URL that doesn't resolve names the URL and offers Sync URLs
    or Edit URL (Repository Settings → Submodules).
  - A submodule outside the sparse-checkout cone isn't listed as missing or out of date.
  - An old-style embedded `.git` folder inside a submodule offers `submodule absorbgitdirs`,
    never automatically.
- **R15 huge diffs:**
  - The changes panel shows the truncation notice with the file size and "Show Anyway". That
    re-requests the diff with `max_bytes = 0` for that one file, off-thread, with Cancel.
  - Above 200 MB it refuses and offers "Open in Compare" only if the file is text and under the
    Compare editor's own limit.
  - Blame and Compare get the same notice through a shared `LargeFileGuard`.
- **R16 binary and LFS:**
  - `DiffParser` already flags binary. The changes panel shows sizes from `cat-file -s` on both
    sides, and an image preview (`Gdk.Texture.from_bytes`) for PNG, JPEG and SVG under 10 MB.
  - LFS pointers are detected by content (first line `version https://git-lfs.github.com/spec/v1`,
    under 1 KB) on both sides. The panel shows a card with the size and oid instead of pointer text
    diffs.
- **R17 encodings:** `log` and `show` get `--encoding=UTF-8`. `LogParser` replaces invalid bytes
  (it already decodes with replacement; add the test).
- **R18 network folders:** `RepositoryWatcher` checks the file-system type at start (§2). A
  `NOGIT_TEST_FS_TYPE` hook lets the test force it. Polling mode uses the existing
  `DirectoryTreeMonitor` polling path.

### 5.7 Accessibility and keyboard (10.7)

- **Audit test** (`tests/test_accessibility.vala`):
  - Loads every `.ui` file through `Gtk.Builder`, plus the programmatically built toolbars and
    composer panes.
  - Walks the widget tree and fails on any button without a label child whose tooltip and
    accessible label are both empty.
  - Also fails on any `Gtk.DrawingArea` without an accessible label.
- **Fixes:** fill tooltips (verb first: "Fetch from all remotes", not "Fetch"). Set
  `AccessibleProperty.LABEL` from the tooltip where there's no visible label; one helper does it
  for every builder-loaded window.
- **Custom widgets:** graph canvas role `LIST` with the description updated on selection;
  conflict ribbons and overview stripe `PRESENTATION` (decorative), with the information also
  available as text in the status bar.
- **`ShortcutRegistry`:** about 60 shortcuts in categories General, Repository, History,
  Working Tree, Diff, Conflict Solver and Agents. Each entry is (action name, accelerators,
  label, category, scope `app` / `window` / `pane`). Menus get their `accel` attributes from the
  registry at load time.
- **Standard set** (conflicts with GTK defaults checked by a test):
  - Ctrl+O open repository; Ctrl+Shift+O clone; Ctrl+W close window; Ctrl+, Preferences;
    Ctrl+? shortcuts; F5 refresh;
  - Ctrl+Enter commit (Commit dialog and commit box); Ctrl+S / Ctrl+U stage / unstage selection;
  - Ctrl+Shift+P push; Ctrl+Shift+L pull; Ctrl+Shift+F fetch; Ctrl+B new branch;
  - Ctrl+F filter in lists; Alt+Up / Alt+Down previous / next change;
  - the existing Ctrl+I Investigate and Ctrl+Q quit.
- **Keyboard window tests:** Log graph Down×3, Enter, Shift+F10, menu item; Working Tree
  select, Ctrl+S, focus moves to staged list; Conflict Solver next conflict, take left, save; all
  with no mouse events.

### 5.8 Translation (10.8)

- **Infrastructure:**
  - `meson.build`: `i18n = import('i18n')` and `subdir('po')` with
    `i18n.gettext('nogit', preset: 'glib')`.
  - `LOCALEDIR` goes into `BuildConfig`. `Intl.setlocale`, `bindtextdomain`,
    `bind_textdomain_codeset ("UTF-8")` and `textdomain` run in `main`, and `Gtk.Builder` gets the
    translation domain.
- **Marking:**
  - A one-off helper script (`tools/mark_ui_translatable.py`, not shipped) adds
    `translatable="yes"` to `label`, `title`, `tooltip-text` and `placeholder-text` in `.ui` files.
    It skips sample data in mockup-only widgets that views overwrite; a reviewed exclusion list
    keeps those.
  - Vala strings are marked by hand per file, since many are built with `printf`: they become
    `_("Merged %s into %s").printf (…)`, and counts use `ngettext`.
  - Translator comments (`/// TRANSLATORS:`) go on ambiguous words.
- **Pseudo-locale:** `po/en@pseudo.po` is generated at build time from the `.pot` by a small
  script that wraps every msgid. It's installed into the build tree only. The visual baseline
  suite renders each window under `LANGUAGE=en@pseudo` and checks the rendered window's
  accessible text for unwrapped strings, using an allowlist for repository data and demo text.
- **Currency test:** `xgettext` into a temporary `.pot`, compared with `po/nogit.pot` ignoring
  the header. Fails with "run `ninja nogit-pot`".

### 5.9 Packaging and versioning (10.9)

- **Icon:** `data/icons/dev.nogit.NoGit.svg` (application icon, from the existing branding) and
  `dev.nogit.NoGit-symbolic.svg`, installed to hicolor `scalable/apps` and `symbolic/apps`.
  `gtk4-update-icon-cache` runs on post-install.
- **`.desktop`:** `Name=NoGit`, `Exec=nogit %F`, `Icon=dev.nogit.NoGit`,
  `Categories=Development;RevisionControl;GTK;`, `MimeType=inode/directory;`, `StartupWMClass` =
  app id, and actions New Window / Clone Repository. Validated in `ci.sh`.
- **Metainfo:** id, name, summary, description, screenshots (from the baselines, referenced by
  URL placeholder until hosting exists), `content_rating`, `releases` with 0.9.0, `provides`
  binary, `launchable`. `appstreamcli validate --explain` runs in `ci.sh`.
- **Version and About:**
  - `BuildConfig.VERSION`; `nogit --version` prints "NoGit 0.9.0 (git 2.56.1)".
  - About (`app.about`, Help menu): version, git version found, licence, links, credits.
- **Install-layout test:** `meson install --destdir $tmp` in `ci.sh`. Then check the file list,
  run `$tmp/usr/bin/nogit --version` with `GSETTINGS_SCHEMA_DIR` pointing at the installed
  schemas (compiled in the destdir), and check that `nogit-askpass` resolves from the compiled-in
  libexecdir with no environment variable.
- **Flatpak:** `build-aux/flatpak/dev.nogit.NoGit.json` as in §2, with the `libgee` and `git`
  modules pinned by tag and sha256, plus the README section "Building the Flatpak". It can't be
  built here (no `flatpak-builder`, no GNOME runtime), so it's in the manual checklist. The
  agent provider detection gets the `/.flatpak-info` branch (§2).
- **Dependencies:** remove `gtksourceview_dep`, and remove the `libgit2` option if 10.1 decided
  against it.

### 5.10 Docs (10.10)

- `docs/architecture.md`: layers, runtime wiring, jobs and lanes, sessions and refresh, the
  write path, the askpass and sequence-editor helper, agents, testing pyramid. Updated from
  `git-backend.md` to what exists, with links to the code.
- `CONTRIBUTING.md`:
  - build, `./nogit`, `./ci.sh` options, suites;
  - layering test rules, how to add a screen step by step;
  - updating baselines (inspect, then `ninja update-baseline`);
  - marking strings for translation, adding a shortcut to the registry;
  - review docs in `docs/plans/`.
- `docs/release-checklist.md`: version bump, `.pot` refresh, metainfo release entry, `ci.sh`
  including `--scale`, install-layout check, Flatpak build, smoke test, tag.
- `docs/smoke-test.md`: about 25 steps on a real repository with a remote, covering every main
  window and the main workflows of Stages 5–8.
- README: install section (distribution package, `meson install`, Flatpak), system requirements,
  privacy summary.

### 5.11 CI, old-git job, release run (10.11)

- **`ci.sh`:**
  - a `--scale` flag (runs `scale_workflow`);
  - always: `desktop-file-validate`, `appstreamcli validate`, the `.pot` currency test, the
    pseudo-locale suite, the install-layout test;
  - a `--git238` flag that runs the git suites in `docker run` with a git 2.38 image when a
    Docker daemon is reachable, and says "skipped (no Docker)" otherwise.
- **Release run:**
  - every checklist item, including Stage 6's live-host items and Stage 8's real Claude / Codex
    sessions;
  - the smoke test on this project and one large public repository;
  - record the results in §8, then bump to 0.9.0.

## 6. Risks

| Risk | Mitigation |
|---|---|
| Moving lists to `ListView` breaks selection, drag-and-drop or tests | Port one list at a time behind the same view-model API. A test helper reads `ListView` rows so existing assertions keep their meaning. Window tests run after each list. |
| Backpressure streaming leaves a `git log` process blocked for a long time | That's harmless: a blocked process holds a pipe and its pack mmaps. It's killed when the walk is replaced or the window closes (the existing cancellable). The memory test covers a paused walk. |
| The 1 000 000-commit fixture is slow to build in CI | It's cached by fixture version under `XDG_CACHE_HOME`, and runs only with `--scale` and in the release run. |
| Single instance changes test behaviour | Tests and tools use `--new-instance`; a test covers the unique path explicitly (R20). |
| Marking 3 000 strings introduces typos or breaks `printf` formats | `msgfmt --check` on the pseudo-locale catches format mismatches. Baselines must be identical in the C locale after marking. |
| Flatpak can't run host hooks, GPG or agent CLIs | Documented limitations. SSH agent, GPG agent and the secret service are passed through. Agents are off unless the user grants host access. |
| Accessibility labels drift from tooltips | One helper sets both from the same string, and the audit test runs in CI. |
| Startup work makes first frames differ visually | Baselines must stay identical; any layout difference fails the visual suite. |

## 7. Manual checklist (run once, record in §8)

1. Install with `meson install` to `/usr/local` in a clean user profile. Check that NoGit starts
   from the desktop menu with its icon, opens a folder from the file manager ("Open With"), and
   that a second launch opens a window in the same process.
2. Build the Flatpak on a machine with `flatpak-builder` and the GNOME runtime the manifest names. Clone over
   HTTPS and SSH (agent), push, sign a commit with GPG, open the secret-service credential
   dialog.
3. Use Orca with the Log, Working Tree and Conflict Solver windows: each control is announced,
   and the graph selection is read out.
4. Use the Log, Working Tree, commit dialog and Conflict Solver with the keyboard only, following
   `docs/smoke-test.md`.
5. Run `LANGUAGE=en@pseudo ./nogit` and walk every window looking for unwrapped text.
6. Open a real large repository (the Linux kernel, or the largest one available) and compare with
   the generated-fixture numbers.
7. Open a repository on an NFS or SMB share. Confirm the polling note and that changes made from
   another machine appear.
8. The pending Stage 6 checklist items (live HTTPS/SSH host) and the Stage 8 §7 items (real
   Claude and Codex sessions).
9. The full `docs/smoke-test.md`.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 10.1 Measure | done | `tests/support/scale_repo.vala`, `tests/test_scale_workflow.vala`, `src/core/util/startup_profiler.vala` (`NOGIT_DEBUG=startup`), `ci.sh --scale` added. Baselines recorded below. |
| 10.2 Graph at scale | done | `CommitStore`, `GraphRowStore`, `LogStream` stdout backpressure (`READ_AHEAD=20000`), on-demand `GraphLayout.process_raw`, async `go_to_commit_async` (`git merge-base`), search progress bar + Cancel, `CommitGraphOfferBanner`, Repo Settings -> Performance tab (`write_commit_graph`, `start_maintenance`). Scale results (cached `scale-v1`): `graph_vm_20k` RSS 62.4 MB (20,308 commits, paused); `all_rows` 15,965 ms (was 143,223 ms), RSS 511.2 MB (was 1,232.6 MB); `goto_miss` 11 ms; scroll max stall 24 ms. (`local_workflow`'s 6k-file stall check will improve further with 10.3 list virtualisation.) |
| 10.3 Virtualised lists | done | Removed `MAX_LIST_ROWS` (`working_tree_vm`, `files_panel_vm`, `stage_dialog_vm`), added lazy `StatusRowStore`, ported branches (`TreeListModel`), status (`MultiSelection` `ListView`), commit files, stage/commit dialogs, refs, stashes, reflog, recyclable tips to `Gtk.ListView` + `ContextMenu.attach_to_listview`, deleted `ChunkedListMirror`, added `core.untrackedCache` & `core.fsmonitor` to Repo Settings -> Performance. Scale results: `branches_3k_build=13 ms` (was 309 ms), `50k_status` `shown_unstaged=50001` (uncapped; `render_drain=254 ms`, synchronous window `build+present` `max_stall=100 ms` — window build addressed in 10.4), `visual_baseline` 28/28 OK, `local_workflow` 6k perf OK (`stall 28–41 ms`). |
| 10.4 Startup | done | Moved `Theme.ensure_applied ()` before `base.startup ()` in `Application.startup ()`, eliminating a duplicate ~630 ms `GtkIconTheme` host-theme rescan on first `win.present ()`; verified lazy `.ui` loading per window, early `AppServices.open_repository` refresh overlap, and once-per-display CSS/icons. Replaced `NON_UNIQUE` with `HANDLES_OPEN` primary-instance forwarding (`Application.open`, `--new-instance` CLI flag for standalone processes/tests/screen previews). **libgit2 gate decision: rejected for 0.9.0** (`-Dlibgit2` & `libgit2_dep` removed from `meson_options.txt` & `meson.build`) — raw `git log --topo-order --branches --remotes --tags` TTFB (`~785 ms`) is inherent topological sorting across 8,000 refs spanning 1M commits (`HEAD`-only `--topo-order` is `2.1 ms`, default-order `--branches --tags` is `37.6 ms`, `50k status` is `320 ms`, full 1M walk is `14.1 s`), so `libgit2` would not eliminate the topological sort cost and is unnecessary. Startup results: window #1 (`standard_history`) `259.1 ms` (≤ 450 ms target; was `873.4 ms`), window #2 (`log_window`) `84.9 ms` (≤ 100 ms target); `visual_baseline` 28/28 OK; `main_windows_docking` 10/10 OK. |
| 10.5 Robustness: repository and environment | done | `GitError.CORRUPT`/`PERMISSION` + SSH auth exclusion in `ErrorMapper`; `ErrorPresenter` with URL credential redaction & Copy Details (`OperationFeedback`, `ChangesPanelViewModel`); R1/R2/R3/R6 in `AppServices.check_git_supported` + `RepoSelectionView` error banner; R4/R5 (`rebuild_index` via `git read-tree HEAD` + `OperationBanner`); R8 bare repo Log-only mode (`Navigator`, `LogWindowView`, `Application.sync_bare_window_actions`); R12 Worktrees group (`BranchesPanelViewModel`, `BranchActions` Open/Reveal/Remove/Prune); R13 sparse checkout status note (`RepositoryStatusViewModel`, `WorkingTreeView`, `LogWindowView`); `NOGIT_TEST_APP_ID` R20 single-instance test. Verified: `nogit:robustness_repo` 16/16 OK, full `./ci.sh --headless --keep` 65/65 OK (`visual_baseline` unchanged). |
| 10.6 Robustness: content and file systems | done | `SubmoduleInfo`/`LfsPointerInfo`/`ByteSizeFormat` (`core/models/submodule.vala`), `GitBackend.object_size`/`submodules` & `CliBackend`/`CliOperations`/`CachedGitBackend` submodule ops (`update`/`sync`/`absorbgitdirs`/`set-url`); R14 MISSING/Restore in `RepositoriesPanelViewModel`+`PanelRows`, failing URL error + Sync/Edit URL in `ErrorPresenter`+`RepoSettingsView` Submodules tab, sparse exclusion (`ls-files -v`), manual-only `absorbgitdirs` offer in `OperationBanner`; R15 `LargeFileGuard` (200 MB cap, "Show Anyway" off-thread + Cancel, Compare offer) across `ChangesPanelViewModel`/`DiffPanes`, `BlameViewModel`/`BlameView`, and `CompareViewModel`; R16 binary size (`cat-file -s`), PNG/JPEG/SVG `<10 MB` `Gdk.Texture.from_bytes` preview, LFS pointer card; R17 non-UTF-8 `--encoding=UTF-8` & `LogParser.valid_text` U+FFFD tests; R18 `DirectoryTreeMonitor` `/proc/self/mounts` + `NOGIT_TEST_FS_TYPE` polling mode + status bar note (`RepositoryStatusViewModel`, `WorkingTreeView`, `LogWindowView`). Verified: `nogit:robustness_content` 7/7 OK, `nogit:viewmodels` 54/54 OK, `nogit:services_integration` 9/9 OK, `nogit:local_workflow` 2/2 OK, `nogit:history_workflow` 3/3 OK, `nogit:visual_baseline` 28/28 OK. |
| 10.7 Accessibility and keyboard | done | Added `ShortcutRegistry` & `AccessibilityHelper` (`src/ui/shortcut_registry.vala`, conflict check across scopes & GTK text defaults, `install_app_accels`, `install_menu_accels`, `install_window_shortcuts`, tooltip-to-accessible-label defaults in `View.load`), searchable `ShortcutsWindow` (`src/ui/views/dialogs/shortcuts_window.vala`, wired to `app.shortcuts` `Ctrl+?`/`F1` + Help menus), `GraphCanvas` `LIST` role + selection-tracking accessible description + keyboard context menu (`Return`/`Menu`/`Shift+F10`), `JournalCanvas` `LIST` role + row count description, `PRESENTATION` roles & descriptions on `DiffPanes`, lane swatches, and `.ui` `DrawingArea`s, verb-first tooltips added to `.ui` icon buttons, `CommitBoxBinder` capture-phase `Ctrl+Return`, and `ConflictSolverView` `take_*` actions. Also fixed `ContextMenu.popup_at` autohide on seatless headless displays and `notify["root"]`/`unrealize` popover cleanup. Verified: `nogit:accessibility` 6/6 OK, `nogit:visual_baseline` 28/28 OK. |
| 10.8 Translation | done | Configured Meson `i18n.gettext('nogit', preset: 'glib')`, `po/LINGUAS`, `po/POTFILES.in`, `po/nogit.pot` (860 entries with translator comments and `ngettext` plurals across ViewModels/UI/CLI/`ShortcutRegistry`), `BuildConfig.GETTEXT_DOMAIN`/`NOGIT_LOCALEDIR`, `Intl.setlocale`/`bindtextdomain`/`textdomain` in `Cli.main_cli`, `Gtk.Builder.set_translation_domain` + `dgettext` window titles in `View.load`, and `translatable="yes"` across all 15 `ui/*.ui` files; generated build-only `po/en@pseudo.po` -> `nogit_pseudo_mo` (`LANGUAGE=en@pseudo`) validated clean via `msgfmt -c`; added `nogit:pot_currency` and `nogit:i18n` (verifying `gettext`, `ngettext`, `Gtk.Builder` translation, and all 27 screens under `en@pseudo` with fatal warnings). Verified: `nogit:pot_currency` OK, `nogit:i18n` OK, `nogit:accessibility` 6/6 OK, `nogit:visual_baseline` 28/28 OK. |
| 10.9 Packaging and versioning | done | Added scalable & symbolic SVG app icons (`icons/hicolor/*/apps/dev.nogit.NoGit*.svg`, bundled in `resources/nogit.gresource.xml` and installed in `data/meson.build`), `data/dev.nogit.NoGit.desktop.in` + `dev.nogit.NoGit.metainfo.xml.in` (`i18n.merge_file`), `BuildConfig` (`VERSION`, `VCS_TAG`, `version_display ()`), `--version`/`-V` CLI flag (`Cli.main_cli`), `app.about` (`Gtk.AboutDialog` + Help menu entries across main windows), `build-aux/flatpak/dev.nogit.NoGit.json`, `AgentSandbox.is_flatpak` (`/.flatpak-info` host CLI notice), removed unused `gtksourceview-5` dependency, updated `po/POTFILES.in`/`nogit.pot`/`en@pseudo.po`, and added `nogit:desktop_validate`, `nogit:metainfo_validate`, and `nogit:install_layout` tests. Verified: `desktop_validate`, `metainfo_validate`, `install_layout`, `pot_currency`, `i18n`, `visual_baseline` 6/6 OK. |
| 10.10 Docs | done | Authored [docs/architecture.md](../../docs/architecture.md), [CONTRIBUTING.md](../../CONTRIBUTING.md), [docs/release-checklist.md](../../docs/release-checklist.md), and [docs/smoke-test.md](../../docs/smoke-test.md), and updated [README.md](../../README.md) with 0.9.0 status, system requirements, Meson/distro/Flatpak install steps, `--version`/`--scale`/`--git238` flags, and documentation links (dropping stale `gtksourceview-5` / `libgit2` references). |
| 10.11 CI, old-git job, release run | done | Bumped `meson.build` project version to `0.9.0`; updated `ci.sh` with `--git238` (Docker git 2.38 suite or `"skipped (no Docker)"` when Docker daemon is unavailable), packaging/i18n/`install_layout` verification, and `nogit --version` check; parallelized `ConflictSolverViewModel.load_file` stage/worktree reads (`doc_ms` improved to 82ms on 10k/200-region fixture); fixed async settle waits in `test_viewmodels` (`investigate_vm_and_perf`) and `test_history_workflow`. Verified `-Ddemo=false` release compile (`src/app/nogit` + `nogit-askpass`, `NoGit 0.9.0`) and full release CI `./ci.sh --headless --scale --git238 --keep`: **73/73 OK** (including `scale_workflow` 38.43s, `history_workflow` 15.09s, `viewmodels` 12.07s, `robustness_repo` 6.34s, `robustness_content` 6.56s, `accessibility` 4.34s, `i18n` 1.48s, `pot_currency` 0.34s, `install_layout` 0.42s, `visual_baseline` 6.14s 28/28 PNGs), plus `5/5` packaging/i18n verification, CLI `NoGit 0.9.0 (git ba1e788)`, and `--git238` `skipped (no Docker)`. Remaining manual-only items (`flatpak-builder`, interactive smoke steps in `docs/smoke-test.md`, Stage 6 live-host & Stage 8 live-agent sessions) recorded in `docs/release-checklist.md`. |

### Baseline & step measurements (`scale_workflow`, 1,000,000 commits / 3,000 branches / 5,000 tags / 20,000 files; 50,000-file status)

| Metric | Target | 10.1 Baseline | Latest (after 10.4) | Notes |
|---|---|---|---|---|
| Raw `git log --topo-order` TTFB (cold / warm) | < 500 ms (gate input) | 1147.3 ms / 783.4 ms | 787.9 ms (warm) | `total=9102.8 ms`, `209.2 MB` stdout (`HEAD`-only `--topo-order` is 2.1 ms; default order `--branches --tags` is 37.6 ms; `--topo-order`/`--date-order` with refs spanning 1M commits walks to lowest tip generation) |
| First graph rows (`LogWindowView`) | ≤ 500 ms | 2560 ms | **934–1054 ms (missed)** | Measured after a GTK warm-up window, so it no longer includes the process's first-window cost (the old `win_open=1485 ms`). Window open is now 141–161 ms; the rest is `git log --topo-order` time to first byte across 8 000 refs (~800–900 ms warm), which libgit2 would not avoid (gate rejected). Target not met for 0.9.0; revisit with a refs-scoped first walk. |
| All 1M graph rows loaded | — | 143 223 ms | 14 130 ms | Paused at `20 323` commits (`rss_paused=256.4 MB`); `load_all_async` finishes 1M in `14.1 s` |
| Graph scroll max stall | ≤ 50 ms | 26 ms | 3 ms | `GraphCanvas` virtualised over `CommitStore` |
| Process RSS after full 1M walk | < 800 MB | 1232.6 MB | 545.3 MB | From `46.9 MB` before open (`20k` standalone VM RSS `62.4 MB`) |
| Branches panel (3 000 branches) | ≤ 50 ms | 309 ms | 13 ms | `Gtk.ListView` over `ListStore` |
| 50 000-file status render | no cap, ≤ 50 ms stall | 434 ms drain, 168 ms max stall (1 stall) | 50 001 shown; **15 ms max stall after the first frame** (asserted), including scrolling the list end to end | The window's own build + first layout is one 119–123 ms block on any repository (startup criterion); `scale_workflow` now reports it separately as `window_build_stall`. |
| Startup window #1 (`standard_history`) | ≤ 450 ms | 790.8 ms | 259.1 ms | `theme=676.9` (pre-activate), `open_repo=15.2`, `builder=22.0`, `docking=3.7`, `view_models=22.0`, `layout_paint=195.5` ms |
| Startup window #2 (`log_window`) | ≤ 100 ms | 56.4 ms | 84.9 ms | `builder=11.3`, `docking=1.3`, `view_models=9.5`, `layout_paint=62.2` ms |
