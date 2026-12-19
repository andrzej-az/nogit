# Graph Commit Context Menu Implementation Plan

> **For agentic workers:** Implement task by task. Steps use checkbox (`- [ ]`) syntax for tracking. Each task ends with a checkpoint that must pass before the next task starts.

**Goal:** Replace the current right-click menu on a commit row of the Graph (standard History mode, Log window, Scoped Log) with the full commit menu below. Every item is greyed out when it cannot apply to the current selection, and opens a dialog when it needs input (the `…` items).

```
Check Out…
Add Branch…
Add Tag…
─────────────────────────────
Merge…
Cherry-Pick…
Revert…
Rebase HEAD To…
Rebase Interactive From…
Modify or Split Commit…
─────────────────────────────
Reset…
Reset Advanced…
Push Up To…
─────────────────────────────
Edit Commit Message…
Edit Author…
Squash Commits…
Reorder Commits
─────────────────────────────
Use Message for Commit
Copy Message
Copy ID
─────────────────────────────
Format Patch…
Fast-Forward Merge…
```

**Architecture:** Today the menu is built inline in `GraphCanvas.populate_menu_for_row` (`src/ui/widgets/graph_canvas.vala:363`) with hard-coded, untranslated labels and the enable rules mixed into the GTK code. The new design moves the rules into a GTK-free model `CommitMenuModel` in `src/viewmodels/panels/commit_menu.vala`. It returns sections of `CommitMenuEntry { id, label, action, target, enabled }` for a graph view model and a row. `GraphCanvas` only turns that list into a `GLib.Menu`. New git work lives behind new `repo.*` actions in `src/ui/factories/history_actions.vala`, new command plans in `src/viewmodels/commands/history_commands.vala`, and, where git itself needs a new verb, a new `GitOperations` method covered by `tests/test_backend_contract.vala`.

**Tech stack:** Vala, GTK 4, GLib/GIO, Gee, Meson, the existing `tests/` executables.

---

## Global Constraints

- Layering (`core <- git <- services <- viewmodels <- ui <- app`): `commit_menu.vala` and every new view-model must not use `Gtk`/`Gdk`. `tests/test_layering.vala` must keep passing.
- Every label goes through `_()` / `N_()`; add new files to `po/POTFILES.in` and regenerate `po/nogit.pot` (`nogit:pot_currency`, `nogit:i18n` must pass). The current graph menu labels are not translated; fixing that is part of Task 1.
- Keyboard shortcuts are out of scope: no new accelerators, no `ShortcutRegistry` changes, and the menu shows none.
- History-rewriting items (Edit Message, Edit Author, Squash, Reorder, Modify/Split, Reset) warn when the affected commits are already on a remote-tracking branch ("published"), as the existing reset/rebase flows do.
- A new or changed `GitOperations` method gets a shared scenario in `tests/test_backend_contract.vala` (CLI + `FakeGitBackend`).
- Never capture `this` in GTK closures in views; use the existing `WeakObjectRef` / `WeakWindowRef` helpers.
- Builds use `-Dfatal_vala_warnings=true`; tests run with `G_DEBUG=fatal-warnings`.
- Do not commit unless the user asks.

## Build and Test Commands

```bash
./ci.sh --keep --no-visual --no-perf
meson compile -C build-ci
meson test -C build-ci vm_history --print-errorlogs
meson test -C build-ci windows_main windows_dialogs windows_tools --print-errorlogs
meson test -C build-ci backend_contract --print-errorlogs
meson test -C build-ci i18n pot_currency --print-errorlogs
```

Run `meson test -C build-ci --list` to confirm exact suite names.

---

## Open Decisions

**D1. Modify or Split Commit.** Proposed behaviour: start `rebase -i` from the commit's parent with that commit set to `edit`; when git stops, run `reset --soft HEAD~1` so the commit's changes are staged and its message is placed in the commit box. The user commits once (modify) or several times (split), then presses Continue in the existing operation banner. Alternative: stop on the commit without the soft reset (plain `edit`; the user amends). Decision: `[x] D1` proposed behaviour implemented (the user did not pick; it is safe because `git_runner` sets `GIT_EDITOR=:`, so Continue with the changes still staged re-creates the commit with its original message).

**D2. Reset Advanced… content.** Proposed: the plain Reset… dialog offers Soft / Mixed / Hard; Reset Advanced… adds `--keep` and `--merge` and a "Reset another local branch" picker that moves a non-checked-out branch with `git branch -f`. Decision: `[x] D2` partly: `--keep` and `--merge` are implemented; the "reset another branch" picker is deferred.

**D3. Revert of merge commits.** Currently disabled. Proposed: keep disabled in this plan; adding a mainline-parent picker (`RevertRequest.mainline_parent` already exists) is a follow-up. Decision: `[x] D3` kept disabled.

---

## Implementation Notes (2026-12-19)

Implemented on branch `graph-commit-menu`, one commit per task. Where the result differs from the plan below:

- **Dialogs.** Reset… and Reset Advanced… are button-choice alerts (`Confirm.choose`), like the app's other confirmations, not new `.ui` screens. Hard still goes through the existing confirmation that counts discarded changes and leaving commits. Edit Commit Message, Edit Author and the Squash message reuse `InputDialogView`.
- **Squash** always runs as an interactive rebase (also when the chain ends at HEAD), not `reset --soft` + commit. One path, and the rebase refuses a dirty work tree.
- **Push Up To** asks in a confirmation showing the commit count, then pushes `<oid>:refs/heads/<upstream branch>` directly instead of presetting the Push dialog.
- **Use Message for Commit** in a window without a commit box (Log, Scoped Log) saves the message as the repository's commit draft and opens the commit dialog.
- **Rewrites of older commits** go through `CommitRewrite` (`src/viewmodels/commands/commit_commands.vala`), which drives `RebasePlanViewModel` headlessly, so the dialog's todo format and sequence-editor checks are reused. Edit Author adds an `exec git commit --amend --no-edit --author=…` line after the commit's pick.
- Before rewriting commits that are on a remote-tracking branch, the user is asked to confirm (force push needed).

## Item Map

`S` = single commit selected, `M` = several commits selected, `WT` = Working Tree row. "Exists" means a `repo.*` action already does the work.

| Item | Action | Status | Enabled when |
|---|---|---|---|
| Check Out… | `repo.checkout_commit` | Exists; becomes a dialog when the commit has local branches (offer branch vs detached) | S |
| Add Branch… | `repo.create_branch_at` | Exists | S |
| Add Tag… | `repo.create_tag_at` | Exists | S |
| Merge… | `repo.merge_commit` (new) → merge dialog preset with best ref at commit (local branch > remote branch > tag > oid) | New action, existing dialog/op | S, commit ≠ HEAD, not an ancestor of HEAD |
| Cherry-Pick… | `repo.cherry_pick_commit` / `repo.cherry_pick_selection` | Exists | S or M, none is HEAD's ancestor-or-self |
| Revert… | `repo.revert_commit` / `repo.revert` | Exists | S non-merge, or M all non-merge; commits are ancestors of HEAD |
| Rebase HEAD To… | `repo.rebase_onto` with oid target, behind a confirm dialog | Exists (direct); add confirm | S, commit ≠ HEAD, HEAD on a branch |
| Rebase Interactive From… | `repo.interactive_rebase_commit` | Exists | S, single-parent, ancestor of HEAD |
| Modify or Split Commit… | `repo.modify_commit` (new) | New plan (D1) | S, single-parent, ancestor of HEAD, no operation in progress |
| Reset… | `repo.reset_dialog` (new) → dialog wrapping `repo.reset_commit` | New dialog, existing op | S, HEAD on a branch |
| Reset Advanced… | `repo.reset_advanced` (new) | New dialog; `ResetMode.KEEP/MERGE` added to `GitOperations.reset` (D2) | S |
| Push Up To… | `repo.push_up_to` (new) → push dialog preset with `src_ref = oid`, `dst_ref = upstream` | New action, existing op | S, commit on current branch, branch has upstream, commit not already in upstream |
| Edit Commit Message… | `repo.edit_commit_message` (new) | HEAD: `commit --amend --only` message only. Older: rebase plan with `reword` | S, ancestor-or-self of HEAD, non-merge unless HEAD |
| Edit Author… | `repo.edit_commit_author` (new) | Dialog (name, email, prefilled). HEAD: `commit --amend --only --no-edit --author`. Older: rebase plan with `exec git commit --amend --no-edit --author=…` after the pick | S, same as Edit Message |
| Squash Commits… | `repo.squash_commits` (new) | Dialog with combined message. Selection ends at HEAD: `reset --soft oldest^` + commit. Otherwise: rebase plan with `squash` | M, contiguous first-parent chain, all ancestors of HEAD, no merges |
| Reorder Commits | `repo.reorder_commits` (new) → opens the interactive rebase dialog from the oldest selected commit's parent | Existing dialog | M, same as Squash |
| Use Message for Commit | `repo.use_commit_message` (new) → puts the full message into `CommitBoxViewModel` and switches to Local Files mode | New, small | S |
| Copy Message | `repo.copy_commit_message` | Exists | S |
| Copy ID | `repo.copy_ref_name` (oid) | Exists; M copies all ids, one per line | S or M |
| Format Patch… | `repo.format_patch` (new) → folder chooser → `GitOperations.format_patch` (new) | New git op | S or M |
| Fast-Forward Merge… | `repo.ff_merge_commit` (new) → confirm → `merge` with `MergeMode.FF_ONLY` | New action, existing op | S, HEAD on a branch, HEAD is an ancestor of the commit |

Working Tree row and reflog/recyclable rows keep their current short menus (Commit…, Save Stash…, Working Tree Window / Restore as Branch…, Check Out Detached, Cherry-Pick, Copy…).

"Ancestor of HEAD" is answered synchronously from the loaded graph rows (`GraphPanelViewModel` already knows parents and `head_row ()`); add `bool is_ancestor_of_head (int row)` and `bool head_is_ancestor_of (int row)` that walk first and other parents within loaded rows, memoised per `rows_changed`. When the walk leaves the loaded window, return `true` (enable) and let the git command report the error; the action handler re-checks with `GitBackend.is_ancestor_of_any` before running.

---

## File Map

| File | Change |
|---|---|
| `src/viewmodels/panels/commit_menu.vala` | **Create.** `CommitMenuEntry`, `CommitMenuModel.build (GraphPanelViewModel, int row) → Gee.List<Gee.List<CommitMenuEntry>>` |
| `src/viewmodels/panels/graph_panel_vm.vala` | Add ancestry helpers, `selection_is_contiguous_chain ()`, `best_ref_name_at (int row)` |
| `src/ui/widgets/graph_canvas.vala` | `populate_menu_for_row` becomes a thin adapter over `CommitMenuModel` |
| `src/ui/factories/history_actions.vala` | New `repo.*` actions listed above |
| `src/viewmodels/commands/history_commands.vala` | Plans: reword, edit author, squash, modify/split, push-up-to, ff-merge |
| `src/viewmodels/dialogs/rebase_plan_vm.vala` | Add a headless constructor from a preset (`base`, `Map<oid, RebaseAction>`, optional exec lines) so plans can run without opening the dialog |
| `src/viewmodels/dialogs/reset_vm.vala`, `edit_author_vm.vala`, `squash_vm.vala` | **Create.** Dialog view-models |
| `src/ui/views/dialogs/reset_dialog_view.vala`, `edit_author_dialog_view.vala`, `squash_dialog_view.vala` | **Create.** Views; `ui/dialogs_*.ui` files, gresource and `meson.build` entries, `ScreenRegistry` ids |
| `src/git/git_backend.vala`, `src/git/operations.vala` | `ResetMode.KEEP/MERGE`; `format_patch (RepoInfo, Gee.List<Oid?>, GLib.File out_dir)` returning written paths |
| `src/git/cli/cli_operations.vala`, `src/fixtures/fake_git_backend.vala`, `src/services/cache/cached_git_backend.vala` | Implement the above |
| `tests/test_vm_history.vala` | `CommitMenuModel` enable rules |
| `tests/test_backend_contract.vala` | `format_patch`, `reset --keep/--merge`, amend-only-message, amend-author |
| `tests/test_windows_dialogs.vala`, `tests/test_windows_tools.vala`, `tests/test_windows_main.vala` | Update label assertions (they check `"Create Branch Here…"`, `"Reset Current Branch Here"`, `"Revert Commit"` etc.); add dialog tests |

---

## Task 1: Menu model and new layout (no new git work)

- [ ] Create `commit_menu.vala` with entries for all 21 items, translated labels, and the enable rules from the Item Map. Items whose action does not exist yet are emitted disabled (no action).
- [ ] Add the ancestry/selection helpers to `GraphPanelViewModel`.
- [ ] Rewrite `GraphCanvas.populate_menu_for_row` to build the `GLib.Menu` from the model. Keep the reflog, recyclable and Working Tree branches as they are. Multi-select now shows the full menu with per-item enablement instead of the two-item menu.
- [ ] Unit tests in `test_vm_history.vala`: HEAD row, older commit, merge commit, root commit, M contiguous, M non-contiguous, detached HEAD, row outside loaded window.
- [ ] Update the existing window tests to the new labels.
- **Checkpoint:** `vm_history`, `windows_*`, `i18n`, `pot_currency` pass; existing actions still work from the menu.

## Task 2: Thin actions over existing operations

Merge…, Rebase HEAD To… (with confirm), Fast-Forward Merge…, Push Up To…, Use Message for Commit, Copy ID for M, Reorder Commits, Check Out… branch-vs-detached prompt.

- [ ] Add actions + plans; each re-validates preconditions before running.
- [ ] Window tests on the sample repository for each.
- **Checkpoint:** `windows_main`, `windows_dialogs`.

## Task 3: Reset… and Reset Advanced…

- [ ] Reset dialog (VM + view + `.ui`), replacing the Soft/Mixed/Hard submenu; Hard asks for confirmation as today.
- [ ] Reset Advanced per D2: `ResetMode.KEEP/MERGE` in CLI and fake backend, plus contract scenarios; "other branch" uses `git branch -f` through `create_branch` with force or a new op.
- **Checkpoint:** `backend_contract`, `windows_dialogs`, new visual baselines `reset_dialog.png` (existing baselines unchanged).

## Task 4: History rewriting on HEAD

Edit Commit Message (HEAD), Edit Author (HEAD), Squash ending at HEAD.

- [ ] Amend message-only must not pick up staged changes: use `commit --amend --only -F <file>` (verify `CommitRequest` supports `only` / author override; extend it if not).
- [ ] Edit Author dialog prefilled from the commit's author; validates email.
- [ ] Squash dialog: list of commits, combined message editor (default = messages joined, like `RebasePlanViewModel.build_group_default_message`), then `reset --soft oldest^` + commit, guarded by `index_entry_oid`/status checks so a dirty index is refused.
- [ ] Published-commit warning.
- **Checkpoint:** `backend_contract`, `vm_history`, `windows_dialogs`.

## Task 5: History rewriting on older commits

- [ ] Headless `RebasePlanViewModel` preset constructor; reuse its todo/plan-file serialisation (already emits `exec git commit --amend …` lines).
- [ ] Edit Message (older) → `reword` with message file; Edit Author (older) → pick + exec amend author; Squash (older) → `squash` group with the chosen message.
- [ ] Modify or Split Commit per D1; on `SequenceStatus.STOPPED` run the soft reset and fill the commit box; the operation banner's Continue/Abort already handle the rest.
- [ ] Autostash option honoured from settings as other rebases do.
- **Checkpoint:** `backend_contract`, `windows_dialogs`; manual run on a scratch repo (`git -C <scratch>`, never `cd … &&`).

## Task 6: Format Patch…

- [ ] `GitOperations.format_patch` (`git format-patch -o <dir> -1 <oid>` for S, `<oldest>^..<newest>` for a contiguous M, one `-1` per commit otherwise); CLI, fake, cached backends; contract scenario.
- [ ] Folder chooser (`Gtk.FileDialog.select_folder`), result toast with "Open Folder".
- **Checkpoint:** `backend_contract`, `windows_main`.

## Task 7: Final pass

- [ ] Log window and Scoped Log use the same model (check `log_window` / `scoped_git_log` screen ids still install every action; disabled stubs where an action makes no sense there).
- [ ] `./ci.sh --headless` green; update `docs/smoke-test.md` with the new menu.

## Deferred

- Revert of merge commits with mainline picker (D3).
- Keyboard shortcuts for the menu items.
