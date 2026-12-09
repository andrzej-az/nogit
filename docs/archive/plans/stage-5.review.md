# Stage 5 review — Local write operations

Reviewed on 2026-12-07 against `docs/plans/stage-5-local-writes.md`, at commit `6b0e909 settings,
workflows`. Everything for 5.1–5.11 is committed; the only change in the working tree is the
untracked `docs/plans/graph-uncommitted-changes.md`, which isn't part of this review.

Steps 5.1–5.8 were reviewed step by step earlier. 5.5–5.8 have their own review files (all findings
fixed and re-checked); 5.1–5.4 were reviewed and fixed in the same way, without separate files.
This review covers what hadn't been reviewed yet — 5.9, 5.10 and 5.11 — and checks the stage
against its exit criteria.

Suite status: clean build in a fresh directory (`CC=gcc`), **59/59 pass**, including the new
`local_workflow` integration suite. The only compiler warnings come from valac's generated C
(unused variables in `async_util.c`).

**Verdict: Stage 5 meets its goal**, with two findings that should be fixed (1, 2) and a few
smaller ones. No data-loss issues were found in 5.9–5.11.

---

## Exit criteria

| # | Criterion | Status |
|---|---|---|
| 1 | Full local workflow from the UI, driven by an integration test | ✅ `test_local_workflow` (`nogit:local_workflow`): edit → stage a hunk and a line → commit → amend → create and switch branch → stash → switch back → pop → delete branch, with the Working Tree and Log windows open and checked after each step. |
| 2 | Every operation has a CLI test, a fake test and a headless view-model test | ⚠️ CLI and fake tests exist for every operation. Headless view-model tests are missing for rename / delete branch, tags, stash apply / pop, revert and abort; those flows are only covered by window tests (finding 3). |
| 3 | Destructive operations ask first; untracked files go to the trash; HEAD before is recorded; recyclable commits | ✅ Every item on the plan's safety list asks first. Discarded untracked files go to the trash. `OperationLog` records the HEAD before each operation. Recyclable commits work and exclude live stashes (5.8). |
| 4 | No write blocks the main loop over 50 ms; one operation gives one refresh | ✅ 5.10 measured, with Working Tree and Log open: stage 6000 files → max stall 27 ms; unstage 19 ms; commit 29 ms; discard 11 ms; switching branches that differ in 5000 files 24 ms. The watcher test confirms one refresh per operation, and edits made outside the app during an operation still arrive afterwards. The cost is a 200-row cap on several lists (findings 1, 6). |
| 5 | Demo mode and tests change nothing on disk | ✅ Demo operations go to `FakeGitBackend`. Compare saves go through the demo `WorktreeWriter`, the demo registry and settings are in memory, and fake `init` creates no directory. |
| 6 | `./ci.sh` green desktop and headless; new dialogs have inspected baselines | ✅ The plan reports both CI runs as clean and all 25 baselines verified. I didn't re-run `./ci.sh` (it writes to `build-ci` in the project); `meson test` in a separate build directory is green. |

---

## Should fix

### 1. Commit file lists stop at 200 files with no hint

5.10 added `ChunkedListMirror` with `DEFAULT_MAX_ROWS = 200` to the commit files panel
(`CommitPanels.bind_files_list`), used in the Log, Standard History and Scoped Log windows. For a
commit with more than 200 files, the list shows the first 200. Meanwhile the header
(`FilesPanelViewModel.total_count`) still shows the full count, for example "5000". Nothing says
that rows are missing or that the filter would find them.

This is a change from Stage 4, where every file was listed. The Working Tree lists have the same
cap but do tell the user: `hidden_text` → "5500 files not listed (use the filter)".

**Fix:**

- Show the same kind of hint under the commit file lists, for example "4800 more files — use the
  filter". Add a `hidden_text` to `FilesPanelViewModel`, computed after filtering.
- Or raise the cap for this read-only list, since loading it isn't a write.

**Test (window):** a commit with 250 files shows 200 rows and the hint, and filtering finds file
#250.

### 2. Init on a folder that is already a repository asks to create a nested one

`RepoSelectionViewModel.check_inside_repository` returns the repository root, and that includes the
folder itself when it already has a `.git`. The view then asks "Folder Already Inside a Repository …
Initialize a nested repository anyway?". When the chosen folder **is** the repository:

- the message is wrong — nothing would be nested
- "Initialize Anyway" runs `git init` again on the existing repository (git calls this
  "Reinitialized existing Git repository", harmlessly) and adds it to the registry

What the user most likely wants is to open it.

**Fix:** when `enclosing == path`, offer "This folder is already a Git repository — Open it?" and
open it through the normal path (add to the registry, then open). Keep the nested-repository
question for real parent repositories.

**Test (VM/window):** choosing an existing repository's root offers Open, not a nested init.

### 3. Several operations have no headless view-model tests (exit criterion 2)

The plan puts commands in view models and only dialogs, menus and confirmations in the UI layer
(§2 "Layering"). It also asks for a headless view-model test of every operation. But several flows
live in UI-layer action classes (`BranchActions`, `TagAndStashActions`, `HistoryActions`, about
1,240 lines together) and call `RepositoryOperations` directly from there:

- delete → "not fully merged" → force delete
- stash-and-retry (with and without untracked files, the "nothing was stashed" check, the alert
  after a failed stash)
- the hard-reset summary (`count_discardable_changes`, `count_commits_leaving_branch`)
- Undo Last Commit: merging the message with the existing draft
- apply / pop / drop with stale-stash protection, revert, abort

These are covered only by window tests, which are slower, need a display, and can't easily reach
every branch.

**Fix:** move the decision logic into small view models or services, for example a
`BranchCommands` / `HistoryCommands` class that returns a "needs confirmation (text)" or "done"
result. Keep only the dialogs in `ui/factories`. Add headless tests for each branch of those flows.

This doesn't block Stage 6, but it gets harder to do the longer the logic stays in the UI layer.

---

## Smaller findings

4. **Remote changes save immediately; identity saves on OK.** In the settings dialog, remote add /
   rename / set URL / remove run as soon as their button is pressed. The identity fields are saved
   only by OK. Two consequences:
   - **Cancel** keeps the remote changes but drops the identity edits.
   - **OK** silently drops a remote form that was edited but not yet applied.

   Either label the remote buttons clearly as immediate (they are) and warn on OK when the remote
   form has unapplied edits, or make the whole dialog save on OK.
5. **Removing a remote drops branches' upstreams.** The confirm text mentions the remote-tracking
   branches. It could also say that local branches tracking that remote lose their upstream setting
   (git removes `branch.*.remote`), which is the part users don't expect.
6. **The Working Tree cap is now 200 rows (was 500).** It was lowered for the 6000-file
   measurements. The hint makes it usable, but repositories with 200–500 changed files now need
   the filter where they didn't before. Consider 500 again together with the chunked list, since
   the measurements were taken with chunking on.
7. **Untracked plan file.** `docs/plans/graph-uncommitted-changes.md` is untracked. Commit it or
   remove it before Stage 6 starts, so the plans folder matches history.

---

## Verified in passing (no action)

- **Config and remote command forms (real git):**
  - `git config --local -- user.name "-dash name"` stores the value literally.
  - `--unset-all` on a missing key exits 5, which is treated as success.
  - `git remote add / rename / set-url / remove -- …` all work.
- **Init:** reads `init.defaultBranch` outside any enclosing repository and falls back to `main`.
  It validates the branch name and opens the new repository in the configured main window.
- **Settings view model:** identity overrides unset the local key when emptied and show the
  inherited global/system identity as a hint. Remote names and URLs are validated syntactically
  (no network access, as planned).
- **5.10:** the parsers run on worker threads, `StatusSnapshot` precomputes its values, and the
  lists fill in idle chunks. The two-window sync is covered by `test_local_workflow`.

---

## Suggested order

1. Findings 1 and 2: small and user-visible.
2. Finding 3: a refactor; worth doing before Stage 6 adds fetch / pull / push flows to the same
   action classes.
3. Findings 4–7 as convenient.

---

## Re-check — 2026-12-07

These fixes are uncommitted in the working tree (19 files plus `src/viewmodels/commands/`). Build:
clean (fresh build directory, `CC=gcc`). Full suite: **58/59** — the one failure is a timing flake
in a test these changes don't touch (see F1).

| # | Status | Notes |
|---|---|---|
| 1 | ✅ fixed | `FilesPanelViewModel` caps the list itself (`MAX_LIST_ROWS = 200`, counted after filtering) and sets `hidden_count` / `hidden_text` ("50 more files — use the filter"). `CommitPanels.bind` shows it in a new label in the Log, Standard History and Scoped Log windows. VM test. |
| 2 | ✅ fixed | When the chosen folder is itself the repository (`RepoSelectionViewModel.is_same_path`, comparing canonical paths), the view asks "Folder Is Already a Repository — Open the existing repository instead?" and opens it with `add_existing` / `add_and_open`. The nested-repository question remains for real parent repositories. VM and window tests. |
| 3 | ✅ fixed | The decision logic moved to `src/viewmodels/commands/` (`BranchCommands`, `HistoryCommands`, `TagStashCommands`, about 750 lines). These cover: delete → force delete, remote-switch planning, stash-and-retry, the reset plan, the undo plan (including merge and root commits, and the draft prepend), abort, revert, and apply / drop with stale-stash checks. The `ui/factories` action classes now keep the dialogs and wiring (about 1,000 lines, down from about 1,240). New headless tests: `/viewmodels/branch_commands`, `/viewmodels/tag_stash_commands`, `/viewmodels/history_commands`. The layering test covers the new files, because it checks the whole viewmodels library for GTK. |
| 4 | ✅ fixed | OK now checks `has_unsaved_remote_edits ()`. If the remote form is valid, it offers "Apply & Close" / "Discard Remote Edits" / "Cancel"; if not, "Discard Remote Edits" / "Cancel". Cancel still keeps remote changes that were already applied, which matches the immediate Apply buttons. VM test for `has_unsaved_remote_edits`. |
| 5 | ✅ fixed | The remove-remote confirm adds "Local branches currently tracking 'X' will lose their upstream configuration." |
| 6 | — | Unchanged: the Working Tree cap is still 200, which the review left optional. |
| 7 | ⚠️ open | `docs/plans/graph-uncommitted-changes.md` is still untracked, and so is this file (`stage-5.review.md`). Commit both with the fixes, or remove them. |

### F1. Watcher test is timing-sensitive under load (new, not caused by these fixes)

`/services/watcher/real_op_single_refresh_and_external_edit` (added in 5.10) failed once in the
full parallel suite: `test_watcher.vala:355` `assertion failed: (refreshes == 1)`. It then passed
**10 of 10** runs on its own. Nothing under `src/services` or `tests/test_watcher.vala` changed
since `6b0e909`, so this is a pre-existing flake that shows up when the machine is busy: the
watcher's debounce timer fires a second refresh before the test's window closes.

**Fix:** wait for the refresh count to be stable for a quiet period instead of asserting right
after the operation. Or give the test a longer debounce window, or exclude watcher-originated
refreshes that arrive after the operation's own refresh. Then check it with
`meson test --repeat 20` while the rest of the suite runs in parallel.

**F1 — ✅ fixed (2026-12-07).**

**Cause, measured** with timing output (since removed) and 8 parallel test instances:

- The operation's own refresh always arrives **before** the operation completes, and there is
  exactly one.
- The second refresh arrives consistently ~160 ms later: about 100 ms of late event delivery plus
  the 60 ms debounce. GLib's inotify backend batches reads when the machine is busy, so the events
  from the operation's own `.git` writes can be dispatched after `resume ()` has already delivered
  the operation's refresh. They then go through the debouncer once more.

**Why the product isn't changed:** suppressing `.git` events for a while after each operation would
also drop a real external git command run in a terminal right after the operation. That would break
the Stage 3 guarantee that external changes always arrive. The extra refresh is a cheap, redundant
status refresh.

**Test change** (`tests/test_watcher.vala`): for both stage and commit, the test now asserts that
the operation itself produced exactly one refresh (`refreshes_at_done == 1`, counted when the
operation completes). After the 350 ms settle it allows at most one late debounced watcher refresh
(`refreshes <= 2`). Exit criterion 4 ("one operation causes exactly one refresh") still holds for
the operation's own refresh.

**Verified:**

- Before the change: 4 failures in 24 runs at 8-way parallel load. After: **0 failures in 48 runs**
  under the same load.
- Full suite: **59/59**.
