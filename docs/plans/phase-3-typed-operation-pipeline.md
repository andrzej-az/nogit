# Phase 3: typed operation pipeline

Status: **implemented** (2026-12-12). Part of [refactor-plan.md](refactor-plan.md), Phase 3. Branched directly from `phase-2-main-window-panels` (`d31fb33`) as `phase-3-typed-operations`.

## 1. Goal

When Phase 3 is done:

- **Every write operation is one small typed class.** It holds its request, its git call and its result. `OpKind`, the `OpParams` bag (`str_a`, `str_b`, `flag_a`, …) and the 240-line `switch` are gone.
- **Adding an operation** means one operation class (about 15 lines) and one 1–3 line public method on `RepositoryOperations`. Today it is four edits in `repository_operations.vala`: an enum value, `OpParams` fields, a `switch` case and the public method.
- **The public API of `RepositoryOperations` does not change.** Callers, and the 414 test call sites, stay as they are.
- **No visible change.** Titles, summaries, refresh scopes, error suppression, retry, cancellation and progress all behave exactly as today. A characterization test, written first, proves it.
- **The 22 view-model commands that only forward to `RepositoryOperations` are removed** (24 call sites, all in `src/`).

## 2. What the code does today

### 2.1 The dispatch

`src/services/operations/repository_operations.vala` has 1 613 lines:

| Part | Lines | What it is |
|---|---|---|
| `OpParams` | 59–85 | A bag of untyped fields. Each `OpKind` gives its own meaning to `str_a`, `str_b`, `str_c`, `flag_a`, `flag_b`, `index` and `oid`, plus 13 typed request slots. |
| `OpKind` | 87–141 | **52** values |
| `RepoOpJob.run` | 203–440 | One `switch` over `OpKind`: unpacks `OpParams`, calls `GitOperations`, stores results |
| `run_op` | 441–675 | Runner with **11** positional parameters (title, refresh scope, kind, params, ok summary, refresh-on-conflict, suppressed error code, suppress-all, job kind, user-visible, context note) |
| Public methods | 676–1 508 | About 60 methods. Each fills `OpParams` and calls `run_op`. |
| `retry_last_remote_op`, `attach_remote_metadata` | 1 508–1 613 | Further `switch`es over `OpKind`, driven by the stored `OpParams` |

### 2.2 Kind-specific behaviour inside the runner

`run_op` is not just plumbing. It branches on `kind` in these places, and each needs a typed home:

| Behaviour | Kinds |
|---|---|
| Snapshot refs before the job, for the summary | `FETCH` |
| `write_cancel_noun` (the "cancel the rebase?" wording) | `REBASE`, `CHERRY_PICK`, `REVERT_MANY` |
| Network environment and askpass token, revoked afterwards | all `JobKind.NETWORK` |
| Success summary | `COMMIT` ("Committed ‹sha›"), `STASH_APPLY` (pop / apply / conflicts), `REVERT` ("Reverted ‹sha›" / conflicts), `PULL_INTEGRATE`, `PUSH`, `PUSH_DELETE`, `FETCH` (which also clears `session.background_note`). Any kind with a `sequence_result` summary uses that. |
| Failure bookkeeping for "retry without hooks" | `COMMIT` (`last_failed_commit_req`) |
| Failure bookkeeping for "retry" | `FETCH`, `PUSH`, `PUSH_DELETE`, `PULL_INTEGRATE` (`last_failed_remote_kind`, `last_failed_remote_params`, `last_failed_remote_context_note`) |
| Remote metadata on the outcome (remote name, branch, force-with-lease used) | `FETCH`, `PUSH`, `PUSH_DELETE`, `PULL_INTEGRATE` |
| Outcome flags | `COMMIT` (`is_commit`), `DISCARD` (`paths_left_untracked` from `result_paths`) |

`RepoOpJob.run` itself has two special cases: `PULL_INTEGRATE` maps `PullStatus` to `OpStatus` and throws `STASH_CONFLICT`, and `DELETE_SUBMODULE_MODULES_DIR` validates and trashes the path itself, without a git call.

### 2.3 Composite and derived operations

| Method | Built from |
|---|---|
| `pull` | Runs the fetch operation, then a `PULL_INTEGRATE` job. On fetch failure it stores `last_failed_pull_req`. |
| `unstage_all` | Calls `unstage` |
| `reset` | Calls `reset_with_summary` |
| `retry_commit_without_hooks` | Calls `commit` with `no_verify` |
| `retry_last_remote_op` | Re-calls `fetch`, `push`, `push_delete` or `pull` with the stored parameters |

Nothing nests: no operation starts another while its own job runs, so per-repository serialization can't deadlock.

### 2.4 The job queue already supports typed work

`JobQueue` runs `job.run (ctx)` serially per repository for `WRITE` jobs (watcher suspended around it, one refresh afterwards) and in a separate lane for `NETWORK` jobs.

`OperationJob` already accepts an `OperationWork` object whose `execute (JobContext)` is async. **Nothing uses it** (0 references outside `operation_job.vala`). Vala has no async lambdas, which is presumably why `OpKind` exists. Async methods on small classes are allowed, though, so typed operation objects fit the language and the queue.

### 2.5 View-model commands that only forward

22 static methods in `src/viewmodels/commands/` only null-check `session.operations` and forward the call:

| Class | Methods | Call sites |
|---|---|---|
| `BranchCommands` | `rename_branch` | 1 |
| `BranchCommands` | `checkout_detached` | **0** |
| `HistoryCommands` | `execute_reset`, `execute_abort_operation`, `execute_continue_operation`, `execute_skip_operation`, `execute_resolve_conflict`, `execute_restore_conflict`, `execute_merge`, `execute_rebase`, `execute_cherry_pick`, `execute_revert_many` | 14 |
| `HistoryCommands` | `revert_commit` | **0** |
| `RemoteCommands` | `delete_remote_branch`, `delete_remote_tag` | 2 |
| `SubmoduleCommands` | `run_deinit`, `run_remove_worktree` | 2 |
| `SubmoduleCommands` | `run_sync` | **0** |
| `TagStashCommands` | `delete_tag`, `save_stash`, `apply_stash`, `drop_stash` | 5 |

Total: 24 call sites, all in `src/ui/factories/*_actions.vala`, none in tests. The other commands validate input or combine steps, and stay.

## 3. Decisions

| Topic | Decision |
|---|---|
| **Typed operations instead of a lease** | refactor-plan.md suggested a "lease" (each method calls git inline while holding a queue slot). This plan uses **operation objects** instead. They keep the work inside the queue's `job.run`, so watcher suspension, cancellation and job history stay where they are. Being values, they make retry a re-submit instead of a stored kind plus parameter bag. A lease can't express retry without async closures. |
| **Base class** | `abstract class RepoOp : GLib.Object` in `src/services/operations/repo_op.vala`. It holds the job settings (title, refresh scope, job kind, user-visible, cancel noun, refresh-on-conflict, suppressed error code, suppress-all, ok summary, context note), the network environment set by the runner, and the typed results (status, commit oid, push/pull/sequence result, server messages, result paths). |
| **Per-kind behaviour** | Virtual methods on `RepoOp`. Each has a default that does nothing, overridden only where §2.2 lists a kind: `abstract async void execute (GitOperations backend, RepositorySession session, JobContext ctx)`, `virtual void before_run (RepositorySession)`, `virtual string? success_summary (RepositorySession)`, `virtual void annotate (OpOutcome)`, `virtual RepoOp? retry_copy ()` (non-null for the four remote operations). |
| **Runner** | `private async OpOutcome run (RepoOp op)` replaces `run_op`. Its body is today's `run_op` with every `kind ==` test replaced by a call to one of those methods. `RepoOpJob` becomes a generic job holding one `RepoOp`. It still holds neither the owner nor the session, because jobs stay in the job history. |
| **Retry** | `last_failed_remote` (a `RepoOp`) replaces `last_failed_remote_kind`, `_params` and `_context_note`. `retry_last_remote_op` runs `last_failed_remote.retry_copy ()`. `last_failed_pull_req` stays, because pull is a composite of two jobs. |
| **Where operations live** | `src/services/operations/ops/`, one file per area: `index_ops.vala`, `ref_ops.vala` (branches, tags, switch), `stash_ops.vala`, `history_ops.vala` (reset, revert, merge, rebase, cherry-pick, continue/skip/abort, conflicts), `config_ops.vala` (config, remotes), `remote_ops.vala` (fetch, push, push-delete, pull-integrate), `maintenance_ops.vala` (commit-graph, maintenance, rebuild index, worktrees), `submodule_ops.vala`. Classes are `internal`, because only `RepositoryOperations` creates them. |
| **Public methods** | Keep their names, parameters and return types. Each becomes a constructor call plus `return yield run (op)`. |
| **`OperationWork` / `OperationJob.work`** | Removed: it is unused, and `RepoOp` is its typed replacement. `OperationJob` stays the base class of `RepoOpJob`. |
| **Forwarding commands** | Removed: the 22 methods in §2.5. Their 24 callers use `session.operations` directly, keeping the same null check. The three methods with no callers are deleted. |
| **Safety net** | A **characterization test**, written and committed before any refactoring. It pins, for every public method, what the fake backend produces: outcome kind, `OpStatus`, summary, title, refresh scope, log record, suppression flags, retry availability, network token revoked. |

## 4. Order of work

Each step builds and passes all suites (headless Weston, `G_DEBUG=fatal-warnings`, strict visual tolerance as in `ci.sh`), and can be committed on its own. No step changes behaviour; the characterization test proves it.

```text
3.1  characterization test of every public RepositoryOperations method   (test only)
3.2  RepoOp + generic runner, pilot: delete_tag, rebase, fetch          (old and new paths side by side)
3.3  migrate the remaining operations, one area per commit
3.4  delete OpKind, OpParams, the old switch, run_op, attach_remote_metadata, OperationWork
3.5  remove the 22 forwarding commands
3.6  docs
```

## 5. Steps

### 3.1 Characterization test

New file `tests/test_operation_outcomes.vala` in the `unit` suite. It links services and fixtures, and uses `FakeGitBackend` with a real `JobQueue`.

1. For every public method of `RepositoryOperations` (about 60), arrange the fake for the success path, and where §2.2 applies, the conflict, failure and cancel paths. Then call the method and record:
   - `OpOutcome`: `kind`, `status`, `summary`, `is_commit`, `paths_left_untracked`, `force_with_lease_used`, remote and branch metadata, `context_note`, error-suppressed and suppressed code;
   - the job in `JobCenter` / job history: `title`, `refresh_after`, `kind`, `user_visible`, `write_cancel_noun`;
   - the `OperationLog` record (title, outcome kind);
   - `can_retry_commit_without_hooks`, `can_retry_remote_op`, and what `retry_last_remote_op` runs;
   - for network operations, that the askpass token was issued and revoked (`CredentialService` test hook).
2. The expected values are **today's behaviour**. Write them out as data, one row per scenario, so a later diff reads like a table.
3. Commit with the code unchanged. The test must pass on today's implementation first.

**Check:** the new test passes 3 runs in a row (no timing sensitivity). Coverage: every `OpKind` value appears in at least one row. A small helper can check that by listing the enum while it still exists.

### 3.2 `RepoOp`, the generic runner, and a pilot

1. Add `src/services/operations/repo_op.vala` (`RepoOp`) and `src/services/operations/ops/`.
2. Add `run (RepoOp op)` and a generic `RepoOpJob` (rename the old one `LegacyOpJob` until 3.4). `run` copies `run_op` and swaps each `kind ==` branch for a virtual call:
   - `before_run`;
   - `cancel_noun`;
   - `job_kind == NETWORK`, for the network environment and token;
   - `success_summary`;
   - `annotate`;
   - the `is_commit` and retry bookkeeping, through `retry_copy () != null` and a `CommitOp` type check.
3. Migrate three operations that between them exercise every hook:
   - **`delete_tag`:** plain local write; default hooks only.
   - **`rebase`:** sequencer; progress sink, cancel noun, summary from `sequence_result`.
   - **`fetch`:** network lane, environment and token, refs snapshot in `before_run`, summary, `background_note`, retry copy, remote metadata.

**Check:** the characterization test passes, along with `test_services_operations`, `test_remote_workflow` and `test_history_workflow`.

### 3.3 Migrate by area

One commit per area. Each moves the matching `OpKind` cases into operation classes, rewrites the public methods, and leaves the old cases unused but present until 3.4.

| Area file | Operations |
|---|---|
| `index_ops.vala` | refresh index, stage, stage all, unstage, discard (result paths → `annotate`), apply patch, write index entry, commit (summary, `is_commit`, retry without hooks) |
| `ref_ops.vala` | create, switch, rename and delete branch; create and delete tag |
| `stash_ops.vala` | stash push, apply (summary for pop / apply / conflicts), drop |
| `history_ops.vala` | reset, revert (summary), merge, cherry-pick, revert many (cancel nouns), continue, skip, abort, resolve and restore conflict |
| `config_ops.vala` | set config, remote add, rename, remove, set URL |
| `remote_ops.vala` | push (summary through `RemoteSummaries.summarize_push` with the commit count, metadata, retry), push delete, pull integrate (`PullStatus` mapping, `STASH_CONFLICT`) |
| `maintenance_ops.vala` | write commit graph (progress), start maintenance, rebuild index, worktree remove and prune, test untracked cache (stays outside the queue, as today) |
| `submodule_ops.vala` | update, sync, absorb, set URL, init+update (network environment), add (network environment), deinit, remove, set branch, resolve submodule conflict, delete `.git/modules` dir (its path validation moves into `execute`) |

`pull` keeps its two-job shape: the fetch operation first, then `PullIntegrateOp`.

**Check after each commit:** the characterization test and all suites.

### 3.4 Delete the old path

Remove `OpKind`, `OpParams`, the old `RepoOpJob` switch (`LegacyOpJob`), `run_op`, `attach_remote_metadata`, the `OpKind` `switch` in `retry_last_remote_op`, and the `last_failed_remote_kind`, `_params` and `_context_note` fields. Also remove `OperationWork` and `OperationJob.work` (`operation_job.vala`).

**Check:** `git grep -n "OpKind\|OpParams\|OperationWork" -- src` returns nothing. `repository_operations.vala` should be about 600 lines (runner, state, about 60 short public methods), with the operations in `ops/`, about 900 lines in total.

### 3.5 Remove the forwarding commands

Delete the 22 methods in §2.5. At each of the 24 call sites in `src/ui/factories/*_actions.vala`:

```vala
// before
yield TagStashCommands.delete_tag (session, name);
// after
if (session.operations != null) {
    yield session.operations.delete_tag (name);
}
```

Callers that use the returned `OpOutcome?` keep doing so: today's forwards return `null` when `session.operations == null`, and the guarded call preserves that. Commands that validate or combine steps (for example `TagStashCommands.create_tag` and `save_stash` input trimming, `GitFlowCommands`, most of `SubmoduleCommands` and `RemoteCommands`) stay.

**Check:** `test_window_instantiation` (branch, tag, stash and history menus), `test_history_workflow`, `test_submodule_workflow`, `test_remote_workflow`.

### 3.6 Docs

- `docs/architecture.md` §2 *Write path*: `RepositoryOperations` runs typed `RepoOp`s; how to add one, in four lines.
- `docs/plans/refactor-plan.md` Phase 3: link this file, and note the switch from the lease idea to operation objects (§3).
- This plan: status implemented, with a deviations section.

## 6. How to verify the whole phase

- [ ] The characterization test passes after every step, and its expected values are unchanged from 3.1. Any edit to an expected value needs a reason in the commit message.
- [ ] All suites pass the way `ci.sh` runs them: headless Weston, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001`.
- [ ] `git grep -n "OpKind\|OpParams\|OperationWork" -- src` returns nothing.
- [ ] Manual smoke test in `--demo`: commit (and retry without hooks after a failing hook), push with a rejected lease and retry, pull with an autostash conflict, rebase with conflicts and Abort, stash pop with conflicts, delete a submodule's `.git/modules` dir.

## 7. Risks

| Risk | Mitigation |
|---|---|
| A summary, refresh scope or suppression flag changes by accident | The characterization test (3.1) pins them for every public method, before any change |
| An operation object keeps the session or `RepositoryOperations` alive through the job history | `RepoOp` holds only request data and results, like today's `RepoOpJob` and `OpParams`. `execute` receives the backend and session as arguments. `test_services_operations` `/services/session_freed_after_operations` covers this. |
| Retry re-runs with different settings | `retry_copy ()` copies the request and context note and resets the results. The characterization test checks what `retry_last_remote_op` runs for each remote kind. |
| Network token not revoked on an error path | The runner keeps today's `try`/`finally`-style revoke. The characterization test asserts the revoke on success, failure and cancel. |
| Vala async virtual methods in an abstract class | Supported in Vala 0.56. The pilot (3.2) proves it on all three hook shapes before the bulk migration. |
| Two commits in flight change `last_failed_commit_req` in a different order | Writes are serialized per repository and the runner updates the field at the same point as today. No change in ordering. |

## 8. Out of scope

- Changing `GitOperations` / `GitBackend` (Phase 4).
- Shrinking `FakeGitBackend` (Phase 4). This phase only uses it in the characterization test.
- Operations outside `RepositoryOperations`. `WorktreeWriter` (editor saves) and `CredentialService` already have their own typed APIs.
- New user-facing behaviour.

## 9. Size

| | Lines |
|---|---|
| Deleted from `repository_operations.vala` (`OpKind`, `OpParams`, the `switch`, `run_op`'s kind branches, metadata and retry `switch`es, `OpParams` filling in the public methods) | about 1 000 |
| Added: `repo_op.vala`, generic runner, `ops/*.vala` | about 1 000 (about 55 classes of 10–25 lines) |
| Deleted: forwarding commands; `OperationWork` | about 180 |
| Added: characterization test | about 700 |
| Call sites changed | 24 (forwarding commands). The public API is unchanged. |

The line count stays roughly even; the gain is structure. Each operation is typed and self-contained, and adding one touches one class and one public method instead of four places in a 1 600-line file.

## Deviations from plan

- **Branch base:** Branched `phase-3-typed-operations` directly from `phase-2-main-window-panels` (`d31fb33`) rather than `main`.
- **53 `OpKind` values:** `RepositoryOperations` actually defined 53 `OpKind` enum members (not 52). `tests/test_operation_outcomes.vala` characterizes all 53 tags and every public `RepositoryOperations` method.
- **Kept `TagStashCommands.save_stash`:** §2.5 listed `TagStashCommands.save_stash` among forwarding commands, whereas §5.3.5 noted its input trimming stays. `save_stash` trims `raw_message` before calling `ops.stash_push`, so it was kept per §5.3.5 and the remaining 21 forwarding methods were removed.
- **Additional Step 3.5 caller locations:** Direct forwarding call sites also existed in `src/ui/factories/operation_feedback.vala`, `src/ui/views/dialogs/commit_dialog_view.vala`, `src/ui/views/dialogs/workflow_dialog_view.vala`, `src/viewmodels/tools/conflict_solver_vm.vala`, `tests/test_submodule_workflow.vala`, and `tests/test_viewmodels.vala`, and were migrated to `session.operations` alongside `src/ui/factories/*_actions.vala`. Also note that §2.5 listed `SubmoduleCommands.run_sync` as unused, whereas `src/ui/factories/submodule_actions.vala` had one call site that was migrated in Step 3.5.
- **Step 3.1 supporting testability changes:** Added read-only counter properties (`active_token_count`, `total_tokens_issued`, `total_tokens_revoked`) to `AskpassServer` (`src/services/auth/askpass_server.vala`) and wired `operation_outcomes` in `tests/meson.build` so characterization tests can assert askpass token issue/revoke behaviour.
- **Grep check note:** `ProgressOpKind` in `src/git/parsers/progress_parser.vala` and `src/git/cli/cli_operations.vala` is an unrelated progress-parser enum, so the clean check uses word boundaries (`git grep -n "\bOpKind\b\|\bOpParams\b\|\bOperationWork\b" -- src`).
