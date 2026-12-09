# Step 5.6 review — Branches

Reviewed on 2026-12-05 against `docs/plans/stage-5-local-writes.md` §5.6, using the uncommitted
working tree on top of `31e15b3 editors`. Files reviewed:

- `ref_name_rules.vala`; the branch and stash operations in `cli_operations.vala`; `error_mapper.vala`
- the branch operations in `fake_git_backend.vala`
- `add_branch_vm.vala`, `input_dialog_vm.vala`, `branches_panel_vm.vala`
- `branch_actions.vala`, `panel_rows.vala`, `graph_canvas.vala`, `context_menu.vala`
- `operation_feedback.vala`, `confirm.vala` (`InputPrompt`), `add_branch_dialog_view.vala`
- the new tests

**Verdict: not ready to mark ✅.** The basic flows work and are well covered, but both "Stash and
Switch" recovery paths fail against real git, and the user gets no message when they do (1–3).

What's good:

- Every git call uses `--end-of-options`, and names are validated before git runs.
- The menus cover every list in the plan, and `origin/HEAD` is left out of the lists.
- Deleting the current branch is disabled; an unmerged branch goes through `-d`, then a confirm, then
  `-D`.
- Detached checkout asks for confirmation first.
- The CLI, fake, VM and window tests all cover the main paths.

Suite status: build clean, **58/58 pass**.

---

## Must fix

### 1. "Create and switch" → "Stash and Switch" switches to a branch that doesn't exist — verified

`AddBranchDialogView.submit_branch` handles `WOULD_OVERWRITE` by calling
`BranchActions.offer_stash_and_switch (…, new SwitchTarget.local (v.branch_name))`. But when
`git switch -c NAME START` refuses, git **does not create the branch**:

```
$ git switch -c newb --end-of-options HEAD~1
error: Your local changes to the following files would be overwritten by checkout: f
Aborting
$ git branch --list newb          # (nothing)
```

The fake does the same: it checks for conflicts before changing refs. After the stash, the switch
fails with `invalid reference: newb` (`NOT_FOUND`). The user's changes have been stashed, and no
branch was created or switched to.

**Fix:**

- Let `offer_stash_and_switch` retry the original operation instead of always switching. For
  example, pass an async callback, or add a `SwitchTarget.create (name, start)` that runs
  `create_branch (name, start, true)` after the stash.
- The dialog closes only when that retry succeeds.

**Test (window, CLI-backed or fake):**

- Open Add Branch at an older commit with a conflicting local change.
- Choose "Create and switch", then "Stash and Switch".
- Expect: the branch exists, HEAD is on it, and `stash@{0}` exists.

### 2. "Stash and Switch" can't help when untracked files are in the way — verified

`offer_stash_and_switch` runs `stash_push ("Before switching", include_untracked: false, …)`. When
the switch is blocked by **untracked** files, git reports it with the same "would be overwritten
by" wording, so it is mapped to `WOULD_OVERWRITE` as well. Two outcomes, both verified:

- **Only untracked files block it.**
  - `git stash push` prints "No local changes to save" and exits 0, so the stash "succeeds".
  - The switch then fails with the same error.
  - That second alert is swallowed (see 3), so clicking "Stash and Switch" appears to do nothing.
- **Tracked and untracked files both block it** (git lists both).
  - The tracked changes get stashed, and the switch still fails on the untracked files.
  - The user stays on the old branch, their edits disappear into a stash, and no message says so.

`ErrorMapper.parse_would_overwrite_paths` also stops at the first "Please …" line. In a combined
message the confirm dialog therefore lists only the tracked files, never the untracked ones.

**Fix:**

- Parse both lists. Detect "untracked working tree files would be overwritten". For example, return
  `(tracked, untracked)` lists from the parser.
- When untracked files are involved, stash with `--include-untracked`. Say so in the confirm text:
  "Untracked files a, b will be stashed too".
- If the switch still fails after a successful stash, always show an alert that names the stash:
  "Your changes were stashed as 'Before switching' (stash@{0}); the switch failed: …".

**Tests:**

- **CLI:** the combined tracked + untracked message parses both lists.
- **Window:** an untracked file blocks the switch. "Stash and Switch" stashes it with untracked
  files, the switch succeeds, and the file is in `stash@{0}^3`.
- **Window:** a forced failure after the stash shows the "changes were stashed" alert.

### 3. Errors are hidden based on the operation title

`OperationFeedback` now drops every `WOULD_OVERWRITE` whose title is "Switching branch" or "Creating
branch", and every `NOT_FULLY_MERGED` whose title is "Deleting branch". That holds for every caller,
whether or not it offers a recovery prompt. It is what hides the second failure in 2. It will also
hide errors from any future caller of `switch_to` / `create_branch` (5.8 checkout of a stash, a
switch from the graph, keyboard shortcuts) that has no recovery prompt.

Matching on display titles is also fragile: renaming a title silently brings the duplicate alert
back.

**Fix:**

- Let the caller say it handles the error. For example, add a `handled_errors` / `suppress_alert`
  parameter on the `RepositoryOperations` call, carried on the `OpOutcome`.
- Or have the recovery prompt mark the outcome as handled before the feedback runs.
- Only `BranchActions` and the Add Branch dialog opt in, and only for their first attempt.

---

## Should fix

### 4. Names that collide with an existing branch's path pass validation — verified

`validate_new_branch_name` checks `check-ref-format` rules and exact duplicates only. Git also
refuses names where one branch would be a directory of another:

```
feature   when feature/x exists  → fatal: cannot lock ref 'refs/heads/feature': 'refs/heads/feature/x' exists
main/sub  when main exists       → fatal: cannot lock ref 'refs/heads/main/sub': 'refs/heads/main' exists
rename other → feature/x/y       → error: 'refs/heads/feature/x' exists; … branch rename failed
```

All three pass local validation. The Create / Rename / Switch buttons are enabled, and the user gets
git's raw message only after submitting.

**Fix:** in `validate_new_branch_name`, reject `raw` when a local branch equals `raw + "/…"` or
`raw` starts with `existing + "/"`. Use a message like "A branch 'feature/x' exists; 'feature'
can't be both a branch and a folder." The rename prompt and the tracking-name prompt share this
validator, so they get it too.

**Test (VM):** both directions, for Add Branch and Rename.

### 5. Add Branch breaks in a repository with no commits yet — verified

With no start commit, the start point is the string `"HEAD"`. In a repository with no commits yet:

- `git branch nb HEAD` → `fatal: not a valid object name: 'HEAD'`
- `git switch -c nb HEAD` → `fatal: invalid reference: HEAD`, mapped to `NOT_FOUND`

The banner still says "Add branch at current HEAD commit".

`git switch -c nb` **without** a start point works there: it renames the branch that has no commits
yet.

**Fix:**

- When `session.head.unborn`, disable "Create" with a note: "No commits yet — only 'Create and
  switch' is possible".
- "Create and switch" then passes no start point; `CliOperations.create_branch` omits it when
  `start` is empty.
- Mirror this in the fake.

**Test:** CLI and VM on an empty repository.

### 6. The fake's `delete_branch -d` checks against HEAD only

The fake refuses `-d` when the branch isn't reachable from HEAD. Real git checks against the
branch's **upstream** when it has one, and against HEAD only otherwise:

- merged to the upstream but not to HEAD → deleted, with a warning
- merged to HEAD but not to its upstream → refused

The demo branches have upstreams, so demo mode doesn't behave like real git. The plan's risk table
requires the fake to mirror the CLI case by case.

**Fix:** use `upstream_ref` as the reference when it is set. Add both cases to the CLI and fake
tests with the same assertions.

### 7. The input prompt duplicates the dialog planned for 5.7

`InputPrompt` (in `confirm.vala`) builds the rename / tracking-name dialog in code.
`InputDialogViewModel` already carries the message field and two checkboxes that 5.7 needs, but
nothing shows them yet. The plan puts this dialog in 5.7 as a `.ui` screen (`dialog_input`, screen
`input_dialog`, with a baseline).

Shipping a code-built version now means two input dialogs, or rework in 5.7.

**Fix:** either build `dialog_input` from the `.ui` now and drive it with `InputDialogViewModel`,
or write it into 5.7 that `InputPrompt` gets replaced (with the screen, its baseline, and the
rename / tracking prompts moved over).

---

## Nits

8. **Remote branch whose local name already exists.** The prompt only asks for a new name. When the
   existing local branch already tracks that remote branch, the expected action is "Switch to
   'foo'". Offer that as the default button, and keep "Create with another name…" as the
   alternative. This is within the plan, but it is the common case after a fetch.
9. **Start point not shown for HEAD.** The banner says "Add branch at current HEAD commit". The
   plan says the start point is shown, so name it, for example "Add branch at HEAD (main,
   1a2b3c4)".
10. **Right-click changes the graph selection.** Right-clicking in the graph sets `selected_index`,
    which updates the commit details. That is common behaviour, but say so in the plan; it also
    moves the "Add branch" default start point.
11. **Branch checked out in another worktree.** Switching to it or deleting it fails with a generic
    alert ("already used by worktree at …"). Map it to a clear message: "Branch 'x' is checked out
    in another worktree (path)."

---

## Tests to add with the fixes

| Finding | Test |
|---|---|
| 1 | window: Create and switch → Stash and Switch creates the branch, switches, keeps the stash |
| 2 | CLI: parse tracked + untracked lists; window: untracked blocker stashed with `-u`, switch succeeds; failure after stash shows "changes were stashed" |
| 3 | window: a `switch_to` call without a recovery prompt still shows the `WOULD_OVERWRITE` alert |
| 4 | VM: `feature` vs `feature/x` and `main/sub` vs `main` rejected in Add Branch and Rename |
| 5 | CLI + VM: repository with no commits — Create disabled, Create and switch works |
| 6 | CLI + fake: `-d` against the upstream (merged upstream only → deleted; merged HEAD only → refused) |

After the fixes, update the 5.6 row in the plan's Progress table with the date and these points.

---

## Re-check — 2026-12-05

Build: clean. Full suite: **58/58 pass**. With `G_DEBUG=fatal-warnings`, `window_instantiation`,
`viewmodels`, `cli_operations` and `fake_operations` each passed 3 repeated runs.

| # | Status | Notes |
|---|---|---|
| 1 | ✅ fixed | `run_stash_and_retry` is shared by `offer_stash_and_switch` and `offer_stash_and_create`. After the stash it re-runs `create_branch (name, start, true)`, not a switch. Window test `test_branches_step56_review_stash_and_errors`. |
| 2 | ✅ fixed | `ErrorMapper.parse_would_overwrite_details` returns tracked and untracked lists, and the confirm names the untracked files. Stashes with `--include-untracked` when they are involved. A failure after the stash shows "Switch Failed After Stash" naming `stash@{0}`. Tests: CLI combined parse; window `-u` stash checked in `^3`; forced failure after the stash. |
| 3 | ✅ fixed | Title matching is gone. The caller opts in per call (`suppress_would_overwrite`, `suppress_not_fully_merged`, `suppress_conflict`, `suppress_all_errors`), carried on `OpOutcome.is_error_suppressed`. Only the first attempt suppresses, and retries report their own errors. Window test: a `switch_to` call with no recovery prompt still shows its alert. |
| 4 | ⚠️ fixed, with a new false rejection | The branch-vs-folder check is in `validate_new_branch_name`. But the rename prompt passes the **old name** through the same check (see R1). |
| 5 | ✅ fixed | `is_unborn` / `can_create_only`: Create is disabled, the banner says "(no commits yet)", and `create_branch` with checkout omits the start point. The CLI and the fake both handle it, with tests. |
| 6 | ✅ fixed | The fake's `-d` checks against the upstream when it resolves, and against HEAD otherwise. Tests in the CLI and the fake. |
| 7 | ✅ addressed | `InputPrompt` stays for now. Plan §5.7 now says to move the rename and tracking prompts to `dialog_input`. |
| 8 | ✅ fixed | When the local branch already tracks that remote, `Confirm.choose` offers "Switch to 'x'" (default) or "Create With Another Name…". |
| 9 | ✅ fixed | The banner reads "Add branch at HEAD (main, 1a2b3c4)". The `add_branch_dialog.png` baseline was updated. |
| 10 | — | Not addressed (note only). |
| 11 | ✅ fixed | `used by worktree at '…'` → "Branch 'x' is checked out in another worktree (path)." It is mapped to `GitError.LOCKED`, which is separate from the retried `INDEX_LOCKED`, so there is no automatic retry. |

### Remaining work

**R1. Rename into the branch's own folder is wrongly refused (new, minor) — verified.** Git allows
`git branch -m feature feature/x` and `git branch -m feature/x feature`, because the old ref is
removed first (both exit 0). `InputDialogViewModel.for_rename_branch` validates with
`validate_new_branch_name (session, val)`. That check still counts `old_name` as an existing
branch, so both renames get "A branch 'feature' exists; … can't be both a branch and a folder".

**Fix:**

- Give `validate_new_branch_name` an optional `string? ignore_branch` that skips that ref in both
  the duplicate and the folder checks.
- Pass `old_name` from `for_rename_branch`.

**Test (VM):** renaming `feature` → `feature/x` is accepted; renaming `other` → `feature/x/y` is
still refused while `feature/x` exists.

**R2. The alert after a failed stash can name a stash that was never created (nit).**
`run_stash_and_retry` always says "stashed as … (stash@{0})". If `git stash push` saved nothing
("No local changes to save", exit 0), for example when the blocking changes went away between the
two attempts, that sentence is wrong.

**Fix:** compare the stash count, or the `refs/stash` oid, before and after the push, and drop the
sentence when nothing was stashed.
