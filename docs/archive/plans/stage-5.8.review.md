# Step 5.8 review — Graph context menu, reset, revert, undo, recyclable commits

Reviewed on 2026-12-05 against `docs/plans/stage-5-local-writes.md` §5.8, using the uncommitted
working tree on top of `3587a91 Tags and stashes`. Files reviewed:

- `reset`, `revert` and `abort_operation` in `cli_operations.vala`
- `recyclable_commits` and the `--reflog` log option in `cli_backend.vala`
- the matching operations in `fake_git_backend.vala`
- `history_actions.vala`
- the graph context menu (`GraphCanvas.populate_menu_for_row`)
- `GraphPanelViewModel` (`show_recyclable`, `is_recyclable_at`)
- `RepositoryStatusViewModel` (`in_abortable_state`, `abort_label`, `can_undo_commit`)
- the draft sync in `CommitBoxViewModel`
- the new tests

**Verdict: not ready to mark ✅.** The planned features are all there:

- the full graph menu, with Cherry-Pick disabled
- reset soft / mixed / hard; the hard-reset confirm names how many uncommitted changes are lost and
  how many commits leave the branch; the HEAD before the reset goes into `OperationLog`
- `revert --no-edit`, with a status message on conflicts and the Abort button
- abort for every in-progress state
- Undo Last Commit, enabled only when HEAD has a parent and isn't in the upstream
- recyclable commits drawn dimmed

But:

- The recyclable set marks **live stashes** as lost commits (1).
- Undo can **overwrite the user's draft** (2).
- Undo flattens a **merge commit** without warning (3).

Suite status: build clean (fresh build directory with `CC=gcc`, bypassing the `sccache` server
that was timing out). **58/58 pass.**

---

## Must fix

### 1. Live stashes show up as "recyclable" (lost) commits — verified

`recyclable_commits` runs `git log --reflog --not --branches --tags --remotes HEAD`. `--reflog`
walks **every** reflog, including `refs/stash`'s, and stash refs are not in the negated set. In a
repository with one stash:

```
$ git log --reflog --not --branches --tags --remotes HEAD --format='%h %s'
e463f88 c3                                   ← really recyclable (dropped by reset --hard)
ad68c95 WIP on main: 939dbd7 c2              ← stash@{0} — live, not lost
c62abb1 index on main: 939dbd7 c2            ← its index commit
```

`--exclude=refs/stash` doesn't help, because it doesn't apply to `--reflog`.

Effects with "Show Recyclable Commits" on:

- The graph query (`LogQuery.include_reflog` → `--reflog`) adds every live stash, with its index
  commit (and untracked commit), as graph rows.
- Those rows are dimmed and offer "Create branch here", as if the work were lost.
- Every stash adds two or three rows of noise.

**Fix:**

- Add the live stash commits to the negated set: pass the oids from `git stash list --format=%H`
  after `--not`. Their index and untracked parents are ancestors, so they drop out too.
- For the graph, either filter those commits out of the `--reflog` walk, or pass the recyclable oids
  as extra revisions instead of using `--reflog`. Then the graph shows exactly the set that is
  dimmed.
- The fake mirrors this.

**Test (CLI + fake + graph VM):** with one stash and one commit dropped by `reset --hard`, the
recyclable set (and the extra graph rows) is exactly the dropped commit.

### 2. Undo Last Commit overwrites the user's draft

`run_undo_commit` calls `settings.set_commit_draft (repo_key, commit_msg)` unconditionally.
`CommitBoxViewModel.on_settings_changed` then replaces `message` in every open commit box for that
repository. If the user had already started a message for their next commit, it is lost with no
prompt and no undo.

**Fix:**

- If the current draft is non-empty and differs from the commit message, keep both. For example,
  put the undone commit's message first, then a blank line, then the old draft.
- Or ask "Replace your draft with the undone commit's message?".
- Mention in the success summary that the message went back into the commit box.

**Test (window):** type a draft, undo the last commit, and the draft text is still there.

### 3. Undo Last Commit on a merge commit silently turns it into a normal commit

`can_undo_commit` only requires a parent. Undoing a merge commit soft-resets to its **first** parent
and leaves the merged tree staged. But `MERGE_HEAD` isn't recreated, so re-committing produces an
ordinary commit with the merged content. The second parent is lost from history, and there's no
warning.

**Fix:** disable Undo when HEAD has more than one parent, with a tooltip like "HEAD is a merge
commit". Or confirm first: "Undo merge commit? Re-committing will create a normal (non-merge)
commit."

**Test (VM):** with a merge commit at HEAD, `can_undo_commit == false`.

---

## Should fix

### 4. Revert Commit is offered on merge commits but always fails — verified

The graph menu always enables "Revert Commit". For a merge commit, git refuses:

```
error: commit a883e3d… is a merge but no -m option was given.
fatal: revert failed                       (exit 128)
```

The user gets a raw failure alert. The fake mirrors the refusal, so the tests pass, but the UI
shouldn't offer an action that can't work.

**Fix:**

- Use a menu item without an action for merge rows, so it shows insensitive. Rows already carry
  their parent count.
- Or support it by reverting against the first parent: `-m 1`, with the label "Revert Merge
  (mainline: first parent)".

### 5. The menu items aren't enabled per row, and the test doesn't check it

The plan asks for a window test of "context menu items enabled per row". `populate_menu_for_row`
builds the same menu for every row, and the window test only checks that the labels are present.

Rows that should differ:

- **Merge commit:** Revert (4).
- **The current HEAD commit:** "Reset Current Branch Here ▸ Soft / Mixed" does nothing. Hard still
  makes sense, as "discard all changes".
- **Recyclable row:** "Create Branch Here" is the recovery path. Consider putting it first.

**Fix:** decide those cases in `populate_menu_for_row`, and add a window test for a merge row, the
HEAD row and a normal row.

### 6. Reset is offered while a merge, revert or rebase is in progress

`reset_commit` is enabled whenever no operation is busy. Running `reset --hard` during a
merge or revert is valid in git and clears the in-progress state. During a rebase, though, the
rebase is still in progress afterwards, with a moved HEAD, which is confusing.

**Fix:** while the repository is in an abortable state, disable reset, or warn "A rebase is in
progress — abort it first".

---

## Nits

7. **Soft and mixed resets move commits off the branch without asking.** Only hard reset confirms.
   Soft and mixed resets to an older commit move commits off the branch silently. They are
   recoverable through Recyclable Commits, but a one-line confirm, or a status message like
   "2 commits left main (see Recyclable Commits)", would help.
8. **Undo when the upstream is gone.** When the upstream branch is `[gone]`, `ahead` is 0, so Undo
   is disabled even though the commit is unpublished. That is a conservative choice, but note it.
9. **Draft sync between windows.** `on_settings_changed` now copies a draft into every commit box of
   the repository. That is useful, but it reacts to **any** change of the `commit-drafts` key,
   including other repositories' drafts; the `d != message` check makes those harmless. When a
   commit clears the draft (`d == ""`), the other windows keep the old message. Confirm that is
   intended.

---

## Tests to add with the fixes

| Finding | Test |
|---|---|
| 1 | CLI + fake + graph VM: with one live stash and one hard-reset commit, the recyclable set is only that commit and the stash isn't in the graph |
| 2 | window: an existing draft survives Undo Last Commit (both texts kept, or a confirm shown) |
| 3 | VM: a merge commit at HEAD gives `can_undo_commit == false` (or the undo confirm appears) |
| 4 | window: "Revert Commit" is insensitive on a merge row (or reverts with `-m 1`) |
| 5 | window: the menu differs as decided for a merge row, the HEAD row and a normal row |
| 6 | VM/window: reset is disabled (or warns) while REBASING |

After the fixes, update the 5.8 row in the plan's Progress table with the date and these points.

---

## Re-check — 2026-12-05

This was checked on the working tree as you restored it (after my accidental `reset --hard`).
Build: clean (fresh build directory, `CC=gcc`). Full suite: **58/58 pass**. The recyclable query
was checked against real git in a separate repository.

| # | Status | Notes |
|---|---|---|
| 1 | ✅ fixed | `recyclable_commits` adds `git stash list --format=%H` to the negated set. In real git, with one live stash and one commit dropped by `reset --hard`, the set is exactly the dropped commit (before: the stash's WIP and index commits too). The graph no longer uses `--reflog`: `GraphPanelViewModel` passes the recyclable oids as `LogQuery.extra_revisions`, so the graph shows exactly the dimmed set. |
| 2 | ✅ fixed | `run_undo_commit` flushes the commit box, keeps an existing draft and puts the undone message first ("message\n\ndraft"). The summary says so ("commit message prepended to draft in commit box"). |
| 3 | ✅ fixed | `can_undo_commit` requires `head_has_single_parent`. `run_undo_commit` also refuses merge commits with "Cannot Undo Merge Commit". |
| 4 | ✅ fixed | Merge rows get "Revert Commit" with no action, so it shows insensitive. The toolbar's `repo.revert` is bound to `can-revert-selection`. |
| 5 | ✅ fixed | `populate_menu_for_row`: the HEAD row has no Soft / Mixed reset, merge rows have no Revert, and recyclable rows list "Create Branch Here…" first. |
| 6 | ✅ fixed | `can_reset = !busy && !in_abortable_state`, bound to `repo.reset_commit`. |
| 7 | ✅ fixed | Soft and mixed resets that move commits off the branch report "Reset to X (N commits left B; see Recyclable Commits)". |
| 8 | — | Kept as is, with a comment explaining the choice. |
| 9 | — | Unchanged (draft sync between commit boxes); acceptable as noted. |

### Remaining (nit)

**N1. The graph passes every recyclable commit on the command line.** `GraphPanelViewModel`, and
`CliBackend.log` when `include_reflog` is set, add **every** recyclable oid to `git log` as an
argument. In a repository with a long reflog (many rebases or amends within the 90-day reflog
window), that can be tens of thousands of 40-character arguments. That is slow, and past roughly
2 MB it hits the system's argument-length limit (`E2BIG`).

**Fix:** pass only the tips: recyclable commits that have no child in the set. Or feed the
revisions through `git log --stdin`.

**N1 — ✅ fixed (re-checked 2026-12-05).** `CliBackend.log` now feeds `extra_revisions`, and the
recyclable set when `include_reflog` is on, through `git log --stdin`. `recyclable_commits` feeds
the live stash oids through stdin too, each with a `^` prefix. That negation holds even though
stdin revisions don't follow the command line's `--not`. Checked with real git in a separate
repository: the recyclable set is exactly the dropped commit, and the stdin-fed graph query adds
it to the normal history. Build clean, **58/58 pass**. No remaining work for 5.8.
