# Phase 1: remove the sample mode and fixture types from the UI

Status: **implemented** (2026-12-11), commits `bea0e80`…`a8642fa`. Part of [refactor-plan.md](refactor-plan.md), Phase 1. Builds on Phase 0 (`90c06ab`), which added the `InMemoryBackend` marker. CI under headless Weston: 72/72 suites, visual included.

## 0. Deviations made during implementation

- **Merge/Rebase/Cherry-Pick dialog (step 1):** the Conflict Solver button's closure now holds the view model weakly (`WeakObjectRef`). The old closure held it strongly, which made a reference cycle. This fix was not in the plan.
- **Agent window title (step 3):** with the hard-coded repository name gone from the `.ui`, `AgentWindowView` sets the title itself (`owns_title`, "AI Agents — %s"). The header label follows the window title. This adds one translatable string, and `po/nogit.pot` was regenerated in the same commit. Other mock-up labels in `tool_agent_window.ui` that the view overwrites at runtime are still there (§8).
- **`demo` vs backend check (step 4):** the temporary `assert (demo == services.in_memory)` left no trace in the commits. A check against the old test files afterwards found two call sites where the flag did not match the backend:
  - `test_window_instantiation.vala:3282`: `false` with `FakeGitBackend`.
  - `:4636`: `true` with `CliBackend`.

  Neither opens a screen that reads the flag (Preferences, Welcome Wizard, Repository Settings), so no test changed behaviour. All other call sites matched.
- **Seed data (step 6):** `SampleData.commit_local_files`, `commit_staged_files` and the `CommitDialogFile` class were removed too. §2.4 listed them as seed data to keep, but their only user was `SampleRepository.commit_*_entries`, which fed the deleted sample commit-dialog branch.
- **Theme test (step 6):** after its sample-data assertions moved to `test_fake_backend` (`/fixtures/sample_data_seeds`), `test_theme_and_icons` no longer links fixtures. Its remaining check is `/theme/palette_defaults`.
- **Still in place:** the non-session `CommitDialogViewModel (local, staged)` constructor. Only `test_viewmodels.vala:24` uses it.

## 1. Goal

When Phase 1 is done:

- **One code path per view.** Every screen builds from a view model over a session, the demo session included.
- **`nogit_ui` no longer links `nogit_fixtures`.** The compiler enforces it, and so does a layering test.
- **`ViewContext` has no `demo` flag.** "This is the in-memory demo" becomes a fact about the services, not about each window.
- **No visible change,** except the Agent window losing its mock-up "odyssey (1)" tab.

## 2. What the code does today

These findings correct the assumptions in refactor-plan.md §Phase 1.

### 2.1 The sample branches are already unreachable

Views are created only in `Navigator` (`ScreenRegistry.create_view` has no other callers). `Navigator.build` attaches the demo session to every repository screen opened without one (`navigator.vala:110–114`). So every branch that runs "when there is no session" is dead code for repository screens:

| Branch | Where | Reached? |
|---|---|---|
| `configure_conflict_solver` (static sample panes, ribbons, markers) | `conflict_solver_view.vala:40`, 271–300 | No: `conflict_solver` needs a repository |
| Sample `CommitDialogViewModel (SampleRepository.commit_*_entries ())` | `commit_dialog_view.vala:18–22` | No |
| `SampleData.branch_suggestions ()` when `vm == null` | `add_branch_dialog_view.vala:55–61` | No |
| Interactive-rebase sample list and message | `workflow_dialog_view.vala:69–107` | No: `rebase_vm` is always set |
| `mrc_vm == null` and `gf_vm == null` paths | `workflow_dialog_view.vala` | No |

**Consequence:** today's renders and visual baselines already come from the live path over the demo session. Deleting these branches changes no pixels.

### 2.2 Live widgets convert real data into fixture types

These live widgets build fixture objects from view-model data, only so that a renderer can draw them:

| Fixture type | Live users | Fields the renderer reads |
|---|---|---|
| `Fixtures.DiffLine` (line number, kind, text) | `DiffPanes`, `IndexEditorView`, `Widgets.populate_diff_side` | all 3 |
| `Fixtures.RibbonSpec` | `Renderers.draw_conflict_ribbons`, `draw_diff_ribbons`, `draw_overview_stripe`; `DiffPanes`; `ConflictSolverView` (live) | all |
| `Fixtures.JournalCommit` + `RefPill` | `JournalCanvas` → `Renderers.draw_journal_graph` | state, is_head, selected, refs, initials, timestamp, subject |
| `Fixtures.GraphCommit` (+ `RefPill`, `FileEntry`) | `InvestigateView` nav canvas → `Renderers.draw_commit_graph` | sha, parents, lane, is_head, selected, refs, ci_status, initials, timestamp, subject. **Not** author, message or files. |

`Core` already has its own `DiffLine` and `AgentSession`, which is why some files spell out `NoGit.Fixtures.DiffLine` in full.

### 2.3 Fixture code with no remaining live use (Phase 0 left-overs)

- `Widgets.make_file_row` (67 lines, no callers since `populate_commit_files_list` went).
- The private `BlameSpan` class in `widgets.vala`. Its only user, `populate_blame_code_view`, is gone.
- `Widgets.populate_agent_sessions_list` (60 lines). Its only caller is the Agent window's demo tab (§2.5).

### 2.4 `SampleData` has three kinds of content

| Kind | Functions | Phase 1 action |
|---|---|---|
| **Seeds the fake backend** (through `SampleRepository` and `DemoServices`) | `repositories`, `branch_tree`, `graph_commits`, `journal_commits`, `local_files`, `commit_local_files`, `commit_staged_files`, `blame_lines`, `conflict_panes`, `propulsion_diff_left`, `propulsion_diff_right`, `agent_sessions` | **Keep.** They stay fixture-internal seed records. |
| **Only fed the dead sample branches or tests** | `conflict_left_ribbons`, `conflict_right_ribbons`, `conflict_overview_markers`, `default_diff_ribbons`, `default_overview_markers`, `branch_suggestions`, `investigate_candidates` | Delete. Tests get their own data. |
| **Unused** | `index_editor_staged_lines`, `index_left_ribbons`, `index_right_ribbons`, `investigate_nav_commits`, `propulsion_ribbons`, `propulsion_overview_markers`, `scoped_log_commits`, `scoped_log_files` | Delete. |

After this, `Fixtures.RibbonSpec` has no users, and `SampleRepository.commit_local_entries` / `commit_staged_entries` are used only by the dead commit-dialog branch.

### 2.5 The `demo` flag does two different jobs

`ViewContext.demo` is read in five places:

| Where | What it does | Real reason |
|---|---|---|
| `AgentWindowView` | Fills the mock-up tab 0 "odyssey (1)" in `tool_agent_window.ui` from `SampleData.agent_sessions ()`, and skips adding tabs for other open sessions | Mock-up left-over |
| `RepoSettingsView` | Skips `load_lfs_info_async` (spawns `git lfs version`) and `load_submodules_async` | Avoid probing the host. The submodule list comes from the backend, which the fake already answers. |
| `PrefsView` | Skips `load_external_state_async` (git binary, global config, keyring, agent CLIs) | Avoid probing the host |
| `WelcomeWizardView` | Skips `probe_environment_async` (git binary, global config) | Avoid probing the host |
| `Navigator.build` | Gives demo file tools the sample's modified file as target | Demo wiring, only when `build` itself attached the demo session |

**Checked on the existing tests:** every test that passes `demo = true` builds `AppServices` over `FakeGitBackend`. Every test I sampled that passes `false` uses `CliBackend`. So `demo` equals "the backend is in memory" in practice. Step 4 proves this for all ~90 call sites before relying on it.

## 3. Decisions

| Topic | Decision |
|---|---|
| **Where renderer input types live** | New file `src/ui/render_models.vala`, namespace `NoGit.UI`. Only the UI draws them, so they don't belong in `ViewModels`. |
| **Names** | `DiffTextLine` (avoids clashing with `Core.DiffLine`), `RibbonSpec` (same name, new namespace), `RefPillSpec`, `CommitGraphRow`, `JournalGraphRow`. Each has only the fields the renderers read (§2.2). |
| **Fixture seed records** (`Fixtures.GraphCommit`, `JournalCommit`, `FileEntry`, `DiffLine`, `RefPill`, `BlameLine`, `ConflictPaneData`, `AgentSession`, …) | **Kept as they are,** inside `Fixtures`, as the seed format for `SampleRepository` and the fake backend. Rewriting the seeds as `Core` models is out of scope: Phase 4 replaces most of the fake. |
| **The "don't probe the host" rule** | Moves to `AppServices.in_memory` (`raw_backend is InMemoryBackend`), read by the three views. A proper `HostEnvironment` service with a fake is a later improvement (§8). |
| **`RepoSettingsView` submodule list in demo** | Load it in demo too. The fake answers from memory. |
| **Agent window** | Remove mock-up tab 0 from `tool_agent_window.ui`. Always add tabs for other open sessions with agents (one path). The demo seeds agents for one repository only, so the render is expected to show one tab. |
| **`ViewContext` constructor** | `ViewContext (services, session = null, holds_session_ref = false)`. Tests are migrated mechanically (§5, step 4). |
| **`Navigator.demo_mode`** | Removed. `Application.demo_mode` (which picks the services) stays. |
| **Enforcement** | Drop `nogit_fixtures_dep` from `src/ui/meson.build`, so any fixture reference in UI code fails to compile. Also add a symbol check to `test_layering`: no `no_git_fixtures_*` symbols in `nogit_ui` or `nogit_viewmodels`. |

## 4. Order of work

Each step builds, passes the non-visual suites, and can be committed on its own. Only step 3 changes pixels.

```text
1  delete unreachable sample branches + dead helpers      (no behaviour change)
2  render_models.vala: renderer types move into NoGit.UI  (no behaviour change)
3  Agent window: drop the mock-up tab                     (agent_window.png re-baselined)
4  ViewContext.demo → AppServices.in_memory               (no behaviour change, proven by a temporary assert)
5  unlink fixtures from nogit_ui; layering check          (enforcement)
6  trim SampleData / SampleRepository; move fixture asserts
7  docs
```

## 5. Steps

### Step 1: delete the unreachable sample branches

| File | Change |
|---|---|
| `src/ui/views/tools/conflict_solver_view.vala` | `configure ()`: drop the `else` branch. Delete `configure_conflict_solver` (271–300) and the section header above it. If there is no session, return early (it can't happen; keep the guard). |
| `src/ui/views/dialogs/commit_dialog_view.vala` | Drop the sample `else`. `view_model` is always `for_session`. |
| `src/ui/views/dialogs/add_branch_dialog_view.vala` | Drop the `SampleData.branch_suggestions ()` fallback. The `vm == null` guards can become an early return. |
| `src/ui/views/dialogs/workflow_dialog_view.vala` | Delete the interactive-rebase sample (69–107). `configure_interactive_rebase_live` is the only path. Make `configure_mrc_dialog` and `configure_git_flow_dialog` take non-null view models if their null paths only served the sample. |
| `src/ui/widgets.vala` | Delete `make_file_row` and the private `BlameSpan` class. |

**Check:** build with fatal Vala warnings. `test_window_instantiation`, `test_visual_baseline` (unchanged pixels) and `test_accessibility` must pass.

### Step 2: renderer input types move into `NoGit.UI`

1. Add `src/ui/render_models.vala` with `DiffTextLine`, `RibbonSpec` (both constructors: `.diff`, `.marker`), `RefPillSpec`, `CommitGraphRow` and `JournalGraphRow`. Add it to `src/ui/meson.build` and `po/POTFILES.in` (only if it has translatable strings; it shouldn't).
2. Switch the users over:

   | File | Change |
   |---|---|
   | `src/ui/renderers.vala` | `draw_commit_graph (… Gee.List<CommitGraphRow>)`, `draw_journal_graph (… Gee.List<JournalGraphRow>)`, `draw_row_refs_and_subject (… Gee.List<RefPillSpec>)`, and the ribbon/overview functions over `UI.RibbonSpec`. Drop `using NoGit.Fixtures`. |
   | `src/ui/widgets.vala` | `populate_diff_side (… Gee.List<DiffTextLine> …)`. Drop `using NoGit.Fixtures`. |
   | `src/ui/widgets/diff_panes.vala` | `NoGit.Fixtures.DiffLine` → `DiffTextLine`, `NoGit.Fixtures.RibbonSpec` → `RibbonSpec` (lines 452–535, 1146–1158). |
   | `src/ui/views/tools/index_editor_view.vala` | `NoGit.Fixtures.DiffLine` → `DiffTextLine` (636–670). |
   | `src/ui/widgets/journal_canvas.vala` | Build `JournalGraphRow` and `RefPillSpec`. |
   | `src/ui/views/tools/investigate_view.vala` | `build_nav_graph_commits` returns `CommitGraphRow`s and drops the unused author, message and files arguments. Drop `using NoGit.Fixtures`. |
   | `src/ui/views/tools/conflict_solver_view.vala` | Live ribbon code uses `UI.RibbonSpec`. Drop `using NoGit.Fixtures`. |
3. `tests/test_renderers.vala`: replace the `SampleData.*` inputs with a new `tests/support/render_samples.vala`. It holds UI-typed literals ported from the deleted sample functions: about 12 graph rows, 5 journal rows, diff ribbons, conflict ribbons and overview markers. The inline `new GraphCommit (…)` and `new JournalCommit (…)` calls in the test become the new types. Add the support file to the `test-renderers` sources in `tests/meson.build`.

**Check:** `test_renderers` covers lanes, pills, empty inputs, tiny heights and the working-tree edge. `test_visual_baseline` must show unchanged pixels.

### Step 3: Agent window without the mock-up tab

| File | Change |
|---|---|
| `ui/tool_agent_window.ui` | Delete notebook page 0, "odyssey (1)" (about 200 lines, from the `Tab 0` comment to the page label). Drop the hard-coded "features-odyssey" from the window title and header label. The view sets them. |
| `src/ui/views/tools/agent_window_view.vala` | Drop the `is_demo` parameter. Delete the placeholder removal and the demo list filling. `main_page_idx` is always 0. Add tabs for other open sessions with no condition. |
| `src/ui/widgets.vala` | Delete `populate_agent_sessions_list`. |

**Check:** re-baseline `tests/baseline/agent_window.png` in a commit that does only that (`NOGIT_UPDATE_BASELINE=1`), and compare the old and new images by eye. `standard_agents.png` must not change, because the Standard window's Agents page doesn't use this `.ui`. Update the expected ids in `test_window_instantiation` (`all_ui_ids_and_types_present`) if any odyssey ids are listed (none found today). `test_advanced_workflow` agent tests must pass.

### Step 4: `ViewContext.demo` becomes `AppServices.in_memory`

1. **Prove equivalence first.** Add `public bool in_memory { get { return raw_backend is InMemoryBackend; } }` to `AppServices`. Temporarily add `assert (demo == services.in_memory)` to the `ViewContext` constructor. Run every suite. Any failure is a test whose flag disagrees with its backend, and needs a decision before going on.
2. Switch the readers over:
   - **`PrefsView`, `WelcomeWizardView`:** `!context.demo` → `!context.services.in_memory`.
   - **`RepoSettingsView`:** `load_submodules_async` always runs. `load_lfs_info_async` is guarded by `!context.services.in_memory`.
   - **`AgentWindowView`:** nothing left after step 3.
   - **`Navigator.build`:** a local `bool attached_demo` set where it creates the demo context replaces `view.context.demo` for the file-tool target.
3. Remove the property and the constructor parameter: `ViewContext (services, session = null, holds_session_ref = false)`, and `for_child` stops passing it. Remove `Navigator.demo_mode` and update its five `new ViewContext (…, demo_mode, …)` calls. Update `submodule_actions.vala:168`.
4. **Migrate the tests mechanically:** remove the third argument at about 90 call sites, with a regex such as `new ViewContext \(([^,()]+), ([^,()]+), (true|false), ` → `new ViewContext (\1, \2, `. Review the diff. Calls with two arguments are unchanged.
5. Remove the temporary assert.

**Check:** every suite. In particular `test_window_instantiation` (prefs, welcome, repo settings), `test_advanced_workflow` (prefs, wizard, agents), `test_robustness_repo` and `test_repository_switching`.

### Step 5: unlink fixtures from the UI

1. `src/ui/meson.build`: remove `nogit_fixtures_dep` from the library and the declared dependency (lines 64, 69).
2. Remove the remaining `using NoGit.Fixtures;` lines from `view_helpers.vala`, `stage_dialog_view.vala`, `log_window_view.vala`, `standard_window_view.vala`, `workflow_dialog_view.vala`, `commit_dialog_view.vala` and `add_branch_dialog_view.vala`. Most are unused imports today.
3. `src/app/meson.build`: `nogit_app` now depends on `nogit_fixtures_dep` explicitly, for `DemoServices`, `Application` and `Navigator`. Test executables that use `FakeGitBackend` get it explicitly too. Today they reach it through `nogit_ui_dep` or `nogit_app_dep`, so check each `executable(…)` in `tests/meson.build`.
4. Fix the comments that name `FakeGitBackend` from the UI side (`view_context.vala:12`, `graph_panel_vm.vala:1073`).
5. `tests/test_layering.vala` (+ `tests/meson.build`): pass `nogit_ui_lib` and `nogit_viewmodels_lib` paths. Fail if `nm -u` lists any `no_git_fixtures_` symbol.
6. `meson.build` layering comment: `fixtures <- app, tests`.

**Check:** a clean configure (`rm -rf build-ci`) and build. `test_layering` passes, and fails if a fixture reference is put back temporarily (try it once, by hand).

### Step 6: trim the fixtures

1. **`src/fixtures/sample_data.vala`:** delete the "sample-only" and "unused" functions from §2.4, about 165 lines. Delete `RibbonSpec` and its static caches if nothing else uses them, and `branch_suggestions`.
2. **`src/fixtures/sample_repository.vala`:** delete `commit_local_entries` / `commit_staged_entries` if `git grep` shows no users. `tests/test_viewmodels.vala:24` builds its own entries, so check that first.
3. **`tests/test_theme_and_icons.vala`:** the `/sample_data/odyssey_and_dialog_datasets` test checks fixture contents, not the theme. Move the assertions for the kept seed functions to `tests/test_fake_backend.vala`, and drop the ones for deleted functions.
4. Run the dead-symbol scan from Phase 0 again on `src/fixtures/` and remove anything newly orphaned.

**Check:** `test_fake_backend`, `test_fake_operations`, `test_theme_and_icons`, and a fresh `nogit --render-all` compared with the baselines. Regenerate `po/nogit.pot` (`ninja nogit-pot`) if `pot_currency` reports obsolete strings.

### Step 7: docs

- `docs/architecture.md` §1: the layering diagram and the `src/fixtures/` paragraph should say fixtures are linked by `app` (for `--demo`) and tests only. Note `AppServices.in_memory`.
- `docs/plans/refactor-plan.md` Phase 1: link this file, and correct "views have two code paths" to "had dead sample branches".

## 6. How to verify the whole phase

Run everything the way `ci.sh` does: a private headless Weston at 2560×1440, `GSK_RENDERER=cairo`, `-Dfatal_vala_warnings=true`. On a desktop session, two layout tests and the Vulkan renderer give false failures.

- [ ] `ui`, `unit`, `git`, `integration` suites: all pass.
- [ ] `visual`: passes. Only `agent_window.png` changed, in its own commit.
- [ ] `git grep -n "NoGit.Fixtures\|using NoGit.Fixtures" -- src/ui src/viewmodels` returns nothing.
- [ ] `git grep -n "\.demo\b" -- src/ui src/app` returns nothing, apart from `Application.demo_mode`.
- [ ] `nogit --demo` opens; Agent window, Conflict Solver, Interactive Rebase, Add Branch and Commit dialog all show demo data.

## 7. Risks

| Risk | Mitigation |
|---|---|
| A test passes a `demo` value that doesn't match its backend, so its behaviour changes in step 4 | The temporary assert in step 4.1 finds every such call site before anything relies on it |
| `RepoSettingsView` now loads submodules in demo, so the demo render or a test changes | The render opens on the Identity tab. If a test checks the submodule tab in demo, update it to the fake's 4 demo submodules |
| Test executables lose `FakeGitBackend` when the UI stops re-exporting fixtures | Step 5.3: add `nogit_fixtures_dep` explicitly. The build fails loudly if one is missed |
| More than one tab shows in the demo Agent window once other sessions' tabs are always added | The demo seeds agents for `features-odyssey` only. Check the step 3 render; if extra tabs appear, filter by "has agent sessions" |
| `populate_diff_side` signature churn touches three live views | Same shape (line number, kind, text); a type rename only |

## 8. Out of scope

- Turning the fixture seed records into `Core` models. Phase 4 shrinks the fake backend, and that decides what the seeds look like.
- A `HostEnvironment` service (git binary, `git lfs`, keyring, agent CLIs) with an in-memory fake, which would remove the remaining `in_memory` checks from views. Worth doing once more host probes appear.
- Mock-up text in other `.ui` files that views overwrite at runtime (sample titles, placeholder labels). Clean up when Phase 2 splits the main windows into panels.

## 9. Size

| | Lines |
|---|---|
| Deleted from UI (sample branches, dead helpers, demo plumbing) | about 260 |
| Deleted from `tool_agent_window.ui` | about 200 |
| Deleted from fixtures | about 180 |
| Added (`render_models.vala`, `render_samples.vala`, layering check) | about 220 |
| Test call sites changed mechanically | about 90 |
