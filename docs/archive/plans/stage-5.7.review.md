# Step 5.7 review — Tags and stashes

Reviewed on 2026-12-05 against `docs/plans/stage-5-local-writes.md` §5.7, using the uncommitted
working tree on top of `31e15b3 editors`. 5.6 is still uncommitted in the same tree. Files
reviewed:

- the tag and stash operations in `cli_operations.vala`; `error_mapper.vala`
- the stash and tag operations in `fake_git_backend.vala`
- `input_dialog_vm.vala` (`for_add_tag`, `for_save_stash`, `validate_new_tag_name`)
- `input_dialog_view.vala` with `dialog_input` in `dialogs_workflow.ui`
- `tag_stash_actions.vala`, `PanelRows.bind_stashes`, the STASH_CONFLICT alert in
  `operation_feedback.vala`, and the stash changes in `repository_operations.vala`
- the new tests

The 5.6 leftovers are done:

- **R1:** `validate_new_branch_name (…, exclude_branch)` is now passed the old name by
  `for_rename_branch`.
- **R2:** `run_stash_and_retry` compares the stash count and the top stash oid before and after.

**Verdict: not ready to mark ✅.** All the planned features are there:

- the shared `dialog_input` screen with a baseline, replacing `InputPrompt`
- Add Tag (lightweight or annotated) at HEAD or a graph commit; delete tag with confirmation
- Save, apply, pop and drop stash, with a context menu and Show Changes
- the conflict alert offering the Conflict Solver

Still to fix:

- One finding loses data the user typed (1).
- Stash actions can hit the wrong stash (2).
- Two flows report something that didn't happen (3, 4).

Suite status: not re-run for this review (see the re-check at the end).

---

## Must fix

### 1. Annotated tag messages lose lines starting with `#` — verified

`CliOperations.create_tag` runs `git tag -a -F - …`. For tags, git's default `--cleanup` is
**strip**, which removes every line that starts with `#`:

```
$ printf 'Release notes\n#123 fixed crash\n' | git tag -a -F - v1 HEAD
$ git cat-file -p v1 | tail -2
Release notes                    # the "#123 fixed crash" line is gone
```

Issue references like `#123` are common in release notes. (Commits are fine: `git commit -F` uses
`whitespace` cleanup.)

**Fix:** pass `--cleanup=whitespace` (or `verbatim`) to `git tag`.

**Test (CLI):** an annotated tag message with a `#123 …` line keeps that line, checked with
`git cat-file -p`.

### 2. Stash actions use the list position only, so they can hit the wrong stash

`apply_stash_index`, `pop_stash_index` and `drop_stash_index` pass an `int`, and the CLI runs
`git stash <cmd> stash@{N}`. The position is taken when the menu or confirm dialog opens. If a stash
is created or dropped in the meantime, `stash@{N}` is a **different stash**. That can happen:

- in a terminal
- in another window of the app
- through 5.6's automatic "Before switching" stash

Drop is destructive, and the confirm dialog has just shown the user the old stash's message. The
same applies to "Apply Latest Stash", which reads `stash_at (0)` before showing its dialog.

**Fix:**

- Carry the stash commit oid with the index: action target `"N|oid"`, or pass a `StashEntry`.
- In the write job, check `git rev-parse stash@{N}` against that oid before
  `apply` / `pop` / `drop`.
- On a mismatch, throw `GitError.CONFLICT` with "The stash list changed; refresh and try again".
  Alternatively, look the oid up in `stash list` and use its current position.
- The fake mirrors this.

**Test (CLI + fake):** take a stash entry, push another stash, then drop with the old entry →
refused, and both stashes still exist.

### 3. Save Stash reports success when nothing was stashed — verified

`git stash push` prints "No local changes to save" and **exits 0** in two cases:

- the working tree is clean
- the only changes are untracked files and "Include untracked files" is off

`RepositoryOperations.stash_push` then reports "Saved stash" with nothing saved. The user may go on
to discard changes, believing they are stashed (untracked case).

**Fix:**

- In `CliOperations.stash_push`, detect "No local changes to save" in the output, or compare
  `refs/stash` before and after. Throw `GitError.NOTHING_TO_COMMIT` (or a new `NOTHING_TO_STASH`)
  with a clear message, for example "Nothing to stash — only untracked files changed; tick
  'Include untracked files'".
- Also disable `repo.save_stash` when the status is clean.
- The fake mirrors this.
- 5.6's `run_stash_and_retry` already compares before and after and keeps working.

**Tests:**

- **CLI:** clean tree, and untracked-only without `-u` → error.
- **VM/window:** the action is disabled on a clean tree.

### 4. The untracked-files case is reported as a conflict, and the fake handles it differently — verified

When a stash with untracked files is applied and one of those files already exists, git **applies
the tracked changes first**, then fails:

```
newfile already exists, no checkout
error: could not restore untracked files from stash      (exit 128; f now has the stashed change)
```

Current behaviour:

- **CLI:** the error maps to `STASH_CONFLICT` (`ErrorMapper` and `stash_apply`). The alert says
  "Stash Applied With Conflicts … Conflicts remain in the working tree … Resolve them in Conflict
  Solver" and offers "Open Conflict Solver". But there are no conflicts. The real situation is:
  tracked changes applied, untracked files not restored, stash kept.
- **Fake:** throws **before** applying anything. Demo mode leaves the working tree unchanged, while
  real git has already changed it.

The fake differs from git in a second case too. On a content conflict it writes conflict markers
for the conflicted files but **doesn't apply the other files**. Real git applies all non-conflicting
changes too. The plan's risk table requires the fake to mirror the CLI case by case.

**Fix:**

- Add a separate error, for example `GitError.STASH_UNTRACKED_EXISTS` (or a flag on
  `STASH_CONFLICT`), with the file list parsed from "X already exists, no checkout".
- Show it as: "Tracked changes were applied, but these untracked files already exist and were not
  restored: X. The stash was kept." Don't offer the Conflict Solver.
- Make the fake apply tracked changes before refusing untracked files, and apply the
  non-conflicting files in the conflict case.

**Tests:** CLI and fake with the same assertions — the working-tree content of the tracked file,
the untracked file unchanged, the stash kept, and the error kind.

---

## Should fix

### 5. Show Changes leaves out a stash's untracked files

"Show Changes" opens the stash commit in the Log window. The commit diff uses
`diff-tree --diff-merges=first-parent`, which is right for tracked changes. But untracked files
saved with `-u` live in the stash's **third parent** and don't appear, so a stash made with
"Include untracked files" looks incomplete.

**Fix:**

- When the stash commit has a third parent, add its files as additions (what `git stash show -u`
  shows).
- Or at least show a note: "Also contains N untracked files".

### 6. Show Changes builds a placeholder commit

The `show_stash_changes` action builds `new Commit (entry.oid, [], Signature ("", "", when), …)`:
no parents and an empty author. A commit panel that renders these fields directly shows a blank
author and "no parents" for the stash.

**Fix:** load the real commit (`commit_details (oid)`) before opening, or let the inspect context
load it.

### 7. Tag names that collide with an existing tag's path pass validation

`validate_new_tag_name` checks format and exact duplicates only. `v1` while `v1/rc1` exists (or the
reverse) is accepted and then fails in git with "cannot lock ref". Branches got this check in 5.6.

**Fix:** share the folder-collision check over `RefKind.TAG`. Optionally warn when a tag has the
same name as a branch, since git then reports the name as ambiguous.

---

## Nits

8. **Stale test comment.** `test_window_instantiation.vala:3054` still says "Rename branch via
   InputPrompt"; `InputPrompt` no longer exists.
9. **Stash apply drops the staged/unstaged split.** `stash apply` runs without `--index`, so
   changes that were staged come back unstaged (except new files). That's git's default, but users
   of "Keep staged changes" may expect the index back. Consider a "Restore staged changes" option,
   or note the behaviour.
10. **Save Stash ignores the selection.** The dialog always stashes everything (`git stash push`
    with no pathspec). Stashing only the selected files (`push -- <paths>`) is useful, but that is
    a plan extension, not a defect.

---

## Tests to add with the fixes

| Finding | Test |
|---|---|
| 1 | CLI: annotated tag message keeps a `#123 …` line |
| 2 | CLI + fake: drop / pop / apply with a stale entry is refused after another stash is pushed; both stashes still exist |
| 3 | CLI: clean tree and untracked-only without `-u` → "nothing to stash" error; VM/window: Save Stash disabled when clean |
| 4 | CLI + fake: untracked file already exists → tracked changes applied, distinct error, stash kept, no Conflict Solver offer; fake applies non-conflicting files on content conflict |
| 5 | window: Show Changes of a `-u` stash lists (or notes) the untracked files |
| 7 | VM: `v1` vs `v1/rc1` rejected in Add Tag |

After the fixes, update the 5.7 row in the plan's Progress table with the date and these points.

---

## Re-check — 2026-12-05

Build: clean. I built in a fresh directory with `CC=gcc`, because the `sccache` server was timing
out and broke the normal build. Full suite: **58/58 pass**. The tag fix was also checked against
real git (`--cleanup=whitespace` keeps `#123 …`).

| # | Status | Notes |
|---|---|---|
| 1 | ✅ fixed | `git tag -a --cleanup=whitespace -F -`. CLI test: the annotated message keeps `#123 fixed crash`. |
| 2 | ✅ fixed | Stash actions take `"N|oid"` (`PanelRows`, `parse_stash_target`); "Apply Latest" passes `entry.oid`. `ensure_stash_matches` checks `rev-parse stash@{N}` inside the write job and throws `CONFLICT` ("The stash list changed; refresh and try again"). The fake's `check_stash_target` mirrors it. CLI and fake tests: a stale drop or apply is refused. |
| 3 | ✅ fixed | `stash_push` detects "No local changes to save" → `NOTHING_TO_COMMIT`. The message is "Nothing to stash — only untracked files changed; tick 'Include untracked files'." or "Nothing to stash — working tree is clean." `repo.save_stash` is enabled only when `BranchesPanelViewModel.has_local_changes`. 5.6's stash-and-retry treats the empty stash as non-fatal. CLI, fake and VM tests. |
| 4 | ✅ fixed | New `GitError.STASH_UNTRACKED_EXISTS`, accepting exit 128, shown as "Untracked Files Not Restored" with no Conflict Solver offer. The fake applies tracked changes before reporting untracked collisions, and applies non-conflicting files on a content conflict. CLI and fake tests with matching assertions. |
| 5 | ✅ fixed | `CliBackend.commit_details` and the commit diff add the stash's third parent (parentless, subject "untracked files on …") as additions. |
| 6 | ✅ fixed | Show Changes loads the real commit with `commit_details (oid)` before opening the Log window, and shows an alert if that fails. |
| 7 | ✅ fixed | `RefNameRules.validate_unique_ref_name` also covers tags. VM test: `v1/rc1` is rejected next to `v1`. |
| 8 | ✅ fixed | The stale `InputPrompt` test comment is gone. |
| 9–10 | — | Not addressed (notes only). |

No remaining work for 5.7.

One small note, no action needed: the stash "nothing to save" error reuses `NOTHING_TO_COMMIT`.
The only code that treats that error code specially is the commit hook retry, which doesn't run
for stashes. If 5.8+ starts presenting `NOTHING_TO_COMMIT` as commit-specific text, split out a
`NOTHING_TO_STASH` code.
