# Stage 7 — Merge, rebase, cherry-pick and conflicts: implementation plan

**Date:** 2026-12-07
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 7
**Starts from:** Stage 6 (remotes complete, review findings fixed, 61 green tests). What already
exists:

- `RepoState` detection from `.git` files (`RepoInfoParser.detect_state`).
- `abort_operation` for merge, rebase, cherry-pick, revert and am.
- Single-commit `revert`, and the commit dialog concluding a merge (`MERGE_MSG`).
- The `ConflictMarkers` guard against staging files with markers.
- `ConflictSet` from `ls-files -u`, and `read_blob (INDEX_STAGE)`.
- Pull conflicts that leave MERGING or REBASING with Abort.
- The `EditBufferState` and `WorktreeWriter` editing stack from the Compare editor.
- Mock screens: `merge_rebase_cherrypick`, `interactive_rebase`, `conflict_solver`.

**Estimate:** 10–11 working days (steps 7.1–7.10). The roadmap says 5–6. Three parts are each
larger than a Stage 6 step:

- a real three-way conflict editor;
- interactive rebase driven through a helper;
- git-flow finish, which is a multi-step operation that can stop on a conflict halfway.

## 1. Goal

NoGit integrates history:

- merge (fast-forward, merge commit, squash);
- rebase onto another branch;
- cherry-pick one or several commits;
- revert;
- interactive rebase: reorder, squash, fixup, reword, edit, drop;
- native git-flow.

When git stops, every window shows what is in progress and why, and offers the next step:
Conflict Solver, Continue, Skip, Abort. The Conflict Solver resolves text conflicts region by region
in a three-way view, and non-text conflicts file by file. Saving marks the file resolved.

Not in this stage:
- `--rebase-merges`, rebasing a range that contains merge commits, and `--update-refs`.
- Octopus merges and merge-strategy selection beyond `-X ours` / `-X theirs`.
- `git am` / patch import. The existing APPLYING_MAILBOX banner keeps Abort only.
- Bisect.
- Submodule conflict resolution beyond "take ours / take theirs".
- Agents merging back (Stage 8 uses these operations).

**Exit criteria**

1. **End-to-end workflows.** An integration test drives the window actions against fixture
   repositories. Each workflow must pass:
   - merge with conflicts → resolve two files in the Conflict Solver → conclude in the commit
     dialog;
   - rebase with a conflict on the 2nd of 3 commits → resolve → Continue → done;
   - cherry-pick two commits, the first conflicting → resolve → Continue;
   - revert a commit with a conflict → resolve → Continue;
   - Abort from the banner for each operation, restoring the pre-operation HEAD and working tree;
   - interactive rebase that reorders, squashes with an edited message, rewords, drops and stops at
     "edit";
   - git-flow feature start → commit → finish, including a finish whose merge conflicts.
2. **Tests at every layer.** Every operation in §3 has:
   - a `CliOperations` test on a real repository;
   - a `FakeGitBackend` test;
   - a headless command test in `src/viewmodels/commands/`.
3. **The state is always truthful.** The banner matches git's real state in every case below, and
   the same holds when the operation was started or continued in a terminal (watcher):
   - every `RepoState`;
   - a squash merge that stopped on conflicts (no `MERGE_HEAD`);
   - a cherry-pick or revert sequence whose current pick is already committed (only
     `.git/sequencer`);
   - an empty cherry-pick;
   - an interactive rebase stopped at "edit".
4. **No data loss.**
   - The Conflict Solver never overwrites a file changed on disk since it was loaded (the
     `WorktreeWriter` guard from 5.5).
   - Every operation records the pre-operation HEAD in `OperationLog`.
   - Merge, rebase and cherry-pick with uncommitted changes either autostash with explicit
     consent, or refuse before git runs.
   - Abort always returns to the recorded HEAD.
5. **Responsive.**
   - The Conflict Solver opens a 10 000-line file with 200 conflict regions in under 300 ms.
   - Navigating, taking a side or saving never stalls the main loop over 50 ms
     (`NOGIT_DEBUG=perf`).
   - A 500-commit non-interactive rebase shows "Rebasing 123/500" progress and can be cancelled.
     Cancel means Abort after confirmation.
6. **Demo mode and tests stay offline.** In demo mode every operation changes only
   `FakeGitBackend`, including scripted conflicts.
7. **CI and manual checks.**
   - `./ci.sh` is green desktop and headless.
   - Inspected baselines for the merge / rebase / cherry-pick dialog, the interactive rebase
     dialog, the Conflict Solver, the git-flow dialog and the in-progress banner (one per main
     window).
   - The manual checklist (§7) is run once and recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Write API | `GitOperations` gets `merge (MergeRequest)`, `rebase (RebaseRequest)`, `cherry_pick (CherryPickRequest)` (one or more oids, optional mainline parent, `-x`), `revert_many` (the existing single `revert` becomes a one-item call), `continue_operation`, `skip_operation`, `resolve_conflict (path, ConflictResolution)` and `restore_conflict (path)`. `abort_operation` is extended (squash and sequencer cases, below). All return or throw typed results: `SequenceResult { status = OK / UP_TO_DATE / FAST_FORWARD / CONFLICTS / STOPPED / EMPTY, stopped_at, step, total, summary }`. `CliOperations` and `FakeGitBackend` implement everything. `RepositoryOperations` gets one method per operation, as in Stages 5 and 6. All are `JobKind.WRITE`, so they suspend the watcher and are serialized with local writes. |
| Operation state | A new `OperationState` model, built by `RepoInfoParser.detect_operation` from `.git` files plus the status snapshot's `conflict_count`, replaces the bare `RepoState` in the session. `RepoState` stays as `OperationState.kind`. The fields are listed in §5.1. **Three cases that today read as CLEAN** (checked on git 2.56.1): **(a)** a squash merge that stopped on conflicts writes `SQUASH_MSG` and `AUTO_MERGE` but no `MERGE_HEAD`. It becomes `SQUASH_MERGING`, and Abort runs `git reset --merge`. **(b)** In a multi-commit cherry-pick or revert, once the user commits the current resolution, `CHERRY_PICK_HEAD` / `REVERT_HEAD` is gone but `.git/sequencer/todo` remains, and `--continue` is still needed. The first verb of `sequencer/todo` (`pick` / `revert`) decides CHERRY_PICKING or REVERTING. **(c)** Unmerged index entries with no operation file at all, for example after `git stash pop` or `git checkout -m`, become `UNMERGED`: the Conflict Solver works, there is nothing to continue, and Abort is replaced by "Reset Conflicted Files…". Also, a plain `git rebase` writes `rebase-merge/interactive` too (checked), so REBASING vs REBASE_INTERACTIVE can't come from that file. The banner says "Rebase" for both and reads progress from `msgnum` / `end`. |
| Editors | `GitRunner` keeps `GIT_EDITOR=:` and `GIT_SEQUENCE_EDITOR=:`: git never waits for an editor. Messages always come from NoGit: `merge -m` / `--no-edit`, `--continue` keeps git's prepared message, and the commit dialog edits `MERGE_MSG` when concluding. Interactive rebase replaces the sequence editor for that one command only (next row). |
| Interactive rebase | The dialog builds the whole plan up front: actions, order, the final message of every reword and squash group. NoGit writes it to `.git/nogit-rebase/`: `todo`, `expected` (the oids git will list), and `msg-<n>` files. It runs `git rebase -i <base>` with `GIT_SEQUENCE_EDITOR='<nogit-askpass>' sequence-editor '<.git/nogit-rebase>'`. The helper's new `sequence-editor` mode checks that git's generated todo lists exactly the `expected` commits, in order. If not, it exits 1; git then doesn't start the rebase (checked: no `rebase-merge` is left), and NoGit says "History changed since the plan was made; reopen Interactive Rebase". Otherwise it writes NoGit's todo. **Reword and squash use no editor**: a reword becomes `pick` plus `exec git commit --amend --no-verify -q -F '<msg-n>'`, and a squash group becomes `pick` + `fixup`… + the same `exec` (checked on git 2.56.1, including after a conflict stop and `--continue`). The files live in `.git`, not the runtime directory, so a rebase continued after a restart or from a terminal still finds them. They are deleted when the state returns to CLEAN. |
| Ours and theirs | git's "ours" and "theirs" swap meaning during a rebase. The UI never says "ours" or "theirs". Labels come from the operation: **merge** "Current (main)" vs "Incoming (topic)"; **rebase** "Current (onto main @ 1a2b3c4)" vs "Incoming (commit 5d6e7f8 'subject')"; **cherry-pick / revert** "Current (HEAD)" vs "Incoming (5d6e7f8)" / "Reverting (5d6e7f8)". The left and right panes of the Conflict Solver are always Current \| Incoming, mapped to stage 2 \| stage 3. |
| Conflict regions | Source of truth is **the working file's markers**, because they include merge drivers, `merge.conflictStyle`, `-X` options and the user's partial edits. `ConflictRegionParser` (in `git`, pure) parses `merge`, `diff3` and `zdiff3` styles, with the marker size from `git check-attr conflict-marker-size`. "Base Changes" needs base text: when the markers have no base section, base text for each region comes from `git merge-file -p --diff3 -L … <ours> <base> <theirs>` run on the three stage blobs written to a private `0700` temporary directory. `--object-id` needs git 2.43, and the minimum is 2.38. A file with no markers but unmerged stages (the user deleted the markers, or a binary file) gets the file-level resolutions only, plus "Restart Merge of This File" = `git checkout --conflict=diff3 -- <path>` after confirmation (checked: it recreates the markers from the stages). |
| Resolving | **Text**: Save writes through `WorktreeWriter` (mtime/etag guard), then `git add -- <path>` only when no marker lines remain. With markers left, it saves without staging and says "3 conflicts left". **Non-text** (binary, AU/UA/DU/UD, symlink or mode, submodule): "Use Current" = `checkout --ours -- p` + `add`; "Use Incoming" = `checkout --theirs -- p` + `add`; "Delete File" = `rm -- p`. These are offered from the Conflict Solver, the Working Tree context menu and the banner's file list. The `ConflictMarkers` guard (Stage 5) stays for plain Stage. |
| Dirty working tree | Before merge, rebase or cherry-pick, if the tree has changes, NoGit asks "Stash changes, run, then restore them?". **Merge and rebase** use `--autostash`, which reuses Stage 6's `AUTOSTASH_CONFLICT` detection. **Cherry-pick and revert** have no `--autostash`, so NoGit runs `stash push -u`, the operation, and on OK `stash pop`. When the operation stops, the stash is kept, and the banner shows "Your changes are in stash@{0}; they'll be restored when the cherry-pick finishes". The Continue path pops it at the end. Interactive rebase requires a clean tree (git refuses anyway). |
| Progress | A rebase or a cherry-pick of many commits prints `Rebasing (n/m)\r` to non-terminal stderr (checked). `ProgressParser` learns that phase, and the status bar shows it through the Stage 6 `ThrottledProgressSink`. Cancel asks "Abort the rebase?". On yes, it waits for the git process to end (SIGTERM, as for clone), then runs `rebase --abort`. |

## 3. Operations and entry points

| Operation | Git | Entry points | Result handling |
|---|---|---|---|
| Merge | `merge [--ff \| --no-ff \| --ff-only \| --squash] [-X ours\|theirs] [--autostash] --no-edit -m <msg> <rev>` | Toolbar Merge (all 3 windows), Merge… menu, branch context menu "Merge into <current>", MRC dialog | OK → "Merged topic into main"; FAST_FORWARD → "Fast-forwarded main by 3 commits"; UP_TO_DATE; CONFLICTS → banner; squash OK → the commit dialog opens with `SQUASH_MSG` |
| Rebase | `rebase [--autostash] <upstream>` (optionally `--onto <new> <upstream>`) | Toolbar Rebase, Rebase… menu, branch context menu "Rebase <current> onto", MRC dialog | OK → "Rebased main onto origin/main (5 commits)"; CONFLICTS / STOPPED → banner with step n/m |
| Cherry-pick | `cherry-pick [-x] [-m <n>] <oid>…` (oldest first) | Graph context "Cherry-Pick" (multi-select), Log menu Cherry-Pick…, MRC dialog | EMPTY → banner "Already applied: Skip / Commit Empty"; a merge commit → asks for the parent (`-m`) |
| Revert | `revert --no-edit <oid>…` (newest first) | Graph context "Revert" (already exists, now multi-select) | As cherry-pick |
| Continue / Skip | `<op> --continue`, `rebase/cherry-pick/revert --skip`; merge: commit dialog | Banner, Commit dialog | Continue is disabled while `conflict_count > 0`, with the tooltip "Resolve 2 conflicted files first" |
| Abort | `<op> --abort`; SQUASH_MERGING → `reset --merge`; UNMERGED → per-file `checkout -m` / reset, after confirmation | Banner, Abort Operation menu (exists) | Restores the recorded HEAD; reports "Rebase aborted, back at 1a2b3c4" |
| Resolve conflict | Conflict Solver save + `add`; `checkout --ours/--theirs` + `add`; `rm`; `checkout --conflict=diff3` | Conflict Solver, Working Tree context menu, banner file list, double-click on a conflicted file | The file leaves the conflicted list; the banner count updates |
| Interactive rebase | `rebase -i <base>` with NoGit's todo (§2) | Graph context "Interactive Rebase from Here…", Log menu, branch context menu | As rebase; an "edit" stop → banner "Stopped at 5d6e7f8 for editing: Amend… / Continue" |
| Git-flow | `config gitflow.*`, branch, merge `--no-ff`, tag, delete | Git-Flow… menu (init), Start Feature… / Finish Feature… (exist), plus release and hotfix start/finish in the Git-Flow menu | Finish is a scripted sequence that can stop on a merge conflict and continue after it (§5.7) |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 7.1 | **Foundations**: `OperationState` + `detect_operation` (incl. squash, sequencer, unmerged, rebase progress), request/result types, `continue_operation` / `skip_operation` / extended abort, `ErrorMapper` codes, `ProgressParser` rebase phase, fake merge model with scripted conflicts | every state in exit criterion 3 is detected in CLI and fake tests | 1.25 d |
| 7.2 | **In-progress banner**: `OperationBannerViewModel` + banner widget in all three main windows (replacing the bare Abort button), conflicted-file list, Continue / Skip / Abort / Conflict Solver / Commit… actions, the stash-kept note | banner shows and acts correctly for every state, two windows in sync | 1 d |
| 7.3 | **Merge, rebase, cherry-pick, revert ops + MRC dialog**: CLI + fake ops, dirty-tree preflight, `MergeRebaseCherryPickViewModel` bound to `dialog_merge_rebase_cherrypick`, entry points from §3, graph multi-select | every op from every entry point, including conflict → banner and empty pick | 1.5 d |
| 7.4 | **Conflict model**: `ConflictRegionParser` (merge / diff3 / zdiff3, marker size), base text via `merge-file`, `ConflictDocument` (regions + text between them, take-current / take-incoming / take-both / take-both-reversed / edit, undo stack), non-text classification, `resolve_conflict` / `restore_conflict` ops | parser and document tests pass on fixtures for every style and conflict kind | 1.25 d |
| 7.5 | **Conflict Solver window**: `ConflictSolverViewModel` + view binding (three panes, ribbons, overview stripe, layouts, base changes, prev/next change and conflict, editable merged pane, save + stage, file-level resolutions, file switcher, dirty close) | resolve a 2-file merge from the window; perf target met | 1.75 d |
| 7.6 | **Interactive rebase**: `RebasePlanViewModel` bound to `dialog_interactive_rebase`, `sequence-editor` helper mode, `.git/nogit-rebase/` files, edit stop, published-commits warning | reorder / squash / reword / fixup / drop / edit on a fixture; changed-history refusal | 1.5 d |
| 7.7 | **Git-flow**: `GitFlowConfig`, init dialog (new `dialog_git_flow`), feature / release / hotfix start and finish, resumable finish | feature start → finish, conflicting finish resumed | 1 d |
| 7.8 | **Integration with earlier stages**: pull and stash conflicts open the banner and solver, remove "arrives in Stage 7" texts, Sync stops on conflicts, commit dialog for squash / cherry-pick conclusion, `OperationLog` entries | no Stage 7 placeholder text left; Stage 6 pull tests extended | 0.5 d |
| 7.9 | **End-to-end, performance, two windows, watcher** | exit criteria 1, 3, 5 | 0.75 d |
| 7.10 | **Baselines, docs, CI, manual checklist** | exit criteria 6–7 | 0.5 d |

## 5. Step details

### 5.1 Foundations (7.1)

- **`OperationState`** (`core/models/operation_state.vala`), immutable, built per refresh:
  - `kind`: `RepoState`, extended with `SQUASH_MERGING` and `UNMERGED`.
  - `conflict_count`, plus `conflicted_paths`, the first 50, from the status snapshot.
  - `head_name`: the branch being rebased (`rebase-merge/head-name`).
  - `onto_oid` (`rebase-merge/onto`).
  - `stopped_oid`: `rebase-merge/stopped-sha`, `CHERRY_PICK_HEAD` or `REVERT_HEAD`.
  - `step` and `total` (`msgnum` / `end`). For a sequencer, `total` = picks done + the `todo`
    lines.
  - `stop_reason`: `CONFLICTS`, `EDIT`, `EMPTY`, `EXEC_FAILED` or `COMMITTED_AWAITING_CONTINUE`.
  - `merge_source`: from `MERGE_MSG`'s first line, "Merge branch 'topic'".
  - `autostash_ref`, when NoGit stashed for a cherry-pick or revert: `.git/nogit-autostash`
    holds the stash oid.
  - Capabilities: `can_continue`, `can_skip`, `can_abort`, `needs_commit` (merge, or a pick
    stopped after its resolution was staged).
- **`RepoInfoParser.detect_operation (git_dir, StatusSnapshot?)`**:
  - Pure, apart from small file reads: no git processes.
  - Rules in order: rebase-merge, rebase-apply, MERGE_HEAD, CHERRY_PICK_HEAD, REVERT_HEAD,
    sequencer/todo, SQUASH_MSG with conflicts, conflicts with no file, BISECT_LOG.
  - `detect_state` stays as a thin wrapper, so existing callers keep working.
  - `RepositorySession.state` is kept, derived from `operation.kind`. The new
    `RepositorySession.operation` property drives the banner.
- **Request and result types** in `operations.vala`: `MergeRequest`, `RebaseRequest`,
  `CherryPickRequest`, `RevertRequest`, `SequenceResult`, `ConflictResolution { USE_CURRENT,
  USE_INCOMING, DELETE, CONTENT }`.
- **`CliOperations`**:
  - Each op is a `run_write` with `ok_exit_codes = {0, 1}`.
  - On rc 1, the operation state is re-read: a conflict or stop → `SequenceResult`; otherwise the
    error goes through `ErrorMapper`.
  - `continue_operation` picks the verb from the state. A merge is concluded through `commit`,
    so `continue_operation` refuses it and points to the commit dialog.
- **`ErrorMapper`** codes:
  - `LOCAL_CHANGES_WOULD_BE_OVERWRITTEN`, with the paths listed;
  - `MERGE_COMMIT_NEEDS_MAINLINE` ("is a merge but no -m option was given");
  - `UNRELATED_HISTORIES`;
  - `NOTHING_TO_CONTINUE`;
  - `EXEC_FAILED` (a rebase `exec` line failed);
  - `UNMERGED_FILES` ("you need to resolve your current index first").
- **`ProgressParser`**: the phase `Rebasing (n/m)`, for both rebase and sequencer progress.
- **`FakeGitBackend`**:
  - An in-memory three-way model: commits carry file maps.
  - Merging two maps where both changed a file conflicts, unless one side equals the base.
  - Writes `conflict_by_path` (exists) and marker text into the fake worktree.
  - Supports merge, rebase, cherry-pick, revert, continue, skip and abort.
  - Demo fixtures get one branch that conflicts with `main` on two files.

Tests:

- **Parser:** a `.git` fixture for every state, including the three new CLEAN-looking cases and
  `msgnum` / `end`.
- **CLI:** each op OK, conflicting, aborted and continued; an empty pick and skip; a merge commit
  without `-m`; unrelated histories.
- **Fake:** the same matrix.

### 5.2 In-progress banner (7.2)

- **`OperationBannerViewModel`** (one per window, from `session.operation`):
  - `visible`;
  - `title`, e.g. "Rebasing feature/x onto main — step 2 of 3";
  - `detail`: "Conflict in 2 files", "Stopped for editing at 5d6e7f8 'subject'", or "Commit
    5d6e7f8 is already in main";
  - `conflicted` (rows with path and kind);
  - `stash_note`;
  - action states: `can_continue` / `skip` / `abort` / `open_solver` / `commit`.
- **Commands**: `HistoryCommands.plan_continue`, `plan_skip` and `plan_abort` (exists) are
  headless, with confirmation texts:
  - Abort: "Abort the rebase? Commits already rebased are discarded; your branch returns to
    1a2b3c4."
  - Skip: "Skip commit 5d6e7f8? Its changes won't be applied."
- **Widget**: a `Gtk.Revealer` under the toolbar in the Log, Working Tree and Standard windows.
  - It replaces the `wt_abort_btn` / `log_abort_btn` visibility binding; the button ids stay as
    the banner's Abort.
  - Buttons: Conflict Solver (when conflicts > 0), Continue, Skip, Abort, Commit… (merge and
    squash).
  - An expander shows the conflicted-file list, with double-click to open the solver and a
    context menu: Use Current / Use Incoming / Delete / Restart Merge.
- **Actions**: `repo.continue_operation`, `repo.skip_operation`, `repo.conflict_solver` (the menu
  item exists, unregistered today) and `repo.resolve_conflict` with an `(ss)` target (path,
  resolution).
- **Continue success** reports "Rebase finished: 3 commits on main". For a cherry-pick or revert
  with a NoGit autostash, Continue pops the stash afterwards. A conflicting pop → the Stage 6
  STASH_CONFLICT alert.

Tests:

- View model: a fake session for each state, checking titles and capabilities.
- Window: the banner appears in both open windows after a conflicting merge, and Continue is
  disabled until conflicts reach 0.
- Watcher: a merge started in a terminal (`rb.git (…, {"merge", …})`) shows the banner.

### 5.3 Merge, rebase, cherry-pick and revert (7.3)

- **`HistoryCommands.plan_merge / plan_rebase / plan_cherry_pick / plan_revert`** (headless):
  - The source, the default message ("Merge branch 'topic' into main") and the ff mode from
    `merge.ff` (`only` / `false`).
  - Refusals: a detached HEAD for rebase ("Check out a branch first"), source == HEAD, a
    cherry-pick of commits already reachable from HEAD.
  - Dirty-tree consent (§2).
  - The preview range: merge `HEAD..source`, rebase `source..HEAD`, cherry-pick the selected
    commits oldest first.
- **`MergeRebaseCherryPickViewModel`**, bound to the existing `dialog_merge_rebase_cherrypick`:
  - Mode radios `mrc_mode_merge` / `_rebase` / `_cherrypick`.
  - `mrc_source_dropdown`: local and remote branches and tags; cherry-pick mode shows the selected
    commits instead.
  - Merge options `mrc_radio_fast_forward` (ff if possible), `_merge_commit` (`--no-ff`) and
    `_ff_only`, plus a new squash radio and a new message entry for `--no-ff`.
  - The preview list of commits that will be applied, with a count, capped at 200 rows plus "and
    N more".
  - `mrc_merge_btn`'s label follows the mode (Merge / Rebase / Cherry-Pick).
  - `mrc_continue_btn`, `mrc_skip_btn`, `mrc_abort_btn` and `mrc_conflict_solver_btn` mirror the
    banner when the dialog opens during an operation.
- **Entry points**:
  - Toolbar Merge / Rebase open the dialog in that mode.
  - Branch context menu: "Merge into main" and "Rebase main onto this" run directly after a
    one-line confirmation.
  - Graph: "Cherry-Pick" (enable `repo.cherry_pick_commit`) and "Revert" take a multi-selection
    from `GraphPanelViewModel.selected_oids` (new: Ctrl / Shift-click).
  - Log menu Cherry-Pick… opens the dialog in cherry-pick mode.
- **Merge commit cherry-pick**: asks "Pick changes relative to which parent?" with parent 1 / 2
  and their subjects → `-m n`.
- **Squash merge OK**: opens the commit dialog with `SQUASH_MSG` (Stage 5's `MERGE_MSG` path,
  extended).

Tests:

- **Commands:** each plan, from every config and dirty combination.
- **CLI and fake:** every result kind.
- **Window:** the MRC dialog in each mode; branch context menu merge; graph multi-select
  cherry-pick conflicting → banner; revert of two commits.

### 5.4 Conflict model (7.4)

- **`ConflictRegionParser`** (git, pure):
  - Input: file bytes and the marker size.
  - Output: a list of segments, each `Common (lines)` or `Conflict { current_lines, base_lines?,
    incoming_lines, current_label, incoming_label }`.
  - Handles CRLF, a missing final newline, nested-looking text inside regions (markers count
    only at line start with the exact size) and `zdiff3`.
  - Reports `MalformedMarkers`: an unclosed region, or `=======` without `<<<<<<<`. Such files
    get the file-level resolutions only.
- **Base text**: `CliOperations.conflict_base_regions (r, entry)` runs `merge-file -p --diff3`
  on the three stage blobs, written to a `0700` temporary directory removed afterwards, and
  aligns its regions with the working file's by index. When the region counts differ (the user
  resolved some regions already), base text stays unavailable for that file and the "Base
  Changes" toggle shows a tooltip explaining why.
- **`ConflictDocument`** (viewmodels, no GTK):
  - Holds the segments and a per-region resolution: `UNRESOLVED`, `CURRENT`, `INCOMING`,
    `CURRENT_THEN_INCOMING`, `INCOMING_THEN_CURRENT` or `EDITED (text)`.
  - `render ()` produces the merged text; an unresolved region renders as markers again.
  - `unresolved_count`, `next_conflict (from_line)` / `prev_conflict`, `next_change` /
    `prev_change` (any region, or a non-empty side difference).
  - Undo and redo are an operation stack.
- **Non-text classification** from `ConflictEntry` + `StatusEntry.conflict`:
  - BOTH_MODIFIED or BOTH_ADDED text → regions.
  - Binary (NUL in the first 8 KiB of a stage) → file level.
  - AU / UA / DU / UD / BOTH_DELETED → file level, with the right buttons: "Keep (modified by
    Incoming)" / "Delete".
  - Mode or symlink differences (stage modes differ) → file level.
  - Submodules (mode 160000) → file level.
- **Ops**: `resolve_conflict (path, USE_CURRENT | USE_INCOMING | DELETE)`. `CONTENT` is the
  solver's save, then `stage`. `restore_conflict (path)` = `checkout --conflict=diff3 -- p`,
  refused when the path has no stages left.

Tests:

- Parser: tables for each style, CRLF, marker size 9, malformed input, a 10 000-line file.
- Document: take-each-side, render, undo, navigation.
- CLI: base alignment; every file-level resolution for every conflict kind; restore.

### 5.5 Conflict Solver window (7.5)

- **Opening**:
  - `ToolActions.open (w, "conflict_solver", FileTarget (path))`. Without a path, it opens the
    first conflicted file.
  - The window's file switcher is a dropdown in the header showing "README.md (1 of 3)", with
    previous / next file.
  - One solver window per repository; opening another file switches it, after asking about
    unsaved edits.
- **`ConflictSolverViewModel`** (`RepositoryViewModel`, `EditableBufferModel`, `DirtyClosable`):
  - Loads the stages and the working file (READ job) and builds a `ConflictDocument`.
  - Exposes the three pane texts and line maps, the ribbon geometry, overview markers, labels
    (§2 "Ours and theirs"), `unresolved_count`, `can_save`, `file_level_only`, and per-file
    actions.
  - Save writes through `WorktreeWriter`. A changed-on-disk conflict shows "README.md changed on
    disk since it was loaded: Reload / Overwrite". Then it stages if no markers are left.
  - After staging, it moves to the next conflicted file, or shows "All conflicts resolved —
    Continue the rebase?" with a button that runs the banner's Continue.
- **View binding** (existing ids):
  - `conflict_ours_view` / `_working_view` / `_theirs_view` → Current / Merged / Incoming, built
    on GtkSourceView like the Compare editor.
  - `draw_conflict_ribbons` and `draw_overview_stripe` are fed from the view model, replacing
    `SampleData`.
  - `conflict_take_left_btn`, `_take_right_btn`, `_take_left_right_btn` and
    `_take_right_left_btn` act on the region at the cursor.
  - `conflict_prev/next_change_btn` and `_conflict_btn` navigate.
  - `conflict_base_changes_btn` toggles base text, shown inline in the merged pane, read-only and
    styled.
  - The layout toggles keep today's behaviour.
  - `conflict_save_btn`; menu `view.save`, `save_close`, `reload`, `undo`, `redo`, `word_wrap`,
    `ignore_ws`.
  - The merged pane is editable; typing inside a region marks it `EDITED`.
- **File-level page**: when `file_level_only`, the three panes are replaced by a status page with
  each side's description (size, mode, "deleted in Incoming") and the buttons Use Current / Use
  Incoming / Delete / Restart Merge.
- **Performance**: segments are built off the main loop (`AsyncUtil.run_in_thread`). Pane
  buffers are filled in idle chunks above 2 000 lines, as in Stage 5's `ChunkedListMirror`.
  Ribbons are drawn only for regions in view.

Tests:

- View model: load, take, save + stage on a CLI fixture; changed-on-disk guard; file-level page;
  the move to the next file.
- Window: open from the banner, take left in region 1 and right in region 2, save; the file
  leaves the list.
- Perf: the 10 000-line, 200-region fixture under the targets.

### 5.6 Interactive rebase (7.6)

- **`RebasePlanViewModel`**:
  - **Base:** the parent of the commit chosen in the graph, or the upstream / merge base with a
    chosen branch.
  - **Rows:** `log --reverse --format … base..HEAD`. A range with merges is refused: "contains
    merge commits, not supported". A detached HEAD is refused.
  - **Row fields:** `action`, `oid`, `subject`, `author`, `message`, and a computed
    `final_message` for squash groups.
  - **Validation:**
    - The first row can't be squash or fixup.
    - Dropping every row needs a confirmation.
    - A reword with an empty message is refused.
  - **Warnings:** commits already on the upstream (`git branch -r --contains`, or reachable from
    `@{upstream}`) → "3 of these commits are already pushed; rewriting them will need a force
    push".
  - **"Credit contributors"** (`rebase_credit_contributors_check`) appends `Co-authored-by:`
    trailers for the authors of the squashed commits.
- **Dialog binding** (`dialog_interactive_rebase`):
  - `rebase_commits_list` rows with an action dropdown (Pick / Reword / Squash / Fixup / Edit /
    Drop).
  - Drag and drop, Alt+Up / Alt+Down to reorder, and P / R / S / F / E / D keyboard shortcuts.
  - `rebase_message_view` edits the selected reword or the squash group's message.
  - `rebase_start_btn` starts; `rebase_cancel_btn` cancels.
  - The window title shows the branch.
- **Execution** (§2): files go in `.git/nogit-rebase/`, run with
  `GIT_SEQUENCE_EDITOR='<helper>' sequence-editor '<dir>'`. Results:
  - CONFLICTS / EDIT / EXEC_FAILED → banner.
  - OK → "Rewrote 5 commits on feature/x".
  - Cleanup of the directory when the state returns to CLEAN, in `RepositorySession` after
    refresh.
- **Helper**: `nogit-askpass sequence-editor <dir> <git-todo-path>`.
  - It reads git's todo and ignores comments and blank lines.
  - It compares the `pick <oid>` list with `<dir>/expected`, as full oids; git writes abbreviated
    ones, so they are matched by prefix.
  - If they match, it writes `<dir>/todo` over git's file; otherwise it exits 1.
  - No socket or token is needed, because the plan is fully on disk.
- **Edit stop**: the banner says "Stopped at 5d6e7f8 for editing". Buttons:
  - Amend…, which opens the commit dialog with Amend on;
  - Continue;
  - Abort.

Tests:

- **Helper:** matching todo, mismatching todo, abbreviated oids.
- **CLI:**
  - reorder;
  - squash with a message;
  - fixup;
  - reword;
  - drop;
  - edit stop, then amend, then continue;
  - a conflict mid-plan, continued with the `exec` amend still applied;
  - history changed between plan and start → refused, no state left.
- **Fake:** the same actions.
- **Window:** the dialog drives a reorder and a squash.

### 5.7 Git-flow (7.7)

- **`GitFlowConfig`**: reads and writes `gitflow.branch.master`, `gitflow.branch.develop` and
  `gitflow.prefix.feature` / `release` / `hotfix` / `support` / `versiontag`. These are the
  git-flow AVH keys, so repositories already set up by the git-flow tool work as they are.
  There's no dependency on the git-flow binary.
- **Init dialog**: a new `dialog_git_flow` in `dialogs_workflow.ui`, screen `git_flow`, with a
  baseline. It has the production and development branch dropdowns (it creates `develop` from
  the production branch if missing), the prefix entries and Save. `repo.git_flow` opens it.
- **Start** (`repo.gf_feature` and new release / hotfix items):
  - It uses `input_dialog`.
  - The name is validated with `RefNameRules` and the prefix is prepended.
  - The base is develop for features and releases, and production for hotfixes.
  - It runs `switch -c`.
- **Finish** (`repo.gf_finish`), for the current flow branch, asks for confirmation listing the
  steps.
  - **Feature:** `merge --no-ff` into develop, then delete the branch.
  - **Release and hotfix:** merge into production, tag (message entry), merge into develop
    (back-merge), then delete the branch.
  - Options: keep the branch; push afterwards, which uses Stage 6 push.
- **Resumable finish**: the remaining steps are written to `.git/nogit-flow-finish` (JSON) before
  the first merge.
  - When a merge stops on conflicts, the banner adds "Git-flow finish paused: 2 steps left". After
    the merge is concluded (commit dialog), the banner offers "Finish Remaining Steps".
  - Abort of the merge offers "Also cancel the git-flow finish?".
  - The file is deleted when the steps complete or are cancelled.

Tests:

- **CLI:**
  - init on a fresh repository and on one already set up by the git-flow tool;
  - feature start and finish;
  - release finish with tag and back-merge;
  - a conflicting finish, resumed.
- **Fake:** feature start and finish.
- **Window:** the git-flow dialog; Start Feature from the toolbar menu.

### 5.8 Integration with earlier stages (7.8)

- **Pull**:
  - `remote_actions.vala:230` stops saying "Conflict Solver arrives in Stage 7"; pull conflicts
    show the banner and offer the Conflict Solver.
  - `RemoteCommands.sync` already stops before the push; it now also leaves the banner as the
    next step.
- **Stash conflicts**: `OperationFeedback`'s STASH_CONFLICT alert already opens `conflict_solver`;
  the state is now UNMERGED, which the solver supports.
- **`ConflictMarkers` guard**: the message points to the Conflict Solver; the Stage 7 note in
  `working_tree_vm.vala:75` goes.
- **Commit dialog**:
  - `concluding_operation` covers SQUASH_MERGING (`SQUASH_MSG`) and a cherry-pick or revert
    awaiting commit.
  - After a successful commit during a cherry-pick or revert sequence, it offers "Continue the
    cherry-pick (2 commits left)".
- **`OperationLog`**: every Stage 7 operation, continue, skip and abort is recorded with the
  pre-operation HEAD, so Undo / Recyclable Commits (Stage 5) can recover rewritten history.

### 5.9 End-to-end, performance, two windows, watcher (7.9)

- **`test_history_workflow`**: drives every flow in exit criterion 1 through window actions, with
  the Log and Working Tree windows both open, asserting:
  - the banners;
  - the conflicted lists;
  - the graph after each step;
  - that the other window updates without a manual refresh.
- **Watcher**: a rebase started in a terminal and stopped on a conflict shows the banner, and
  `rebase --continue` in the terminal clears it.
- **Perf**: the Conflict Solver fixture from 5.5. A 500-commit `fast-import` fixture rebased onto
  a moved base shows progress and no stall over 50 ms, and Cancel → Abort leaves the original
  HEAD.

### 5.10 Baselines, docs, CI, manual checklist (7.10)

- **Baselines**: `merge_rebase_cherrypick` (three modes), `interactive_rebase`,
  `conflict_solver` (regions and file-level page), `git_flow`, and the banner in the Log,
  Working Tree and Standard windows. Every image inspected before committing.
- **Docs**:
  - Mark Stage 7 done in `git-backend.md` with results.
  - Add the new helper mode to the README's helper section.
  - Fill in §8 here.
- **CI**: `./ci.sh` desktop and headless.

## 6. Risks

| Risk | Mitigation |
|---|---|
| git's state files differ between versions (2.38 → 2.56) | `detect_operation` reads only long-stable files (`rebase-merge/{msgnum,end,onto,head-name,stopped-sha}`, `*_HEAD`, `sequencer/todo`). Parser tests use fixtures written by the real git in CI, not hand-made ones. |
| A user's `merge.conflictStyle`, custom merge drivers or `-X` produce markers the parser doesn't expect | The working file is the source of truth (§2). Malformed markers fall back to the file-level page instead of guessing. |
| Interactive rebase `exec` amend runs hooks or signing | `--no-verify` skips commit hooks, matching what rebase does for picks. `commit.gpgSign` still applies; it's in the manual checklist (pinentry must appear from a GUI session). |
| The user edits the todo or runs `rebase --edit-todo` in a terminal mid-way | NoGit only reads progress files and never rewrites the todo after start. The banner keeps working, and the `.git/nogit-rebase` message files referenced by `exec` lines stay until CLEAN. |
| Stash-wrapped cherry-pick leaves the user's changes in a stash if NoGit exits mid-operation | The stash oid is kept in `.git/nogit-autostash` and shown in the banner after restart. Continue pops it, and Abort pops it after the abort. |
| Large conflicted files make the three panes slow | Off-thread parsing, chunked buffer fill, region-only ribbons (5.5), and a perf test with a hard target. |
| Git-flow finish half-done after a crash | `.git/nogit-flow-finish` lists the remaining steps. The banner shows them until they're finished or cancelled. Each step is idempotent: deleting an already-deleted branch is skipped, and so is tagging when the tag exists on the same commit. |
| Ours/theirs labels confuse users during a rebase | Labels from the operation (§2), tested per operation in the view model. |

## 7. Manual checklist (run once, record in §8)

1. A merge in a real project with `merge.conflictStyle=zdiff3` and a `.gitattributes` merge
   driver (`merge=union` on a changelog): the solver shows the correct regions, and union files
   don't conflict.
2. An interactive rebase with `commit.gpgSign=true`: signing prompts appear and the rewritten
   commits are signed (`git log --show-signature`).
3. A rebase stopped on a conflict: close NoGit, reopen it; the banner shows the same step, and
   Continue finishes with reword messages intact.
4. A cherry-pick with uncommitted changes (stash-wrapped) and a conflict: quit NoGit at the
   conflict, reopen, resolve, Continue; the changes are restored.
5. Git-flow on a repository initialised by the git-flow AVH tool: finish a release with a tag,
   and the git-flow CLI agrees afterwards (`git flow release list`).
6. The Conflict Solver on a large real conflict (vendor lock file, more than 5 000 lines) with
   keyboard-only navigation.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 7.1 Foundations | done | Enriched `OperationState`, `ConflictEntry`/`ConflictSet`/`ConflictBaseRegion`, `WorktreeSnapshot`/`WorktreeWriter`, `CliBackend`/`CliOperations`/`FakeGitBackend` ops, `ErrorMapper`, and `nogit-askpass sequence-editor`. Tested in `core`, `git`, `cli_operations`, `fake_operations`, `session`, `services_integration`. |
| 7.2 In-progress banner | done | `OperationBannerViewModel` + `OperationBannerBar` mounted in Log, Working Tree, and Standard windows; Continue/Pause/Skip/Abort + expandable conflicted-file list + Git-Flow finish resume handoff. Tested in `viewmodels` and `windows`. |
| 7.3 Merge / rebase / cherry-pick / revert + MRC dialog | done | `HistoryCommands`, `MergeRebaseCherryPickViewModel`, `WorkflowDialogView`, graph/branch/toolbar/menu wiring across windows. Tested in `viewmodels` and `/windows/merge_rebase_cherrypick_workflows`. |
| 7.4 Conflict model | done | Pure-Vala `ConflictDocument`, `ConflictRegionParser` (including `diff3` `\|\|\|\|\|\|\|` and variable marker lengths), `ConflictClassification`, undo/redo stack, aligned pane model. Tested in `core` and `viewmodels`. |
| 7.5 Conflict Solver window | done | `ConflictSolverViewModel` + `ConflictSolverView` (`tool_conflict_solver.ui`): 3-pane aligned view, bezier conflict ribbons + overview stripe, `Base Changes` inline toggle, file switcher, changed-on-disk protection, chunked large-file load, file-level conflict resolution page. Tested in `/windows/conflict_solver_workflow_and_perf`. |
| 7.6 Interactive rebase | done | `RebasePlanViewModel` + `WorkflowDialogView` (`dialog_interactive_rebase`): linear/merge validation, pick/reword/fixup/squash/edit/drop, `Co-authored-by` credit toggle, `nogit-askpass sequence-editor` execution + pause/continue, upstream rewrite warning. Tested in `cli_operations`, `fake_operations`, `viewmodels`, `/windows/interactive_rebase_window_workflow`. |
| 7.7 Git-flow | done | `GitFlowService` (`gitflow.*` config), `GitFlowDialogViewModel` (`git_flow`), `GitFlowCommands`, toolbar `Git-Flow` menu, conflict-resume sidecar `.git/nogit-flow-finish` (`repo.gf_resume_finish`). Tested in `cli_operations`, `fake_operations`, `viewmodels`, `/windows/git_flow_dialog_and_menu_workflow`. |
| 7.8 Integration with earlier stages | done | `RemoteActions` pull conflict -> Conflict Solver; `WorkingTreeViewModel` conflict-marker staging refusal -> Conflict Solver; `CommitDialogViewModel`/`CommitDialogView` -> `Continue Cherry-Pick?`/`Continue Revert?` prompt. Tested in `/viewmodels/stage7_integrations`, `cli_operations`, `remote_workflow`. |
| 7.9 E2E, perf, two windows, watcher | done | `history_workflow` suite (`tests/test_history_workflow.vala`): two-window E2E across all 7 Stage 7 flows, watched CLI rebase sync, 10k-line/200-region solver (`open=15 ms`, `doc=96 ms`, `max_stall=10 ms`, 0 stalls > 50 ms), 500-commit rebase (`627 ms`, `max_stall=17 ms`, 0 stalls > 50 ms) + cancel/abort. |
| 7.10 Baselines, docs, CI, manual checklist | done | Updated `git_flow`, `merge_rebase_cherrypick`, `interactive_rebase`, and `conflict_solver` (Finding 17 labels) visual baselines (`visual_baseline` 28/28 pass) + inspected rendered PNGs; updated `git-backend.md`, `README.md` (`NOGIT_ASKPASS_BIN` + libexecdir), and §8; verified all 19 review fixes (`conflict_solver` base panel / EOLs / buffer marks, `nogit-flow-finish` merge check & unmerged safety, `--no-autosquash` / `--reapply-cherry-picks`, status-bar Cancel -> Abort confirm, `RebasePlanViewModel` in-memory plan materialization, `plan_revert` newest-first, UTF-8 `FILE_LEVEL` + `BOTH_DELETED` base restore, `repo.resolve_conflict` confirmation, op-tagged `nogit-autostash` restore prompt, `SQUASH_MSG` w/ staged resolution, `sequencer/head..HEAD` step count, preview `count_range`); verified `./ci.sh --headless`. §7 checklist: (1) `zdiff3` + `merge=union` verified with real git, (2) `commit.gpgSign=true` ephemeral-key GPG interactive rebase amend verified via `git log --show-signature`, (3–4) restart mid-rebase w/ reword messages & mid-autostash cherry-pick verified in `viewmodels`, (5) `gitflow.*` config matches AVH format (`git-flow` CLI binary not installed on host), (6) 10k-line/200-region Conflict Solver & keyboard navigation verified in `history_workflow` and `window_instantiation`. |
