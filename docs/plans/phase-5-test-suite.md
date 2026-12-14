# Phase 5: a test suite that says what broke

Status: **plan** (2026-12-14). Part of [refactor-plan.md](refactor-plan.md), Phase 5. Starts from `phase-4-backend-contract` (`41c180d`), or from `main` once Phases 2–4 are merged. **Tests only:** no production code changes.

## 1. Goal

When Phase 5 is done:

- **Timing budgets no longer fail functional tests.** Every performance budget (30 today) lives in one `perf` suite. `ci.sh` runs it serially, on its own, and takes the median of several runs. Functional tests keep only generous "something is pathologically wrong" guards.
- **A failing test name says what broke.** No test is named after a milestone (`stage7_*`, `step56_*`, `*review*`). No single test runs a 700-line end-to-end story.
- **No 6 000–7 000-line test files.** `test_window_instantiation` and `test_viewmodels` are split by feature into separate executables, which can also run side by side.
- **Shared helpers live once,** in `tests/support/`.
- **Every assertion is preserved.** Each move is checked by counting assertions per area before and after.

## 2. What the tests look like today

### 2.1 Timing assertions cause false failures

30 assertions in 14 files compare wall-clock time against a hard budget, from `STALL_THRESHOLD_US` (50 ms of main-loop stall) to `blame_ms < 500`. They sit inside functional tests. During the Phase 2–4 reviews they failed **three times** on unchanged code, and each passed 3 of 3 times when rerun alone:

| Date | Test | Assertion |
|---|---|---|
| 2026-12-09 | `history_workflow` `/integration/perf_stage7_solver_and_500_rebase` | stall 51 ms against 50 ms |
| 2026-12-11 | `remote_workflow` `/integration/perf_20k_clone_and_fetch` | `max_gap_us < STALL_THRESHOLD_US` |
| 2026-12-14 | `advanced_workflow` `/integration/advanced_perf_targets` | `blame_ms < 500` |

These suites are already `is_parallel: false`, so no other test runs beside them. The noise comes from the machine (builds, compositor, other processes), and one wall-clock sample against a tight budget can't separate a regression from a busy moment. Each false failure costs a rerun and trains people to ignore red results.

Where the 30 assertions are:

| File | Count | Examples |
|---|---|---|
| `test_viewmodels` | 4 | `can_ms < 100`, `blame_ms < 500`, `search_ms < 3000`, `elapsed_ms < 300` |
| `test_history_workflow` | 4 | `open_ms < 300`, `doc_ms < 800`, 2 stall checks |
| `test_scale_workflow` | 4 | `goto_miss_ms < 500`, `br_build_ms <= 50`, `scroll_max_stall_ms <= 50`, 1 stall check (already opt-in) |
| `test_robustness_repo` | 4 | `vm_ms <= 200`, `build_ms <= 50`, `filter_ms <= 50`, `elapsed_ms < 2000` (lock retry) |
| `test_advanced_workflow` | 3 | `blame_ms < 500`, `rec_ms < 300`, 1 stall check |
| `test_remote_workflow` | 2 | stall checks |
| `test_core_utils` | 2 | debouncer timing (`>= 35 && < 500`), `< 100` |
| `test_git_runner` | 2 | timeout `< 5 s`, `< 3000` |
| `test_cli_operations` | 1 | stall `< 50 ms` while staging 6 000 files |
| `test_local_workflow` | 1 | stall check |
| `test_submodule_workflow` | 1 | `tree_ms <= 300` |
| `test_repository_switching` | 1 | switch `< 2 s` |
| `test_graph_layout` | 1 | `< 300` |

Some are **correctness** checks that happen to use time, not performance budgets: the debouncer's minimum delay, the git-runner timeout, the index-lock retry not spinning. Those stay where they are (§3).

### 2.2 Milestone names and grab-bags

19 test names refer to a project stage or a review, not to behaviour:

- **Stages:** `/core/stage8_models`, `/cli/stage8_reads`, `/cli/stage9_submodule_reads`, `/parsers/stage8_parsers`, `/parsers/stage9_submodule_parsers`, `/services/stage9_submodule_fake_ops`, `/viewmodels/stage7_integrations`, `/integration/perf_stage7_solver_and_500_rebase`.
- **Implementation steps:** `/windows/working_tree_step52_…`, `index_and_compare_editor_step55_…`, `branches_step56_…` (two tests), `tags_and_stashes_step57_…`, `history_step58_…`, `repo_settings_and_init_step59`.
- **Review fix grab-bags:** `/parsers/stage7_review_parsers`, `/viewmodels/stage7_review_fixes`, `/viewmodels/remote_review_findings`, `/windows/stage7_review_fixes_window`. These collect unrelated fixes from one review, so a failure name doesn't say which feature broke.

The robustness tests `r1_git_missing` … `r20_single_instance` are numbered, but each pairs a spec number with a description. They stay as they are.

### 2.3 Monolithic tests and files

| File | Lines | Tests | Problem |
|---|---|---|---|
| `test_window_instantiation` | 7 204 | 53 | Every window, dialog and tool in one executable. 54 s, the longest suite, and serial (`is_parallel: false`). |
| `test_viewmodels` | 6 186 | 64 | Every view model in one executable |
| `test_local_workflow` | 722 | 2 | `/integration/local_workflow` is **one test** of about 650 lines |
| `test_history_workflow` | 960 | 3 | `history_workflow_two_windows` covers merge, rebase, cherry-pick, conflicts and Git-Flow end to end |
| `test_advanced_workflow` | 748 | 3 | `advanced_e2e_workflows` covers investigate, reflog, agents and preferences |
| `test_remote_workflow` | 682 | 3 | `remote_workflow`: clone, fetch, push and pull end to end |
| `test_submodule_workflow` | 1 146 | 6 | `bsp_end_to_end` |

When a step in one of these long tests fails, the name says only "the workflow".

### 2.4 Two docking suites

After Phase 2 both test the same `DockWorkspace` and profiles:
- `test_log_docking` (1 056 lines, 17 tests, `unit`): the layout model, JSON, drop zones, and workspace behaviour.
- `test_main_windows_docking` (813 lines, 9 tests, `integration`): mounting in each main window, and finalization.

### 2.5 Duplicated helpers

`drain_window`, `drain_pending` and `make_test_app` are each defined in 3 test files, and `pump_until` and `wait_cond` in 2. Splitting the large files would multiply this unless the helpers move to `tests/support/` first.

### 2.6 Not a problem any more

- **Hard-coded screen counts:** fixed in Phase 2 (`registry_covers_all_screens`, …).
- **Visual baselines:** 27 PNGs (3.2 MB), one per registered screen. Phase 2 made each main screen one dock profile, and `ci.sh` now checks at 0.01 %. No reduction needed.
- **Build time with 40 test executables:** not measured as a problem. Splitting adds a few executables; see §8.

## 3. Decisions

| Topic | Decision |
|---|---|
| **Performance budgets** | Move into a new `perf` suite: `tests/test_perf_budgets.vala`, plus a `perf_` scenario in the scale fixture where it already lives. Each budget is measured **N times (default 3, `NOGIT_PERF_RUNS`) and the median is compared** with today's threshold, unchanged. On failure it prints all samples. |
| **What stays in functional tests** | Time-based **correctness** checks stay: debouncer minimum delay, git-runner timeout, index-lock retry not spinning, cancel within a bound. Their limits are already generous. Pure budgets either move, or are replaced in place by a **10× sanity guard** (for example `stall < 500 ms` instead of `< 50 ms`), so a pathological regression still fails the functional suite. |
| **How CI runs `perf`** | `ci.sh` gets a separate step after the main suites: `meson test --suite perf --num-processes 1`. A plain `meson test` still includes it (fast enough). `ci.sh --no-perf` skips it, like `--no-visual`. |
| **Naming rule** | `/<area>/<behaviour>`, describing what is checked, never when it was written. Each rename goes into a mapping table in this plan's deviations section, so old CI logs can still be read. |
| **Grab-bags** | The four review grab-bags are split; each assertion block moves to the feature test it belongs to. Their names disappear. |
| **Workflow scenarios** | Long single tests become several tests on a **shared fixture**: a per-executable `setup ()` that builds the repositories once and is reused, in order, by named step tests. Steps still depend on each other, so the executable keeps its order and stays `is_parallel: false`, but a failure names the step. |
| **Splitting `test_window_instantiation`** | Into `test_windows_main` (main windows and panels, empty window, menus), `test_windows_dialogs` (commit, branch, tag, stash, push, pull, clone, repository settings, workflow dialogs), `test_windows_tools` (compare, index editor, blame, investigate, conflict solver, scoped log, agent window) and `test_windows_registry` (registry, `.ui` specs, render all, drawing areas, finalization). Each stays `is_parallel: false` internally, but meson can run the four executables side by side on the one headless display. |
| **Splitting `test_viewmodels`** | Into `test_vm_history` (graph, commit details, files, changes), `test_vm_working_tree` (working tree, commit box, stage, discard), `test_vm_refs_and_remotes` (branches, tags, stashes, remote commands, push/pull dialogs), `test_vm_sequencer` (merge, rebase, cherry-pick, conflicts, Git-Flow), `test_vm_submodules` and `test_vm_tools_and_setup` (compare, blame, investigate, agents, preferences, wizard, repository switching guard). |
| **Docking** | Merge into `test_docking`: one executable with `/docking/model/*` (no widgets needed) and `/docking/workspace/*` (widgets). Suite `integration`. |
| **Shared helpers** | `tests/support/ui_test_kit.vala` (`make_test_app`, `drain_window`, `drain_pending`, `wait_window_cond`, `count_listview_items`, `WindowTestSandbox`, `WeakWindowTracker`) and `tests/support/vm_test_kit.vala` (`pump`, `pump_until`, `open_fake_session`, `find_row`). Created **first**; the splits only move tests. |
| **Assertion accounting** | For every step: count `assert`/`error (` per old file before, and per new file after. The totals must match, minus duplicates the step removes on purpose, each listed. |

## 4. Order of work

Each step keeps all suites green under the `ci.sh` setup. Steps 5.2–5.6 only move or rename tests, so the assertion totals in §3 are the check.

```text
5.1  shared helpers: ui_test_kit + vm_test_kit (no test moves yet)
5.2  perf suite: move budgets, median of N, ci.sh step, 10× guards
5.3  rename the 19 milestone-named tests; split the 4 review grab-bags
5.4  workflow suites: named step tests on a shared fixture
5.5  split test_window_instantiation (4 executables) and test_viewmodels (6)
5.6  merge the two docking suites
5.7  docs
```

5.2 goes first among the moves because it removes the flakiness, which makes the larger moves easier to verify.

## 5. Steps

### 5.1 Shared helpers

Create `tests/support/ui_test_kit.vala` and `tests/support/vm_test_kit.vala` with the helpers in §3. In the files that define their own copies, delete the copies and add the support files to those executables in `tests/meson.build`. Where copies differ, for example a different default timeout, keep the strictest behaviour as the default and add a parameter.

**Check:** all suites pass; `grep -c` of each helper's definition across `tests/*.vala` is 0 outside `tests/support/`.

### 5.2 Performance budgets

1. `tests/support/perf_kit.vala`: `PerfBudget.median_ms (string name, int runs, Func<int64> sample)` and `PerfBudget.assert_within (string name, int64 budget_us, int64[] samples)`. The latter prints the budget, the median and every sample on failure.
2. `tests/test_perf_budgets.vala` (suite `perf`, `is_parallel: false`). One test per budget in §2.1. Each sets up its fixture through the support kits (the same fixture code the functional test used) and measures `NOGIT_PERF_RUNS` times.
3. In the functional tests:
   - Remove each moved budget assertion.
   - Where the timed step also guards against a hang or a pathological slowdown, keep a 10× guard with a comment pointing at the budget test.
   - Keep the correctness timings (§3) unchanged.
   - Rename `/integration/perf_stage7_solver_and_500_rebase`, `perf_20k_clone_and_fetch`, `perf_large_repo_writes` and `advanced_perf_targets` to their behaviour, or delete them where nothing but the budget remains.
4. `ci.sh`: a new step "Performance budgets" runs `meson test --suite perf --num-processes 1`, with `--no-perf` to skip it. Leave `scale` opt-in (`--scale`), as today.

**Check:**
- The 30 assertions are accounted for in a table (moved / kept as correctness / replaced by a 10× guard).
- The `perf` suite passes 5 runs in a row while a parallel `meson compile` runs (the load that caused the false failures).
- A deliberately slowed step (a `sleep` in a temporary build) fails the budget, with all samples printed.

### 5.3 Names and grab-bags

1. Rename the 19 tests in §2.2, for example:
   - `/core/stage8_models` → `/core/investigate_and_agent_models`
   - `/windows/branches_step56_dialog_menus_switch_rename_delete_and_stash` → `/windows/branches_dialog_and_menu_actions`

   The final names are chosen when reading each test, and every one goes in the mapping table.
2. Split `/parsers/stage7_review_parsers`, `/viewmodels/stage7_review_fixes`, `/viewmodels/remote_review_findings` and `/windows/stage7_review_fixes_window`. Each block of assertions moves into the feature test it checks, or becomes a small new test named after that behaviour.

**Check:** `grep -ohE 'add_func \("[^"]*(stage[0-9]|step[0-9]|review)' tests/*.vala` returns nothing. The assertion totals per file are unchanged.

### 5.4 Workflow suites

For `local_workflow`, `remote_workflow`, `history_workflow`, `advanced_workflow` and `submodule_workflow`:

1. Move each long test's setup (temporary repositories, services, windows) into a fixture object created once per executable.
2. Cut the body at its existing comment headings (each test already narrates its steps in comments) into tests registered in order, for example:
   - `/local_workflow/stage_and_commit`
   - `/local_workflow/amend_and_hooks`
   - `/local_workflow/discard_and_trash`
   - `/local_workflow/stash_round_trip`
3. A step that fails stops the remaining steps of that executable: `Test.set_nonfatal_assertions` stays off, and later steps check that the fixture is healthy and skip with a clear message if not.

**Check:**
- Same assertion totals.
- Each executable's step names read as a story.
- A deliberately broken step names itself in the failure.

### 5.5 Split the two large files

1. **`test_window_instantiation`** → `test_windows_main`, `test_windows_dialogs`, `test_windows_tools`, `test_windows_registry` (§3). Move whole test functions, keep their (renamed) paths, and register each new executable in `tests/meson.build` with the same environment and `is_parallel: false`. Then delete the old file.
2. **`test_viewmodels`** → the six `test_vm_*` executables (§3), suite `unit`. Delete the old file.
3. Check each new executable on its own (`meson test <name>`), then all together. Two split executables could touch the same state, such as the navigator's shared demo services or the default `GtkApplication` id. If they do, give each executable its own test application id (`make_test_app` takes it from the executable name).

**Check:**
- The assertion totals of the 4 new window files add up to `test_window_instantiation`'s, and the 6 view-model files to `test_viewmodels`'s.
- The `integration` suite's wall time is measured before and after (expected: lower, since the four window executables can run side by side).

### 5.6 Docking

Merge `test_log_docking` and `test_main_windows_docking` into `test_docking`:
- `/docking/model/…` for layout tree, JSON, drop zones and path resolution;
- `/docking/workspace/…` for reparenting, actions, tabs, persistence, and mounting in each main window;
- `/docking/finalization`.

Delete the two old files.

### 5.7 Docs

- **`docs/architecture.md` §6, testing pyramid:**
  - add the `perf` suite;
  - replace `window_instantiation` and `viewmodels` with the split names;
  - state the naming rule.
- **`CONTRIBUTING.md`:**
  - name tests by behaviour;
  - put timing budgets in `test_perf_budgets`, not in functional tests;
  - use the support kits.
- **`refactor-plan.md` Phase 5:** link this file, and mark the items §2.6 found already done.
- **This plan:** set the status to implemented, and add a deviations section with the full old → new name mapping table.

## 6. How to verify the whole phase

- [ ] All suites pass under the `ci.sh` setup. The `perf` suite passes 5 times in a row under a parallel build.
- [ ] Assertion totals per area are equal before and after, except listed removals.
- [ ] No test name contains `stage<n>`, `step<n>` or `review`.
- [ ] No test file is over about 2 000 lines, except the table-driven `test_operation_outcomes` and `test_backend_contract`.
- [ ] No helper is defined outside `tests/support/` more than once.
- [ ] The name mapping table is complete.

## 7. Risks

| Risk | Mitigation |
|---|---|
| Moving a budget out of a functional test loses a real regression signal between `perf` runs | `ci.sh` runs `perf` on every CI run. The 10× guards still catch pathological slowdowns in the functional suites. |
| The median of 3 hides a regression that only shows sometimes | The budget output prints every sample, and `NOGIT_PERF_RUNS` can be raised. A regression that shows 1 time in 3 was indistinguishable from noise before as well. |
| Split executables share global state (demo services, application id, layout directory) differently than the single binary did | Each executable gets its own app id and `WindowTestSandbox` (temporary layout directory). Phase 2's demo-services lesson applies: never shut down the navigator's shared demo services. |
| Workflow steps depend on earlier steps, so a split hides the order | Steps are registered in order and documented as dependent; a failing step stops the rest with a clear skip message |
| Renames break someone's saved commands or CI filters | The mapping table, and a one-line note in the merge commit |

## 8. Out of scope

- **Fewer test executables to cut link time.** Not measured as a problem. If it becomes one, group the small `unit` executables (`core_*`, `git_parsers`, `graph_layout`, `patch_builder`, `settings`) into one runner.
- **New coverage.** This phase moves and names tests. Gaps found along the way go to the next phase's list, not into this one.
- **Splitting large production files** (refactor-plan Phase 6).

## 9. Size

| | Lines |
|---|---|
| Added: `ui_test_kit.vala`, `vm_test_kit.vala`, `perf_kit.vala` | about 450 |
| Added: `test_perf_budgets.vala` | about 600, mostly fixture code moved from the functional tests |
| Removed: duplicated helpers | about 300 |
| Moved, not changed: `test_window_instantiation` (7 204) and `test_viewmodels` (6 186) into 10 files | about 0 net |
| Changed: workflow suites split into steps | about 0 net, plus the fixture objects |
