# Review — Stage 7: merge, rebase, cherry-pick and conflicts

## Second re-check: items A–C (2026-12-08)

A, B and C are fixed, and the probes for them now pass. One new bug turned up while checking A,
introduced in the first round of fixes (D below). **D is now fixed too, so Stage 7 is ready to mark
done.**

**Suite** (run one at a time): 60/62. `local_workflow` → `perf_large_repo_writes` is the same
stall failure as before; it also fails on the review-time build, so it's this machine.
`window_instantiation` aborted once with no assertion in the log, then passed when re-run, so it
looks flaky; see the note at the end. The solver doc load is 188 ms, and there's no GTK iterator
warning anywhere in the log.

- **A ✅** `cherry_pick` and `revert_many` delete a leftover `nogit-autostash` when they don't
  stash. P10: the old stash is no longer applied (`old-wip.txt` stays out of the worktree, the
  stash stays in the list). There's a CLI test for it.
- **B ✅** Undo/Redo now use the text buffer's history first: Takes are recorded as user actions,
  and the initial fill is irreversible. Afterwards `sync_regions_from_buffer` re-derives every
  region's state from the buffer. Typing that leaves markers in a region keeps it UNRESOLVED
  (`lines_contain_markers`). P11: Undo after typing in common text removes the typing first. P9:
  typing inside an unresolved region keeps "1 Conflict". The window test covers undo → undo →
  redo.
  - Side effect, harmless: after a buffer undo, every region is recorded as EDITED (or
    UNRESOLVED) in the document, and the document's own undo stack is now effectively unused.
- **C ✅** The delete step force-deletes only after NoGit's own `is_branch_merged_into` check
  passes: develop for a feature, master and develop for a release or hotfix. Otherwise it keeps
  `-d`. The view-model test finishes a published feature with an unpushed commit and the branch
  is gone.

**D. A revert with autostash that stops on a conflict doesn't restore the stash** (new, from the
first round of fixes). `revert_many` tags its stash `cherry_pick` (`cli_operations.vala`, the
`save_nogit_autostash (r, "cherry_pick", c)` call in `revert_many`). After the stop,
Continue and Abort call `pop_nogit_autostash (…, "revert")`, which sees a different tag and
returns. P12, run with both Continue and Abort: the revert finishes or aborts, `wip.txt` is not
restored, the stash stays in the list, and the banner says "Your stashed changes from the
cherry-pick are still in stash@{0}: Restore". Nothing is lost, since Restore works, but the
promised "restore when finished" doesn't happen and the banner names the wrong operation. A revert
that finishes without stopping isn't affected, because those direct pops don't check the tag.
- **Fixed (by me, at your request):** `revert_many` now tags the stash `"revert"`. New block
  "Item D" in `/cli_ops/stage7_review_cli_ops` (`tests/test_cli_operations.vala`) stops a revert
  with autostash on a conflict, then runs Continue and Abort. Each time it checks that the marker
  says `|revert`, `wip.txt` is back, the stash list is empty and the marker is gone; after Abort,
  HEAD is back where it was. With the old tag put back in a scratch copy the test fails; with the
  fix it passes. P12 now restores `wip.txt` after both Continue and Abort, with no banner left.
  `cli_operations`, `fake_operations`, `viewmodels` and `history_workflow` pass.

**Flaky `window_instantiation`:** one abort in four runs, with no assertion message captured.
Worth watching in CI. If it recurs, run it with `G_DEBUG=fatal-criticals` to catch where it stops.

## Re-check of the fixes (2026-12-08)

**Verdict: ready to mark done.** All four must-fix and all six should-fix findings are fixed, and
the probes that showed them now pass. Exit criterion 4 ("No data loss") is met. Three small
follow-ups remain (A–C below). None of them loses data.

**Suite:** clean scratch build of the current tree, no new warnings. **61/62 pass.** The failure
is `local_workflow` → `/integration/perf_large_repo_writes`, a 58 ms main-loop stall against a
50 ms limit. It fails the same way on the review-time build (twice each, run one at a time), so
it's this machine's load today, not the fixes. `history_workflow` passes on its own: the solver
doc load is 219 ms against 198 ms on the review-time build, so it's no slower.

**Probes,** re-run against the fixed build with the same scratch harness, plus three new ones:

| # | Finding | Before | Now |
|---|---|---|---|
| P1 | 5 autoSquash | refused, "History changed" | ok, plan kept as written |
| P2 | 6 already in base | refused | runs; stops once as "already applied or empty", Continue drops it and finishes |
| P3 | 8 plan race | plan deleted by refresh | plan is written inside the job; rebase ok |
| P4 | 4 git-flow | `feature/x` force-deleted, its commits on no branch | resume retries the merge; branch kept |
| P5 | 9 revert order | conflicts | newest first through `plan_revert`; clean |
| P6 + VM test | 10 non-UTF-8 | `e9` → `ef bf bd` on save | opens on the file-level page (Use Current / Use Incoming); no inline edit |
| P7 | 1 save bytes | LF and CRLF lose final newline, CRLF → LF | both byte-exact |
| P8 | 2 Base Changes | base lines saved and staged | separate read-only panel; file clean and staged |
| P9 | 3 typing | edits lost, GTK iterator warning, cursor jumps | common-text and region edits kept on disk; no warning; cursor stays |
| P10 | 14 stale autostash | — | see A |
| P11 | 3 undo | — | see B |

**Per finding:**

1. ✅ `current_merged_text` converts the LF buffer back with `convert_lf_buffer_to_disk` (EOL and
   final newline).
2. ✅ Base text moved out of the editable buffer into a read-only strip.
3. ✅ The solver tracks each region with text marks and swaps only the region that changed;
   typing updates the region quietly (`mark_region_edited_silently`) without redrawing. See B for
   what's left.
4. ✅ The merge step stays queued until `is_branch_merged_into` shows it landed; the banner says
   "Merge into … was aborted"; `delete_branch` is now non-forced. See C.
5. ✅ `--no-autosquash`, and the helper reads every todo verb.
6. ✅ `--reapply-cherry-picks`. The commit that's already in the base now becomes empty and
   interactive rebase stops on it (git's default for `-i`). The banner explains it, and Continue
   drops it. That's acceptable. `--empty=drop` would make it silent, if you'd rather not stop.
7. ✅ The status-bar Cancel shows for rebase, cherry-pick and revert jobs, asks "Abort the
   rebase?", cancels, then aborts. Covered by the new window test, and the `history_workflow`
   cancel test now asserts the job really was cancelled.
8. ✅ Plan files are kept in memory on `RebaseRequest` and written inside the job. Stale-file
   cleanup is also skipped while an operation is busy.
9. ✅
10. ✅ Invalid UTF-8 → file-level page.
11. ✅ Restores the base blob; the button is hidden when there's no base.
12. Partly, which is acceptable. The dominant EOL now comes from the common lines and the summary
    says "(mixed EOL)". Mixed files are still normalised on save, but the user is told.
13. ✅ Confirmation for Use Current / Use Incoming / Delete File.
14. Mostly. The marker records which operation made it; CLEAN shows "Restorable Stashed Changes"
    with Restore / Dismiss; a rebase never pops it. See A.
15. ✅ `SQUASH_MSG` plus staged changes also count.
16. ✅ The step and total come from `sequencer/head..HEAD` plus the todo; tested for both the
    conflict stop and the committed-awaiting-continue stop.
17. ✅ Current / Incoming / Reverting labels per operation; "ours"/"theirs" is left only in two
    `.ui` comments.
18. ✅ `max_count = cap` plus `count_range`.
19. ✅ README and `git-backend.md` corrected; §8 records the §7 checklist.

**Remaining (small, can go to a later stage):**

- **A. A stale autostash marker is still popped by the next NoGit cherry-pick that didn't stash.**
  P10: an old `nogit-autostash` (`…|cherry_pick`) is left over, then a cherry-pick on a clean tree
  conflicts and is continued. The old stash is popped into the worktree (`old-wip.txt` reappears,
  stash list empty). `cherry_pick`/`revert` only overwrite the marker when they stash themselves.
  Nothing is lost, since it's the user's own changes, and the banner offered Restore beforehand.
  Fix: when a new pick or revert starts without stashing, delete or refuse a leftover marker.
- **B. Edit → Undo after typing undoes the previous Take, not the typing.** P11: Take Incoming on
  region 1, type in common text, Undo. The header edit stays and region 1 goes back to
  unresolved. Typing in common text isn't on the document's undo stack, and the `undo` action
  tries the document first. Related: typing inside an unresolved region marks it EDITED, so the
  badge reads "0 Conflicts" while the markers are still in the text. Save handles this correctly
  (it re-parses and doesn't stage), but the badge is misleading.
- **C. Git-flow finish now fails at the last step for a published branch with unpushed commits.**
  `git branch -d` checks against the upstream when one is set. In a scratch repo, with
  `feature/x` pushed, one more local commit, then merged into develop, git refuses with "not yet
  merged to refs/remotes/origin/feature/x, even though it is merged to HEAD". That fails safe,
  but it stops a finish that has already merged. Since `is_branch_merged_into (branch, develop)`
  now exists, use `-D` only after that check passes.

The `history_workflow` solver threshold went from `doc < 500` to `< 800`. That's fine as headroom
under parallel load (699 ms with 4 jobs, 219 ms alone).

---

## Original review (2026-12-07)

Reviewed on 2026-12-07 against [stage-7-merge-rebase-conflicts.md](stage-7-merge-rebase-conflicts.md).
Stage 7 is **uncommitted**: 67 files, about +10 100 / −330, on top of `12008a5`.

**Suite:** clean scratch build (`CC=gcc`), **62/62 pass** (the new suite is `history_workflow`).

**Verdict:** the stage is broad, and most of it works:

- `OperationState` detection, including the squash, sequencer and unmerged cases;
- the banner in all three windows;
- the merge / rebase / cherry-pick / revert operations with their dialog and entry points;
- interactive rebase through the helper's `sequence-editor` mode;
- git-flow;
- the end-to-end and performance tests.

It is **not ready to mark done**. Exit criterion 4 ("No data loss") fails in two places, both
confirmed with probe tests in a scratch copy:

- **The Conflict Solver changes or loses file content when saving** (findings 1–3):
  - it drops the final newline;
  - it turns CRLF into LF;
  - with Base Changes shown, it writes the base text into the file and stages it;
  - it throws away typing in the merged pane.
- **A git-flow finish resumed after an aborted merge force-deletes a branch that was never
  merged** (finding 4).

Interactive rebase also refuses valid plans in two common setups (5, 6). Cancelling a long rebase
isn't reachable from the UI (7).

Probes: `tests/test_probe7.vala`, a throwaway executable in the scratch copy. Each probe is quoted
under its finding.

---

## Must fix

### 1. Saving from the Conflict Solver drops the final newline and turns CRLF into LF

What happens:

- The merged pane is filled by `populate_pane_chunked`, which joins lines with `'\n'` and never
  adds a final newline (`conflict_solver_view.vala:1176`, around 1198–1203).
- Save uses the buffer text through the text provider (`conflict_solver_view.vala:437`), and
  `ConflictSolverViewModel.save` writes it as is (`conflict_solver_vm.vala:561`).
- `ConflictDocument.render ()` handles `line_ending` and `trailing_newline` correctly, but the
  window never goes through it when saving.

Probe (two-region merge conflict; take Current, then Incoming, then save):

```
PROBE7 eol=LF   save=true matches_expected=false file_tail_hex=[32 0a 66 6f 6f 74 65 72 ] crlf_in_file=false
PROBE7 eol=CRLF save=true matches_expected=false file_tail_hex=[32 0a 66 6f 6f 74 65 72 ] crlf_in_file=false
```

The resolved file ends in `footer` with no newline. For a CRLF file, every line changes. Then the
file is staged. The existing window test misses this because it only checks for substrings
(`"line-cur-1" in resolved_content`).

**Fix:** convert the buffer text back on save. Replace `\n` with `document.line_ending` and add
the final line ending when `document.trailing_newline` is set. One way is to keep the buffer
LF-only and do the conversion in `current_merged_text ()`.

**Test:** assert the exact bytes after save, for an LF file and for a CRLF file.

### 2. Saving with "Base Changes" shown writes the base text into the file and stages it

What happens:

- With Base Changes on, `render_working_pane` puts `--- Base ---`, the base lines and
  `------------` into the **editable merged buffer** (`conflict_solver_view.vala:1131`, 1158).
- The `conflict_base` tag only styles those lines: it isn't `editable = false`.
- The text provider returns the whole buffer, so Save writes the base lines into the file. The
  file has no markers left, so it's staged and the conflict is marked resolved.

Probe (Base Changes on, take Current and Incoming, save):

```
PROBE8 base_available=true file_has_base_marker=true file_has_line-base=true staged=[a.txt] unmerged=[]
```

The base lines also shift the line numbers that `mark_line_edited` and `region_for_line` use, so
Take and typing act on the wrong region while the toggle is on.

**Fix:** never put base text in the editable buffer. Two options:

- show it in a separate read-only area, as the plan specified ("shown inline in the merged pane,
  read-only and styled");
- strip the base lines in the text provider and map the line numbers.

Either way, add a test: toggle on, save, and assert the bytes.

### 3. Typing in the merged pane is lost, and the first keystroke in a region causes a GTK warning

What happens:

- `w_buf.changed` → `mark_line_edited` (`conflict_solver_view.vala:463`,
  `conflict_solver_vm.vala:540`).
- On the **first** keystroke inside a region, that region becomes `EDITED` with that line's text.
  `document.changed` then calls `regions_updated` → `render_working_pane` → `buf.set_text (…)`
  (`conflict_solver_view.vala:620`).
- That replaces the whole buffer **from inside the buffer's own `changed` handler**. As a result:
  - GTK warns about an invalidated iterator: `Gtk-WARNING: Invalid text buffer iterator…`;
  - the cursor jumps to a meaningless position;
  - any typing outside regions is discarded.
- Later keystrokes in that region are ignored by the model (`choice` is already `EDITED`). The
  next Take on another region, or a toggle of Base Changes, re-renders from the model and drops
  them.

Probe (type `EDITED-` on the `header` line, then `A` and `B` as separate keystrokes on region 0's
first line, then Take Incoming on region 1):

```
Gtk-WARNING **: Invalid text buffer iterator: either the iterator is uninitialized, or the characters … have been modified since the iterator was created.
PROBE9 before take: has EDITED-=false has A=true has AB=false | cursor line after 1st key=15 (typed on 2, buffer has 12 lines)
PROBE9 after take region 1: has EDITED-=false has AB=false
```

Only `A` survives. The plan's "editable merged pane; typing inside a region marks it EDITED" is
effectively unusable.

**Fix:**

- Don't re-render the buffer when it was the buffer that changed.
- Either:
  - make the buffer the source of truth: apply Take as a targeted replace of that region's line
    range, tracked with `Gtk.TextMark`s per region; or
  - capture each edit into the model (all common and region text) before any re-render, and
    never call `set_text` from inside `changed`.
- Preserve the cursor.

**Test:**

- a window test that types in common text and twice in a region, then Takes another region,
  saves, and asserts the bytes;
- a check that no GTK warning is printed (the test harness can make warnings fatal).

### 4. Git-flow: resuming a finish after the merge was aborted force-deletes the unmerged branch

What happens:

- `run_steps` removes the merge step from the queue **as soon as the merge stops on conflicts**
  (`git_flow_commands.vala:439–442`), before it is concluded.
- Abort offers "Keep Paused State" (`history_actions.vala:681`). Then:
  - the banner says "Merge concluded — N steps left" (`operation_banner_vm.vala`, the CLEAN
    branch);
  - "Finish Remaining Steps" runs the rest of the queue.
- For a feature, the rest of the queue is `delete_branch` with `force = true`
  (`git_flow_commands.vala:469`).
- The same happens when the merge is aborted from a terminal.

Probe (feature finish conflicts with develop → Abort → keep paused → Finish Remaining Steps):

```
PROBE4 finish=PAUSED_CONFLICTS state=MERGING
PROBE4 after abort: state=CLEAN paused_steps=1
PROBE4 resume=COMPLETED msg=Finished feature 'feature/x' | feature/x exists=false | branches containing feature tip=[]
```

The feature's commits are no longer on any branch; only the reflog has them. For a release, the
same path tags `master` without the release merged, then deletes the release branch.

**Fix:**

- Keep the merge step in the queue until it's proven done. On resume, check
  `merge-base --is-ancestor <branch> <target>`: if it's merged, drop the step; otherwise run the
  merge again or stop.
- Delete with `force = false` (`git branch -d`), so git itself refuses an unmerged branch.
- The banner text should come from that check, not assume the merge was concluded.

**Test:** the probe sequence, for a feature and for a release. Assert that the branch survives and
that no tag is created.

---

## Should fix

### 5. Interactive rebase is refused when `rebase.autoSquash` is set

- `git rebase -i` honours `rebase.autoSquash=true`: it moves `fixup! …` / `squash! …` commits and
  changes their verbs to `fixup` / `squash` in the todo it generates.
- The helper only collects `pick` / `p` lines (`askpass_main.vala:381`). The count no longer
  matches `expected`, so a valid plan is refused.

```
PROBE1 autosquash=false ok=true  err=(none) log=[fixup! Add A / Add B / Add A (reworded)]
PROBE1 autosquash=true  ok=false err=History changed since the plan was made; reopen Interactive Rebase
```

`rebase.autoSquash=true` is a common setting. Commits named `fixup! …` are the whole reason to set
it, and that is exactly when it breaks.

**Fix:** pass `--no-autosquash` for the interactive run (`cli_operations.vala:893`); it's available
in git 2.38. The helper should also read the oid from every todo verb (`pick`, `fixup`, `squash`,
`reword`, `edit`, `drop` and their short forms), so `expected` is compared against everything git
listed.

### 6. Interactive rebase is refused when a branch commit is already in the base

- Rebasing onto a branch (`load_default` picks the upstream or `main`) runs `git rebase -i <branch>`.
  git leaves out of its todo the commits whose patch is already in that branch (patch-id
  detection).
- `RebasePlanViewModel` lists `base..HEAD`, which still includes them.

```
PROBE2 plan rows=2 (valid)
PROBE2 ok=false err=History changed since the plan was made; reopen Interactive Rebase state=CLEAN
```

This is the normal situation after a fix was cherry-picked to `main`.

**Fix:** pass `--reapply-cherry-picks` for the interactive run (git ≥ 2.29), so git lists exactly
the commits the dialog showed. The other option is to build the rows with
`--cherry-pick --right-only base...HEAD`.

**Test:** both probes, as `cli_operations` tests.

### 7. A rebase in progress can't be cancelled from the UI, and Cancel doesn't become Abort

- `RepositoryStatusViewModel.cancel_write_job ()` exists, but nothing calls it.
- The status bar's Cancel button only calls `cancel_network_job ()`
  (`operation_feedback.vala:481`), and its tracker follows `network-job`.
- Exit criterion 5 asks for "can be cancelled. Cancel means Abort after confirmation". The
  `history_workflow` test cancels the job object directly and runs the abort itself. It also has
  a branch for when the rebase finished before the cancel arrived, so it can pass without testing
  a cancel at all.

**Fix:**

- Show Cancel for rebase / cherry-pick / revert write jobs.
- On click, confirm "Abort the rebase?". On yes, cancel the job, wait for it to finish (SIGTERM is
  already handled by the runner change), then run `abort_operation`.
- In the test, make the cancel deterministic: a slower fixture, or wait for the first progress
  message.

### 8. A refresh between building the plan and starting git deletes the plan

- `RebasePlanViewModel.build_request ()` writes `.git/nogit-rebase/` on the main loop **before**
  the job is queued (`rebase_plan_vm.vala:615`).
- `RepositorySession` deletes that directory on any refresh that reads CLEAN
  (`repository_session.vala:409`, `:439`).
- So any refresh that finishes in that window deletes the plan. Examples: a queued write ahead of
  the rebase finishing, another window, the watcher.

```
PROBE3 plan_dir before=true after_refresh=false rebase ok=false err=sequence-editor failed: Failed to open file “…/.git/nogit-rebase/expected”: No such file or directory | error: there was a problem with the editor … commits=2 (want 1)
```

The rebase doesn't start and nothing is lost, but the error is raw.

**Fix:**

- Write the plan inside the job: pass the plan in `RebaseRequest` and let `CliOperations.rebase`
  write it.
- Or let the cleanup skip the directory while a rebase job is queued or running.
- Either way, map "plan files missing" to the "reopen Interactive Rebase" message.

### 9. Multi-commit revert runs oldest first

- The graph passes `selected_commits_oldest_first ()` (`history_actions.vala:89`), and
  `plan_revert` doesn't reorder.
- The plan says "newest first", which is also what `git revert A..B` does. Reverting oldest first
  conflicts whenever a later commit builds on an earlier one.

```
PROBE5 oldest-first revert: state=REVERTING conflicts=1
PROBE5 newest-first git revert: status-porcelain=[] head=Revert "C1 add x"
```

**Fix:** reverse the list in `plan_revert`. **Test:** C1 adds a line, C2 edits it; revert both.

### 10. Non-UTF-8 text files are corrupted by the solver

- `ConflictRegionParser.parse_bytes` decodes with `PathUtil.decode_bytes`, which calls
  `make_valid`. Invalid bytes become U+FFFD (`conflict_region_parser.vala:119`).
- Classification still says `TEXT_REGIONS`, so saving rewrites every Latin-1 / CP1252 byte in the
  file, not just in the regions.

```
PROBE6 mode=TEXT_REGIONS rendered bytes: 63 61 66 ef bf bd 0a 78 0a      ("caf\xE9" became "caf�")
```

**Fix:** when the working bytes aren't valid UTF-8, classify as file-level with the reason "not
UTF-8 text". The other option is to keep and restore the raw bytes for the common lines.

---

## Smaller findings

11. **BOTH_DELETED: "Restore from Base" deletes.** Both buttons map to
    `ConflictResolutionKind.DELETE` (`conflict_document.vala:158`).
    - Either restore stage 1 (`git checkout <base-oid> -- p` + `add`), or drop the button.
12. **Mixed line endings are normalised.** `parse_bytes` picks CRLF for the whole file if any line
    has it (`conflict_region_parser.vala:122`).
    - A conflict between a CRLF side and an LF side is where this happens most, and every LF line
      changes on save.
    - Keep each line's own ending, or at least note it in the summary.
13. **The banner's "Delete File" and "Use Current / Incoming" run without confirmation**
    (`history_actions.vala:206`).
    - `git rm` removes the stages, and `checkout --ours/--theirs` overwrites manual edits. Neither
      can be undone.
    - The Conflict Solver's file-level page has the same buttons, but there you see the file
      first.
    - Ask for confirmation in the banner menu, as Restart Merge already does.
14. **The NoGit autostash is orphaned when a cherry-pick or revert is finished outside NoGit.**
    - `.git/nogit-autostash` survives, and the banner shows nothing in the CLEAN state.
    - The next NoGit `continue_operation` that reaches CLEAN, even for a rebase, pops that old
      stash (`cli_operations.vala:746`, `run_sequence_step`).
    - Show "Your stashed changes from the cherry-pick are still in stash@{n}: Restore" when the
      file exists in CLEAN, and only pop from the operation that created it.
15. **The squash-merge state depends on `AUTO_MERGE`** (`repo_info_parser.vala:275`), which git
    writes only from 2.42; the minimum is 2.38.
    - On 2.38–2.41, once a conflicting squash merge is fully staged, it reads CLEAN and the banner
      disappears before the commit. Note it in the risks table, or also accept `SQUASH_MSG` +
      staged changes.
16. **Sequencer step counts are wrong for a pick sequence started in a terminal.**
    - `nogit-sequencer-total` only exists for NoGit-started picks. Otherwise `total` shrinks with
      each stop: step 1 of 3, then step 1 of 2.
    - Either show "n left" without a total in that case, or count from `ORIG_HEAD..HEAD` plus the
      todo.
17. **"ours" / "theirs" labels are still shown.**
    - `ConflictSolverViewModel.update_titles_and_badges` builds `main ("ours", 1a2b3c4)` /
      `incoming ("theirs")`, and the UI tooltip says "Take Left (ours)".
    - During a rebase the left title is the detached HEAD's short oid.
    - The plan (§2) says the UI never shows ours / theirs and gives per-operation labels. The
      cherry-pick and revert labels ("Incoming (5d6e7f8)" / "Reverting (5d6e7f8)") aren't
      implemented.
18. **The merge preview loads the whole range.**
    - `load_range_preview` runs `log <range>` with no limit and caps to 200 afterwards.
    - Use `max_count = cap + 1` and get the count from `rev-list --count`.
19. **Docs.**
    - The README's helper section says `NOGIT_ASKPASS_PATH` and "located alongside `nogit`". The
      variable is `NOGIT_ASKPASS_BIN`, and since the Stage 6 fixes the fallback is libexecdir only.
    - `git-backend.md` says interactive rebase uses "`break` steps for edit/reword/squash". It
      uses `edit` and `exec git commit --amend -F`.
    - §8 marks 7.10 done, but exit criterion 7 also requires the §7 manual checklist to be run
      once and recorded. It's listed as "remains".

---

## Exit criteria

| # | Status | Notes |
|---|---|---|
| 1 End-to-end workflows | ✅ | `history_workflow` drives all seven flows with Log + Working Tree open. |
| 2 Tests at every layer | ✅ | CLI, fake and view-model / command tests exist for each operation. |
| 3 State is always truthful | ✅ with caveats | All listed states are detected, including from the terminal (watcher test). Caveats: 15, 16. |
| 4 No data loss | ❌ | Findings 1–4, plus 10. |
| 5 Responsive | partly | Perf targets met (solver doc load 96 ms, 500-commit rebase with max stall 17 ms). Cancel → Abort isn't reachable (7). |
| 6 Demo / tests offline | ✅ | Fake parity for every operation; not reviewed line by line. |
| 7 CI and manual checks | partly | Suite and baselines green; §7 manual checklist not run. |

---

## What I checked and found fine

- **State detection:**
  - the rule order;
  - rebase progress from `msgnum` / `end`;
  - edit and exec-failed stops;
  - the empty-pick and sequencer-only cases;
  - `UNMERGED`, with Reset Conflicted Files behind a confirmation;
  - `detect_state` kept as a wrapper;
  - the watcher classifying `SQUASH_MSG`, `AUTO_MERGE` and `sequencer/` as STATE.
- **Operations:**
  - `--end-of-options` and `reject_option_like` on every user ref;
  - rc 1 re-reads the state before mapping the error;
  - `continue_operation` refuses merges (they're concluded through Commit) and refuses unresolved
    conflicts;
  - abort handles squash (`reset --merge`) and the sequencer;
  - the stash wrapping for cherry-pick / revert pops on OK and on Abort;
  - the runner change lets SIGTERM clean up lock files on cancel.
- **Interactive rebase (the parts that work):**
  - the helper matches abbreviated oids by prefix and refuses on a count mismatch without leaving
    `rebase-merge`;
  - reword and squash go through `exec git commit --amend --no-verify -q -F`, quoted;
  - squash and fixup groups and the `Co-authored-by` trailers;
  - validation for squash with no preceding commit and empty messages;
  - the drop-all confirmation;
  - the already-pushed warning.
- **Banner:**
  - titles and details for every state;
  - Continue disabled with a tooltip while conflicts remain;
  - the conflicted list with its context menu;
  - Amend at an edit stop;
  - the git-flow paused note;
  - the stash note.
- **Merge entry points:** `merge.ff` is honoured in both the dialog and the direct merge; the
  dirty-tree consent becomes `--autostash`; squash OK opens the commit dialog, which prefills
  `SQUASH_MSG`.
- **Cherry-pick:** merge commits ask for the parent (`-m`); already-reachable commits are refused;
  the commit dialog offers to continue the sequence after a pick is committed.
- **Base regions:** `merge-file --diff3` runs in a private temp directory; when the region counts
  don't match, base text is reported unavailable with a reason.
- **Conflict model:** the parser handles marker size, `diff3` base sections, labels and malformed
  input; the document handles take-both orders, undo / redo and navigation (the problems are in
  the view binding, 1–3).
- **Integration:** pull conflicts offer the solver, and the staging guard's message points to it.
  No "arrives in Stage 7" text is left.
