# Repository Groups Drag-and-Drop & Move-To Design

**Date:** 2026-12-14
**Status:** Draft (revised after spec review)

## Goal

Allow users to organize repositories and repository groups in the Repositories panel by:
1. Dragging repositories into a group or back outside to Top Level (or into another repository's group).
2. Dragging groups into another group (nesting) or back outside to Top Level, with cycle prevention.
3. Moving either repositories or groups via a right-click `"Move to"` context-menu submenu listing `"Top Level"` (when grouped) and all valid destination groups.

Display ordering remains unchanged (reparenting only: groups appear before repositories at each level in registry order).

Moving the window's own repository when it is not yet in the list (the ad-hoc current row) into a group **registers it** in the list. This is intended: a group membership has to be stored on a registry entry.

### Non-Goals (v1)

- **Drags between windows.** Each window has its own `RepositoriesPanelViewModel` and drag state, so a drag started in window A is rejected by window B's drop targets. Moves made in one window still show up in every window through the shared registry. Use `"Move to"` in the target window instead.
- **Manual ordering** within a level (reorder by drop position).
- Drops from other applications (plain text without the payload prefix is rejected).

---

## Architecture & Layer Boundaries

### 1. Services Layer (`RepositoryRegistry`)

**File:** `src/services/registry/repository_registry.vala`

Add reparenting primitives that preserve existing persistence, debounced saving, and cross-window synchronization:

- `public bool is_self_or_descendant_group (string ancestor_id, string candidate_id)`
  - Returns `true` if `candidate_id == ancestor_id` or if walking `candidate_id`'s `parent_id` chain upward reaches `ancestor_id`.
  - Uses a `Gee.HashSet<string>` visited guard so malformed/cyclic `repositories.json` input cannot loop infinitely.
- `public bool move_repository (string path, string? target_group_id, string? name = null)`
  - Normalizes `target_group_id` (`""` -> `null`).
  - Returns `false` if `target_group_id != null && find_group (target_group_id) == null`.
  - Looks up the entry via `find_by_path (path)`.
    - If unregistered (the current window's repository opened ad hoc):
      - If `target_group_id == null`, returns `false` (already at Top Level).
      - Otherwise calls `add (path, name, target_group_id)` (which appends, schedules save, and emits `entries.items_changed`) and returns `true`.
  - If `entry.group_id == target_group_id`, returns `false` (no-op).
  - Sets `entry.group_id = target_group_id`, emits `entries.items_changed (0, 0, 0)` (matching `rename_group`'s signal pattern so all open windows rebuild their trees), and calls `schedule_save ()`. Returns `true`.
- `public bool move_group (string group_id, string? target_parent_id)`
  - Normalizes `target_parent_id` (`""` -> `null`).
  - Looks up `g = find_group (group_id)`. Returns `false` if `g == null` or `g.parent_id == target_parent_id`.
  - When `target_parent_id != null`: returns `false` if `find_group (target_parent_id) == null` or `is_self_or_descendant_group (group_id, target_parent_id)` (prevents moving a group into itself or its own subgroup).
  - Sets `g.parent_id = target_parent_id`, emits `groups.items_changed (0, 0, 0)`, and calls `schedule_save ()`. Returns `true`.

---

### 2. ViewModel Layer (`RepositoriesPanelViewModel`)

**File:** `src/viewmodels/panels/repositories_panel_vm.vala`

Add a helper class and view-model methods so all move validation, drop-target resolution, expansion updates, and `"Move to"` target formatting live outside GTK widgets:

- `public class MoveTargetGroup : GLib.Object`
  - `public string id { get; construct; }`
  - `public string label { get; construct; }` (hierarchical breadcrumb path such as `"Work"` or `"Work / Frontend"`; plain text, not mnemonic-escaped — the view escapes it)
  - `public int depth { get; construct; }`
- Transient drag state on `RepositoriesPanelViewModel`:
  - `public string? active_drag_node_key { get; set; default = null; }`
    Set when a row drag begins in this window and cleared when the drag ends, cancels, or drops. Lets drop targets and the Top-Level drop strip react during drag hover without `Gtk.DropTarget` preload (same pattern as `DockWorkspace.active_drag_panel_id`). A `null` value means "no drag from this panel": every drop target rejects.
- Methods on `RepositoriesPanelViewModel`:
  - `public RepoTreeRow? active_drag_row ()`
    - Returns `null` when `active_drag_node_key == null`; otherwise `find_row (active_drag_node_key)`. All view code uses this instead of calling `find_row` with a possibly-`null` key (`find_row` takes a non-null `string`; a `null` key into `Gee.HashMap.get` can crash).
  - `public string? parent_group_id_of (RepoTreeRow? row)`
    - `REPOSITORY` -> `row.group_id` (normalized: `""` -> `null`).
    - `GROUP` -> `services.registry.find_group (row.group_id)?.parent_id` (when `row.group_id != null`).
    - `SUBMODULE` / placeholder / `null` -> `null`.
  - `public bool can_move_row (RepoTreeRow? dragged, string? target_group_id)`
    - Rejects `null`, placeholders, and `SUBMODULE` rows.
    - Normalizes `target_group_id` (`""` -> `null`).
    - Rejects no-op moves (`parent_group_id_of (dragged) == target_group_id`).
    - Verifies `target_group_id == null || services.registry.find_group (target_group_id) != null`.
    - For `GROUP`: rejects `target_group_id != null && dragged.group_id != null && services.registry.is_self_or_descendant_group (dragged.group_id, target_group_id)`.
  - `public string? resolve_drop_group_id (RepoTreeRow? target_row, out bool valid)`
    - `target_row == null` (empty list area or Top-Level drop strip) -> `null`, `valid = true`.
    - `target_row.is_placeholder` or `SUBMODULE` -> `null`, `valid = false`.
    - `GROUP` -> `target_row.group_id`, `valid = (target_row.group_id != null)`.
    - `REPOSITORY` -> `target_row.group_id`, `valid = true` (dropping onto a top-level repository moves to Top Level; dropping onto a grouped repository moves into that repository's group).
  - `public bool move_row (RepoTreeRow? dragged, string? target_group_id)`
    - Normalizes `target_group_id` (`""` -> `null`) and checks `can_move_row (dragged, target_group_id)`.
    - When `target_group_id != null`: expands the destination group **and every ancestor group** (walk `parent_id` with a visited guard, as `expand_group_chain` does): for each, `expanded_keys.add ("grp:" + id)` and `grp.expanded = true`. This happens before the registry call so the `rebuild ()` it triggers already shows the moved item, even when the destination is nested inside a collapsed group.
    - Calls `services.registry.move_repository (dragged.path, target_group_id, dragged.name)` for `REPOSITORY` or `services.registry.move_group (dragged.group_id, target_group_id)` for `GROUP`.
    - If the move returns `true` and `target_group_id != null`, emits `expansion_state_changed ()`.
  - `public Gee.ArrayList<MoveTargetGroup> move_targets_for (RepoTreeRow? row)`
    - Returns valid destination groups in depth-first tree order matching `all_roots` (walking `services.registry.groups` parent-child hierarchy with a cycle guard).
    - Labels nested groups as `"Parent / Child"` (`"A / B / C"`).
    - Excludes the item's current parent group (`parent_group_id_of (row)`).
    - When `row.kind == GROUP`, excludes `row.group_id` and all descendants of `row.group_id`.
- Change to `set_row_expanded`: while `active_drag_node_key != null`, an expansion change still updates `row.expanded` and `expanded_keys` (so hover-expanded groups stay open in this window), but does **not** write `grp.expanded`, call `flush_save ()`, or emit `expansion_state_changed ()`. Passing over a group mid-drag is not a deliberate expand and should not be saved. (See 3.E — `Gtk.TreeExpander` expands rows on drag hover.)
- `active_drag_node_key` is a custom property. Its setter snapshots `expanded_keys` when a drag starts and, when the drag ends (set back to `null` by drop, drag end or cancel), restores that snapshot and re-applies it to the rows (`expansion_sync_needed`). Hover-opened groups therefore close again, and the restore itself is not saved. A move that follows a drop expands its own destination chain, and that expansion is saved.

---

### 3. UI Layer (`repositories.ui`, `RepositoriesPanel`, `PanelRows`, CSS)

#### A. Top-Level Drag-Only Drop Strip
**Files:** `ui/panels/repositories.ui`, `src/ui/panels/repositories_panel.vala`

The strip sits **below** the list, not above it, so the top of the list never moves when a drag starts and no row can be covered. While the strip is revealed it only shortens the bottom edge of the list. Rows near the top keep their position, and the user sees the strip while they drag. An overlay was tried first and rejected: its bottom margin squeezed the panel's layout (caught by the visual baseline).

- Inside `@P@_panel_repositories` (`Gtk.Box`), after the `Gtk.ScrolledWindow`, add a `Gtk.Revealer` (`id="@P@_repos_top_drop_revealer"`, `reveal-child="false"`, `transition-type="slide-up"`), a plain box child with no overlay and no margin:
  - Child: `Gtk.Box` (`id="@P@_repos_top_drop"`, CSS class `sg-repo-top-drop`) containing a centered `Gtk.Label` (`"Drop here to move to Top Level"`).
  - The revealer has `can-target="false"` while hidden so it never intercepts clicks; `PanelRows` sets `can-target` together with `reveal-child`.
- `RepositoriesPanel.bind` looks up `@P@_repos_top_drop_revealer` and `@P@_repos_top_drop` and passes them to `PanelRows.bind_repositories` as optional parameters (defaulting to `null` so any caller without the template widgets remains source-compatible).
- `PanelRows.bind_repositories` connects to `vm.notify["active-drag-node-key"]` (using weak refs) so the strip is shown (`reveal-child` and `can-target` both `true`) iff `vm.parent_group_id_of (vm.active_drag_row ()) != null`.

#### B. Drag-and-Drop Controllers in `PanelRows`
**File:** `src/ui/factories/panel_rows.vala`

- Payload constant: `private const string REPO_DND_PREFIX = "nogit-repo-tree:";` with payload `REPO_DND_PREFIX + row.node_key` (`GLib.Value (typeof (string))`).
- **Payload check (shared helper):** a drop is accepted only if the value is a string starting with `REPO_DND_PREFIX` **and** the key after the prefix equals `vm.active_drag_node_key`. This rejects plain text from other apps, dock-tab drags (which also carry `string` values), and drags from other windows (see Non-Goals), and keeps hover and drop on one source of truth.
- **Deferred move:** every `drop` handler validates synchronously, then schedules the move with `GLib.Idle.add` (holding a weak ref to the VM and the resolved `node_key` / `target_gid`) and returns `true`. The move triggers `rebuild ()`, which replaces `root_items` and rebinds row widgets; doing that after the drop signal has finished avoids tearing down the widget that is still dispatching it.
- **Row `DragSource` (attached once per recycled row in `RepoTreeRowSlot` constructor on `slot.box`):**
  - `actions = Gdk.DragAction.MOVE`.
  - `prepare`: returns `null` unless `bound_row != null && !bound_row.is_placeholder && bound_row.kind != RepoTreeRowKind.SUBMODULE`. Otherwise returns `Gdk.ContentProvider.for_value` containing `REPO_DND_PREFIX + bound_row.node_key`.
  - `drag_begin`: sets `vm.active_drag_node_key = bound_row.node_key` and sets drag icon via `new Gtk.WidgetPaintable (slot.box)`.
  - `drag_end` and `drag_cancel`: clears `vm.active_drag_node_key = null` (returns `false` in `drag_cancel`). These do not read `bound_row`, which may have been rebound mid-drag by a rebuild.
- **Row `DropTarget` (attached once per recycled row in `factory.setup` on `Gtk.TreeExpander`):**
  - `new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE)`.
  - `enter` / `motion`: `dragged = vm.active_drag_row ()`; if `null`, removes `.sg-repo-drop-target` and returns `0`. Otherwise `target = slot.bound_row`; calls `vm.resolve_drop_group_id (target, out valid)` and `vm.can_move_row (dragged, target_gid)`. If valid, adds `.sg-repo-drop-target` on `exp` and returns `Gdk.DragAction.MOVE`; otherwise removes `.sg-repo-drop-target` and returns `0`.
  - `leave`: removes `.sg-repo-drop-target` from `exp`.
  - `drop`: removes `.sg-repo-drop-target` from `exp`; runs the payload check; resolves `dragged` and `target_gid` and re-checks `can_move_row`; clears `vm.active_drag_node_key = null`; schedules the deferred `vm.move_row (dragged, target_gid)`; returns `true` (or `false` if any check failed).
  - `slot.unbind ()` also clears `.sg-repo-drop-target` on `exp` so recycled rows never carry stale hover styling.
- **Empty-list fallback `DropTarget` (on `list` `Gtk.ListView`):**
  - `enter` / `motion`: only active when `vm.active_drag_row () != null`, `ContextMenu.listview_position_at (list, x, y) == Gtk.INVALID_LIST_POSITION`, and `vm.can_move_row (dragged, null)`. (A row target that returns `0` lets the event reach this ancestor; the position check ensures drags over an invalid row target — such as a submodule or descendant group — do not trigger the empty-space Top-Level drop.) Adds/removes `.sg-repo-empty-drop-target` on `list`.
  - `leave`: removes `.sg-repo-empty-drop-target`.
  - `drop`: verifies empty position + payload check, clears `active_drag_node_key`, and schedules the deferred `vm.move_row (dragged, null)`.
- **Top-Level drop strip `DropTarget` (on `top_drop`):**
  - `enter` / `motion`: `dragged = vm.active_drag_row ()`; checks `dragged != null && vm.can_move_row (dragged, null)`; toggles `.sg-repo-drop-target` on `top_drop`.
  - `leave`: removes `.sg-repo-drop-target`.
  - `drop`: runs the payload check, clears `active_drag_node_key`, and schedules the deferred `vm.move_row (dragged, null)`.

#### C. Right-Click `"Move to"` Menu & Action
**File:** `src/ui/factories/panel_rows.vala`

- Register action `repopanel.move_to` in `install_repo_panel_actions` with parameter type `new GLib.VariantType ("(ss)")` (`(node_key, target_group_id)`). Using a two-string tuple avoids delimiter collisions on filesystem paths.
  - On activate: extracts `node_key` and `target_gid`, normalizes `""` -> `null`, and calls `vm.move_row (vm.find_row (node_key), target_gid)`.
- In `attach_repo_panel_context_menu`, add a helper `append_move_to_submenu (GLib.Menu sec, RepositoriesPanelViewModel vm, RepoTreeRow row)`:
  - Creates `var move_sub = new GLib.Menu ()`.
  - If `vm.parent_group_id_of (row) != null`, appends `Top Level` targeting `(row.node_key, "")`.
  - Appends each `MoveTargetGroup` from `vm.move_targets_for (row)` targeting `(row.node_key, target.id)`. The label is passed through a `menu_label_escape` helper that replaces `_` with `__`: GTK popover menus treat `_` as a mnemonic marker, so a group named `client_x` would otherwise lose its underscore. (This is the first menu in the panel whose labels come from user data.)
  - If `move_sub.get_n_items () > 0`, calls `sec.append_submenu (_("Move to"), move_sub)`.
- Placement:
  - `GROUP`: in `sec1`, immediately after `"Rename Group…"`.
  - `REPOSITORY`: in `sec1`, immediately after `"New Group…"`.
  - `SUBMODULE`: not shown.

#### D. Styling
**File:** `styles/nogit-dark.css`

- `.sg-repo-drop-target`: accent highlight (`background-color: rgba(43, 114, 214, 0.22); outline: 1px solid @sg_accent_border; border-radius: 3px;`).
- `.sg-repo-empty-drop-target`: subtle inset border on the list view when dragging over empty space below items.
- `.sg-repo-top-drop`: compact margin/padding (`margin: 2px 6px 4px 6px; padding: 6px 8px;`), opaque background (it overlays rows), dashed border using `@sg_border_control`, rounded corners, and muted label that highlights when `.sg-repo-drop-target` is active.

#### E. Hover-to-Expand

`Gtk.TreeExpander` is expected to expand a collapsed row after a short hover during a drag (verify on GTK 4.12, the minimum version). This is kept as spring-loading, so users can reach nested groups inside collapsed parents. Because of the `set_row_expanded` change in section 2, these expansions are not saved to the registry, and the drag-start snapshot restore in section 2 closes them when the drag ends. If GTK 4.12 turns out not to do this, hover-to-expand is out of scope for v1; `"Move to"` covers nested destinations.

---

## Testing Strategy

1. **Registry Unit Tests (`tests/test_registry.vala`):**
   - `move_repository`: move into group, move between groups, move to Top Level (`null`/`""`), move unregistered repo into group (auto-registers), no-op returns `false`, nonexistent target group returns `false`, persists across JSON save/reload.
   - `move_group`: nest group under another group, move nested group to Top Level, reject self-move, reject descendant-cycle move, no-op returns `false`, persists across JSON save/reload.
   - `is_self_or_descendant_group`: terminates on a cyclic `parent_id` chain loaded from JSON.
2. **ViewModel Unit Tests (`tests/test_vm_refs_and_remotes.vala`):**
   - `can_move_row` & `resolve_drop_group_id` for `GROUP`, grouped `REPOSITORY`, top-level `REPOSITORY`, `null` (empty area), `SUBMODULE`, and placeholders; cycle rejection.
   - `active_drag_row ()` returns `null` when `active_drag_node_key` is `null`, and `can_move_row (null, …)` is `false`.
   - `move_row` auto-expands collapsed destination groups, **including a destination nested inside a collapsed parent** (the moved row is reachable from `root_items` through expanded rows), preserves active `filter_text`, and moves unregistered current repo.
   - Two `RepositoriesPanelViewModel`s sharing one registry: a move in one rebuilds the other's tree.
   - `set_row_expanded` during an active drag updates `expanded_keys` but leaves `grp.expanded` unchanged and does not emit `expansion_state_changed`.
   - `move_targets_for` returns depth-first hierarchical `"Parent / Child"` labels and excludes self, descendants, and current parent group.
3. **UI / Integration Tests (`tests/test_repository_switching.vala`, `tests/test_windows_main.vala`):**
   - Verify `repositories.ui` builds `@P@_repos_top_drop_revealer` and `@P@_repos_top_drop` inside the list overlay.
   - On a live main window `RepositoriesPanel`, activate `repopanel.move_to` on both a repository and a group (into a group and back to Top Level) and verify `Gtk.TreeListModel` reflects the new hierarchy.
   - Verify `top_drop_revealer.reveal_child` (and `can_target`) turns `true` only when `vm.active_drag_node_key` references a row inside a group, and `false` for top-level rows or `null`.
   - Verify context menu construction populates the `"Move to"` submenu with expected items for grouped/ungrouped repositories and groups, and that a group named with `_` produces a `__`-escaped label.
