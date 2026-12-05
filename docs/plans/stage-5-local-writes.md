# Stage 5 — Local write operations: implementation plan

**Date:** 2026-12-04
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 5
**Starts from:** Stage 4 (read-only client: every main window and the read side of the tool windows
bound to view models; 54 green tests; `./ci.sh` green desktop and headless).
**Estimate:** 8–10 working days (steps 5.1–5.11). The roadmap said 5–6; Stage 4 showed that each
screen needs its own wiring, tests and baseline pass, and this stage adds context menus, multi-selection
and three small dialogs that do not exist yet.

## 1. Goal

NoGit changes repositories on the local machine: stage and unstage files, hunks and single lines,
discard changes, commit (amend, sign-off, author, skip hooks), edit the index, create / switch /
rename / delete branches, tags, stashes, reset, revert, undo the last commit, repository settings,
and `git init`. Everything that talks to a remote (fetch, pull, push, clone, credentials) is Stage 6;
merge, rebase, cherry-pick and conflict solving are Stage 7.

**Exit criteria**

1. A full local workflow works from the UI against a fixture repository, driven by an integration
   test through the windows' actions: edit a file → stage one hunk and one line → commit → amend →
   create a branch and switch to it → stash → switch back → pop the stash → delete the branch.
2. Every operation in §3's table has: a `CliOperations` test against a real repository, a
   `FakeGitBackend` test, and a view model command test (headless).
3. Destructive operations ask first (§2 "Safety"); discarded untracked files go to the trash; every
   operation records the HEAD before it, and commits that are no longer on any branch can be shown
   and recovered ("recyclable commits").
4. No write blocks the main loop for more than 50 ms (`NOGIT_DEBUG=perf`), also when staging
   thousands of files; one operation causes exactly one refresh of the scopes it touched.
5. `--demo` and the tests stay safe: in demo mode every operation changes only `FakeGitBackend`'s
   in-memory repository, nothing on disk.
6. `./ci.sh` green desktop and headless; new dialogs have inspected visual baselines.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Write API | `NoGit.Git.GitOperations` (the empty interface from Stage 2) gets the write methods (§4). `CliOperations` implements it with `GitRunner`; `FakeGitBackend` implements it in memory. `AppServices` exposes `operations` next to `backend`. Reads stay in `GitBackend`; `CachedGitBackend` needs no invalidation (it only caches OID-keyed results). |
| One entry point for writes | View models never call `GitOperations` directly. `NoGit.Services.RepositoryOperations` (one per session, `session.operations`) has one async method per operation; each submits an `OperationJob` (JobKind.WRITE) to the session's lane in `JobQueue` and waits for it. The queue already runs writes one at a time per repository, suspends the watcher and refreshes `refresh_after` when the job ends — each job sets the scopes it touches (e.g. stage → `STATUS`, commit → `HEAD | REFS | STATUS`). |
| Paths and messages | Never on the command line. Path lists go through stdin with `--pathspec-from-file=- --pathspec-file-nul` (no argv limit with 6000 files, no option injection; git ≥ 2.26, we require 2.38). Commit and tag messages go through `-F -`. Every command keeps `--` before paths and `reject_option_like` for revisions, as the read side does. |
| Environment | Writes run with `GIT_EDITOR=:`, `GIT_SEQUENCE_EDITOR=:`, `GIT_TERMINAL_PROMPT=0` (askpass arrives in Stage 6) and the reader's `LC_ALL=C` for stable messages. Hooks run; their output is kept for the error report. Signing (`commit.gpgsign`) is honoured — gpg's own pinentry asks for the passphrase. |
| Errors | `ErrorMapper` learns the write failures that need their own UI: index lock held (`index.lock` → offer retry), nothing to commit, hook rejected (show hook output), branch exists / invalid name, branch not fully merged (offer force delete), local changes would be overwritten (offer "stash and switch"), stash apply conflicts, not on a branch. Everything else shows git's message. |
| Feedback | `RepositoryOperations` emits `operation_finished (OpOutcome)`. `RepositoryStatusViewModel` shows "Committing…" while a write runs and "Committed 1a2b3c4d" for five seconds afterwards. Failures open one `Gtk.AlertDialog` (title, git's message, a "Details" expander with stderr). While a write runs on a repository, its `repo.*` write actions are disabled (`RepositoryOperations.busy`). |
| Safety | Ask first, with the affected files / commits named, before: discard, revert hunk / lines, hard reset, force-delete an unmerged branch, delete a tag, drop a stash, overwrite the index from the Index Editor. Untracked files are moved to the trash (`GLib.File.trash`); if the trash is not available, ask again for permanent deletion. View models take `confirmed: bool`; the view asks (`Confirm.ask`, a `Gtk.AlertDialog` with a destructive button) and tests pass `true`. |
| Recovery | `OperationLog` (per session, in memory, last 100) records operation, HEAD before / after and time. "Recyclable commits" (`view.show_recyclable`, already in the menus) adds commits that only the reflogs still reach to the graph, drawn dimmed, with "Create branch here" to recover them. |
| Selection | The working-tree lists (Working Tree window, Local Files) become multi-selection. `WorkingTreeViewModel.selection` holds the selected rows; actions work on the selection (or on the focused row). Double-click stages an unstaged file and unstages a staged one. |
| Context menus | `GMenu` models in the .ui files (new `menu` objects next to the existing ones), opened with `Gtk.PopoverMenu` from a right-click `Gtk.GestureClick` on the branches lists, the stashes list, the working-tree lists and the graph canvas. Menu items use `repo.` actions with a string target (`repo.checkout_branch('refs/heads/x')`, `repo.reset('hard:<oid>')`). |
| Small dialogs | Add Tag, Save Stash and Rename Branch share one new dialog in `dialogs_workflow.ui` (`dialog_input`: title, name entry, optional multi-line message, two optional check boxes, OK / Cancel) driven by an `InputDialogViewModel`. Add Branch and Commit keep their own dialogs. |
| Layering | `GitOperations`, `PatchBuilder` and the request types live in `git` (no GTK); `RepositoryOperations`, `OperationJob`, `OperationLog` in `services`; commands in `viewmodels`; dialogs, menus and confirmations in `ui`. The layering test gets the new files. |

## 3. Operations and entry points

| Operation | Git | Entry points | Step |
|---|---|---|---|
| Stage / unstage files | `git add [-A] --pathspec-from-file=-` / `git restore --staged --pathspec-from-file=-` (unborn HEAD: `git rm --cached -r`) | `repo.stage` / `repo.unstage` (toolbar, menu, context menu), double-click, Stage view dialog | 5.2 |
| Discard files | `git restore --worktree [--staged --source=HEAD]`; untracked → trash | `repo.discard` | 5.2 |
| Stage / unstage / revert hunk or lines | `PatchBuilder` → `git apply --cached [--reverse] --recount -` / `git apply --reverse --recount -` | Changes panels `view.stage_hunk` / `unstage_hunk` / `revert_hunk` (the `>> Stage`, `<< Unstage`, `× Discard` buttons), Index Editor hunk buttons | 5.3, 5.5 |
| Commit | `git commit -F - [--amend] [-s] [--no-verify] [--author=…]`; local mode: `git commit --only --pathspec-from-file=-` (untracked selected files are added first) | Commit dialog, commit boxes in Working Tree and Standard (Local Files) | 5.4 |
| Edit the index | `git hash-object -w --stdin --path=P` + `git update-index --cacheinfo MODE,OID,P` | Index Editor (edit + save) | 5.5 |
| Save a working-tree file | write the file (`GLib.File.replace_contents`, keeps mode) | Compare editor (edit + save) | 5.5 |
| Create branch | `git branch NAME START` / `git switch -c NAME START` | Add Branch dialog, graph "Create branch here" | 5.6 |
| Switch | `git switch NAME`, remote branch → `git switch -c NAME --track REMOTE/NAME`, commit → `git switch --detach OID` | double-click in branches panels, context menus, graph "Check out" | 5.6 |
| Rename / delete branch | `git branch -m OLD NEW`, `git branch -d` (unmerged → confirm → `-D`) | branches context menu, Rename via input dialog | 5.6 |
| Tags | `git tag [-a -F -] NAME OID`, `git tag -d NAME` | `repo.add_tag` (input dialog), graph "Create tag here", tag context menu | 5.7 |
| Stashes | `git stash push [-u] [--keep-index] -m MSG`, `git stash apply/pop/drop stash@{N}` | `repo.save_stash` (input dialog), `repo.apply_stash`, stashes context menu | 5.7 |
| Reset | `git reset --soft/--mixed/--hard OID` | graph context menu | 5.8 |
| Revert commit | `git revert --no-edit OID` (conflicts leave REVERTING; Stage 7 solves them, Stage 5 offers `--abort`) | graph context menu | 5.8 |
| Undo last commit | `git reset --soft HEAD~1` (only when HEAD is not on its upstream; changes stay staged) | `repo.undo_commit` (Edit menu) | 5.8 |
| Repository settings | `git config --local user.name/user.email`, `git remote add/rename/remove/set-url` | `repo_settings` dialog | 5.9 |
| Init | `git init [-b main] DIR` + registry | repository selection "Init…" (`Gtk.FileDialog`) | 5.9 |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 5.1 | **Foundations**: `GitOperations` API + request / result types, `CliOperations` with write environment and stdin path lists, `ErrorMapper` write errors, `FakeGitBackend` mutable repository, `RepositoryOperations` + `OperationJob` + `OperationLog`, feedback (status bar, alert), `Confirm.ask`, action enabling | a no-op write (`git update-index --refresh`) runs through the whole path in both backends; feedback and confirmation tested | 1.25 d |
| 5.2 | **Stage / unstage / discard files**; multi-selection, double-click, toolbar / menu / context-menu actions, Stage view dialog bound | stage 6000 files without a stall; discard sends untracked files to the trash | 1 d |
| 5.3 | **Hunks and lines**: `PatchBuilder`, line selection in the diff panes, stage / unstage / revert block or selected lines | patch tests (no newline at end, CRLF, partial lines, adjacent blocks, first / last line) pass; buttons work in Working Tree and Local Files | 1.5 d |
| 5.4 | **Commit**: commit dialog on real status (local / staged mode, amend prefill, sign-off, no-verify, author), commit boxes (Working Tree, Local Files), message history, merge message prefill | commit and amend from all three places; hook failure shown | 1 d |
| 5.5 | **Index Editor and Compare editing**: edit mode, save index blob, hunk buttons in the Index Editor, save working-tree file from Compare | edited index content is what `git diff --cached` shows; undo via unstage | 0.75 d |
| 5.6 | **Branches**: Add Branch dialog (validation, suggestions, start point), switch (local / remote / detached), rename, delete, context menus, "stash and switch" | all branch operations from the panels and dialog; dirty-tree switch handled | 1 d |
| 5.7 | **Tags and stashes**: input dialog, add / delete tag, save / apply / pop / drop stash, stash context menu | tag and stash round trips from the UI | 0.75 d |
| 5.8 | **Graph context menu, reset, revert, undo commit, recyclable commits** | reset / revert / undo from the graph; a commit lost by reset can be found and recovered | 1 d |
| 5.9 | **Repository settings and init** | identity and remotes saved to `.git/config`; a new repository is created and opened | 0.5 d |
| 5.10 | **End-to-end workflow test, live behaviour, performance** | exit criteria 1, 4 | 0.5 d |
| 5.11 | **Baselines, docs, CI** | exit criteria 5–6 | 0.25 d |

## 5. Step details

### 5.1 Foundations

**API** (`src/git/git_backend.vala`, `src/git/operations.vala`):

```vala
namespace NoGit.Git {
    public enum OpStatus { OK, NOTHING_TO_DO, CONFLICTS }

    public class CommitRequest : GLib.Object {
        public string message { get; set; }
        public bool amend { get; set; }
        public bool sign_off { get; set; }
        public bool no_verify { get; set; }
        public string? author { get; set; }          // "Name <mail>"
        public Gee.List<string>? only_paths { get; set; }   // local mode: commit --only these
    }

    public enum ResetMode { SOFT, MIXED, HARD }
    public enum ApplyTarget { INDEX, WORKTREE }

    /** What to switch to: a local branch, a remote branch (creates a tracking branch), or a commit (detached). */
    public class SwitchTarget : GLib.Object {
        public string? local_branch { get; construct; }
        public string? remote_branch { get; construct; }   // "origin/topic"
        public string? new_local_name { get; construct; }  // for remote_branch
        public Oid? commit { get; construct; }
    }

    public interface GitOperations : GLib.Object {
        public abstract async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void unstage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void apply_patch (RepoInfo r, string patch, ApplyTarget target, bool reverse, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void write_index_entry (RepoInfo r, string path, GLib.Bytes content, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error;  // null = unset
        // remote_add (name, url), remote_rename (old, new), remote_remove (name), remote_set_url (name, url): same shape
        public abstract async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error;
    }
}
```

Merge, rebase, cherry-pick, fetch, push, clone keep their roadmap signatures and are added in
Stages 6–7 (the interface grows; no reshaping).

**`CliOperations`** (`src/git/cli/cli_operations.vala`): uses the backend's `GitRunner` with a
write environment (§2) and `GitRunner.run (cwd, args, stdin_bytes, …)`; a helper
`run_with_paths (args, paths)` writes NUL-separated paths to stdin. `commit` returns the new HEAD
(`git rev-parse HEAD` after the commit, in the same job). `init` runs outside a session.

**`ErrorMapper`**: new `GitError` codes `INDEX_LOCKED`, `NOTHING_TO_COMMIT`, `HOOK_FAILED`,
`BRANCH_EXISTS`, `INVALID_REF_NAME`, `NOT_FULLY_MERGED`, `WOULD_OVERWRITE` (with the file list),
`STASH_CONFLICT`; matched on git's `LC_ALL=C` messages, each with a parser test.

**`FakeGitBackend`**: the sample repository becomes a mutable `FakeRepoState` per opened repository
(copy of `SampleRepository`): working-tree / index / HEAD file contents for the files the samples
use, the status derived from them, refs, commits (new commits get generated OIDs and take the
index snapshot), stashes, config. Every operation edits that state; reads already go through
`current_*`. No watcher exists in demo mode — `RepositorySession.resume_watcher` already falls back
to `request_refresh (scope)`.

**Services** (`src/services/operations/`):

```vala
public class OperationJob : Job {          // WRITE; refresh_after set per operation
    public delegate async void Work (JobContext ctx) throws GLib.Error;
}

public class OperationRecord : GLib.Object { string title; Oid? head_before; Oid? head_after; DateTime when; }

public class RepositoryOperations : GLib.Object {
    public bool busy { get; private set; }
    public OperationLog log { get; }
    public signal void operation_finished (OpOutcome outcome);   // ok / failed (GLib.Error) / cancelled
    public async OpOutcome stage (Gee.List<string> paths);
    public async OpOutcome commit (CommitRequest req);
    … one method per operation in §3
}
```

`RepositorySession` creates it lazily (`session.operations`) with `AppServices.operations` and the
shared `JobQueue`.

**UI plumbing** (`src/ui/factories/operation_feedback.vala`, `src/ui/widgets/confirm.vala`):
`OperationFeedback.attach (window, operations)` shows failures as an alert (once per failure);
`Confirm.ask.begin (window, title, body, destructive_label)` returns true / false.
`ActionState.bind_enabled (action, vm, "can-stage")` keeps actions in step with view model flags.

**Tests**: `test_cli_operations.vala` (suite `git`) starts here with the no-op write and the
environment (editor never started, stdin paths with spaces, newlines and leading dashes);
`test_fake_operations` (unit); `test_services_operations` (busy flag, one refresh per job, log entry,
failure outcome).

### 5.2 Stage, unstage, discard files

- `WorkingTreeViewModel`: `selection` (set of row keys, kept across refreshes like `selected`),
  `can_stage` / `can_unstage` / `can_discard`, commands `stage_selected ()`, `unstage_selected ()`,
  `discard_selected (bool confirmed)`, `toggle_row (row)` (double-click). A file both staged and
  modified appears in both lists; staging it from the unstaged list stages the working-tree
  content.
- Lists: `StatusLists.bind` switches the two list boxes to `Gtk.SelectionMode.MULTIPLE` and
  follows `selection`; right-click menu (Stage, Unstage, Discard…, Open Compare, Blame, Index
  Editor, Scoped Log, Copy path).
- Actions `repo.stage`, `repo.unstage`, `repo.discard` in the Working Tree, Standard and Log
  windows (Log: for the working-tree row of the graph later — Stage 5 registers them disabled there).
  Toolbar buttons get `action-name`s (Stage, Unstage, Discard, Delete in Local Files).
- **Stage view dialog** (`stage_view`, a workflow dialog today): list of unstaged files with check
  boxes and a diff preview, bound to a `StageDialogViewModel`; "Stage" stages the checked files.
- Discard: confirmation lists up to 10 paths and "… and N more"; tracked files →
  `discard (paths, include_staged)` (a checkbox in the confirmation: "Also discard staged changes"),
  untracked → trash in the view model through a `TrashService` interface (services, GIO only), so
  tests can check without a desktop trash. `discard` returns the paths that were staged but not in
  HEAD (it only unstages those, since restoring from HEAD would delete them); they go to the trash
  too (`OpOutcome.paths_left_untracked`).
- Many files: path lists via stdin; the 500-row list cap (4.9) means selection works on what is
  listed, and "Stage all" (`git add -A`) covers everything.

Tests: CLI (stage / unstage including renames, deletions, paths with spaces and leading `-`,
unborn repository), fake, VM (selection survives refresh, can_* flags, confirmation required),
window test (double-click stages; context menu actions exist), performance (stage 6000 files:
stall < 50 ms).

### 5.3 Hunks and lines

**`PatchBuilder`** (`src/git/patch_builder.vala`, pure): builds a unified patch for one file from a
`FileDiff` and a selection of hunk lines:

- `for_lines (FileDiff fd, Gee.Set<LineRef> selected, PatchDirection dir)` where `LineRef` =
  (hunk index, line index) and `PatchDirection` = `STAGE` (worktree → index, from a
  `WORKTREE_VS_INDEX` diff), `UNSTAGE` (from an `INDEX_VS_HEAD` diff, applied `--reverse`),
  `REVERT` (from `WORKTREE_VS_INDEX`, applied `--reverse` to the work tree).
- Unselected `+` lines are dropped (STAGE) / kept as context (reverse directions); unselected `-`
  lines become context (STAGE) / are dropped (reverse) — git's own `add -p` rules.
- Keeps `\ No newline at end of file` markers (the read diff gets a `NO_NEWLINE` line kind,
  currently skipped by `align_hunk`), CR characters, mode lines; refuses binary files, renames with
  content changes and submodules (whole-file staging only, with a clear message).
- Headers are recomputed; the patch is applied with `--recount` so small header drift is harmless.

**Changes panel**: `ChangesPanelViewModel` keeps the `FileDiff` it aligned and, per `DiffRow`, the
`LineRef`s it came from (built in `DiffAlign.align_hunk`). The display keeps the whole-file diff;
`PatchBuilder` cuts the context down to 3 lines around the selected lines when it writes the patch,
so one whole-file hunk becomes one small hunk per selected run. Commands:
`stage_block (int block)`, `stage_rows (int first, int last)`, same for unstage / revert.
`ChangesPanelViewModel.patch_source` says which directions are possible for the shown file
(unstaged file: stage, revert; staged file: unstage; commit file: none).

**Diff panes**: the selected text in either pane maps to row ranges (`DiffPanes.selected_rows ()`);
the toolbar buttons (`>> Stage`, `<< Unstage`, `× Discard`, IDs added) act on the selected rows, else
on the current block (previous / next change), else on the block under the cursor. Revert asks
first. Ribbon arrows (`>>`) stage that block on click.

Patches are `GLib.Bytes` (`apply_patch` takes bytes since the 5.1 review): the read diff must keep
raw line bytes for files that are not UTF-8 (today `Hunk` lines are made valid text), so 5.3 adds
the raw bytes to `DiffLine` and `PatchBuilder` writes those.

Tests: `test_patch_builder` (unit, ~25 cases: single line, block at start / end, adjacent blocks,
added-only / removed-only, partial modified pair, no newline at end both sides, CRLF lines, tabs,
empty file, file becoming empty) verified by applying the patches with real `git apply --check`
in `test_cli_operations`; VM tests over the fake; window test pressing the buttons.

### 5.4 Commit

- **`CommitDialogViewModel`** built from the session (today it takes sample lists): local mode lists
  `WorkingFileRow`s of all changes with check boxes, staged mode lists the index; `amend` toggles a
  prefill with HEAD's message (loaded through `commit_details`) and shows "amending 1a2b3c4d";
  `sign_off`, `no_verify`, `author` (validated "Name <mail>"); `commit ()` builds a
  `CommitRequest` (local mode: `only_paths` = checked files; untracked checked files are staged
  first in the same job). Errors keep the dialog open with the message; success closes it.
- **Commit & Push**: the push half is Stage 6 — the button stays insensitive with the tooltip
  "Push arrives with remotes support".
- **Commit boxes**: `CommitBoxViewModel` (message, amend, can_commit, commit ()) shared by the
  Working Tree commit panel (`wt_commit_text`, commit button, amend check) and Standard Local
  Files (`standard_local_commit_text`, "Commit to:"); commits the index (staged mode).
- **Message history**: the last 20 commit subjects by the configured user (`git log --author`
  through the read backend) in the commit dialog's message menu (`commit_info_btn`), and the
  draft message per repository kept in settings until it is committed.
- **Merge message**: when `MERGE_MSG` exists (a merge stopped before committing), the message is
  prefilled from it (read through the backend: `read_git_file ("MERGE_MSG")`, a small read
  addition).
- Identity missing (`user.name` / `user.email` unset): the commit is refused up front with a link
  to repository settings / preferences instead of git's error.

Hooks: `CliOperations.commit` runs through `run_with_hooks (…, { "pre-commit", "prepare-commit-msg",
"commit-msg" })` — git prints nothing itself when a hook rejects a commit, so the installed hook
decides (`HOOK_FAILED` with the hook's output), and the failure dialog offers "Commit without
hooks".

Tests: CLI (amend keeps author unless changed, sign-off trailer, `--no-verify` skips a failing
pre-commit hook, hook failure message, `--only` leaves other staged files staged, unborn
repository first commit, UTF-8 message), fake, VM (can_commit rules, amend prefill), window
(commit from the dialog and from the commit box; the graph shows the new commit after refresh).

### 5.5 Index Editor and Compare editing

- **Index Editor**: an "Edit" toggle turns the middle pane into the plain index content (no
  alignment rows, no line numbers in the text) in an editable `Gtk.TextView`; Save (`index_save_btn`,
  enabled when modified) confirms ("Replace the staged content of PATH?") and calls
  `write_index_entry` (keeps the file mode from `git ls-files -s`); leaving edit mode realigns.
  The hunk buttons (`index_stage_hunk_btn`, `index_unstage_hunk_btn`, `index_revert_hunk_btn`)
  use `PatchBuilder` on the current block of the right (stage / revert) or left (unstage) pair.
- **Compare editor**: for a working-tree target, the right pane gets the same edit toggle; Save
  writes the file (`GLib.File.replace_contents`, keeps permissions, refuses when the file changed on
  disk since it was loaded — checked with the file's modification time / etag).
- Both mark the window title with "•" while there are unsaved edits and ask before closing.

Tests: CLI (`write_index_entry` then `git diff --cached` shows exactly the edit; executable bit
kept), VM (dirty flag, save enabled, conflict on external change), window (edit + save round trip).

### 5.6 Branches

- **Add Branch dialog** (`add_branch_dialog`): `AddBranchViewModel` — name validation (git's
  `check-ref-format` rules implemented locally + existing branch names; message under the entry),
  suggestions from existing prefixes (`feature/`, `bugfix/`, … counted from the refs, replaces
  `SampleData.branch_suggestions`), start point = the graph's selected commit when opened from the
  graph, else HEAD (shown in the dialog), "Create" vs "Create and switch".
- **Switch**: double-click on a local branch; on a remote branch creates the local tracking branch
  (asks for the name when it exists already); graph "Check out" detaches (with a warning line).
  When git refuses because local changes would be overwritten (`WOULD_OVERWRITE`), offer
  "Stash and switch" (stash push, switch; the stash stays for the user to pop) or cancel.
- **Rename** (input dialog) and **delete** (`-d`; `NOT_FULLY_MERGED` → confirm → `-D`; the current
  branch cannot be deleted; the menu item is disabled).
- **Context menus** on the branches lists (Log, Working Tree, Standard My History, scoped log):
  Switch, Create branch here…, Rename…, Delete…, Create tag here…, Copy name. Remote branches and
  tags get their own menus (Switch / Create local branch; Delete tag…). Right-clicking a row in
  the graph selects that commit (`selected_index`), updating commit details and the default
  Add Branch start point.

Tests: CLI (create at commit, switch, tracking branch from a remote ref created with
`update-ref`, detached switch, rename, delete merged / unmerged, overwrite error parsed with the file
list), fake, VM (validation messages, suggestions), window (dialog creates and switches; context
menu delete with confirmation).

### 5.7 Tags and stashes

- **Input dialog** (`dialog_input` in `dialogs_workflow.ui`, screen `input_dialog`, baseline):
  replaces the transitional code-built `InputPrompt` (in `confirm.vala`) and moves Step 5.6's
  rename and tracking-branch prompts over to `dialog_input`.
  `InputDialogViewModel` with title, entry label / placeholder / validation function, optional
  message, two optional check boxes, OK label. Used for Add Tag (name, message → annotated when
  not empty, "Create at" shown), Save Stash (message, "Include untracked files", "Keep staged
  changes"), Rename Branch.
- **Tags**: `repo.add_tag` (at HEAD, or the graph's selected commit), delete from the tag context
  menu (confirmation).
- **Stashes**: `repo.save_stash`; `repo.apply_stash` applies the newest stash (asks "Apply and
  drop?" → pop); stash rows (Standard History "Stashes", Log branches panel later) get Apply, Pop,
  Drop…, Show changes (opens the stash commit in the Log's commit panels). Conflicting apply
  (`STASH_CONFLICT`) leaves the conflicts in the working tree with a message pointing at the
  Conflict Solver (Stage 7) and keeps the stash.

Tests: CLI (annotated / lightweight tag, delete; stash with untracked and keep-index, apply / pop /
drop by index, conflict detection), fake, VM, window.

### 5.8 Graph context menu, reset, revert, undo, recyclable commits

- **Graph context menu** (right-click on a row of `GraphCanvas`; selects the row first): Check out
  (detached), Create branch here…, Create tag here…, Reset current branch here ▸ Soft / Mixed /
  Hard…, Revert commit, Copy commit id, Copy message; Cherry-pick shown disabled until Stage 7.
- **Reset**: hard reset confirms and names what is lost (uncommitted changes count, commits that
  leave the branch); the HEAD before goes into `OperationLog`.
- **Revert**: `git revert --no-edit`; on conflicts the state turns REVERTING (activity text from
  4.9), the window offers "Abort revert" (`abort_operation`) until Stage 7 adds solving.
- **Undo last commit** (`repo.undo_commit`, Edit menu "Undo Last Commit"): enabled when HEAD has a
  parent and is not contained in its upstream (from the ahead count); soft reset keeps the changes
  staged; the commit message goes back into the commit box draft.
- **Recyclable commits** (`view.show_recyclable`): `LogQuery.include_reflog` (`--reflog`) for the
  graph plus one `git log --reflog --not --branches --tags --remotes HEAD --format=%H` query for the
  set to dim; rows from that set are drawn dimmed and offer "Create branch here" to recover.

Tests: CLI (reset modes, revert clean / conflicting + abort, undo), fake, graph VM (recyclable set
after a hard reset), window (context menu items enabled per row).

### 5.9 Repository settings and init

- **Repository settings** (`repo_settings`, a workflow dialog today): `RepoSettingsViewModel` with
  the identity tab (`user.name`, `user.email` local overrides; empty = unset) and the remotes tab
  (list, add, rename, remove, set URL; URL validation only syntactic — connecting is Stage 6).
  The tag-group and credential-helper widgets stay sample data (Stages 6 / 8) and are disabled.
- **Init**: repository selection "Init…" → `Gtk.FileDialog.select_folder` → `GitOperations.init`
  (initial branch from `init.defaultBranch`, else `main`) → registry → open in the configured main
  window. Refuses folders that are already inside a repository unless confirmed (nested repo).

Tests: CLI (config set / unset, remote add / rename / remove / set-url, init with default branch),
VM, window (settings dialog saves; init creates and opens).

### 5.10 End-to-end workflow, live behaviour, performance

- `test_local_workflow` (integration suite): a real repository, the Working Tree and Log windows,
  every step of exit criterion 1 through window actions and view model commands; after each step the
  lists, graph and branches panels show the new state (watcher off: refreshes come from the jobs).
- With the watcher on: an operation suspends it, so one operation gives one refresh; changes made in
  a terminal during an operation still arrive afterwards (Stage 3 guarantee) — tested.
- Performance: stage / unstage / discard 6000 files, commit with 6000 staged files, switch between
  branches differing in 5000 files: no main-loop stall over 50 ms (harness from 4.9 extended).
- Two windows on one repository: an operation in one updates the other.

### 5.11 Baselines, docs, CI

- New baselines: `input_dialog`; changed: commit dialog (real status), add branch dialog, stage
  view, repo settings (bound tabs), Working Tree / Local Files (selection, enabled buttons).
- README (status, operations), git-backend.md Stage 5 result, this plan's progress table.
- `./ci.sh` desktop and headless.

## 6. Risks

| Risk | Mitigation |
|---|---|
| Patches that do not apply (CRLF, `core.autocrlf`, whitespace settings, files changed since the diff was read) | `--recount`, patches built from git's own hunk lines (not from display rows), the diff is reloaded right before building the patch, `git apply --check` first; failures show git's message and reload the diff. |
| `index.lock` held by another tool (IDE, `git gc`) | `INDEX_LOCKED` → one automatic retry after 300 ms, then an alert with "Retry". Never delete the lock. |
| Hooks that need a terminal (husky, pre-commit prompting) | `GIT_TERMINAL_PROMPT=0`, stdin closed; hook output shown; "Skip hooks" (`--no-verify`) offered in the failure dialog. |
| GPG / SSH signing prompts | Left to gpg's pinentry / ssh-agent; a signing failure maps to its own message with the config key to check. |
| Long operations (huge `add`, `switch` with many files) | They run in the job queue off the main loop already; the status bar shows the running job; cancel via the job (SIGTERM) stays available. |
| Demo mode drifting from real git behaviour | Fake tests mirror the CLI tests case by case (same assertions on the resulting status / refs). |
| Losing work | Confirmations, trash for untracked files, `OperationLog`, recyclable commits; undo for the last commit. |

## 7. Progress

| Step | Status |
|---|---|
| 5.1 Foundations | ✅ 2026-12-04 — `GitOperations` API and request types; `CliOperations` (write environment, stdin path lists, one index-lock retry; later steps' operations are marked stubs); `ErrorMapper` write errors; `FakeGitBackend` per-repository mutable state; `RepositoryOperations` + `OperationJob` + `OperationLog` (one refresh per operation, verified with the watcher on and off); status-bar activity and flash; `OperationFeedback` alerts; `Confirm`; `ActionState`. **Review fixes:** the session ↔ operations reference cycle leaked every closed session (operations now hold the session weakly, jobs take it from the job context); the option dialog always reported its check box unticked; a failure alert was dropped when another repository's window was active; failing hooks are detected from the installed hooks (git prints only the hook's output) via `run_with_hooks`; `discard (include_staged)` no longer deletes files that are not in HEAD (returns them for the trash); patches are bytes; `write_index_entry` matches its path literally and keeps the stage-0 mode; the index-lock retry no longer yields inside a catch clause or reuses the caller's argument array after a yield; Escape closes the hand-built dialogs; the demo's other sample repositories get their own files. Tests: real dialog, alert routing across repositories, session freed after release, lock retry, discard, hooks, literal paths, non-UTF-8 patch, the full write environment |
| 5.2 Stage, unstage, discard files | ✅ 2026-12-04 — Multi-selection working-tree lists (Working Tree, Local Files) kept across refreshes; double-click stages / unstages (renames: both paths); `repo.stage`, `stage_all`, `unstage`, `discard`, `delete_files`, `copy_path`, `stage_view` with enabled states from the selection, busy writes and (Standard) the visible mode; right-click menus; toolbar buttons; Log registers the actions disabled; Stage dialog bound (`StageDialogViewModel`: check boxes, diff preview, 500-row cap). Discard asks first (up to 10 names, "… and N more", "Also discard staged changes"); untracked files and staged new files go to the trash (`TrashService`, async; demo mode edits the fake repository only). Fake backend stage / unstage / discard with recomputed status. **Review fixes:** a file the trash refused made the retry delete *every* untracked file permanently — now each file is tried, only the refused ones are offered (`DiscardResult.refused_paths`, `delete_refused`); a refresh that replaced the rows emptied the selection and reloaded the diff (`replacing_rows` guard); trash failures were silent (alert unless an operation already reported it); trashing ran synchronously on the main loop (`trash_async`, permanent delete in a worker thread); the Stage dialog had no row cap and rebuilt on every refresh; staging a conflicted file that still has markers is refused with an explanation (`ConflictMarkers`); "Delete" was wired to discard (now `repo.delete_files`: move to the trash); dangling symlinks were skipped as missing; demo trash only knew the main repository; discard did not check for a running write. **Measured:** staging all 6000 files through the window path (lists, Stage dialog view model, diff) takes 159 ms, longest main-loop stall 53 ms — the GTK list replacing 500 rows; virtualised lists are on the Stage 9 list. |
| 5.3 Hunks and lines | ✅ 2026-12-04 — `PatchBuilder` (pure; `git add -p` rules for stage / unstage / revert, context cut to 3 lines, raw line bytes and C-quoted paths, refuses binary / renames / submodules); diff rows keep their hunk `LineRef`s; `ChangesPanelViewModel` stage / unstage / revert of a block or selected rows, refetching an exact diff when whitespace is ignored; diff panes map text selections (side by side and unified) to rows, else the current change, else the change under the cursor; `>> Stage` / `<< Unstage` / `× Discard` buttons (Discard asks first) and ribbon click; fake `apply_patch`; writes drop the shared `cat-file --batch` reader so later reads see the new index. **Review fixes:** a last line without a newline split across the selection produced an invalid patch that `git apply` glued into one line (`p\nqz`) — markers are now computed per side and such lines written as `-`/`+`; hunk staging is disabled (and refused) on diffs cut at the size limit; the reader is retired after its current read instead of killed mid-read (a read in flight hit a GLib critical); moving to a change clears an old text selection; one diff reload per hunk operation; `view.stage_hunk` / `unstage_hunk` / `revert_hunk` actions. Tests: 25 `PatchBuilder` cases, real-git apply incl. five no-newline splits, reader in flight, truncated diff, single reload, navigation and actions. One unexplained one-off failure of the 5.1 hook test under parallel load (not reproduced in 40+ runs; the test now prints git's message if it recurs) |
| 5.4 Commit | ✅ 2026-12-04 — `GitBackend.read_git_file` (`git rev-parse --git-path`, used for `MERGE_MSG`); `CliOperations.commit` (`--amend`, `--signoff`, `--no-verify`, `--author`, `-F -` or temp message + NUL `--pathspec-from-file=-` for huge path lists, `--only` staging untracked checked files first, hooks via `run_with_hooks`, unborn repo & UTF-8 messages); `FakeGitBackend.commit` + `read_git_file` + `q.author` log filter; `SettingsService` per-repo `commit-drafts` (`get_commit_draft` / `set_commit_draft`) and recent commit messages; `RepositoryOperations.retry_commit_without_hooks` + `OperationFeedback` `"Commit Without Hooks"` action on `GitError.HOOK_FAILED`; shared `CommitHelpers` + `CommitDraftHelper` + `CommitBoxViewModel` + `CommitBoxBinder` binding both Working Tree and Standard Local Files commit boxes (draft persistence, `MERGE_MSG` prefill, amend prefill + `"Amending <short>"`, `"Commit to:"`, push disabled with `"Push arrives with remotes support"`); `CommitDialogViewModel.for_session` + `CommitDialogView` (local vs staged modes, amend/sign-off/no-verify/validated author, message history menu from `git log --author` in `commit_history_btn`, identity check linking to `repo_settings`, unresolved conflict blocking & concluding merge/cherry-pick/revert whole-index commit, rename `orig_path` inclusion, keeping dialog open on errors and closing on commit or hook retry); updated visual baselines (`commit_dialog.png`, `working_tree_window.png`, `standard_local_files.png`). Tests: CLI (`read_git_file`, unborn UTF-8 commit, amend keeping/overriding author, sign-off, `HOOK_FAILED` + `--no-verify`, `--only` leaving other staged files staged), fake, VM (`CommitBoxViewModel` & `CommitDialogViewModel.for_session`), window (commit from boxes & dialog, `"Commit Without Hooks"` retry, graph refresh, weak-ref finalization). |
| 5.5 Index Editor and Compare editing | ✅ 2026-12-05 — Shared `EditableBufferModel` / `DirtyClosable` / `EditBufferState` (`edit_state.vala`) and `ChangesPanelViewModel.prepare_patch_for_selection` (`PatchPrepResult.needs_reload`); `CliOperations.write_index_entry` (`hash-object --no-filters` + `expected_oid` conflict guard) & `FakeGitBackend.write_index_entry` (`index_entry_oid`, preserves mode, clears conflicts); services-level `WorktreeWriter` / `GioWorktreeWriter` (NOFOLLOW_SYMLINKS, regular-file & mtime/etag checks) + `DemoServices.DemoWorktreeWriter` (removing UI fixture imports); `IndexEditorViewModel` / `IndexEditorView` (`index_edit_toggle` plain-text editing, `read_index_consistent` before/after OID consistency loop, confirmed save + buffer reload from index + `GitError.CONFLICT` Reload prompt, `O(1)` `Gtk.TextBuffer.modified` dirty tracking, irreversible post-save undo boundary, `max_diff_bytes` & strict UTF-8 guards, conflicted / staged-deleted notes, hunk stage/unstage/revert, `HIGH_IDLE + 15` coalesced rendering + `DiffPanes.prevalidate_on_frame` on `GdkFrameClock::update.connect_after` and `::layout` fixing `:backdrop` CSS restyle mid-paint `GtkBox` allocation warning, `repo.unstage_all` rename paths); `CompareViewModel` / `CompareEditorView` / `DiffPanes` (working-tree editing, symlink read-only note & refusal, mode toggles/actions/ribbons/stripes disabled while editing, guarded scroll sync, note: Compare writes directly through `WorktreeWriter` outside the job queue/watcher suspend so a save triggers two status refreshes — watcher + `refresh_now` — as expected). Tests: CLI (filters `--no-filters` CRLF `1 1`, lost-update `CONFLICT`, executable `100755`), fake, VM (non-UTF-8 `0xE9` in both editors, lost-update, symlink & size limits, conflicted & staged-deleted entries, `unstage_all` rename), window (100/100 direct sequential runs, 128/128 parallel runs, `--repeat 20` 20/20 pass, binary toggle reset + explicit reload before re-entering edit, ribbons/stripes hidden & mode disabled, undo cleared, `unstage_all` rename), desktop `./ci.sh --keep` and headless `./ci.sh --headless --keep` (`Ok: 58, Fail: 0`). |
| 5.6 Branches | ✅ 2026-12-05 — `RefNameRules` (`src/git/ref_name_rules.vala`: `validate_branch_name`, `validate_tag_name`, `suggest_branch_prefixes`); `ErrorMapper` (`"invalid reference"` → `GitError.NOT_FOUND`, `WouldOverwriteFiles` / `parse_would_overwrite_details` tracked + untracked lists, `used by worktree at '` → `"Branch '...' is checked out in another worktree (...)."` `GitError.LOCKED`); `CliOperations` (`create_branch` incl. empty start on unborn checkout, `switch_to` local / remote tracking with optional `new_local_name` / `--detach`, `rename_branch`, `delete_branch`, `stash_push`); `FakeGitBackend` matching implementations (`UpstreamTrack`, `ensure_checkout_allowed` + tracked/untracked overwrite messages, conflict check before mutating refs on `create_branch`, unborn `create_branch`, `delete_branch -d` upstream reachability before falling back to HEAD, `ensure_head_tree_saved`); `AddBranchViewModel` (`validate_new_branch_name` incl. branch-vs-folder collision checks with `exclude_branch` so renaming `feature` ↔ `feature/x` ignores the branch's old name, `is_unborn` / `can_create_only` disabling Create on unborn repos, HEAD banner showing branch + short commit id, dynamic `suggestions`, `start_point`), `InputDialogViewModel` (`for_rename_branch` passing `old_name` as `exclude_branch`, `for_local_branch_name`), `BranchesPanelViewModel` (`has_local_branch`, `default_local_name_for_remote`); `ViewContext` (`start_commit`, `start_label`, `for_branch_start`) and `View.open_from_context`; `OpOutcome` caller-opted error suppression replacing `OperationFeedback` title matching + `OperationFeedback.show_custom_error`; `Confirm.choose` (`set_choose_test_handler`) & `InputPrompt` (noted for replacement by `dialog_input` in 5.7); `AddBranchDialogView`, `BranchActions` (`open_add_branch_at`, shared `run_stash_and_retry` for `offer_stash_and_switch` & `offer_stash_and_create` with `--include-untracked` detection and before/after stash comparison before attributing `stash@{0}` on retry failure, `"Switch to '...' "` default vs `"Create With Another Name…"` when existing local branch tracks that remote, disabled `switch_current_branch` / `delete_current_branch` / `create_tag_at` / `delete_tag`), `ContextMenu` empty-menu guard, `PanelRows` (`set_activate_on_single_click (false)`, double-click + dynamic right-click context menus across `bind_local_branches` / `bind_branches_with_groups` / `bind_all_refs`), `GraphCanvas` commit context menu (`Check Out…`, `Create Branch Here…`, `Create Tag Here…`, `Copy Commit ID`); wired into `StandardWindowView`, `WorkingTreeView`, `LogWindowView`, `ScopedLogView`, and `ui/main_log_window.ui` / `ui/main_working_tree_window.ui`; updated `add_branch_dialog.png` baseline (420×235). Tests: CLI (`test_branch_operations_cli` incl. `at-c1` ↔ `at-c1/sub` rename, combined tracked+untracked parse, upstream `-d`, worktree lock, unborn), fake (`test_fake_branch_operations` incl. upstream `-d` & unborn), VM (`test_add_branch_and_input_dialog_view_models` incl. path collisions & rename own-name exclusion, HEAD banner, unborn), window (`test_branches_step56_dialog_menus_switch_rename_delete_and_stash` incl. Nit 8 choice, `test_branches_step56_review_stash_and_errors` covering Create-and-Switch + Stash, untracked `-u` stash to `^3`, post-stash failure alerts with & without new stash, and unsuppressed `switch_to` alert). |
| 5.7 Tags and stashes | ✅ 2026-12-05 — Shared `dialog_input` (`ui/dialogs_workflow.ui`), `InputDialogView` (`input_dialog`, registered in `ScreenRegistry` and `ui/launcher_window.ui`, replacing `InputPrompt` in `confirm.vala` and migrating 5.6's rename/tracking prompts); `View.load_ui_window`, `ViewContext.inspect_commit` / `for_inspect_commit`, and `CommitPanels` + `LogWindowView` initial-commit inspection override (`nogit-keep-override`) for `"Show Changes"`; `ErrorMapper` (`"log for '" ... "only has "` → `GitError.NOT_FOUND`, `format_stash_untracked_error` → `GitError.STASH_UNTRACKED_EXISTS`); `RefNameRules.validate_unique_ref_name` shared between `AddBranchViewModel` and `InputDialogViewModel.validate_new_tag_name` (`v1` vs `v1/rc1` path collisions); `CliOperations` (`create_tag` lightweight & annotated `--cleanup=whitespace -F -` keeping `#` lines, `delete_tag`, `stash_push` detecting `"No local changes to save"` and throwing `NOTHING_TO_COMMIT` with untracked hint, `ensure_stash_matches` verifying `stash@{N}` OID before `apply` / `pop` / `drop` or throwing `GitError.CONFLICT`, `stash_apply` mapping `STASH_UNTRACKED_EXISTS` vs `STASH_CONFLICT`, `stash_drop`); `CliBackend` (`commit_details` & `diff` inspecting 3rd parent `"untracked files on "` of `-u` stashes); `FakeGitBackend` matching `create_tag`, `delete_tag`, `stash_push` (`NOTHING_TO_COMMIT`), `stash_apply` (expected OID guard, tracked changes applied before `STASH_UNTRACKED_EXISTS`, non-conflicting files applied alongside `STASH_CONFLICT`), `stash_drop`, and snapshot copies on `refs`/`stashes`; `BranchesPanelViewModel` (`has_stashes`, `has_local_changes`, `stash_at`); `RepositoryOperations` (`stash_push` optional `suppress_all_errors` kept true for 5.6 auto-stash retry, `stash_apply`/`stash_drop` forwarding expected OID, status refresh on `STASH_UNTRACKED_EXISTS`); `OperationFeedback` `STASH_CONFLICT` alert offering Conflict Solver vs `STASH_UNTRACKED_EXISTS` alert (`"Untracked Files Not Restored"`, no Conflict Solver); `TagAndStashActions` (`repo.add_tag`, `create_tag_at`, `delete_tag`, `save_stash` disabled when clean, `apply_stash` capturing `stash@{0}` OID before prompt, `apply_stash_index`/`pop_stash_index`/`drop_stash_index`/`show_stash_changes` carrying `"N|oid"` and loading real `commit_details` before opening `log_window`); `PanelRows.bind_stashes`; `input_dialog.png` baseline. **Review fixes:** `--cleanup=whitespace` on `tag -a -F -`; `"N|oid"` + OID check on stash apply/pop/drop; clean/untracked-only `stash_push` errors + disabled `repo.save_stash`; distinct `STASH_UNTRACKED_EXISTS` error/alert and fake parity on untracked collisions and non-conflicting files during conflicts; `-u` 3rd-parent files & diffs + real `commit_details` in Show Changes; shared tag folder-collision validation. Tests: CLI, fake, VM, window (review regressions across Findings 1–8), desktop `./ci.sh --keep` and headless `./ci.sh --headless --keep`. |
| 5.8 Graph context menu, reset, revert, undo, recyclable commits | ✅ 2026-12-05 — `LogQuery.include_reflog` / `LogQuery.extra_revisions` & `GitBackend.recyclable_commits` (`CliBackend` `git log --format=%H --reflog --stdin --not --branches --tags --remotes [HEAD]` feeding `^<stash>` over stdin and streaming `extra_revisions` / `include_reflog` OIDs via `git log --stdin` to avoid `E2BIG` argv limits + `CachedGitBackend` pass-through + `FakeGitBackend` matching `mutated_reflog_oids` / `live_reachable_oids` incl. stashes); `CliOperations` & `FakeGitBackend` `reset` (`--soft` / `--mixed` / `--hard`, keeping untracked files using pre-reset tracked set), `revert` (`--no-edit`, `OpStatus.CONFLICTS` → `RepoState.REVERTING`), and `abort_operation` (`revert`/`merge`/`cherry-pick`/`rebase`/`am --abort`); `GraphPanelViewModel` (`show_recyclable` querying `recyclable_commits` into `extra_revisions` rather than walking `--reflog` stashes, `has_selection`, `can_revert_selection`, `is_recyclable_at`, `rows_changed ()` after load); `RepositoryStatusViewModel` (`in_abortable_state`, `abort_label`, `can_reset`, `can_undo_commit` requiring a single parent and `ahead > 0` or no upstream, conservatively off when `[gone]`); `CommitBoxViewModel` (`flush_draft` + `settings.changed` syncing non-empty drafts across windows without clearing on empty commits); `RepositoryOperations.reset_with_summary`; `HistoryActions` (`repo.reset_commit` disabled during abortable states, confirming on hard reset with dirty & leaving commit counts and noting leaving commits in soft/mixed summaries, `repo.revert_commit` / `repo.revert` disabled on merge commits, `repo.undo_commit` rejecting root & merge commits, flushing & preserving any non-empty draft below the undone commit's message and noting the commit box in the status summary, `repo.abort_operation`, `repo.copy_commit_message`, disabled `repo.cherry_pick_commit`, `view.show_recyclable`); `GraphCanvas` context menu per row (`Create Branch Here…` first on recyclable rows; `Soft`/`Mixed` insensitive on HEAD; `Revert Commit` insensitive on merges) + dimmed recyclable rendering; wired into `StandardWindowView`, `LogWindowView`, `WorkingTreeView`, `ScopedLogView`, and `.ui` Edit/View/header menus & abort button. **Review fixes:** excluded live `refs/stash` tips from `recyclable_commits` and avoided `--reflog` in the graph walk, streaming `extra_revisions` / `^<stash>` over `--stdin` (avoiding `E2BIG`); preserved existing commit drafts across Undo Last Commit with commit-box status summary; disabled `can_undo_commit` on merge commits and blocked merge commits in `run_undo_commit`; disabled `Revert Commit` / `repo.revert` on merge rows; per-row context menu ordering/sensitivity (`HEAD`, merge, recyclable, normal); disabled `repo.reset_commit` while in an abortable state (`REBASING`, `REVERTING`, etc.); added leaving-commit status note for soft/mixed resets. Tests: CLI (incl. 60,000-entry `extra_revisions` `--stdin` >2.4 MB check), fake, VM, window (Findings 1–6 & Nit 7), visual baselines unchanged. |
| 5.9 Repository settings and init | ✅ 2026-12-05 — `RefNameRules` (`validate_remote_name`, `validate_unique_remote_name`, syntactic `validate_remote_url`); `ErrorMapper` (`"no such remote"` → `GitError.NOT_FOUND`); `CliOperations` (`set_config` local `--unset-all` / set `-- <key> <val>`, `remote_add` / `remote_rename` / `remote_remove` / `remote_set_url` with `--`, `init` reading `init.defaultBranch` outside any enclosing repo with `main` fallback and initial branch validation); `FakeGitBackend` (`FakeRepoState.empty_initialized`, `open` lookup for initialized repos, `set_config` local overrides over global entries, `remote_add`/`remote_rename`/`remote_remove`/`remote_set_url` updating config, remote refs and `UpstreamTrack`, `init`); `RepoSettingsViewModel` (`user_name` & `user_email` local overrides with global/system hint & unset-on-empty, `RemoteConfigRow` list + `begin_add_remote`/`apply_remote_form`/`remove_remote` with syntactic validation); `RepoSettingsView` & updated `dialog_repo_settings` stack (`Git Config`, disabled `Credential Helper` & `Tag-Grouping` sample tabs, `Remotes` add/rename/set-url/remove UI, disabled `Git LFS`), `repo.repo_settings` action in `HistoryActions` (wired to Standard, Log, Working Tree, Scoped Log), updated `repo_settings.png` visual baseline; `RepoSelectionViewModel` (`can_init = true`, `find_enclosing_repo_root` / `check_inside_repository`, `init_repository` refusing nested folders unless allowed) & `RepoSelectionView` (`repo_sel_init_btn` + `Gtk.FileDialog.select_folder` + nested confirmation + `open_init_from_app` bound to `app.repo_init` in `Application`, opening the configured `MainWindowStyle`). Tests: CLI (`test_config_remotes_and_init_cli`), fake (`test_fake_config_remotes_and_init`), VM (`test_repo_settings_and_init_vm`), window (`test_repo_settings_and_init_window`), visual baseline (`25/25`). |
| 5.10 End-to-end workflow, live behaviour, performance | ✅ 2026-12-05 — Added watcher-on real-operation test in `tests/test_watcher.vala` (`/services/watcher/real_op_single_refresh_and_external_edit`) confirming `RepositoryOperations.stage` & `commit` trigger 1 refresh each while concurrent external disk edits stay quiet during the write and arrive after resume. Added `tests/test_local_workflow.vala` (`nogit:local_workflow`, suite `integration`) with `test_local_workflow` (watcher off; simultaneous Working Tree + Log windows; edit → stage hunk + single line via `view.stage_hunk` → commit → amend in Commit Dialog → create & switch branch in Add Branch Dialog → stash → switch back → pop stash → delete branch, verifying live two-window sync throughout) and `test_perf_large_repo_writes`. Fixed 6k/5k main-loop stalls (previously 708 ms / 162 ms / 55 ms) by moving `StatusV2Parser.parse_bytes` and `DiffTreeParser.parse_bytes` onto worker threads (`AsyncUtil.run_in_thread`), precomputing `has_staged`/`conflict_count` on `StatusSnapshot`, avoiding `StringBuilder` status signatures in `WorkingTreeViewModel` (`MAX_LIST_ROWS = 200`), and adding `ChunkedListMirror` (16-row idle batches, 200-row UI cap) for status and commit file `Gtk.ListBox`es. **Measured** with Working Tree + Log open (`PerfMonitor.stall_count == 0`): stage(6k) 998 ms (max stall 27 ms), unstage(6k) 474 ms (19 ms), commit(6k) 376 ms (29 ms), discard(6k) 485 ms (11 ms), branch switch(5k) 280 ms (24 ms). |
| 5.11 Baselines, docs, CI | ✅ 2026-12-05 — Verified all 25 PNG visual baselines (`nogit:visual_baseline` `OK`), updated [README.md](../../README.md), [git-backend.md](../../git-backend.md), and Stage 5 progress table, and verified clean desktop (`./ci.sh --keep`) and headless Weston (`./ci.sh --headless --keep`) CI runs. |
