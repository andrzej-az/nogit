# NoGit → Working Git Client: Backend, Refactor & Integration Plan

**Date:** 2026-12-03
**Workspace:** `/home/az/Projects/az/smartgit`
**Current state:** Vala 0.56 + GTK 4.24 + Meson UI mockup suite. 23 screens (15 `.ui` files),
dockable main windows with JSON layout persistence, Cairo renderers, ~1500 lines of hard-coded
`SampleData`, CLI `--list / --screen / --render-all`, 5 `GLib.Test` suites. No git logic yet.
The folder is **not a git repository** yet.

---

## 0. Summary

| Decision | Choice | Why |
|---|---|---|
| Architecture | **MVVM + layered core** (Model → Git backend → Services → ViewModels → Views) with a **Command/Job** pattern for every write operation | GTK 4 / GObject is built for MVVM: properties + `notify`, `bind_property`, `GLib.ListModel`, `GLib.ActionGroup`. Plain MVVM is not enough for a git client: ops are long-running, must be serialised per repository, cancellable and report progress, so a Job layer is added under the ViewModels. |
| Git access | **`git` CLI first** (`GLib.Subprocess`, porcelain/NUL-separated formats) behind a `GitBackend` interface; an optional **libgit2 read adapter** later, only where profiling shows it is needed | The CLI honours user config, hooks, credential helpers, GPG/SSH signing, LFS, sparse checkout, worktrees, `rebase -i` exactly like the terminal. libgit2 1.9.7 is installed but has no Vala vapi (and no `libgit2-glib` on the system); hand-writing bindings up front is a cost with no early payoff. |
| Language/stack | Stay on **Vala + GTK 4 + Meson** | Existing code, tests and build already work. Add `gtksourceview-5` (installed, 5.22) for diff/blame/editor text, `libsecret-1` (installed) for credentials. |
| Demo data | Keep `SampleData`, move it into a **`FakeGitBackend`** | `--render-all`, visual checks and all ViewModel tests keep running with no real repo. The mockups become the demo mode of the real app. |
| UI assets | `.ui` widget IDs are kept as the contract between View and ViewModel | Existing `test_window_instantiation` assertions on IDs keep guarding the layout during the refactor. |

> **Branding (done 2026-12-03):** the product is **NoGit**. App ID `dev.nogit.NoGit`, GResource
> prefix `/dev/nogit/NoGit`, Vala namespace `NoGit`, executable and wrapper `nogit`, env vars
> `NOGIT_LAYOUT_DIR` / `NOGIT_LOG_LAYOUT_PATH`, config dir `$XDG_CONFIG_HOME/nogit`, stylesheet
> `styles/nogit-dark.css`, resources `resources/nogit.gresource.xml`. The former "DeepGit" tool is
> now **Investigate** (`investigate` screen, `ui/tool_investigate.ui`, `investigate_*` widget IDs).
> Still to do: the internal `sg-`/`sg_` CSS-class, colour and icon-name prefixes (not visible to
> users), the project folder name, and the historical specs/plans in `docs/archive/superpowers/`.

---

## 1. Target architecture

### 1.1 Layers and dependency rule

```text
┌──────────────────────────────────────────────────────────────────────────┐
│ app/        Application, Navigator, CLI, startup flow                     │  depends on everything
├──────────────────────────────────────────────────────────────────────────┤
│ ui/         Views (window/dialog classes), docking, renderers, widgets,   │  GTK 4, gtksourceview
│             list-item factories, theme                                    │
├──────────────────────────────────────────────────────────────────────────┤
│ viewmodels/ One ViewModel per screen/panel + row ViewModels               │  GLib/Gio/Gee only (no Gtk)
├──────────────────────────────────────────────────────────────────────────┤
│ services/   RepositoryRegistry, RepositorySession, JobQueue, Settings,    │  GLib/Gio/Gee, libsecret
│             Watcher, AgentService, InvestigateService                     │
├──────────────────────────────────────────────────────────────────────────┤
│ git/        GitBackend interface, CLI implementation, parsers, ops,       │  GLib/Gio/Gee
│             graph layout, askpass                                         │
├──────────────────────────────────────────────────────────────────────────┤
│ core/       Domain models (immutable), errors, async utilities            │  GLib/Gio/Gee
└──────────────────────────────────────────────────────────────────────────┘
fixtures/   SampleData + FakeGitBackend (implements git/GitBackend)          used by tests + --demo
```

Rules (enforced by Meson: each layer is its own `static_library` and only links the layers below):

1. `core`, `git`, `services`, `viewmodels` **never** import `Gtk`. They are testable headless
   (no display needed) — the biggest testability win over the current code.
2. Views only talk to ViewModels. ViewModels only talk to Services. Only `git/` spawns `git`.
3. Domain models carry raw data (`Oid`, `GLib.DateTime`, `Signature`). Presentation
   (relative age, initials, lane colour, CSS class, "3 ahead, 1 behind") lives in row ViewModels.
4. All I/O is `async` + `GLib.Cancellable`. Nothing blocks the main loop.

### 1.2 Why MVVM fits here (and what is added on top)

- **ViewModel = `GLib.Object`** exposing properties (`subject`, `busy`, `can_commit`), `GLib.ListModel`s
  (`commits`, `files`, `branches`) and a `GLib.SimpleActionGroup` (commands).
- **View** binds once: `vm.bind_property("x", widget, "y", SYNC_CREATE)`,
  `list_view.model = new Gtk.SingleSelection(vm.commits)`, `window.insert_action_group("repo", vm.actions)`.
  The `.ui` menus already use `action-name` — they keep working once the action groups are inserted.
- **Commands** are `GLib.SimpleAction`s whose `enabled` is bound to ViewModel state, so menu items,
  toolbar buttons and shortcuts get correct sensitivity for free.
- **Additions over plain MVVM:**
  - `RepositorySession` — single source of truth per open repo (refs, HEAD, status, config, in-progress
    operation). Several windows/ViewModels for one repo share one session, so the Log window, Working
    Tree window and Standard window stay consistent.
  - `JobQueue` — every mutating op is a `Job` (Command pattern): serialised per repo, cancellable,
    progress-reporting, and it triggers a targeted session refresh when it finishes.
  - `Navigator` — opens screens by id + args, owns window lifetime (replaces the static
    `WindowLoader.build_screen` switch and the `get_data("sg-…")` lookups).

Alternatives considered: **MVU/Elm-style** (single store + reducers) — elegant but fights
GObject bindings and needs a diffing layer GTK does not have; **MVP** — more boilerplate per screen,
no data binding. MVVM + services is the idiomatic GNOME pattern (Builder, gitg-style apps).

### 1.3 Module / directory structure

```text
smartgit/
├── meson.build                      # root: deps, subdir() per layer, resources, app executable
├── meson_options.txt                # -Dlibgit2=disabled|enabled, -Ddemo=true
├── data/
│   ├── <app-id>.gschema.xml         # preferences (GSettings)
│   ├── <app-id>.desktop.in
│   └── <app-id>.metainfo.xml.in
├── resources/nogit.gresource.xml
├── ui/ styles/ icons/               # unchanged assets (IDs = contract)
├── src/
│   ├── core/
│   │   ├── meson.build              # libnogit-core
│   │   ├── errors.vala              # errordomain GitError { NOT_A_REPO, CONFLICT, AUTH, NETWORK, LOCKED, ABORTED, PARSE, FAILED }
│   │   ├── oid.vala                 # Oid (40/64-hex, short form, equality/hash)
│   │   ├── models/
│   │   │   ├── repo_info.vala       # path, git_dir, worktree, is_bare, head, state (MERGING/REBASING/…)
│   │   │   ├── signature.vala       # name, email, DateTime
│   │   │   ├── commit.vala          # oid, parents[], author, committer, subject, body, refs (filled by service)
│   │   │   ├── ref.vala             # Ref { full_name, kind (LOCAL/REMOTE/TAG/STASH/OTHER), target, upstream, ahead, behind }
│   │   │   ├── remote.vala
│   │   │   ├── status.vala          # StatusEntry { path, orig_path, index_state, wt_state, conflict_kind, submodule }
│   │   │   ├── diff.vala            # FileDiff { old/new path, mode, binary, hunks[] }, Hunk, DiffLine
│   │   │   ├── blame.vala           # BlameHunk { oid, orig_path, orig_line, final_line, n_lines }, BlameLine
│   │   │   ├── stash.vala, reflog.vala, tag.vala, worktree.vala, submodule.vala
│   │   │   ├── conflict.vala        # 3-way stage blobs (:1 base, :2 ours, :3 theirs)
│   │   │   └── rebase_plan.vala     # TodoItem { action (pick/reword/edit/squash/fixup/drop), oid, subject }
│   │   └── util/
│   │       ├── async_util.vala      # run_in_thread<T>(), idle helpers
│   │       ├── debouncer.vala
│   │       └── cancellable_scope.vala
│   ├── git/
│   │   ├── meson.build              # libnogit-git
│   │   ├── git_backend.vala         # interface GitBackend (read API) + interface GitOperations (write API)
│   │   ├── cli/
│   │   │   ├── git_runner.vala      # Subprocess launcher: env, cwd, stdin, NUL streaming, cancellation (SIGTERM→SIGKILL), timing log
│   │   │   ├── cli_backend.vala     # implements GitBackend via runner + parsers
│   │   │   ├── cli_operations.vala  # implements GitOperations
│   │   │   └── progress_parser.vala # "Receiving objects:  42% (…)" → fraction + phase
│   │   ├── parsers/
│   │   │   ├── status_v2_parser.vala   # `git status --porcelain=v2 -z --branch`
│   │   │   ├── log_parser.vala         # `git log -z --format=%H%x00%P%x00…` (streaming)
│   │   │   ├── refs_parser.vala        # `git for-each-ref --format=…` (+ ahead/behind via %(upstream:track))
│   │   │   ├── diff_parser.vala        # unified diff → FileDiff/Hunk/DiffLine (+ rename/binary/mode)
│   │   │   ├── blame_parser.vala       # `git blame --porcelain` / `--incremental`
│   │   │   ├── reflog_parser.vala, stash_parser.vala, config_parser.vala (`git config -z --list`)
│   │   │   └── conflict_parser.vala    # `git ls-files -u -z` + `git cat-file --batch`
│   │   ├── graph/
│   │   │   ├── graph_layout.vala       # lane assignment (incremental, streaming-friendly)
│   │   │   └── graph_row.vala          # per-row: lane of node, incoming/outgoing edges, colour index
│   │   ├── patch/
│   │   │   └── patch_builder.vala      # build partial patches for hunk/line staging → `git apply --cached`
│   │   ├── auth/
│   │   │   ├── askpass_main.vala       # tiny `nogit-askpass` binary (GIT_ASKPASS / SSH_ASKPASS)
│   │   │   └── askpass_server.vala     # app-side D-Bus (or unix socket) endpoint answering prompts
│   │   └── libgit2/ (optional, Stage 10) # hand-written minimal vapi + read adapter
│   ├── services/
│   │   ├── meson.build              # libnogit-services
│   │   ├── repository_registry.vala # known repos, groups, favourites, recent (persisted JSON)
│   │   ├── repository_session.vala  # per-repo state + signals: refs_changed, status_changed, head_changed, state_changed
│   │   ├── session_manager.vala     # path → session (ref-counted, shared across windows)
│   │   ├── repository_watcher.vala  # GFileMonitor on .git (HEAD, refs, index, *_HEAD) + worktree, debounced
│   │   ├── job_queue.vala           # Job, JobProgress, per-repo serial queue, history for status bar
│   │   ├── jobs/                    # CommitJob, FetchJob, PullJob, PushJob, MergeJob, RebaseJob, CherryPickJob,
│   │   │                            # RevertJob, StashJob, BranchJob, TagJob, CheckoutJob, StageJob, DiscardJob, CloneJob …
│   │   ├── commit_cache.vala        # LRU of Commit/FileDiff by oid
│   │   ├── settings_service.vala    # GSettings wrapper (diff options, ignore WS, word wrap, git path, fetch interval)
│   │   ├── credential_service.vala  # libsecret store + bridges askpass_server → UI prompt
│   │   ├── investigate_service.vala # Investigate: blame -C -C -M, log -L, pickaxe -S/-G, similarity scoring
│   │   └── agent_service.vala       # AI agent sessions: spawn claude/codex CLIs in git worktrees, stream output
│   ├── viewmodels/
│   │   ├── meson.build              # libnogit-viewmodels
│   │   ├── base/
│   │   │   ├── view_model.vala      # busy, error, actions, lifetime Cancellable, dispose()
│   │   │   ├── list_store_sync.vala # diff-apply new snapshots into GLib.ListStore (keeps selection)
│   │   │   └── command.vala         # helpers: action + enabled binding + async execute
│   │   ├── rows/                    # CommitRowVM, RefRowVM, FileRowVM, RepoRowVM, BlameLineVM, AgentMessageVM …
│   │   ├── repo_selection_vm.vala   # repo_selection_view, welcome_wizard
│   │   ├── standard_window_vm.vala  # standard_history / local_files / agents (mode sub-VMs)
│   │   ├── log_window_vm.vala
│   │   ├── working_tree_vm.vala
│   │   ├── panels/                  # reusable panel VMs shared by several windows:
│   │   │   ├── repositories_panel_vm.vala, branches_panel_vm.vala, graph_panel_vm.vala,
│   │   │   ├── commit_details_vm.vala, files_panel_vm.vala, changes_panel_vm.vala (diff), journal_panel_vm.vala
│   │   ├── tools/                   # compare_editor_vm, index_editor_vm, conflict_solver_vm, blame_vm,
│   │   │                            # investigate_vm, scoped_log_vm, agent_window_vm
│   │   └── dialogs/                 # commit_dialog_vm, add_branch_vm, clone_vm, repo_settings_vm, stage_view_vm,
│   │                                # interactive_rebase_vm, merge_rebase_cherrypick_vm, credential_vm, prefs_vm
│   ├── ui/
│   │   ├── meson.build              # libnogit-ui
│   │   ├── theme.vala, renderers.vala, docking.vala, widgets.vala   # existing, slimmed
│   │   ├── factories/               # Gtk.SignalListItemFactory builders: commit row (+graph cell), file row, ref row …
│   │   ├── widgets/                 # GraphCell (per-row Cairo lanes), DiffView (GtkSourceView + ribbons), RefPill …
│   │   └── views/                   # one class per screen; each: load .ui, bind(vm), unbind()
│   │       ├── view.vala            # base: builder, root window, vm, binding group, dispose
│   │       ├── standard_window_view.vala, log_window_view.vala, working_tree_view.vala,
│   │       ├── tools/*.vala, dialogs/*.vala, launcher_view.vala (dev gallery)
│   ├── fixtures/
│   │   ├── meson.build              # libnogit-fixtures (tests + demo)
│   │   ├── sample_data.vala         # moved from src/, now builds core models
│   │   └── fake_git_backend.vala    # implements GitBackend + GitOperations in memory
│   └── app/
│       ├── meson.build
│       ├── application.vala         # NoGit.Application : Gtk.Application — startup (theme once), app actions, open(files)
│       ├── navigator.vala           # open(ScreenId, Args) → VM factory + View, transient parents, reuse
│       ├── screen_registry.vala     # was WindowLoader.SCREEN_REGISTRY / SCREEN_ORDER
│       ├── cli.vala                 # --list --screen --render-all --demo --gallery, positional repo path
│       └── main.vala
└── tests/
    ├── meson.build
    ├── unit/        core + parsers (captured git output fixtures under tests/data/)
    ├── git/         integration against temp repos (real git)
    ├── viewmodels/  headless VM tests with FakeGitBackend
    └── ui/          existing GTK tests (instantiation, docking, renderers, theme) + view binding tests
```

### 1.4 Key interfaces (sketch)

```vala
namespace NoGit.Git {
    public interface GitBackend : Object {
        public abstract async RepoInfo open (File path, Cancellable? c) throws GitError;
        public abstract async StatusSnapshot status (RepoInfo r, Cancellable? c) throws GitError;
        public abstract async Gee.List<Ref> refs (RepoInfo r, Cancellable? c) throws GitError;
        // streaming: sink receives batches, so the graph can render before the walk ends
        public abstract async void log (RepoInfo r, LogQuery q, CommitSink sink, Cancellable? c) throws GitError;
        public abstract async Commit commit_details (RepoInfo r, Oid id, Cancellable? c) throws GitError;
        public abstract async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, Cancellable? c) throws GitError;
        public abstract async Gee.List<BlameHunk> blame (RepoInfo r, BlameQuery q, Cancellable? c) throws GitError;
        public abstract async Bytes read_blob (RepoInfo r, BlobSpec spec, Cancellable? c) throws GitError; // HEAD:/:0:/:1:/working
        public abstract async Gee.List<StashEntry> stashes (RepoInfo r, Cancellable? c) throws GitError;
        public abstract async Gee.List<ReflogEntry> reflog (RepoInfo r, string refname, Cancellable? c) throws GitError;
        public abstract async ConflictSet conflicts (RepoInfo r, Cancellable? c) throws GitError;
        public abstract async ConfigSnapshot config (RepoInfo r, Cancellable? c) throws GitError;
    }

    public interface GitOperations : Object {
        public abstract async void stage (RepoInfo r, string[] paths, Cancellable? c) throws GitError;
        public abstract async void apply_patch (RepoInfo r, string patch, ApplyTarget t, bool reverse, Cancellable? c) throws GitError;
        public abstract async Oid commit (RepoInfo r, CommitRequest req, Cancellable? c) throws GitError;
        public abstract async void fetch (RepoInfo r, FetchRequest req, ProgressSink p, Cancellable? c) throws GitError;
        public abstract async void push (RepoInfo r, PushRequest req, ProgressSink p, Cancellable? c) throws GitError;
        public abstract async OpResult merge (RepoInfo r, MergeRequest req, Cancellable? c) throws GitError; // OpResult: OK | CONFLICTS | UP_TO_DATE
        public abstract async OpResult rebase (RepoInfo r, RebaseRequest req, Cancellable? c) throws GitError;
        public abstract async void continue_operation (RepoInfo r, Cancellable? c) throws GitError;
        public abstract async void abort_operation (RepoInfo r, Cancellable? c) throws GitError;
        // … branch/tag/checkout/stash/cherry_pick/revert/reset/clone/init/discard
    }
}

namespace NoGit.ViewModels {
    public abstract class ViewModel : Object {
        public bool busy { get; protected set; }
        public string? error_message { get; protected set; }
        public SimpleActionGroup actions { get; construct; }
        protected Cancellable lifetime = new Cancellable ();
        public virtual void dispose_vm () { lifetime.cancel (); }
    }
}
```

### 1.5 Action namespaces (replaces today's catch-all `app.*`)

| Prefix | Owner | Examples (from the current `.ui` menus) |
|---|---|---|
| `app.` | `NoGit.Application` | `preferences`, `about`, `manual`, `repo_open`, `repo_clone`, `repo_init`, `quit`, `open_log`, `open_wt`, `open_standard`, `agent_window` |
| `win.` | Window / DockWorkspace | `reset_layout`, `panel_*`, `close`, `mode_history/local_files/agents` |
| `repo.` | Window ViewModel (bound to a `RepositorySession`) | `pull`, `push`, `fetch`, `sync`, `commit`, `stage`, `unstage`, `discard`, `save_stash`, `apply_stash`, `merge`, `rebase`, `cherry_pick`, `add_branch`, `add_tag`, `refresh`, `git_flow`, `gf_*`, `repo_settings`, `copy_sha`, `blame`, `investigate`, `compare`, `index_editor`, `conflict_solver`, `scoped_log` |
| `view.` | Editor/diff panel ViewModel | `next_change`, `prev_change`, `next_conflict`, `ignore_ws`, `word_wrap`, `view_*`, `stage_hunk`, `unstage_hunk`, `revert_hunk`, `find`, `find_replace`, `save`, `undo`, `redo` |
| `dialog.` | Dialog ViewModel | `select_all`, `deselect_all`, `invert_selection`, `suggest_branch` |

Repo actions must not live on `app.` because several repositories can be open in several windows.
Mock-only actions such as `app.commit_9f31be04` are removed (replaced by list-driven menus).

---

## 2. Problems in the current code that the refactor must fix

| # | Problem | Where | Fix (stage) |
|---|---|---|---|
| R1 | God class: screen registry, 15 configurators, data population, dialog controllers, CLI all in one 2 740-line static class | `src/window_loader.vala` | Split into `ScreenRegistry`, `Navigator`, per-screen `View` classes, `Cli` (S1) |
| R2 | Data models are UI-shaped (lane, colour hex, initials, "Today 14:22" strings, CSS `kind`) and immutable-by-construction from literals | `src/sample_data.vala` | Raw domain models in `core/`; presentation in row VMs; SampleData builds core models (S1–S2) |
| R3 | Imperative `Gtk.ListBox` population (`Widgets.populate_*`, `clear_listbox`) — no virtualisation, re-creates every row | `src/widgets.vala`, configurators | `Gtk.ListView`/`Gtk.ColumnView` + factories bound to `GLib.ListModel` (S4). Required for logs with 10⁵+ commits. |
| R4 | Commit graph drawn as one `DrawingArea` for all rows, lanes precomputed in sample data | `Renderers.draw_commit_graph` | `GraphLayout` algorithm in `git/graph`; per-row `GraphCell` drawing in a ListView column; keep the old renderer for the journal/overview (S2, S4) |
| R5 | Untyped window state via `set_data/get_data("sg-builder"/"sg-dock-workspace"/…)` | `window_loader.vala` | Typed `View` classes holding builder, workspace, VM (S1); keep `WindowLoader.get_builder()` as a thin compat shim until tests migrate |
| R6 | Theme/CSS/icon registration on every `build_screen` call | `build_screen` | Once in `Application.startup` (S1) |
| R7 | All commands are `app.*` and hard-wired to "first window with prefix X" (`resolve_app_parent`) | `register_app_actions` | Action namespaces §1.5 (S1) |
| R8 | Hard-coded repo names in `ScreenSpec` titles and `.ui` labels | registry, `.ui` | Titles from VM (`"{repo} - {mode}"`); `.ui` sample text stays as design-time placeholder and is overwritten by bindings (S4) |
| R9 | Diff/blame views are plain `GtkTextView` with manual tag painting | `Widgets.populate_diff_side`, `populate_blame_code_view` | `GtkSourceView 5` (syntax highlight, line numbers, gutter renderers for blame) + existing ribbon renderer (S4) |
| R10 | No repo, no `.gitignore`; `build/` and the `nogit` wrapper live next to sources | root | `git init`, `.gitignore` (S0) |
| R11 | Single flat namespace `NoGit` for everything | all | `NoGit.Core`, `NoGit.Git`, `NoGit.Services`, `NoGit.ViewModels`, `NoGit.UI`, `NoGit.App` (S1) |

Keep as is (already good and generic): `docking.vala` (profiles, JSON persistence, D&D), `theme.vala`,
the Cairo `Renderers` (ribbons, overview stripe, swatches), all `.ui`/CSS/icons, CLI flags.

---

## 3. Stages

Each stage ends green: `meson test -C build` passes, `G_DEBUG=fatal-warnings` clean, and
`./nogit --render-all <dir> --demo` still renders all screens.

### Stage 0 — Groundwork (½ day) — ✅ DONE 2026-12-03

Goal: a safe baseline to refactor against.

- [x] `git init` (branch `main`), `.gitignore` (`/build/`, `/build-ci/`, logs, editor files); first commit of the mockup as-is.
- [x] Product name / app ID / resource prefix decided and applied: NoGit, `dev.nogit.NoGit` (see branding note); recorded in `README.md`.
- [ ] Optional: rename internal `sg-`/`sg_` CSS-class, colour and icon prefixes to `ng-`/`ng_` (one mechanical pass across `ui/`, `styles/`, `icons/`, `src/`, `tests/`).
- [x] **Visual baseline**: 24 PNGs in `tests/baseline/` (plain git, 3.4 MB, no LFS needed) rendered with default dock layouts; `tests/test_visual_baseline.vala` (suite `visual`) compares each screen with per-channel tolerance (24) and a 0.2 % differing-pixel limit, writing renders and red diff images to `build/tests/visual-out/`; refresh with `meson compile -C build update-baseline`.
- [x] `meson_options.txt` (`demo`, `libgit2`, `fatal_vala_warnings`); `ci.sh` builds in `build-ci/` with Vala warnings fatal, runs all suites under `G_DEBUG=fatal-warnings`, smoke-tests the CLI, and starts a headless Weston (2560×1440 output) when there is no display or with `--headless`.
- [x] Configure-time checks for `gtksourceview-5`, `libsecret-1`, optional `libgit2`, and `git >= 2.38`.

Exit: repo exists, CI script runs, baseline PNGs stored. **Status: done 2026-12-03** (only the optional prefix rename is open).

### Stage 1 — Structural refactor, no behaviour change (3–4 days) — ✅ DONE 2026-12-03

Goal: the mockup still looks and behaves identically, but the code has the target shape.

1. **Meson split** into `core/`, `git/`, `services/`, `viewmodels/`, `ui/`, `fixtures/`, `app/` libraries
   (empty libs are fine for now). Move existing files: `theme/renderers/docking/widgets → src/ui/`,
   `sample_data → src/fixtures/`, `main.vala → src/app/`.
2. **Introduce `NoGit.Application`** (subclass of `Gtk.Application`): theme/icons once in `startup`,
   app-level actions, `open()` for a repository path argument.
3. **Break up `WindowLoader`:**
   - `ScreenRegistry` (data only: id, ui file, root id, mode page, default title).
   - `View` base class (`load(builder)`, `bind(ViewModel)`, `unbind()`), one subclass per screen.
     Move each `configure_*` body into its View's `bind()` unchanged for now (it still reads SampleData).
   - `Navigator.open(screen_id, args, parent)` replaces `build_screen` + `open_modal_dialog` + launcher wiring.
   - `Cli` gets `main_cli` and render-all.
   - Keep `WindowLoader.build_screen/get_builder/get_workspace` as `[Version (deprecated = true)]` facades
     over Navigator/View so the 30+ test call sites keep compiling; migrate tests at the end of the stage.
4. **Action namespaces** (§1.5): edit `action-name`s in the 15 `.ui` files (`app.pull` → `repo.pull`, …),
   each View inserts its action groups. Remove `app.commit_<sha>` mock actions.
   Update `resolve_app_parent`-style logic: a `repo.commit` action belongs to the window it fires in.
5. **Commit dialog controller** (`CommitDialogController`) becomes the first real ViewModel
   (`CommitDialogVM`) + `CommitDialogView`, fed by SampleData — proves the binding pattern end to end.
6. Launcher becomes the dev gallery (`--gallery`), not the startup screen.

Exit: all existing tests pass (only mechanical renames), visual diff vs. baseline ≈ 0,
`window_loader.vala` is gone or < 150 lines of deprecated shims.

**Result (2026-12-03):** all 36 tests pass on the desktop and headless (`./ci.sh`, Vala warnings and
GLib/GTK warnings fatal); the visual suite shows no difference from the Stage 0 baseline;
`window_loader.vala` (2 740 lines) is deleted.

- [x] Seven layer libraries (`src/{core,git,services,fixtures,viewmodels,ui,app}/meson.build`), each
  linking only the layers below; GTK appears only in `ui` and `app`. Namespaces `NoGit.Core`,
  `NoGit.Git`, `NoGit.Services`, `NoGit.Fixtures`, `NoGit.ViewModels`, `NoGit.UI`, `NoGit.App`.
  `git` and `services` hold only a constant each until Stages 2–3.
- [x] `NoGit.App.Application`: theme and icons once in `startup` (`Theme.ensure_applied`, idempotent
  per display, so windows built without an application still get styled), `app.quit` (Ctrl+Q).
- [x] `ScreenRegistry` (`app/`), `View` base + 17 view classes (`ui/views/{main,tools,setup,dialogs}/`),
  `ViewHelpers`, `Navigator` (`app/`, implements the `NoGit.UI.ScreenNavigator` interface so views
  can open screens without knowing the registry), `Cli`, `LauncherView`.
- [x] Window state is typed: `View.for_window()`, `builder_of`, `workspace_of`, `mode_workspaces_of`,
  `screen_id_of`, `set_open_window_hook` replace the `get_data("sg-…")` keys.
- [x] Menu actions moved to namespaces (49 `app.`, 86 `repo.`, 96 `view.`, `win.`, 6 `window.close`);
  every window gets `repo` and `view` action groups. `repo.commit` / `repo.add_branch` are
  window-scoped (the app-wide versions and `resolve_app_parent` are gone). `app.commit_<sha>` →
  `view.select_commit` with the sha as target.
- [x] `CommitDialogViewModel` (no GTK; `files` ListStore of `CommitFileItem`, `staged_mode`,
  `message`, `summary_text`, `can_commit`, `more_options`, `select_all/deselect_all/invert_selection`
  commands) + `CommitDialogView` (property bindings, `ListBox.bind_model`).
- [x] `--gallery` opens the launcher; with no arguments the app opens `standard_history`
  (Stage 4 replaces this with the welcome → repo selection flow). Binary is now `build/src/app/nogit`.

Deviations and lessons:
- No deprecated `WindowLoader` shims: `[Version (deprecated)]` warnings would break the fatal-warnings
  CI build, so the tests were migrated in the same stage instead.
- `open(repository path)` on the Application is deferred to Stage 4 (nothing to open before the backend).
- `viewmodels` temporarily depends on `fixtures` for `CommitDialogFile`; Stage 2 core models remove this.
- `View.configure()` replaces the planned `bind(ViewModel)`/`unbind()`; views without a view model
  still call their moved `configure_*` code, which reads SampleData.
- **Memory rule found the hard way:** every Vala lambda written in an instance method captures `this`
  (even unused), and lambdas in one scope share a capture block. Views therefore wire signals in
  static methods, one helper per closure when a closure captures a view model; view models connect
  method handlers only. The finalization tests (window, builder, view, view model) enforce this.

### Stage 2 — Core models + git CLI backend, read-only (4–5 days) — ✅ DONE 2026-12-03

Detailed implementation plan: [docs/archive/plans/stage-2-core-and-git-read.md](docs/archive/plans/stage-2-core-and-git-read.md).

Goal: read any real repository from code, fully tested, no UI changes yet.

1. **`core/` models** (§1.3) + `GitError` domain. `Oid` supports SHA-1 and SHA-256 repos.
2. **`GitRunner`**: `GLib.SubprocessLauncher`
   - env: `GIT_TERMINAL_PROMPT=0`, `LC_ALL=C` (stable parsing), `GIT_OPTIONAL_LOCKS=0` for read commands
     (avoids index.lock contention with the user's terminal), `GIT_ASKPASS` (Stage 6).
   - always `-c core.quotepath=off -c color.ui=never`, `-z` where available.
   - streaming stdout via `DataInputStream.read_upto_async("\0")`; stderr captured for errors.
   - cancellation → `force_exit()` after SIGTERM grace period; exit code + stderr → `GitError` mapping
     (`"not a git repository"` → `NOT_A_REPO`, `index.lock` → `LOCKED`, auth failures → `AUTH`, …).
   - debug log of every command + duration (`NOGIT_DEBUG=git`).
3. **Parsers** (pure functions, unit-tested with captured outputs in `tests/data/git/`):

   | Data | Command |
   |---|---|
   | repo info | `git rev-parse --show-toplevel --git-dir --git-common-dir --is-bare-repository --show-object-format` |
   | status + branch/ahead/behind | `git status --porcelain=v2 -z --branch --untracked-files=all [--ignored]` |
   | refs | `git for-each-ref -z --format='%(refname)%00%(objectname)%00%(upstream)%00%(upstream:track)%00%(HEAD)%00%(objecttype)%00%(*objectname)…'` |
   | log/graph | `git log -z --topo-order --format='%H%x00%P%x00%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct%x00%s' <refs> [-- path]` streamed |
   | commit details | `git show -z --format=%B --numstat --name-status <oid>` |
   | diff | `git diff [--cached] [-w] [--find-renames] --no-color --no-ext-diff -U<n> [a b] -- path` |
   | blame | `git blame --porcelain [-w] [-M] [-C] <rev> -- path` (`--incremental` for progressive UI) |
   | blobs | `git cat-file --batch` (long-lived process, request/response) |
   | stash / reflog | `git stash list -z --format=…`, `git reflog -z --format=…` |
   | conflicts | `git ls-files -u -z` + `cat-file --batch` for stages 1/2/3 |
   | config | `git config -z --list --show-origin` |

4. **`GraphLayout`**: incremental lane assignment over the topo-ordered stream (each row: node lane,
   pass-through lanes, merge/fork edges, stable colour index per branch tip). Unit tests with tricky
   histories (octopus merges, criss-cross, orphan roots, very long-lived lanes). Output `GraphRow` is
   what the renderer draws — `Renderers.draw_commit_graph` is adapted to take `GraphRow`s.
5. **`FakeGitBackend`** in `fixtures/`: implements `GitBackend` from SampleData (convert SampleData to
   core models). This is what `--demo` and all VM tests use.
6. **Test fixture repos**: `tests/git/repo_builder.vala` — creates temp repos with deterministic
   content (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, fixed `GIT_AUTHOR_DATE`/`GIT_COMMITTER_DATE`):
   linear history, branches + merges, renames, binary file, conflicts in progress, rebase in progress,
   submodule, worktree, stash, tags (annotated + lightweight), SHA-256 repo.

Exit: integration tests read every fixture repo correctly; parser coverage for edge cases
(paths with spaces/newlines/unicode, renames, copies, mode changes, binary, empty repo, detached HEAD,
unborn branch).

**Result (2026-12-03):** all 43 tests across `ui`, `unit`, `git`, `integration`, and `visual` pass on desktop and headless (`./ci.sh`, Vala warnings and GLib/GTK warnings fatal); visual baseline unchanged.

- [x] `NoGit.Core`: `GitError`, `Oid` (SHA-1 and SHA-256), `GitVersion`, `PathUtil`, `AsyncUtil`, and immutable GObject models (`RepoInfo`, `HeadInfo`, `RepoState`, `Signature`, `Ref`, `Commit`, `CommitDetails`, `FileChange`, `StatusSnapshot`, `FileDiff`, `BlameResult`, `StashEntry`, `ReflogEntry`, `ConfigSnapshot`, `ConflictSet`).
- [x] `NoGit.Git`: `GitRunner` (env isolation, `LC_ALL=C`, `GIT_OPTIONAL_LOCKS=0`, chunked NUL/LF `RecordReader` streaming in batches of 512, SIGTERM → `force_exit` cancellation, `max_output_bytes` cap), `ErrorMapper`, long-lived `BatchReader` (`cat-file --batch` with 30 s idle close), all 11 read parsers, `GitBackend`, `GitOperations` (interface stub), and `CliBackend`.
- [x] `NoGit.Git.GraphLayout`: incremental O(commits × active lanes) lane allocator (~41 ms for 100k commits in debug builds) with empty-lane reuse preventing merge-lane drift.
- [x] `NoGit.Fixtures`: `SampleRepository` and `FakeGitBackend` implementing `GitBackend` over `SampleData`; `CommitDialogViewModel` switched to `NoGit.Core.StatusEntry` and `viewmodels → fixtures` dependency removed.
- [x] Tests: `test_core_models`, `test_git_parsers`, `test_graph_layout`, `test_git_runner`, `test_cli_backend` (19 `RepoBuilder` real-git scenarios), `test_fake_backend`, and `test_layering` (verifies zero GTK linkage/symbols in `core`, `git`, `services`, `fixtures`, `viewmodels`).
- [x] Review fixes (2026-12-03), each with a regression test:
  - blob reads use `cat-file --batch -Z`: a newline in a path split one request into two and
    shifted every later response (wrong file contents returned);
  - `GitRunner` kills git and stops waiting on its pipes when stdout handling fails (sink error,
    output cap, truncation); `stream()` used to hang forever when the sink threw;
  - merge-commit diffs use `diff-tree --diff-merges=first-parent` (was empty);
  - diff and blame are parsed from raw bytes: non-UTF-8 paths keep `*_path_bytes`, non-UTF-8 diff
    lines keep `DiffLine.text_bytes` (needed for Stage 5 patches);
  - diffs over `DiffSpec.max_bytes` return a partial result with the last file `truncated`
    (`RunOptions.truncate_at_limit`) instead of failing;
  - user revisions go after `--end-of-options` (log, reflog) or are rejected when option-like (blame);
  - commit dialog shows the index status for files changed only in the index;
  - `GraphLayout` reuses a merge node's freed lane for its second parent.

### Stage 3 — Services layer — ✅ DONE (2026-12-03)

Detailed implementation plan: [docs/archive/plans/stage-3-services.md](docs/archive/plans/stage-3-services.md).

- [x] `NoGit.Core` utilities & equality: `LruCache<K,V>` (entries + byte-cost cap, `remove_where`), `JsonStore` (`load_or_backup`, `save_atomic`), `Debouncer` (`delay_ms`, `max_delay_ms`, `flush`), `PathUtil.canonical_path` / `split_nul`, and `equal_to()` on core snapshot models; `Docking` switched to `JsonStore`.
- [x] `GitBackend.close(RepoInfo)` + `CliBackend.set_git_path()` + `FakeGitBackend` counters, per-method delays, `fail_next`, and mutable snapshot state.
- [x] `SettingsService` + `data/dev.nogit.NoGit.gschema.xml`: typed properties & `notify` signals, enum bindings, `MemorySettingsBackend` support, and graceful fallback to schema defaults when no compiled schema is available.
- [x] Sessions, watcher & jobs (`NoGit.Services`): `RefreshScope` with `for_git_path()` mapping, coalesced generation-checked parallel refreshes in `RepositorySession`, ref-counted `SessionManager` with grace-period eviction and concurrent-open coalescing, `RepositoryWatcher` (`git_dir` / `common_dir` / `refs/` / `logs/refs/stash`, `DirectoryTreeMonitor` + batched `IgnoreFilter`, inotify budget + polling fallback, write suspend/resume), and `Job` / `JobQueue` / `JobCenter` / `RefreshJob` (per-repo serial writes + write barrier, bounded parallel reads, queued/running cancellation, 50-item history).
- [x] Registry, discovery & cache: `RepositoryEntry` / `RepositoryGroup` / `RepositoryRegistry` (JSON persistence preserving unknown fields, canonical-path dedup, debounced save, async missing-path check), threaded `RepositoryDiscovery` (worktrees, submodules, skipped build/vendor trees, symlink cycle protection), `CachedGitBackend` (2000 / 64 MB LRU + in-flight request deduplication), and `AppServices` + `--demo` CLI flag wired into `Application`.
- [x] Headless tests (`test_core_utils`, `test_settings`, `test_jobs`, `test_session`, `test_watcher`, `test_registry`, `test_cached_backend`, `test_services_integration`) and extended `test_layering`; zero GTK linkage in non-GTK layers/tests.
- [x] Review fixes (2026-12-03), each with a regression test in `tests/test_services_regressions.vala`:
  - bare repositories load: no `status` / `stash list` (both need a work tree; stashes are an empty list);
  - a refresh applies every part that succeeded; errors go to `last_error` / `refresh_failed` instead of
    failing the refresh job, and only `NOT_A_REPOSITORY` marks a session broken;
  - `SessionManager.acquire` starts the initial load itself;
  - the watcher keeps changes made just before and during a write job and delivers them on resume;
  - work-tree directories come from `ls-files` without `--directory` (subfolders of untracked folders are
    watched) plus one `--directory` call for untracked roots; parents need no disk checks
    (startup stall on a 30 000-file repository 288 ms → 28 ms);
  - file events are batched (50 ms) into one `git check-ignore` call, with one call per level when walking
    new directory trees (300 files: 900 processes → 1);
  - POLLING mode retries file monitoring every 12 poll ticks and returns to INOTIFY when the tree fits;
  - `AppServices` only replaces a backend's runner when `git-path` is set;
  - `meson install` compiles the installed schema (`gnome.post_install`).

### Stage 4 — ViewModels + bind read-only screens (6–8 days) — ✅ DONE (2026-12-04)

Detailed implementation plan, per-step results and measurements: [docs/archive/plans/stage-4-viewmodels-read-only.md](docs/archive/plans/stage-4-viewmodels-read-only.md) (re-estimated at 7–9 days). Steps 4.1–4.10 done; the result is at the end of this section.

Goal: the app shows real repositories (no writes yet). Each step: VM + VM tests (FakeGitBackend) +
View binding + `test_window_instantiation` IDs still valid + visual diff in `--demo` mode.

Order (each unlocks the next):

1. **Startup flow**: `app` with no args → `welcome_wizard` (first run: git path, name/email check via
   `git config --global`) → `repo_selection_view` (`RepoSelectionVM`: registry list, groups, favourites,
   filter, open/clone/init buttons) → main window. `nogit /path/to/repo` opens directly.
2. **Shared panel VMs** (reused by Log, Standard and Working Tree windows):
   `RepositoriesPanelVM`, `BranchesPanelVM` (local/remote/tags/stashes tree via `Gtk.TreeListModel`
   in the View; VM exposes child-model factory), `GraphPanelVM` (streamed `commits` ListModel +
   `GraphRow`s, filter by branch/path/text, "All Branches + Tags", show recyclable),
   `CommitDetailsVM` (header, message, parents, refs), `FilesPanelVM` (changed files of selected
   commit or of the working tree), `ChangesPanelVM` (diff of selected file, side-by-side/unified,
   ignore WS, prev/next change, ribbons computed from hunks), `JournalPanelVM` (Standard window's
   compact history).
3. **Log window** (`log_window`) — first full screen: repos + branches + graph + commit + files +
   changes. Graph: `Gtk.ColumnView` with `GraphCell` column (per-row Cairo using `GraphRow`),
   subject + ref pills, author, date. Must stay smooth with 100k commits (load first 2 000 rows,
   stream the rest; virtualised list).
4. **Working Tree window** — `WorkingTreeVM`: status tree (directories/flat), state icons from
   `Widgets.state_icon_name`, staged vs unstaged split, file diff vs index/HEAD, status bar counts
   ("6 Working Tree · 4 Staged").
5. **Standard window** — three modes share one `StandardWindowVM` with mode sub-VMs:
   History (journal + "My History" branches + all refs), Local Files (status + diff),
   Agents (read-only list of agent sessions for now, from `AgentService` stub).
6. **Tool windows (read side):** `compare_editor` (any two blobs: working/index/HEAD/commit),
   `blame_window` (`BlameVM`: incremental blame, line history panel, highlight by age/author/changes,
   blame parent / blame deeper), `scoped_git_log` (log for a path, `--follow`), `index_editor`
   (HEAD | Index | Working Tree, read-only for now).
7. Replace `GtkTextView` diff/blame panes with `GtkSourceView` + language detection; keep ribbons
   and overview stripe renderers fed by hunk geometry instead of SampleData ribbons.
8. Window titles, status bars, ahead/behind badges bound to session.

Exit: open this project itself and a large repo (e.g. a GTK or Linux clone) — browse history,
branches, diffs, blame; no main-loop stall > 50 ms (measure with `NOGIT_DEBUG=perf` timers).

**Result (2026-12-04):**

- [x] `nogit` runs the start-up flow (welcome wizard on first run, then repository selection);
  `nogit PATH` opens a repository; `--demo` / tests / `--render-all` use the same view models over
  `FakeGitBackend`.
- [x] View models (no GTK) for every read-only screen: repository selection and welcome wizard;
  repositories, branches (local / remote / tags / stashes, collapsed groups), journal and reflog
  panels; graph (streamed into plain arrays, ref pills, text filter, hidden branches, path scope with
  `--follow`); commit details, files, changes (aligned side-by-side + unified, ignore whitespace,
  previous / next change); working tree (unstaged / staged, directories, filter, 500-row cap);
  repository status (titles, activity, ahead / behind); compare, index editor (three-way aligned),
  blame (age / author highlight, blame parent, line history).
- [x] Windows bound: Log, Working Tree, Standard (History, Local Files), Compare, Blame, Index
  Editor, scoped log; tool windows open for the selected file (`FileTarget` in `ViewContext`,
  `repo.blame` / `repo.compare` / `repo.index_editor` / `repo.scoped_log`). Views update live from
  the Stage 3 watcher (tested with changes made in a terminal).
- [x] Decision changes: the graph is a virtualised `Gtk.DrawingArea` canvas instead of a
  `Gtk.ColumnView` (keeps the mockup's look; measured cheap); the Blame info list is a `Gtk.ListView`.
  Path-limited logs use `--parents` so the graph connects.
- [x] Measured on generated repositories (100 000 commits + 3021 branches, 20 000 files with 6000
  changed, a 20 000-line file): graph first rows 384 ms, all rows 1.3 s, longest stall 11 ms;
  switching commits avg 33 ms (stall 15 ms); status refresh stall 46 ms; blame re-tint 10 ms.
  Browsing meets the 50 ms criterion.
- [x] Tests: headless view model tests over `FakeGitBackend`, real-git view model tests
  (`services_integration`), window binding tests, 24 visual baselines refreshed after inspection;
  `./ci.sh` green desktop and headless.
- Still open (moved on): syntax highlighting (needs real `GtkSourceView` widgets in the .ui files —
  a source buffer in the plain text views broke GTK layout), window-opening costs and virtualised
  branch / status lists (Stage 10 performance list), repository tabs and graph scope dropdown
  (unscheduled), Conflict Solver / Investigate / agents / workflow dialogs on sample data
  (Stages 5–8), editing in Compare and Index Editor (Stage 5).

### Stage 5 — Local write operations (5–6 days) — ✅ DONE (2026-12-05)

Detailed implementation plan: [docs/archive/plans/stage-5-local-writes.md](docs/archive/plans/stage-5-local-writes.md)
(re-estimated at 8–10 days; steps 5.1–5.11).

Each op = Job in `services/jobs/` + operation in `GitOperations` + command in the relevant VM +
integration test on a fixture repo.

| Operation | Git | UI entry points |
|---|---|---|
| Stage / unstage file(s) | `git add -- …` / `git restore --staged -- …` (or `reset -q --`) | WT window, Local Files, Stage view dialog, `repo.stage/unstage` |
| Stage / unstage / revert **hunk or lines** | `PatchBuilder` → `git apply --cached [--reverse] --recount`, revert via `git apply --reverse` | Changes panel `view.stage_hunk/unstage_hunk/revert_hunk`, **Index Editor** (now editable: save index content via `git update-index --cacheinfo` + `hash-object -w`) |
| Discard | `git restore [--staged] --worktree -- …`, untracked → move to trash (`GLib.File.trash`) | `repo.discard` with confirmation |
| Commit / amend / sign-off / no-verify / author | `git commit -F - [--amend] [-s] [--no-verify] [--author]` (message via stdin; hooks + signing honoured) | **Commit dialog** (local vs staged mode = `git commit -a`-like path list vs index), Standard window commit box |
| Commit & Push | CommitJob → PushJob chain | Commit dialog |
| Branch add / checkout / rename / delete | `git switch -c`, `git switch`, `git branch -m/-d/-D` | **Add Branch dialog** (+ suggestions from existing prefixes), branches panel |
| Tag add / delete | `git tag [-a -m]`, `git tag -d` | `repo.add_tag` |
| Stash save / apply / pop / drop | `git stash push [-u] -m`, `stash apply/pop/drop` | `repo.save_stash`, `repo.apply_stash` |
| Reset (soft/mixed/hard), revert commit | `git reset`, `git revert --no-edit` | graph context menu |
| Undo last commit | `git reset --soft HEAD~1` with reflog safety | `app.undo` → `repo.undo_commit` |
| Repo settings | `git config --local …`, remotes add/remove/rename | `repo_settings` dialog |
| Init / add existing | `git init`, registry | repo selection |

Rules: every destructive op shows a confirmation; every op records the pre-op HEAD so the
"Recyclable Commits" view (from reflog) can offer recovery.

Exit: a full local workflow (edit → stage hunks → commit → branch → stash → switch) works from the UI
against a fixture repo; integration test per row in the table.

**Result (2026-12-05):**

- [x] Foundations & CLI/Fake parity (`GitOperations`, `CliOperations`, `ErrorMapper`, `FakeGitBackend`,
  `RepositoryOperations`, `OperationLog`, `OperationFeedback`, `Confirm`, `ActionState`): serialized
  write jobs with index-lock retry, watcher suspend/resume (single refresh per write operation,
  while concurrent external disk edits arrive once resumed), non-blocking trash (`TrashService`),
  literal NUL pathspecs and stdin patch/message feeding, pre-commit hook failure retry.
- [x] Complete local workflow from the UI across simultaneously-open Working Tree and Log windows
  (`test_local_workflow`): working-tree & Stage dialog file stage/unstage/discard, `PatchBuilder`
  hunk/line stage/unstage/revert, Commit Box & Commit Dialog (`--amend`, `--signoff`,
  `--no-verify`, `--author`, drafts, `MERGE_MSG`, message history), live Compare & Index Editor
  editing with `--no-filters` & lost-update conflict guard, Add Branch dialog + double-click/menu
  switch/rename/delete (with auto-stash retry), tags + `-u` stash save/apply/pop/drop/Show Changes,
  graph context menu soft/mixed/hard reset, revert, abort, undo commit, recyclable commits
  (`--stdin`), and `repo_settings` + `git init`.
- [x] Main-loop responsiveness under bulk local writes (`test_perf_large_repo_writes`): offloaded
  `StatusV2Parser` and `DiffTreeParser` in `CliBackend` via `AsyncUtil.run_in_thread`, precomputed
  `StatusSnapshot` flags, and added `ChunkedListMirror` (16-row idle chunks, 200-row UI cap) for
  status and commit file lists (`WorkingTreeViewModel.MAX_LIST_ROWS = 200`). Measured with both
  Working Tree and Log windows open (`PerfMonitor.stall_count == 0`): stage(6k) 998 ms (max stall
  27 ms), unstage(6k) 474 ms (19 ms), commit(6k) 376 ms (29 ms), discard(6k) 485 ms (11 ms),
  branch switch(5k) 280 ms (24 ms).
- Still open (later stages): Commit & Push button disabled pending remotes/push (Stage 6),
  Cherry-Pick / Conflict Solver / merge & rebase flows (Stage 7), Credential Helper / Tag-Grouping /
  Git LFS placeholder tabs in Repository Settings (Stage 6/8), and `Gtk.ColumnView` / virtualized
  file/branch lists if lifting the 200-row UI cap is needed (Stage 10).

### Stage 6 — Remotes, network & credentials (4–5 days) — ✅ DONE (2026-12-07)

Detailed implementation plan: [docs/archive/plans/stage-6-remotes.md](docs/archive/plans/stage-6-remotes.md)
(steps 6.1–6.9; askpass over a `0700` Unix socket instead of D-Bus).

**Stage 6 result:**
- [x] `CliBackend` network operations (`fetch`, `push`, `push_delete`, `pull`, `pull_integrate`, `clone` with `cleanup_partial_clone`, `--progress` stderr parsing via `ProgressParser`, `PushParser` porcelain output + server messages, `ErrorMapper` remote classifications) and full `FakeGitBackend` parity (`tests/test_cli_operations.vala`, `tests/test_fake_operations.vala`).
- [x] `nogit-askpass` binary + `AskpassServer` over `$XDG_RUNTIME_DIR/nogit-<uid>/askpass-<pid>.sock` (`GIT_ASKPASS`, `SSH_ASKPASS`, `SSH_ASKPASS_REQUIRE=force`, `--credential-helper`), `CredentialService` (`libsecret`), and `CredentialDialogView` (`credential_helper`) with HTTPS credentials, SSH passphrases, and SSH `HOST_KEY_CONFIRM` (Accept/Reject); tested with real `git` + Secret Service (skipping cleanly when keyring unavailable) + secret-free env logging (`tests/test_credentials.vala`, `/dialogs/credential_dialog_layouts`).
- [x] Global + per-session `JobKind.NETWORK` lane, `NetworkStatusBar` progress & Cancel button + `Messages from <remote>` popover, and background `AutoFetchService` paused when offline/metered and never prompting interactively (`GIT_ASKPASS=""`, `SSH_ASKPASS=""`, `SSH_ASKPASS_REQUIRE=never`, `GIT_TERMINAL_PROMPT=0`, `GCM_INTERACTIVE=never`, plus `--read-only` keyring lookup without unlock UI).
- [x] `RemoteCommands.plan_push`/`plan_pull`/`sync`/`explain_failure`, `PushDialogView` (`push_dialog`), `PullDialogView` (`pull_dialog`), `--force-with-lease` dropped-commit confirmation, Commit & Push (`commit_dialog` & Standard Local), tag push/delete, remote branch delete (disabled on `<remote>/HEAD`), `CloneViewModel` / `CloneDialogView` (`clone_wizard`), and actionable remote failure dialogs (`AUTH_FAILED`, `HOST_KEY`, `REJECTED_NON_FF`, `REMOTE_REJECTED`, `NETWORK`, `REMOTE_NOT_FOUND`, `NO_UPSTREAM`).
- [x] `test_remote_workflow` (`file://` E2E against bare repos, Working Tree + Log windows, two-window sync, watched fetch) and 20k-commit `git fast-import` clone/fetch benchmark (`clone=258 ms` max stall `7 ms`, `fetch=112 ms` max stall `17 ms`, progress throttled ≤ 10/s).
- Remaining manual checklist items for real HTTPS/SSH hosts (PAT token revocation on live host, unknown SSH `known_hosts` Accept + passphrase, live protected branch rejection, live offline/online recovery) are recorded in [docs/archive/plans/stage-6-remotes.md](docs/archive/plans/stage-6-remotes.md) §8.

### Stage 7 — Merge, rebase, cherry-pick, conflicts (5–6 days) — ✅ DONE (2026-12-07)

Detailed implementation plan: [docs/archive/plans/stage-7-merge-rebase-conflicts.md](docs/archive/plans/stage-7-merge-rebase-conflicts.md)
(re-estimated at 10–11 days; steps 7.1–7.10; interactive rebase through a `sequence-editor`
helper mode with no editor round-trips; conflict regions parsed from the working file's markers).

**Stage 7 result:**
- [x] Sequencing & conflict foundations across `core`/`git`/`services`/`fixtures`: enriched `OperationState` (progress total/step, branch, onto, conflicting commit + subject, detached state), `ConflictSet` / `ConflictEntry` / `ConflictBaseRegion`, `WorktreeSnapshot` (`mtime_usec`/`size`/`hash` changed-on-disk guard) + `WorktreeWriter`, `CliBackend.operation_state` / `conflicts` / `conflict_base_regions` / `conflict_marker_size`, `CliOperations` (`merge`, `rebase`, `cherry_pick`, `revert`, `continue_operation`, `abort_operation`, `skip_operation`, plus interactive rebase preflight & reword/squash execution), and full `FakeGitBackend` parity (`tests/test_cli_operations.vala`, `tests/test_fake_operations.vala`, `tests/test_services_integration.vala`, `tests/test_session.vala`).
- [x] Shared live `OperationBanner` (`OperationBannerViewModel` + `OperationBannerBar`) embedded in Log, Working Tree, and Standard (History & Local Files) windows: displays active operation type, step/total, conflicting commit, expandable conflicted-file list (double-click opens Conflict Solver), Continue / Pause / Skip / Abort actions with stash-restoration messaging and disabled Continue until conflicts are resolved, and Git-Flow post-conflict Finish Remaining Steps prompt.
- [x] Live `MergeRebaseCherryPickViewModel` (`merge_rebase_cherrypick` dialog) and `HistoryCommands`: switched modes (`Merge Branch` / `Rebase` / `Cherry-Pick`), merge strategies (`--no-ff` / `--ff` / `--ff-only` / `--squash`), `--autostash`, commit preview ranges (`A..B`, `B..HEAD`), conflict-stop -> Open Conflict Solver handoff, and abort paths (`git_merge` / `git_rebase` / `git_cherry_pick` / `git_revert`).
- [x] Pure-Vala `ConflictDocument` + `ConflictRegionParser` + `ConflictClassification` (`core`) and live `ConflictSolverViewModel` / `ConflictSolverView` (`conflict_solver`): three-pane aligned views (`Current` | `Working Tree` | `Incoming`) with bezier diff/conflict ribbons and overview stripe, optional `Base Changes` aligned hunks (`git diff --no-index` via `conflict_base_regions`), per-region Take Left/Right/Left,Right/Right,Left, All-Left/Right/Both, direct text editing, undo/redo, changed-on-disk prompt, safe auto-stage on 0 remaining markers, file switcher & next/prev conflict navigation, and file-level resolution page (`delete-modify`, binary, symlink, submodule, malformed markers).
- [x] `RebasePlanViewModel` (`interactive_rebase`) executing headless interactive rebases through `nogit-askpass sequence-editor <plan> <todo>` (with commit-OID verification, `edit` stops for `edit` actions, `exec git commit --amend --no-verify -q -F <msg>` for `reword`/`squash`, and consolidated `Co-authored-by` trailers), wired to graph/branch context menus and Repository menu actions.
- [x] Native `GitFlowService` (`gitflow.*` config compatible with git-flow AVH), `GitFlowDialogViewModel` (`git_flow` setup dialog), `GitFlowCommands`, and Toolbar `Git-Flow` menu (Feature/Release/Hotfix Start/Finish + `Finish Remaining Steps` banner handoff after conflict resolution).
- [x] Stage 7 integration with Stage 5/6 (`RemoteActions` pull conflict -> Open Conflict Solver, `WorkingTreeViewModel` conflict-marker staging refusal -> Conflict Solver, `CommitDialogViewModel`/`CommitDialogView` offering Continue Cherry-Pick/Revert after resolving final commit).
- [x] `history_workflow` E2E & performance suite (`tests/test_history_workflow.vala`): simultaneous Log + Working Tree two-window sync across all 7 Stage 7 flows, watched external CLI rebase sync, 10,000-line/200-region Conflict Solver benchmark (`open=15 ms`, `doc=96 ms`, `action_max_stall=10 ms`, 0 stalls > 50 ms), and 500-commit `fast-import` rebase benchmark (`627 ms`, `max_stall=17 ms`, 0 stalls > 50 ms, plus mid-flight cancel + abort).

1. **merge_rebase_cherrypick** dialog VM: choose target(s), strategy (ff / no-ff / squash), preview of
   commits to be applied (`git log A..B`).
2. Ops: `git merge`, `git rebase`, `git cherry-pick`, `git revert`; results `OK | CONFLICTS | UP_TO_DATE`.
   `RepositorySession.state` drives an **in-progress banner** in every window
   (Continue / Abort / Skip → `--continue/--abort/--skip`).
3. **Conflict solver**: `ConflictSolverVM` loads base/ours/theirs (`:1/:2/:3`) + working file, computes
   conflict regions (parse markers, or run `git merge-file -p --diff3` on the three blobs), exposes
   take-left / take-right / take-both per region, prev/next conflict, "Merge Below" vs "All" layout
   (already in the View), save → write file + `git add`. Feeds existing `draw_conflict_ribbons`.
4. **Interactive rebase** dialog: `RebasePlanVM` builds todo from `git log --reverse base..HEAD`;
   editing (pick/reword/squash/fixup/drop/reorder via list D&D); execute with
   `GIT_SEQUENCE_EDITOR` = `nogit-askpass --write-todo <file>` (writes our todo), `GIT_EDITOR` for reword/squash
   messages answered by the app via the same bridge as askpass.
5. **Git-flow** (`gf_feature`, `gf_finish`, `git_flow`): implemented natively on top of branch/merge
   ops using `gitflow.*` config keys (no git-flow binary dependency).

Exit: integration tests for each op incl. conflict → resolve → continue, and abort paths;
interactive rebase reorder/squash/reword on fixture repo.

### Stage 8 — Advanced tools: Investigate, Reflog, Agents, Preferences (5–7 days)

Detailed implementation plan: [docs/archive/plans/stage-8-advanced-tools.md](docs/archive/plans/stage-8-advanced-tools.md)
(re-estimated at 11–13 days; steps 8.1–8.11; agents run Claude Code / Codex CLIs in their own
worktrees under `$XDG_DATA_HOME/nogit/worktrees`, off by default until a provider is turned on).

1. **Investigate** (`InvestigateService` + `InvestigateVM`): select lines in blame →
   origins via `git blame -C -C -M --porcelain`, line history via `git log -L<start>,<end>:<path>`,
   pickaxe `-S`/`-G` search, candidate similarity scoring (token-based Jaccard/Levenshtein over
   snippets) → `InvestigateCandidate`-equivalent rows; perspectives (blame / origins / log / diff).
   Run as cancellable read jobs with incremental results.
2. **Reflog & Recyclable commits**: `git reflog` + commits not reachable from refs
   (`git fsck --lost-found --no-reflogs` optional) shown in branches panel; restore via branch/cherry-pick.
3. **Agents** (`AgentService`, Standard window Agents mode + `agent_window`):
   - session = git worktree (`git worktree add ../<repo>-agent-<id> -b agent/<provider>-<id>`) +
     spawned provider CLI (Claude Code / Codex) with configured model/effort/sandbox; stream
     stdout (JSON streaming mode where the CLI offers it) into `AgentMessage` rows, tool uses, bash
     commands, markdown output; steer/stop/resume actions; "Open Worktree", "Compare with base",
     merge back via Stage 7 ops.
   - Prompt presets (`prompt_commit`, `prompt_diff`, `prompt_audit`, `prompt_tests`) — e.g.
     "Generate commit message" fills the Commit dialog from `git diff --cached`.
   - Providers behind an `AgentProvider` interface; nothing is sent anywhere until the user configures a provider.
4. **Preferences** (`PrefsVM` ↔ `SettingsService`), **repo_settings** finished, **welcome_wizard**
   writes global identity via `git config --global` only after confirmation.

Exit: each tool works on a real repo; agent sessions start/stop cleanly and remove worktrees on delete.

**Stage 8 result:**
- [x] **Foundations & git backend**: added `GitBackend` / `GitOperations` methods (`global_config`, `worktrees`, `line_history`, `pickaxe`, `worktree_add`, `worktree_remove`, `worktree_prune`, `set_global_config`, reflog walking in `LogQuery`), parsers (`WorktreeParser`, `LogParser` reflog fields), `Similarity` token/LCS scorer, `RefNameRules.agent_branch_name` (`nogit/agent/<slug>-<id>`), 17 GSettings keys in `SettingsService`, `AppServices.set_global_config` (`"__global__"` serial lane), `CliBackend`/`CliOperations`, and `FakeGitBackend` parity (`tests/test_cli_backend`, `test_cli_operations`, `test_fake_operations`).
- [x] **Investigate & Reflog/Recyclable**: `InvestigateService` (cancellable `blame -C -C -M --porcelain`, `log -L`, distinctive-line `-S` pickaxe, similarity scoring, cached blob reads) + `InvestigateViewModel` / `InvestigateView` (5 perspectives, breadcrumb navigation, Go deeper/back, triggered from `BlameView` and `ScopedLogView` via `ToolActions.open("investigate", ...)` / `<Control>i`); arbitrary-ref `GraphPanelViewModel` reflog mode and safe `Restore as Branch…` (`AddBranchViewModel`) for reflog entries and `RecyclableTip`s.
- [x] **AI Agents & Prompt Presets**: `AgentProcess` (`setpgid(0,0)`, env scrubbing, >64 KiB line off-thread parsing, 64 KiB stderr ring, `SIGINT → SIGTERM → SIGKILL` escalation), `ClaudeCodeProvider` (real CLI & fixture tested), `CodexProvider` (fixture parser, marked experimental), `FakeAgentProvider` (offline CI + `NOGIT_FAKE_SCRIPT` + `{"fake":"commit"}` + demo seeding), `AgentService` (off-by-default privacy guard, worktree lifecycle, 50 MiB transcript persistence, crash recovery, safe two-step delete), `AgentWindowView` (`agent_window`), `StandardWindowView` Agents mode (`standard_agents`), quit confirmation while running, `PromptPresets` (200 KiB cap, binary filename-only), and `CommitDialogView` **Generate…** button (`tests/test_services_agents`, `/viewmodels/agent_vm_and_prompt_presets`, `/windows/agent_window_and_commit_generate`).
- [x] **Preferences, Welcome Wizard & Repo Settings**: `PrefsViewModel` + `PrefsView` (draft buffer, 9 categories, search filter, Git ≥ 2.38 & binary probe, global git config ordered apply + validation, libsecret `CredentialService.list_saved` + SSH agent status, Privacy & Low-level reset), `WelcomeWizardViewModel`/`WelcomeWizardView` Steps 1 & 3 (Git check & opt-in confirmed global identity), and `RepoSettingsView` Credential Helper (`Inherit` / `NoGit` / `Store Disabled` + `--show-origin` chain), Tag-Grouping (`nogit.tagGroup.*` + `GLib.PatternSpec` in `BranchesPanelViewModel` / `PanelRows`), and read-only Git LFS inspection (`tests/test_viewmodels`, `/windows/prefs_welcome_and_repo_settings`).
- [x] **E2E, performance, privacy & visual baselines**: `tests/test_advanced_workflow.vala` (`advanced_privacy_zero_provider_calls` verifying 0 provider spawns via `PATH` shims when disabled; `advanced_e2e_workflows` with Log + Standard open together covering Investigate, Reflog/Recyclable restore, Fake Agent start/steer/stop/resume/compare/merge/delete, Commit Generate, Preferences Cancel/OK, Welcome Wizard identity confirm; `advanced_perf_targets`: 20k-line Investigate blame `248 ms` < 500 ms, 5k reflog Recyclable Commits `102 ms` < 300 ms, 1,000 agent events max loop gap `0 us` < 50 ms) and inspected visual baselines (`investigate.png`, `agent_window.png`, `standard_agents.png`, `prefs_window.png`). Live external Claude/Codex manual checklist remains in [docs/archive/plans/stage-8-advanced-tools.md](docs/archive/plans/stage-8-advanced-tools.md) §7–§8.

### Stage 9 — Submodules (8–9 days)

Detailed implementation plan: [docs/archive/plans/stage-9-submodules.md](docs/archive/plans/stage-9-submodules.md)
(steps 9.1–9.8). Split out of the hardening stage, which is now Stage 10, so that hardening,
virtualised lists, accessibility and translation also cover it.

1. **Model and reads:** `SubmoduleInfo` tree from `.gitmodules`, `submodule status --recursive`,
   each submodule's `HEAD` file and porcelain v2 `S<c><m><u>` flags; labels (branch, tag, remote
   branch, or detached oid + nearest ref).
2. **Repositories panel as a tree:** nested groups → repositories → submodules (recursive);
   **bold for uncommitted changes**; open or focus the submodule's window.
3. **Pointer changes in the parent:** state text in the Working Tree, a submodule card with the
   commits brought in or dropped, staging and committing pointers, safe discard.
4. **Operations:** init / update (recorded or `--remote`), sync, add, deinit, remove, set URL /
   branch, absorb git dirs; recursive fetch and pull; a detached-work guard before anything moves
   a submodule's HEAD.
5. **Staying in sync:** an "out of date" banner after switch, pull, merge, rebase or reset, with
   `submodule.recurse` respected.
6. **Conflicts:** pointer conflicts resolved by choosing a commit in the Conflict Solver.

Exit: a BSP-style fixture (6 submodules, one nested) passes every workflow end to end; the tree for
30 submodules shows within 300 ms; nothing moves a submodule's HEAD past uncommitted or
detached-only work without asking.

### Stage 10 — Integration hardening, performance, packaging (4–5 days)

Detailed implementation plan: [docs/archive/plans/stage-10-hardening-release.md](docs/archive/plans/stage-10-hardening-release.md)
(re-estimated at 12–13 days; steps 10.1–10.11; release candidate 0.9.0; libgit2 only if profiling
shows the CLI is the bottleneck; robustness matrix R1–R20; planned as Stage 9 until submodules
were split out).

1. **Performance pass** on a large repo (e.g. Linux kernel, ~1.3 M commits):
   - log streaming + virtualised graph; `--max-count` paging + lazy loading on scroll;
   - commit-graph file use (`git commit-graph write` hint in repo settings);
   - `status` with `core.fsmonitor`/`core.untrackedCache` when enabled;
   - **virtualised side lists** (found in Stage 4.9): branch lists are `Gtk.ListBox`es, so a
     repository with ~3000 local branches adds ~400 ms while a window opens (rows built and measured
     up front); move them to `Gtk.ListView` like the graph and the Blame list. Same for the status
     lists, which are capped at 500 rows per list until then;
   - first window of the process costs ~750 ms (theme, builder, docking) and each main window's first
     frames ~110–140 ms: profile and trim (lazy panels, cheaper first layout);
   - **optional libgit2 adapter** (`-Dlibgit2=enabled`): minimal hand-written vapi for revwalk, status,
     blob reading — only if profiling shows the CLI is the bottleneck. Same `GitBackend` interface,
     selected per call in `CliBackend` fallback chain.
2. **Robustness**: corrupted repos, missing git binary, huge files (diff size cap + "show anyway"),
   binary/LFS pointers, submodules (status + open as nested repo), worktrees, sparse checkout,
   SHA-256 repos, network drives (watcher polling fallback).
3. **Accessibility & i18n**: gettext (`po/`), accessible labels for icon-only buttons, keyboard
   shortcuts (`Gtk.ShortcutController`, shortcuts window).
4. **Packaging**: `.desktop`, metainfo, icons install, GSettings schema install, Flatpak manifest
   (`org.gnome.Platform` + git in sandbox; `--filesystem=home` or portal-based repo access),
   `meson install` layout, versioning.
5. **Docs**: architecture overview (this file → `docs/architecture.md`), contributor guide for adding a
   new screen (`.ui` → View → VM → Service).

Exit: release checklist passes; all suites green on CI; manual smoke test script completed.

---

## 4. How it joins together

### 4.1 Runtime wiring

```text
main.vala → Cli.parse → NoGit.Application
  startup:  Theme.apply_dark_theme(); register_icon_theme(); SettingsService; RepositoryRegistry;
            GitBackend = demo ? FakeGitBackend : CliBackend(git_path); JobQueue; SessionManager;
            AskpassServer.register(dbus); app actions
  activate/open(path):
            Navigator.open("standard_history", { session = SessionManager.acquire(path) })
               → ViewModelFactory.create(screen_id, args)      // StandardWindowVM(session, services)
               → View = ScreenRegistry.view_type(screen_id)    // StandardWindowView
               → view.load(builder from GResource) ; view.bind(vm) ; window.present()
  window close:
            view.unbind(); vm.dispose_vm() (cancels in-flight reads); DockWorkspace.flush_save();
            SessionManager.release(session)
```

Data flow for one user action (e.g. **Commit & Push**):

```text
Commit dialog button → action dialog.commit_push (enabled ⇐ vm.can_commit)
 → CommitDialogVM.commit_and_push() → JobQueue.enqueue(CommitJob → PushJob)
   → GitOperations.commit / push (GitRunner, askpass if needed)
   → JobProgress → status bar VM
 → Job done → RepositorySession.refresh(REFS|STATUS)
   → signals → GraphPanelVM / WorkingTreeVM / BranchesPanelVM update their ListStores (diff-applied)
   → bound widgets update; dialog closes on success, shows error banner on failure
```

### 4.2 Screen → ViewModel → Services → git map

| Screen id | View | ViewModel | Services | Main git commands |
|---|---|---|---|---|
| `welcome_wizard` | WelcomeWizardView | WelcomeVM | Settings, Registry | `git --version`, `git config --global user.*` |
| `repo_selection_view` | RepoSelectionView | RepoSelectionVM | Registry, SessionManager | `rev-parse`, discovery scan, `init` |
| `standard_history/local_files/agents` | StandardWindowView | StandardWindowVM (+ History/LocalFiles/Agents sub-VMs, panel VMs) | Session, JobQueue, AgentService | log, status, diff, refs, commit |
| `log_window` | LogWindowView | LogWindowVM (+ panel VMs) | Session, CommitCache | log (streamed), show, diff, refs |
| `working_tree_window` | WorkingTreeView | WorkingTreeVM | Session, JobQueue | status, diff, add/restore, commit |
| `compare_editor` | CompareEditorView | CompareEditorVM | Backend (blobs), Settings | cat-file, diff |
| `index_editor` | IndexEditorView | IndexEditorVM | Backend, JobQueue | `show HEAD:`, `show :0:`, `apply --cached`, `update-index` |
| `conflict_solver` | ConflictSolverView | ConflictSolverVM | Session, JobQueue | ls-files -u, cat-file, merge-file, add |
| `blame_window` | BlameView | BlameVM | Backend | blame --porcelain/--incremental, log -L |
| `investigate` | InvestigateView | InvestigateVM | InvestigateService | blame -C -C -M, log -L, log -S/-G |
| `scoped_git_log` | ScopedLogView | ScopedLogVM | Backend | log --follow -- path |
| `agent_window` | AgentWindowView | AgentWindowVM | AgentService | worktree add/remove, diff, provider CLI |
| `prefs_window` | PrefsView | PrefsVM | Settings | `git config --global` |
| `clone_wizard` | CloneView | CloneVM | JobQueue, Registry, Credential | clone --progress |
| `repo_settings` | RepoSettingsView | RepoSettingsVM | Session | config --local, remote * |
| `stage_view` | StageView | StageViewVM | Session, JobQueue | status, add, restore --staged |
| `interactive_rebase` | InteractiveRebaseView | RebasePlanVM | JobQueue | log, rebase -i (sequence editor bridge) |
| `merge_rebase_cherrypick` | MergeRebaseView | MergeRebaseVM | JobQueue, Session | merge, rebase, cherry-pick, log A..B |
| `credential_helper` | CredentialView | CredentialVM | CredentialService, AskpassServer | (askpass protocol) |
| `commit_dialog` | CommitDialogView | CommitDialogVM | Session, JobQueue | status, commit -F -, push |
| `add_branch_dialog` | AddBranchView | AddBranchVM | Session, JobQueue | for-each-ref (suggestions), switch -c / branch |

### 4.3 Testing pyramid

| Level | Scope | Runs with | Count target |
|---|---|---|---|
| Unit | core models, parsers (captured output), GraphLayout, PatchBuilder, progress parser | no display, no git | many, fast |
| Git integration | CliBackend + CliOperations on generated temp repos | real git, isolated config | one per op/edge case |
| ViewModel | every VM with FakeGitBackend + fake JobQueue clock | no display | one suite per VM |
| UI | existing instantiation/docking/renderer/theme tests + "bind VM, assert widget state" | GTK headless | keep current + per View |
| Visual | `--render-all --demo` vs. baseline PNGs | GTK headless | all 23 screens |
| Manual smoke | checklist per stage on real repos/remotes | developer | per stage |

---

## 5. Risks and mitigations

| Risk | Mitigation |
|---|---|
| CLI output parsing breaks across git versions/locales | `LC_ALL=C`, only machine formats (`-z`, `--porcelain`, custom `--format`), minimum git version check, parser tests per supported version |
| Main-loop stalls on large repos | everything streamed/async, parse big outputs in a worker thread (`async_util.run_in_thread`), virtualised lists, perf timers in debug builds |
| Index lock contention with external git usage | `GIT_OPTIONAL_LOCKS=0` for reads, serial per-repo write queue, clear "index.lock exists" error with retry/remove option |
| Watcher storms during our own operations | watcher suppressed while a Job runs; single refresh at Job end; debounce |
| Hunk/line staging patch errors | `--recount`, `--unidiff-zero` only when needed, round-trip tests (stage → `git diff --cached` equals expected) |
| Refactor regressions in the mockup look | Stage 0 visual baseline, Stage 1 is behaviour-neutral, compat shims until tests migrate |
| Credential handling security | never log secrets, askpass bridge scoped per job (random token), secrets only in libsecret, D-Bus endpoint only on the session bus |
| Agent CLIs change output formats | provider adapters behind `AgentProvider`, version detection, raw-text fallback |
| Trademark/branding | done: renamed to NoGit. Before release, check that "NoGit" and the `dev.nogit` domain are free to use, and remove references to the original product from `docs/archive/superpowers/` and sample data |

---

## 6. Rough schedule

| Stage | Content | Estimate |
|---|---|---|
| 0 | Groundwork, baseline | 0.5 d |
| 1 | Structural refactor (no behaviour change) | 3–4 d |
| 2 | Core models + CLI backend (read) + graph layout | 4–5 d |
| 3 | Services (session, watcher, jobs, registry, settings) | 3 d |
| 4 | ViewModels + read-only screens | 6–8 d |
| 5 | Local write ops | 5–6 d |
| 6 | Remotes, network, credentials | 4–5 d |
| 7 | Merge/rebase/cherry-pick, conflict solver, interactive rebase, git-flow | 5–6 d |
| 8 | Investigate, reflog, agents, preferences | 5–7 d |
| 9 | Submodules | 8–9 d |
| 10 | Hardening, performance, packaging | 4–5 d (re-estimated 12–13 d) |
| | **Total** | **≈ 48–59 working days** (roadmap estimates; the detailed plans re-estimated most stages higher) |

Milestones: **M1** after Stage 4 — usable read-only git browser. **M2** after Stage 5 — daily local
workflow. **M3** after Stage 7 — full git client. **M4** after Stage 10 — release candidate.
