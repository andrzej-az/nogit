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

## Fix status (2026-12-11, after the fixes)

Every finding is fixed. All 104 suites pass under headless Weston with the Cairo renderer, visual included.

| # | Finding | Status | Evidence |
|---|---|---|---|
| 1 | View → Panels empty in Log and Working Tree | Fixed | `MainMenus.populate_panels_menu` runs for both chromes (`main_window_view.vala`, `main_menus.vala`). The parity test expects one `win.panel_*` item per panel of each window's profile. |
| 2 | Installers called once per window type | Fixed | One `install_window_services ()` (`main_window_view.vala`), called once after the chrome-specific setup. |
| 3 | Stale baselines behind the 0.2 % tolerance | Fixed | `log_window`, `standard_history`, `standard_local_files` and `working_tree_window` re-baselined after an eye check. Each diff is toolbar-only and matches finding 4: Log gains the Graph scope dropdown and HEAD button, Standard gains the graph filter, the Changes bar loses Compact, and the Working Tree and Standard Local commit boxes gain the branch pill. The other 23 baselines are byte-identical. The tolerance is unchanged. |
| 4 | Dead controls spread by the panel merge | Fixed | `1edb1ef`: Word-Wrap, the file filters and the AI button are wired, and the mock-ups are removed. A scan of every panel and chrome fragment finds no interactive control without a binding or an action. |
| 5 | Greyed items in the unified menu | Fixed | The type-specific items carry `hidden-when="action-missing"`. The parity test compares each window's visible items with its expected set. Log keeps Stage, Unstage and Discard disabled, as before Phase 2, because the classic toolbar binds to them. |
| 6 | Reading a view-model property creates it | Fixed | The `*_vm` properties return fields and never create. `status_vm` is chosen by chrome kind, not by call order. |
| 7 | An empty window can't change type in place | Fixed | `switch_screen` accepts a null session. `test_repository_switching` covers Log and Working Tree from an empty window. |
| 8 | Migration scaffolding | Fixed | `PanelKind.LEGACY` and `PanelMountEntry` have no references. |
| Nits | Option names, unknown screen ids, resource prefix, template failure | Fixed | `PanelRef` options are `show_repo_branch` and `graph_visibility_checkboxes`. `MainLayout.for_screen` throws on an unknown id. Resource paths use `Theme.RESOURCE_PREFIX`. `PanelCatalog` throws a template error instead of warning. |

**Found while fixing (not in the original review):**
- **Finalization regression, introduced by the review-fix commit:** the refresh action's closure sat in an instance method, which captures the view. The window and its builder then never finalized. The closure moved to `install_refresh_action`, a static helper. This is the rule in `view.vala`.
- **Test contamination:** `unified_main_menu_parity` shut down the navigator's shared demo services in its cleanup, so later tests in the same binary got a closed `SessionManager`. It now tears down only services it owns.
- **Conflicting assertions:** the Log stage actions. `robustness_repo` r8 and `step52` disagreed. The Log toolbar binds to those actions, so they stay as disabled actions. `step52` now asserts that.

**Still open:**
- The fixes are not committed. They are on top of `1edb1ef`.
- Timing-sensitive checks (`perf_20k_clone_and_fetch`) can fail when the suites run in parallel. They passed on the final run.

## Round 2 review (2026-12-11, of the fixes)

**Scope:** `2a82929` and `1edb1ef`, plus the uncommitted fixes listed above.

**Verdict:** not ready to merge.
- **Round-1 findings:** fixed.
- **New must-fix regression:** the Agents page is not re-bound after a repository switch (R1). It came in with step 2.2.11 and was missed in round 1.
- **New should-fix items:** R2 and R3.

| # | Severity | Finding | Evidence |
|---|---|---|---|
| R1 | Must fix | **Agents page not bound after a repository switch in a Standard window** | Confirmed with a temporary probe, removed afterwards (see below). |
| R2 | Should fix | **AI button visibility handlers pile up on every switch** | Code reading; see below |
| R3 | Should fix | **`configure ()` swallows errors**, so a failed panel load leaves a half-built window and the navigator never rolls back | `main_window_view.vala` `configure ()` |
| R4 | Nice to fix | **Invalid regex hides every working file** | `WorkingTreeViewModel` |
| R5 | Nit | **`view.word_wrap` only toggles the History Changes panel in Standard** | `EditorHelpers.bind_word_wrap` |
| R6 | Process | **The visual tolerance is unchanged** | Finding 3 can happen again |

### R1. The Agents page is not bound after a repository switch in a Standard window

`AgentSessionsPanel.bind` (`src/ui/panels/agent_panels.vala`) stores the bound widgets on the **window** with `set_data ("nogit-agent-pane-<prefix>", …)`. It returns early if that key is already set, and clears it only on the window's `destroy`.

`View.detach` (`view.vala:351`) clears only what was registered with `WindowAttachments`, so after a switch the old pane is still there:
- **The new view's Agents page is never bound.**
- **The old `AgentPaneWidgets` stays alive,** still wired to the disposed `AgentRepoTabViewModel`.

The probe opened `standard_agents` on repo A, switched the window to repo B, and compared the window data. Result: `pane_before=true pane_after=true same_pane=true new_tab_vm=true`. The pane is the same object, but the view has a new view model.

Before Phase 2, `StandardWindowView` kept the pane on the view (`bound_agent_pane`) and cleared it in `cleanup ()`. No test switches a Standard window while on its Agents page, so round 1 did not catch it.

**Fix:** keep the pane on the view or the panel context, released in `cleanup ()`. If it must live on the window, register the key with `WindowAttachments.of (window).track_data (key)` so `detach` clears it. Then add a switching test that checks the Agents page is bound to the new repository.

### R2. AI button visibility handlers pile up on every switch

`CommitBoxBinder.bind_ai_provider_visibility` connects to `services.settings.changed`. It disconnects only from `((Gtk.Widget) window).destroy`. `CommitBoxPanel.bind` calls it on every configure. Main windows are re-hosted (detach, then load into the same window) on repository and type switches. So each switch leaves:
- one more settings handler, firing for the lifetime of the window and resolving dead weak refs;
- one more window `destroy` handler.

This is the case `WindowAttachments` exists for, and the 20-switch residue test does not count these handlers.

**Fix:** tie both connections to the button's lifetime (`btn.destroy`), or register them with `WindowAttachments.track_handler`. The commit dialog's use (one window, never re-hosted) is fine either way.

### R3. `configure ()` turns load errors into a `critical`

`MainWindowView.configure ()` wraps the whole build in `try { … } catch (GLib.Error e) { critical (…); }`. Round 1 made panel template failures throw instead of warn, but here they still end as a log line. `View.load` / `load_into` returns a half-built window, and `Navigator.switch_repository` / `switch_screen` never reach their rollback, which runs only when the load throws.

Tests notice, because `G_DEBUG=fatal-warnings` aborts on criticals. Users get a broken window.

**Fix:** let `View.load` / `load_into` throw after `configure ()`. For example, `configure ()` stores the error in a protected field and the base class rethrows it. The navigator's existing rollback then runs.

### R4. An invalid regex hides every working file

With the `.*` toggle on, `WorkingTreeViewModel` compiles the filter text. A pattern that doesn't compile yet (such as a half-typed `[a-`) leaves `filter_regex` null, and `matches_path_filter` then returns `false` for every path. The Working Files list goes blank while the user is still typing.

**Fix:** while the pattern is invalid, keep the previous result or fall back to a plain substring match, and mark the entry (for example with an `error` style class).

### R5. `view.word_wrap` only reaches the History Changes panel

`EditorHelpers.bind_word_wrap` adds the `view.word_wrap` action only if none exists. In Standard, both Changes panels (History and Local Files) bind in one window, so the shortcut always toggles the History panel's button, even on the Local Files page.

**Fix:** have the action toggle the Changes panel of the visible mode, or register it per mode workspace.

### R6. Visual tolerance

The baselines were brought up to date, but `NOGIT_VISUAL_MAX_DIFF` is still `0.002`, so a new control can again slip under it (finding 3). Consider a byte-identical check for screens a commit says it doesn't change, or a smaller per-screen limit for the main windows.

**Test run for round 2:** the 104/104 result above still stands. The probe was a temporary test case in `test_repository_switching.vala`. It was removed after the run, and the test binary was rebuilt without it.

### Round 2 fix status (2026-12-11)

All six round-2 findings are fixed. Each has a test, except R6, which changes how CI runs the visual suite.

**Test run:** 104/104 suites pass. The run used headless Weston 2560×1440, `GSK_RENDERER=cairo`, `G_DEBUG=fatal-warnings`, and `NOGIT_VISUAL_MAX_DIFF=0.0001` (the new CI value), so all 27 screens match their baselines within 0.01 %.

| # | Status | Change | Test |
|---|---|---|---|
| R1 | Fixed | `AgentPanelBinding` registers its window-data key with `WindowAttachments.track_data`, so `View.detach` clears it and the re-hosted view binds its own pane. The window `destroy` handler is gone. | New `/repository_switching/agents_page_rebinds_after_switch`: after a switch the pane is a new object, and the old one is finalized. Before the fix the probe showed the old pane surviving. |
| R2 | Fixed | `CommitBoxBinder.bind_ai_provider_visibility` disconnects its settings handler on the **button's** `destroy`, not the window's. The unused `window` parameter is removed. | New `/repository_switching/switches_leave_no_settings_handlers`: the count of `settings::changed` handlers (counted with `SignalHandler.block_matched`) stays the same over 6 switches of a Working Tree window. |
| R3 | Fixed | `View` has a `protected configure_error`. `MainWindowView.configure ()` stores the error instead of logging a `critical`. `load` and `load_into` then undo the view's partial state (cleanup, attachments, action groups, window pointer) and throw it; `load` also destroys the never-shown window. The context stays the caller's to release, so the navigator's existing rollback runs unchanged. | New `/windows/configure_error_propagates`: a view whose `configure ()` fails makes `load` throw that error and leaves no window behind. |
| R4 | Fixed | `WorkingTreeViewModel` matches the filter as plain text while the regex doesn't compile, and exposes `filter_regex_invalid`. `WorkingFilesPanel` shows the filter entry with the `error` style and a tooltip meanwhile. | New `/viewmodels/working_tree_invalid_regex_falls_back_to_text`: `a[1` still finds `notes/a[1].txt`, and `a\[1\]` finds it as a regex. `standard_window_bindings` checks the error style appears and goes. |
| R5 | Fixed | `EditorHelpers.bind_word_wrap`: one `word_wrap` action per action group toggles every wrap button bound to it. `ChangesPanel` always passes the view's actions; `register_view_actions` keeps governing only the hunk actions. | `standard_window_bindings`: activating `view.word_wrap` toggles both the History and the Local Files wrap buttons, and again toggles both back. |
| R6 | Fixed | `ci.sh` exports `NOGIT_VISUAL_MAX_DIFF=0.0001` (0.01 %, about 140 pixels of a 1600×900 screen), unless it is already set. The test's own 0.2 % default stays for local runs on machines with other fonts. | The CI-style run above passes at that tolerance. |

`po/nogit.pot` was regenerated for the new tooltip string. Everything is uncommitted, on top of `1edb1ef`.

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
