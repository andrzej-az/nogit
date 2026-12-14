# Review: Phase 5, a test suite that says what broke

**Date:** 2026-12-14
**Plan:** [phase-5-test-suite.md](phase-5-test-suite.md)
**Scope:** branch `phase-5-test-suite`. Commits `4f7a8f2` (5.1), `722eaf3` (5.2) and `bc469ae` (5.3) on top of `98dce5b`, plus the uncommitted working tree (5.4 `local_workflow`, 5.5, 5.6, 5.7).

## Verdict

**Not ready to merge.** The moves themselves are sound: every assertion is accounted for, no test is named after a milestone, and the new `perf` suite does what the plan asked. Three things block the merge:

- **S1:** the full CI run is red, from a docking geometry test this phase made more load-sensitive. Because of that, the Performance budgets step never ran in CI.
- **S2:** 5.4 is done for one of five workflow suites.
- **S3:** the plan's "as built" section is wrong in two places, and there is no rename mapping anywhere.

Steps 5.4 to 5.7 are also still uncommitted.

## Test run

| Run | Result |
|---|---|
| Full `./ci.sh --keep` (build with `-Dfatal_vala_warnings=true`, headless Weston 2560×1440, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001`) | **109/110.** `docking` failed on `/docking/main_windows/default_main_window_dock_frames_fit_within_paned_bounds` (`pt.y + frame height <= parent height + 0.5`). `ci.sh` runs with `set -e`, so **the Performance budgets step never ran.** |
| `test-docking` alone, 5 times | 5/5 pass |
| `meson test --suite perf --num-processes 1` (run separately for this review) | **Pass, 27 s.** All 31 budgets have medians at or below about 35 % of their budget. The tightest: `reflog_5k_graph_vm` 103 of 300 ms, `local_5k_switch_stall` 18 of 50 ms. |
| Assertion accounting (`assert*` and `error (` per area, before and after) | windows 978 = 978, view models 1 136 = 1 136, docking 500 = 500. `local_workflow` 60 → 57: the three missing lines are helper `error ()` calls now in `ui_test_kit`. 5.1: 2 799 → 2 790, all from removed helper copies (`WeakWindowTracker`, `make_test_app`, temporary-directory helpers). 5.3: +5, from new small tests. |
| Wall time, under full CI load | The slowest window executable is `windows_main` at 40 s, down from 54 s for `window_instantiation`. The other two run alongside it: `windows_dialogs` 30 s, `windows_tools` 20 s. The merged `docking` takes 16 s, against 2.3 s + 6.1 s before (see S1). |

## Should fix

### S1. The docking geometry test fails under load, and it hides the perf step

`default_main_window_dock_frames_fit_within_paned_bounds` builds each main window, calls `drain_window (win)` (capped at 1.5 s), and reads the frame and paned sizes once. If allocation hasn't settled by then, a frame can extend past its paned. The test itself isn't new, but this phase raised the load around it:

- Three window executables now run at the same time on one headless display, instead of one.
- The merged `docking` executable runs the 17 log-docking tests first, so this test starts later and under more contention (16 s, against 8 s before).

It never failed in the Phase 2–4 runs, and it failed in the first full run of this phase.

Because `ci.sh` stops at the first failing step, a red Test step also skips **Performance budgets**. One flake therefore hides a whole suite.

**Fix:**
1. In the test, wait until the geometry is stable instead of draining once. Use `wait_window_cond` until every frame's allocation is non-zero and unchanged across two frame ticks, then assert.
2. Optionally, in `ci.sh`, run the perf step even when the Test step fails, and fail at the end. A flake then can't hide the budget results.

### S2. 5.4 is done for one of five suites, and its skip logic doesn't work as described

- `history_workflow_two_windows`, `remote_workflow`, `advanced_e2e_workflows` and `bsp_end_to_end` are still single long tests. These are the cases the plan used to motivate 5.4.
- In `local_workflow`, each step sets `healthy = false` on entry and `true` on exit, and the next step skips with *"an earlier local workflow step failed"*. But GLib assertions abort the process, so after a real failure no later step runs at all. The skip path only triggers when a later step runs on its own (`-p /local_workflow/stage_single_line`). Then the fixture was never created, and the message is wrong.

**Fix:**
- Finish the four suites, or move them to a follow-up explicitly in the plan and in refactor-plan Phase 5.
- In `begin_local_step`, say what actually happened: *"needs the earlier steps; run the whole executable"*. Drop the `healthy` dance, or keep it only for `Test.set_nonfatal_assertions` runs.

### S3. The plan's "as built" section is wrong, and the rename mapping is missing

- **§10 says no window kit was needed.** It says *"no helper was used by more than one group, so no window or view-model support kit was needed"*. In fact `tests/support/window_test_kit.vala` exists and holds six helpers shared by the window executables: `_cli_bin_path`, `count_listbox_rows`, `find_button_by_name`, `git_out`, `menu_contains_label`, `run_git`. Only the view-model kit turned out empty, and it was deleted.
- **§10 points to a mapping that doesn't exist.** It says *"The 5.3 renames are recorded in that step's commit message"*. `bc469ae`'s message has no body. The plan (§3, §5.7) requires a mapping table so old CI logs stay readable, and there isn't one anywhere.
- **§6's "no helper defined twice" check isn't met:**
  - `rm_rf` is defined in 4 test files.
  - `rm_tree`, `remove_dir_recursive`, `make_temp_dir`, `import_branch_files` and `str_list` are each defined in 2.
  - `remove_dir_recursive` now also exists in `ui_test_kit`.
  - `test_robustness_repo` keeps its own `wait_cond` and `drain_ui`.

**Fix:**
- Correct §10.
- Generate the mapping table from `git show bc469ae` (the `-`/`+` `Test.add_func` lines). The `/main_windows/` → `/docking/main_windows/` move is already listed.
- Either move the remaining duplicates into `tests/support`, or reword the §6 check to cover only the helpers 5.1 targeted.

## Nits

- **N1. Generated-file artifacts.**
  - The nine split files and `window_test_kit.vala` start with *"// Generated by Phase 5.5 split. Tests moved, not changed."* They are hand-maintained sources now, and one test was changed. Remove the banner.
  - In every split `main ()`, the `Test.add_func` lines start at column 0. Re-indent them.
- **N2. The perf suite copies fixture code instead of sharing it.** `test_perf_budgets.vala` (1 123 lines) has its own `fast_import_commits`, `import_branch_files`, `make_perf_tmp`, `rm_perf_tree` and `PerfShellProvider`, and repeats the functional tests' setups. The plan (§5.2) said to use the same fixture code through the support kits. The cost today is small (27 s), but the copies can drift from the functional fixtures.
- **N3.** `test_local_workflow` keeps its own `StallMeter` class, although it now links `perf_kit.vala`, which has the same thing as `PerfStallMeter`.
- **N4. One correctness timing was loosened.** The investigate cancellation check (`can_ms < 100`) is now a 10× guard (`< 1000`) in the view-model test. Plan §3 lists "cancel within a bound" as a correctness timing that stays. The 100 ms bound still runs in `/perf/investigate_20k_and_reflog_5k_vm`, so nothing is lost, but the change contradicts the stated rule. Either restore it or update §3.
- **N5.** `test_windows_main` is 3 187 lines, over the about 2 000-line target in §6. §10 already notes it.

## What was checked and is fine

- **5.1:**
  - `ui_test_kit` and `vm_test_kit` replace the copies of `make_test_app`, `drain_window`, `drain_pending`, `WeakWindowTracker`, `pump_until` and `WindowTestSandbox`.
  - The two weak-reference asserts that disappeared were inside duplicated `WeakWindowTracker` classes, and the kit's `assert_all_finalized` still makes them.
- **5.2:**
  - `PerfBudget` takes a true median: sorted, the middle sample, with upper median for even N.
  - It prints every sample on failure, and `NOGIT_PERF_RUNS` overrides the run count.
  - Samples that mutate state re-seed it between runs: `local_6k_*` resets `perf-a` and rewrites the 6 000 files, and the `cli_stage` sample runs `git reset` after each stage.
  - `perf_budgets` is `is_parallel: false` with a 240 s timeout. `ci.sh` excludes it from the main run, runs it with `--num-processes 1`, and `--no-perf` skips it.
  - Every functional budget was either moved and replaced by a commented 10× guard, or (as with the submodule `PerfMonitor` start/stop) removed because it measured nothing.
  - `agent_window_1000_events_stall` reads 0.00 ms, but it isn't vacuous: a blocked loop would show up as a late tick.
- **5.3:** no test path contains `stage<n>`, `step<n>` or `review`. The four grab-bags were split.
- **5.5:**
  - The groups follow plan §3, with the registry tests folded into `windows_main` (recorded).
  - `test_layering` lists the six view-model binaries as headless.
  - The `push_dialog_and_commit_push` change is a legitimate de-coupling: the test relied on a change an earlier test left in the shared demo repository, and it now writes its own probe file.
- **5.6:** the two helpers both docking files defined are byte-identical and kept once. There are 26 registrations, 17 + 9.
- **5.7:** `architecture.md` §6 (the `perf` row, the split names) and `CONTRIBUTING.md` (naming, budgets, kits) match the code.

## Fix status (2026-12-14, after the fix round)

| # | Status | Change |
|---|---|---|
| S1 | Partly fixed | The docking geometry test waits for the layout to settle. `ci.sh` runs the perf suite even when functional tests fail. The docking flake did not recur in the last full run. A new flake replaced it (below). |
| S2 | Fixed | `history`, `remote`, `advanced` and `submodule` workflows are split into named steps on a fixture. `local_workflow` skip message corrected. |
| S3 | Fixed | Plan §10 rewritten, rename mapping added, `window_test_kit` described correctly. The duplicate-helper check in §6 is still not met (see below). |
| Nits | Partly fixed | Generated banners removed, registrations re-indented, `local_workflow` uses `PerfStallMeter`, plan §3 cancel bound updated. N2 (perf helpers not shared) and N5 (`test_windows_main` over 2 000 lines) are not done. |

**Verdict: still not ready to merge.** The last full run aborted in two places on the same GTK message, `Gtk-WARNING: Trying to snapshot GtkBox … without a current allocation`. `G_DEBUG=fatal-warnings` makes it fatal:

- `windows_tools` (earlier run, then again): a window is snapshotted before its first allocation.
- `perf_budgets`: aborted in two runs, in different tests. Its earlier run had passed, and it passed alone twice.

Each run hit a different test, so this is a timing race in headless GTK rather than one bad test. Fixing one test at a time is not converging. The suite needs either a systematic fix (make every test window wait for its first allocation before pumping) or a narrow, documented filter for this message. Neither has been done.

Duplicate helpers: consolidated into `tests/support/test_helpers.vala` (`TestHelpers`). Build and suites pass; see the plan doc for the differences in behaviour.
