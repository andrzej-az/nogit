# Branches view reorganization

Status: **implemented** (2026-12-23) on branch `branches-view-reorg`, all steps (1–9). Not committed yet.

Differences from the plan, found while building it:
- The Working Tree window shows the same categories as the other windows, without the HEAD and Recyclable Commits rows (it has no graph to filter).
- The recyclable tips list's view-model data (`ReflogListViewModel.recyclable_tips`, `RecyclableTip`) went with the list. Tests that used it now check recyclable commits in the graph, or time `recyclable_commits` directly.
- On a remote row, the dash goes after the count ("origin (942) -") and the URL stands alone in the next label, so the URL is not caught by the untranslated-string check.

**Decided (2026-12-23):** Q1 keep the filter entry. Q2 save the checkbox state per repository (§3.1a). Q3 hide stash helper commits (§3.2). Q4 show the Worktrees group at the bottom in both windows, without a checkbox (**replaced 2026-12-27** by D5 of the [worktree support plan](../superpowers/plans/2026-12-27-worktree-support-plan.md): worktrees moved out into their own Worktrees panel). Q5 remove the recyclable tips list (§4a). Standard History gets the Branches panel and loses the duplicated sidebar sections (§4a).

## 1. Goal

The Branches panel becomes a fixed list of **categories**. Each category is a top-level row with a "show in graph" checkbox:

```
☑ HEAD (1fcc5ccc)
☑ ▸ Local Branches (87)
☑ ▸ origin (942) - git@github.com:org/repo.git
☐ ▸ Tags (3436)
☐ ▸ Stashes (24)
☐   Recyclable Commits
    ▸ Worktrees (3)            ← no checkbox; only when there is more than one worktree
```

- **HEAD** shows the short id (8 hex chars). It has no children. The checkbox sets whether HEAD is a starting point of the graph walk.
- **Local Branches**: the tree we have today, with `bugfix/` folders, lane swatches and per-branch checkboxes, moved one level down. Its checkbox is tri-state over every local branch.
- **One row per remote**: `name (count)`, then ` - url` in muted text (from `remote.<name>.url`), cut off with an ellipsis when too long. Inside it, the folder tree we have today (with `origin/` removed from names). **New:** remote branches get their own checkboxes.
- **Tags**: tri-state checkbox, and a checkbox on each tag. When `nogit.tagGroup.enabled` is set, the tags are shown in Release / Milestone / other folders.
- **Stashes**: rows read `stash@{n}: message`, each with its own checkbox.
- **Recyclable Commits**: a toggle with no children and no count. It is the same state as `view.show_recyclable` (Ctrl+R).
- **Worktrees**: at the end, with no checkbox, in **both** windows. The Log window did not show them before.
- Counts show matches while the filter has text. They show the full total otherwise.
- Default expansion: only Local Branches is open. The others start closed. The tree remembers what the user opens and closes, as it does today.

**Default visibility (behaviour change):** HEAD, local branches and remotes are on. Tags, stashes and recyclable commits are off. Today the graph walks `--branches --remotes --tags HEAD`, so tags are on. Turning them off by default makes the walk much cheaper in repos with thousands of tags. Tag pills still show on commits that some other visible tip reaches.

**Same design in every window type** (as Phase 2 §3a decided). The Log window shows the checkboxes. The Working Tree window, which has no graph, shows the same categories **without** checkboxes and without the HEAD and Recyclable rows. The two binding paths `bind_local_branches(…, true)` and `bind_branches_with_groups` become one for the Branches panel.

**Standard window (History mode)** also gets the Branches panel, with checkboxes, because it has a graph. The parts of the History sidebar that the Branches panel now covers are removed (§4a).

Out of scope: the scoped log view keeps its local-only tree (`bind_local_branches(…, true)`).

## 2. What the code does today

| Piece | File | Notes |
|---|---|---|
| Panel binder | `src/ui/panels/branches_panel.vala` | Picks `bind_local_branches` (checkboxes, locals only) or `bind_branches_with_groups` (no checkboxes, plus groups) from `PanelRef.graph_visibility_checkboxes`. |
| Profiles | `src/ui/docking.vala:1603,1657` | The Log window uses `PanelRef.branches(true)`; the Working Tree window uses `(false)`. |
| Tree model | `branches_panel_vm.vala`, `BranchTreeViewModel.rebuild` | Local folders sit at the **root**. With `include_groups`, a `BranchGroupRow` from `group_summaries` follows for each remote, then Tags, then Worktrees. |
| Group row | `BranchGroupRow` | Has a label string with the count already in it, `remote_name` (`null` = tags, `"__worktrees__"` = worktrees) and `key` (`group:<remote>`). Has no visibility state. |
| Visibility | `BranchesPanelViewModel.hidden_in_graph` | Holds local branch full names only, in memory. Changes fire `graph_visibility_changed`. |
| Graph link | `main_window_models.vala:152` `link_branch_visibility` | Calls `graph.set_hidden_branches(set)`. |
| Walk | `graph_panel_vm.vala:1262` `build_revisions` | Empty `revisions` means `--branches --remotes --tags HEAD` (`cli_backend.vala`). Once anything is hidden, it lists every local, remote and tag ref by name. |
| Row widgets | `panel_rows.vala` `BranchRowSlot` | `bind_folder`, `bind_group` (muted label, no checkbox, no badge), `bind_branch` and `bind_worktree`. The checkbox exists only on local branch and folder rows. |
| Recyclable | `GraphPanelViewModel.show_recyclable` + `history_actions.vala:401` | A stateful `view.show_recyclable` action. |
| Other caller | `agent_pane_binder.vala:1094` | Calls `set_hidden_branches`. |

## 3. Design

### 3.1 Visibility model: `GraphRefFilter`

A new file, `src/viewmodels/panels/graph_ref_filter.vala`. It replaces the `hidden_in_graph` set with something that knows about categories:

```vala
public enum RefCategory { HEAD, LOCAL, REMOTE, TAG, STASH }

public class GraphRefFilter : GLib.Object {
    public bool head_visible { get; set; default = true; }
    public bool recyclable_visible { get; set; default = false; }
    // Each category has a default plus exceptions, so 3436 tags need no state of their own.
    bool category_default (RefCategory c, string? remote = null);
    Gee.HashSet<string> exceptions;            // full ref names (or "stash@{n}" oids) that differ from their default
    public bool is_visible (Ref r);
    public void set_visible (Gee.Collection<Ref> refs, bool visible);  // batched; fires changed() once
    public void set_category (RefCategory c, string? remote, bool visible); // sets the default and clears that category's exceptions
    public signal void changed ();
}
```

- `BranchesPanelViewModel` owns it (`public GraphRefFilter graph_filter`). `BranchRow.visible_in_graph` reads from it and writes to it. `StashRow` gains `visible_in_graph`.
- Tri-state at the category level: **all** means the default is on with no exceptions, **none** means the default is off with no exceptions, and anything else is **mixed**. This is O(1), so we never walk 3436 rows to work out the checkbox.
- It is saved per repository (Q2, §3.1a).

### 3.1a Saving the checkbox state

- **Where:** one JSON file per repository in the app's config dir (`RepositoryRegistry.resolve_config_dir`, which respects `NOGIT_CONFIG_DIR`), at `graph-filters/<sha1 of the canonical repo path>.json`. It does **not** go in the repo's git config, for three reasons:
  - the exception list can hold thousands of names;
  - writing git config fires `on_config_changed`, which rebuilds the panel;
  - it would clutter `.git/config` with view state.
- **Contents:**
  ```json
  { "version": 1, "path": "/canonical/repo",
    "head": true, "recyclable": false,
    "defaults": { "local": true, "tags": false, "stashes": false, "remotes": { "origin": true } },
    "exceptions": ["refs/heads/old-feature", "refs/tags/v2.0", "stash:<commit oid>"] }
  ```
- **Stash entries are saved by commit id**, not by `stash@{n}`. Pushing a new stash renumbers every entry, while the commit id stays the same.
- **Load:**
  - Load when the session opens, before the graph's first walk, so the graph is not drawn twice.
  - Drop exceptions whose ref or stash no longer exists. This happens on load and whenever refs or stashes change, so the file does not keep growing.
  - A remote with no entry in `defaults` gets the default for remotes, which is on.
- **Save:** debounced by 500 ms, like `RepositoryRegistry`. Write to a temporary file and then rename it over the real one, so a crash cannot leave a half-written file.
- A missing or unreadable file means the defaults from §1. It is not an error.
- **Class:** `GraphFilterStore` in `src/services/settings/graph_filter_store.vala`, with `load(path) → GraphRefFilter` and `save(path, filter)`. The services layer owns the I/O; the view model only gets the filter.

### 3.2 Graph walk

`GraphPanelViewModel.set_hidden_branches(Set)` becomes `set_ref_filter(GraphRefFilter)`. `build_revisions` works out the walk per category:

| Category state | Walk arguments |
|---|---|
| Locals: all on | `--branches` |
| Remote `origin`: all on | `--remotes=origin` |
| Tags: all on | `--tags` |
| HEAD on | `HEAD` (as today: only after it resolves) |
| Mixed, or off with some exceptions on | Full names of the visible refs, sent over stdin (the existing `extra_revisions` path, so argv cannot hit E2BIG) |
| Stashes | Commit ids of the visible stash entries |

`LogQuery` gains `bool all_branches, all_tags, head` and `Gee.List<string> all_remotes`. `cli_backend.vala` turns these into the flags above, in place of the hard-coded `--branches --remotes --tags`. The query with nothing hidden then becomes `--branches --remotes HEAD`, without tags.

`is_head_branch_hidden` becomes: HEAD is off **and** the HEAD branch is not visible. If every category is off, the graph is empty and shows "Nothing selected to show in the graph".

**Stash commits:** a stash commit has 2–3 parents (its base, the "index on …" commit and, if present, the untracked-files commit). Walking it pulls those helper commits into the graph. **Decided (Q3): hide them.** Collect `stash^2` and `stash^3` when the stashes are parsed, then leave those commits out of the rows. The graph layout must then join the stash commit straight to its base (`stash^1`), so that no lane ends at a hidden row. The simplest way is to drop the helper parents from the stash commit's parent list in `raw_commit_records`, before `layout.process_raw`.

**Recyclable:** bind `graph_filter.recyclable_visible` to `GraphPanelViewModel.show_recyclable` in both directions. The binding goes in `link_branch_visibility` (rename it to `link_graph_filter`). The Ctrl+R action and the checkbox then always agree.

### 3.3 Tree model

`BranchGroupRow` becomes the category row:

```vala
public enum BranchGroupKind { HEAD, LOCAL, REMOTE, TAGS, STASHES, RECYCLABLE, WORKTREES }
public class BranchGroupRow : GLib.Object {
    public BranchGroupKind kind;
    public string label;          // "Local Branches", "origin", "Tags" (no count)
    public int count;             // shown as a badge-style "(87)"
    public string? subtitle;      // remote URL, or the HEAD short id
    public string? remote_name;
    public GLib.ListModel? children;  // null for HEAD and RECYCLABLE
    public bool all_visible; public bool mixed_visible;  // tri-state, from GraphRefFilter
    public string key;            // "group:__head__", "group:__local__", "group:origin", "group:__tags__", "group:__stashes__", …
}
```

`BranchTreeViewModel`:
- Replace the `include_groups` flag with `with_graph_rows` (HEAD and Recyclable rows on or off). Every tree now puts its categories at the root.
- `rebuild()` builds the roots in this order: HEAD, Local (with `build_tree(locals, "local:", …)` as children), one row per remote from `group_summaries`, Tags (flat, or `TagGroupRow` folders when tag grouping is on), Stashes, Recyclable, Worktrees.
- **Filter:** HEAD and Recyclable rows stay. Category rows with no matches are hidden, as `group_for` does today. While filtering, Local is expanded along with the rest.
- On first use, add `group:__local__` to `expanded_keys`, so Local starts open.
- `refresh_visibility()` sets the category tri-state from the filter. It also refreshes folders nested **inside** groups, so a remote's `bugfix/` folder gets the right tri-state.
- `set_folder_visible_in_graph` handles folders of remote branches too. Add `set_group_visible_in_graph(BranchGroupRow, bool)`, which calls `filter.set_category`.

`BranchesPanelViewModel`:
- Read remote URLs from `session.config` (`remote.<name>.url`, the same lookup `remote_commands.vala:129` uses). Rebuild the summaries when `on_config_changed` fires.
- Add a `Stashes` summary built from `stashes`, and update it in `on_stashes_changed`.
- Keep the HEAD short id up to date in `on_head_changed`.

### 3.4 Row widgets (`panel_rows.vala`)

`BranchRowSlot`:
- `bind_group`: drop the muted style and show the label in **bold**, as in the screenshot. Show `(count)` in normal weight next to it, then ` - subtitle` in `sg-muted`, cut off with an ellipsis. Bind `chk.active`/`inconsistent` to `all_visible`/`mixed_visible` when the slot has a checkbox. Handle a toggle with `tree.set_group_visible_in_graph`, or with `filter.head_visible` / `recyclable_visible` for those two rows.
- `bind_branch`: show the checkbox on remote and tag rows too. Show the lane swatch only on local rows.
- New `bind_stash(StashRow)`: the label is `stash@{n}`, plus the message in `sg-muted`, with its checkbox.
- Rows with nothing to expand (HEAD and Recyclable) get `exp.set_hide_expander(true)` with `indent_for_icon(true)`, so their checkboxes line up with the category rows.
- `bind_branch_tree(list, vm, with_checkboxes, filter_entry)`: one signature. Delete `bind_branches_with_groups`. Keep `bind_local_branches` for the History sidebar and the scoped log, which still want a tree of local branches only. Pass it a "locals only" mode on `BranchTreeViewModel`.

`branches_panel.vala` becomes a single call: `PanelRows.bind_branch_tree(list, vm, pref.graph_visibility_checkboxes, filter)`.

CSS in `styles/`: add `.sg-branch-group` (bold) and `.sg-branch-group-subtitle` (muted, smaller).

### 3.5 Interactions (`wire_branch_interactions`, `branch_actions.vala`, `tag_stash_actions.vala`)

- **Category rows**, context menu:
  - Local: New Branch…
  - Remote: Fetch, Edit Remote…, Remove Remote…
  - Tags: Add Tag…
  - Stashes: Stash…
  - HEAD: Copy Commit ID
  - Each item reuses the action that already exists.
- **Stash rows:** Apply, Pop and Drop, reusing the `tag_stash_actions.vala` handlers that `bind_stashes` uses today. Double-click selects the stash commit in the graph.
- **Tag and remote branch rows:** the menus they have today, unchanged.
- **Space on a selected row** turns its checkbox on or off (keyboard parity).
- **"Show only this"** (new, small) on any branch, tag or stash: every other ref goes off and this one stays on.

### 3.6 Other callers

- `agent_pane_binder.vala:1094`: build a `GraphRefFilter` with every local branch off except the agent's branch, instead of passing a hidden set.
- `main_window_view.vala:974` and `main_window_models.vala:162`: switch to `set_ref_filter`.

## 4. Steps

Each step builds, passes `meson test` and can be committed on its own.

1. **`GraphRefFilter` + walk.** Add the filter and the `LogQuery` category flags, and map them in `cli_backend.vala`. Move `hidden_in_graph` onto the filter, keeping the defaults as they are today (tags **on**) so nothing visible changes yet. Port `set_hidden_branches` and the agent binder. Tests: build the walk for each category state, in a new test or in `tests/test_vm_history.vala`.
2. **Category tree model.** Add `BranchGroupKind`, count, subtitle and key to the group row. Change `BranchTreeViewModel.rebuild` to put categories at the root. Add the stashes, HEAD and recyclable summaries, and the remote URLs. Tests in `tests/test_vm_refs_and_remotes.vala`: root order, counts, the filter hiding empty categories, expansion keys kept across rebuilds, and tri-state with exceptions.
3. **Row widgets + single binder.** Make the `BranchRowSlot` changes, add the CSS and merge the binders. Update `branches_panel.vala`. Re-baseline `tests/baseline/log_window.png` and `working_tree_window.png` in a dedicated commit.
4. **Stashes and recyclable in the graph.** Walk stash ids and filter out stash helper commits. Bind recyclable in both directions to `view.show_recyclable`.
4a. **Save the checkbox state.** Add `GraphFilterStore` (§3.1a): load it before the first walk, save it debounced, and prune stale exceptions. Tests: round trip, stale ref pruned, stash survives renumbering, corrupt file falls back to the defaults.
5. **Default visibility switch.** Turn tags and stashes off by default. Check `tests/test_perf_budgets.vala` (it should get faster) and update any test that expects tag-only commits in the default graph.
6. **Interactions.** Add the category and stash context menus, Space to toggle and "Show only this".
7. **Strings + docs.** Update `po/POTFILES` for any new files and add the new translatable strings ("Local Branches", "Stashes", "Recyclable Commits", "Nothing selected to show in the graph"). Update the user docs if they describe the Branches panel.

## 4a. Standard window: Branches panel in, duplicates out of the History sidebar

Decided 2026-12-23: the Standard window's History mode gets the Branches panel, and the History sidebar keeps only what the Branches panel does not cover.

### 4a.1 What is duplicated today

The History sidebar (`ui/panels/history_sidebar.ui`, `history_sidebar_panel.vala`) has six expanders:

| Sidebar section | Covered by the new Branches panel? | Decision |
|---|---|---|
| My History (local branch tree, `bind_local_branches(…, false)`) | Yes: **Local Branches** | Remove |
| All Branches + Tags (flat list with commit-id pills, `bind_all_refs`) | Yes: **Local Branches**, the **remote** groups and **Tags**, plus filtering and the tag-grouping folders | Remove |
| Stashes (`bind_stashes`) | Yes: **Stashes**, with the same Apply / Pop / Drop menu (§3.5) | Remove |
| Recyclable Commits (tip list, `bind_recyclable_tips`) | Mostly: the **Recyclable Commits** toggle shows them in the graph. The graph's commit menu already offers Restore as Branch…, Check Out Detached and Add Tag… for recyclable commits (`commit_menu.vala:179`). | Remove (Q5) |
| Reflog (+ "Show all…") | No | **Keep** |
| Agents (session shortcuts that open the Agents mode) | No | **Keep** |

After this change the sidebar holds only Reflog and Agents. The panel keeps its id `sidebar` and its title "History", so saved layouts still find it.

### 4a.2 Profile change (`docking.vala`, `STANDARD_HISTORY_PROFILE`)

- **Panel order:** `{ "branches", "sidebar", "graph", "commit", "files", "changes" }`.
- **Title and side:** title `_("Branches")`, on the `DropZone.LEFT` side.
- **Panel kind:** `PanelRef.branches (true)`, with checkboxes.
- **Default layout** (`default_standard_history_layout_root`): split the left column vertically, Branches on top at about 0.65 and the History sidebar below:
  ```
  SplitNode(V, 0.65, TabGroup{branches}, TabGroup{sidebar})
  ```
  This replaces the single `TabGroup{sidebar}` that sits 0.15 from the left edge today.
- **Context:** `main_window_models.vala` (`case "std_history"`) already puts `branches_vm` and `graph_vm` in the context. `link_branch_visibility` (renamed `link_graph_filter` in §3.2) is wired once for the shared view models, so the checkboxes drive the Standard graph with no further work. Check this with a test.

### 4a.3 Saved layouts

`Docking.layout_from_json` puts any profile panel missing from a saved file into `hidden` (`docking.vala:2279`). Users who already have a `standard_history_layout.json` would therefore never see the new panel.

- Add `DockProfile.new_panel_placements`, a map from a new panel id to an anchor id, an orientation, a ratio and before/after. For Standard History it is `branches → (anchor "sidebar", VERTICAL, 0.65, before)`.
- In `layout_from_json`, a panel that is in neither the saved `root` nor `hidden_ids` gets the treatment below; it does not go straight to `hidden`:
  - If the anchor is in the tree, replace the anchor's `TabGroupNode` with the split.
  - If the anchor is missing, add the new panel as a tab in the first group on its `side`.
  - Only if neither works does it fall back to `hidden`.
- No layout version bump: the format stays the same, and old files gain the panel the first time they load.
- Tests (in the docking tests): an old JSON without `branches` loads with Branches above the sidebar. A saved layout where the user hid Branches stays hidden. A layout where the user moved the sidebar into a tab group puts Branches in that group.

### 4a.4 Code removed

- **`history_sidebar.ui`:** the `my_history`, `all_refs`, `stashes` and `recyclable` expanders and their lists.
- **`history_sidebar_panel.vala`:** the `bind_local_branches`, `bind_all_refs`, `bind_stashes` and `bind_recyclable_tips` calls. The panel then needs only `reflog_vm` and `agents_tab_vm`.
- **`panel_rows.vala`:** `bind_all_refs`, `RefRowSlot`, `bind_stashes` and `bind_recyclable_tips` with `RecyclableRowSlot`, if nothing else uses them. Keep `append_safe_commit_menu` if the Reflog list uses it.
- **`branches_panel_vm.vala`:** `grouped_tag_rows` and the flat `tags` / `remote_branches` stores, if only `bind_all_refs` reads them. The tree's Tags group uses `tag_groups` (§1).
- **`ReflogListViewModel`:** remove `recyclable_tips`, `recyclable_total`, `compute_tips` and the tips pass in `reload` (Q5). Check first that nothing else reads them, such as the reset confirmation text in `history_commands.vala:308`. This saves a `recyclable_commits` call every time HEAD or refs change.
- **Tests:**
  - `tests/test_windows_main.vala:1070–1080` (expected widgets): drop the removed ids and add `std_history_branches_list` and `std_history_branches_filter`.
  - `tests/test_windows_main.vala:1768–1769` (list counts): check the counts in the Branches tree instead.
  - `tests/test_windows_dialogs.vala:1367` (all-refs expander) and `:1837` (stashes expander): move these to the Branches panel's Tags and Stashes groups.
- **Visual baseline:** re-baseline `tests/baseline/standard_history.png` in a dedicated commit.

### 4a.5 Steps (after step 3, which builds the single Branches binder)

8. **Branches panel in Standard History.** Update the profile, the default layout and the `new_panel_placements` migration, with its tests. Both the sidebar and the Branches panel are visible at this point.
9. **Trim the History sidebar.** Remove the four duplicated sections and their dead code, update the tests and re-baseline `standard_history.png`.

## 5. Risks

- **Big repos:** 942 remote branches and 3436 tags. A tri-state check must never loop over every row; the default plus exceptions design keeps it O(1). Building a Tags group with 3436 children happens only when the group is expanded or the filter changes, because `Gtk.TreeListModel` creates children lazily. Leave `build_tree` for tags until the group is expanded (`passthrough` child model).
- **Mixed walk with thousands of names** goes over stdin. The path already exists for recyclable commits; check that it also accepts ref names, not only commit ids.
- **Tags off by default:** commits that only a tag reaches drop out of the graph. Users of release-only tags may be surprised. The Tags row is visible with its count, so the fix is easy to find.
- **Expansion keys change** (`local:` folders now sit under `group:__local__`). The saved expansion state is in memory only, so there is nothing to migrate.
- **Saved state hides commits without warning:** a branch hidden last week is still hidden today. The category tri-state shows "mixed" whenever exceptions exist, which keeps this visible.

## 6. Decisions and open questions

- **Q1 – Filter entry: keep** (decided 2026-12-23).
- **Q2 – Save checkbox state per repository: yes** (decided 2026-12-23), in the app's config dir (§3.1a).
- **Q3 – Stash helper commits: hide** (decided 2026-12-23), as described in §3.2.
- **Q4 – Worktrees row: at the bottom in both windows, without a checkbox** (decided 2026-12-23; **replaced 2026-12-27** by D5 of the [worktree support plan](../superpowers/plans/2026-12-27-worktree-support-plan.md): the group left the Branches panel for a Worktrees panel of its own, a tab next to Branches, and branch rows keep a colored marker for branches open in another worktree). Today only the Working Tree window shows it.
  - The Log window gains the group, along with its Open, Reveal, Remove and Prune context menu.
  - Those actions are already installed for every main window (`BranchActions.install` in `main_window_view.vala:604`), so the only work is showing the rows. Step 2's tree change covers that, since every tree now gets the same categories.
  - As today, the group appears only when there is more than one worktree.
- **Q5 – Recyclable Commits list: remove** (decided 2026-12-23). The Recyclable Commits row stays a plain toggle with no children, as in the screenshot. The commits show in the graph when it is on, with Restore as Branch…, Check Out Detached and Add Tag… in their menu.
