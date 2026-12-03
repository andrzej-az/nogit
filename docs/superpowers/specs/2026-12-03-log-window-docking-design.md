# SmartGit GTK 4 `LogWindow` Dockable & Tab-Stackable Panels — Design Specification

**Date:** 2026-12-03
**Target Workspace:** `/home/az/Projects/az/smartgit`
**Status:** Draft for review

---

## 1. Goal & Scope

Transform `LogWindow` (`ui/main_log_window.ui` + `_configure_log_window` in `src/smartgit_ui/window_loader.py`) so all 7 workspace panels behave as equal, rearrangeable, dockable, and tab-stackable panes inside the main window:

1. `repositories` (**Repositories**)
2. `branches` (**Branches**)
3. `graph` (**Graph**)
4. `commit` (**Commit**)
5. `files` (**Files**)
6. `comments` (**Comments**)
7. `changes` (**Changes**)

Users can:
- Drag any panel by its tab onto another panel's **center / tab strip** to stack them as tabs (just like `Files | Comments` today).
- Drag any panel onto a pane's **Left / Right / Top / Bottom** edge zones to split that pane horizontally or vertically, separating stacked tabs or moving panes anywhere in `LogWindow`.
- Resize any split divider via `Gtk.Paned`.
- Close/hide individual panels via tab close (`×`) or the **View → Panels** menu, restore them later, or invoke **View → Reset Layout**.
- Persist the layout tree, split ratios, active tab selections, and hidden panels across application restarts.

Out of scope: other windows (`StandardWindow`, `WorkingTreeWindow`, tool windows), free-overlapping floating coordinates (`GtkOverlay` desktop canvas), and tearing panels out into separate OS `GtkWindow`s.

---

## 2. Architecture Overview

### 2.1 Why Pure GTK 4 Instead of `libpanel`

1. `tests/test_ui_xml_validation.py` validates every `.ui` file with `gtk4-builder-tool validate`, which rejects `Panel*` XML tags (`Invalid object type 'PanelDock'`).
2. `libpanel` enforces separate `utility` (edge dock switcher) vs `document` (`Panel.Grid` tab bar) `can_drop` rules and uses a column-first `Panel.Grid`, which prevents a full-width bottom `Changes` pane across all 3 columns when all panels share one grid.
3. The application currently uses pure GTK 4 (`PyGObject` + `pycairo`, no `Adw` CSS layer), styled strictly by `styles/smartgit-dark.css`.

Building a dedicated pure-GTK4 docking engine keeps `main_log_window.ui` valid pure GTK 4 XML, requires zero new dependencies in `pyproject.toml`, avoids Adwaita CSS overrides, and treats all 7 panels as true equal peers.

### 2.2 Module Boundaries

- **`src/smartgit_ui/docking.py` (new):**
  - Pure data model & tree operations (`TabGroupNode`, `SplitNode`, `DockLayoutState`) — fully unit-testable without a display or window if needed.
  - Persistence helpers (`load_layout`, `save_layout`) with JSON serialization, validation, and atomic file replacement.
  - GTK 4 widget engine (`PanelSpec`, `DockFrame`, `DockWorkspace`) managing recursive `Gtk.Paned` rendering, tab bars, drag-and-drop (`Gtk.DragSource` + `Gtk.DropTarget`), `Gtk.Overlay` drop-zone highlighting, hide/show/reset, and window `win.*` actions.
- **`ui/main_log_window.ui`:**
  - Keeps existing top-level menubar, power-user toolbar, status bar, and all existing `EXPECTED_UI_IDS` (`log_repos_list`, `log_branches_list`, `log_graph_canvas`, `log_commit_header`, `log_right_notebook`, `log_files_list`, `log_comments_list`, `log_diff_left`, `log_diff_right`, `log_diff_ribbon`) plus fallback `GtkPaned` hierarchy so `gtk4-builder-tool validate` and standalone XML geometry checks pass unchanged.
  - Adds deterministic IDs for the workspace root and 7 panel containers (`log_workspace_paned`, `log_panel_repositories`, `log_panel_branches`, `log_panel_graph`, `log_panel_commit`, `log_panel_files`, `log_panel_comments`, `log_panel_changes`, plus `log_graph_title_label` and `log_changes_title_label`).
  - Adds a **Panels** section (checkable items bound to stateful boolean actions `win.panel_repositories`, `win.panel_branches`, `win.panel_graph`, `win.panel_commit`, `win.panel_files`, `win.panel_comments`, `win.panel_changes`) and **Reset Layout** (`win.reset_layout`) to `log_menu_model`'s `View` submenu.
- **`src/smartgit_ui/window_loader.py`:**
  - `_configure_log_window(builder: Gtk.Builder, window: Gtk.Window | None = None, layout_path: Path | None = None)` populates the data models and Cairo renderers first, then replaces `log_workspace_paned` inside the window's main `Gtk.Box` with a `DockWorkspace` wrapping the 7 extracted panel widgets (following the same runtime reparenting pattern used by `_configure_conflict_solver()`).
  - Exposes `window._sg_dock_workspace` for testing and programmatic inspection.
- **`styles/smartgit-dark.css`:**
  - Adds `.sg-dock-tabbar`, `.sg-dock-tab`, `.sg-dock-tab.active`, `.sg-dock-tab-close`, `.sg-dock-drop-preview`, and `.sg-dock-empty-state` matching existing `@sg_*` color tokens.

---

## 3. Data Model & Default Layout Tree

### 3.1 Tree Nodes

```text
DockLayoutState
├── version: int = 1
├── root: SplitNode | TabGroupNode | None
├── hidden_ids: list[str]
└── last_known_group: dict[str, list[str]]  # optional in-memory hint for restoring beside former siblings

SplitNode
├── orientation: "horizontal" | "vertical"
├── ratio: float          # clamped to [0.08, 0.92]
├── first: SplitNode | TabGroupNode
└── second: SplitNode | TabGroupNode

TabGroupNode
├── panel_ids: list[str]  # non-empty ordered list of unique panel IDs
└── active_id: str        # must be an element of panel_ids
```

**Invariants:**
- Every valid panel ID (`repositories`, `branches`, `graph`, `commit`, `files`, `comments`, `changes`) appears **at most once** across the union of `root` and `hidden_ids`, and **every** known panel ID appears in one of the two.
- No `TabGroupNode` has an empty `panel_ids` list inside `root`.
- Whenever a `TabGroupNode` becomes empty (last tab dragged out or closed), its parent `SplitNode` collapses in place by promoting the non-empty sibling. If `root` itself becomes empty, `root` becomes `None`.

### 3.2 Default `LogWindow` Layout

On first launch or after **Reset Layout**:

```text
Vertical Split (ratio ~0.58)
├── Top: Horizontal Split (ratio ~0.16)
│   ├── Left: Vertical Split (ratio ~0.34)
│   │   ├── Top: TabGroup(["repositories"])
│   │   └── Bottom: TabGroup(["branches"])
│   └── Right: Horizontal Split (ratio ~0.68)
│       ├── Left: TabGroup(["graph"])
│       └── Right: Vertical Split (ratio ~0.41)
│           ├── Top: TabGroup(["commit"])
│           └── Bottom: TabGroup(["files", "comments"], active="files")
└── Bottom: TabGroup(["changes"])
```

This reproduces the existing `1600×900` SmartGit Log Window proportions (`250px` left sidebar, `165px` Repositories height, `835px` Graph width, `205px` Commit height, `505px` upper split height) while keeping `Files | Comments` stacked as tabs in one frame.

---

## 4. Panel Extraction & Header Normalization

When `_configure_log_window()` extracts the 7 widgets from `main_log_window.ui`:

1. **`repositories` (`log_panel_repositories`), `branches` (`log_panel_branches`), `commit` (`log_panel_commit`):**
   - Their static `.sg-panel-header` box only contains the panel title label and menu icon. Hide (or detach) that redundant top bar when wrapping inside `DockFrame`, because `DockFrame`'s tab strip displays the panel title (`Repositories`, `Branches`, `Commit`).
2. **`files` (`log_panel_files`), `comments` (`log_panel_comments`):**
   - Extracted from `log_right_notebook` (`remove_page` / reparenting cleanly so `Gtk.Builder` ownership stays valid). `log_panel_files` already begins with its compact `.sg-toolbar` filter bar, and `log_panel_comments` is a `Gtk.ScrolledWindow`.
3. **`graph` (`log_panel_graph`), `changes` (`log_panel_changes`):**
   - Their `.sg-panel-header` bars hold active functional controls (`Filter` entry, `.*`, `⚓`, `HEAD` on `Graph`; `Unified`, `Side by Side`, `Compact`, `Word-Wrap`, `Ignore WS`, hunk nav on `Changes`).
   - Hide the redundant title label inside each bar (`log_graph_title_label`, `log_changes_title_label`—or keep diff subtitle like `propulsion.html (Modified)` compactly in `Changes`) and switch the bar's CSS class from `.sg-panel-header` to `.sg-toolbar` so those controls behave as a clean per-panel sub-toolbar directly beneath the draggable tab strip.
4. Preserve `.sg-pane-recessed` / `.sg-pane` visual contrast between sidebars (`Repositories`, `Branches`) and workspace panes (`Graph`, `Commit`, `Files`, `Comments`, `Changes`).

---

## 5. Drag-and-Drop, Tab Stacking & Splitting Mechanics

### 5.1 `DockFrame` (Tab Container)

- Structure: vertical `Gtk.Box` (`.sg-dock-frame`):
  - **Header strip (`.sg-dock-tabbar`):** horizontal `Gtk.Box` containing one tab widget per panel in `TabGroupNode.panel_ids`, plus an expanding drop spacer so dragging onto the empty space of a tab strip also stacks into that frame.
  - **Content area:** `Gtk.Stack` holding the live `Gtk.Widget` for each panel in `panel_ids` (`vexpand=true`, `hexpand=true`), switching instantaneously on tab click.
- **Tab widget (`.sg-dock-tab` / `.sg-dock-tab.active`):**
  - Clickable label (`Repositories`, `Branches`, `Graph`, `Commit`, `Files`, `Comments`, `Changes`) + compact `×` close button (`window-close-symbolic` or `×`).
  - Even single-panel frames show their 1-tab strip so every panel can be dragged or closed uniformly.
  - Clicking a tab focuses/activates it in `Gtk.Stack` and schedules a debounced layout save.

### 5.2 Drag Source & Drop Zones

- Each tab widget installs a `Gtk.DragSource` (`Gdk.DragAction.MOVE`) returning a `Gdk.ContentProvider.new_for_value(panel_id)` (`str` / `GObject.TYPE_STRING`), and `Gtk.DropTarget` accepts `GObject.TYPE_STRING` only when `panel_id` belongs to the same `DockWorkspace`.
- **Tab-strip drop (`Gtk.DropTarget` on `.sg-dock-tabbar`):**
  - Dropping onto a specific tab inserts `panel_id` before/after that tab (reordering within the same frame or moving from another frame).
  - Dropping onto the empty tail of the tab strip appends `panel_id` to that frame.
- **Frame-body 5-zone drop (`Gtk.DropTarget` on `DockFrame` content `Gtk.Stack`):**
  - Given frame bounds `(w, h)` and pointer `(x, y)`:
    - Define edge band `edge_x = w * 0.25`, `edge_y = h * 0.25`.
    - Compute normalized penetration into each edge when within the 25% band and pick the nearest edge: `"left"`, `"right"`, `"top"`, or `"bottom"`.
    - Otherwise select `"center"` (stack as tab in this frame).
  - Dropping a single-panel frame onto itself is a no-op.
- **Drop-zone preview (`Gtk.Overlay`):**
  - `DockWorkspace` wraps the root widget in a `Gtk.Overlay` with a non-targetable (`can-target=false`) overlay child (`Gtk.Fixed` or custom positioned `Gtk.Box` `.sg-dock-drop-preview`).
  - While `motion` fires over a `DockFrame`, translate the target sub-rectangle (full frame for `center`/tab bar, left/right/top/bottom 50% slice for splits) into `DockWorkspace` coordinates and position the preview rectangle with translucent `#2b72d6` fill and `2px solid #4a8ae2` border. Clear on `leave` / `drop` / drag `cancel`.

### 5.3 Reparenting Without Losing State

When rebuilding or mutating the tree:
1. Unparent live panel bodies cleanly (`old_stack.remove(widget)`) before attaching to the new `DockFrame`'s `Gtk.Stack`.
2. Rebind `Gtk.Paned` `notify::position` handlers only after initial allocation settles so transient `0`-width allocations during rebuild never overwrite saved split ratios.

---

## 6. Hide / Show, Actions & Empty-State Guardrail

- Install a `Gio.SimpleActionGroup` under prefix `"win"` on `log_window` in `_configure_log_window()`:
  - Stateful boolean action per panel: `win.panel_repositories`, `win.panel_branches`, `win.panel_graph`, `win.panel_commit`, `win.panel_files`, `win.panel_comments`, `win.panel_changes`.
  - Stateless action: `win.reset_layout`.
- Closing a tab via `×` and unchecking a panel in **View → Panels** share the exact same `workspace.hide_panel(panel_id)` path and keep the `GAction` boolean state synchronized.
- Calling `workspace.show_panel(panel_id)`:
  - Removes `panel_id` from `hidden_ids`.
  - If `root` is `None`, creates `TabGroupNode([panel_id], panel_id)` as `root`.
  - Else if any former sibling panel from `last_known_group` is visible in a `TabGroupNode`, stacks `panel_id` into that frame and activates it.
  - Otherwise docks `panel_id` onto a deterministic side of `root` by panel role: `"left"` (`repositories`, `branches`), `"bottom"` (`changes`), `"right"` (`commit`, `files`, `comments`), or `"left"`/`"top"` (`graph`, using `"left"` with ratio `0.50`).
- If `root` becomes `None` (all 7 panels hidden), `DockWorkspace` shows a centered `.sg-dock-empty-state` view explaining all panels are hidden with a **Restore Default Layout** button wired to `win.reset_layout`.

---

## 7. Persistence & Error Handling

### 7.1 File Location & JSON Schema

- Default path: `Path(GLib.get_user_config_dir()) / "smartgit-ui" / "log_layout.json"`.
- Path resolution helper `resolve_log_layout_path(explicit_path: Path | None = None)`: uses `explicit_path` if provided, else checks `os.environ.get("SMARTGIT_UI_LOG_LAYOUT_PATH")`, else falls back to the default XDG config path. Tests isolate `SMARTGIT_UI_LOG_LAYOUT_PATH` (or pass `layout_path` directly in `tmp_path`) so running `pytest` never reads or modifies the user's real `~/.config/smartgit-ui/log_layout.json`.
- JSON format:
  ```json
  {
    "version": 1,
    "root": {
      "type": "split",
      "orientation": "vertical",
      "ratio": 0.58,
      "first": {
        "type": "tabs",
        "panel_ids": ["graph"],
        "active_id": "graph"
      },
      "second": {
        "type": "tabs",
        "panel_ids": ["changes"],
        "active_id": "changes"
      }
    },
    "hidden_ids": []
  }
  ```

### 7.2 Save Timing & Ratio Synchronization

- **Paned ratio capture:** Once `DockWorkspace` is realized and has positive `width`/`height`, moving any `Gtk.Paned` handle updates its `SplitNode.ratio = clamp(pos / span, 0.08, 0.92)` and schedules a debounced save (`250ms` `GLib.timeout_add`, cancelling any prior pending timer).
- **Applying ratios on render:** When building or resizing `Gtk.Paned` nodes from `SplitNode.ratio`, defer setting pixel `position` until the paned widget has a positive allocated span (via size-allocate / `notify::width` / `notify::height` or `GLib.idle_add` fallback from `1600×900` defaults) so ratios stay accurate both interactively and during headless `render_widget_to_png`.
- **Window close flush:** Connect to `log_window`'s `close-request` signal to cancel any pending debounce timer and flush the current state synchronously.
- **Atomic writes:** Ensure parent directory exists, write JSON to a sibling temporary file, and atomically swap via `os.replace()`.

### 7.3 Error & Recovery Cases

| Failure Condition | Behavior |
|---|---|
| `log_layout.json` does not exist | Start with default layout; do not error. |
| Invalid JSON, unreadable file, wrong `version`, or invalid node shape | Log a warning via `logging.getLogger(__name__)` and fall back to default layout. |
| Unknown panel ID in `root` or `hidden_ids` | Ignore unknown ID; collapse empty groups if needed. |
| Duplicate panel ID across nodes / `hidden_ids` | Keep first valid occurrence in `root` (or `hidden_ids`), drop duplicates. |
| Known panel ID missing from both `root` and `hidden_ids` | Append to `hidden_ids` so it remains accessible via **View → Panels**. |
| Unwritable config directory / `OSError` on save | Log warning without crashing UI interactions or window close. |

---

## 8. Verification Plan

1. **XML, CSS & Existing Suite Compatibility:**
   - Run `pytest -v` and `gtk4-builder-tool validate ui/*.ui` to verify all existing tests in `tests/test_ui_xml_validation.py`, `tests/test_theme_and_icons.py`, and `tests/test_window_instantiation.py` continue to pass (including `log_right_notebook` in `EXPECTED_UI_IDS` and `test_realized_main_windows_exact_geometry`, because fallback XML stays intact until `_configure_log_window()` transforms it).
2. **New Unit & GTK Integration Tests (`tests/test_log_docking.py`):**
   - **Tree state tests:**
     - Default layout contains all 7 panels with `files` + `comments` stacked in one `TabGroupNode`.
     - `move_panel(panel_id, target_frame_id, zone)` for `center`, `left`, `right`, `top`, `bottom`, and tab reordering within the same frame.
     - Moving the last panel out of a frame collapses its parent `SplitNode` cleanly.
     - `hide_panel`, `show_panel` (restoring to sibling frame and fallback split), hiding all 7 panels (`root is None`), and `reset_layout`.
     - JSON round-trip (`to_dict` / `from_dict`, `save_layout` / `load_layout` using `tmp_path`) plus recovery from corrupt JSON, wrong version, duplicate IDs, unknown IDs, and missing IDs.
   - **Live GTK `log_window` integration tests:**
     - `build_screen("log_window")` builds a `DockWorkspace` containing all 7 live panels (`log_repos_list`, `log_branches_list`, `log_graph_canvas`, `log_commit_header`, `log_files_list`, `log_comments_list`, `log_diff_left`) with `Files | Comments` initially stacked.
     - Programmatically stack `graph` and `changes`, split `commit` left of `graph`, toggle `branches` via `win.panel_branches`, trigger `win.reset_layout`, and assert live widget reparenting preserves non-zero realized geometry and drawing areas.
     - Persistence round-trip across two independent `log_window` builds pointed at the same `tmp_path` layout file.
     - Render modified and default `log_window` layouts via `render_widget_to_png` and assert non-blank PNG output.
