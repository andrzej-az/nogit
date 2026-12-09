# Review — Stage 9: Submodules

**Date:** 2026-12-08, re-reviewed 2026-12-09
**Plan:** [stage-9-submodules.md](stage-9-submodules.md)
**Scope:** the uncommitted tree on top of `6f5ebe0` (Stage 10, committed). Everything in the diff
belongs to this stage: 97 files, about 8 900 lines added.

## Verdict

**Re-review 2026-12-09: ready to mark done.** All four blocking findings and should-fix 5–10 are
fixed. Probes P1–P7 now pass on real repositories, and the new tests drive the same entry points
the UI uses. The original and re-review nits are also fixed (the Fetch-dialog nit doesn't apply,
because there is no Fetch dialog). See [Re-review nits](#re-review-nits-fixed-2026-12-09).

The original review (2026-12-08, verdict "not ready") is kept below for reference. Each finding
now has a status line in [Fix verification](#fix-verification-2026-12-09).

## Test run

| Run | Result |
|---|---|
| `./ci.sh --headless --keep` (2026-12-09, after the nit fixes) | **73/73**, plus 5/5 packaging and i18n. "CI passed". `submodule_workflow` 18.7 s (now 6 tests). `po/nogit.pot` regenerated. |
| `./ci.sh --headless --keep` (2026-12-09, first re-review) | 73/73 plus 5/5. |
| Probe P1–P7 re-run (2026-12-09) | Same fixture as before (parent → `libA` with nested `nested`, and `libB`; `file://` remotes). Each probe uses the fixed call shapes. Results below. |
| `./ci.sh --headless --keep` (2026-12-08) | 73/73 plus 5/5, before the fixes. |
| `git merge` / `git rebase` with `submodule.recurse=true` (git 2.56.1) | Neither moves a submodule, so the pull flow (fetch, then merge or rebase) leaves all submodule moves to NoGit's guarded post-pull update. |

Not checked: the changed baseline images (not inspected by eye), and the §7 manual checklist
(deferred to host QA in §8).

## Fix verification (2026-12-09)

| # | Fix | Evidence |
|---|---|---|
| 1 | `SubmoduleUpdateRequest` (paths, init, recursive, mode, jobs, interactive) replaces the positional booleans on `RepositoryOperations.submodule_init_update`. `run_init_update` takes `init`, `recursive` and a `SubmoduleUpdateMode`. All call sites (menu actions, panel rows, Settings tab and view model, banner, card, Conflict Solver, discard) were converted. The fake backend records `init=…:recursive=…:mode=…`. | **P1:** update-to-remote reaches the remote tip. **P2:** Init All initialises `libA/nested`. Tests: `submodule_workflow` drives update-to-remote through `SubmoduleCommands`, and `viewmodels` asserts the recorded flags. |
| 2 | The unguarded post-pull update was removed from `RepositoryOperations.pull`. `RemoteActions.execute_pull_flow` snapshots the recorded commits, pulls, then runs `update_with_guard_kind (SWITCH_OR_PULL)` only for initialised, unstaged submodules whose pointer changed and that no longer match. Switch with `submodule.recurse=true` runs `plan_recursive_switch_guard`, which looks only at submodules the target changes, before `switch_to`. | **P6:** after the pull, `libB` keeps its detached local commit, the changed list is `[libB]`, and the guard flags it. **P6b:** in a clean clone, the guard passes and the update moves `libB` to the new recorded commit. Tests: `submodule_workflow/probes_pull_switch_guard_and_perf` (pull and switch, and a user-moved `libA` left alone). |
| 3 | The card's Initialise button calls `SubmoduleChangeViewModel.init_submodule` (`init = true`). | **P3:** `libB/.git` is created. Tested in `submodule_workflow` and `viewmodels`. |
| 4 | `for-each-ref` now prints `%(symref)`, and symrefs and `*/HEAD` are skipped. | **P4:** `libA`, `libA/nested` and `libB` are labelled `origin/main`. `cli_backend` test with `remote set-head -a`. |
| 5 | Also matches "did not contain … direct fetching of that commit failed" and "upload-pack: not our ref", and takes the path from `submodule path '…'`. | **P5:** `NOT_FOUND`, "The parent records commit 46b1bc4 for 'libB', which the submodule's remote doesn't have. Was it pushed?" There is a fixture in `cli_backend`. (See re-review nit about the trailing text.) |
| 6 | The recursive step after `submodule add` passes `protocol.file.allow=always` only if the repository's own config allows it. | Test: without the config, the outer `file://` add succeeds and the nested `file://` clone is refused. |
| 7 | Deleting `.git/modules/<name>` is now a `RepositoryOperations` job (`DELETE_SUBMODULE_MODULES_DIR`) through `TrashService`, with a containment check. A trash failure asks "Can't Move to Trash — Delete Permanently?", and a cancel deletes nothing. `CliOperations.submodule_remove` also throws instead of hard-deleting. The confirmation lists unpushed branches (`submodule_unpushed_branches`) and detached-only commits. | Tests in `cli_operations` (trash fails on /tmp and the folder survives), `cli_backend` (unpushed `local-wip`), and `submodule_workflow`. |
| 8 | The banner shows "Submodule 'x' isn't initialised" / "%d submodules aren't initialised" with an **Initialise** button (recursive init) after out-of-sync cases. Ignore is remembered per path until the submodule is initialised. | Tests in `viewmodels` and `submodule_workflow`. |
| 9 | The tree is re-read only for SUBMODULES, HEAD and CONFIG scopes, or when `.gitmodules` changes (mtime or existence). STATUS-only refreshes patch `flags` from the status entries. | **P7:** STATUS refresh 18.8 ms with **0** `submodules()` calls (was 58.6 ms for the read alone), and `libA` turns dirty. Test counts `CliBackend.submodule_read_count`. |
| 10 | Discard on submodule rows asks "Update Submodule 'x' to Recorded Commit?" and names the commit. A staged pointer is unstaged first, then the guarded update runs. | Test: stage, discard, and `libB` is back at the commit recorded in HEAD. |

**Original nits:** banner wording and `ngettext` fixed; one shared auto-update coordinator per
repository (no duplicate runs across windows); the "Update All" guard checks only out-of-sync
submodules; Settings and panel state labels go through `_()`; `read_index_gitlinks` prefers stage
0, then 2, then 1, never 3; the Add dialog rejects paths matched by `.gitignore`
(`check-ignore --no-index`); the agent worktree init gets a `NetworkEnv` and revokes its askpass
token; the Conflict Solver stages first and reports a failed checkout separately. The Fetch-dialog
nit doesn't apply (see below).

## Re-review nits (fixed 2026-12-09)

- **Fetch dialog:** not applicable. NoGit has no Fetch dialog; fetching is done through
  `repo.fetch`, `fetch_all` and `fetch_remote`, which already follow `submodule.recurse` /
  `fetch.recurseSubmodules` (`RemoteCommands.should_recurse_submodules`). The plan's "Pull and
  Fetch dialogs" line describes a dialog that doesn't exist; Clone and Pull have the box.
- **Post-pull update outside the UI flow:** new `SubmoduleCommands.update_after_pull_unattended`
  updates only the changed submodules the guard finds safe, and leaves risky ones for the sync
  banner. `RemoteCommands.sync` and `PullDialogViewModel.pull` call it; `RemoteActions` keeps
  the interactive guard.
- **P5 message tail:** the detail is now the explanatory stderr line ("Fetched in submodule path
  'libB', but it did not contain … Direct fetching of that commit failed."), without the `fatal:`
  prefix, instead of git's first line. `cli_backend` test with git 2.56's full stderr.
- **Git-flow finish:** `run_steps` runs `plan_recursive_switch_guard` before each switch when
  `submodule.recurse=true`. On risk it stops with a message naming the submodules; HEAD and the
  saved finish state stay put, so the finish can be resumed. (`git_flow_commands.vala` was added to
  `POTFILES.in` for the new `_()` string.)
- **Embedded `.git` submodules:** correction to the original note: the work-tree monitor skips
  nested repositories, so a commit inside one raised no refresh at all. `RepositoryWatcher.
  watch_embedded_git_dirs` now watches `<path>/.git` (and its `refs/` tree) for submodules with
  an embedded git dir, and classifies events like `.git/modules/<name>/…`. The session registers
  them whenever the submodule list is re-read.

Tests: `submodule_workflow` gains the git-flow stop, the unattended update (risky case left
alone, safe case moved, user-moved `libA` untouched), and a new
`embedded_git_submodule_watcher` test (classification, plus a terminal commit that turns the
submodule out of date without any manual refresh).

---

# Original review (2026-12-08)

## Must fix

### 1. Submodule updates pass their flags into the wrong parameters

`RepositoryOperations.submodule_init_update` takes `(paths, init, recursive, mode, jobs, …)`.
Three callers pass something else:

| Caller | Call | What runs |
|---|---|---|
| `SubmoduleCommands.run_init_update` ([submodule_commands.vala:207](../../src/viewmodels/commands/submodule_commands.vala)) | `(arg, recursive, update_remote)` | `recursive` → `init`, `update_remote` → `recursive`. `mode` stays RECORDED, so `--remote` is never passed. |
| `RepoSettingsViewModel.submodule_update_async` ([repo_settings_vm.vala:849](../../src/viewmodels/dialogs/repo_settings_vm.vala)) | `({ path }, true, remote)` | Same: "remote" becomes `recursive`. |
| Submodule card **Initialise** ([diff_panes.vala:941](../../src/ui/widgets/diff_panes.vala)) | `({ path }, false)` | `init = false`. See finding 3. |

Effects through `run_init_update`:
- **Update to remote branch** (panel menu, repository menu, Settings tab) runs a plain
  non-recursive update to the recorded commit.
- **Initialise All** (`repo.submodule_init_all`) and the **banner's Update** (`recursive = true,
  remote = false` → `init = true, recursive = false`) never reach nested submodules.

**Probes:**
- **P1, update to remote:** `libB`'s remote has one new commit. `run_init_update (s, {"libB"}, true,
  true)` returns `ok = true`, and `libB`'s HEAD doesn't move.
- **P2, initialise all:** on a fresh clone, `run_init_update (s, null, true, false)` returns
  `ok = true`. `libA` and `libB` are initialised; `libA/nested` is not.

**Fix:**
- Give `run_init_update` an explicit `SubmoduleUpdateMode` (or an `init` flag plus a mode) and
  pass every argument by position correctly. Do the same in `submodule_update_async`.
- Make `RepositoryOperations.submodule_init_update` harder to misuse: a small request object, or
  at least no adjacent `bool` parameters.
- Tests on real repositories:
  - update-to-remote moves the submodule to the remote tip and the parent shows "1 new commit";
  - init-all initialises a nested submodule.
- In the fake backend, record the mode and flags in `maintenance_calls`, and assert them in the
  view-model tests.

### 2. Pull with "Include submodules" strands detached work without asking

After a successful integrate, `RepositoryOperations.pull` runs `submodule_init_update (null,
false, true)` for every submodule
([repository_operations.vala:1361](../../src/services/operations/repository_operations.vala)). The
detached-work guard never runs. `SubmoduleGuardActionKind.SWITCH_OR_PULL` exists but is never
used, so a switch with `submodule.recurse=true` is unguarded too.

"Include submodules" also defaults to on whenever `submodule.recurse` is set
(`should_recurse_submodules`).

**Probe P6:**
- **Setup:** `libB` has a local commit on a detached HEAD, and the parent's upstream moves `libB`'s
  pointer.
- **Guard:** `plan_guard (UPDATE, {"libB"})` reports `has_risk = true`, so the guard would have asked.
- **Pull:** `ops.pull (recurse_submodules = true)` returns `ok = true`. `libB` is moved off the local
  commit, and `git branch -a --contains <commit>` is empty, so the commit survives only in the
  reflog.

**Fix:**
- Before the post-pull update, run `plan_guard (SWITCH_OR_PULL)` for the submodules whose pointers
  the integrate changed, and stop for confirmation on risk. This probably means moving the
  post-pull update out of `RepositoryOperations` into the command or UI layer, where the guard
  dialog lives.
- Limit the update to submodules that were in sync before the pull, so a pointer the user moved on
  purpose isn't reset.
- For a switch when `submodule.recurse=true`, inspect before switching.
- Add a test with a detached commit, for both pull and switch.

### 3. The card's Initialise button is a no-op

`on_init_clicked` calls `submodule_init_update ({ path }, false)`, which runs `submodule update`
without `--init`. Git skips uninitialised submodules silently.

**Probe P3:** on a fresh clone, the call returns `ok = true`, and `libB/.git` still doesn't exist.

**Fix:** pass `init = true` (with finding 1's API this is `INIT_ONLY` or `init = true`), and add a
card view-model test.

### 4. A submodule detached at its remote's default branch is labelled `origin/HEAD`

`resolve_detached_label` takes the first `refs/remotes/…` ref that
`for-each-ref --points-at` prints. `refs/remotes/origin/HEAD` sorts before `origin/main`. After a
plain `submodule update --init`, the submodule is detached at the recorded commit, which is
usually the remote's default branch tip. That makes `origin/HEAD` the label in the most common
state.

**Probe P4:** after init, `libA` and `libB` are both labelled `origin/HEAD`. `for-each-ref` lists
`refs/heads/main`, `refs/remotes/origin/HEAD` and `refs/remotes/origin/main`.

The end-to-end test's `origin/scarthgap` passes only because that remote's HEAD points elsewhere.

**Fix:**
- Skip symbolic refs (`refs/remotes/*/HEAD`, or use `%(symref)` and drop the ones that have it).
- Plan question: when a local branch points at the same commit (here `main`), is "detached at
  `origin/main`" still the label you want? The plan says yes; just confirm it.
- Add a fixture with `origin/HEAD` present.

## Should fix

### 5. The "remote doesn't have this commit" message doesn't match git 2.56

`ErrorMapper` looks for "server does not allow request for unadvertised object"
([error_mapper.vala:179](../../src/git/cli/error_mapper.vala)). Git 2.56 over `file://` (protocol
v2) says something else.

**Probe P5:** the parent records a `libB` commit that was never pushed. Init fails with git's raw
text:
- `upload-pack: not our ref <oid>`;
- `Fetched in submodule path 'libB', but it did not contain <oid>. Direct fetching of that
  commit failed.`

The friendly "Was it pushed?" message never shows.

**Fix:**
- Also match "did not contain" together with "direct fetching of that commit failed", and "not our
  ref".
- Take the path from `submodule path '…'`.
- Add the probe's stderr as a fixture.

### 6. Add Submodule allows `file://` for nested submodules of the new repository

`submodule_add` adds `-c protocol.file.allow=always` whenever the URL the user typed is local.
That's fine for the clone the user asked for. The same flag is then passed to the follow-up
`submodule update --init --recursive`
([cli_operations.vala:2866](../../src/git/cli/cli_operations.vala)). That step clones whatever
nested URLs the new repository's `.gitmodules` lists: the CVE-2022-39253 path git closed by
default.

**Fix:** pass the override only to `submodule add`. For the recursive step, use the repository's
own setting, as `submodule_init_update` already does (`repo_allows_file_protocol`).

### 7. Deleting `.git/modules/<name>` can be permanent, and doesn't show unpushed work

There are two copies of the deletion code:
- `SubmoduleCommands.delete_modules_dir`
  ([submodule_commands.vala:302](../../src/viewmodels/commands/submodule_commands.vala));
- `CliOperations.submodule_remove` with `delete_module_dir`
  ([cli_operations.vala:2976](../../src/git/cli/cli_operations.vala)).

Both fall back to a recursive hard delete when `trash_async` fails. That includes a cancellation in
the CLI copy, so Cancel deletes permanently. The second confirmation still says "Deleting moves it
to the Trash".

The plan's risk table also asks this confirmation to show "any detached-only or unpushed commits".
It shows only the size. Local branches with unpushed commits are never checked, and they are lost
with the folder.

**Fix:**
- On a trash failure, ask again ("Can't move to Trash. Delete permanently?") instead of deleting.
- Never delete after a cancellation.
- List unpushed branch commits (`for-each-ref` plus `rev-list --count <branch> --not --remotes`
  in the module dir) in the second confirmation.
- Keep one implementation: the commands version runs outside `RepositoryOperations`, with no job
  or lock.

### 8. The "not initialised" notice from exit criterion 1 doesn't exist

Exit criterion 1 says "Initialise all … from the panel and from the 'not initialised' notice".
Only the panel row label and the menu action exist; the parent window has no notice.

**Fix:** have the sync banner view model (or a sibling) also report uninitialised top-level
submodules: "3 submodules aren't initialised · Initialise". It should use finding 1's corrected
recursive init.

### 9. Every STATUS refresh re-reads the whole submodule tree

`RepositorySession.run_all` calls `backend.submodules ()` whenever the scope has STATUS and
`.gitmodules` exists ([repository_session.vala:556](../../src/services/repository_session.vala)).
A file save in the parent therefore runs:
- `config` twice per level, plus `ls-files -v -s` over the whole index;
- `submodule status --recursive`, which spawns per-submodule processes;
- a second `status` for the top-level submodule paths;
- `for-each-ref` and `describe` per detached submodule.

The plan put this on SUBMODULES (HEAD, index, `.git/modules`), with flags taken from the status
already loaded.

**Probe P7:** 58.6 ms for 3 submodules. It runs off the main thread, so it doesn't stall, but on a
30-submodule BSP with a large index it's a few hundred processes and seconds of CPU per burst of
saves.

**Fix:**
- Refresh the tree only for SUBMODULES, HEAD and `.gitmodules` changes.
- For STATUS-only refreshes, update `flags` from the parent's status entries already in
  `session.status`, which is cheap.
- Add a test that counts `backend.submodules` calls across a working-tree edit.

### 10. Discarding a staged submodule pointer does nothing

For a staged pointer change, `run_submodule_discard_flow` runs `update_with_guard`.
`submodule update` checks out the index's commit, which is the staged one. The row stays staged
and nothing moves. There is also no "Update to Recorded Commit" offer before the update; the
dialog appears only when the guard finds risk.

**Fix:**
- For a staged row, unstage first (reset the gitlink to HEAD), then offer the update.
- Show a confirmation naming the commit the submodule will move to.

## Nits

- **Banner wording:** "Submodule '%s' points to an older commit" is often wrong; after a switch the
  checked-out commit can be newer. The multi-submodule title uses `%d` without `ngettext`.
- **Banner in several windows:** with "Always", each open window (Log, Working Tree, Standard) has
  its own banner view model and starts its own guarded update.
- **"Update All" guard:** it inspects every initialised submodule, so a submodule that is in sync
  but has local edits triggers the dialog although the update won't touch it. Inspect only the
  out-of-sync ones.
- **Untranslatable labels:** `"not initialised"`, `"missing"`, `"conflict"` and `"sparse-excluded"`
  are hard-coded English in `SubmoduleInfo` and `CliBackend`.
- **Recorded commit during a conflict:** `read_index_gitlinks` keeps the last stage it sees, which
  is stage 3 (incoming).
- **Add dialog:** the path is not checked against `.gitignore`, which the plan asks for.
- **Fetch dialog:** only the Pull dialog got "Include submodules"; the plan lists both dialogs.
- **Agent worktree init:** `SubmoduleInitWorktreeJob` runs without a `NetworkEnv`, so SSH remotes
  that need a passphrase can't prompt.
- **Conflict resolve:** `resolve_submodule_conflict` stages the pointer, then reports failure if
  the optional checkout fails. The conflict is resolved, but the job says it failed.

## Checked and fine

- **Status parser:** strict `S<c><m><u>` with fixtures; `SubmoduleFlags` takes part in
  `StatusEntry.equal_to`.
- **`SubmoduleStatusParser`:** handles SHA-256, paths with spaces (via `known_paths`) and a
  trailing `(describe)`.
- **`.gitmodules` reading:** names with dots are split on the last dot. There's a
  `HEAD:.gitmodules` fallback, and the active URL comes from `.git/config` for the drift check.
- **Labels:** on a branch the label comes from the `HEAD` file read through the `.git` pointer.
  Detached labels resolve at most 4 in parallel.
- **Guard inspection:** a status count plus `rev-list HEAD --not --branches --tags --remotes`. The
  per-submodule summary uses `ngettext`.
- **Deinit and remove:** `-f` only after the guard found risk and the user confirmed. Remove keeps
  `.git/modules/<name>` by default, and the containment check uses canonical paths.
- **Conflict resolution:** `update-index --cacheinfo 160000,…` clears the conflict stages; the
  end-to-end merge test concludes.
- **Watcher:** `.git/modules/**/{HEAD,index,refs,packed-refs,config}` → SUBMODULES (plus STATUS
  for `index`). Objects, logs and hooks are ignored, and nested `modules/` trees are watched.
  `classify_git_file` is tested.
- **Panel tree:** live session data for the current repository, cached summaries elsewhere, marked
  stale until loaded. Nested flags load lazily, at most 4 in parallel. The 30-submodule tree
  builds within 300 ms with no stall in the perf test.
- **Push warning:** `branch -r --contains` against the recorded commit, tested both ways.
- **Selection screen:** nesting and add-existing on a submodule folder (registers the parent),
  covered by `submodule_workflow`.

## Next (original, done)

1. ~~Fix 1–4 with tests on real repositories that go through the same entry points the UI uses.~~
2. ~~Then 5–10.~~
3. ~~Add a nested submodule to the "init all" step, and drive "update to remote" through
   `SubmoduleCommands`.~~

Remaining: the §7 manual checklist on host QA.
