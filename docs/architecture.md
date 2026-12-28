# NoGit Architecture

NoGit is structured as an MVVM desktop application in Vala on top of a strict, GTK-free core stack.

## 1. Layering and Dependencies

Dependency direction is strictly one-way (enforced at build/test time by [tests/test_layering.vala](../tests/test_layering.vala)):

```text
core <- git <- services <- viewmodels <- ui <- app
          ^                                     ^
          \--- fixtures (--demo and tests only) /
```

- **`src/core/` (`NoGit.Core`):** Application ID (`dev.nogit.NoGit`), `BuildConfig` (`VERSION`, `VCS_TAG`, `LOCALEDIR`, `LIBEXECDIR`, `GETTEXT_DOMAIN`), `GitError`, `Oid`, `GitVersion`, utilities (`LruCache`, `JsonStore`, `Debouncer`, `StartupProfiler`, `PathUtil`, `Similarity`), and immutable domain models (`Commit`, `Diff`, `Ref`, `Status`, `Submodule`, `Worktree`, `Conflict`, `Blame`, `Investigate`, `Agent`).
- **`src/git/` (`NoGit.Git`):** Abstract `GitBackend` / `GitOperations` interfaces, `GitRunner` (async NUL-delimited process execution, timeout/cancellation, `--encoding=UTF-8`), `BatchReader` (`git cat-file --batch`), `CliBackend` / `CliOperations`, `ErrorMapper`, `PatchBuilder`, `RefNameRules`, `GraphLayout`, and line-by-line parsers in `src/git/parsers/`.
- **`src/services/` (`NoGit.Services`):**
  - `AppServices` (including `in_memory`, true when `raw_backend is InMemoryBackend`), `SettingsService` (`dev.nogit.NoGit.gschema.xml`), `SessionManager`, `RepositorySession` (live repository state owner).
  - `CachedGitBackend` (`src/services/cache/cached_git_backend.vala`): commit/status/diff/graph caching over `GitBackend`.
  - `DirectoryTreeMonitor` & `RepositoryWatcher` (`src/services/watch/`): GLib `inotify` watching with automatic fallback to interval polling on network filesystems (`cifs`, `nfs`, `sshfs`, `fuse.*`, configurable via `NOGIT_TEST_FS_TYPE`), plus targeted `.git/modules/<name>/` monitoring (`RefreshScope.SUBMODULES`) skipping `objects/` and `logs/`.
  - `AskpassServer`, `CredentialService` (`libsecret`), `AutoFetchService`, `JobQueue`, `RepositoryOperations`.
  - `AgentService`, `ClaudeCodeProvider`, `CodexProvider`, `AgentProcess` (`src/services/agents/`).
  - `WorktreeService`, `WorktreeColors`, `WorktreeFileCopier`, `SubmoduleInitWorktreeJob` (`src/services/worktrees/`; see §5a).
- **`src/fixtures/` (`NoGit.Fixtures`):** In-memory `FakeGitBackend` and deterministic fixture repositories, linked only by `app` (for `--demo`) and tests (never into `core`, `git`, `services`, `viewmodels`, or `ui`).
- **`src/viewmodels/` (`NoGit.ViewModels`):** GTK-free observable GObjects backing every screen, panel, and tool (`GraphPanelViewModel`, `ChangesPanelViewModel`, `WorkingTreeViewModel`, `CommitBoxViewModel`, `ConflictSolverViewModel`, `CompareViewModel`, `IndexEditorViewModel`, `BlameViewModel`, `InvestigateViewModel`, `AgentWindowViewModel`, plus dialog/workflow VMs). `ToolbarCatalog`, `ToolbarDefaults`, and `ToolbarLayout` (`src/viewmodels/toolbar/toolbar_layout.vala`) define the configurable toolbar catalog, built-in defaults, and pure layout normalization/editing rules, backed by `ConfigureToolbarViewModel`.
- **`src/ui/` (`NoGit.UI`):** GTK 4 layer. Theme CSS & icon theme (`Theme`), UI renderer models (`render_models.vala`), custom Cairo renderers (`Renderers`), dockable workspace (`DockWorkspace`), reusable custom widgets (`GraphCanvas`, `DiffPanes`, `JournalCanvas`, `Confirm`, `OperationBanner`), `ShortcutRegistry`, `AccessibilityHelper`, `ShortcutsWindow`, factory binders (`PanelRows`, `StatusLists`, `CommitBoxBinder`, `ContextMenu`, `ErrorPresenter`, `OperationFeedback`, `RepoSwitcher`, action installers), shared panel fragments (`ui/panels/*.ui` via `PanelTemplate`, `PanelCatalog`, and `PanelContext`), unified menu templates (`ui/main_menu.ui`, `ui/menus/*.ui`, `MainMenus`), `MainWindowView` / `MainLayout` / `MainWindowModels` over `main_chrome_classic.ui` and `main_chrome_standard.ui` (with `ToolbarBuilder` re-parenting existing `.ui` toolbar widgets and `ToolbarActions` / `ConfigureToolbarView` providing right-click customization), plus one `View` subclass per tool/dialog `.ui` family.
- **`src/app/` (`NoGit.App`):** `Application` (`HANDLES_OPEN` single-instance + `--new-instance`), `Navigator` / `ScreenRegistry`, `DemoServices`, and `Cli` (`--version`, `--list`, `--screen`, `--gallery`, `--render-all`, `--demo`).

## 2. Data & Mutation Flow

1. **Read path:** `View` widgets bind to `ViewModel` properties and `GLib.ListModel`s (`CommitStore`, `Gio.ListStore`). Large commit histories stream incrementally through `LogStream` with viewport-driven backpressure (`GraphPanelViewModel` + `GraphCanvas`) so 100 000+ commit repos open without O(N) UI widget instantiation.
2. **Write path:** User actions route through `RepositoryOperations` ([src/services/operations/repository_operations.vala](../src/services/operations/repository_operations.vala)) or `WorktreeWriter`, serialized per repository with explicit cancellation and `ErrorMapper` error classification. Each `RepositoryOperations` method instantiates a typed `RepoOp` ([src/services/operations/repo_op.vala](../src/services/operations/repo_op.vala), grouped under `src/services/operations/ops/*.vala`) and passes it to `run (RepoOp op)` (`RepoOpJob`).
   - **Adding a write/network operation:** (1) Subclass `RepoOp` in the matching `src/services/operations/ops/*.vala` file; (2) set `title`, `refresh_after`, `job_kind`, and `ok_summary` (plus `suppress_*` / `cancel_noun` if needed) in the constructor; (3) implement `execute (backend, session, ctx)` (and optional hooks `before_run`, `success_summary`, `annotate`, `retry_copy`, `next_commit_retry`); (4) add a 1–3 line public wrapper on `RepositoryOperations` calling `yield run (new YourOp (...))`; (5) add a characterization row in [tests/test_operation_outcomes.vala](../tests/test_operation_outcomes.vala) tagged with your `RepoOp` class name.
   - `OperationBannerViewModel` monitors `.git/` state (`MERGE_HEAD`, `rebase-merge`, `rebase-apply`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `BISECT_LOG`) and `CORRUPT` / `PERMISSION` conditions across every open window.
3. **Large-file & binary protection:** `LargeFileGuard` enforces a 4 MiB default soft truncation limit (with off-thread `Show Anyway` + `Cancel`) and a 200 MiB hard block across diffs, Blame, and Compare/Index Editor.

## 3. Window Lifecycle & Memory Safety

Vala closures inside instance methods implicitly capture `this`, creating reference cycles with `Gtk.Builder` and child widgets. Every `View` subclass follows the pattern enforced in [src/ui/views/view.vala](../src/ui/views/view.vala):

- Wire signal handlers inside `static` helper methods.
- Hold windows via `WeakWindowRef` and other `GLib.Object`s via `WeakObjectRef`.
- Unparent popovers and dispose view models in `View.cleanup ()`.
- `tests/test_windows_main.vala`, `tests/test_windows_dialogs.vala` and `tests/test_windows_tools.vala` verify window/builder/VM finalization across open-and-close cycles, split by feature.

### Main Window Composition & Empty State

- **Two chrome templates, five screen IDs:** [MainWindowView](../src/ui/main/main_window_view.vala) configures every main screen via [MainLayout](../src/ui/main/main_layout.vala): `CLASSIC` (`ui/main_chrome_classic.ui`: `log_window`, `working_tree_window`) and `STANDARD` (`ui/main_chrome_standard.ui`: `standard_history`, `standard_local_files`, `standard_agents`).
- **Panels (`PanelCatalog`):** Each panel fragment (`ui/panels/*.ui`) uses `@P@_` id placeholders expanded by `PanelTemplate.load` so shared panels instantiate with prefix-isolated widget IDs across profiles (`LOG_PROFILE`, `WORKING_TREE_PROFILE`, `STANDARD_*_PROFILE`).
- **Lazy view models (`MainWindowModels`):** [MainWindowModels](../src/ui/main/main_window_models.vala) owns panel/chrome view models lazily per window, wires shared selection/visibility links, populates `PanelContext`, and disposes all created view models in `View.cleanup ()`.
- **Unified menus (`MainMenus`):** [ui/main_menu.ui](../ui/main_menu.ui) and [ui/menus/*.ui](../ui/menus/toolbar_menus.ui) define one top menubar (`hidden-when="action-missing"` hides mode/layout-specific actions) and shared toolbar dropdown models.
- **Empty main window (`session == null`):** When no recent repository exists at start-up (`StartupAction.EMPTY_MAIN_WINDOW`) or a repository fails to open, `MainWindowView` renders in empty mode with chrome + `DockWorkspace.empty_state` (`"No repository open. Use Repository → Open, Clone or Initialize."`), title `"NoGit"`, no repository actions/banners/watchers, and `ErrorPresenter.present_dialog` for open errors.

### Re-hosting a window (Stage 11)

A main window (including an empty main window with `session == null`) can open or switch to another repository in-place (**Repositories panel**, **Repository → Open…**, Standard's repository switcher popover, or post-Clone from an empty window). The flow is in [src/app/navigator.vala](../src/app/navigator.vala) (`switch_repository`) and [src/ui/factories/repository_switch.vala](../src/ui/factories/repository_switch.vala) (`RepositorySwitch.request`, the one entry point):

1. The new session is opened first, so a failed open leaves the window untouched (or presents `ErrorPresenter.present_dialog` while keeping an empty window empty).
2. When a session is already open, `RepositorySwitchGuard` (viewmodels, pure) decides whether the switch can go ahead: a running job blocks it (offer "Open in New Window"), an edited amend message asks first.
3. `View.detach` removes the old view: it flushes dock layouts, runs `cleanup ()`, clears the window's attachments and releases any previous session reference.
4. `View.load_into` puts the new screen's content in the same `Gtk.Window`. The window's size and header bar are kept.
5. If loading fails, the old repository (or the empty main window when `old_session == null`) is restored in the same window.

The window's type (Standard, Log, Working Tree) changes the same way via `MainWindowView` + `MainLayout`: `ScreenNavigator.switch_screen` takes a new reference on the session before the old view releases its one, so nothing is reopened. `RepositorySwitch.request_screen` is its guard entry point. **Window → New Window** opens a second window through `View.open_from`.

Anything a view attaches to the window itself must go through `WindowAttachments` (`src/ui/views/window_attachments.vala`): handlers, shortcut controllers, window actions and window data. `WindowAttachments.clear ()` removes them all on detach; a view that adds to the window without registering would keep acting on the new repository. `tests/test_repository_switching.vala` checks that 20 switches leave the counts unchanged and that the old view is finalized.

## 4. Helper Binary (`nogit-askpass`)

[src/askpass/askpass_main.vala](../src/askpass/askpass_main.vala) compiles into `<libexecdir>/nogit-askpass` (GLib/GIO/`libsecret` only, never GTK) and fulfills three git subprocess hooks without interactive shells:

1. `GIT_ASKPASS` / `SSH_ASKPASS`: prompts the running GUI over `$NOGIT_ASKPASS_SOCKET`.
2. `credential get|store|erase`: bridges git credentials to `libsecret` (`--read-only` prevents keyring unlock popups during background fetch).
3. `sequence-editor`: safely applies pre-validated interactive rebase todo plans via `GIT_SEQUENCE_EDITOR`.

## 5. AI Coding Agents

- Providers (`claude`, `codex`) stay off until enabled in Preferences.
- Each conversation runs in an isolated linked worktree under `$XDG_DATA_HOME/nogit/worktrees/` (or the configured `ai-worktree-root`) on branch `nogit/agent/<slug>-<id>`. These show in the worktree list as AGENT; removing one goes through the agent session delete flow.
- `AgentProcess` scrubs `NOGIT_*`, `GIT_ASKPASS`, `SSH_ASKPASS`, `GIT_EDITOR`, and `GIT_SEQUENCE_EDITOR` before spawning providers, sets `GIT_TERMINAL_PROMPT=0`, and checks `/.flatpak-info` (`AgentSandbox.is_flatpak`) to report clear guidance when sandboxed.

## 5a. Worktrees

- **One list per session.** `WorktreeService` (`session.worktrees`, [src/services/worktrees/worktree_service.vala](../src/services/worktrees/worktree_service.vala)) is the only place that runs `git worktree list`. It holds a `GLib.ListStore` of `WorktreeSummary` (color, current/main/agent/missing flags, changed-file count, ahead/behind, folder name) and emits `changed`. It starts on demand (`start ()`), refreshes after ref, HEAD and config refreshes and when the watcher sees `<common dir>/worktrees/` change, uses the live session status for the current worktree and loads the others through `RepositorySummaryCache`. Agent worktrees are recognised by `AgentService.effective_worktree_root ()`.
- **Every surface reads it.** The switcher and the status bar chip (`WorktreeSwitcherViewModel`, [src/ui/factories/worktree_switcher.vala](../src/ui/factories/worktree_switcher.vala), which also installs `repo.worktree_switcher` on `Ctrl+Alt+W`), the Worktrees panel (`PanelKind.WORKTREES`, `WorktreesPanelViewModel`; both share ordering and filtering through `WorktreeListViewModel` and draw rows with `WorktreeRowWidget`), the window title (`RepositoryStatusViewModel`), branch rows (`BranchRow.worktree_color` / `worktree_here`), graph and journal pills (`RefPills.apply_worktrees`) and the Repositories panel (child rows via `RepositorySummaryCache.worktrees` for repositories not open in a window). They cannot disagree.
- **Colors** live in the repository's shared git config: `nogit.worktree.<id>.color`, where `<id>` is the worktree's admin name (`.git/worktrees/<id>`) and `main` is the main worktree. `WorktreeColors.PALETTE` is a fixed list of names; the UI maps each to a theme token (`wt_<color>`, CSS `.sg-wt-<color>`). `nogit.worktree.defaultColor` and the multi-valued `nogit.worktree.copyFiles` (patterns copied by `WorktreeFileCopier`) are per repository too; where new worktrees go is in GSettings (`worktree-location`, `worktree-root`, `worktree-name-pattern`, `worktree-after-create`), read by `WorktreeService.suggest_path`.
- **Writes** go through `RepositoryOperations`: `WorktreeAddOp` (add in one of three `WorktreeAddMode`s, copy files, store the color, queue submodule init), move, lock/unlock, remove and prune ops in `maintenance_ops.vala`. `WorktreeCommands` builds the `git worktree add` arguments and the dialog's command preview from the same code. `GitError.CHECKED_OUT_ELSEWHERE` covers git's "already checked out at" / "already used by worktree at" messages.
- **Switching** to a worktree is `RepositorySwitch.request` with its folder (in place, or a new window). Checking out a branch open elsewhere goes through `WorktreeHandoffPlan` (`branch_commands.vala`) and the handoff dialog instead of git's error. UI actions are in [src/ui/factories/worktree_actions.vala](../src/ui/factories/worktree_actions.vala) (`repo.worktree_*`, `repo.new_worktree*`, `repo.remove_worktree`, `repo.prune_worktrees`).
- **Opening a linked worktree folder** never adds its own registry entry: `RepositoryRegistry.fold_linked_worktree` folds it into the main repository's entry.

## 6. Testing Pyramid

| Suite | Scope |
|---|---|
| `ui` | XML/GtkBuilder schema & `.ui` validation, `gschema_validate`, `desktop_validate`, `metainfo_validate`, `accessibility`, `i18n` |
| `unit` | Layering rules, core models/utils, git parsers, `GraphLayout`, `FakeGitBackend` services/outcomes, the view models split by area (`vm_history`, `vm_working_tree`, `vm_refs_and_remotes`, `vm_sequencer`, `vm_submodules`, `vm_tools_and_setup`), `pot_currency`, `install_layout` |
| `perf` | Timing budgets, each measured as the median of `NOGIT_PERF_RUNS` runs (default 3), run serially by `ci.sh` (`--no-perf` skips). Functional tests keep only 10× guards |
| `git` | Real `git` CLI runner, streaming, cancellation, error mapping, `CliBackend`, `RepositoryWatcher`, `services_integration`, plus `backend_contract` (shared scenarios run identically against `CliOperations` and `FakeGitBackend` on built-from-scratch repositories; pre-seeded `/demo/*` fixtures still serve canned `diff`/`blame` for initial UI screens) |
| `integration` | Live windows (`windows_main`, `windows_dialogs`, `windows_tools`), docking (`docking`), local/remote/history/advanced/robustness workflows over real temp repos |
| `visual` | Pixel diff of every screen against `tests/baseline/*.png` (C locale under headless Weston) |
| `scale` | Opt-in (`./ci.sh --scale`) 1 000 000-commit fixture and 50 000-file status benchmark |
