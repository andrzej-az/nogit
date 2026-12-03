# SmartGit GTK 4 All Main Windows Dockable & Tab-Stackable Panels — Design Specification

**Date:** 2026-12-03
**Target Workspace:** `/home/az/Projects/az/smartgit`
**Prerequisite Spec:** [2026-12-03-log-window-docking-design.md](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-03-log-window-docking-design.md)
**Status:** Draft for review

---

## 1. Goal & Scope

Propagate the pure-GTK4 dockable, splittable, tab-stackable, hideable/restorable, and JSON-persisted panel architecture from `LogWindow` (`main_log_window.ui`) to all remaining SmartGit **Main Windows** (all 5 main views across 3 `.ui` files):

1. `log_window` (`ui/main_log_window.ui`) — already implemented (7 panels)
2. `working_tree_window` (`ui/main_working_tree_window.ui`) — **6 panels**
3. `standard_history` (`ui/main_standard_window.ui` → `page_history`) — **5 panels**
4. `standard_local_files` (`ui/main_standard_window.ui` → `page_local_files`) — **5 panels**
5. `standard_agents` (`ui/main_standard_window.ui` → `page_agents`) — **3 panels**

Out of scope: Tool Windows (`tool_*.ui`), Preferences/Wizards/Dialogs, cross-mode panel dragging inside `StandardWindow` (each mode is an independent workspace), and free-overlapping or multi-OS-window floating.

---

## 2. Generalizing `src/smartgit_ui/docking.py` via `DockProfile`

### 2.1 `DockProfile` Definition

Replace module-global `LOG_PANEL_SET` / `default_log_layout_root` assumptions inside `DockLayoutState`, `load_layout`, `save_layout`, and `DockWorkspace` with a frozen `DockProfile`:

```python
@dataclass(frozen=True)
class DockProfile:
    screen_id: str
    panel_order: tuple[str, ...]
    panel_titles: Mapping[str, str]
    restore_sides: Mapping[str, DropZone]
    default_root_factory: Callable[[], DockNode]
    layout_filename: str
    restore_ratios: Mapping[str, float] = field(default_factory=dict)
```

- `panel_set` is derived as `frozenset(profile.panel_order)`.
- `DockLayoutState` stores `profile: DockProfile = LOG_PROFILE` (non-serialized field with `repr=False, compare=False`), so `move_panel`, `hide_panel`, `show_panel`, and `reset` validate against `self.profile` instead of global constants.
- `show_panel()` uses `side = self.profile.restore_sides.get(panel_id, "right")` and `ratio = self.profile.restore_ratios.get(panel_id, {"left": 0.25, "right": 0.75, "top": 0.30, "bottom": 0.70}[side])` (`0.50` for `"graph"` in `log_window` and `standard_history`, and `"files"` in `standard_local_files`).
- Backward-compatible exports remain intact: `LOG_PANEL_ORDER`, `LOG_PANEL_SET`, `LOG_PROFILE`, `default_log_layout_state()`, `resolve_log_layout_path()`, `layout_from_dict(raw, profile=LOG_PROFILE)`, `load_layout(path=None, profile=LOG_PROFILE)`, `save_layout(state, path=None, profile=LOG_PROFILE)`.
- `DockWorkspace.__init__(panels, layout_path=None, on_visibility_change=None, profile=LOG_PROFILE)` uses `profile` for state initialization, fallback recovery, and persistence path resolution.
- `DockWorkspace.uninstall_window_actions(window)` cleanly removes `panel_<id>` and `reset_layout` actions registered by that workspace and clears `self._actions`, allowing `StandardWindow` to swap active modes cleanly without leaving stale callbacks.

### 2.2 Per-View Profiles & Default Trees

#### A. `WORKING_TREE_PROFILE` (`working_tree_layout.json`, 6 panels)
- `panel_order`: `("repositories", "branches", "files", "commit", "changes", "journal")`
- `panel_titles`: `Repositories`, `Branches`, `Files`, `Commit`, `Changes`, `Journal`
- `restore_sides`: `left` (`repositories`, `branches`), `right` (`commit`, `files`), `bottom` (`changes`, `journal`)
- Default tree:
  ```text
  Horizontal Split (ratio=0.16)
  ├── Left: Vertical Split (ratio=0.33)
  │   ├── Top: TabGroup(["repositories"])
  │   └── Bottom: TabGroup(["branches"])
  └── Right: Vertical Split (ratio=0.61)
      ├── Top: Vertical Split (ratio=0.61)
      │   ├── Top: Horizontal Split (ratio=0.62)
      │   │   ├── Left: TabGroup(["files"])
      │   │   └── Right: TabGroup(["commit"])
      │   └── Bottom: TabGroup(["changes"])
      └── Bottom: TabGroup(["journal"])
  ```

#### B. `STANDARD_HISTORY_PROFILE` (`standard_history_layout.json`, 5 panels)
- `panel_order`: `("sidebar", "graph", "commit", "files", "changes")`
- `panel_titles`: `History`, `Graph`, `Commit`, `Changed files`, `Changes`
- `restore_sides`: `left` (`sidebar`, `graph` with `restore_ratios={"graph": 0.50}`), `right` (`commit`, `files`), `bottom` (`changes`)
- Default tree:
  ```text
  Vertical Split (ratio=0.56)
  ├── Top: Horizontal Split (ratio=0.15)
  │   ├── Left: TabGroup(["sidebar"])
  │   └── Right: Horizontal Split (ratio=0.67)
  │       ├── Left: TabGroup(["graph"])
  │       └── Right: Vertical Split (ratio=0.42)
  │           ├── Top: TabGroup(["commit"])
  │           └── Bottom: TabGroup(["files"])
  └── Bottom: TabGroup(["changes"])
  ```

#### C. `STANDARD_LOCAL_FILES_PROFILE` (`standard_local_files_layout.json`, 5 panels)
- `panel_order`: `("directories", "files", "commit", "recent_commits", "changes")`
- `panel_titles`: `Directories`, `Changed files`, `Commit`, `Recent Commits`, `Changes`
- `restore_sides`: `left` (`directories`, `files` with `restore_ratios={"files": 0.50}`), `right` (`commit`, `recent_commits`), `bottom` (`changes`)
- Default tree:
  ```text
  Vertical Split (ratio=0.56)
  ├── Top: Horizontal Split (ratio=0.15)
  │   ├── Left: TabGroup(["directories"])
  │   └── Right: Horizontal Split (ratio=0.64)
  │       ├── Left: TabGroup(["files"])
  │       └── Right: Vertical Split (ratio=0.52)
  │           ├── Top: TabGroup(["commit"])
  │           └── Bottom: TabGroup(["recent_commits"])
  └── Bottom: TabGroup(["changes"])
  ```

#### D. `STANDARD_AGENTS_PROFILE` (`standard_agents_layout.json`, 3 panels)
- `panel_order`: `("sessions", "conversation", "composer")`
- `panel_titles`: `Sessions`, `Conversation`, `Prompt Composer`
- `restore_sides`: `left` (`sessions`), `right` (`conversation`), `bottom` (`composer`)
- Default tree:
  ```text
  Horizontal Split (ratio=0.22)
  ├── Left: TabGroup(["sessions"])
  └── Right: Vertical Split (ratio=0.78)
      ├── Top: TabGroup(["conversation"])
      └── Bottom: TabGroup(["composer"])
  ```

`MAIN_DOCK_PROFILES: dict[str, DockProfile]` maps `"log_window"`, `"working_tree_window"`, `"standard_history"`, `"standard_local_files"`, and `"standard_agents"` to their respective profiles.

---

## 3. UI XML Updates & Header Normalization

### 3.1 Preserving `.ui` Contracts & Geometry Checks

Both `ui/main_working_tree_window.ui` and `ui/main_standard_window.ui` retain `<requires lib="gtk" version="4.0"/>`, all existing widget IDs, and their static fallback `GtkPaned` positions (`425` in `standard_window` History & Local Files, `310` in `working_tree_window`) so `gtk4-builder-tool validate`, `xmllint --noout`, and `tests/test_ui_xml_validation.py` continue passing unchanged.

### 3.2 `ui/main_working_tree_window.ui`

- Add `Panels` + `Reset Layout` sections (`win.panel_*`, `win.reset_layout`) to `wt_menu_model`'s `View` submenu.
- Add deterministic IDs on the existing widgets:
  - `wt_workspace_paned` (outer horizontal `GtkPaned`)
  - `wt_panel_repositories`, `wt_panel_branches` (strip simple `.sg-panel-header`, add `.sg-pane-recessed`)
  - `wt_panel_files`, `wt_files_toolbar`, `wt_files_title_label` (hide `"Files"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`; preserves `196 files hidden`, filter, status toggles, and inner Unstaged/Staged `GtkPaned`)
  - `wt_panel_commit`, `wt_commit_toolbar`, `wt_commit_title_label` (hide `"Commit"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`; preserves AI sparkle generator button)
  - `wt_panel_changes`, `wt_changes_toolbar`, `wt_changes_title_label` (set text `"Index vs. Working Tree (EOL: Unix)"`, add `.sg-muted`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`)
  - `wt_panel_journal`, `wt_journal_toolbar`, `wt_journal_title_label` (hide `"Journal"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`; preserves branch pill and ahead/incoming badge)

### 3.3 `ui/main_standard_window.ui`

- Add `<section id="standard_panels_menu_section"><attribute name="label">Panels</attribute></section>` and `<section><item><attribute name="label">Reset Layout</attribute><attribute name="action">win.reset_layout</attribute></item></section>` inside `standard_menu_model`'s `View` submenu.
- **`page_history`:**
  - `std_history_workspace_paned` (main vertical `GtkPaned` `position=425`)
  - `std_history_panel_sidebar` (left `.sg-sidebar` accordion; add `.sg-pane-recessed`)
  - `std_history_panel_graph`, `std_history_graph_toolbar`, `std_history_graph_title_label` (hide `"Graph"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`)
  - Split right-hand `GtkBox` into two sibling boxes (`std_history_panel_commit` and `std_history_panel_files`, each styled `.sg-pane`), wrapping `standard_history_commit_header` inside a `GtkScrolledWindow` in `main_standard_window.ui` so `Commit` scrolls cleanly when shrunk. At runtime, strip the `"Commit"` header from `std_history_panel_commit`; on `std_history_panel_files`, hide `"Changed files ▾"` (`std_history_files_title_label`) and convert `std_history_files_toolbar` to `.sg-toolbar.sg-dock-subtoolbar` (keeping the `"2 files"` count label).
  - `std_history_panel_changes`, `std_history_changes_toolbar`, `std_history_changes_title_label` (trim `"Changes — "` prefix to `"propulsion.html"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`).
- **`page_local_files`:**
  - `std_local_workspace_paned` (main vertical `GtkPaned` `position=425`)
  - `std_local_panel_directories` (strip simple `"Directories"` header, add `.sg-pane-recessed`)
  - `std_local_panel_files`, `std_local_files_toolbar`, `std_local_files_title_label` (hide `"Changed files ▾"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`; keeps `6 Working Tree · 4 Staged`, filter, and inner Working Tree/Index `GtkPaned`)
  - Split right-hand `GtkBox` into `std_local_panel_commit` (top, `.sg-pane`) and `std_local_panel_recent_commits` (bottom, `.sg-pane`). At runtime, convert `std_local_commit_toolbar` (`Commit to: <branch>` + AI button) to `.sg-toolbar.sg-dock-subtoolbar` and strip the simple `"Recent Commits"` header from `std_local_panel_recent_commits`.
  - `std_local_panel_changes`, `std_local_changes_toolbar`, `std_local_changes_title_label` (trim `"Changes — "` prefix to `"propulsion.html (EOL: Unix)"`, convert bar to `.sg-toolbar.sg-dock-subtoolbar`).
- **`page_agents`:**
  - `std_agents_workspace_paned` (horizontal `GtkPaned` `position=290`)
  - `std_agents_panel_sessions` (keep `New Codex/Claude Conversation` buttons + `"Sessions — features-odyssey"` + `standard_agents_list`, add `.sg-pane-recessed`)
  - Split right-hand `GtkBox` into `std_agents_panel_conversation` (`.sg-pane`, header converted to `.sg-toolbar.sg-dock-subtoolbar` + `standard_agents_log_box` `GtkScrolledWindow`), a static fallback `GtkSeparator` (discarded on extraction), and `std_agents_panel_composer` (bottom `.sg-pane-recessed` composer box, expanding the prompt `GtkScrolledWindow` vertically when mounted inside `DockWorkspace`).

---

## 4. `window_loader.py` Refactoring & Mode-Aware Menu Wiring

1. **Shared Docking Assembly Helpers (`src/smartgit_ui/window_loader.py`):**
   - `_convert_to_subtoolbar(builder, toolbar_id, title_label_id=None, new_title=None, hide_title=True, mute_title=False)`: normalizes panel toolbars cleanly in one place.
   - `_mount_dock_workspace(builder, workspace_paned_id, panel_entries, profile, window=None, layout_path=None, install_actions=True, attach_close_flush=True) -> DockWorkspace | None`: resolves all panels before detaching, calls `detach_widget`, configures `hexpand`/`vexpand`, replaces `workspace_paned` inside its parent `Gtk.Box`, optionally installs `win.*` actions and conditional `close-request` flush.
   - `_configure_log_window`, `_configure_working_tree_window`, and all 3 modes inside `_configure_standard_window` use `_mount_dock_workspace` and `_convert_to_subtoolbar`.

2. **Mode Switching in `_configure_standard_window()`:**
   - Mounts 3 independent `DockWorkspace`s (`page_history`, `page_local_files`, `page_agents`) and stores them on `window._sg_mode_dock_workspaces = {"page_history": ..., "page_local_files": ..., "page_agents": ...}`.
   - Helper `_activate_mode_workspace(page_name: str)`:
     - Uninstalls actions from any previously active `DockWorkspace` (`prev_ws.uninstall_window_actions(window)`).
     - Installs `win.panel_*` + `win.reset_layout` on `window` for the active `DockWorkspace` (when `isinstance(window, Gtk.ApplicationWindow)`).
     - Repopulates `standard_panels_menu_section` (`Gio.Menu`) with `profile.panel_order` titles bound to `win.panel_<pid>`.
     - Sets `window._sg_dock_workspace = active_ws`.
   - Called both during `_on_mode_toggled()` and for the initial `target_page`.
   - Installs a single conditional `close-request` handler on `standard_window` that calls `ws.flush_save()` for every mode workspace whose `ws._save_timer_id is not None`.

---

## 5. Persistence & Test Isolation

- `resolve_layout_path(profile: DockProfile, explicit_path: Path | None = None) -> Path`:
  1. Returns `Path(explicit_path)` when provided.
  2. For `profile.screen_id == "log_window"`, checks non-empty `SMARTGIT_UI_LOG_LAYOUT_PATH`.
  3. Checks non-empty `SMARTGIT_UI_LAYOUT_DIR` → `Path(layout_dir) / profile.layout_filename`.
  4. Defaults to `Path(GLib.get_user_config_dir()) / "smartgit-ui" / profile.layout_filename`.
- `tests/conftest.py` updates `_isolate_log_layout_path` (autouse) to set both `SMARTGIT_UI_LAYOUT_DIR = str(tmp_path)` and `SMARTGIT_UI_LOG_LAYOUT_PATH = str(tmp_path / "log_layout.json")`.
- Conditional `close-request` flush (`if ws._save_timer_id is not None: ws.flush_save()`) applies to all 5 views so opening/rendering windows without edits never creates config files.

---

## 6. Verification Plan

1. **XML & Theme Validation:**
   - Extend `EXPECTED_UI_IDS` in `tests/test_ui_xml_validation.py` with all new panel/toolbar IDs for `main_working_tree_window.ui` and `main_standard_window.ui`.
   - Run `pytest tests/test_theme_and_icons.py tests/test_ui_xml_validation.py -v` and `gtk4-builder-tool validate ui/*.ui && xmllint --noout ui/*.ui`.
2. **New Main-Windows Docking Suite (`tests/test_main_windows_docking.py`):**
   - Profile & persistence tests for `WORKING_TREE_PROFILE`, `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, and `STANDARD_AGENTS_PROFILE`.
   - Live GTK tests under `G_DEBUG=fatal-warnings`:
     - `working_tree_window`: verify all 6 panels, tab stacking (`files` + `journal`), splitting (`commit` left of `files`), `win.panel_*` hide/restore, `win.reset_layout`, untouched vs pending-edit `close-request` persistence, and PNG snapshot.
     - `standard_window` (`standard_history`, `standard_local_files`, `standard_agents`): verify each mode's panels, tab stacking/splitting inside each mode, mode switching updating `standard_panels_menu_section` and `win.panel_*` without cross-mode action leaks, independent persistence across all 3 modes on a single `close-request`, `win.reset_layout` resetting only the active mode, and PNG snapshots for all 3 modes.
3. **Full Suite & Config Isolation Check:**
   - Run `pytest -v` across all tests (including `tests/test_log_docking.py` and `tests/test_window_instantiation.py`) and verify `~/.config/smartgit-ui/` remains absent/untouched.
