# Review: the whole refactor, against refactor-plan.md

**Date:** 2026-12-14
**Plan:** [refactor-plan.md](refactor-plan.md), Phases 0–6.
**Scope:** branch `phase-5-test-suite` (`bc469ae`) plus its uncommitted work. This branch contains every phase branch (1–4) and has `main` (`90c06ab`) as an ancestor.

## Verdict

**The large structural work is done; the small cleanup is not, and nothing has reached `main`.**

- **Done:** Phase 1 (sample mode removed), Phase 2 (one main window from panels), Phase 3 (typed operations) and Phase 4 (abstract backend plus contract suite).
- **Mostly done:** Phase 5. All of it is implemented, but it is uncommitted, and CI has passed only once since the last fixes. The GTK race that broke earlier runs is still unexplained.
- **Partly done:** Phase 0, the cheapest phase. 16 dead symbols, 52 stale "Stage N" comments and three stale doc references remain.
- **Not started:** Phase 6, and the optional Phase 4 trims. The plan allows both to wait.
- **Goals only partly met:** adding a write operation touches 9 files, against a goal of about 6. `src/fixtures` grew instead of shrinking.

## Phase by phase

| Phase | Planned | State | What is missing |
|---|---|---|---|
| 0.1 Dead symbols | Wire or delete 33 unreferenced symbols | **Partly done.** 23 removed. | 10 left, each with only its declaration (list below) |
| 0.2 Test-only methods | Decide for each of 16 methods | **Not decided.** | 6 now have no caller at all, not even tests. 8 are still called only from tests. |
| 0.3 Build and config | Remove the `demo` option; replace the fake-backend type-name check | **Done in code** | README still documents the `demo` option and `NOGIT_DEMO` (`README.md:121`) |
| 0.4 Stale comments and docs | Rewrite 62 "Stage N" comments; archive old plans; fix architecture.md and `meson.build` | **Partly done.** Plans archived; `LauncherView` gone from architecture.md | 52 "Stage N" comments left in `src/`. `git-backend.md` (76 KB) is still at the repo root. `meson.build:46` and `README.md:181` still point to it. |
| 0.5 Start window | Replace with the empty main window | **Done** (Phase 2) | — |
| 1 Sample mode | Move view types out of fixtures; `ui` stops linking fixtures | **Done.** `test_layering` enforces it. | No review doc was written for this phase. |
| 2 Main window from panels | One `MainWindowView`, panels, profiles | **Done** | `panel_rows.vala` (1 693 lines) was not split into the panels, although Phase 2 and Phase 6 both counted on it |
| 3 Typed operations | `RepoOp` classes; remove forwarding `*Commands` methods | **Done.** `OpKind` and `OpParams` gone; none of the 75 command methods is a pure forwarder. | — |
| 4 Backend contract | `abstract` defaults; one contract suite | **Done.** No `virtual` defaults left. | Optional items not done: shrinking the fake, `--demo` on real git, trimming `CachedGitBackend` (35 of 39 methods still forward) |
| 5 Test suite | Perf suite, names, workflow steps, splits, docking, helpers | **Implemented, uncommitted** | See below |
| 6 Large files | Split when next touched | **Not started** | `docking.vala` grew (2 301 → 2 401 lines) |

## What is missing, in priority order

### 1. Nothing is merged or committed

- `main` is still at `90c06ab`. Phases 1–4 sit on stacked branches, and the current branch is 67 commits ahead of `main`.
- Phase 5 is 38 changed or new files in the working tree, not committed.
- `docs/plans/phase-5-test-suite.review.md` and this file are untracked.

Every phase branch is contained in `phase-5-test-suite`, so committing Phase 5 and merging that one branch would land everything.

### 2. CI stability is not proven

- The last full `./ci.sh` run passed: 110/110 functional, perf, packaging, CLI smoke.
- The three runs before it each aborted on `Gtk-WARNING: Trying to snapshot GtkBox … without a current allocation`, which `G_DEBUG=fatal-warnings` makes fatal. It hit a different test each time: docking, `windows_tools`, `perf_budgets`.
- One fix per test did not converge, so one green run does not show the race is gone. It needs a systematic fix: every test window waits for its first allocation before the test pumps the main loop. The alternative is a narrow, documented log filter for this one message.

### 3. Phase 0 leftovers

**Dead symbols (0.1).** Each has only its declaration in `src`, `ui` or `tests`:

| Symbol | File |
|---|---|
| `select_category` | `src/ui/views/setup/prefs_view.vala:34` |
| `all_real_providers` | `src/services/agents/agent_service.vala:69` |
| `detect_provider` | `src/services/agents/agent_service.vala:73` |
| `report_error` | `src/viewmodels/view_model.vala:30` |
| `replace_selected_commits` | `src/viewmodels/dialogs/merge_rebase_cherrypick_vm.vala:102` |
| `worktree_file` | `src/viewmodels/tools/compare_vm.vala:128` |
| `mark_line_edited` | `src/viewmodels/tools/conflict_solver_vm.vala:664` |
| `prev_file` | `src/viewmodels/tools/conflict_solver_vm.vala:268` |
| `frame_path` | `src/viewmodels/tools/investigate_vm.vala:188` |
| `jump_to_frame` | `src/viewmodels/tools/investigate_vm.vala:295` |

The plan flagged `prev_file` and `jump_to_frame` as possibly unwired features. Decide for each: wire it or delete it.

**Correction (2026-12-14):** an earlier version of this list said the following methods had no caller at all. That was wrong. The check used `git grep`, which skips untracked files, and the Phase 5 split test files were untracked. All six are called from those tests, so they are test-only methods, like the list below:
- `RemoteCommands.format_push_summary`
- `RepoSettingsViewModel.remove_selected_remote`
- `RepoSettingsViewModel.submodule_update_async`
- `Format.change_summary`
- `CommitStore.parent_index_at`
- `ConflictDocument.first_line_of_region`

**Still called only from tests (0.2):** `discard_submodule_pointers`, `load_all_async`, `load_now`, `find_submodule_row`, `investigate_range`, `trigger_now`, `parse_would_overwrite_paths`, `draw_diff_ribbons`. Keep these as deliberate test hooks or remove them; either way, the plan asked for a decision.

**Stale comments and docs (0.4):**
- 52 "Stage N" comments in `src/`, for example `application.vala:148`, `navigator.vala:356` and `errors.vala:21–24`.
- `git-backend.md` is still at the repo root, and `meson.build:46` and `README.md:181` link to it. Move it to `docs/archive/` and point the links at `docs/architecture.md`.
- `README.md:121` documents the removed `demo` option.

### 4. Plan documents out of date

- `refactor-plan.md` still says *"Status: proposal (2026-12-09)"*. Phase 0 and Phase 5 have no status line, and Phase 1 says nothing about being done.
- `phase-5-test-suite.md`'s header says 5.4 is done for `local_workflow` only. Its §10 says all five suites are done.
- `phase-5-test-suite.review.md` ends with "not ready to merge" from before the last green run.
- Phase 0 never had a plan or review doc, and Phase 1 never had a review doc.

### 5. Goals not met

| Measure (plan "How to measure") | Goal | Now |
|---|---|---|
| Files touched to add one write operation | about 6 | **9** for `delete_tag`: `git_backend.vala`, `cli_operations.vala`, `fake_git_backend.vala`, `ops/ref_ops.vala`, `repository_operations.vala` (wrapper method), `tag_stash_actions.vala`, `panel_rows.vala` (menu), `test_backend_contract.vala`, `test_operation_outcomes.vala` (required row) |
| Places that wire a panel feature | 1 | **1** |
| `src/fixtures` and the three main windows | about 10k fewer lines | Main windows replaced. **`src/fixtures` grew** from about 7.5k to 8 176 lines; `fake_git_backend.vala` went from 5 515 to 6 479 lines in Phase 4. |

The two biggest levers left for the files-per-operation measure:
- the `RepositoryOperations` wrapper method per operation, which could call `run (new XOp (…))` at the call site;
- the separate menu entry in `panel_rows.vala`.

### 6. Phase 5 remainders

- `test_windows_main.vala` is about 3 190 lines, against the plan's 2 000-line target.
- The perf suite keeps its own copies of the functional fixtures (`fast_import_commits`, `make_perf_tmp`, `rm_perf_tree`, `PerfShellProvider`) and repeats their setup. `import_branch_files` is now shared.

### 7. Phase 6 and optional items (no action needed now)

The plan says to split large files when they are next touched. Current sizes:

| File | Lines |
|---|---|
| `fake_git_backend.vala` | 6 479 |
| `cli_operations.vala` | 3 042 |
| `docking.vala` | 2 401 |
| `conflict_solver_view.vala` | 2 178 |
| `cli_backend.vala` | 1 996 |
| `panel_rows.vala` | 1 693 |
| `agent_service.vala` | 1 425 |

`repository_operations.vala` (610) and `widgets.vala` (758) already shrank as planned. The `CachedGitBackend` trim and `--demo` on real git stay optional.

## Suggested order to finish

1. Commit Phase 5, re-run CI two or three times, and decide on the GTK race (systematic wait or documented filter).
2. Merge `phase-5-test-suite` into `main`. It fast-forwards and brings Phases 1–5.
3. A short Phase 0 completion pass. All of it is mechanical, one commit:
   - delete or wire the 16 dead symbols;
   - decide on the 8 test-only methods;
   - rewrite the 52 "Stage N" comments;
   - archive `git-backend.md` and fix its links;
   - fix README `demo`.
4. Update the plan statuses (refactor-plan, phase-5 header, phase-5 review).
5. Optional, for the files-per-operation goal: drop the per-operation wrappers in `RepositoryOperations`, then split `panel_rows.vala` into the panels.

## Phase 0 completion (2026-12-14)

Done in the working tree (not committed):

| Item | What was done |
|---|---|
| 0.1 dead symbols | Deleted. The conflict solver's `prev_file`, and its unused twin `next_file`, duplicated navigation that the view already wires through `switch_file_with_confirm` (which asks before dropping unsaved edits). `jump_to_frame` and `frame_path` had no caller, because the Investigate breadcrumb is a plain label. Making it clickable would be a feature, not a cleanup. |
| 0.2 test-only methods | **Kept as test hooks**, each with a `/* Test hook: … */` comment: `find_submodule_row`, `load_now`, `load_all_async`, `trigger_now`, `frame_count`, `parent_index_at`, `first_line_of_region`. **Deleted, with tests moved to the production path:** `discard_submodule_pointers` (the test unstages and calls `run_init_update`, the same steps), `investigate_range` (tests call `investigate_range_with_blame`, which the view model uses), `parse_would_overwrite_paths` (tests check the error message), `draw_diff_ribbons` (production draws ribbons with `draw_ribbon_spans`), `format_push_summary` (tests call `RemoteSummaries.summarize_push`), `remove_selected_remote` (the test calls `remove_remote`, as the dialog does), `submodule_update_async` (the test calls `run_init_update` with the same request; the dialog uses `update_with_guard`). **Deleted with its two assertions:** `change_summary`. |
| Translations | The four msgids that only the deleted methods used were removed from `po/nogit.pot`. The `--screen` help text no longer mentions the Start window. |
| 0.4 comments | 49 "Stage N" comments rewritten or removed. The three left in `sample_data.vala` are demo text about a rocket stage, not milestone notes. Five comments and help texts that described the removed Start window were rewritten. |
| 0.4 docs | `git-backend.md` moved to `docs/archive/`. `README.md` and `meson.build` point to `docs/architecture.md`. The `demo` option row was removed from the README. Plan statuses updated. |

**Verification:** full `./ci.sh --keep` after the Phase 0 completion: CI passed. That covers the build with `-Dfatal_vala_warnings=true`, 110/110 functional tests (including `pot_currency` and `test_layering`), the perf suite, and the packaging and CLI checks.
