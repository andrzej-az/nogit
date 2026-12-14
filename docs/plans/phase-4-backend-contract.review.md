# Review — Phase 4: one backend contract for git and the fake

**Date:** 2026-12-14
**Plan:** [phase-4-backend-contract.md](phase-4-backend-contract.md)
**Scope:** branch `phase-4-backend-contract`, commits `ea61bb7`…`c42916c` (14 commits) on top of `10e2bf9` (Phase 3 with its review fixes). 14 files changed, +4 810 / −4 715 lines.

## Verdict

**Ready to merge after one should-fix (S1).** The phase does what it set out to do:

- **No silent defaults.** All 27 interface defaults are `abstract`. The fake now implements `log_stream`, `is_ancestor_of_any` and `object_size` truthfully. One view-model test that only worked because `is_ancestor_of_any` always said "yes" now uses a real commit, and asserts more than before.
- **One contract for both backends.** 19 scenarios, each registered for both backends (38 tests). No scenario branches on which backend it runs against, and none touches fake internals; they use only `BackendHarness`.
- **The contract catches drift.** In a temporary worktree I disabled the fake's "not fully merged" check. `/contract/cli/branches` still passed and `/contract/fake/branches` failed on `err is GitError.NOT_FULLY_MERGED`.
- **No coverage lost in the move.** Assertions went from 559 (git 355 + fake 159 + fake reads 45) to 446 (git-only 137 + contract 309, each contract assertion running twice). That drop is mostly duplicates merging. A keyword spot-check of the distinctive git behaviours the old git tests asserted (sign-off, lease, autostash, prune, unborn, renames, push-delete, error kinds, clone cancel and non-empty target, …) finds each one in the contract or in the remaining git-only tests.
- **The fake fixes are listed** in §10, with no change to demo fixtures or visual baselines.

The remaining issues are one recorded-but-unfixed divergence from git (S1), and a scope limit worth stating plainly (S2).

## Test run

| Run | Result |
|---|---|
| Build with `-Dfatal_vala_warnings=true`; all suites except `scale` under headless Weston 2560×1440, `GSK_RENDERER=cairo`, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001` | **104/104 pass.** `backend_contract` 7.9 s, `cli_operations` 13.6 s, `operation_outcomes` 0.1 s. This also covers the Phase 3 review fixes (`49f7aa2`), whose own full run was cut short by a branch switch. |
| Mutation check (temporary worktree, removed afterwards): fake `delete_branch` no longer rejects unmerged branches | Git half passes; fake half fails on the expected assertion |
| Not run | `./ci.sh --scale`. Plan §7 asked for one run to check `log_stream` timing. The scale fixture uses real git (`git fast-import`), so the fake's `log_stream` doesn't affect it; the run would only re-check the git path. |

## Fix status (2026-12-14, `41c180d`)

All findings are fixed. **Ready to merge.**

| # | Status | Change | How it was verified |
|---|---|---|---|
| S1 | Fixed | When the lease value is empty, `FakeGitBackend.push` now compares the remote branch with `refs/remotes/<remote>/<branch>`. An explicit value is parsed as an `Oid`, not compared as a string. The check only runs when the remote branch exists; a new branch is still created normally, as git does. New `contract_network_push` steps cover it: a stale empty lease is rejected with `REJECTED_NON_FF` (twice, including on a diverged branch), and after a fetch the same push is a forced update. | **Mutation check:** with the old fake lease logic restored in a temporary worktree, `/contract/cli/network_push` passes and `/contract/fake/network_push` fails on `empty_lease_fail_err is GitError.REJECTED_NON_FF` (line 2009). `test_operation_outcomes` needed no change; it passes unchanged. |
| S2 | Documented (option a) | architecture.md §6 and plan §10 say the contract covers built-from-scratch repositories, while the pre-seeded `/demo/*` fixtures keep canned `diff` and `blame` for the initial UI screens | Docs |
| N1 | Fixed | Plan §10 records the `CliBackend.is_ancestor_of_any` guard for empty and null tips | Docs |
| N2 | Fixed | `reachable ()` caches the parent map and the reachable sets per `FakeRepoState`. The cache is invalidated when the commit count or the newest commit changes. | The fake's commit list is append-only: every change is an `insert (0, …)` or seeding `add_all`, nothing removes or reorders commits, so any change alters the count. The invalidation key is sound. |
| N3 | Fixed | Plan §9 shows planned against actual sizes: contract 3 087, harness 332, fake +1 055/−95 net, about 25 fixes | Docs |
| N4 | Fixed | `stage7_review_cli_ops` renamed to `sequencer_state_and_autostash_markers` | Code |

**Test run on `41c180d`** (CI setup: headless Weston, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001`, all suites except `scale`): **103/104**. The failure is `advanced_workflow` `/integration/advanced_perf_targets` (`blame_ms < 500`). That's a timing target on the real git backend, which this commit doesn't touch. Run alone it passed **3 of 3 times**: a parallel-load flake, like the earlier stall checks.

## Should fix

### S1. The fake ignores a stale force-with-lease when no expected value is given

`CliOperations.push` (`cli_operations.vala:2063–2075`) handles an empty `force_with_lease_oid` by passing `--force-with-lease=<ref>`. Git then compares the remote branch with our remote-tracking ref, and **rejects the push if the remote moved since the last fetch**.

`FakeGitBackend.push` (`fake_git_backend.vala:5375`) handles an empty value as "force, no check". The plan's §10 records this as a compatibility choice for a `test_operation_outcomes` row. But it means the fake never rejects a stale lease in this mode, and no contract scenario covers the case, so the divergence is invisible to the suite meant to catch divergences.

**Fix:**
1. Add a contract scenario. Fetch, advance the remote from a second clone, then push with an empty lease value. Git rejects it (`REJECTED_NON_FF` or `REMOTE_REJECTED`, whichever `ErrorMapper` produces), and the fake must too.
2. In the fake, compare the remote ref with the local `refs/remotes/<remote>/<branch>` when the lease value is empty.
3. Update the `test_operation_outcomes` row so its setup leaves the tracking ref current. Record the reason in the commit message, since characterization rows are otherwise never edited.

### S2. Demo repositories keep canned `diff` and `blame`, outside the contract

Step 4.4 made `diff` and `blame` computed from trees, but only for repositories the fake builds from scratch (`st.sample_diffs.size == 0`). The `/demo/*` sample repositories keep their canned `SampleData` results. The contract only ever runs on built-from-scratch repositories. The view-model and window tests, `--demo` and the screenshots run on the sample repositories.

So "the fake is verified against git" holds for the code path the contract exercises, not for the canned results the UI tests see. For example, staging a hunk in a demo window updates status but not necessarily the canned diff. This isn't a regression, but plan §1 ("The fake can't silently drift from git") reads broader than it is.

**Fix:** either
- **(a)** say so in `docs/architecture.md` §6 and in plan §10 (demo repositories use canned `diff` and `blame` for the initial screens; the contract covers the computed path); or
- **(b)** use the canned results only until the sample repository's state first changes, then switch to the computed path.

(a) is enough for now. (b) is the natural first step if Phase 4's deferred "demo on real git" decision is revisited.

## Nits

- **N1. `CliBackend.is_ancestor_of_any` changed behaviour.** It now ignores empty or null tips instead of passing them to git (`ea61bb7`). That's a reasonable fix, but production code changed in a test-focused phase, and §10 doesn't mention it.
- **N2. The fake's `is_ancestor_of_any` is slow.** It rebuilds the whole `parents_of` map and reachable set for every tip on every call (`reachable`, `fake_git_backend.vala:1459`). The graph calls it once per commit of interest, so the cost is O(commits) per call. That's fine for demo-sized histories and irrelevant to the scale fixture (real git). A cache invalidated when the commit list changes would make it O(1) amortized.
- **N3. The plan's size estimate was far off.** The fake grew by about 1 100 lines, against "about 150 plus fixes" in §9, because of three-way merge, a bare-remote model, tree-backed diff and blame, worktree and submodule fixes. It's worth recording in §9, because Phase 4 §8 defers "demo on real git" until keeping the fake correct costs more than about one fix per feature. This phase needed about 25 distinct fixes.
- **N4. The checklist overstates the git-only tests.** Plan §6 marks *"`test_cli_operations.vala` contains only CLI-only tests"* as done. It still contains `stage7_review_cli_ops`, a grab-bag named after a milestone. Rename it by behaviour, as refactor-plan Phase 5 suggests.

## What was checked and is fine

- **`git_backend.vala`:** no `virtual` left. The three new fake methods: `log_stream` batches in 64s, honours `LogStream` pause and cancellation, and increments `log_calls` like `log`. `is_ancestor_of_any` returns `false` for unknown commits and walks real parents. `object_size` returns the blob length, or `-1` only when the object is missing.
- **`test_viewmodels` edit:** go-to-commit's cancel case now searches a real commit and asserts `CANCELLED`. It's stricter than before.
- **Harness:** the interface matches plan §5 4.2, plus `remote_url` and `remove_worktree_dir`. Scenarios compare normalized values, for example `"R old_name.txt->new name.txt"`, which also covers the rename source (`orig_path`).
- **Git-only remainder:** index lock, hooks (`pre-commit`, `commit-msg`, `pre-receive`), NUL, non-UTF-8 and E2BIG stdin limits, `init.defaultBranch`, clone depth, cancel and non-empty target, unrelated histories, fetch progress and cancel, commit-graph and untracked-cache on-disk checks, and the `.git/modules` trash guard.
- **Docs:** CONTRIBUTING.md (a new git operation needs the CLI implementation, the fake implementation and a contract scenario), architecture.md §6, refactor-plan.md, and plan §10.
