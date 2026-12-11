# Phase 2: one main window built from panels

Status: **implemented** (2026-12-11), commits `95e9f1c`…`ef25eff` on `phase-2-main-window-panels`. Part of [refactor-plan.md](refactor-plan.md), Phase 2. Builds on Phase 1 (`bea0e80`…`a8642fa`). Includes the Start window replacement decided in refactor-plan.md §0.5. **Q1 decided (2026-12-11):** panels that differ between Standard and Log/Working Tree get **one design each** (§3a), not variants.

## 0. Deviations made during implementation

- **Class names:** Used `DockProfile.panel_kinds` (`PanelRef` + `PanelKind` + `PanelCatalog`) and `PanelTemplate.load` directly without a separate `DockPanel` widget base class; each panel binds a GtkBuilder fragment inside `src/ui/panels/*_panel.vala` using `static` callbacks and weak references only.
- **`ViewHelpers.mount_dock_workspace` fallback (step 2.5):** Accepts an empty `PanelMountEntry[0]` array and resolves `profile.panel_order` directly via `PanelCatalog`, allowing all main views to omit legacy entry tables once all panels were extracted.
- **Standard empty RepoSwitcher (step 2.6):** In addition to `DockWorkspace.empty_state` (`"No repository open. Use Repository → Open, Clone or Initialize."`), Standard empty mode attaches `RepoSwitcher.attach_empty` so users can immediately open a recent repository or `Open Repository…` from the header switcher button.
- **`RepositorySwitch.request` error reporting (step 2.6):** Switched `RepositorySwitch.request`'s failed `switch_repository` path from `Confirm.inform` to `ErrorPresenter.present_dialog` (with `ErrorContext.REPO_OPEN`), matching `RepositoryActions.open_path` and capturing `cached_git_version` before `View.detach` clears the outgoing view's context. Added `ErrorPresenter.set_test_hook` so robustness and repository-switching tests inspect the real presented `Gtk.Window` dialog.
- **Clone from empty window (step 2.6):** `CloneDialogView.open_cloned_repository` detaches modality on the clone dialog and switches an empty transient `MainWindowView` in-place via `Navigator.switch_repository` instead of opening a second window and closing the first.

## 0a. Visual baseline audit

- `tests/baseline/agent_window.png` (`bc2f436`, Phase 1 carry-over): removed hard-coded mock-up tab.
- `tests/baseline/standard_history.png`, `standard_local_files.png`, `log_window.png`, `working_tree_window.png`: re-baselined in dedicated commits during Step 2.2 panel merges (`07a6b20` Changes, `119ba59` Commit Box, `0271a70` Journal, `abfd2b3` Working Files, `d85c82e` Commit Files).
- `tests/baseline/standard_agents.png`: unchanged across Steps 2.2.11–2.6.
- `tests/baseline/start_window.png` (`ef25eff`, Step 2.6): deleted along with `StartView` / `ui/start_window.ui`, leaving 27 baselines matching all 27 screens in `ScreenRegistry.SCREEN_ORDER`.
- Chrome/view unification in Step 2.5 (`3399e58`) produced zero visual baseline diffs.

## 1. Goal

When Phase 2 is done:

- **One view class for all main windows.** `MainWindowView` serves Standard (History, Local Files, Agents), Log and Working Tree. A window type is a **layout**: a chrome template plus one or more dock profiles.
- **Each panel is defined once.** That means one `.ui` template plus one bind function, used by every window type that shows it.
- **Actions, banners, feedback and the status bar are installed once,** in `MainWindowView`.
- **One menu model for all main windows.**
- **Unchanged for users:** saved dock layouts, keyboard shortcuts, screen ids and the window types users pick.
- **One design per panel.** A panel looks and works the same in every window type that shows it (§3a). Main-window screenshots change where designs merge, and each window type gains the controls the other had.
- **Start window removed.** With no repository, start-up shows an empty main window in the style chosen in the Welcome Wizard. Repositories are added from the Repository menu.

**Measure of success:**
- **New action on every main window:** today that means one installer, 3 menu models, and up to 4 `*Actions.install` calls in views. Afterwards it is one installer and one menu entry.
- **New panel on a window type:** afterwards it is one entry in that profile.

## 2. What the code does today

### 2.1 Three views, five screens, five dock profiles

| Screen ids | View | `.ui` | Dock profiles (layout file) |
|---|---|---|---|
| `log_window` | `LogWindowView` (369 lines) | `main_log_window.ui` (759) | `LOG_PROFILE` (`log_layout.json`) |
| `working_tree_window` | `WorkingTreeView` (289) | `main_working_tree_window.ui` (829) | `WORKING_TREE_PROFILE` (`working_tree_layout.json`) |
| `standard_history`, `standard_local_files`, `standard_agents` | `StandardWindowView` (677) | `main_standard_window.ui` (1845) | `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`: one `DockWorkspace` per page of `main_mode_stack` |

**How docking is wired today.** Each `.ui` lays its panels out in a static `GtkPaned`/`GtkNotebook` tree. `ViewHelpers.mount_dock_workspace` then pulls the panel widgets out by object id (`PanelMountEntry ("graph", "log_panel_graph")`), detaches them, and builds a `DockWorkspace`. Saved layouts are keyed by **profile** (layout file) and **profile-local panel id**, not by object id.

### 2.2 Panel ids mean different things in different profiles

| Profile | Panel ids → what they show |
|---|---|
| Log | repositories, branches (graph-visibility checkboxes), graph, **commit = commit details**, **files = commit's files**, comments (placeholder), changes (commit diff) |
| Working Tree | repositories, branches (grouped), **files = working-tree status (unstaged/staged)**, **commit = commit-message box**, changes (working diff with hunk stage/unstage), journal |
| Standard History | sidebar (branches, all refs, stashes, reflog, recyclable, agents), graph, commit (details), files (commit's files), changes |
| Standard Local Files | directories, files (working status), commit (commit box, with push-after-commit), recent_commits (mini journal graph), changes (working diff, with hunk discard) |
| Standard Agents | sessions, conversation, composer |

So the same profile-local id can mean different panel **kinds**. The profile must map its ids to kinds.

### 2.3 How similar the same panel is across windows

The markup comparison strips the id prefixes and ignores action names.

| Panel | Pair | Similarity |
|---|---|---|
| Repositories | Log ~ WT | **1.00** (identical) |
| Branches | Log ~ WT | **1.00** (identical markup; different binders) |
| Changes | Log ~ Std History / WT ~ Std Local / Log ~ WT | 0.91 / 0.80 / 0.76 |
| Commit box | WT ~ Std Local | 0.89 |
| Commit details | Log ~ Std History | 0.83 |
| Graph | Log ~ Std History | 0.71 |
| Working files | WT ~ Std Local | 0.60 |
| Commit files | Log ~ Std History | 0.48 |
| Journal | WT ~ Std Local "recent_commits" | 0.49 |

Below about 0.85, Standard and Log/Working Tree are different designs, not drifted copies.

### 2.4 The binding code is already shared; the wiring is not

Panel binders already take widgets and a view model, for example:
- `PanelRows.bind_repositories` and `bind_local_branches`;
- `CommitPanels.bind`, `StatusLists.bind`, `CommitBoxBinder.bind`;
- `DiffPanes.attach` and `bind_toolbar`;
- `GraphCanvas.attach`, `JournalCanvas.attach`, `AgentPaneBinder`.

The duplication is in:

- **The `.ui` markup** (§2.3).
- **Each view's `configure ()`.** It creates the same view models, makes the same links (graph → details → files → changes, branches → graph, working tree → changes), and calls the same installers:

  | Call | Views calling it |
  |---|---|
  | `BranchActions.install` | 3 main views + scoped log |
  | `HistoryActions.install` | same |
  | `TagAndStashActions.install` | same |
  | `RemoteActions.install` | 3 main views |
  | `SubmoduleActions.install` | 3 main views |
  | `OperationBanner.attach_before` | 3 main views |
  | `SubmoduleSyncBanner.attach_before` | 3 main views |
  | `OperationFeedback.attach` | 3 main views |
  | `NetworkStatusBar.attach_after` | 3 main views |

- **Menus.** Each `.ui` has its own `*_menu_model` (63, 72 and 68 items). Log ~ WT similarity is 0.88; Log ~ Standard is 0.78. No item uses `hidden-when`.
- **Chrome.** Log and Working Tree have the same chrome: menu bar, toolbar (Pull/Sync/Push/Stash/Apply/Git-Flow menus, Merge/Rebase), workspace, and status bar with Abort. Standard has its own: repository switcher, mode toggles with badges, HEAD pill, per-page toolbars, and status bar.

### 2.5 What tests rely on

| Dependency | Size | Note |
|---|---|---|
| `View.builder_of (win).get_object ("<prefixed id>")` | 108 calls; 148 distinct ids (`log_` 109, `wt_` 65, `standard_` 128, `std_` 47 refs) | Mostly `test_window_instantiation`, `test_main_windows_docking`, `test_repository_switching` |
| Casts `as LogWindowView` / `WorkingTreeView` / `StandardWindowView` | 69 | |
| View-model properties on views | `graph_vm` 147, `branches_vm` 66, `working_tree_vm` 53, `changes_vm` 51, `banner_vm` 43, `files_vm` 25, `commit_box_vm` 20, `details_vm` 14, `local_changes_vm` 12, and others | |
| `check_ui_specs ("main_*.ui", …)` | 3 | `test_window_instantiation` |
| Hard-coded counts | `registry_covers_all_23_screens`, `all_23_screens_build_and_render`, `all_19_drawing_areas_attached` | Break when `start_window` goes |
| Visual baselines | `standard_history`, `standard_local_files`, `standard_agents`, `log_window`, `working_tree_window`, `start_window` | |

## 3. Decisions

| Topic | Decision |
|---|---|
| **Screen ids, profile ids, panel ids, layout file names** | **Kept.** Saved layouts load unchanged, and there is no JSON migration. `ShortcutRegistry` and `install_menu_accels` stay keyed by screen id. |
| **What a panel is** | A `.ui` **fragment** in `ui/panels/`, loaded into the **window's own builder** with an instance prefix, plus a static `bind (PanelContext)` function. This keeps one builder per window (`View.builder_of` and the id-based binders keep working) and follows the existing static-closure rules. |
| **Why not Gtk composite templates** (`[GtkTemplate]` widget subclasses) | They would break the 108 builder lookups and all id-based binders at once. Can come later, panel by panel, if wanted. |
| **Instance prefix and id rule** | Ids in a fragment are written `@P@_name`. The loader replaces `@P@` with the instance prefix before `Gtk.Builder.add_from_string`. Prefixes: `log`, `wt`, `std_history`, `std_local` and `std_agents`. The rule is always `<prefix>_<name>`. Log and Working Tree ids mostly stay as they are. Standard ids, which mix `standard_`, `standard_local_`, `std_history_` and `std_local_` today, are normalized, and tests are updated in the same commit using a generated rename table. |
| **Panel kinds** | `PanelKind` lists what can be shown. Each kind has **one** template and one bind function (Q1: unify). Per-profile differences are limited to options that hide a control which makes no sense in that layout (§3a), not separate designs. |
| **Profiles** | `DockProfile` gains `panel_kinds : Map<panel id, PanelRef (kind, options)>`. `Docking.*_PROFILE` stay the single source of panel order, titles, sides, ratios and layout file. |
| **Shared view models** | One `MainWindowModels` per window creates view models **lazily**, on the first panel that asks. It owns the links between them (graph → details → files → changes; branches visibility → graph; working tree → changes). Standard keeps two changes view models, keyed by source (`HISTORY`, `WORKING`). |
| **View-model names** | `MainWindowView` exposes the same property names as today (`graph_vm`, `branches_vm`, `working_tree_vm`, `changes_vm`, `details_vm`, `files_vm`, `commit_box_vm`, `journal_vm`, `repositories_vm`, `reflog_vm`, `status_vm`, `window_vm`, `banner_vm`, `sync_banner_vm`, `history_changes_vm`, `local_changes_vm`, `agents_tab_vm`, `repo_switcher_vm`). `changes_vm` is the active mode's. Test changes are then mostly the 69 casts. |
| **Chrome** | Two chrome templates: `ui/main_chrome_classic.ui` (Log, Working Tree) and `ui/main_chrome_standard.ui` (Standard). A window type is a `MainLayout`: { chrome, modes: [(page name, profile)] }. Log = classic + [LOG]; Working Tree = classic + [WORKING_TREE]; Standard = standard + [HISTORY, LOCAL_FILES, AGENTS]. |
| **Menus** | One `ui/main_menu.ui` fragment for all main windows. Items whose action a window type doesn't install use `<attribute name="hidden-when">action-missing</attribute>`. The Window section (the other two types) is filled in code. Pull/Push/Sync/Stash/Apply/Git-Flow menus become shared fragments too. |
| **Actions** | `MainWindowView` calls each installer once and passes the view models it has (null where the window type has none, as `WorkingTreeView` already does). `ToolActions`' "current file" comes from the active mode's file source: working-tree selection or commit-file selection. |
| **Switching window type** | Kept as today: `ScreenNavigator.switch_screen` re-creates the view through `detach` / `load_into` with another layout. An in-place profile swap that keeps the view models is a later optimization (Q2). |
| **Scoped Git Log** | Out of scope. It uses the same binders and can adopt panels later. |
| **Empty main window** (§0.5 of refactor-plan) | Last sub-phase. `MainWindowView` with no session builds the chrome, shows each workspace's empty state, and installs only app-level actions. |

## 3a. Unified panel designs

**Rule:** start from the design that carries more information, and add the controls only the other side had. Nothing either window has today is lost.

The widget comparison below was taken from the current `.ui` files, with the renders checked on 2026-12-11.

| Panel | Base design | Added from the other side | Who gains what |
|---|---|---|---|
| **Commit details** | Standard History | none (Log's panel has a subset of the fields) | Log gains the "branches:" row with ref pills under the author line. |
| **Commit files** | Standard History: "Changed files ▾" title menu, "N files" count, compact rows (icon, name, directory) | Log's filter entry and the Added/Modified/Removed/Untracked toggles. Log's column headers (Name/State/Relative Directory) go. | Log gets the compact list and count. Standard gets file filtering. |
| **Graph** | Log's toolbar: filter, `.*` regex toggle, ⚓ pin anchor, **HEAD** (jump to HEAD), options menu | Standard's scope dropdown ("All my branches"…) | Log gains scope. Standard gains regex, anchor and HEAD. |
| **Working files** | Standard Local Files: "Changed files ▾" title menu, "N Working Tree · M Staged" count, one scroll with **Working Tree** and **Index (Staged)** sections, state pills | Working Tree's `.*` regex toggle, the Added/Conflicts/Modified/Removed/Untracked toggles, and the "N files hidden" label. Column headers go. | Working Tree gets sections and counts. Standard gets the state filters and the hidden-files hint. |
| **Commit box** | Standard Local Files: "Commit to: ‹branch›" pill, AI message button, **Push** after commit, Amend, Commit | none (Working Tree's panel has a subset) | Working Tree gains the branch pill and push-after-commit. The `commit-branch` property moves from `StandardWindowViewModel` to `RepositoryStatusViewModel`, and `commit_and_push_requested` is wired for both chromes. |
| **Journal** | Working Tree "Journal": header with branch pill and "+N ahead · M incoming", full-width rows | none (Standard's "Recent Commits" is the same canvas without the header) | Standard Local Files gains the tracking header. The profile title stays "Recent Commits" in Standard, so saved layouts are unaffected. |
| **Changes** (commit source) | Standard History: "Changes — ‹file›" title, state label, **+N ~M** stats badge | none (same toolbar otherwise; Log has no stats) | Log gains the stats badge and the Standard title format. Prev/next tooltips use Standard's wording. |
| **Changes** (working source) | Standard Local Files: kind label ("Index vs. Working Tree"), **× Discard** hunk button | Working Tree's "Compare against HEAD" side toggle (the vertical **HEAD** strip) | Working Tree gains hunk Discard. Standard gains Compare against HEAD. |
| Repositories | identical today | none | No change |
| Branches | identical markup | none. The binder keeps its option: graph-visibility checkboxes where the layout has a graph (Log, Standard sidebar), groups where it doesn't (Working Tree). | No change |

**Ids:** the unified template's ids win, for example `diff_mode_unified` (Standard) rather than `diff_unified` (Log), and `files_list` / `staged_list` rather than `unstaged_list`. The rename table for tests covers them.

**New behaviour needs tests** in `test_window_instantiation` or the workflow suites:
- push-after-commit from Working Tree;
- commit-file filtering in Standard;
- state filters in Standard Local Files;
- graph scope in Log, and regex/anchor/HEAD in Standard;
- hunk Discard in Working Tree;
- Compare against HEAD in Standard;
- the journal header in Standard.

## 4. Order of work

Each step builds, passes all suites under headless Weston, and can be committed on its own. Pixels stay the same unless a step says otherwise. In 2.2, every panel that merges designs re-baselines the affected main-window PNGs in a commit of its own, right after the panel commit.

```text
2.1  infrastructure + pilot: Repositories and Branches panels (identical markup)
2.2  extract and unify the remaining panels, one kind per commit (+ re-baseline commit)
2.3  MainWindowModels: view models and links move out of the three views
2.4  one menu model (hidden-when="action-missing")
2.5  MainWindowView + two chrome templates; the three views and main .ui files are deleted
2.6  empty main window; the Start window is deleted
2.7  docs, counts, baseline audit
```

## 5. Steps

### 2.1 Infrastructure and pilot

New files:

| File | Contents |
|---|---|
| `src/ui/panels/panel_template.vala` | `PanelTemplate.load (Gtk.Builder b, string resource, string prefix) throws Error`: reads the resource, replaces `@P@`, calls `add_from_string`. It fails if an id lacks the `@P@_` prefix, because a duplicate id across two instances would otherwise only show up at runtime. |
| `src/ui/panels/panel_kind.vala` | `enum PanelKind`, `PanelRef` (kind, options such as `branch_visibility`, `hunk_buttons`, `diff_nav`) and `PanelCatalog.mount (PanelRef, PanelContext) → Gtk.Widget` |
| `src/ui/panels/panel_context.vala` | `PanelContext`: builder, window, prefix, `MainWindowModels`, `ViewContext`, the window's action groups |
| `src/ui/panels/repositories_panel.vala`, `branches_panel.vala` | `bind (PanelContext)`: the code from today's views |
| `ui/panels/repositories.ui`, `ui/panels/branches.ui` | Cut from `main_log_window.ui`, with ids rewritten to `@P@_…` |

Changes:
- **`DockProfile`:** add `panel_kinds`. Fill it for all five profiles. Kinds not yet extracted are marked `LEGACY` and keep using `PanelMountEntry` object ids.
- **`ViewHelpers.mount_dock_workspace`:** for each profile panel, either mount a catalog panel, built from its fragment into the window's builder, or take the legacy widget from the main `.ui`.
- **`main_log_window.ui`, `main_working_tree_window.ui`:** remove the repositories and branches markup.
- **Build files:** add the fragments to `resources/nogit.gresource.xml`, `po/POTFILES.in` and the `ui_files` validation list in `meson.build`. The fragments are wrapped in `<interface>` so that `gtk4-builder-tool validate` accepts them.

**Ids:** Log and Working Tree keep `log_repos_list`, `wt_branches_list` and the rest, so no test changes. **Pixels:** unchanged.

**Check:** `test_main_windows_docking`, `test_log_docking`, `test_repository_switching` (20 switches with no leftovers, old view finalized), `test_window_instantiation`, visual.

### 2.2 Extract and unify the remaining panels, one kind per commit

Order: simplest and most shared first. Each commit does the following:
- adds the **unified** template (§3a) and the bind function;
- removes the markup from every main `.ui` that had it, and updates the profiles;
- wires the controls each window gains (view-model properties or bindings as listed);
- adds tests for the new behaviour;
- renames test ids from the rename table.

A second commit re-baselines the affected PNGs.

| # | Kind | Profiles | Work beyond moving markup | PNGs that change |
|---|---|---|---|---|
| 1 | `COMMENTS` | Log | none (placeholder row) | none |
| 2 | `COMMIT_DETAILS` | Log, Std History | Log binds the "branches:" pill row, the same way `CommitPanels.bind` already does for Standard | `log_window` |
| 3 | `CHANGES` | Log, Std History (commit source); WT, Std Local (working source) | Stats badge (`stats-text`) for Log. Hunk Discard (`DiffPanes.bind_patch_toolbar` discard button) for WT. Compare against HEAD for Standard Local, bound as WT does today. Options: `diff_nav` (commit source), `hunk_buttons` (working source). | all four with Changes |
| 4 | `COMMIT_BOX` | WT, Std Local | Move `commit-branch` to `RepositoryStatusViewModel`. Push check and `commit_and_push_requested` → `RemoteActions.trigger_push_after_commit` for WT. | `working_tree_window` |
| 5 | `JOURNAL` | WT, Std Local `recent_commits` | Std Local binds the branch and tracking header (WT's `bind_journal`). | `standard_local_files` |
| 6 | `WORKING_FILES` | WT, Std Local | Sectioned list and counts for WT (`StatusLists.bind` already feeds both lists). State toggles, regex and hidden-files label for Std Local, bound as WT does today. | `working_tree_window`, `standard_local_files` |
| 7 | `COMMIT_FILES` | Log, Std History | Std History passes its filter entry and the state toggles to `CommitPanels.bind`, as Log does. Log takes the compact rows and count. | `log_window`, `standard_history` |
| 8 | `GRAPH` | Log, Std History | Log binds the scope dropdown, as Standard does today. Std History passes the HEAD button to `GraphCanvas.bind_toolbar` and binds the regex/anchor toggles, as Log does. `CommitGraphOfferBanner` stays a window-level banner. | `log_window`, `standard_history` |
| 9 | `HISTORY_SIDEBAR` | Std History | none (Standard only) | none |
| 10 | `DIRECTORIES` | Std Local | none (Standard only) | none |
| 11 | `AGENT_SESSIONS`, `AGENT_CONVERSATION`, `AGENT_COMPOSER` | Std Agents | `AgentPaneBinder.widgets_from_builder` takes the prefix | none |

**Check after each commit:**
- the suites, including the new behaviour tests;
- `git grep -n '"<old prefix>_<moved id>"' tests` returns nothing;
- visual: only the PNGs listed in the row change. Inspect old and new by eye before the re-baseline commit (`NOGIT_UPDATE_BASELINE=1`).

### 2.3 `MainWindowModels`: view models and links move out of the views

- **New `src/ui/main/main_window_models.vala`.** Lazy getters: `repositories ()`, `branches ()`, `graph ()`, `details ()`, `files ()`, `changes (ChangesSource)`, `working_tree ()`, `commit_box ()`, `journal ()`, `reflog ()`, `status ()` (a `StandardWindowViewModel` for the standard chrome, otherwise `RepositoryStatusViewModel`), `banner ()`, `sync_banner ()` and `agents_tab ()`. It also has `dispose_all ()`.
- **Links in one place,** made when both ends exist:
  - `link_branch_visibility (branches, graph)` (Log, when the branches panel has the option);
  - commit selection: graph → details → files → changes (`HISTORY`);
  - working selection: working tree → changes (`WORKING`).
- **The three views** create `MainWindowModels` and stop creating view models. Their public `*_vm` properties read from it, so tests don't change.

**Check:** `test_window_instantiation` (finalization over open/close cycles), `test_repository_switching`, all workflow suites.

### 2.4 One menu model

- **New `ui/main_menu.ui` fragment.** It is the union of the three menu models. Items whose action is installed only for some types get `hidden-when="action-missing"`. The Window section is filled in code from the current type (today each `.ui` lists the other two).
- **The Pull/Push/Sync/Stash/Apply/Git-Flow toolbar menus** become shared fragments (`ui/menus/*.ui`).
- **`ShortcutRegistry.install_menu_accels`:** check that accelerators still attach. It walks the builder's menus.

**Check:** a new test that builds each main type and asserts the set of **visible** top-level and section items. Take today's sets as the expected values, so this commit changes no menus. Visual: unchanged (closed menus).

### 2.5 `MainWindowView` and two chrome templates

New files:

- **`src/ui/views/main/main_window_view.vala`.** It does the following, in order:
  1. Loads the chrome template.
  2. For each mode of its `MainLayout`, mounts the profile's panels (2.1), creates the workspace, and adds it to the mode stack (Standard) or the content area (classic).
  3. Calls each installer once.
  4. Attaches the banners above the active content, and the feedback and status bar.

  Its `carried_mode_page`, `restore_mode_page`, `carried_repos_filter`, `restore_repos_filter` and `has_unsaved_edits` cover all three types.
- **`ui/main_chrome_classic.ui`, `ui/main_chrome_standard.ui`.** Each has a menubar placeholder, a toolbar, a content placeholder and a status bar.
- **`src/ui/main/main_layout.vala`.** `MainLayout.for_screen (screen_id)`.

Changes:
- **`ScreenRegistry`:** the five main screen ids create `MainWindowView`. `ScreenSpec.ui_file` points to the chrome template, and `mode_page` stays.
- **Deleted:** `LogWindowView`, `WorkingTreeView`, `StandardWindowView`, `main_log_window.ui`, `main_working_tree_window.ui`, `main_standard_window.ui`, the `configure_*_window` helpers, and the bare-mode helpers. The bare-repository rules move into `MainWindowView` unchanged.
- **Tests:** the casts `as LogWindowView`, `as WorkingTreeView` and `as StandardWindowView` become `as MainWindowView` (69, mechanical). `check_ui_specs` for the three deleted files is replaced by specs for the chrome templates and fragments.

**Check:** everything, visual included. Expected pixels: unchanged. Any difference must be explained (spacing from chrome extraction) and re-baselined in its own commit.

### 2.6 Empty main window; Start window deleted

From refactor-plan §0.5, made concrete:

1. **`Navigator.build`:** attach the demo session only when **no context** is given. A context with a null session on a main screen means "empty". Check every `build_window_for (…, new ViewContext (services, null …))` call first. Today only app-level screens do this (start window, prefs, wizard).
2. **`MainWindowView` with no session:**
   - Chrome, workspaces showing `DockWorkspace.empty_state` with the text "No repository open. Use Repository → Open, Clone or Initialize."
   - No repository actions, banners, watchers or `auto_fetch.window_opened`.
   - Title "NoGit".
3. **`ScreenNavigator.switch_repository`:** accept a main window with no session. There is no old session to release, and rollback leaves the window empty. `RepositorySwitch.request` and `RepositoryActions.open_path` already send Repository → Open from a main window here.
4. **`Application`:**
   - `StartupAction.START_WINDOW` becomes `EMPTY_MAIN_WINDOW`.
   - `show_start_window (err)` becomes "show (or reuse) the empty main window, then `ErrorPresenter.present_dialog (…, ErrorContext.REPO_OPEN, …)`".
   - The `is StartView` checks in `application.vala:499`, `clone_dialog_view.vala:257` and `repository_actions.vala:59` go. After Clone/Open from an empty window, the window switches in place.
5. **Delete:**
   - `StartView`, `ui/start_window.ui`, and `start_window` from `ScreenRegistry`, `APP_LEVEL_SCREENS` and `ShortcutRegistry`;
   - the `ui/start_window.ui` entries in `meson.build`, `resources/nogit.gresource.xml` and `po/POTFILES.in`;
   - `tests/baseline/start_window.png`.
6. **Tests:**
   - `test_robustness_repo` r1–r3 (and line 431) assert the error dialog text, through `OperationFeedback`'s test hook or `ErrorPresenter.describe`.
   - `test_repository_switching`: replace `open_from_start_window` with `open_from_empty_main_window`, and update the start-up decision checks.
   - New: an empty window → Open → switches in place; an empty window → failed Open → stays empty, dialog shown.
   - The hard-coded `23` and `19` counts become values derived from `ScreenRegistry` and the `.ui` files.

### 2.7 Docs and audit

- **`docs/architecture.md`:** main windows = layouts; panels; `MainWindowModels`; empty main window; the re-hosting section updated.
- **`refactor-plan.md`:** link this plan and mark §0.5 done.
- **This plan:** status implemented, deviations section.
- **Baseline audit:** list every re-baselined PNG and why.

## 6. How to verify each step

Run as `ci.sh` does: a private headless Weston at 2560×1440, `GSK_RENDERER=cairo`, `-Dfatal_vala_warnings=true`.

- [x] `ui`, `unit`, `git`, `integration`, `visual`: all pass.
- [x] `test_repository_switching`: 20 switches with no leftover handlers or attachments, and the old view finalized. `test_window_instantiation`: finalization over open/close cycles.
- [x] Saved layouts from before the step load unchanged (screen, profile, panel IDs, and layout JSON paths preserved).
- [x] After 2.5: `git grep -n "LogWindowView\|WorkingTreeView\|StandardWindowView\|main_log_window\|main_working_tree_window\|main_standard_window"` returns nothing outside `docs/`.
- [x] After 2.6: `git grep -n "start_window\|StartView"` returns nothing outside `docs/`.

## 7. Risks

| Risk | Mitigation |
|---|---|
| Reference cycles from closures in the new panel and view code (the main memory rule in `view.vala`) | Bind functions are `static` and capture weak refs only. The finalization tests in `test_window_instantiation` and `test_repository_switching` run on every step. |
| Duplicate ids when one fragment is loaded twice (two Changes panels in Standard) | `PanelTemplate.load` rejects ids without `@P@_`. The prefixes are unique per mode. |
| Pixel changes when designs merge (2.2) | Expected and listed per row in §5 2.2. Each is re-baselined in its own commit after an eye check. Any change *outside* the listed PNGs is a bug. |
| A merged design crowds a narrow default layout (more toolbar controls in Standard's graph; the journal header in a narrow "Recent Commits" column) | Check the 2.2 renders at the default size and at 1024×640. Overflow goes into the panel's options menu rather than wrapping the toolbar. |
| Controls a window gains don't work there (for example push-after-commit in Working Tree) | Each gained control gets a behaviour test in the same commit (§3a list) |
| Lazy view models change when refreshes start (a VM created later than today) | 2.3 creates every view model of the current layout during `configure` (lazy only across layouts), so timing matches today |
| Menu accelerators or `hidden-when` behave differently from today's per-window menus | The 2.4 test pins the visible items per type before and after |
| Test churn from the Standard id normalization | Generated rename table, applied with the panel move in the same commit. Casts and view-model names stay as they are. |
| Demo session no longer attached when tests pass a context with a null session to a main screen (2.6) | Check every call site first. Only app-level screens do this today. |
| Bare repositories (Log only) and the type-switch fallback | `MainWindowView` keeps `configure_bare_mode` as is. `test_robustness_repo` r8 and the type-switch tests cover it. |

## 8. Out of scope

- Merging the two **chromes** (classic and standard). A window type's chrome is its identity; only the panels inside are unified.
- In-place window-type switching that keeps view models (Q2).
- Scoped Git Log on panels.
- Phase 3 (typed operation pipeline) and Phase 4 (backend/fake).

## 9. Open questions

- **Q1. Panel variants. Decided 2026-12-11: unify.** Designs are listed per panel in §3a. To change a winner, edit the §3a table before step 2.2 reaches that panel.
- **Q2. Window-type switch.** Keep re-creating the view (today's tested path), or swap the layout in place and keep the view models? The swap is faster and keeps selections, but changes a well-tested path. **Recommendation:** keep re-creating in Phase 2.

## 10. Size

| | Lines |
|---|---|
| Deleted: three main views | about 1 340 |
| Deleted: three main `.ui` | about 3 430 |
| Deleted: Start window (view, `.ui`) | about 180 |
| Added: `MainWindowView`, `MainLayout`, `MainWindowModels`, panel infrastructure | about 900 |
| Added: panel bind functions (moved code) | about 700 |
| Added: panel fragments, chrome and menu templates | about 2 100 (deduplicated markup) |
| Test call sites changed | about 69 casts, plus the Standard id renames (about 175 references) |
