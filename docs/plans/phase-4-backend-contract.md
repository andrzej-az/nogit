# Phase 4: one backend contract for git and the fake

Status: **implemented** (2026-12-14). Part of [refactor-plan.md](refactor-plan.md), Phase 4. Starts after `phase-3-typed-operations` is merged, including its review items S1 and S2.

## 1. Goal

When Phase 4 is done:

- **The fake can't silently drift from git.** The scenarios that today exist twice, once in `test_cli_operations` against real git and once in `test_fake_operations` against `FakeGitBackend`, become **one contract suite**. It runs every scenario against both backends, and any difference fails.
- **No silent defaults.** Every `GitBackend` and `GitOperations` method is `abstract`, so an implementation that forgets one fails to compile instead of quietly doing nothing.
- **`FakeGitBackend` stays the in-memory model.** It keeps serving `--demo`, `--render-all`, the visual baselines and the view-model and window tests, but now it is checked against git.
- **Smaller test code.** About 3 800 lines of mirrored tests go: `test_fake_operations` and `test_fake_backend` entirely, and the mirrored half of `test_cli_operations`. A shared harness and contract of about 2 300 lines replaces them (§9).

## 2. What the code does today

### 2.1 Interface defaults

`src/git/git_backend.vala` has **27** methods with a default body instead of `abstract`: 12 on `GitBackend` and 15 on `GitOperations`. Several defaults return a plausible answer rather than failing: `is_ancestor_of_any` returns `true`, `test_untracked_cache` returns `true`, `object_size` returns `-1`, and the write operations do nothing.

What each implementation relies on:

| Implementation | Defaults it relies on |
|---|---|
| `CliBackend` | none |
| `CliOperations` | none |
| `CachedGitBackend` | none |
| `tests/test_operation_outcomes.vala` `ProxyGitOperations` | to be checked when made abstract (it forwards to the fake) |
| **`FakeGitBackend`** | **`log_stream`, `is_ancestor_of_any`, `object_size`** |

So the fake answers `is_ancestor_of_any` with `true` for any commit and tips. The graph's "already merged" decisions and the uncommitted-changes logic use that method.

### 2.2 The fake is load-bearing

`src/fixtures/fake_git_backend.vala` is 5 515 lines and implements 92 methods: a full in-memory git with index, commits, branches, stashes, a remote model, sequencer and submodules. Tests depend on its **write semantics**, not just canned answers:

| Test | Operation calls | Direct use of fake internals (`primary_state`, `fail_next`, `rebuild_status`, …) |
|---|---|---|
| `test_operation_outcomes` (Phase 3) | 207 | 34 |
| `test_viewmodels` | 118 | 186 |
| `test_window_instantiation` | 19 | 63 |
| `test_services_operations` | 29 | 28 |
| `test_repository_switching`, `test_session`, `test_jobs` | 2 | 18 |

`--demo`, `--render-all` and all 27 visual baselines render from it too (`DemoServices`, `Navigator.demo_session_sync`).

**So replacing it with a thin stub, as refactor-plan.md suggested, is the wrong move for now.** Most of `test_viewmodels` and the characterization test would have to be rewritten against real git, and every main-window baseline would change: real commit hashes, real dates, real ahead/behind counts. The cost is in making the fake trustworthy, not in removing it.

### 2.3 The same scenarios are tested twice

`test_fake_operations` (1 723 lines, 17 tests) mirrors `test_cli_operations` (3 888 lines, 32 tests) scenario for scenario:

| Fake test | CLI twin |
|---|---|
| `branch_operations` | `branch_operations_cli` |
| `tags_and_stashes` | `tags_and_stashes_cli` |
| `reset_revert_abort_and_recyclable` | `reset_revert_abort_and_recyclable_cli` |
| `config_remotes_and_init` | `config_remotes_and_init_cli` |
| `fetch_remote_model`, `push_modes_and_deletes`, `pull_ff_and_merge_modes`, `clone_adds_repository` | `fetch_*_cli`, `push_*`, `pull_*`, `clone_*` |
| `stage7_merge_rebase_cherry_pick_revert_and_conflicts` | `stage7_merge_rebase_cherry_pick_revert_and_conflicts` |
| `interactive_rebase` | `interactive_rebase` |
| `stage8_worktree_and_global_config` | `stage8_worktree_and_global_config_cli` |
| `stage_unstage_discard`, `apply_patch_*`, `commit_*`, `write_index_entry_*`, `refresh_index_and_state` | `stage_unstage_renames_*`, `patch_builder_real_git_apply`, `commit_request_semantics`, `write_index_entry_*`, `noop_refresh_and_write_env` |

The two sides use different setup code and assert different things, so they can disagree without either test failing. `test_fake_backend` (264 lines) does the same for reads.

About half of `test_cli_operations` has no fake twin, on purpose. These test real-git behaviour the fake doesn't model, and they stay CLI-only:
- stdin special paths, index-lock retry, hook failures, non-UTF-8 patches;
- CRLF and filters, `write_does_not_break_reads_in_flight`;
- `stage_6000_files_no_main_loop_stall`, the askpass environment, clone cancel and validation.

### 2.4 `CachedGitBackend`

Of its 35 interface methods, 31 only forward to `inner`. Real caching covers `commit_details`, `diff`, `blame` and `read_blob` (plus `close`). That costs one line per new read method, and it is the only wrapper, so this phase leaves it alone (see §8).

## 3. Decisions

| Topic | Decision |
|---|---|
| **Fate of the fake** | **Keep it** as the in-memory model; make it verified, not smaller (§2.2). Revisit "demo on a real temporary git repository" only if the contract suite shows the fake is costly to keep correct (§8). |
| **Interface defaults** | All 27 become `abstract`. The fake gets real implementations of `log_stream` (stream over its commit list, honouring `LogStream` back-pressure), `is_ancestor_of_any` (a walk over its commit graph) and `object_size` (blob length). `ProxyGitOperations` forwards whatever it doesn't override. |
| **Contract suite shape** | Scenarios are written once against a small `BackendHarness`. Two harnesses: `CliHarness` (temporary repository through `RepoBuilder`; remotes are bare repositories in the same temporary directory) and `FakeHarness` (`FakeGitBackend`, starting empty). Each scenario runs as `/contract/cli/<name>` and `/contract/fake/<name>`. |
| **How scenarios set up state** | Through `GitOperations` calls (`init`, `stage`, `commit`, `create_branch`, `remote_add`, …) plus one harness primitive, `write_file (path, bytes)`, which writes to disk for CLI and to `worktree_files` for the fake. No fake internals in contract scenarios. |
| **How scenarios check state** | Through `GitBackend` reads (`status`, `refs`, `log`, `stashes`, `reflog`, `config`, `diff`, `conflicts`, `worktrees`, `submodules`), compared as normalized values: paths, statuses, ref names, subjects and parent counts, not commit hashes or dates, which differ by design. |
| **When git and the fake disagree** | Git is the reference. Fix the fake in the same commit as the scenario, and list each fix in the deviations section. If the fake can't reasonably model something (hooks, locks, encodings), the scenario is CLI-only and says why. |
| **Where it lives** | `tests/support/backend_harness.vala` (interface and two implementations), `tests/test_backend_contract.vala` (scenarios). One executable in the `git` suite, because the CLI half needs git. |
| **Old tests** | Delete `test_fake_operations` and `test_fake_backend` once their scenarios are in the contract. Move the mirrored half of `test_cli_operations` into the contract; keep the CLI-only half (§2.3). |
| **Splitting `fake_git_backend.vala`** | Not in this phase. Vala has no partial classes, so splitting a 5 500-line class means extracting collaborators (remote model, sequencer, submodules) — a design change that should come after the contract suite exists to protect it (§8). |

## 4. Order of work

Each step builds and passes all suites the way `ci.sh` runs them (headless Weston, `G_DEBUG=fatal-warnings`, `NOGIT_VISUAL_MAX_DIFF=0.0001`). Steps 4.3–4.5 can change what the fake returns; each such change is a fake fix with a contract scenario, and any visual or view-model test it affects is updated in the same commit, with the reason.

```text
4.1  make the 27 interface defaults abstract; give the fake its 3 missing methods
4.2  BackendHarness + CliHarness + FakeHarness; pilot scenario (branches)
4.3  move the mirrored write scenarios into the contract, one area per commit
4.4  move the read scenarios (test_fake_backend) into the contract
4.5  delete the replaced tests; trim test_cli_operations to its CLI-only half
4.6  docs
```

## 5. Steps

### 4.1 No silent defaults

1. In `src/git/git_backend.vala`, change the 27 `virtual` methods to `abstract` and delete their bodies.
2. `FakeGitBackend`:
   - `log_stream`: yield batches from the same commit list `log` uses, and wait on `LogStream.wait_resumed` between batches like `CliBackend` does.
   - `is_ancestor_of_any`: breadth-first walk from each tip over the fake's parent links.
   - `object_size`: length of the blob bytes for the spec (`-1` only if the object doesn't exist).
3. `ProxyGitOperations` (`test_operation_outcomes.vala`): add forwards for any method it now must implement.
4. Unit tests for the three new fake methods in `test_fake_backend` (moved into the contract in 4.4).

**Check:** build with fatal Vala warnings. `test_viewmodels` (graph "merged into" decisions), `test_window_instantiation` (graph working-tree row) and the visual suite. If `is_ancestor_of_any` returning real answers changes a demo screen, that's the fake becoming honest: re-baseline in its own commit, after checking it against what git would show for the same history.

### 4.2 Harness and pilot

1. `tests/support/backend_harness.vala`:
   ```vala
   public interface BackendHarness : GLib.Object {
       public abstract string name { get; }                 // "cli" or "fake"
       public abstract GitBackend backend { get; }
       public abstract GitOperations ops { get; }
       public abstract async RepoInfo create_repo (string branch = "main") throws Error;
       public abstract async RepoInfo create_bare_remote (string name) throws Error;
       public abstract void write_file (RepoInfo r, string path, string content);
       public abstract void delete_file (RepoInfo r, string path);
       public abstract void cleanup ();
   }
   ```
   `CliHarness` wraps `RepoBuilder` and a temporary directory with a fixed identity, dates through `GIT_AUTHOR_DATE` and `GIT_COMMITTER_DATE`, and `core.autocrlf=false`. `FakeHarness` creates a `FakeGitBackend` with no sample seeding.
2. Shared helpers: `commit_file (h, r, path, content, message)`, and normalizers such as `status_set (snapshot)` → `"M path"`, `"A path"`, … and `ref_names (refs)`.
3. `tests/test_backend_contract.vala`, a pilot scenario **branches**: create, switch, rename, delete (merged and unmerged, with `force`), checking refs and HEAD after each step. It is registered twice, once per harness.
4. Add the executable to `tests/meson.build`, suite `git`.

**Check:** both `/contract/cli/branches` and `/contract/fake/branches` pass, and a deliberately broken fake (for example, rename not moving HEAD) makes only the fake run fail.

### 4.3 Move the mirrored write scenarios

One commit per area. Each adds contract scenarios and deletes the twin tests they replace (§2.3).

| # | Area | Scenarios |
|---|---|---|
| 1 | Index | stage, unstage, discard (including new files kept), apply patch forward and reverse, write index entry (mode and conflict), refresh index |
| 2 | Commit | commit with message only, amend, only-paths, unborn branch, `no_verify` flag accepted |
| 3 | Refs and stash | tags (lightweight, annotated, delete), stash push (untracked, keep-index), apply, pop, drop with expected oid |
| 4 | History | reset soft/mixed/hard, revert, abort, recyclable commits |
| 5 | Sequencer | merge (ff, no-ff, conflict), rebase (clean, conflict, continue, skip, abort), cherry-pick, revert many, interactive rebase plan |
| 6 | Config and remotes | set/unset config, remote add, rename, remove and set-url; init |
| 7 | Network | fetch (new, updated, deleted with prune), push (ff, rejected, force-with-lease, set-upstream, delete), pull (ff-only, merge, rebase, autostash conflict), clone. Remotes are local bare repositories for CLI and the fake's remote model for the fake. |
| 8 | Worktrees and global config | worktree add, remove, prune; global config through `set_global_config` |
| 9 | Submodules | add, init+update, sync, set URL, set branch, deinit, remove, resolve submodule conflict (CLI side uses local bare repositories as submodule origins) |

For each area: run both harnesses, list every assertion where the fake differed from git, fix the fake, and record the fix (deviations section). If a fake fix changes what a view-model or window test sees, update that test in the same commit and say why.

**Check after each commit:** the contract suite, `test_viewmodels`, `test_window_instantiation`, `test_operation_outcomes`, the visual suite.

### 4.4 Read scenarios

Move `test_fake_backend` (264 lines) into contract read scenarios: `status` (porcelain v2 cases the fake models), `refs`, `log` and `log_stream` (order, parents, ref decorations), `commit_details`, `diff` (text, binary, rename), `blame`, `stashes`, `reflog`, `config`, `conflicts`, `worktrees`, `submodules`, `is_ancestor_of_any`, `object_size`, `count_range`. Delete `test_fake_backend`.

### 4.5 Delete the replaced tests

- **Delete:** `tests/test_fake_operations.vala` and its `meson.build` entry.
- **Shrink `tests/test_cli_operations.vala`** to the CLI-only tests (§2.3), with a header comment pointing at the contract suite for shared behaviour.
- **Check:** `git grep -n "fake_ops/\|/fixtures/fake_backend"` returns nothing.

### 4.6 Docs

- `docs/architecture.md` §6 *Testing pyramid*: add the contract row ("one scenario, two backends"), and say the fake is verified against git.
- `CONTRIBUTING.md`: adding a `GitOperations` method means CLI implementation, fake implementation, and one contract scenario.
- `refactor-plan.md` Phase 4: link this file, and record the decision to keep the fake (§2.2).
- This plan: status implemented, with a deviations section that lists every fake fix.

## 6. How to verify the whole phase

- [x] `git grep -n "public virtual async" -- src/git/git_backend.vala` returns nothing.
- [x] Every scenario in `test_backend_contract` passes for both `cli` and `fake`, except CLI-only scenarios, which are marked as such with a reason.
- [x] The view-model, window, characterization and visual suites pass. Every change to their expectations or baselines is explained by a listed fake fix.
- [x] `test_fake_operations.vala` and `test_fake_backend.vala` are gone. `test_cli_operations.vala` contains only CLI-only tests.
- [x] Mirrored fake tests deleted (`test_fake_operations.vala`, `test_fake_backend.vala`, and mirrored tests in `test_cli_operations.vala`) and replaced by `backend_harness.vala` and `test_backend_contract.vala`.

## 7. Risks

| Risk | Mitigation |
|---|---|
| Fixing the fake changes demo data, so visual baselines and view-model expectations move | Each fix is its own commit, together with the contract scenario that proves git behaves that way. Re-baseline only those screens, after an eye check. |
| CLI and fake disagree on details that don't matter (hashes, dates, ordering of equal items) | Compare normalized values (§3). Sort where git doesn't define an order. |
| The CLI half of the contract is slow (many temporary repositories) | One repository per scenario, not per assertion. The `git` suite already has 60–240 s timeouts. Measure after 4.3 and split the executable if it passes about 60 s. |
| Network scenarios depend on the environment | Remotes are local bare repositories (`file://`), and the askpass environment is the same as in `test_cli_operations`. No network access. |
| `log_stream` in the fake changes graph-loading timing in view-model tests | It follows `CliBackend`'s batching. `test_viewmodels`' graph tests and the 100 000-commit scale fixture check it (run `./ci.sh --scale` once). |

## 8. Out of scope and deferred

- **Demo on a real temporary git repository** (instead of the fake). Deferred: the cost (rewriting about 300 test interactions in §2.2 and re-baselining every main screen) is high, and the contract suite removes the main reason for it, which is fake drift. Reconsider if, after this phase, keeping the fake correct costs more than about one fix per new feature.
- **Splitting `fake_git_backend.vala`** into collaborators (remote model, sequencer, submodules). Do it after this phase, with the contract suite as the safety net. The same applies to splitting `cli_operations.vala` (refactor-plan.md Phase 6).
- **`CachedGitBackend` forwarding** (31 one-line forwards). Leave it until a second wrapper appears; then a `ForwardingGitBackend` base class pays off.
- Phase 3's open review items S1 and S2 belong to Phase 3 and should be closed before this phase starts.

## 9. Size (planned vs. actual)

| | Planned | Actual |
|---|---|---|
| Deleted: `test_fake_operations.vala`, `test_fake_backend.vala` | about 2 000 | 1 987 (1 723 + 264) |
| Deleted: mirrored half of `test_cli_operations.vala` | about 1 800 | ~2 209 net |
| Added: `backend_harness.vala` | about 400 | 332 |
| Added: `test_backend_contract.vala` | about 1 900 | 3 087 |
| Changed: `git_backend.vala` (27 defaults → abstract), `fake_git_backend.vala` (3 methods plus ~25 parity fixes: three-way merge, bare-remote model, tree-backed diff/blame, worktrees, submodules, lease check, reachability cache) | about 150, plus the fixes | +1 055 / −95 net in `fake_git_backend.vala`; 118 lines touched in `git_backend.vala` |

## 10. Deviations and fake fixes

All `FakeGitBackend` parity fixes landed alongside their contract scenarios, with zero changes required to demo fixtures or visual baselines:

- **Step 4.1 — Abstract interfaces, missing reads & `CliBackend` guard (`ea61bb7`):** Converted all 27 `GitBackend` and `GitOperations` methods to `abstract` and implemented `log_stream`, `is_ancestor_of_any`, and `object_size` in `FakeGitBackend`. Also updated `CliBackend.is_ancestor_of_any` to filter out null/empty entries in `tips` before invoking `git for-each-ref` / `git merge-base`.
- **Step 4.3 (1/9) — Index status & rename detection (`60769a4`):** Fixed `FakeRepoState.rebuild_status` to represent untracked entries as `index_status == UNMODIFIED` + `worktree_status == UNTRACKED` (matching porcelain v2) and detect staged `RENAMED` entries.
- **Step 4.3 (5/9) — Sequencer three-way merge (`663ff0d`):** Added line-level LCS `three_way_merge_text` in `three_way_merge_into_state`, `restore_conflict`, and `conflict_base_regions` so non-overlapping hunks auto-merge cleanly while overlapping hunks produce git-style conflict markers.
- **Step 4.3 (7/9) — Network, bare remotes, pull/rebase (`c5235bd` + review fix S1):** Added `init_bare`, URL-based remote state resolution (`resolve_state_by_url` / `resolve_remote_state`), `commit_trees`/`file_modes` propagation in `merge_commits_from`, skip-merges in `collect_rebase_dfs`, fast-forward `rebase`, sequencer cleanup before `pop_fake_autostash` in `run_fake_sequence`, tree-backed `pull_integrate` delegating to `merge`/`rebase` (preserving `CONFLICTS` and `AUTOSTASH_CONFLICT`), `clone` from local fake bare remotes, and `FakeHarness.create_bare_remote` via `init_bare`. On review fix (S1), `FakeGitBackend.push` now checks local `refs/remotes/<remote>/<branch>` when `force_with_lease_oid == ""` instead of allowing an unchecked force, matching `git push --force-with-lease=<ref>`.
- **Step 4.3 (8/9) — Worktrees (`a6e4b2e`):** Initialized `worktrees` and `dirty_worktree_paths` in `FakeRepoState.empty_initialized`, registered linked `FakeRepoState` instances in `worktree_add`, and checked linked worktree dirtiness in `worktree_remove`.
- **Step 4.3 (9/9) — Submodules (`0a98d9a`):** Synced `"160000"` gitlink bytes in `stage`/`stage_all` via `sync_submodule_worktree_oid`, avoided text conflict markers on `"160000"` gitlinks, kept `.gitmodules` in `worktree_files` across `submodule_set_url`/`submodule_set_branch`/`submodule_remove`, kept `active_url` unchanged until `submodule_sync`, updated `apply_fake_submodule_update` for `REMOTE_CHECKOUT`/`RECORDED` and post-`deinit` re-init, added `sync_submodule_recorded_oids` on `commit`/`apply_checkout`, supported cloning local fake remotes in `submodule_add`, and implemented `resolve_submodule_conflict` checkout + conflict clearing.
- **Step 4.4 — Tree-backed `diff`, `blame` & reachability cache (`8432855` + review fix S2/N2):** Added `diff_between_trees` (`COMMIT` and `RANGE`) and status-driven working-tree/index diff synthesis in `FakeGitBackend.diff`, and line-attribution `FakeGitBackend.blame` for tracked files on dynamically created repositories (`st.sample_diffs.size == 0`). **Scope limit (S2):** pre-seeded `/demo/*` sample repositories (`st.sample_diffs.size > 0`) keep their canned `SampleData` `diff` and `blame` outputs for initial demo/UI/visual screens, so the contract covers the computed path rather than those canned `/demo/*` initial screens. Also added per-repo cached parent-map / tip reachability in `FakeRepoState` (invalidated when `st.commits` changes) so repeated `is_ancestor_of_any` / range lookups are O(1) amortized (N2).
- **CLI-only coverage retained outside the contract (review fix N4):** Index lock retry, git hooks (`pre-commit`, `commit-msg`, `pre-receive`), literal NUL/non-UTF-8/E2BIG `--stdin` limits, `GIT_CONFIG_GLOBAL` `init.defaultBranch`, `clone --depth`/cancellation, orphan unrelated histories, `fetch` progress/cancellation, `write_commit_graph`/`test_untracked_cache` on-disk checks, `.git/modules/` GIO Trash safety guard, and CLI sequencer/autostash marker tests (`test_sequencer_state_and_autostash_markers_cli`) remain in `tests/test_cli_operations.vala`.
