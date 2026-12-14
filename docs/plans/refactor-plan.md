# Refactor plan: lower the cost of adding features

Status: Phases 0–5 implemented on `phase-5-test-suite` (not yet merged to `main`); Phase 6 not started. Originally measured on `main` at `ead5ffc` (2026-12-09). Review of the whole plan: [refactor-review.md](refactor-review.md).

## Why

The codebase is about 150k lines (Vala + `.ui`): 30k UI, 24k viewmodels, 12k services, 12k git, 7.5k fixtures, 39k tests.
Features cost too much because one change has to be repeated in many places:

- **The submodules commit (`4c9bb80`) touched 113 files** (+14.5k lines).
- **Adding one git operation** (for example `delete_tag`) touches about 12 files today:
  `git_backend.vala` (interface) → `cli_operations.vala` → `fake_git_backend.vala` →
  `repository_operations.vala` (enum value, params, `switch` case, wrapper method) → `tag_stash_commands.vala` →
  `tag_stash_actions.vala` → `panel_rows.vala` (menu) → up to 4 window views (`*Actions.install`) →
  tests in `test_cli_operations`, `test_fake_operations`, `test_viewmodels`, `test_window_instantiation`.

**Goal:** a new operation touches about 6 files, and a new panel feature is wired once instead of 3–4 times.

The phases are ordered so each one makes the next one smaller. Every phase can ship on its own, and the app keeps working after each step.

| # | Phase | Size | Payoff |
|---|-------|------|--------|
| 0 | Dead code and stale docs | S | Less to read; no risk |
| 1 | Remove the static "sample mode" and `SampleData` | M | One code path per view; UI no longer depends on fixtures |
| 2 | One main window built from panels | L | **Biggest win**: features are wired once, not 3–4 times |
| 3 | Typed operation pipeline (no `OpKind`/`OpParams`) — **done** | M | Adding an operation becomes one method |
| 4 | Backend interface and test double | M–L | Stop writing git twice |
| 5 | Test suite restructure | M | Fewer brittle tests that are cheaper to change |
| 6 | Split very large files | opportunistic | Easier to navigate |

---

## Phase 0: dead code and stale material (S, no behaviour change)

> **Status: implemented.** The remaining items were finished on 2026-12-14: unused symbols deleted, test-only methods decided (kept as commented test hooks, or deleted with their tests moved to the production path), "Stage N" comments rewritten, `git-backend.md` moved to `docs/archive/`, README and `meson.build` links fixed. See [refactor-review.md](refactor-review.md).

### 0.1 Unreferenced symbols (declared, never used in `src/` or `tests/`)

These were checked with `git grep -w`: each name has exactly one hit, its declaration.

- `src/ui/widgets.vala`: `populate_agent_log_box`, `populate_blame_code_view`, `populate_branch_rows_with_swatches`, `populate_commit_header`, `populate_repo_list` (left over from the mock-up; see Phase 1)
- `src/ui/views/view_helpers.vala`: `populate_commit_files_list`, `prefix_lines`
- `src/ui/factories/history_actions.vala`: `bind_abort_button`
- `src/ui/views/setup/prefs_view.vala`: `select_category`
- `src/fixtures/sample_data.vala`: `index_editor_staged_lines`, `index_left_ribbons`, `index_right_ribbons`, `investigate_nav_commits`, `propulsion_overview_markers`, `propulsion_ribbons`, `scoped_log_commits`, `scoped_log_files`
- `src/services/agents/agent_service.vala`: `all_real_providers`, `detect_provider`
- `src/services/app_services.vala`: `check_git_supported`
- `src/services/auth/credential_service.vala`: `has_prompt_handler`
- `src/services/registry/repository_registry.vala`: `group_descendants`, `is_group_ancestor`
- `src/services/watch/directory_tree_monitor.vala`: `status_dir_changed`
- `src/viewmodels/view_model.vala`: `report_error`
- `src/viewmodels/commands/submodule_commands.vala`: `run_set_branch`
- `src/viewmodels/dialogs/merge_rebase_cherrypick_vm.vala`: `replace_selected_commits`
- `src/viewmodels/main/repository_status_vm.vala`: `cancel_write_job`
- `src/viewmodels/main/working_tree_vm.vala`: `same_file`
- `src/viewmodels/panels/commit_store.vala`: `author_name_at`, `author_time_at`
- `src/viewmodels/tools/compare_vm.vala`: `worktree_file`
- `src/viewmodels/tools/conflict_solver_vm.vala`: `mark_line_edited`, `prev_file`
- `src/viewmodels/tools/investigate_vm.vala`: `frame_path`, `jump_to_frame`

Some of these, like `prev_file`, `jump_to_frame` and `cancel_write_job`, may be features that were built but never wired up. Decide for each one: wire it or delete it.

### 0.2 Production methods used only by tests (review one by one)

Keep the deliberate test hooks (`set_test_hook`, `set_choose_test_handler`, `set_open_window_hook`, `set_test_saved_credentials`, `fail_next`, `set_delay`, …).
Check the rest. They are either missing features or API kept alive only for tests:
`BranchCommands.checkout_detached`, `RemoteCommands.format_push_summary`, `SubmoduleCommands.discard_submodule_pointers`,
`RepoSettingsViewModel.remove_selected_remote`, `RepoSettingsViewModel.submodule_update_async`, `Format.change_summary`,
`GraphPanelViewModel.load_all_async`, `CommitDetailsViewModel.load_now`, `CommitStore.parent_index_at`,
`RepositoriesPanelViewModel.find_submodule_row`, `ConflictDocument.first_line_of_region`, `InvestigateService.investigate_range`,
`AutoFetchService.trigger_now`, `ErrorMapper.parse_would_overwrite_paths`, `ConfigSnapshot.get_all`, `Renderers.draw_diff_ribbons`.

### 0.3 Build and config

- The meson option `demo` defines `NOGIT_DEMO`, but no source file reads it. Delete the option.
- `AppServices` detects the fake backend by its type name (`get_type ().name ().has_suffix ("FakeGitBackend")`). Replace this with an explicit constructor flag.

### 0.4 Stale comments and docs

- There are 62 `Stage N` references in `src/`. Many describe states that are long gone, for example `LogWindowView`: *"the other panels still show sample data (Stages 4.4–4.5)"*, and `RepoSettingsView`: *"placeholders for Stages 6 and 8"*. Rewrite them to describe the code as it is now, or delete them.
- `git-backend.md` (76 KB), `docs/plans/*` (24 files) and `docs/superpowers/*` (10 files) are finished stage plans and reviews. Move them to `docs/archive/` or delete them, since git keeps the history.
  Keep `docs/architecture.md` as the single living document.
- `docs/architecture.md` still names `LauncherView`, which has been removed. The layering comment in `meson.build` points to `git-backend.md §1.1`.

### 0.5 Remove the Start window (decided 2026-12-09; implemented 2026-12-11)

> **Status: implemented** in Phase 2 (`ef25eff`). `StartView`, `ui/start_window.ui`, and `tests/baseline/start_window.png` are deleted; start-up with no repository or open errors now shows an empty `MainWindowView` (`session == null`) with `ErrorPresenter.present_dialog`.

The Start window (`start_window`: `ui/start_window.ui`, `src/ui/views/setup/start_view.vala`) is the only screen this plan removes. It does three jobs today, and each needs a home before it goes:

| Job | Where it happens | Needs |
|---|---|---|
| Start-up with no recent repository (first run already done) | `Application.start_normally` → `StartupAction.START_WINDOW` | The empty main window (see below) |
| Shows why opening a repository at start-up failed (git missing, git too old, not a repository, corrupt repository, …) | `Application.show_start_window (err)` from `open_repository_file` and `open_last_repository` | The `ErrorPresenter` dialog over the empty main window |
| Hosts Open / Clone / Init and closes itself once a repository opens | `repository_actions.vala:59`, `clone_dialog_view.vala:257`, `application.vala:499` | Removed along with the window |

**Also update:** `ScreenRegistry` (`SCREEN_ORDER`, `SPECS`, the view factory and the list at line 204), `StartupAction.START_WINDOW`, `shortcut_registry.vala:47`, `meson.build` `ui_files`, `resources/nogit.gresource.xml`, `po/POTFILES.in`, `tests/baseline/start_window.png`.

**Tests to move:**
- `test_robustness_repo` r1, r2, r3 and one more check at line 431 assert the error text in the Start window. Point them at the replacement.
- In `test_repository_switching`, `open_from_start_window` goes, and the start-up decision checks at lines 504 and 518 change.
- `test_window_instantiation` has a spec check at line 542 and the screen list at line 208.

**Replacement (decided 2026-12-09): an empty main window.** When there is no repository to open, start-up shows the main window style picked in the Welcome Wizard (`settings.main_window_style`: Standard, Log or Working Tree) with no repository loaded. The user adds one from the **Repository** menu (Open / Clone / Init).

How it fits the existing code:
- **The Repository menu already works without a repository.** Its items are app-level actions (`app.repo_open`, …), so nothing new is needed there.
- **Opening from a main window already switches in place.** `RepositoryActions.open_path` calls `RepositorySwitch.request`, which uses `ScreenNavigator.switch_repository`, then `View.load_into`. That path currently refuses a window with no session (`navigator.vala:247`, *"This window does not show a repository"*). It needs an "empty" branch: there is no old session to release, and if the open fails, the window stays empty instead of rolling back to a previous repository.
- **Start-up open failures** show the `ErrorPresenter` dialog over the empty window, the same dialog Repository → Open already uses (`ErrorPresenter.present_dialog (…, ErrorContext.REPO_OPEN, …)`). The robustness tests r1–r3 then assert the dialog text instead of the Start window labels.
- **`StartupAction.START_WINDOW` becomes `EMPTY_MAIN_WINDOW`.** `Application.show_start_window (err)` becomes "show the empty main window, then the error dialog".
- **Main screens need to allow "no session."** They currently require one (`ScreenRegistry.needs_repository`, `navigator.vala:110`). Each main view must then handle `context.session == null` by showing empty panels, with no repository actions, banners or watchers.

**Sequencing: do this with Phase 2, not before it.** Today that "no session" state would have to be added to three separate views. `LogWindowView` alone reads `context.session` 17 times, and its panel wiring assumes a session throughout. After Phase 2 there is one `MainWindowView`, and the dock workspace already has an empty-state widget (`DockWorkspace.empty_state`). So the empty state is written once, and the Start window is deleted in the same change. Until then the Start window stays as it is.

### Screens: only the Start window is removed

No other screen goes away in any phase. The rest of the plan changes how screens are built, not which ones exist:

- **Phase 1** renders the same screens through demo data instead of the sample path.
- **Phase 2** builds Standard, Log and Working Tree from one view with three dock profiles. Users still pick between the same three window types, and the screen ids `standard_history`, `standard_local_files`, `standard_agents`, `log_window` and `working_tree_window` stay in `ScreenRegistry`.
- **Phase 5** may trim the visual baseline images. The screens themselves stay.

---

## Phase 1: remove the static sample mode (M)

> **Status: implemented** (2026-12-11).

> **Detailed plan:** [phase-1-sample-mode-removal.md](phase-1-sample-mode-removal.md). The investigation found that the sample branches below are already unreachable. `Navigator.build` attaches the demo session to every repository screen, so current renders come from the live path. The real work is moving the fixture types out of live widgets and replacing `ViewContext.demo`.

### Problem

Several views had **dead sample branches** alongside their live `RepositorySession` path:

1. **Live:** a view model over a `RepositorySession`.
2. **"Static Sample Mode":** originally built for `--render-all` and tests without a session, filling widgets directly from mock-up data in `Fixtures.SampleData` (later made unreachable once `Navigator.build` attached the demo session).

Examples: `conflict_solver_view.vala:270` (`configure_conflict_solver`), `workflow_dialog_view.vala:69` (interactive rebase sample list), `commit_dialog_view.vala:20`, `add_branch_dialog_view.vala:56`, `agent_window_view.vala:63`, and 5 `context.demo` branches.

Production widgets also use mock-up types as their real data model:
`DiffPanes`, `IndexEditorView` → `Fixtures.DiffLine` and `Fixtures.RibbonSpec`; `JournalCanvas` → `Fixtures.JournalCommit` and `Fixtures.RefPill`; `Renderers` → several.
As a result, `nogit_ui` links `nogit_fixtures`, and the release binary ships 7.5k lines of fixtures.

`--demo` already runs the real view models over `FakeGitBackend`, so the sample path is redundant.

### Plan

1. Move the view-data types that real widgets use (`DiffLine`, `RibbonSpec`, `JournalCommit`, `RefPill`, overview markers) out of `Fixtures` into `ViewModels` (or a small `ui/model` namespace).
2. Make `--render-all`, the gallery, `test_visual_baseline` and `test_window_instantiation` open every screen over a demo session (`FakeGitBackend` + real view models), the same way `--demo` does.
3. Delete the sample branches in the views, the `populate_*` helpers in `widgets.vala` that only served them, `ViewContext.demo`, and the mock-up classes in `sample_data.vala` (1.5k lines). Keep only what `--demo` needs to seed the fake backend.
4. Drop `nogit_fixtures_dep` from `src/ui/meson.build`. Only `app` (for `--demo`) and `tests` link fixtures. Add this rule to `test_layering`.

**Risk:** visual baselines change once. Re-baseline in a single dedicated commit.

---

## Phase 2: one main window built from panels (L, biggest payoff)

> **Status: implemented** (2026-12-11). **Detailed plan:** [phase-2-main-window-panels.md](phase-2-main-window-panels.md). Keeps screen, profile, and panel IDs plus saved layout files; unifies panels into `ui/panels/*.ui` via `PanelTemplate`/`PanelCatalog`, menus into `ui/main_menu.ui`/`ui/menus/*.ui`, view models into `MainWindowModels`, three main views into `MainWindowView` (`main_chrome_classic.ui` / `main_chrome_standard.ui`), and replaces the Start window with empty `MainWindowView` (§0.5).

### Problem

Standard, Log and Working Tree are three separate `.ui` files (1845 + 759 + 829 lines) and three separate views.
They redefine **the same panels** under prefixed ids (`log_*`, `wt_*`, `standard_*`):

- Log and Working Tree share 31 panel ids (after stripping the prefix).
- Log and Standard share 16; Working Tree and Standard share 12.

Every window view repeats the same wiring sequence, for example `LogWindowView.configure` versus `WorkingTreeView.configure`:

| Wiring call | Times called across views |
|---|---|
| `OperationFeedback.attach` | 6 |
| `ToolActions.install` | 5 |
| `BranchActions.install` | 4 |
| `HistoryActions.install` | 4 |
| `TagAndStashActions.install` | 4 |
| `RemoteActions.install` | 3 |
| `SubmoduleActions.install` | 3 |
| `OperationBanner.attach_before` | 3 |
| `SubmoduleSyncBanner.attach_before` | 3 |
| `NetworkStatusBar.attach_after` | 3 |

That is why the change-frequency hotspots are `main_standard_window.ui`, `standard_window_view.vala`, `main_log_window.ui`, `log_window_view.vala`, `main_working_tree_window.ui` and `working_tree_view.vala` (14–17 of the last 40 commits each).

The docking system (`docking.vala`) **already** models every main window as a `DockProfile`: `LOG_PROFILE`, `WORKING_TREE_PROFILE` and `STANDARD_*_PROFILE`. The `.ui` files and views are duplicates layered on top of it.

### Target

```text
MainWindowView (one class, one small .ui for chrome: header bar, banners, status bar)
  ├─ DockProfile  → which panels, default layout, title  (Log / Working Tree / Standard modes)
  └─ Panel instances, each self-contained:
       RepositoriesPanel, BranchesPanel, GraphPanel, CommitDetailsPanel, FilesPanel,
       ChangesPanel (diff), CommitBoxPanel, StatusListsPanel, AgentsPanel, …
       each = Gtk composite template (own small .ui) + its ViewModel + its bindings
```

- Actions, banners, feedback and the status bar are installed **once**, in `MainWindowView`.
- Switching window type becomes switching the profile on the same view. This simplifies `ScreenNavigator.switch_screen` and `RepositorySwitch.request_screen`, and removes most of the type-switch code in `navigator.vala`.
- `panel_rows.vala` (1.7k lines of row factories for every panel) is split into the panels that use it.
- `ScreenRegistry` keeps every screen id. `standard_*`, `log_window` and `working_tree_window` map to the same view with a different profile, so no window type is removed.

### Steps

1. Define a `Panel` base (`Gtk.Widget` subclass + `bind (ViewContext)` + `cleanup ()`), following the weak-ref rules in `view.vala`.
2. Extract one panel at a time, starting with `BranchesPanel` (used in all three windows), then `ChangesPanel`/diff, `FilesPanel`, `GraphPanel` and `RepositoriesPanel`.
   After each extraction, the three existing views use the panel instead of their own copy. Each extraction is a separate, shippable commit.
3. Once all shared panels are extracted, merge the three views into `MainWindowView` + profiles, and delete the three main `.ui` files.
4. Migrate saved dock layouts: keep the existing layout JSON keys, or add a one-time key migration in `Docking.layout_from_json`.
5. Let `MainWindowView` run without a session (empty panels, no repository actions), allow a repository switch from that state, and replace the Start window with it (section 0.5).

**Risk:** this is the largest change. Doing it panel by panel keeps every step testable. `test_repository_switching` and the docking tests are the safety net.

---

## Phase 3: typed operation pipeline (M) — Implemented

> **Detailed plan:** [phase-3-typed-operation-pipeline.md](phase-3-typed-operation-pipeline.md) (**status: implemented**). Instead of the queue-lease sketch originally drafted below, the implementation uses typed **operation objects** (`RepoOp` subclasses under `src/services/operations/ops/*.vala` run by `RepoOpJob`) so work stays inside the queue's `job.run ()` and remote retry re-submits `retry_copy ()`. A characterization test ([tests/test_operation_outcomes.vala](../../tests/test_operation_outcomes.vala)) pins every public method first.

### Problem

`RepositoryOperations` (1.6k lines) dispatches every write through:

- a 52-value `OpKind` enum;
- an untyped `OpParams` bag (`str_a`, `str_b`, `str_c`, `flag_a`, `flag_b`, `index`, `oid`, 13 request fields, …);
- a giant `switch` in `RepoOpJob.run`;
- special cases keyed on the kind inside `run_op` (`FETCH` keeps refs from before; `REBASE`, `CHERRY_PICK` and `REVERT_MANY` set the cancel noun).

Adding an operation means four edits in this file alone. A mixed-up `str_a`/`str_b` compiles cleanly.

Vala has no async lambdas, which is presumably why this pattern was chosen.

### Plan

Invert control so that each public method calls git directly with typed arguments. The queue grants a **lease** (serialization slot + cancellable + bookkeeping) instead of running a closure:

```vala
public async OpOutcome delete_tag (string name) {
    var op = yield lease (_("Deleting tag"), RefreshScope.REFS);
    try {
        yield backend.delete_tag (op.info, name, op.cancellable);
    } catch (GLib.Error e) {
        op.fail (e);
    }
    return yield op.finish (_("Deleted tag %s").printf (name));
}
```

`lease ()` enqueues a `LeaseJob` whose `run ()` waits until the caller calls `finish ()`, so per-repository serialization and cancellation stay the same.
Options such as `user_visible`, `job_kind`, `suppress_git_code` and `context_note` move onto the lease object, which removes the 11-parameter `run_op` signature.

Steps:
1. Build a prototype with 3 operations (one local, one sequencer, one network).
2. Move the remaining operations over in batches.
3. Delete `OpKind`, `OpParams` and `RepoOpJob`.

At the same time, remove the viewmodel `*Commands` methods that only forward a call (about 12 of 60, for example `TagStashCommands.delete_tag`, `BranchCommands.*` and 9 in `HistoryCommands`).
Callers then use `session.operations` directly. Commands that validate or combine steps stay.

---

## Phase 4: backend interface and test double (M–L)

> **Status: implemented** ([phase-4-backend-contract.md](phase-4-backend-contract.md)). We **kept** `FakeGitBackend` instead of shrinking it to a stub, because tests depend on its write semantics (~370 operation calls and ~300 direct uses of its internals). All 27 interface defaults on `GitBackend` and `GitOperations` are now `abstract`, and `tests/test_backend_contract.vala` runs shared scenarios against both real git (`CliHarness`) and `FakeGitBackend` (`FakeHarness`), replacing `test_fake_operations.vala`, `test_fake_backend.vala`, and the mirrored half of `test_cli_operations.vala`. Running `--demo` on a real temporary repository remains deferred.

### Problems

1. **Silent no-op defaults.** About 20 `GitOperations` methods are `virtual … {}` with empty bodies (`submodule_update`, `submodule_sync`, `submodule_add`, `write_commit_graph`, `rebuild_index`, `start_maintenance`, …).
   A backend that forgets one does nothing, and no error appears. Make them `abstract`.
2. **Git is implemented twice.** `FakeGitBackend` is 5.5k lines that re-implement git semantics in memory (merge, rebase, push/pull modes, submodules, …), and every new operation must be written there too.
   `test_fake_operations.vala` (1.7k lines) **mirrors `test_cli_operations` test for test**: `branch_operations` / `branch_operations_cli`, `tags_and_stashes` / `tags_and_stashes_cli`, `stage7_merge_…` in both, `interactive_rebase` in both, and so on. These are tests of the test double.
3. **`CachedGitBackend` is mostly forwarding.** 34 of its 36 methods only call `inner`.

### Plan

- **Short term:** turn the mirrored tests into **one contract suite** that runs the same scenarios against `CliOperations` (temp repo via `RepoBuilder`) and `FakeGitBackend`. Then delete `test_fake_operations.vala` and `test_fake_backend.vala`. The fake can no longer drift without a test failing.
- **Long term (recommended):** shrink the fake to a *scriptable stub* (canned read results, failure injection, delays, call counts). That is what view-model and window tests actually need.
  - Tests that depend on real git behaviour use real git in temp repos (the `*_workflow` suites already do).
  - `--demo` builds a temp repository with real git from a seed script. Git is already a hard runtime dependency (`>= 2.38`), so nothing new is required.
  - This removes most of the 5.5k lines and the second implementation of every feature.
- **Optional:** make `CachedGitBackend` cache only the methods it caches. Either split `GitBackend` into a small `CachedReads` interface plus the rest, or have the session call `raw_backend` directly for uncached reads. Do this only if it falls out naturally from the other work.

---

## Phase 5: test suite (M, can run alongside the other phases)

Detailed plan: [phase-5-test-suite.md](phase-5-test-suite.md). It adds one item not listed below, moving timing budgets into a `perf` suite, because they caused three false failures during the Phase 2–4 reviews. It also finds two items already done: hard-coded counts (Phase 2), and visual baselines, now one per screen with no reduction needed.

- **Hard-coded counts break on every new screen.** Examples: `/windows/registry_covers_all_23_screens`, `/windows/all_23_screens_build_and_render`, `/windows/all_19_drawing_areas_attached`. Derive the expected sets from `ScreenRegistry` and the `.ui` files.
- **Tests named after milestones.** Rename tests named after milestones to the behaviour they check. Split the "review fixes" grab-bags into the feature suites they belong to.
  Examples: `stage7_*`, `stage8_*`, `stage9_*`, `step52_`, `step55_`, `step56_`, `step57_`, `step58_`, `step59`, `stage7_review_fixes_window`, `stage7_review_cli_ops`.
- **Monolithic files:**
  - `test_window_instantiation.vala` (6.5k lines, 50 tests) and `test_viewmodels.vala` (6.1k lines, 64 tests). Split them by feature. After Phase 2, split them per panel.
  - Single-test workflows: `test_local_workflow` is one test of about 700 lines, and the `*_workflow` suites have 2–3 tests each. Split them into named scenarios so a failure points at what broke.
- **Docking tests:** merge `test_log_docking` and `test_main_windows_docking` into one docking suite after Phase 2.
- **Visual baselines:** 28 PNGs (3.3 MB). The submodules commit rewrote 12 of them. After Phase 2, keep one baseline per dock profile and one per tool/dialog. Re-baseline in commits that do nothing else.
- **Build time (optional):** 42 test executables each link the full layer stack. Grouping the small unit suites into one runner would cut link time.

---

## Phase 6: split very large files (when you next touch them)

| File | Lines | Split |
|---|---|---|
| `src/fixtures/fake_git_backend.vala` | 5515 | Mostly removed by Phase 4 |
| `src/git/cli/cli_operations.vala` | 3042 | By area: index/commit, refs/tags/stash, sequencer (merge/rebase/cherry-pick), remotes, worktrees/submodules |
| `src/ui/docking.vala` | 2301 | GTK-free model (`DockNode`, `DockLayoutState`, JSON, drop-zone math) → can be unit-tested without a display; widgets (`DockFrame`, `DockWorkspace`); profiles |
| `src/ui/views/tools/conflict_solver_view.vala` | 2213 | Shrinks after Phase 1; split panes, toolbar and navigation |
| `src/git/cli/cli_backend.vala` | 1992 | By read area, mirroring `cli_operations` |
| `src/ui/factories/panel_rows.vala` | 1693 | Absorbed into panels (Phase 2) |
| `src/services/operations/repository_operations.vala` | 1613 | Shrinks with Phase 3 |
| `src/services/agents/agent_service.vala` | 1425 | Worktree management versus conversation/process handling |
| `src/ui/widgets.vala` | 1226 | Grab-bag; shrinks after Phase 1, then split by topic |

---

## Suggested order

1. **Phase 0** first: low risk, and it makes the rest easier to read. The exception is 0.5 (Start window), which lands with Phase 2.
2. **Phase 5 renames and hard-coded counts**: quick wins that can happen any time.
3. **Phase 1 before Phase 2**: without the sample path there is less code to move into panels.
4. **Phase 2**: the main win for feature work.
5. **Phase 3**, then **Phase 4**.

## Explicitly not proposed

- Dropping MVVM or the layering. Both work and are enforced by `test_layering`.
- Splitting `GitBackend`/`GitOperations` into many small interfaces now. It adds churn without reducing feature cost until Phase 4 settles what the fake looks like.
- Replacing the docking system. It is already the right abstraction; the problem is the duplicated windows on top of it.

## How to measure

- **Files touched to add one write operation, end to end:** from about 12 today to about 6 or fewer.
- **Places that wire a panel feature into windows:** from 3–4 to 1.
- **Lines:** `src/fixtures` and the three main window `.ui` files and views drop by roughly 10k in total.
