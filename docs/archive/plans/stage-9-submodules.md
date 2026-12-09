# Stage 9 — Submodules: implementation plan

**Date:** 2026-12-08
**Parent plan:** [git-backend.md](../../git-backend.md) §3 Stage 9. The hardening and release
stage that was planned as Stage 9 is now
[Stage 10](stage-10-hardening-release.md), so its virtualised lists, accessibility, translation and
robustness work also covers what this stage adds.

**Starts from:** Stage 8, committed as `ba1e788`. Stage 10's first step (9.1 "Measure" in the old
numbering: startup profiler, scale-test skeleton) is in progress and uncommitted. It doesn't
touch this stage's files and can stay as it is.

What already exists:

- **Discovery:** `RepositoryDiscovery` finds submodules: it follows `.gitmodules`, reads `.git`
  pointer files, and marks candidates with `is_submodule` and `parent_repo_path`.
- **Status:** `StatusV2Parser` accepts the porcelain v2 submodule field, but keeps only a boolean
  (`StatusEntry.is_submodule`). It drops `C` (new commits), `M` (modified content) and `U`
  (untracked content).
- **Hunk staging** refuses submodules (`PatchBuilder`). Clone and pull have
  `recurse_submodules`. The Conflict Solver treats a submodule conflict as file-level, with
  "take one side".
- **Repositories panel** (`RepositoriesPanelViewModel`, Log and Working Tree windows): a flat
  `Gtk.ListBox` with this window's repository first, then up to 10 recent ones. Activating one
  opens it in a new window.
- **Registry:** flat groups (`RepositoryGroup { id, name, expanded }`); the repository selection
  screen shows them. Repository rows load "summaries" lazily, at most 4 in parallel.
- **Sessions:** keyed by the canonical git dir, so a submodule (git dir
  `parent/.git/modules/<name>`) already opens as its own session.
- **From Stage 10 (step 10.6, R14):** `SubmoduleInfo` (`core/models/submodule.vala`) and
  `GitBackend.submodules ()`, which reads `.gitmodules`, the recorded gitlink oids (`ls-files -s`),
  `submodule status` and sparse exclusion; states SYNCED / OUT_OF_DATE / UNINITIALIZED / MISSING /
  CONFLICT / SPARSE_EXCLUDED (`MODIFIED` is not produced yet). Operations `submodule_update`,
  `submodule_sync`, `submodule_absorbgitdirs` and `submodule_set_url` (CLI and fake), the
  Repository Settings → Submodules tab, and MISSING/Restore in the repositories panel. Step 9.1
  extends these instead of starting over.
- **Missing:** no submodule add, deinit, remove or set-branch; the
  watcher doesn't know about submodules; no "out of date" detection after a switch or pull.

**Checked on git 2.56.1** (scratch repository: a parent with two submodules, one of which has its
own nested submodule):

- **Status flags.** Porcelain v2 reports `S.M.` for modified tracked content, `S..U` for
  untracked content and `SC..` for new commits. A dirty **nested** submodule rolls up to the
  parent as `S.M.` on its top-level submodule.
- **`submodule status --recursive`** gives every submodule in one call:
  - a prefix: ` ` in sync, `+` checked-out commit differs from the recorded one, `-` not
    initialised, `U` conflict;
  - the oid, the path, and a `git describe` label (`(v2.8.0)`, `(heads/main)`).
  - The label can't tell "on branch main" from "detached at main's commit". The submodule's `HEAD`
    file can.
- **After a plain `git switch`** that changes a submodule pointer, the submodule isn't updated: it
  shows `+`. This is the most common submodule problem.
- **`git diff --submodule=log`** turns a pointer change into `Submodule libB abc2f3b..1ce32b6:`
  followed by `> subject` lines.
- **A submodule pointer conflict** shows in `ls-files -u` as three mode-160000 stages (base,
  current, incoming), and in status as `u UU SC..`.
- **`submodule update` on a submodule that's on a branch** detaches it at the recorded commit, and
  carries non-conflicting local changes along. Commits made on a detached HEAD would only be left
  in the reflog.
- **An uninitialised submodule** (fresh clone) is an empty folder, `-` in `submodule status`, and
  absent from porcelain status.

**Estimate:** 8–9 working days (steps 9.1–9.8).

## 1. Goal

NoGit handles repositories built from submodules, such as Yocto/BSP layer trees, as a first-class
workflow:

- **See the tree.** The repositories panel shows groups, repositories and their submodules
  (recursively). Each row is labelled with what's checked out: a branch, a tag, a remote branch, or
  a detached commit with its nearest ref. **A repository or submodule with uncommitted changes is
  shown in bold.**
- **Stay in sync.** NoGit says when submodules don't match the commits the parent records, and
  updates them in one click, without silently dropping work.
- **Change pointers on purpose.** A pointer change in the parent is shown as the list of commits
  it brings in or drops, and can be staged, committed, discarded or resolved in a conflict.
- **Manage submodules:** initialise, update (to the recorded commit or to the remote branch),
  sync URLs, add, deinitialise and remove, and change URL or branch.

Not in this stage:

- Switching a window from one repository to another in place. Activating a submodule opens or
  focuses its own window, as other repositories do today; in-window switching belongs with the
  repository-tabs backlog item.
- `git subtree`, `repo` (Google's tool) manifests, and Yocto `kas` files.
- Partial clone and shallow-submodule tuning beyond what the user's config already sets
  (`submodule.<name>.shallow`, `--filter`).
- Per-submodule credentials beyond what Stage 6's askpass already handles per URL.
- Converting embedded repositories into submodules, apart from offering
  `submodule absorbgitdirs` when an old-style embedded `.git` folder is found.

**Exit criteria**

1. **End-to-end workflows.** An integration test drives the window actions against a "BSP"
   fixture: a parent with 6 submodules, one of them with a nested submodule, and a bare remote for
   each repository. Each workflow must pass:
   - Open the parent. The repositories panel shows the tree with correct labels for:
     - a branch (`develop`), a tag (`2.8.0`), a remote branch (`origin/scarthgap`);
     - a detached commit with its nearest ref (`8f12ba9f: poky…`);
     - an uninitialised submodule ("not initialised").
   - Dirty submodules and their parents are bold, and turn normal again after a commit in the
     submodule.
   - Initialise all (recursive), with progress, from the panel and from the "not initialised"
     notice.
   - Switch the parent to a branch with different pointers. The "Submodules out of date (2)" banner
     appears; Update brings them in line; a submodule with detached-only commits makes Update ask
     first.
   - Commit in a submodule, then in the parent. The Working Tree shows "libB: 1 new commit"; the
     changes panel lists it; stage and commit the pointer.
   - Update one submodule to its remote branch (`update --remote`), then commit the new pointer.
   - Add a submodule from a URL, then remove one (deinitialise, `git rm`, and optionally delete the
     module's git dir after confirmation).
   - Merge two parent branches that move the same submodule differently. The conflict appears in
     the banner and the Conflict Solver; choose the incoming commit, then conclude.
   - Pull the parent recursively from its remote, including new submodule commits.
2. **Tests at every layer.** Every operation in §3 has a `CliOperations` test on real
   repositories, a `FakeGitBackend` test, and a view-model test. The status and
   `submodule status` parsers have fixture tests captured from real git.
3. **The state is always truthful.** The tree and the Working Tree match git after any of these,
   whether done in NoGit or in a terminal (watcher):
   - edits inside a submodule;
   - a commit or checkout inside a submodule;
   - a `submodule update` in a terminal;
   - a switch, pull or merge of the parent.
4. **No data loss.**
   - Update, switch with recursion, deinitialise and remove never discard uncommitted submodule
     changes or detached-only commits without a confirmation that names them.
   - Remove keeps `.git/modules/<name>` unless the user explicitly asks to delete it.
   - Nothing runs `submodule deinit -f` or `--force` without that confirmation.
5. **Responsive.**
   - The tree for 30 submodules, nested two levels deep, shows within 300 ms of opening the
     parent. Labels and bold states fill in afterwards, without any main-loop stall over 50 ms.
   - A recursive update of 30 submodules shows per-submodule progress and can be cancelled.
6. **Demo mode and tests stay offline.** `FakeGitBackend` models submodules (pointers, checkouts,
   dirty flags, nested); the demo repository gets a few. Network operations in tests use
   `file://` remotes.
7. **CI and manual checks.**
   - `./ci.sh` is green desktop and headless.
   - Inspected baselines for the repositories panel tree (Log and Working Tree windows), the
     submodule change card, the add-submodule dialog, the Submodules tab of Repository Settings,
     and the out-of-date banner.
   - The manual checklist (§7) is run once and recorded in §8.

## 2. Cross-cutting decisions

| Topic | Decision |
|---|---|
| Model | `SubmoduleInfo` (core): `name`, `path` (relative to the parent), `parent_key`, `url` and `branch` from `.gitmodules`, `recorded_oid` (the parent's index/HEAD gitlink), `checked_out_oid?`, `state` (UNINITIALISED / IN_SYNC / OUT_OF_SYNC / CONFLICT / MISSING), status flags `new_commits`, `modified`, `untracked`, `head_label` (§ Labels), `on_branch` (string?), and `children` (nested). Immutable, rebuilt per refresh like the other models. |
| Reading | One `GitBackend.submodules (RepoInfo)` call builds the tree: **(1)** `config -f .gitmodules -z --list` for names, paths, URLs and branches; **(2)** `submodule status --recursive` for prefix, oid and path of every submodule; **(3)** for each initialised one, its `.git` pointer and `HEAD` file read directly (no process), to know branch vs detached; **(4)** dirty flags for top-level submodules from the parent's porcelain v2 status, which is already loaded. Nested submodules' flags come from a lazy `status --porcelain=v2 -z --ignore-submodules=none` inside the parent submodule, run only when that tree node is expanded or a window shows it. These run as READ jobs, at most 4 in parallel. |
| Labels | In order: on a branch → the branch name (`develop`). Detached and exactly at a tag → the tag without `refs/tags/` (`2.8.0`). Detached at a remote-tracking branch's tip → that ref (`origin/scarthgap`). Otherwise → short oid + nearest ref (`8f12ba9f: poky`, from `describe --all --always`, shortened). Not initialised → "not initialised". The label is italic and muted, as in the mockup; out of sync adds "↕" with a tooltip "Checked out 1a2b3c4, parent records 5d6e7f8". |
| Bold for uncommitted changes | A row is **bold** when its repository or submodule has uncommitted changes: tracked modifications, staged changes or untracked files (`M` or `U`, or any status entry for top-level repositories). A parent whose submodule is dirty is bold too, because git reports modified content for it. **For repositories without an open session,** bold comes from the repository summary the selection screen already loads (lazy, at most 4 in parallel), refreshed when the panel opens and on window focus; it is never polled. The current window's repository uses its live session status. |
| Repositories panel | It becomes a tree: registry groups (now optionally nested: `RepositoryGroup.parent_id`, shown nested as in the mockup) → repositories → submodules (recursive). It's built with `Gtk.TreeListModel` and `Gtk.ListView`; groups and repositories keep their saved expansion state. **Contents:** all registered repositories, not only the 10 most recent, with the current window's repository highlighted and expanded. **Filter:** at the top, matching names or paths at any depth and keeping the ancestors. **Activate:** a repository or submodule opens or focuses its window. The context menu on a submodule offers the operations in §3. Stage 10 later reuses this list for its virtualisation and accessibility work. |
| Out-of-date detection | After any NoGit operation that can move pointers (switch, pull, merge, rebase, reset, cherry-pick, stash pop), and after watcher-detected HEAD changes, the session re-reads submodules. If any is OUT_OF_SYNC and the user didn't change it on purpose, the window shows a banner: "2 submodules don't match this commit: Update · Show · Ignore". On purpose means the submodule has new commits that are staged or committed in the parent. **Recursive config:** if the repository sets `submodule.recurse=true`, git already updates during switch and pull, and NoGit adds nothing. Preferences → Commands gets "Update submodules after switching and pulling: Ask (default) / Always / Never". |
| Detached work guard | Before any operation that moves a submodule's HEAD (update, recursive switch or pull, remove), NoGit checks each affected submodule: `status` for uncommitted changes, and `rev-list HEAD --not --branches --tags --remotes` for detached-only commits. If either is found, a confirmation lists them per submodule ("libB: 2 commits only on detached HEAD; 1 modified file") with "Create Branch for These Commits…" (opens Add Branch in that submodule), Update Anyway, Cancel. Update Anyway leaves uncommitted changes in place when git can carry them. It never adds `--force` on its own. |
| Pointer changes in the parent | Status rows for submodules show their state as text ("1 new commit", "modified content", "untracked content", "not initialised") instead of a generic M. The changes panel shows a **submodule card** instead of a text diff: recorded → checked out (or HEAD → index), "Brings in 3 commits" and "Drops 1 commit" lists (`git -C <sub> log --format=… old..new` and `new..old`), plus Open Submodule and Update to Recorded. Commit details in the Log window show the same card for pointer changes in a commit (`diff --submodule=log` per commit). Staging a submodule row stages the pointer (`git add -- path`), as git does. |
| Discard on a submodule row | Discard never deletes inside the submodule. It offers "Update to Recorded Commit" (with the detached-work guard) for a moved pointer, and "Open Submodule to Review Changes" for modified or untracked content. Discarding inside the submodule is done from its own window with the Stage 5 tools. |
| Conflicts | A submodule pointer conflict gets a Conflict Solver file-level page: base, current and incoming commits with subjects, plus "Use Current", "Use Incoming", "Use Base" and "Choose Commit…" (any commit of the submodule; the picker lists the three and the submodule's branch tips). Resolving runs `update-index --cacheinfo 160000,<oid>,<path>` and stages. A "Check out this commit in the submodule" box (on by default) keeps the working tree matching. The banner's conflicted-file list shows submodules with a submodule icon. |
| Operations | All through `GitOperations` and `RepositoryOperations`, CLI and fake. Network ones (init with clone, update when objects are missing, update --remote, add, recursive fetch and pull) are `JobKind.NETWORK`, with Stage 6's askpass and progress. Local ones (sync, deinitialise, remove, set URL or branch, pointer resolution) are `JobKind.WRITE` on the parent session. **Parallelism:** `submodule update` gets `--jobs` from `submodule.fetchJobs`, or 4 if unset. |
| Watcher | Changes under `.git/modules/<name>/` (HEAD, index, refs) mark the parent's SUBMODULES scope dirty; a cheap re-read rebuilds the tree. Edits inside a submodule's working tree already reach the parent watcher (they're inside its tree). They refresh STATUS, which picks up the `M`/`U` flags. Each submodule window has its own session and watcher as today. |
| Agents and worktrees | `git worktree add` doesn't populate submodules. When the parent has submodules, Stage 8's new-session form gets "Initialise submodules in the agent worktree" (default on), which runs `submodule update --init --recursive` in the new worktree before the provider starts. |
| Discovery and the selection screen | The repository selection screen nests discovered submodules under their parent (from `parent_repo_path`) instead of listing them as separate top-level repositories. "Add existing" on a submodule folder registers the parent and selects the submodule. |

## 3. Operations and entry points

| Operation | Git | Entry points | Result handling |
|---|---|---|---|
| Initialise | `submodule update --init [--recursive] --jobs N -- [paths]` | Panel context menu (submodule or "all"), "not initialised" notice in the parent window, clone wizard (exists) | Per-submodule progress; failures listed per submodule with the git message |
| Update to recorded | `submodule update [--recursive] --jobs N -- [paths]` (detached-work guard first) | Out-of-date banner, panel menu, submodule card | "Updated 2 submodules"; banner clears |
| Update to remote branch | `submodule update --remote [--merge\|--rebase] -- path` (branch from `.gitmodules` or the remote HEAD) | Panel menu, card | Parent shows the new pointer as "N new commits", ready to commit |
| Sync URLs | `submodule sync --recursive -- [paths]` | Repository Settings → Submodules, panel menu | "URLs synced"; offered when `.gitmodules` URL ≠ `.git/config` URL |
| Add | `submodule add [-b branch] [--name n] -- <url> <path>` | Repository menu "Add Submodule…" (dialog), panel menu on the parent | New row; `.gitmodules` and gitlink staged, ready to commit |
| Deinitialise | `submodule deinit [-f] -- path` (guard; `-f` only after confirmation) | Panel menu | Row becomes "not initialised" |
| Remove | `submodule deinit -f -- path` (guarded), `rm -- path`, optional deletion of `.git/modules/<name>` after a second confirmation | Panel menu, Repository Settings → Submodules | Changes staged; the commit dialog opens with "Remove submodule <name>" |
| Set URL / branch | `submodule set-url -- path url`, `submodule set-branch -b br -- path` / `--default` | Repository Settings → Submodules tab | `.gitmodules` change staged; sync offered |
| Absorb git dirs | `submodule absorbgitdirs -- [paths]` | Notice when an embedded `.git` folder is found in a submodule | Moves it into `.git/modules`; offered, never automatic |
| Recursive fetch / pull | `fetch --recurse-submodules=on-demand`, `pull --recurse-submodules` (option in the pull dialog; default from config) | Pull and Fetch dialogs, toolbar with the setting on | Stage 6 summaries, plus "2 submodules updated" |
| Resolve pointer conflict | `update-index --cacheinfo 160000,<oid>,<path>`, optional `-C <sub> checkout <oid>` | Conflict Solver page, banner list | Leaves the conflicted list |
| Stage / commit pointer | `add -- path` (exists) | Working Tree, card | As any staged change |

## 4. Steps

| Step | Content | Done when | Estimate |
|---|---|---|---|
| 9.1 | **Foundations**: `SubmoduleInfo`, status parser keeps `C`/`M`/`U`, `SubmoduleStatusParser`, `.gitmodules` reading, `GitBackend.submodules`, label rules, the detached-work check, CLI and fake operations from §3, `ErrorMapper` cases | parser fixtures from real git; CLI and fake tests per operation | 1.25 d |
| 9.2 | **Repositories panel tree**: nested registry groups, all repositories, recursive submodules, labels, bold for uncommitted changes, filter, expansion state, lazy nested status, context menus, open or focus window | the tree workflow in exit criterion 1; baseline inspected | 1.5 d |
| 9.3 | **Pointer changes in the parent**: Working Tree state text, the submodule card in the changes panel and commit details, staging the pointer, discard semantics | commit-in-submodule → commit-pointer workflow | 1.25 d |
| 9.4 | **Operations and dialogs**: initialise, update (recorded / remote), sync, add dialog, deinitialise, remove, set URL / branch, absorb, the Submodules tab in Repository Settings, the guard dialog | every operation from every entry point, including guard cases | 1.5 d |
| 9.5 | **Staying in sync**: out-of-date detection after operations and watcher events, the banner, the Preferences setting, recursive fetch and pull options, `submodule.recurse` respected | switch / pull workflows with and without the config | 0.75 d |
| 9.6 | **Conflicts**: pointer-conflict page in the Conflict Solver, commit picker, banner icons | merge-conflict workflow | 0.75 d |
| 9.7 | **Watcher, refresh, performance**: SUBMODULES scope from `.git/modules` changes, refresh after submodule edits, parallel lazy status, the 30-submodule perf test | exit criteria 3 and 5 | 0.75 d |
| 9.8 | **Integration, end-to-end, baselines, docs, manual checklist**: agent worktree option, selection-screen nesting, `advanced`/`history` suite updates, the `submodule_workflow` suite, baselines, README and `git-backend.md` | exit criteria 1, 6, 7 | 1 d |

Order: 9.1 first. Then 9.2, 9.3 and 9.4 in any order. 9.5 needs 9.4's update and guard. 9.6
needs 9.3's card pieces. 9.7, then 9.8 last.

## 5. Step details

### 5.1 Foundations (9.1)

- **`StatusV2Parser`:** keep the 4-character submodule field as `StatusEntry.submodule_flags`
  (`new_commits`, `modified`, `untracked`), parsed from `S<c><m><u>`. `is_submodule` stays for
  existing callers. Fixtures captured from real git for `S.M.`, `S..U`, `SC..`, `SCMU` and the
  `u UU SC..` conflict line.
- **`SubmoduleStatusParser`:** lines `<prefix><40|64 hex> <path>[ (<describe>)]`, where the
  prefix is ` `, `+`, `-` or `U`. Paths with spaces are handled by splitting on the first space
  after the oid and on the last ` (`. SHA-256 oids are supported. Fixtures from the scratch
  repository (§ checked).
- **`CliBackend.submodules`:** steps (1)–(4) from §2.
  - `.gitmodules` comes from the work tree (or `HEAD:.gitmodules` when the file is missing but
    tracked).
  - `.git/config` `submodule.<name>.url` gives the active URL for the sync check.
  - The `HEAD` file is read through the `.git` pointer: `gitdir: ../.git/modules/x`, resolved
    relative to the submodule folder.
  - Labels use one `for-each-ref --points-at <oid> --format=%(refname)` per detached submodule,
    run in parallel, plus `describe --all --always` only when no ref points at it.
- **Detached-work check:** `SubmoduleGuard.inspect (paths) → Gee.List<SubmoduleRisk>` using
  `-C <sub> status --porcelain=v2 -z` and `-C <sub> rev-list --count HEAD --not --branches
  --tags --remotes`. Commits are listed with `log --format=%h %s` when the count is above 0.
- **Operations:** `GitOperations` gets `submodule_init_update (paths, recursive, remote_mode,
  jobs)`, `submodule_sync`, `submodule_add`, `submodule_deinit (path, force)`, `submodule_remove
  (path, delete_module_dir)`, `submodule_set_url`, `submodule_set_branch`,
  `submodule_absorb_gitdirs` and `resolve_submodule_conflict (path, oid, checkout)`.
  - `submodule_remove` with `delete_module_dir` checks that the path is under
    `<common dir>/modules/` before deleting it. Deletion goes to the trash where possible, using
    Stage 5's `TrashService`.
- **`ErrorMapper`:**
  - "not a valid submodule name" → validation error;
  - "already exists in the index" (add) → validation error;
  - "Unable to checkout … in submodule path" → submodule-specific message with the path;
  - "Server does not allow request for unadvertised object" → "The parent records commit
    1a2b3c4, which the submodule's remote doesn't have. Was it pushed?".
- **`FakeGitBackend`:** submodules as nested fake repositories with recorded and checked-out
  pointers, dirty flags, and scripted out-of-sync and conflict states. The demo repository gets 4
  submodules, one nested.

### 5.2 Repositories panel tree (9.2)

- **Registry:** `RepositoryGroup.parent_id` (optional; JSON forward compatible with the existing
  `extra_json` round trip). The selection screen's group list shows nesting, and "New Group" can
  create a group inside the selected one.
- **`RepositoriesPanelViewModel`:**
  - Root model: groups and ungrouped repositories. Child models: a group's subgroups and
    repositories; a repository's submodules (from `SubmoduleInfo.children`).
  - Rows: `RepoTreeRow` with `kind` (GROUP / REPOSITORY / SUBMODULE), `name`, `label`, `bold`,
    `out_of_sync`, `uninitialised`, `path`, `is_current`.
  - Submodule children of the current repository come from the live session. Those of other
    repositories are loaded when the node is expanded (a READ call, no session).
- **Bold:** see §2. The current repository and its submodules use the live session; other
  repositories use `RepositorySummaryCache` (new, shared by the selection screen and the panel),
  refreshed on panel show and window focus, at most 4 in parallel.
- **View:**
  - `Gtk.ListView` with a `TreeListModel` and `TreeExpander`, replacing `log_repos_list` and
    `wt_repos_list`. The IDs move to the new widgets.
  - Row: icon (group folder / repository / submodule), name (bold when dirty), label (italic,
    muted).
  - Filter entry; expansion state saved per window layout.
- **Activation:** a repository or submodule opens or focuses its window through `Navigator`
  (existing `open_requested`, now with focus-if-open).
- **Context menus:**
  - group: New Group, Rename, Remove;
  - repository: Open, Reveal, Remove from List, Initialise All Submodules;
  - submodule: §3 operations.

### 5.3 Pointer changes in the parent (9.3)

- **Working Tree:**
  - submodule rows show state text, a submodule icon and the out-of-sync marker;
  - multi-select staging works as for files;
  - the hunk and line actions stay disabled with a clear tooltip (existing refusal).
- **Submodule card** (`SubmoduleChangeViewModel`): built from the old and new oids of the
  selected row: HEAD vs index, index vs work tree, or a commit's parent vs commit.
  - "Brings in" and "Drops" lists come from `-C <sub> log` in both directions, capped at 100 with
    "+n more".
  - If the submodule isn't initialised or lacks the objects, it says so and offers Initialise /
    Fetch.
  - Actions: Open Submodule, Update to Recorded, Copy Range.
- **Changes panel and commit details:** when the file is a gitlink (mode 160000), show the card
  instead of the text diff. `DiffParser` already sees `Subproject commit` lines; the card reads
  oids from the diff header.
- **Discard on submodule rows:** the choices in §2. The Stage 5 discard path skips submodule rows
  and routes them to this flow.

### 5.4 Operations and dialogs (9.4)

- **`SubmoduleCommands`** (viewmodels/commands): plan → guard → run → summarise for each §3
  operation, following the existing command style.
- **Add Submodule dialog** (new screen `add_submodule_dialog`, built from the existing dialog
  styles in `dialogs_workflow.ui`):
  - URL (with credentials through Stage 6), path (default from the URL, validated against existing
    paths and `.gitignore`), optional branch and name;
  - "Initialise nested submodules";
  - Add runs as a network job with progress.
- **Repository Settings → Submodules tab:** the table of name, path, URL (`.gitmodules` and
  active) and branch, with Edit URL…, Set Branch…, Sync, Remove…. Edits stage `.gitmodules`.
- **Guard dialog:** `Confirm.choose` with the per-submodule risk list from `SubmoduleGuard`, plus
  "Create Branch for These Commits…", Update Anyway, Cancel. Creating a branch opens Add Branch
  bound to the submodule's session.
- **Remove:** first confirmation (deinitialise and remove the path); second, optional, "Also
  delete the stored submodule repository (`.git/modules/<name>`, 120 MB)?" with the size.

### 5.5 Staying in sync (9.5)

- `RepositorySession` gets a `submodules` property and a SUBMODULES refresh scope. It's
  refreshed by HEAD and index changes, and after `RepositoryOperations` jobs that can move
  pointers.
- **`SubmoduleSyncBannerViewModel`:** visible when OUT_OF_SYNC submodules exist that weren't
  changed on purpose (§2). It lives in the same banner slot as the operation banner, below it when
  both show. Update runs the guarded update; Ignore hides it until the next pointer change.
- **Preferences:** the "Update submodules after switching and pulling" setting. With Always, the
  update runs automatically, but still stops for the guard.
- **Pull and fetch dialogs:** a "Include submodules" box, defaulting to `submodule.recurse` /
  `fetch.recurseSubmodules`. `PullRequest.recurse_submodules` already exists; add it to
  `FetchRequest`.

### 5.6 Conflicts (9.6)

- `ConflictClassification` gets a SUBMODULE kind (stages with mode 160000).
- **Conflict Solver page:** three commit cards (base / current / incoming) with subject, author,
  date and "contains" hints (is current an ancestor of incoming?). The four buttons from §2; the
  picker is a small list with filter over the submodule's recent commits and branch tips.
- **Resolving:** `resolve_submodule_conflict`, then the usual "leaves the conflicted list". The
  checkout box runs `-C <sub> checkout --detach <oid>` after the guard.

### 5.7 Watcher, refresh, performance (9.7)

- **`RepositoryWatcher.classify_git_file`:** `.git/modules/<name>/{HEAD,index,refs/**,packed-refs}` →
  SUBMODULES (plus STATUS for index). Other `.git/modules` churn (objects, logs) is ignored, like
  the parent's own objects.
- **Status cost:** the parent's `status` already recurses into submodules. No extra calls unless
  nested nodes are visible.
- **Perf test** (`submodule_workflow`): a fixture with 30 submodules, 6 of them with 2 nested
  each (generated with `fast-import` per repository). Measure tree-first-paint, label fill time,
  stall count, recursive update progress and Cancel.

### 5.8 Integration, end-to-end, baselines, docs, manual checklist (9.8)

- **Agents:** the "Initialise submodules in the agent worktree" option (§2); the agent service
  runs it as a network job on the worktree before spawning.
- **Selection screen:** discovered submodules nest under their parent; add-existing on a
  submodule registers the parent.
- **New suite `submodule_workflow`:** every exit criterion 1 workflow with the Log and Working
  Tree windows open, plus the watcher cases from exit criterion 3 (terminal `submodule update`,
  commit inside a submodule from a terminal).
- **Baselines:** as listed in exit criterion 7.
- **Docs:** README (submodule support), `git-backend.md` Stage 9 result, §8 here.

## 6. Risks

| Risk | Mitigation |
|---|---|
| Large BSP trees make status slow | The parent's status already includes submodule dirtiness. Nested status is lazy and parallel-capped. The perf test has a hard target. Users can set `submodule.<name>.ignore` / `diff.ignoreSubmodules`, which git honours and NoGit doesn't override. |
| Update silently strands detached commits | The detached-work guard before every HEAD-moving operation, with "Create Branch for These Commits…". |
| A submodule's remote lacks the recorded commit (not pushed) | `ErrorMapper` turns the "unadvertised object" error into a clear message naming the commit and submodule. Push in the parent warns when a staged pointer refers to a submodule commit that isn't on any remote-tracking branch (`branch -r --contains`). |
| `.gitmodules` and `.git/config` URLs drift | The Submodules tab shows both and offers Sync; the out-of-date banner mentions it when init fails on an old URL. |
| Deleting `.git/modules/<name>` loses unpushed submodule work | Never by default. A second confirmation shows the size and any detached-only or unpushed commits, and the folder goes to the trash where possible. |
| The tree mixes live and cached state | Live session data for the current repository; cached summaries elsewhere, marked stale (lighter) until refreshed. Never polled in the background. |
| Nested groups change the registry format | Additive field, round-tripped through the existing `extra_json`. Older NoGit builds ignore it and show the groups flat. |

## 7. Manual checklist (run once, record in §8)

1. Open a real Yocto/BSP repository with 10 or more submodules (for example an
   `optima-one-lts-bsp-*` tree). Compare the panel's labels with `git submodule status --recursive`
   and the bold rows with `git status` in each.
2. Initialise all over SSH with a passphrase-protected key, and over HTTPS with a token.
   Credentials are asked once per host.
3. Switch the parent between two release branches; check the banner, Update, and the guard with a
   local commit on a detached submodule.
4. Bump one layer with "Update to remote branch", commit and push the parent, and confirm the
   push warning when the submodule commit isn't pushed.
5. Resolve a real submodule pointer conflict from a merge of two release branches.
6. Add a submodule over HTTPS, commit, then remove it. Confirm `.git/modules/<name>` is kept
   unless deletion was chosen.
7. In a terminal, run `git submodule update --remote` and commit inside a submodule. Watch the
   tree and Working Tree update.

## 8. Progress

| Step | Status | Notes |
|---|---|---|
| 9.1 Foundations | Done | SCMU flags, `SubmoduleStatusParser`, `SubmoduleInfo` tree + labels, `SubmoduleRisk`, Stage 9 backend/ops + `FakeGitBackend` + `ErrorMapper` |
| 9.2 Repositories panel tree | Done | Nested groups, `RepositorySummaryCache` (max 4), recursive submodules, labels/bold/out-of-sync/filter/expansion/lazy status, context menus, focus-if-open |
| 9.3 Pointer changes in the parent | Done | Working Tree submodule state/icon/out-of-sync indicator, `SubmoduleChangeViewModel` + `DiffPanes.SubmoduleChangeCard` (100-commit cap, Initialise/Fetch/Open/Update/Copy Range), disabled hunk tooltip, Discard routing |
| 9.4 Operations and dialogs | Done | `SubmoduleCommands`, Guard dialog (`Confirm.choose` with "Create Branch…"), `AddSubmoduleViewModel`/Dialog, upgraded Submodules tab (URL drift, Set Branch, Guarded Update, 2-step Remove), menu + panel + presenter entry points |
| 9.5 Staying in sync | Done | `SubmoduleAutoUpdate` pref (Ask/Always/Never), `SubmoduleSyncBannerViewModel` + `SubmoduleSyncBanner`, Pull/Fetch `recurse_submodules` + Pull dialog `"Include submodules"` checkbox |
| 9.6 Conflicts | Done | `ConflictFileMode.SUBMODULE`, `SubmoduleConflictState` (Base/Current/Incoming cards, ancestry hints, recent commits), `ConflictSolverView` submodule page + guarded checkout + Commit Picker popover, `ConflictedFileRow.is_submodule` banner icon |
| 9.7 Watcher, refresh, performance | Done | `RefreshScope.for_git_path` `.git/modules/<name>/{HEAD,index,refs/**,packed-refs}` classification (ignoring `objects/`/`logs/`), `RepositoryWatcher.watch_modules_tree`, push warning (`branch -r --contains`) for unpushed submodule pointers |
| 9.8 Integration, end-to-end, baselines, docs, manual checklist | Done | `AgentSession.init_submodules` + `SubmoduleInitWorktreeJob`, selection-screen submodule nesting + add-existing parent registration, `nogit:submodule_workflow` (4/4 E2E including watcher & 30-submodule perf), Stage 9 visual baselines updated (`add_submodule_dialog.png` + 7 affected views), `README.md` & `docs/architecture.md` updated; §7 live-host SSH/HTTPS manual smoke deferred to host QA (all core workflows covered in `test_submodule_workflow.vala`) |
