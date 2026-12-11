# Review — Phase 2: one main window built from panels

**Date:** 2026-12-11
**Plan:** [phase-2-main-window-panels.md](phase-2-main-window-panels.md)
**Scope:** branch `phase-2-main-window-panels`, commits `95e9f1c`…`acd12f0` (22 commits) on top of Phase 1 (`a8642fa`). 91 files changed, +7 140 / −6 503 lines.

## Verdict

**Not ready to merge.** The structure is right:
- one `MainWindowView`;
- panels as prefixed `.ui` fragments in the window's builder;
- a single `MainWindowModels` owner;
- two chrome templates;
- the Start window replaced by an empty main window.

Saved layouts stay compatible, and CI is green.

But:
- **One must-fix regression:** View → Panels is empty in Log and Working Tree (1).
- **One plan goal missed:** installers still run three times (2).
- **Should-fix:** two visual baselines are stale behind the pixel tolerance (3), dead controls were spread by the panel merge (4), and the unified menu shows greyed items the old menus didn't (5).
- **Smaller items:** 6–8 and the nits.

## Test run

| Run | Result |
|---|---|
| Clean configure (`-Dfatal_vala_warnings=true`), headless Weston 2560×1440, `GSK_RENDERER=cairo`; suites `ui`, `unit`, `git`, `integration`, `visual` | **104/104** pass (72 before; each new `.ui` fragment adds `xmllint` and `gtk4-builder-tool` checks). Build clean of Vala warnings; the C warnings come from generated code and are unchanged. |
| Tests before/after | `add_func` 424 → 426, assertions 5 026 → 5 095. Removed: `open_from_start_window` and the three hard-coded count tests. Added: derived-count versions of those three, plus `open_from_empty_main_window`, `unified_main_menu_parity` and `empty_main_window`. |
| Fresh `--render-all` of `HEAD` (headless, empty config) against `tests/baseline/` | `working_tree_window`, `standard_local_files` and `standard_agents` are byte-identical. **`log_window` and `standard_history` differ** (finding 3). |
| Layout files and panel ids | Unchanged: `log_layout.json`, `working_tree_layout.json`, `standard_history_layout.json`, `standard_local_files_layout.json`, `standard_agents_layout.json`. Saved layouts load without migration. |

**Not checked:**
- Start-up time (`NOGIT_STARTUP_PROFILE`) before and after.
- A real user layout file with moved panels.
- Behaviour at 1024×640.
- Keyboard navigation through the new chrome templates.

## Must fix

### 1. View → Panels is empty in Log and Working Tree

`ui/main_menu.ui:62` has an empty `panels_menu_section`. It is filled only in `configure_standard_chrome` (`src/ui/main/main_window_view.vala:748`, via `ViewHelpers.activate_mode_workspace`, `view_helpers.vala:191`). The classic chrome never fills it.

Before Phase 2, the Log and Working Tree menus listed every panel (`win.panel_repositories`, `win.panel_branches`, `win.panel_graph`, …; `main_log_window.ui:37` at `a8642fa`). Now a user who closes a panel in those windows can only bring it back with **Reset Layout**.

`unified_main_menu_parity` (`tests/test_window_instantiation.vala:6672`) checks a fixed list of actions that leaves out `win.panel_*`, so it passed.

**Fix:**
- Fill `panels_menu_section` from the profile in the classic path too. One helper should serve both chromes: for each id in `profile.panel_order`, add `win.panel_<id>`.
- Extend the parity test so that every window type lists one `win.panel_*` item per panel of its active profile.

## Should fix

### 2. Plan goal missed: installers are still called once per window type

Plan §1 says: *"Actions, banners, feedback and the status bar are installed once, in `MainWindowView`."* The view still has three methods: `configure_log` (`:167`), `configure_working_tree` (`:397`) and `configure_standard` (`:518`). Each repeats the whole sequence:

| Call | Times in `main_window_view.vala` |
|---|---|
| `BranchActions.install` | 3 |
| `TagAndStashActions.install` | 3 |
| `HistoryActions.install` | 3 |
| `RemoteActions.install` | 3 |
| `SubmoduleActions.install` | 3 |
| `ToolActions.install` | 3 |
| `OperationBanner.attach_before` | 3 |
| `SubmoduleSyncBanner.attach_before` | 3 |
| `OperationFeedback.attach` | 3 |
| `NetworkStatusBar.attach_after` | 3 |
| `WorkingTreeActions.install` | 2 |
| `CommitGraphOfferBanner.attach_before` | 2 |

The duplication moved from three files into one, so a new installer still means three edits. That was the main payoff Phase 2 was meant to deliver.

**Fix:** one `install_window_services ()` called once after the layout-specific setup. It takes:
- the models (null where the layout has none);
- the banner anchor (the workspace or the mode stack);
- the abort button and status-label ids from the chrome.

Only genuinely layout-specific pieces stay in the per-chrome code: the bare-mode rules, the Standard header, and the mode switcher.

### 3. Two visual baselines are stale behind the pixel tolerance

There is no re-baseline commit after **2.2.2 Commit Details** or **2.2.8 Graph**. A fresh render of `HEAD` differs from `log_window.png` and `standard_history.png`. For example, Log now shows the "All my branches" scope dropdown in the Graph toolbar, but the baseline doesn't.

`test_visual_baseline` passes because it allows 0.2% of pixels to differ (`NOGIT_VISUAL_MAX_DIFF`, default `0.002`, `test_visual_baseline.vala:181`). That is enough to hide a new toolbar control. The plan's baseline audit says Step 2.5 *"produced zero visual baseline diffs"* (`phase-2-main-window-panels.md` §0a). That was measured through the same tolerance.

**Fix:**
- Re-baseline `log_window.png` and `standard_history.png` in their own commit, after an eye check.
- Correct §0a.
- Consider a stricter tolerance, or a byte-identical check, for screens a commit claims not to change.

### 4. The panel merge spread dead controls to more windows

These controls have no binding, no `action-name` and no `menu-model`. They did nothing before Phase 2 either: they were mock-ups. The §3a unification (whose plan text wrongly described some of them as working) copied them into more windows:

| Panel | Controls that do nothing |
|---|---|
| Graph | scope dropdown, `.*` regex toggle, ⚓ anchor toggle, options button |
| Commit Files | Added/Modified/Removed/Untracked toggles |
| Working Files | `.*` regex toggle; Added/Modified/Removed/Untracked/Conflicts toggles |
| Changes | Compact and Word-Wrap toggles (`EditorHelpers.bind_word_wrap` exists but is only used by the tool windows); "Compare against HEAD" strip |
| Commit Box | "AI Commit Message" button |

Some new assertions lock these in by checking only that they are visible, for example `log_scope.get_visible ()` (`test_window_instantiation.vala:1726`) and the compare strip (`:2509`).

**Fix:** decide per control, then either:
- **wire it:** Word-Wrap → `EditorHelpers.bind_word_wrap`; AI button → the existing `CommitDialogViewModel.generate_message_async` path; state toggles → filters in `FilesPanelViewModel` / `WorkingTreeViewModel`; or
- **remove it** from the fragment.

Replace visibility-only assertions with behaviour assertions.

### 5. The unified menu shows greyed items the old per-window menus didn't

`ui/main_menu.ui` has 55 items. Only 5 use `hidden-when="action-missing"`: the three `win.mode_*` items, `view.show_recyclable` and `repo.stage_all`. Comparing with the menus at `a8642fa`, these items now appear where they weren't listed before:

| Window | Newly listed |
|---|---|
| Log | `view.undo`, `view.select_all`, `view.show_unchanged`, `view.show_ignored`, `repo.fetch`, `repo.commit`, `repo.save_stash`, `repo.apply_stash`, `repo.scoped_log`, `app.agent_window` |
| Working Tree | `view.undo`, `repo.copy_sha`, `view.show_aux`, `repo.fetch`, `repo.save_stash`, `repo.apply_stash`, `repo.interactive_rebase`, `repo.scoped_log`, `app.agent_window` |
| Standard | `view.select_all`, `view.show_aux`, `view.show_unchanged`, `view.show_ignored`, `repo.sync`, `repo.commit`, `repo.git_flow` |

Where the window installs the action, this is a gain. Where it doesn't, the item shows greyed. Some have no installer in `src/ui` at all (`select_all`, `show_unchanged`, `show_ignored`, `show_aux`, `scoped_log`), so they are greyed in every window.

Plan §5 2.4 asked the test to pin the **visible** items per window type. `unified_main_menu_parity` only checks that the union is present in all three.

**Fix:**
- Add `hidden-when="action-missing"` to every type-specific item.
- Remove or implement the items no window installs.
- Make the parity test compare each type's visible items with the `a8642fa` lists plus the intended gains.

## Nice to fix

### 6. Reading a view-model property can create the view model

`MainWindowView`'s public `*_vm` properties (`main_window_view.vala:17–43`) forward to `MainWindowModels` getters that create on first access. Examples:
- `has_unsaved_edits ()` (`:908`) reads `models.commit_box_vm`. `RepositorySwitch` calls it on every switch request, so a Log window builds and wires a `CommitBoxViewModel` just to answer "no". It doesn't lose drafts: `CommitDraftHelper.flush_draft` only writes when a save is pending. But it is wasted work with session signal hookups.
- Tests reading `graph_vm` on a Working Tree window create a graph view model that starts loading commits.

`status_vm` (`main_window_models.vala:159`) returns `window_vm` only if that already exists. `configure_standard` touches `window_vm` first (`:522`, *"ensure status_vm returns window_vm"*) so that it doesn't get a second status view model. That ordering is fragile.

**Fix:**
- Make the public properties *peek* (return the field, never create).
- Create view models explicitly in each layout's setup.
- Make `status_vm` decide by chrome kind instead of by call order.

### 7. An empty window can't change its type in place

`Navigator.switch_screen` (`navigator.vala:361`) requires a session. On an empty window, Window → Log/Working Tree/Standard goes through `Application.open_or_focus_screen` (`application.vala:246`). That focuses **any** window of that type, from any repository, or opens a second empty window. The repository switch from an empty window, by contrast, works in place.

**Fix:** allow `switch_screen` with a null session. Rebuild the empty layout of the target type with no session reference to take.

### 8. Leftover scaffolding from the migration

`PanelKind.LEGACY`, `PanelMountEntry` and the legacy branches in `ViewHelpers.mount_dock_workspace` have 17 references and no remaining use, since every panel is now extracted. Remove them.

## Nits

- `MainLayout.for_screen` (`main_layout.vala:45`) maps any unknown screen id to Standard History. A typo becomes a Standard window instead of an error.
- `PanelRef.branch_visibility` (`panel_kind.vala:32`) means "show branch pill" for Repositories and "graph checkboxes" for Branches. Use two named options.
- `PanelCatalog.load_widget` (`panel_kind.vala:149`) turns a template load failure into a `warning` and a missing panel. Tests catch it under `G_DEBUG=fatal-warnings`; users get a silently missing panel.
- Fragment resource paths are written out in full (`"/dev/nogit/NoGit/ui/panels/…"`) instead of using `Theme.RESOURCE_PREFIX`, which `MainMenus` already uses.
- The plan's §0 deviations section doesn't record findings 1–6.

## What was checked and is fine

- **Saved layouts:** profile ids, panel ids and the five layout file names are unchanged, so existing `~/.config/nogit/*_layout.json` files load as before.
- **Template loader:** `PanelTemplate.load` rejects fragment ids without the `@P@_` prefix. Two Changes panels in Standard load into one builder without collisions.
- **Memory:** finalization (`test_window_instantiation`) and 20-switch residue (`test_repository_switching`) pass. Panel binders are `static` and capture weak references.
- **Start window removal:** `start_window` / `StartView` are gone outside `docs/archive`.
  - Start-up with no repository shows the empty main window, and errors go through `ErrorPresenter.present_dialog`.
  - `test_robustness_repo` r1–r3 assert the dialog text.
  - Open and Clone from an empty window switch it in place.
- **Panel merges in §3a that do work:**
  - Working Files sections and counts in Working Tree;
  - the "Commit to:" pill and push-after-commit wiring in Working Tree;
  - the journal header in Standard;
  - the Changes stats badge in Log;
  - hunk Discard in Working Tree;
  - commit-file filtering in Standard History, with a behaviour test.
