# Worktree Support Implementation Plan

> **For agentic workers:** Implement task by task. Steps use checkbox (`- [ ]`) syntax for tracking. Each task ends with a checkpoint that must pass before the next task starts.

**Goal:** Make linked worktrees a first-class, easy-to-see part of NoGit. The approved mockups are on the canvas "NoGit worktree support mockups" (https://claude.ai/artifact/RN51ygH2JUDXKzZH6MLPzh). The parts:

1. **Worktree switcher** in the Standard window, next to the repository button. It lists every worktree with its branch, path and status (modified count, ahead/behind, agent, missing). Enter switches this window, Ctrl+Enter opens a new window. The footer has New Worktree… and Prune stale (n).
2. **A color for each worktree**, shown in the window title, the switcher, the status bar, the Worktrees panel, branch rows and the graph's ref pills.
3. **A Worktrees panel** of its own, dockable like the Branches panel and placed as a tab next to Branches by default. It replaces the Worktrees group in the Branches panel and has a toolbar with **New Worktree…** and **Prune** (decided 2026-12-27, D5; the mockup's always-shown group becomes this panel).
4. **New Worktree dialog**, with three modes: new branch, existing branch, or a commit (detached). It suggests a folder, and offers a color, submodule init, copying untracked local files and what to do afterwards. It shows the exact `git worktree add …` command.
5. **Checkout handoff.** Checking out a branch that is open in another worktree offers to switch to that worktree, open it in a new window, or check out the same commit detached, instead of showing git's error. Branches get a *Check Out in New Worktree…* menu item, and commits get *New Worktree from Here…*.
6. **Safe removal.** The dialog lists the uncommitted files and says whether there are unpushed commits. It can also delete the branch and its remote branch, and says where the window goes afterwards.

The **Repositories panel** also lists worktrees under their repository, as it does for submodules, with a right-click menu (Switch Here, Open in New Window, Reveal, Rename/Move…, Change Color, Lock…, Remove Worktree…).

**Architecture:** What exists today:

- `GitBackend.worktrees` (`src/git/cli/cli_backend.vala:1903`, `git worktree list --porcelain -z`).
- `GitOperations.worktree_add/remove/prune` (`src/git/cli/cli_operations.vala:1702`). `worktree_add` handles a new branch or an existing branch only; there is no detached mode, no lock or move.
- `WorktreeRemoveOp` / `WorktreePruneOp` (`src/services/operations/ops/maintenance_ops.vala:80`).
- The Branches panel's Worktrees group (`BranchesPanelViewModel.refresh_worktrees_async`, `src/viewmodels/panels/branches_panel_vm.vala:914`). It only appears with more than one worktree. Agent worktrees are detected by the path substring `/nogit/worktrees/`. This group moves out into the new Worktrees panel.
- Docking (`src/ui/docking.vala`): panels are `PanelKind`s listed per `DockProfile`. A panel newer than a saved layout is placed by `new_panel_placements` (`PanelPlacement`, which today only splits next to an anchor) or else starts hidden.
- `repo.open_worktree/reveal_worktree/remove_worktree/prune_worktrees` actions (`src/ui/factories/branch_actions.vala:119`).
- Agent worktree creation, including submodule init (`src/services/agents/agent_service.vala:1295`).
- `RepositorySwitch.request` (`src/ui/factories/repository_switch.vala`), which already switches a window to any folder in place, or opens a new window, with the busy and unsaved-edits guards.

The new design adds one per-session service, `WorktreeService`, which owns the list of worktrees with their status and colors. Every UI surface reads from it, so the Worktrees panel, Repositories panel, switcher, title, status bar and pills cannot disagree. Switching to a worktree is just `RepositorySwitch.request` with the worktree's folder.

**Tech stack:** Vala, GTK 4, GLib/GIO, Gee, Meson, the existing `tests/` executables.

---

## Global Constraints

- Layering (`core <- git <- services <- viewmodels <- ui <- app`): no `Gtk`/`Gdk` in `WorktreeService` or the new view-models. `tests/test_layering.vala` must keep passing.
- Every label goes through `_()` / `N_()`. Add new files to `po/POTFILES.in` and regenerate `po/nogit.pot` (`nogit:pot_currency` and `nogit:i18n` must pass). The badges of today's `WorktreeRow` are untranslated (`"agent session"`, `"prunable"`, `"current"`); the new panel's badges must be.
- A new or changed `GitOperations` / `GitBackend` method gets a shared scenario in `tests/test_backend_contract.vala` (CLI + `FakeGitBackend`).
- Never capture `this` in GTK closures in views; use `WeakObjectRef` / `WeakWindowRef`.
- Git ≥ 2.38 must keep working. Every flag used here (`worktree add --detach`, `lock --reason`, `move`, `list --porcelain -z`) exists in 2.38. Error text differs between versions; see Task 1.
- Destructive steps (force remove, delete branch, delete remote branch) always name what will be lost and need an explicit confirmation. `confirm-destructive` and `suppressed-confirmations` apply as they do today.
- Agent worktrees stay owned by the agent service. NoGit may show, switch to and reveal them, but *Remove* on an agent worktree goes through the agent session delete flow, not the new dialog.
- Builds use `-Dfatal_vala_warnings=true`; tests run with `G_DEBUG=fatal-warnings`. Run UI suites under Weston (`./ci.sh --headless`); Xvfb gives false failures.
- Do not commit unless the user asks.

## Build and Test Commands

```bash
./ci.sh --keep --no-visual --no-perf
meson compile -C build-ci
meson test -C build-ci backend_contract cli_operations git_parsers --print-errorlogs
meson test -C build-ci vm_refs_and_remotes repository_switching --print-errorlogs
meson test -C build-ci windows_main windows_dialogs --print-errorlogs
meson test -C build-ci i18n pot_currency accessibility --print-errorlogs
```

Run `meson test -C build-ci --list` to confirm exact suite names.

---

## Decisions

All decided with the user on 2026-12-27.

**D1. Where worktree colors are stored.** Proposal: in the repository's shared git config (common dir), as `nogit.worktree.<id>.color = teal`. `<id>` is the worktree's admin name (`.git/worktrees/<id>`); the main worktree uses `main`. Every worktree and every NoGit window then sees the same colors, and they go away with the repository. Alternative: `repositories.json`, which would need a key per worktree path and goes stale when folders move. A worktree with no color gets one from a fixed palette, picked by the order of creation; the main worktree is blue. `[x] D1` proposal accepted.

**D2. Default folder for new worktrees.** Proposal: next to the repository, `../<repo>-<branch-slug>` (slashes become `-`; add `-2`, `-3` if the folder exists). A new Preferences setting can switch this to one root folder (`$XDG_DATA_HOME/nogit/worktrees/<repo>/<slug>` by default). Agent worktrees keep their own `ai-worktree-root`. `[x] D2` proposal accepted.

**D3. "Copy untracked local files".** Proposal: a per-repository list in git config, `nogit.worktree.copyFiles` (multi-valued, glob patterns such as `.env`, `.vscode/`), edited in Repository Settings → Worktrees. With no patterns the checkbox is hidden. Copying never overwrites a file that already exists in the new worktree, and files over 10 MiB are skipped. `[x] D3` proposal accepted.

**D4. Shortcut for the switcher.** The mockup shows Ctrl+Shift+W, but that is already *Open Standard Window* (`src/ui/shortcut_registry.vala:92`). Proposal: **Ctrl+Alt+W** (`repo.worktree_switcher`), which is free. `[x] D4` proposal accepted.

**D5. A separate Worktrees panel.** The mockups showed an always-visible Worktrees group in the Branches panel. Decided instead: a dockable **Worktrees panel** of its own (`PanelKind.WORKTREES`), like the Branches panel. The Worktrees group **moves out** of the Branches panel; branch rows keep a colored marker for branches checked out in another worktree. Default placement: **a tab next to Branches** in the Log, Working Tree and Standard History layouts (Standard Local Files and Agents have no Branches panel and get none). This replaces the branches view reorganization's Q4 (2026-12-23). `[x] D5`

**D6. Handoff "Always switch without asking".** Proposal: store it in `suppressed-confirmations` as `worktree-handoff`, so the existing "reset suppressed confirmations" control also brings the dialog back. `[x] D6` proposal accepted.

**D7. Open Terminal Here.** NoGit has no "open terminal" action today, and on Linux there is no single standard way to start one. Decided: leave it out of this plan (no menu item anywhere) and do it later together with a terminal setting in Preferences. `[x] D7`

**D8. Stash before removal.** The removal dialog's "Stash them first" link has to stash inside *another* worktree. Proposal: open a `RepoInfo` for that folder (`backend.open`) and run `stash push --include-untracked` there through a one-off op, the same way `SubmoduleInitWorktreeJob` opens the agent worktree. The stash is shared with all worktrees, so it shows up in the Stashes group straight away. `[x] D8` proposal accepted.

---

## Task 1: Backend: add/move/lock and better errors

**Files:** `src/core/models/worktree.vala`, `src/git/operations.vala`, new `src/git/worktree_commands.vala`, `src/git/git_backend.vala`, `src/git/cli/cli_operations.vala`, `src/git/cli/cli_backend.vala`, `src/git/parsers/worktree_parser.vala`, `src/git/cli/error_mapper.vala`, `src/core/errors.vala`, `src/fixtures/fake_git_backend.vala`, `src/services/operations/ops/maintenance_ops.vala`, `src/services/operations/repository_operations.vala`, `src/services/agents/agent_service.vala`, `src/ui/factories/error_presenter.vala`, `tests/test_backend_contract.vala`, `tests/test_git_parsers.vala`, `tests/test_cli_backend.vala`, `tests/test_cli_operations.vala`, `tests/test_operation_outcomes.vala`

- [x] Add `WorktreeInfo.admin_id`: empty for the main worktree, else the basename of the worktree's gitdir (read from `<path>/.git`, which is a `gitdir: …/worktrees/<id>` file). Fill it in the parser step of `worktrees ()`. A missing folder falls back to scanning `common_dir/worktrees/*/gitdir` for the path.
- [x] Replace the `worktree_add` signature with a request object, and keep the agent service compiling with the new form:
  ```vala
  public enum WorktreeAddMode { NEW_BRANCH, EXISTING_BRANCH, DETACHED }
  public class WorktreeAddRequest : Object {
      public File path; public WorktreeAddMode mode;
      public string? branch;        // NEW_BRANCH / EXISTING_BRANCH
      public string? start_point;   // NEW_BRANCH base, DETACHED commit-ish
      public bool track_remote;     // EXISTING_BRANCH given as origin/x → `-b x --track origin/x`
      public bool lock; public string? lock_reason;
  }
  ```
  `DETACHED` runs `worktree add --detach -- <path> <commit>`. Keep `reject_option_like` and branch name validation.
- [x] Add `worktree_move (r, from, to)`, `worktree_lock (r, path, reason)`, `worktree_unlock (r, path)`, and the matching `RepoOp`s in `maintenance_ops.vala` and `RepositoryOperations` methods.
- [x] Add `worktree_add_command_preview (WorktreeAddRequest) : string`, a pure function in `git/` that the dialog uses for its command line. It must match the args `worktree_add` really runs (test it against the arg list).
- [x] Errors: add `GitError.CHECKED_OUT_ELSEWHERE`. Map **both** git messages to it: `is already checked out at '<path>'` (git 2.38–2.41) and `is already used by worktree at '<path>'` (2.42+). Keep the readable summary from `format_worktree_in_use`, and extend it to the older message. Callers that matched `GitError.LOCKED` for this case switch to the new code. Add `ErrorPresenter` text.
- [x] `FakeGitBackend`: support every mode, plus move/lock/unlock and the in-use error, so view-model tests can run without git.
- [x] Contract scenarios: add (each mode), add an existing branch that is in use (→ `CHECKED_OUT_ELSEWHERE`), move, lock/unlock (the list reflects `is_locked` / `lock_reason`), `admin_id` values.

**Implementation notes (2026-12-27).** Built as planned, except:

- `admin_id` comes from one scan of `<common dir>/worktrees/*/gitdir` (`WorktreeParser.admin_ids_from`), passed to `parse_bytes`, instead of reading each worktree's `.git` file. It works for missing folders and for relative paths (`worktree.useRelativePaths`, git 2.48+).
- `WorktreeAddRequest` has `track` (NEW_BRANCH only: `--track -b x -- <path> origin/x`) and no `lock` / `lock_reason`: `worktree add --reason` is not in every supported git version, so locking is a separate `worktree_lock` call.
- The argument builder and preview are `WorktreeCommands.add_args` / `WorktreeCommands.preview` (`src/git/worktree_commands.vala`). The preview includes the `--` separator, because that is what runs.
- `CHECKED_OUT_ELSEWHERE` also covers `git branch -d` of a branch open in a worktree (git prints the same "used by worktree at" / "checked out at" text). Nothing matched `LOCKED` for this case, so no callers changed.
- The fake now refuses `switch_to` of a branch open in another worktree, like git; the contract checks it.
- For Task 7: the error message has the summary "Branch 'x' is checked out in another worktree (<path>)." The handoff fallback should find the worktree again with `find_by_branch` rather than parse that text.

**Checkpoint:** `backend_contract`, `git_parsers`, `cli_operations` and `services_agents` pass. `--git238` passes if Docker is available.

## Task 2: Services: `WorktreeService`

**Files:** new `src/services/worktrees/worktree_service.vala`, new `src/services/worktrees/worktree_colors.vala`, `src/services/repository_session.vala`, `src/services/app_services.vala`, `src/services/agents/agent_service.vala`, `src/services/meson.build`, `tests/test_services_operations.vala`

- [x] `WorktreeSummary : Object`: `info`, `color` (palette name), `is_current`, `is_main`, `is_agent`, `is_missing`, `dirty_count` (−1 = not loaded yet), `ahead`, `behind`, `display_name` (folder basename).
- [x] `WorktreeService` (one per `RepositorySession`, `session.worktrees`):
  - `GLib.ListStore summaries`, `signal changed ()`, `async refresh ()`.
  - Refresh on session refs changes and when the watcher sees `common_dir/worktrees/` change. Debounce like `schedule_worktrees_refresh`.
  - Load status for the *other* worktrees lazily through `RepositorySummaryCache` (max 4 in parallel, already bounded). The current worktree uses the live session status.
  - Detect agent worktrees by comparing with `AgentService.effective_worktree_root ()`, not with a path substring.
  - `find_by_branch (string branch) : WorktreeSummary?` (used by the handoff and the pills).
  - `suggest_path (string label) : File` (D2 rules, collision suffixes).
  - Colors (D1): `color_for (summary)`, `async set_color (summary, name)`, read and written with `get_config`/`set_config`. The palette is a fixed list of names (`blue, teal, orange, purple, yellow, pink, green, red`), each mapped to a theme token in the UI layer.
- [x] `WorktreeAddOp` in `maintenance_ops.vala`: creates parent folders, runs `worktree_add`, copies the D3 files, stores the chosen color, then queues submodule init when asked. Move `SubmoduleInitWorktreeJob` out of `agent_service.vala` into the worktrees folder so agents and this op share it.
- [x] Remove `BranchesPanelViewModel.refresh_worktrees_async` and the `worktrees` store; everything reads `session.worktrees`, so only one place runs `git worktree list`.

**Checkpoint:** new service tests pass: summaries after add/remove; colors persist across a new session; `suggest_path` collisions; agent detection with a custom `ai-worktree-root`. `services_operations` and `services_agents` pass.

**Implementation notes (done):**
- New files: `worktrees/worktree_colors.vala` (palette, `nogit.worktree.<id>.color` key, `first_unused`), `worktrees/worktree_service.vala` (`WorktreeSummary`, `WorktreeService`), `worktrees/worktree_file_copier.vala` (D3 copy rules), `worktrees/worktree_submodules.vala` (shared submodule init helper and `SubmoduleInitWorktreeJob`, moved out of `agent_service.vala`).
- `session.worktrees` is created with the session and stays idle until a consumer calls `start ()` (the Branches VM does). It reloads on `refreshed` with REFS, HEAD or CONFIG, debounced on idle. `AppServices.open_repository` gives it `summary_cache` and `agents`.
- Worktrees made or removed outside the app: the watcher now watches `common_dir/worktrees/`, and `RefreshScope.for_git_path` maps `worktrees` and `worktrees/<id>` to REFS (never what happens inside one).
- `RepositorySummaryInfo` gained numeric `ahead` and `behind`, so summaries of other worktrees get their counts from the cache.
- Unstored colors: main is blue; the others get the first unused palette color in admin-name order, so they stay the same between runs until one is stored.
- `suggest_path` reads `location_root` (null = next to the repository) and `name_pattern` (`{repo}-{branch}`) from service properties; Task 10 sets them from Preferences.
- `RepositoryOperations.worktree_add (req, copy_patterns, color, init_submodules)` runs `WorktreeAddOp` (makes parent folders, adds, copies files, stores the color under git's admin name), then `worktree_submodule_init (path)` when the new worktree has a `.gitmodules`.
- The Branches VM no longer runs `git worktree list`: its Worktrees group mirrors `session.worktrees` (rows are rebuilt only when a row itself changes, not on every status count). `branch_actions` remove/prune call `session.worktrees.refresh ()`.
- Tests: `/services/worktree_service_list_add_remove_colors`, `/services/worktree_service_agent_detection`, `/services/worktree_suggest_path`, `/services/worktree_file_copier`; scope asserts in `test_session.vala`; coverage rows for `WorktreeAddOp` and `WorktreeSubmoduleInitOp`. Full `./ci.sh --headless --keep --no-perf` passed (111/111, 5/5 visual, CLI smoke).

## Task 3: View-models

**Files:** new `src/viewmodels/main/worktree_switcher_vm.vala`, new `src/viewmodels/panels/worktrees_panel_vm.vala`, new `src/viewmodels/dialogs/new_worktree_vm.vala`, new `src/viewmodels/dialogs/remove_worktree_vm.vala`, `src/viewmodels/panels/branches_panel_vm.vala`, `src/viewmodels/panels/ref_pills.vala`, `src/viewmodels/panels/commit_menu.vala`, `src/viewmodels/meson.build`, `tests/test_vm_refs_and_remotes.vala`, `tests/test_vm_history.vala`

- [x] `WorktreeSwitcherViewModel`: `filter` text (matches folder, branch and path), filtered `rows` (current first, then main, then by name; missing ones last), `stale_count`, `can_switch (row)` (false for current or missing), `label` for the button: `"<branch> in <folder>"`, or only the branch when there is a single worktree.
- [x] `NewWorktreeViewModel`:
  - `mode`, `branch_name`, `start_point`, `existing_branch` (completion list: local branches, plus remote branches that become `track_remote`; branches open elsewhere are listed but not selectable, with the reason), `commitish`.
  - `path` follows `suggest_path` until the user edits it (`path_edited`).
  - `color` (defaults to the next unused palette color), `init_submodules` (default on when the repository has submodules), `copy_files` (hidden with no D3 patterns), `after` (`SWITCH_HERE` / `NEW_WINDOW` / `STAY`).
  - `command_preview` (from Task 1), `validation_message` / `can_create`: empty name, name exists (NEW_BRANCH), branch open in another worktree, folder exists and is not empty, bare repository.
  - Presets: `for_branch (name)`, `for_commit (oid)`, `for_remote (name)`.
- [x] `RemoveWorktreeViewModel`: loads the worktree's status (changed and untracked files, capped at 50 rows plus "and n more"), `unpushed_count` (commits on the branch not on any remote-tracking branch, using `rev-list <branch> --not --remotes`), and the options `delete_folder` (always on for now; `git worktree remove` deletes the folder), `delete_branch`, `delete_remote_branch` (enabled only with `delete_branch` and when an upstream exists). It also has `primary_label` ("Remove", or "Discard n Changes and Remove") and `window_moves_to` (main worktree, when this window shows the one being removed).
- [x] `WorktreesPanelViewModel` (D5): `rows` of `WorktreeRow`, each wrapping a `WorktreeSummary` (color, folder, branch or short id, path, translated badges "3 ✎", "↑2", "↓1", "missing", "AGENT", "locked", "current"), in the same order as the switcher; `filter`; `selected`; per-row action availability (`can_switch`, `can_remove` (false for main and current-with-no-main-to-go-to), `can_lock`, `can_unlock`, `can_move`, `is_agent`); `stale_count` for the Prune button. Share the row ordering and filtering code with `WorktreeSwitcherViewModel` instead of writing it twice.
- [x] `BranchesPanelViewModel`: remove `BranchGroupKind.WORKTREES`, `WorktreeRow` and the group (they move to the panel). Local `BranchRow`s get `worktree_color` and `checked_out_in` (folder name) when the branch is open in another worktree.
- [x] `RefPills`: `pills_with_targets_for` also returns a per-pill worktree color, empty when the branch is not open in any other worktree.
- [x] `CommitMenuModel`: add `new_worktree` ("New Worktree from Here…", `repo.new_worktree_at`, enabled for a single commit) after Add Branch….

**Checkpoint:** view-model tests cover switcher filtering and order, every `NewWorktreeViewModel` validation and the path-follow rule, the remove VM's labels and options with dirty, unpushed and current worktrees, the Worktrees panel rows, badges and action availability, the Branches panel no longer having a Worktrees group, branch row markers, pill colors, and the commit-menu entry. `vm_refs_and_remotes` and `vm_history` pass.

**Implementation notes (done):**
- `worktrees_panel_vm.vala` holds the shared pieces: `WorktreeRow` (wraps a `WorktreeSummary`; badges and per-row action flags), `WorktreeBadge`, `WorktreeListing` (order and filter), and the abstract `WorktreeListViewModel` that both `WorktreeSwitcherViewModel` and `WorktreesPanelViewModel` extend. Rows are rebuilt only when the service hands out new summaries; count updates only refresh badges (`badges_changed`), so selection and scroll survive.
- Action rules chosen: `can_remove` is also false for locked worktrees (git refuses without `-f -f`; the UI should offer Unlock). `can_move` is false for the current worktree and agent worktrees (both rely on their folder staying put).
- The panel VM also runs lock, unlock, move and prune, refreshing the service afterwards.
- `NewWorktreeViewModel`: a remote choice becomes `new_branch (local, remote, track = true)`. `for_commit` presets a new branch starting at the commit (the commit is also filled in for Detached). **Deviation:** a bare repository is not refused, because git supports worktrees of bare repositories.
- `RemoveWorktreeViewModel`: the upstream comes from `branch.<name>.remote` and `.merge`. `remove (via)` takes the operations to run on, so Task 8 can use the main worktree's session once the window has moved. A new backend method, `GitBackend.count_unpushed (r, branch)` (`rev-list --count refs/heads/<b> --not --remotes`), has a CLI/fake contract check in `contract_network_fetch_and_branches`.
- The Branches panel no longer has a Worktrees group (`BranchGroupKind.WORKTREES` and the old row, menu and activation code in `panel_rows.vala` are gone). **Until Task 5 ships, worktrees are not listed anywhere in the UI.** Local `BranchRow`s get `worktree_color` and `checked_out_in`.
- `RefPills.pills_with_targets_for` returns `colors` too; `set_worktree_colors` and `worktree_colors_from (service)` feed it. Task 10 connects the graph and journal VMs.
- Commit menu: `new_worktree` after Add Branch… (also on recyclable commits; off for a multi-selection). `repo.new_worktree_at` is registered in Task 6.
- Tests: `/viewmodels/worktree_switcher`, `/viewmodels/worktrees_panel`, `/viewmodels/new_worktree`, `/viewmodels/remove_worktree`, `/viewmodels/branch_rows_worktree_markers_and_pills`, plus commit-menu assertions in `vm_history`. Full `./ci.sh --headless --keep --no-perf` passed (111/111, 5/5 visual, CLI smoke).

## Task 4: Switcher, title and status bar

**Files:** `ui/main_chrome_standard.ui`, `ui/main_chrome_classic.ui`, new `src/ui/factories/worktree_switcher.vala`, `src/ui/main/main_window_view.vala`, `src/ui/main/main_window_models.vala`, `src/ui/shortcut_registry.vala`, `styles/nogit-dark.css`, `src/ui/theme.vala`, `tests/test_windows_main.vala`, `tests/test_repository_switching.vala`

- [x] Standard chrome: after `standard_repo_switcher_btn`, add `standard_worktree_switcher_btn` (a `GtkMenuButton` styled as the right half of a split button). It shows a color dot, a branch icon and the VM `label`.
- [x] `WorktreeSwitcher.attach (builder, window, vm)` builds the popover: a filter entry with focus, a `ListBox` of rows (dot, folder + branch + badges, path in the code font, status, and a "Switch ⏎" button plus a new-window icon button on the selected row), and a footer (New Worktree…, Prune stale (n), hint text). Enter or a click calls `RepositorySwitch.request (window, path, false)`; Ctrl+Enter or the icon passes `true`; a missing row offers Prune.
- [x] `repo.worktree_switcher` action plus a D4 shortcut entry. In Log and Working Tree windows (classic chrome, no repository button) the same popover opens from a new status-bar chip.
- [x] Window title: `RepositoryStatusViewModel.title_for` adds the worktree folder name when the repository has more than one worktree, e.g. "smartgit — smartgit-login — Log".
- [x] Status bar chip "Worktree: <folder>" in the worktree's color, in all three window types. It opens the switcher.
- [x] CSS: `.sg-wt-dot.sg-wt-<color>`, `.sg-wt-chip.sg-wt-<color>` and the split-button style, from theme tokens (`sg_wt_blue` …), with text contrast ≥ 4.5:1 on chips; also add the tokens to the fallback palette in `src/ui/theme.vala`.

**Checkpoint:** window tests: the switcher lists worktrees, Enter switches in place (the window keeps its identity, the title changes), Ctrl+Enter opens a second window, a busy job blocks with the existing guard, and the shortcut opens the popover. `windows_main`, `repository_switching` and `accessibility` pass.

**Done.** Notes:

- **Split tab.** `standard_repo_switcher_btn` now shows only the repository name: the main worktree's folder, also in a linked worktree. `standard_worktree_switcher_btn` is the right half (dot, branch icon, "develop in smartgit-alpha"). The two halves share one border (`.sg-repo-tab-split-start`, `.sg-wt-switcher-btn`).
- **Switcher.** `WorktreeSwitcher.build (window, vm)` in `src/ui/factories/worktree_switcher.vala` builds the popover. `attach_button`, `attach_chip` and `install_action` wire it up. Rows reuse `WorktreeRowWidget`. Selection starts on the first worktree you can switch to; Up and Down in the filter move it.
- **Switching.** Enter, a click or Switch ⏎ runs `repo.worktree_switch`; Ctrl+Enter, Ctrl+click or the icon runs `repo.worktree_new_window`. Both go through `RepositorySwitch`, so the busy guard applies. Missing rows offer Prune. The footer has New Worktree… (`repo.new_worktree`, the Task 6 leftover), Prune stale (n) and the hint.
- **Chip.** `standard_worktree_chip` and `chrome_worktree_chip` show "Worktree: <folder>" with a `sg-wt-chip-<color>` tint. They are visible with more than one worktree, or while their popover is open. `repo.worktree_switcher` (Ctrl+Alt+W) opens the Standard button, and otherwise shows and opens the chip, so it works in Log and Working Tree with a single worktree too.
- **Title.** `RepositoryStatusViewModel` has `window_title`, bound to the window, and a settable `title_mode` that the Standard mode toggles update. The format is "smartgit — smartgit-login - NoGit (Log)" in a linked worktree; in the main one it stays "smartgit - NoGit (Log)".
- **Fake backend.** A linked worktree's state now shares refs, commits, stashes, config and the worktree list with the main one (`FakeRepoState.link_to_main`), as git does.
- **Tests.** `/windows/worktree_switcher` covers the labels, chip, title, Ctrl+Alt+W, the filter, the busy guard, Enter in place and Ctrl+Enter to a second window. `/windows/worktree_switcher_classic_chip` covers the Log chip. Popovers in tests set `autohide = false`, because headless Weston has no seat to grab. The Standard baselines were updated for the new split tab.

## Task 5: Worktrees panel

**Files:** `src/ui/panels/panel_kind.vala`, new `ui/panels/worktrees.ui`, new `src/ui/panels/worktrees_panel.vala`, new `src/ui/factories/worktree_actions.vala` (the `repo.*worktree*` actions move here from `branch_actions.vala`), `src/ui/factories/panel_rows.vala`, `src/ui/docking.vala`, `src/ui/main/main_window_models.vala`, `src/ui/panels/panel_context.vala`, `resources/nogit.gresource.xml`, `meson.build`, `tests/test_docking.vala`, `tests/test_windows_main.vala`, `tests/test_action_consistency.vala`

- [x] `PanelKind.WORKTREES` with its template (`/ui/panels/worktrees.ui`), root id and binder in `PanelCatalog`, the same way as `BRANCHES`.
- [x] Panel layout: a toolbar row (**New Worktree…** with a + icon, **Prune (n)**, enabled only with stale entries, and a filter entry), then a `ListView` of rows: color dot, folder name (bold for the current one), branch, path in the code font (ellipsized in the middle, full path in the tooltip), and the status badges on the right. Use the same row look as the switcher popover so the two read as one thing.
- [x] Row interaction: double-click or Return switches this window (`RepositorySwitch.request (…, false)`); Ctrl+double-click or Ctrl+Return opens a new window, matching the Repositories panel. Right-click menu: Switch Here, Open in New Window, Reveal in File Manager, Rename / Move…, Change Color ▸, Lock… / Unlock, Remove Worktree…. Missing rows offer Prune instead.
- [x] Move `open_worktree`, `reveal_worktree`, `remove_worktree` and `prune_worktrees` out of `branch_actions.vala` into `worktree_actions.vala` and add `worktree_switch`, `worktree_new_window`, `worktree_move`, `worktree_lock`, `worktree_unlock`, `worktree_set_color`. Keep the old action names working (or update every caller) so `action_consistency` stays green.
- [x] Remove the Worktrees group from the Branches panel: `populate_worktree_menu`, `bind_worktree` and the `WorktreeRow` cases in `panel_rows.vala`, and the `WORKTREES` case in `populate_group_menu`.
- [x] Docking: add `"worktrees"` (title "Worktrees", side LEFT) to the Log, Working Tree and Standard History profiles. Default layouts put it as a second tab in the Branches tab group: `TabGroupNode.from_array ({ "branches", "worktrees" }, "branches")`, with Branches the active tab.
- [x] Saved layouts: extend `PanelPlacement` with a "join the anchor's tab group" mode (e.g. `as_tab = true`, ignoring orientation and ratio) and teach `place_new_panel` to append the new panel id to the anchor's `TabGroupNode` without changing its active tab. Register `worktrees` with anchor `branches` in the three profiles, so users with saved layouts get the tab too. When `branches` is not in the saved layout, the panel starts hidden and can be opened from the Window menu, as for other new panels.
- [x] Accessibility: the list has an accessible label, rows announce folder, branch and status, and the toolbar buttons have tooltips.

**Checkpoint:** docking tests: default layouts have the tab; a saved layout without `worktrees` gains it next to Branches with Branches still active; a saved layout without Branches gets it hidden. Window tests: the panel lists worktrees, double-click switches, Ctrl+double-click opens a new window, the menu items run their actions, and the Branches panel has no Worktrees group. `docking`, `windows_main`, `action_consistency` and `accessibility` pass. Visual baselines updated on purpose.

**Implementation notes (2026-12-28).** Built as planned, except:
- **Toolbar layout.** The plan put New Worktree…, Prune (n) and the filter in one toolbar row. That row is wider than the left column of the Working Tree window, and a second row is taller than the Branches area of Standard History; either way the dock overflowed and shifted the whole column. The panel is now as compact as Branches: one row with the filter and an icon-only **+** button ("New Worktree…" as tooltip and accessible label). **Prune (n)** sits in a slim bar under the list ("1 folder is gone." · Prune (1)) that appears only while a worktree's folder is missing.
- **Rows.** Line 1 has the color dot, folder (bold when current) and branch. Line 2 has the path in the code font, then the badges. The path gives way to the badges; its tooltip shows it whole. On one line the badges squeezed the folder name to "fe…". The widget is `WorktreeRowWidget` in `src/ui/factories/worktree_rows.vala`, ready for the Task 4 switcher. Missing rows get a dashed dot and a struck-through folder name.
- **Menus.** A missing row's menu is only "Prune Stale Worktrees". The current and main rows have no Switch, Move or Remove; Change Color shows the palette with "(current)" on the row's color.
- **Actions.** `WorktreeActions.install` (in `MainWindowView.install_window_services`) holds the four moved actions plus the six new ones. `open_worktree` stays as an alias of `worktree_new_window`. `worktree_set_color` takes "<path>|<color>". `repo.new_worktree` is registered disabled until Task 6. New input-dialog factories: `for_move_worktree` and `for_lock_worktree`.
- **Activation.** Ctrl+double-click and Ctrl+Return are detected the same way as in the Repositories panel (a capture-phase click gesture plus a key controller). Activating the current or a missing row does nothing.
- **Docking.** `PanelPlacement.tab (anchor)` (`as_tab`) appends the panel to the anchor's tab group and leaves the active tab alone. A pre-Branches Standard History layout gets Branches split above the sidebar, with Worktrees as Branches' second tab.
- **CSS.** The `sg_wt_<color>` tokens, `.sg-wt-dot.sg-wt-<color>`, the row and badge classes, and `.sg-wt-prune-bar` are in `styles/nogit-dark.css`. The chip, split-button and theme fallback palette came with Task 4.
- **Tests.**
  - `test_docking`: the default tab in three profiles, and `saved_layout_gains_worktrees_tab` (joins the group and keeps Repositories active; hidden when Branches is hidden). The panel counts were updated.
  - `test_windows_main`:
    - panel specs for three prefixes
    - `/windows/worktrees_panel`, covering rows and order, the prune bar, the filter and its empty message, accessible text, per-row menus resolving to registered actions, activation routing, and a real Switch Here that leaves the other worktree current.
  - Baselines updated on purpose for the Log, Working Tree and Standard History windows. The only change is the new "Worktrees" tab label.
- **Checks.** Full `./ci.sh --headless --keep --no-perf` passes: 113/113 and 5/5 visual.

## Task 6: New Worktree dialog and entry points

**Files:** new `ui/dialogs_new_worktree.ui`, new `src/ui/views/dialogs/new_worktree_view.vala`, `resources/nogit.gresource.xml`, `meson.build` (`ui_files`), `src/app/screen_registry.vala`, `src/ui/factories/worktree_actions.vala`, `src/ui/factories/branch_actions.vala`, `src/ui/factories/panel_rows.vala`, `src/ui/main/main_menus.vala` / `ui/main_menu.ui`, `src/ui/widgets/graph_canvas.vala`, `tests/test_windows_dialogs.vala`

- [x] The dialog follows the mockup: mode segmented control, mode fields, Folder + Browse…, color swatches, options, command preview, Cancel / Create Worktree (default button, disabled while `!can_create`; the validation message sits under the field it is about).
- [x] Create → `WorktreeAddOp`. After success, act on `after`: `SWITCH_HERE` → `RepositorySwitch.request (…, false)`, `NEW_WINDOW` → `true`, `STAY` → only refresh. On failure the dialog stays open with the error.
- [x] Entry points (all but the switcher footer, which comes with Task 4), all opening the same dialog with a preset:
  - **New Worktree…** in the Worktrees panel toolbar.
  - Switcher footer.
  - Repository menu: *New Worktree…*.
  - Local branch menu: *Check Out in New Worktree…* (`repo.new_worktree_for_branch`), shown for branches that are not checked out anywhere.
  - Remote branch menu: *Check Out in New Worktree…* (`for_remote`).
  - Graph commit menu: *New Worktree from Here…* (`repo.new_worktree_at`).
- [x] Optional, last: drag a branch row from the Branches panel onto the Worktrees panel to open the dialog preset for that branch.
  - Done after Task 11: branch rows have a copy `Gtk.DragSource` carrying `nogit-branch:<name>` (copy, so the Repositories panel's move targets ignore it); the Worktrees panel's stack has a preloading `Gtk.DropTarget` that outlines the panel (`.sg-wt-drop-target`) only for a branch and runs `repo.new_worktree_for_branch`. Which branches can be dragged is `BranchRow.can_open_in_new_worktree`, the same rule as the branch menu item (now shared). Tested in `/windows/new_worktree_entry_points_and_after`.

**Checkpoint:** dialog tests per mode (the command preview matches, Create runs the op, `after` is honoured), every entry point opens it with the right preset, and validation blocks Create. `windows_dialogs`, `action_consistency` and `accessibility` pass.

**Implementation notes (2026-12-28).** Built as planned, except:
- **Screen.** `new_worktree_dialog` (`dialogs_new_worktree.ui`, `NewWorktreeDialogView`) is a registered screen, so it renders in `--render` and has a visual baseline (`tests/baseline/new_worktree_dialog.png`). Presets come in through `ViewContext.for_new_worktree (branch, commit)`.
- **One action for both branch kinds.** `repo.new_worktree_for_branch` takes a local branch or a remote one ("origin/x"); the dialog then makes the local tracking branch. `for_remote` was already the same preset. There is no separate remote action.
- **Entry points.**
  - The Worktrees panel's **+** button (`repo.new_worktree`, now enabled).
  - Repository → *New Worktree...*.
  - Local branch menu: *Check Out in New Worktree…*, only for branches that are not HEAD and not open in another worktree.
  - Remote branch menu: the same item (not on `origin/HEAD`).
  - Graph: *New Worktree from Here…* (`repo.new_worktree_at`).
  - The switcher footer entry came with Task 4 (`repo.new_worktree`).
- **View-model additions.**
  - `validation_target` ("choice" / "folder") and `validation_is_prompt`. The message sits under the field it is about. An empty field gets a quiet prompt; a real problem is shown in red.
  - `first_selectable ()`: Existing Branch starts on the first free branch.
  - `use_browsed_folder ()`: Browse… on a folder that has files puts the worktree in a new subfolder with the suggested name.
  - A Create stops the folder from following suggestions. Otherwise the list refresh moved it to "…-2", and the dialog switched to a folder that does not exist.
- **Folder hint.** "Next to the repository…" hides once you type your own folder; a reset button brings the suggestion back.
- **Parent folders.** `WorktreeAddOp` no longer creates the parent folder itself; `CliOperations.worktree_add` does, before running git. With the fake backend the op made real folders: the window tests' demo repository is at `~/Projects/orbital/features-odyssey`, so the Task 5 test left an empty `~/Projects/orbital` folder (now removed).
- **Not done (optional):** dragging a branch onto the Worktrees panel. (Done later; see the ticked item above.)
- **Tests.**
  - `/dialogs/new_worktree_dialog`: each mode's fields and preview, prompt vs error styling, the remote tracking note, folder error and reset, swatches, a failed Create keeping the dialog open, and Create with "Stay here".
  - `/windows/new_worktree_entry_points_and_after`: each action's preset, branch-menu items, "Switch this window to it" switching to the created folder, and "Open in new window" opening a window while this one stays.
  - VM test updates and the menu-parity list.
- **Checks.** Full `./ci.sh --headless --keep --no-perf` passes: 115/115 and 5/5 visual.

## Task 7: Checkout handoff

**Files:** `src/ui/factories/branch_actions.vala`, `src/viewmodels/commands/branch_commands.vala`, `src/ui/factories/error_presenter.vala`, `tests/test_windows_dialogs.vala`, `tests/test_vm_refs_and_remotes.vala`

- [x] Before `run_switch_local`, `run_switch_target` and the "switch to existing tracking branch" path in `run_switch_remote`, check `session.worktrees.find_by_branch (name)`. If the branch is open in another worktree, show the handoff dialog: **Switch to <folder>** (default; `RepositorySwitch.request (…, false)`), **Open in New Window**, **Check Out Detached Here** (the existing `run_checkout_detached` at the branch tip), and Cancel. Add an "Always switch without asking" check (D6).
- [x] Fallback for a race: if the switch still fails with `CHECKED_OUT_ELSEWHERE`, show the same dialog, using the path from the error.
- [x] Double-clicking a branch row (the `double-click-action` setting) goes through the same check.
- [x] Graph *Check Out…* on a commit whose only local branch is open elsewhere offers the handoff as well as detached.

**Checkpoint:** tests: the dialog appears for a branch in another worktree, each button does its job, the suppressed setting switches without asking, and the error fallback works with `FakeGitBackend` returning `CHECKED_OUT_ELSEWHERE`.

**Done.** Notes:

- **Plan.** `WorktreeHandoffPlan` and `BranchCommands.plan_handoff (session, branch)` in `branch_commands.vala` hold the text and buttons (Cancel, Check Out Detached Here, Open in New Window, Switch to <folder>), and `choice_at (index)` maps a button to a `HandoffChoice`. There is no detached button when the tip isn't loaded. When that worktree's folder is gone, it offers **Prune and Check Out Here** instead, without the check box.
- **Dialog.** `Confirm.choose_with_option` (buttons plus a check box), with the test hook `set_choose_option_test_handler`. The D6 check is stored only when you pick Switch. While it is set, branch checkouts switch the window without asking; *Check Out…* on a commit always asks.
- **Wiring.** `run_switch_local` and `run_switch_target` (local targets) check first. The remote "already tracks" path goes through `run_switch_local`. Branch-row and pill double-clicks use `repo.switch_branch`, so they are covered. (The `double-click-action` setting is for file lists, not branches.) `run_checkout_detached` prefers a branch at the commit that is free to check out; otherwise it offers the handoff for the one open elsewhere, where Detached means that same commit.
- **Race.** `SwitchToOp` also suppresses `CHECKED_OUT_ELSEWHERE` when its caller handles `WOULD_OVERWRITE` (`RepoOp.also_suppress_git_code`). On that error the caller refreshes the worktree list and shows the handoff, or git's usual alert when there is still no worktree to offer.
- **Tests.** `/windows/checkout_handoff` covers each button, the commit menu, remembering the choice and resetting it, the race fallback (with no git alert) and the plain error. `/viewmodels/worktree_handoff_plan` covers the labels, choices and the missing-folder variant. The window test lives in `test_windows_main`, next to the other worktree window tests, rather than in `test_windows_dialogs`. The demo repository has conflicts, so the detached checkout is tested in the clean linked worktree.

## Task 8: Safe removal

**Files:** new `ui/dialogs_remove_worktree.ui`, new `src/ui/views/dialogs/remove_worktree_view.vala`, `src/ui/factories/worktree_actions.vala` (`run_remove_worktree`, moved there in Task 5), `tests/test_windows_dialogs.vala`

- [x] Replace the two-step confirm in `run_remove_worktree` with the dialog from `RemoveWorktreeViewModel`: the worktree header; a warning block with the file list and "Stash them first" (D8); the unpushed line (✓ none / ⚠ n commits only on this branch); the checkboxes; the "window moves to" note; Cancel and a destructive primary button.
- [x] Order of steps: when the window shows this worktree, switch it to `window_moves_to` first. Then `worktree_remove` (force only when the user saw the dirty list). Then, if ticked, delete the branch with the existing delete op (it still refuses unmerged branches unless confirmed). Then, if ticked, delete the remote branch with the existing push `--delete` path. Stop at the first failure and report what was done.
- [x] Locked worktrees: the dialog says it is locked and why, and offers Unlock and Remove. Agent worktrees: route to the agent session delete flow.
- [x] Prune: *Prune stale (n)* lists the stale entries in its confirmation.

**Checkpoint:** tests for a clean worktree, a dirty one (the label counts the files and force is used), unpushed commits, removing the window's own worktree (the window ends on main), branch + remote deletion order, and locked and agent cases.

**Done.** Notes:

- **Dialog.** `ui/dialogs_remove_worktree.ui` and `RemoveWorktreeDialogView` (screen `remove_worktree_dialog`), opened through `ViewContext.for_remove_worktree (path)` and `WorktreeActions.open_remove_worktree`.
  - Layout as in the mockup: header, warning block with the files and **Stash them first**, the unpushed line, options, the "switches to main first" note, and Cancel plus a destructive button.
  - Paths are shown with `~` (full path in the tooltip), so the baseline doesn't depend on the machine.
  - Shown on its own, the screen shows the main worktree with Remove disabled and no loss block.
- **D8.** The new `WorktreeStashOp` (`ops.worktree_stash (path, message)`) opens the other worktree and runs `stash push --include-untracked`; the window's own worktree uses the normal stash. The dialog then reads the worktree again, and the button becomes plain "Remove".
- **Steps.** `RemoveWorktreeViewModel.remove (via, force_branch)` resumes from `stage` (START, WORKTREE_REMOVED, BRANCH_DELETED, DONE): unlock if locked, remove (forced only when changes were listed), branch, then remote branch.
  - The branch is deleted without force first. If git says it isn't fully merged, the dialog asks "Delete Unmerged Branch?", then forces or keeps the branch (`keep_branch`).
  - A failure stops there, and `progress_message` says what was done ("Removed worktree x. Deleting branch y failed.").
- **Own worktree.** The window switches to main first, through `RepositorySwitch`. The navigator won't switch under a modal dialog, so the dialog turns non-modal and hides during the move and comes back only on failure. The later steps run on the main session's operations.
- **Locked and agent worktrees.** A locked worktree shows "This worktree is locked: <reason>" and **Unlock and Remove**. An agent's worktree whose session is found goes to `AgentPaneBinder.delete_session_flow`; one without a session gets the normal dialog.
- **Prune.** Prune asks first ("Prune n Stale Worktrees?") and lists each folder and path.
- **Fake backend fix.** A linked worktree's HEAD mark now comes from its own HEAD (`refs ()`); the shared branch list keeps main's. Before, a detached checkout in a linked worktree cleared main's HEAD mark (a Task 4 regression the new test exposed).
- **Tests.** `/windows/remove_worktree_dialog` covers: clean; dirty (count, files, forced); stash first; branch plus remote branch with the unmerged question, in order (`Removing worktree`, `Deleting branch` fail then ok, `Deleting rm-three on origin`); locked; the window's own worktree ending on main; prune's list; and the agent route. The agent session there stays in memory, so nothing is written to the data folder. `/viewmodels/remove_worktree` covers stages, texts, stash, keep-branch and locked. There is a new outcome row for `worktree_stash` and a new baseline `remove_worktree_dialog.png`. The window test lives in `test_windows_main` with the other worktree window tests.

## Task 9: Repositories panel

**Files:** `src/viewmodels/panels/repositories_panel_vm.vala`, `src/services/registry/repository_summary_cache.vala`, `src/services/registry/repository_registry.vala` / `repository_entry.vala`, `src/ui/panels/repositories_panel.vala`, `ui/panels/repositories.ui`, `tests/test_registry.vala`, `tests/test_windows_main.vala`

- [x] `RepoTreeRowKind.WORKTREE`: child rows under a repository row, loaded lazily through the summary cache (`worktrees` + `worktrees_loaded`, same pattern as submodules), with a color dot, branch, status and AGENT/missing/locked badges, and a trailing "New worktree…" row.
- [x] Opening a linked worktree folder (Repository → Open…, or the CLI) must not add a separate registry entry. It marks the parent entry's worktree row as current. Existing stray entries that point into a linked worktree are folded into their parent the way stray submodule entries are dropped today (keep an `explicit_worktree` flag only if the user opened it on purpose, matching `explicit_submodule`).
- [x] Activation reuses `RepoOpenMode`: SAME_WINDOW switches, Ctrl+double-click / Ctrl+Return opens a new window.
- [x] Context menu: Switch Here, Open in New Window, Reveal in File Manager, Rename / Move… (`worktree_move` with an input dialog; when the window shows the moved worktree, switch it to the new path), Change Color ▸ (palette submenu, `set_color`), Lock… / Unlock, Remove Worktree… (Task 8). Use the same `repo.worktree_*` actions and menu builder as the Worktrees panel (Task 5).
- [x] "Group by worktree" toggle in the panel header (default on), saved in GSettings.

**Checkpoint:** registry tests for folding linked worktree entries, panel tests for nesting, activation modes and each menu item. `registry` and `windows_main` pass.

**Done.** Notes:

- **Rows.** `RepoTreeRowKind` gains `WORKTREE` and `NEW_WORKTREE`.
  - Under a repository: its worktrees (main first, then by folder, missing last), then "New worktree…" (only under the window's own repository), then its submodules. The children are composed from `worktree_part` and `submodule_part`.
  - A repository with only its main worktree shows no worktree rows; its row reads "(n worktrees)" otherwise.
  - Worktree rows show the color dot, "(branch)" and the badges (AGENT, locked, missing, n ✎, ↑, ↓). A missing one is struck through.
  - When the worktree rows show, the highlight moves from the repository row to the current worktree row (`current_elsewhere`, `shows_current`).
- **Data.** The window's repository uses its live `WorktreeService` list, updated in place when only the counts change. Other repositories load theirs through `RepositorySummaryCache.enqueue_worktrees` when their row opens, only if `.git/worktrees` exists; a placeholder row shows until then. The colors and agent flags come from the new static `WorktreeService.summarize`, shared with the service.
- **Linked windows.** `RepoInfo.main_worktree_root` names the main worktree.
  - `AppServices.open_repository` lists the main worktree instead of the linked one: `RepositoryRegistry.fold_linked_worktree` drops a stray entry, or rewrites it to the main path when the repository isn't listed, keeping its group and a custom name.
  - The registry also folds stray entries on load, reading `.git` and `commondir` on disk (`linked_worktree_main_root`).
  - The panel hides entries it knows to be linked worktrees while grouping is on.
  - A window on a linked worktree shows its repository's row, which stands for the main worktree (activating it switches there), with the worktree row current.
  - No `explicit_worktree` flag: the mockup groups linked folders even when opened directly, so nothing would set it.
- **Activation and menus.** Activation goes through `activate_row` (SAME_WINDOW and NEW_WINDOW as before; "New worktree…" runs `repo.new_worktree`).
  - The window's own worktree rows use `WorktreesPanel.populate_menu`, so they get the same items and `repo.worktree_*` actions. Rename / Move… isn't offered for the worktree the window shows, as in the Worktrees panel.
  - Worktrees of other repositories get Open, Open in New Window and Open Containing Folder.
  - The repository row of the window adds New Worktree…. Worktree rows don't drag and take no drops.
- **Toggle.** "Group by Worktree" toggle next to the filter box, bound to `RepositoriesPanelViewModel.group_by_worktree` and the new `repos-group-by-worktree` key (default on). Every window follows it.
- **Fake backend.** Linked worktree states now report `is_worktree` and the main repository's common dir, as git does. `worktree_move` keeps the moved state linked.
- **Tests.**
  - `/services/registry/folds_linked_worktrees`: the disk detection, including a submodule's `.git` file, folding, and folding on load.
  - `/viewmodels/repositories_panel_worktrees`: nesting, order, badges, activation, in-place updates, folding, the toggle and a linked-worktree window.
  - `/services/integration/linked_worktree_folds_into_repository`: real git; opening a linked worktree, the stray entry, and a closed repository's lazy list.
  - `/repository_switching/repositories_panel_worktrees`: rows on screen, each menu item, the toggle.
  - The window test lives in `test_repository_switching` (its Log window has the panel) rather than `test_windows_main`. Baselines `log_window.png` and `working_tree_window.png` were updated for the toggle.

## Task 10: Pills, branch rows, preferences

**Files:** `src/ui/widgets/graph_canvas.vala` (pill drawing), `src/ui/factories/panel_rows.vala`, `src/ui/views/setup/prefs_view.vala`, `src/viewmodels/setup/prefs_vm.vala`, `src/viewmodels/dialogs/repo_settings_vm.vala`, `data/dev.nogit.NoGit.gschema.xml`, `tests/test_settings.vala`, `tests/test_vm_tools_and_setup.vala`

- [x] Graph: a branch pill for a branch that is open in another worktree draws a small folder glyph in that worktree's color. The HEAD pill of the current worktree gets the color dot. The tooltip says "Checked out in <folder>".
  - Done: `RefPills.apply_worktrees` (head color/folder, branch folders) and `worktree_tooltip`; `GraphPanelViewModel.pills_with_colors_at`, `pill_tooltip` and `pills_changed`; `Renderers.draw_pill` draws the mark in `wt_<color>`; the canvas has a `query-tooltip` handler. The HEAD tooltip says "Checked out here, in <folder>". The journal panel gets the same colors (`pills_with_colors_for`). The marks show only when the repository has more than one worktree.
- [x] Branch rows: the lane swatch stays; add a trailing muted label with the folder name and a color dot when the branch is open elsewhere ("here" for the current one).
  - Done: `BranchRow.worktree_here` / `worktree_label`; `BranchRowSlot` updates the mark live from the row's notify signals. The folder label is capped at 10 characters so the branch name keeps its room in a narrow panel; the full folder is in the tooltip.
- [x] Preferences: a Worktrees section (under Commands, or a 10th category) with the D2 location choice + folder picker, the folder name pattern (`{repo}-{branch}`), and the default "after creating" choice. New keys: `worktree-location` (enum), `worktree-root` (s), `worktree-name-pattern` (s), `worktree-after-create` (enum).
  - Done under Commands, with an "Example: ~/code/nogit-feature-login" preview. Validation: the name pattern must contain `{branch}`; the folder must not be a file. The keys are in Low-level Properties with reset. An empty `worktree-root` means `~/worktrees` (not the agents' folder, where worktrees count as agent worktrees); a leading `~` is expanded. `WorktreeService.settings` (a self-clearing weak ref, set in `open_repository`) feeds `suggest_path`; `NewWorktreeViewModel.after` defaults from it.
- [x] Repository Settings → Worktrees: the D3 copy-files list and the default color for new worktrees.
  - Done as a tab added in code (like Submodules): one pattern per line, saved with the new backend method `set_config_values` (`--unset-all`, then `--add` per value; contract scenario and `SetConfigValuesOp` outcome row), and a color dropdown (Auto + palette) stored in `nogit.worktree.defaultColor`, which `next_color()` honours.
  - Also fixed: `WorktreeService.agents` and `RepositorySummaryCache.agents` were plain `weak` pointers; a worktree refresh that outlived `AppServices` crashed on them. They are `GLib.WeakRef` now.

**Checkpoint:** `settings` (schema defaults round-trip) and `vm_tools_and_setup` pass. Visual baselines updated on purpose (`meson compile -C build update-baseline`; check `build/tests/visual-out/` first).
  - Passed: full `./ci.sh --headless` (117/117 functional, 5/5 visual). Only `repo_settings.png` changed (the new tab in the sidebar); the demo repository has one worktree, so graph screens show no marks.

## Task 11: Docs and release checks

- [x] README: replace the "Agent & worktree data" wording where needed, and add a short **Worktrees** section (Worktrees panel, switcher, colors, new/remove, handoff).
  - Done: the identity table now has "Agent data" (agent worktrees under `$XDG_DATA_HOME/nogit/worktrees/` or `ai-worktree-root`) and a "Worktree settings" row; the status paragraph lists Worktrees; the new **Worktrees** section covers the switcher, colors, the panel and Repositories panel, New Worktree, the handoff, safe removal and the settings.
- [x] `docs/smoke-test.md`: steps to open the Worktrees panel, create a worktree in each mode, switch in place and in a new window, hit the handoff, and remove a dirty worktree.
  - Done as steps 33–40 (also copy files and default color, the pill and branch-row marks, prune and the Repositories panel).
- [x] `docs/architecture.md`: `WorktreeService`, the Worktrees panel and where the colors live. Note in `docs/plans/branches-view-reorganization.md` that Q4 was replaced by D5 of this plan.
  - Done: §5a "Worktrees" and a line in the services list; the agents section names `ai-worktree-root`. Q4 is marked replaced in both places it appears.
- [x] Shortcuts window lists the D4 shortcut.
  - It already did (`repo.worktree_switcher`, "Switch Worktree…", from Task 4). After Task 11 the Repository menu also got **Switch Worktree...** (above New Worktree...), checked by the menu parity test. `/accessibility/shortcuts_window_filter` now checks that filtering by "Switch Worktree" shows one row and that its keys read Ctrl+Alt+W.
- [x] Full `./ci.sh --headless` passes.
  - Passed with perf: 117/117 functional, 5/5 visual, 1/1 perf.

---

## Order and dependencies

- Tasks 1 → 2 → 3 run in order.
- After Task 3: Task 4 (switcher), Task 5 (Worktrees panel), Task 7 (handoff) and Task 10 (pills, rows, preferences) can start.
- After Task 5: Task 6 (New Worktree dialog), Task 8 (safe removal) and Task 9 (Repositories panel).
- Task 11 (docs) runs last.

Task 5 comes before 6, 8 and 9 because it creates `worktree_actions.vala` and the shared worktree menu that those tasks extend. Task 7 shares `branch_actions.vala` with Task 6, and Task 10 shares `panel_rows.vala` with Task 5: run those pairs one after the other. The smallest useful release is Tasks 1–6 (switcher, colors, Worktrees panel, create). Tasks 7–10 can follow one at a time.

## Out of scope

- Opening a terminal in a worktree (D7).
- `git worktree repair` UI. Missing folders are shown and can be pruned; a repair action can follow.
- Per-worktree git config (`extensions.worktreeConfig`).
- Bare-repository-plus-worktrees layouts as the primary workflow. They are listed and switchable, but the "main" worktree logic assumes a non-bare main.
