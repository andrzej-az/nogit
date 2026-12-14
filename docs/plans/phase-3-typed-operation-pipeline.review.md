# Review — Phase 3: typed operation pipeline

**Date:** 2026-12-14
**Plan:** [phase-3-typed-operation-pipeline.md](phase-3-typed-operation-pipeline.md)
**Scope:** branch `phase-3-typed-operations`, commits `a8b7c01`…`53b9064` (13 commits) on top of Phase 2 (`d31fb33`). 34 files changed, +4 225 / −1 409 lines (2 247 of the added lines are the characterization test).

## Verdict

**Ready to merge after two should-fix test gaps (S1, S2).** The refactor itself holds:

- **The old dispatch is gone.** `OpKind`, `OpParams`, the `switch` in `RepoOpJob`, `run_op` and `OperationWork` are removed (`git grep -nw "OpKind\|OpParams\|OperationWork" -- src` finds nothing; the `ProgressOpKind` hits are an unrelated progress enum).
- **Every operation is a typed class.** `RepositoryOperations` is down from 1 613 to 621 lines: the runner plus one-line public methods. 55 operation classes in `src/services/operations/ops/` total 1 355 lines.
- **The public API is unchanged.** The 414 test call sites compile and run as before.
- **No behaviour drift that the test can see.** The characterization test was committed first (`beb9d40`) and **never edited afterwards**, so every expected value held through all 12 refactor commits.
- **The 21 forwarding commands are removed** with correct null handling at each call site. `save_stash` is kept on purpose, as the deviations section explains.

The gaps are in the safety net, not the code: remote retry (the part the redesign changed most) is not characterized, and the coverage check is frozen to the old enum names.

## Test run

| Run | Result |
|---|---|
| Build with `-Dfatal_vala_warnings=true`; all suites except `scale` under headless Weston 2560×1440, `GSK_RENDERER=cairo`, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001` **104/105 pass.** The failure is `history_workflow` `/integration/perf_stage7_solver_and_500_rebase`: the main loop stalled for more than 50 ms during the 500-commit rebase. That is the same load-sensitive timing check that failed before Phase 3 (51 ms, 2026-12-09). Run alone it passed **3 of 3 times**, so it is a parallel-run flake, not a regression in `RebaseOp`. The build is clean. |
| `test_operation_outcomes` history | Created in `beb9d40` (Step 3.1). No later commit touches it. |
| Characterization coverage | 6 test functions, about 100 scenario rows, all 53 former `OpKind` tags covered. It pins outcome kind and status, summary, the job's title, refresh scope, `user_visible` and cancel noun, the `OperationLog` record, `can_retry_commit_without_hooks` / `can_retry_remote_op`, and askpass token issue and revoke. |

## Fix status (2026-12-14, `49f7aa2`)

All findings are fixed in `49f7aa2`. Each fix was checked against the code, and the two test fixes were also checked against the **pre-refactor** code.

| # | Status | Change | How it was verified |
|---|---|---|---|
| S1 | Fixed | New characterization rows for remote retry:<br>• suppressed or not-user-visible fetch failures record no retry<br>• a non-interactive fetch is retried interactively (`proxy.last_fetch_interactive`)<br>• a later success clears the retry state<br>• push retry keeps `commit_count`, `context_note` and force-with-lease<br>• push-delete retry<br>• pull failing at fetch, and at integrate (`NOT_FAST_FORWARD`), both retried as a full pull<br>• a suppressed pull records nothing | The **new** `test_operation_outcomes.vala` was built against **`beb9d40`**, the code before any Phase 3 refactoring, in a temporary worktree. All five area tests pass there, so the new rows describe the old behaviour, and Phase 3 preserved it. |
| S2 | Fixed | `test_all_ops_covered` scans `NOGIT_OPS_DIR` (`src/services/operations/ops/`) for `class X : RepoOp` and requires the row tags (now class names) to match **both ways**. architecture.md's recipe gained step 5, "add a characterization row". | Pointed at a copy of `ops/`: unchanged, it passes; with an extra `ProbeOp : RepoOp`, it fails with "RepoOp subclass 'ProbeOp' was not covered in characterization rows". |
| N1 | Fixed | `RepoOp.retryable_remote` (set by `FetchOp`, `PushOp`, `PushDeleteOp`) replaces calling `retry_copy () != null` on every run | Code reading |
| N2 | Fixed | The runner has no subclass checks. `RepoOp.next_commit_retry (current, outcome, err)` (overridden by `CommitOp`) and `RepoOp.retry_pull_request` (set by `PullIntegrateOp`) carry the two cases. The base `next_commit_retry` clears on success and keeps on failure, the same rules as before. | Code reading. `git grep -n " is [A-Z][a-zA-Z]*Op\b" -- src/services/operations/repository_operations.vala` finds nothing. |
| N3 | Fixed | `FetchOp.annotate` clears `refs_before`. The runner calls `annotate` on every outcome, including failure and cancel. | Code reading |
| N4 | Recorded | The plan's deviations section notes that `run_sync` had a caller | Docs |

## Should fix

### S1. Remote retry is not characterized

`retry_last_remote_op` is the code path the redesign changed most: a stored `RepoOp` plus `retry_copy ()` instead of `last_failed_remote_kind` and `_params`. The characterization test only checks the empty case (`test_operation_outcomes.vala:1625`: no failure recorded → `null`). No other test calls it. Its only caller is the Retry button (`remote_actions.vala:479`).

Reading the code, the behaviour matches the old version: same arguments in `FetchOp`, `PushOp` and `PushDeleteOp.retry_copy ()`, and pull is retried as a whole pull. But nothing would catch a future change.

**Fix:** add characterization rows that fail, then retry, for:
- **fetch:** the retry is interactive and user-visible;
- **push:** `commit_count` and `context_note` carry over into the summary and outcome;
- **push-delete;**
- **pull, failing in the fetch step;**
- **pull, failing in the integrate step:** the retry runs the full pull again;
- **state clearing:** a successful remote operation clears the retry state;
- **suppressed errors:** a failure with `suppress_all_errors`, or with `user_visible == false`, records nothing to retry.

### S2. The coverage check is frozen to the old enum names

`test_all_op_kinds_covered` compares the rows' tags with a hard-coded list of the 53 former `OpKind` names. A new `RepoOp` subclass added later doesn't appear in that list, so it can ship with no characterization row. The plan's "adding an operation" recipe (architecture.md §2) doesn't mention the test either.

**Fix:** tag rows by operation class name. Derive the expected set from the source: the test already gets paths through env vars, so pass `src/services/operations/ops/` and collect `internal class (\w+) : RepoOp` from those files. Then add a step 5 to the architecture.md recipe: "add a characterization row".

## Nits

- **N1. Retryability is tested by building a copy.** The runner calls `op.retry_copy () != null` after every operation, just to learn whether the operation is retryable. For the remote operations that allocates a fresh operation and `NetworkEnv` each time. A `virtual bool retryable` (or checking the type once) says the same without the copy.
- **N2. The runner still knows two subclasses.** `run ()` type-checks `op is CommitOp` (retry without hooks) and `op is PullIntegrateOp` (pull retry). The rest of the per-kind behaviour moved into virtual hooks. These two could as well, for example as properties `CommitRequest? retry_without_hooks_request` and `PullRequest? retry_pull_request` set on failure, so the runner has no subclass names.
- **N3. `FetchOp` keeps its refs snapshot after a failed or cancelled fetch.** `before_run` stores the full `session.refs` list. Only `success_summary` clears it. Operations stay in the job history, and a failed fetch is also kept as `last_failed_remote`, so the snapshot lives until the history is pruned. In the old code it was a local variable. Clear it unconditionally after the run, for example at the start of `annotate`.
- **N4. One mistake in my plan.** It listed `SubmoduleCommands.run_sync` as having no callers. It had one (`run_sync.begin (…)` in `submodule_actions.vala`, missed by the plan's search pattern). The implementation migrated it correctly. Nothing to do apart from recording it in the deviations section.

## What was checked and is fine

- **Runner.** `run ()` keeps the old `run_op` order exactly:
  - busy and network counters, the `started` title takeover;
  - the network environment and token, with the revoke after the job;
  - refresh rules, including refresh-on-conflict for stash conflicts;
  - head before and after, the log record, commit-hook retry state, remote retry state, suppression;
  - `operation_finished`.
- **Per-kind behaviour moved to hooks:**
  - summaries for commit, stash apply, revert, sequencer results, pull, push, push-delete and fetch;
  - `before_run` for the fetch refs snapshot;
  - `cancel_noun` for rebase, cherry-pick and revert;
  - `annotate` for discard paths, `is_commit` and remote metadata;
  - `retry_copy` with the same arguments the old `retry_last_remote_op` passed;
  - `PullIntegrateOp` keeps the `PullStatus` mapping and the `STASH_CONFLICT` throw.
- **No new references to the session or owner.** Operation objects hold only request data and results. `execute` receives the backend and session as arguments. `RepoOpJob` still holds neither the owner nor the session.
- **Forwarding-command removal.** All call sites keep the old `session.operations != null` guard. The ones that use the outcome keep `null` when there is no operations object; for example `submodule_deinit` returns `false` early, as the forward's `null` result did.
- **Docs.**
  - architecture.md §2 describes the write path and a four-step recipe.
  - refactor-plan.md marks Phase 3 implemented.
  - The plan's deviations section records the branch base, 53 kinds, `save_stash` kept, the extra caller locations, the askpass counters and the grep pattern.
