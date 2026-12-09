# All Main Windows Dockable & Tab-Stackable Panels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Propagate the pure-GTK4 dockable, splittable, tab-stackable, hideable/restorable, and JSON-persisted panel architecture from `LogWindow` to all remaining SmartGit Main Windows (`working_tree_window`, `standard_history`, `standard_local_files`, `standard_agents`).

**Architecture:** Generalize `src/smartgit_ui/docking.py` with `DockProfile` (per-view panel order, titles, restore sides/ratios, default split/tab root factory, and layout JSON filename) and `uninstall_window_actions()`. Keep fallback `GtkPaned` layouts valid in `ui/main_working_tree_window.ui` and `ui/main_standard_window.ui`, factor shared extraction/mounting helpers in `src/smartgit_ui/window_loader.py`, and wire mode-aware `View → Panels` menu swapping across `StandardWindow`'s 3 `GtkStack` mode pages.

**Tech Stack:** Python >= 3.10, PyGObject >= 3.46 (GTK 4 `4.24`, Gdk, Gio, GLib, GObject, Graphene), GTK CSS (`styles/smartgit-dark.css`), `pytest 9.2.0`, `gtk4-builder-tool`, `xmllint`.

**Spec:** [docs/superpowers/specs/2026-12-03-all-main-windows-docking-design.md](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-03-all-main-windows-docking-design.md)

## Global Constraints

- Pure GTK 4 only (`<requires lib="gtk" version="4.0"/>`); do **not** add `Adw` or `Panel` (`libpanel`) dependencies to `pyproject.toml`, `.ui` XML, or runtime imports.
- Every `.ui` file under `ui/` must continue passing `xmllint --noout`, `gtk4-builder-tool validate`, and all `EXPECTED_UI_IDS` / realized geometry checks in `tests/test_ui_xml_validation.py` (preserving static fallback `425`/`310` `GtkPaned` positions in `main_standard_window.ui` and `main_working_tree_window.ui`, plus `log_right_notebook` / `505` in `main_log_window.ui`).
- `styles/smartgit-dark.css` must load with zero GTK CSS `parsing-error` emissions (`tests/test_theme_and_icons.py`).
- Running `pytest` must never read or modify the user's real `~/.config/smartgit-ui/` directory or any `*_layout.json` file inside it.
- Preserve all 18 existing tests in `tests/test_log_docking.py` and existing `LogWindow` exports (`LOG_PANEL_ORDER`, `LOG_PANEL_SET`, `default_log_layout_state`, `resolve_log_layout_path`).
- Note: `/home/az/Projects/az/smartgit` is not a git repository, so task checkpoints use test verification commands rather than `git commit`.

---

### File Map

| File | Responsibility |
|---|---|
| `tests/conftest.py` (modify) | Set both `SMARTGIT_UI_LAYOUT_DIR` and `SMARTGIT_UI_LOG_LAYOUT_PATH` into `tmp_path` for every pytest test |
| `src/smartgit_ui/docking.py` (modify) | Add `DockProfile`, profiles (`LOG_PROFILE`, `WORKING_TREE_PROFILE`, `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`, `MAIN_DOCK_PROFILES`), `resolve_layout_path`, `default_layout_state`, profile-aware `DockLayoutState`/`load_layout`/`save_layout`/`DockWorkspace`, and `uninstall_window_actions` |
| `ui/main_working_tree_window.ui` (modify) | Add `Panels` + `Reset Layout` in `wt_menu_model`'s `View` submenu and deterministic IDs (`wt_workspace_paned`, `wt_panel_*`, `wt_*_toolbar`, `wt_*_title_label`) |
| `ui/main_standard_window.ui` (modify) | Add `standard_panels_menu_section` + `Reset Layout` in `standard_menu_model`'s `View` submenu and deterministic IDs / right-column panel splits across `page_history`, `page_local_files`, `page_agents` |
| `tests/test_ui_xml_validation.py` (modify) | Add new `main_working_tree_window.ui` and `main_standard_window.ui` panel/toolbar IDs to `EXPECTED_UI_IDS` |
| `src/smartgit_ui/window_loader.py` (modify) | Add `_convert_to_subtoolbar()` & `_mount_dock_workspace()`, migrate `_configure_log_window()`, wire `_configure_working_tree_window()` and `_configure_standard_window()` (3 modes + dynamic `View → Panels` section + conditional multi-mode `close-request` flush) |
| `tests/test_main_windows_docking.py` (create) | Profile unit tests + live GTK integration, mode-switching, action-isolation, persistence, and PNG snapshot tests for `working_tree_window`, `standard_history`, `standard_local_files`, and `standard_agents` |

---

### Task 1: Generalize `DockProfile`, Persistence & `DockWorkspace` + Update `tests/conftest.py`

**Files:**
- Modify: `tests/conftest.py:1-15`
- Modify: `src/smartgit_ui/docking.py:1-540,760-1092`
- Create: `tests/test_main_windows_docking.py`

**Interfaces:**
- Produces in `src/smartgit_ui/docking.py`:
  - `@dataclass(frozen=True) class DockProfile(screen_id: str, panel_order: tuple[str, ...], panel_titles: Mapping[str, str], restore_sides: Mapping[str, DropZone], default_root_factory: Callable[[], DockNode], layout_filename: str, restore_ratios: Mapping[str, float] = field(default_factory=dict))`
  - `LOG_PROFILE: DockProfile`
  - `WORKING_TREE_PROFILE: DockProfile`
  - `STANDARD_HISTORY_PROFILE: DockProfile`
  - `STANDARD_LOCAL_FILES_PROFILE: DockProfile`
  - `STANDARD_AGENTS_PROFILE: DockProfile`
  - `MAIN_DOCK_PROFILES: dict[str, DockProfile]`
  - `default_layout_state(profile: DockProfile = LOG_PROFILE) -> DockLayoutState`
  - `resolve_layout_path(profile: DockProfile = LOG_PROFILE, explicit_path: Path | None = None) -> Path`
  - `layout_from_dict(raw: Any, profile: DockProfile = LOG_PROFILE) -> DockLayoutState`
  - `load_layout(path: Path | None = None, profile: DockProfile = LOG_PROFILE) -> DockLayoutState`
  - `save_layout(state: DockLayoutState, path: Path | None = None) -> Path | None`
  - `DockWorkspace(..., profile: DockProfile = LOG_PROFILE)`
  - `DockWorkspace.uninstall_window_actions(self, window: Gtk.ApplicationWindow) -> None`
- Preserves backward-compatible `LOG_PANEL_ORDER`, `LOG_PANEL_SET`, `default_log_layout_root`, `default_log_layout_state`, `resolve_log_layout_path`.

- [ ] **Step 1: Update `tests/conftest.py` and write failing `DockProfile` unit tests in `tests/test_main_windows_docking.py`**

Update `tests/conftest.py`:

```python
"""Pytest fixtures ensuring SmartGit UI tests never touch user config files."""

from __future__ import annotations

from pathlib import Path

import pytest


@pytest.fixture(autouse=True)
def _isolate_log_layout_path(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Redirect SmartGit UI layout persistence into tmp_path for every test."""
    layout_file = tmp_path / "log_layout.json"
    monkeypatch.setenv("SMARTGIT_UI_LAYOUT_DIR", str(tmp_path))
    monkeypatch.setenv("SMARTGIT_UI_LOG_LAYOUT_PATH", str(layout_file))
    return layout_file
```

Create `tests/test_main_windows_docking.py`:

```python
"""Unit and GTK integration tests for docking across all SmartGit Main Windows."""

from __future__ import annotations

from pathlib import Path

import gi
import pytest

gi.require_version("Gtk", "4.0")
from gi.repository import Gio, GLib, Gtk

from smartgit_ui.docking import (
    LOG_PROFILE,
    MAIN_DOCK_PROFILES,
    STANDARD_AGENTS_PROFILE,
    STANDARD_HISTORY_PROFILE,
    STANDARD_LOCAL_FILES_PROFILE,
    WORKING_TREE_PROFILE,
    DockProfile,
    DockWorkspace,
    PanelSpec,
    SplitNode,
    default_layout_state,
    load_layout,
    resolve_layout_path,
    save_layout,
)


@pytest.mark.parametrize(
    ("profile", "expected_panels"),
    [
        (WORKING_TREE_PROFILE, ("repositories", "branches", "files", "commit", "changes", "journal")),
        (STANDARD_HISTORY_PROFILE, ("sidebar", "graph", "commit", "files", "changes")),
        (STANDARD_LOCAL_FILES_PROFILE, ("directories", "files", "commit", "recent_commits", "changes")),
        (STANDARD_AGENTS_PROFILE, ("sessions", "conversation", "composer")),
    ],
)
def test_profiles_default_layouts_moves_hide_restore_and_persistence(
    profile: DockProfile,
    expected_panels: tuple[str, ...],
    tmp_path: Path,
) -> None:
    assert MAIN_DOCK_PROFILES[profile.screen_id] is profile
    state = default_layout_state(profile)
    assert state.hidden_ids == []
    visible = [pid for grp in state.iter_tab_groups() for pid in grp.panel_ids]
    assert sorted(visible) == sorted(expected_panels)

    # Stack first two panels together, then hide and restore the first panel
    p0, p1 = expected_panels[0], expected_panels[1]
    assert state.move_panel(p0, p1, "center") is True
    grp = state.find_tab_group(p1)
    assert grp is not None and p0 in grp.panel_ids

    assert state.hide_panel(p0) is True
    assert state.is_visible(p0) is False
    assert state.show_panel(p0) is True
    assert state.is_visible(p0) is True

    # Hide all and verify solo restore uses configured restore_sides / ratios
    for pid in expected_panels:
        assert state.hide_panel(pid) is True
    assert state.root is None
    assert state.show_panel(expected_panels[-1]) is True
    assert state.show_panel(p1) is True
    if profile.screen_id in {"standard_history", "standard_local_files"}:
        assert isinstance(state.root, SplitNode)
        assert abs(state.root.ratio - 0.50) < 1e-6

    # Persist and reload with explicit profile
    target = resolve_layout_path(profile)
    assert target.parent == tmp_path
    assert target.name == profile.layout_filename
    assert save_layout(state, target) == target
    reloaded = load_layout(target, profile=profile)
    assert reloaded.profile is profile
    reloaded_visible = [pid for g in reloaded.iter_tab_groups() for pid in g.panel_ids]
    assert sorted(reloaded_visible) == sorted([p1, expected_panels[-1]])


def test_dock_workspace_install_and_uninstall_window_actions(tmp_path: Path) -> None:
    panels_a = [
        PanelSpec(pid, WORKING_TREE_PROFILE.panel_titles[pid], Gtk.Label(label=pid))
        for pid in WORKING_TREE_PROFILE.panel_order
    ]
    panels_b = [
        PanelSpec(pid, STANDARD_AGENTS_PROFILE.panel_titles[pid], Gtk.Label(label=pid))
        for pid in STANDARD_AGENTS_PROFILE.panel_order
    ]
    ws_a = DockWorkspace(panels_a, layout_path=tmp_path / "wt.json", profile=WORKING_TREE_PROFILE)
    ws_b = DockWorkspace(panels_b, layout_path=tmp_path / "ag.json", profile=STANDARD_AGENTS_PROFILE)

    win = Gtk.ApplicationWindow()
    try:
        ws_a.install_window_actions(win)
        assert win.lookup_action("panel_journal") is not None
        assert win.lookup_action("panel_sessions") is None

        ws_a.uninstall_window_actions(win)
        assert win.lookup_action("panel_journal") is None
        assert win.lookup_action("reset_layout") is None

        ws_b.install_window_actions(win)
        assert win.lookup_action("panel_sessions") is not None
        win.activate_action("win.panel_sessions", None)
        assert ws_b.find_frame_for_panel("sessions") is None
        assert ws_a.find_frame_for_panel("repositories") is not None
    finally:
        win.close()
```

- [ ] **Step 2: Run new tests to verify they fail**

Run: `pytest tests/test_main_windows_docking.py -v`
Expected: FAIL with `ImportError: cannot import name 'DockProfile' from 'smartgit_ui.docking'`

- [ ] **Step 3: Generalize `src/smartgit_ui/docking.py` with `DockProfile`, default layout factories, and `uninstall_window_actions`**

Update `src/smartgit_ui/docking.py`:
1. Update `typing` import to include `Mapping`:

```python
from typing import Any, Callable, Literal, Mapping, Sequence, Union
```

2. Add `DockProfile`, the 4 new default root factories, the 5 profiles (`LOG_PROFILE`, `WORKING_TREE_PROFILE`, `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`), and `MAIN_DOCK_PROFILES`:

```python
@dataclass(frozen=True)
class DockProfile:
    """Configuration defining a dockable workspace's panels, defaults, and config filename."""

    screen_id: str
    panel_order: tuple[str, ...]
    panel_titles: Mapping[str, str]
    restore_sides: Mapping[str, DropZone]
    default_root_factory: Callable[[], DockNode]
    layout_filename: str
    restore_ratios: Mapping[str, float] = field(default_factory=dict)

    @property
    def panel_set(self) -> frozenset[str]:
        return frozenset(self.panel_order)
```

With the default root factories (keeping `default_log_layout_root()` untouched and adding `default_working_tree_layout_root()`, `default_standard_history_layout_root()`, `default_standard_local_files_layout_root()`, `default_standard_agents_layout_root()` matching the exact trees in Spec §2.2):

```python
def default_working_tree_layout_root() -> DockNode:
    """Return the default 6-panel Working Tree Window split/tab tree."""
    return SplitNode(
        orientation="horizontal",
        ratio=0.16,
        first=SplitNode(
            orientation="vertical",
            ratio=0.33,
            first=TabGroupNode(panel_ids=["repositories"], active_id="repositories"),
            second=TabGroupNode(panel_ids=["branches"], active_id="branches"),
        ),
        second=SplitNode(
            orientation="vertical",
            ratio=0.61,
            first=SplitNode(
                orientation="vertical",
                ratio=0.61,
                first=SplitNode(
                    orientation="horizontal",
                    ratio=0.62,
                    first=TabGroupNode(panel_ids=["files"], active_id="files"),
                    second=TabGroupNode(panel_ids=["commit"], active_id="commit"),
                ),
                second=TabGroupNode(panel_ids=["changes"], active_id="changes"),
            ),
            second=TabGroupNode(panel_ids=["journal"], active_id="journal"),
        ),
    )


def default_standard_history_layout_root() -> DockNode:
    """Return the default 5-panel Standard History mode split/tab tree."""
    return SplitNode(
        orientation="vertical",
        ratio=0.56,
        first=SplitNode(
            orientation="horizontal",
            ratio=0.15,
            first=TabGroupNode(panel_ids=["sidebar"], active_id="sidebar"),
            second=SplitNode(
                orientation="horizontal",
                ratio=0.67,
                first=TabGroupNode(panel_ids=["graph"], active_id="graph"),
                second=SplitNode(
                    orientation="vertical",
                    ratio=0.42,
                    first=TabGroupNode(panel_ids=["commit"], active_id="commit"),
                    second=TabGroupNode(panel_ids=["files"], active_id="files"),
                ),
            ),
        ),
        second=TabGroupNode(panel_ids=["changes"], active_id="changes"),
    )


def default_standard_local_files_layout_root() -> DockNode:
    """Return the default 5-panel Standard Local Files mode split/tab tree."""
    return SplitNode(
        orientation="vertical",
        ratio=0.56,
        first=SplitNode(
            orientation="horizontal",
            ratio=0.15,
            first=TabGroupNode(panel_ids=["directories"], active_id="directories"),
            second=SplitNode(
                orientation="horizontal",
                ratio=0.64,
                first=TabGroupNode(panel_ids=["files"], active_id="files"),
                second=SplitNode(
                    orientation="vertical",
                    ratio=0.52,
                    first=TabGroupNode(panel_ids=["commit"], active_id="commit"),
                    second=TabGroupNode(panel_ids=["recent_commits"], active_id="recent_commits"),
                ),
            ),
        ),
        second=TabGroupNode(panel_ids=["changes"], active_id="changes"),
    )


def default_standard_agents_layout_root() -> DockNode:
    """Return the default 3-panel Standard Agents mode split/tab tree."""
    return SplitNode(
        orientation="horizontal",
        ratio=0.22,
        first=TabGroupNode(panel_ids=["sessions"], active_id="sessions"),
        second=SplitNode(
            orientation="vertical",
            ratio=0.78,
            first=TabGroupNode(panel_ids=["conversation"], active_id="conversation"),
            second=TabGroupNode(panel_ids=["composer"], active_id="composer"),
        ),
    )


LOG_PROFILE = DockProfile(
    screen_id="log_window",
    panel_order=LOG_PANEL_ORDER,
    panel_titles={
        "repositories": "Repositories",
        "branches": "Branches",
        "graph": "Graph",
        "commit": "Commit",
        "files": "Files",
        "comments": "Comments",
        "changes": "Changes",
    },
    restore_sides=_DEFAULT_RESTORE_SIDE,
    default_root_factory=default_log_layout_root,
    layout_filename="log_layout.json",
    restore_ratios={"graph": 0.50},
)

WORKING_TREE_PROFILE = DockProfile(
    screen_id="working_tree_window",
    panel_order=("repositories", "branches", "files", "commit", "changes", "journal"),
    panel_titles={
        "repositories": "Repositories",
        "branches": "Branches",
        "files": "Files",
        "commit": "Commit",
        "changes": "Changes",
        "journal": "Journal",
    },
    restore_sides={
        "repositories": "left",
        "branches": "left",
        "files": "right",
        "commit": "right",
        "changes": "bottom",
        "journal": "bottom",
    },
    default_root_factory=default_working_tree_layout_root,
    layout_filename="working_tree_layout.json",
)

STANDARD_HISTORY_PROFILE = DockProfile(
    screen_id="standard_history",
    panel_order=("sidebar", "graph", "commit", "files", "changes"),
    panel_titles={
        "sidebar": "History",
        "graph": "Graph",
        "commit": "Commit",
        "files": "Changed files",
        "changes": "Changes",
    },
    restore_sides={
        "sidebar": "left",
        "graph": "left",
        "commit": "right",
        "files": "right",
        "changes": "bottom",
    },
    default_root_factory=default_standard_history_layout_root,
    layout_filename="standard_history_layout.json",
    restore_ratios={"graph": 0.50},
)

STANDARD_LOCAL_FILES_PROFILE = DockProfile(
    screen_id="standard_local_files",
    panel_order=("directories", "files", "commit", "recent_commits", "changes"),
    panel_titles={
        "directories": "Directories",
        "files": "Changed files",
        "commit": "Commit",
        "recent_commits": "Recent Commits",
        "changes": "Changes",
    },
    restore_sides={
        "directories": "left",
        "files": "left",
        "commit": "right",
        "recent_commits": "right",
        "changes": "bottom",
    },
    default_root_factory=default_standard_local_files_layout_root,
    layout_filename="standard_local_files_layout.json",
    restore_ratios={"files": 0.50},
)

STANDARD_AGENTS_PROFILE = DockProfile(
    screen_id="standard_agents",
    panel_order=("sessions", "conversation", "composer"),
    panel_titles={
        "sessions": "Sessions",
        "conversation": "Conversation",
        "composer": "Prompt Composer",
    },
    restore_sides={
        "sessions": "left",
        "conversation": "right",
        "composer": "bottom",
    },
    default_root_factory=default_standard_agents_layout_root,
    layout_filename="standard_agents_layout.json",
)

MAIN_DOCK_PROFILES: dict[str, DockProfile] = {
    p.screen_id: p
    for p in (
        LOG_PROFILE,
        WORKING_TREE_PROFILE,
        STANDARD_HISTORY_PROFILE,
        STANDARD_LOCAL_FILES_PROFILE,
        STANDARD_AGENTS_PROFILE,
    )
}
```

3. Update `DockLayoutState` to take `profile: DockProfile = field(default=LOG_PROFILE, repr=False, compare=False)` and validate `move_panel`, `hide_panel`, `show_panel`, and `reset` against `self.profile` (`_SIDE_DEFAULT_RATIOS = {"left": 0.25, "right": 0.75, "top": 0.30, "bottom": 0.70}` and `self.profile.restore_ratios.get(panel_id, _SIDE_DEFAULT_RATIOS[side])`). Add `default_layout_state(profile: DockProfile = LOG_PROFILE) -> DockLayoutState` and keep `default_log_layout_state()` delegating to `default_layout_state(LOG_PROFILE)`.

4. Update persistence helpers:
- `resolve_layout_path(profile: DockProfile = LOG_PROFILE, explicit_path: Path | None = None) -> Path`:
  - `if explicit_path is not None: return Path(explicit_path)`
  - `if profile.screen_id == "log_window":` check non-empty `SMARTGIT_UI_LOG_LAYOUT_PATH`
  - check non-empty `SMARTGIT_UI_LAYOUT_DIR` -> `Path(layout_dir) / profile.layout_filename`
  - fallback `Path(GLib.get_user_config_dir()) / "smartgit-ui" / profile.layout_filename`
- `resolve_log_layout_path(explicit_path: Path | None = None) -> Path`: delegates to `resolve_layout_path(LOG_PROFILE, explicit_path)`.
- `_parse_node(raw: Any, seen: set[str], panel_set: frozenset[str])`, `layout_from_dict(raw: Any, profile: DockProfile = LOG_PROFILE)`, `load_layout(path: Path | None = None, profile: DockProfile = LOG_PROFILE)`, `save_layout(state: DockLayoutState, path: Path | None = None)` (using `state.profile` when `path is None`, and `prefix=f".{state.profile.layout_filename}_"` for atomic temp file).

5. Update `DockWorkspace`:
- `__init__(self, panels: Sequence[PanelSpec], layout_path: Path | None = None, on_visibility_change: Callable[[str, bool], None] | None = None, profile: DockProfile = LOG_PROFILE)`:
  - `self.profile = profile`
  - `self.layout_path = resolve_layout_path(profile, layout_path)`
  - `self.state = load_layout(self.layout_path, profile=profile)`
- Update `_build_empty_state()` title label to `"All panels are hidden"`.
- Add `uninstall_window_actions(self, window: Gtk.ApplicationWindow) -> None`:
  ```python
  def uninstall_window_actions(self, window: Gtk.ApplicationWindow) -> None:
      """Remove win.panel_<id> and win.reset_layout actions registered by this workspace."""
      for pid in list(self._actions):
          window.remove_action(f"panel_{pid}")
      if self._actions:
          window.remove_action("reset_layout")
      self._actions = {}
  ```

- [ ] **Step 4: Run both docking test files to verify pass**

Run: `G_DEBUG=fatal-warnings pytest tests/test_log_docking.py tests/test_main_windows_docking.py -v`
Expected: PASS (all 18 existing `test_log_docking.py` tests + all new `test_main_windows_docking.py` tests pass)

---

### Task 2: `ui/main_working_tree_window.ui` Panel IDs, `View` Menu & `EXPECTED_UI_IDS`

**Files:**
- Modify: `tests/test_ui_xml_validation.py:82-95`
- Modify: `ui/main_working_tree_window.ui:18-23,320-805`

**Interfaces:**
- Produces in `ui/main_working_tree_window.ui`:
  - `wt_menu_model` `View` submenu with `<section><attribute name="label">Panels</attribute>...` (`win.panel_repositories`, `win.panel_branches`, `win.panel_files`, `win.panel_commit`, `win.panel_changes`, `win.panel_journal`) and `win.reset_layout`.
  - Deterministic IDs: `wt_workspace_paned`, `wt_panel_repositories`, `wt_panel_branches`, `wt_panel_files`, `wt_files_toolbar`, `wt_files_title_label`, `wt_panel_commit`, `wt_commit_toolbar`, `wt_commit_title_label`, `wt_panel_changes`, `wt_changes_toolbar`, `wt_changes_title_label`, `wt_panel_journal`, `wt_journal_toolbar`, `wt_journal_title_label`.

- [ ] **Step 1: Update `EXPECTED_UI_IDS["main_working_tree_window.ui"]` in `tests/test_ui_xml_validation.py`**

Replace lines 82-95 in `tests/test_ui_xml_validation.py` with:

```python
    "main_working_tree_window.ui": {
        "working_tree_window": Gtk.ApplicationWindow,
        "wt_menubar": Gtk.PopoverMenuBar,
        "wt_workspace_paned": Gtk.Paned,
        "wt_panel_repositories": Gtk.Box,
        "wt_panel_branches": Gtk.Box,
        "wt_panel_files": Gtk.Box,
        "wt_files_toolbar": Gtk.Box,
        "wt_files_title_label": Gtk.Label,
        "wt_panel_commit": Gtk.Box,
        "wt_commit_toolbar": Gtk.Box,
        "wt_commit_title_label": Gtk.Label,
        "wt_panel_changes": Gtk.Box,
        "wt_changes_toolbar": Gtk.Box,
        "wt_changes_title_label": Gtk.Label,
        "wt_panel_journal": Gtk.Box,
        "wt_journal_toolbar": Gtk.Box,
        "wt_journal_title_label": Gtk.Label,
        "wt_repos_list": Gtk.ListBox,
        "wt_branches_list": Gtk.ListBox,
        "wt_file_filter_entry": Gtk.SearchEntry,
        "wt_unstaged_list": Gtk.ListBox,
        "wt_staged_list": Gtk.ListBox,
        "wt_commit_text": Gtk.TextView,
        "wt_diff_left": Gtk.TextView,
        "wt_diff_right": Gtk.TextView,
        "wt_diff_ribbon": Gtk.DrawingArea,
        "wt_journal_canvas": Gtk.DrawingArea,
    },
```

- [ ] **Step 2: Run XML validation test to verify it fails**

Run: `pytest tests/test_ui_xml_validation.py -k main_working_tree_window -v`
Expected: FAIL with missing required object ID `'wt_workspace_paned'`

- [ ] **Step 3: Update `ui/main_working_tree_window.ui` with `View → Panels` menu items and deterministic panel IDs**

1. Replace the `View` submenu (lines 18-22) with:

```xml
    <submenu>
      <attribute name="label">View</attribute>
      <item><attribute name="label">Show Unchanged Files</attribute><attribute name="action">app.show_unchanged</attribute></item>
      <item><attribute name="label">Show Ignored Files</attribute><attribute name="action">app.show_ignored</attribute></item>
      <section>
        <attribute name="label">Panels</attribute>
        <item><attribute name="label">Repositories</attribute><attribute name="action">win.panel_repositories</attribute></item>
        <item><attribute name="label">Branches</attribute><attribute name="action">win.panel_branches</attribute></item>
        <item><attribute name="label">Files</attribute><attribute name="action">win.panel_files</attribute></item>
        <item><attribute name="label">Commit</attribute><attribute name="action">win.panel_commit</attribute></item>
        <item><attribute name="label">Changes</attribute><attribute name="action">win.panel_changes</attribute></item>
        <item><attribute name="label">Journal</attribute><attribute name="action">win.panel_journal</attribute></item>
      </section>
      <section>
        <item><attribute name="label">Reset Layout</attribute><attribute name="action">win.reset_layout</attribute></item>
      </section>
    </submenu>
```

2. Add the deterministic `id` attributes directly onto the existing objects in `ui/main_working_tree_window.ui` (without changing any fallback `GtkPaned` positions):
- Line 321: `<object class="GtkPaned" id="wt_workspace_paned">`
- Line 343: `<object class="GtkBox" id="wt_panel_repositories">`
- Line 400: `<object class="GtkBox" id="wt_panel_branches">`
- Line 461: `<object class="GtkBox" id="wt_panel_files">`
- Line 465: `<object class="GtkBox" id="wt_files_toolbar">`
- Line 468: `<object class="GtkLabel" id="wt_files_title_label"><property name="label">Files</property></object>`
- Line 608: `<object class="GtkBox" id="wt_panel_commit">`
- Line 613: `<object class="GtkBox" id="wt_commit_toolbar">`
- Line 616: `<object class="GtkLabel" id="wt_commit_title_label"><property name="label">Commit</property><property name="hexpand">true</property><property name="xalign">0</property></object>`
- Line 670: `<object class="GtkBox" id="wt_panel_changes">`
- Line 674: `<object class="GtkBox" id="wt_changes_toolbar">`
- Line 677: `<object class="GtkLabel" id="wt_changes_title_label"><property name="label">Changes — Index vs. Working Tree (EOL: Unix)</property></object>`
- Line 773: `<object class="GtkBox" id="wt_panel_journal">`
- Line 777: `<object class="GtkBox" id="wt_journal_toolbar">`
- Line 780: `<object class="GtkLabel" id="wt_journal_title_label"><property name="label">Journal</property></object>`

- [ ] **Step 4: Run XML validation and `gtk4-builder-tool` checks**

Run: `pytest tests/test_ui_xml_validation.py tests/test_theme_and_icons.py -v && gtk4-builder-tool validate ui/*.ui && xmllint --noout ui/*.ui`
Expected: PASS and exit 0.

---

### Task 3: `ui/main_standard_window.ui` Panel IDs, Right-Pane Splits & Dynamic `View` Menu + `EXPECTED_UI_IDS`

**Files:**
- Modify: `tests/test_ui_xml_validation.py:23-54`
- Modify: `ui/main_standard_window.ui:20-26,478-1830`

**Interfaces:**
- Produces in `ui/main_standard_window.ui`:
  - `standard_panels_menu_section` (`Gio.Menu` inside `standard_menu_model`'s `View` submenu) + `Reset Layout` (`win.reset_layout`).
  - `page_history` IDs: `std_history_workspace_paned`, `std_history_panel_sidebar`, `std_history_panel_graph`, `std_history_graph_toolbar`, `std_history_graph_title_label`, `std_history_panel_commit`, `std_history_panel_files`, `std_history_files_toolbar`, `std_history_files_title_label`, `std_history_panel_changes`, `std_history_changes_toolbar`, `std_history_changes_title_label` (plus `GtkScrolledWindow` with `propagate-natural-height=true` around `standard_history_commit_header`).
  - `page_local_files` IDs: `std_local_workspace_paned`, `std_local_panel_directories`, `std_local_panel_files`, `std_local_files_toolbar`, `std_local_files_title_label`, `std_local_panel_commit`, `std_local_commit_toolbar`, `std_local_panel_recent_commits`, `std_local_panel_changes`, `std_local_changes_toolbar`, `std_local_changes_title_label`.
  - `page_agents` IDs: `std_agents_workspace_paned`, `std_agents_panel_sessions`, `std_agents_panel_conversation`, `std_agents_conversation_toolbar`, `std_agents_composer_sep`, `std_agents_panel_composer`, `std_agents_prompt_scroll`.

- [ ] **Step 1: Update `EXPECTED_UI_IDS["main_standard_window.ui"]` and add `standard_panels_menu_section` assertion in `tests/test_ui_xml_validation.py`**

Update `EXPECTED_UI_IDS["main_standard_window.ui"]` (`tests/test_ui_xml_validation.py:23-54`):

```python
    "main_standard_window.ui": {
        "standard_window": Gtk.ApplicationWindow,
        "standard_menubar": Gtk.PopoverMenuBar,
        "standard_mode_local_files_btn": Gtk.ToggleButton,
        "standard_mode_history_btn": Gtk.ToggleButton,
        "standard_mode_agents_btn": Gtk.ToggleButton,
        "main_mode_stack": Gtk.Stack,
        "page_history": Gtk.Box,
        "std_history_workspace_paned": Gtk.Paned,
        "std_history_panel_sidebar": Gtk.Box,
        "std_history_panel_graph": Gtk.Box,
        "std_history_graph_toolbar": Gtk.Box,
        "std_history_graph_title_label": Gtk.Label,
        "std_history_panel_commit": Gtk.Box,
        "std_history_panel_files": Gtk.Box,
        "std_history_files_toolbar": Gtk.Box,
        "std_history_files_title_label": Gtk.Label,
        "std_history_panel_changes": Gtk.Box,
        "std_history_changes_toolbar": Gtk.Box,
        "std_history_changes_title_label": Gtk.Label,
        "standard_history_branches_list": Gtk.ListBox,
        "standard_history_stashes_list": Gtk.ListBox,
        "standard_history_reflog_list": Gtk.ListBox,
        "standard_history_agents_list": Gtk.ListBox,
        "standard_graph_canvas": Gtk.DrawingArea,
        "standard_history_commit_header": Gtk.Box,
        "standard_history_files_list": Gtk.ListBox,
        "standard_diff_left": Gtk.TextView,
        "standard_diff_right": Gtk.TextView,
        "standard_diff_ribbon": Gtk.DrawingArea,
        "page_local_files": Gtk.Box,
        "std_local_workspace_paned": Gtk.Paned,
        "std_local_panel_directories": Gtk.Box,
        "std_local_panel_files": Gtk.Box,
        "std_local_files_toolbar": Gtk.Box,
        "std_local_files_title_label": Gtk.Label,
        "std_local_panel_commit": Gtk.Box,
        "std_local_commit_toolbar": Gtk.Box,
        "std_local_panel_recent_commits": Gtk.Box,
        "std_local_panel_changes": Gtk.Box,
        "std_local_changes_toolbar": Gtk.Box,
        "std_local_changes_title_label": Gtk.Label,
        "standard_local_dirs_list": Gtk.ListBox,
        "standard_local_files_list": Gtk.ListBox,
        "standard_local_staged_list": Gtk.ListBox,
        "standard_local_commit_text": Gtk.TextView,
        "standard_mini_graph": Gtk.DrawingArea,
        "standard_local_diff_left": Gtk.TextView,
        "standard_local_diff_right": Gtk.TextView,
        "standard_local_diff_ribbon": Gtk.DrawingArea,
        "page_agents": Gtk.Box,
        "std_agents_workspace_paned": Gtk.Paned,
        "std_agents_panel_sessions": Gtk.Box,
        "std_agents_panel_conversation": Gtk.Box,
        "std_agents_conversation_toolbar": Gtk.Box,
        "std_agents_composer_sep": Gtk.Separator,
        "std_agents_panel_composer": Gtk.Box,
        "std_agents_prompt_scroll": Gtk.ScrolledWindow,
        "standard_agents_list": Gtk.ListBox,
        "standard_agents_log_box": Gtk.Box,
        "standard_agents_prompt_view": Gtk.TextView,
    },
```

And inside `if filename == "main_standard_window.ui":` (`tests/test_ui_xml_validation.py:312-317`), keep the existing `main_mode_stack` checks and also assert `standard_panels_menu_section` exists as a `Gio.Menu`:

```python
    if filename == "main_standard_window.ui":
        from gi.repository import Gio
        assert isinstance(builder.get_object("standard_panels_menu_section"), Gio.Menu)
        stack = builder.get_object("main_mode_stack")
        for page_name in ("page_history", "page_local_files", "page_agents"):
            child = stack.get_child_by_name(page_name)
            assert child is not None, f"main_mode_stack missing page '{page_name}'"
            assert child is builder.get_object(page_name)
```

- [ ] **Step 2: Run XML validation test to verify it fails**

Run: `pytest tests/test_ui_xml_validation.py -k main_standard_window -v`
Expected: FAIL with missing required object ID `'std_history_workspace_paned'`

- [ ] **Step 3: Update `ui/main_standard_window.ui` preserving all existing fallback `GtkPaned` positions (`425` / `425`)**

1. Replace the `View` submenu (lines 20-25) with:

```xml
    <submenu>
      <attribute name="label">View</attribute>
      <item><attribute name="label">Local Files</attribute><attribute name="action">app.mode_local_files</attribute></item>
      <item><attribute name="label">History</attribute><attribute name="action">app.mode_history</attribute></item>
      <item><attribute name="label">Agents</attribute><attribute name="action">app.mode_agents</attribute></item>
      <section id="standard_panels_menu_section">
        <attribute name="label">Panels</attribute>
      </section>
      <section>
        <item><attribute name="label">Reset Layout</attribute><attribute name="action">win.reset_layout</attribute></item>
      </section>
    </submenu>
```

2. **`page_history` updates:**
- Line 478: `<object class="GtkPaned" id="std_history_workspace_paned">` (`position=425` preserved)
- Line 499: `<object class="GtkBox" id="std_history_panel_sidebar">`
- Line 657: `<object class="GtkBox" id="std_history_panel_graph">`
- Line 663: `<object class="GtkBox" id="std_history_graph_toolbar">`
- Line 671: `<object class="GtkLabel" id="std_history_graph_title_label">`
- Lines 728-844: keep outer `<object class="GtkBox"><property name="orientation">vertical</property><property name="width-request">360</property>` and split its contents into two child vertical boxes:
  - `<object class="GtkBox" id="std_history_panel_commit">` containing the `"Commit"` `.sg-panel-header` box + `<object class="GtkScrolledWindow"><property name="propagate-natural-height">true</property><property name="vexpand">true</property><property name="child"><object class="GtkBox" id="standard_history_commit_header">...</object></property></object>`
  - `<object class="GtkBox" id="std_history_panel_files">` (`vexpand="true"`) containing `<object class="GtkBox" id="std_history_files_toolbar">` (with `<object class="GtkLabel" id="std_history_files_title_label">`) + the `GtkScrolledWindow` holding `standard_history_files_list`
- Line 852: `<object class="GtkBox" id="std_history_panel_changes">`
- Line 858: `<object class="GtkBox" id="std_history_changes_toolbar">`
- Line 864: `<object class="GtkLabel" id="std_history_changes_title_label">`

3. **`page_local_files` updates:**
- Line 1097: `<object class="GtkPaned" id="std_local_workspace_paned">` (`position=425` preserved)
- Line 1117: `<object class="GtkBox" id="std_local_panel_directories">`
- Line 1159: `<object class="GtkBox" id="std_local_panel_files">`
- Line 1163: `<object class="GtkBox" id="std_local_files_toolbar">`
- Line 1170: `<object class="GtkLabel" id="std_local_files_title_label">`
- Lines 1296-1380: keep outer `<object class="GtkBox"><property name="orientation">vertical</property><property name="width-request">380</property>` and split its contents into two child vertical boxes:
  - `<object class="GtkBox" id="std_local_panel_commit">` containing `<object class="GtkBox" id="std_local_commit_toolbar">` + the commit editor/buttons `GtkBox`
  - `<object class="GtkBox" id="std_local_panel_recent_commits">` (`vexpand="true"`) containing the `"Recent Commits"` `.sg-panel-header` box + the `GtkScrolledWindow` holding `standard_mini_graph`
- Line 1388: `<object class="GtkBox" id="std_local_panel_changes">`
- Line 1392: `<object class="GtkBox" id="std_local_changes_toolbar">`
- Line 1396: `<object class="GtkLabel" id="std_local_changes_title_label">`

4. **`page_agents` updates:**
- Line 1484: `<object class="GtkPaned" id="std_agents_workspace_paned">`
- Line 1495: `<object class="GtkBox" id="std_agents_panel_sessions">`
- Lines 1582-1823: keep outer `<object class="GtkBox"><property name="orientation">vertical</property>` and split its contents into three children:
  - `<object class="GtkBox" id="std_agents_panel_conversation">` (`vexpand="true"`) containing `<object class="GtkBox" id="std_agents_conversation_toolbar">` + the `GtkScrolledWindow` holding `standard_agents_log_box`
  - `<object class="GtkSeparator" id="std_agents_composer_sep"><property name="orientation">horizontal</property></object>`
  - `<object class="GtkBox" id="std_agents_panel_composer">` (`<style><class name="sg-pane-recessed"/></style>`) containing the inner vertical composer `GtkBox`, with `id="std_agents_prompt_scroll"` on the `GtkScrolledWindow` around `standard_agents_prompt_view`.

- [ ] **Step 4: Run XML validation and `gtk4-builder-tool` checks**

Run: `pytest tests/test_ui_xml_validation.py tests/test_theme_and_icons.py -v && gtk4-builder-tool validate ui/*.ui && xmllint --noout ui/*.ui`
Expected: PASS and exit 0.

---

### Task 4: Refactor `window_loader.py` Docking Helpers & Wire `WorkingTreeWindow`

**Files:**
- Modify: `src/smartgit_ui/window_loader.py:20,1135-1315,1980-1985`
- Modify: `tests/test_main_windows_docking.py`

**Interfaces:**
- Consumes: `DockProfile`, `DockWorkspace`, `LOG_PROFILE`, `PanelSpec`, `WORKING_TREE_PROFILE`, `detach_widget` from `smartgit_ui.docking`
- Produces in `src/smartgit_ui/window_loader.py`:
  - `_convert_to_subtoolbar(builder: Gtk.Builder, toolbar_id: str, title_label_id: str | None = None, *, new_title: str | None = None, hide_title: bool = True, mute_title: bool = False) -> None`
  - `_mount_dock_workspace(builder: Gtk.Builder, workspace_paned_id: str, panel_entries: Sequence[tuple[str, str]], profile: DockProfile, window: Gtk.Window | None = None, layout_path: Path | None = None, *, install_actions: bool = True, attach_close_flush: bool = True) -> tuple[DockWorkspace, dict[str, Gtk.Widget]] | None`
  - `_configure_log_window(builder: Gtk.Builder, window: Gtk.Window | None = None, layout_path: Path | None = None) -> DockWorkspace | None`
  - `_configure_working_tree_window(builder: Gtk.Builder, window: Gtk.Window | None = None, layout_path: Path | None = None) -> DockWorkspace | None`

- [ ] **Step 1: Add failing `working_tree_window` GTK integration tests to `tests/test_main_windows_docking.py`**

Append to `tests/test_main_windows_docking.py`:

```python
from smartgit_ui.window_loader import build_screen, render_widget_to_png


def test_working_tree_window_docking_actions_persistence_and_snapshot(tmp_path: Path) -> None:
    layout_file = tmp_path / "working_tree_layout.json"

    # Untouched open + close must NOT write layout_file
    untouched = build_screen("working_tree_window")
    try:
        ws0 = getattr(untouched, "_sg_dock_workspace", None)
        assert isinstance(ws0, DockWorkspace)
        assert ws0.profile is WORKING_TREE_PROFILE
        assert ws0.layout_path == layout_file
        untouched.present()
        ctx = GLib.MainContext.default()
        for _ in range(12):
            while ctx.pending():
                ctx.iteration(False)
        assert ws0._save_timer_id is None
    finally:
        untouched.close()
    assert not layout_file.exists()

    win = build_screen("working_tree_window")
    try:
        ws = win._sg_dock_workspace  # type: ignore[attr-defined]
        builder = win._sg_builder  # type: ignore[attr-defined]
        for obj_id in ("wt_repos_list", "wt_branches_list", "wt_unstaged_list", "wt_commit_text", "wt_diff_left", "wt_journal_canvas"):
            assert builder.get_object(obj_id).get_parent() is not None

        assert ws.move_panel("files", "journal", "center") is True
        assert ws.find_frame_for_panel("files") is ws.find_frame_for_panel("journal")
        assert win.activate_action("win.panel_branches", None) is True
        assert ws.find_frame_for_panel("branches") is None
        assert win.activate_action("win.panel_branches", None) is True
        assert ws.find_frame_for_panel("branches") is not None

        png_out = tmp_path / "wt_docked.png"
        render_widget_to_png(win, png_out)
        assert png_out.is_file() and png_out.stat().st_size > 4096

        assert ws.move_panel("commit", "journal", "left") is True
        assert ws._save_timer_id is not None
    finally:
        win.close()

    ctx = GLib.MainContext.default()
    for _ in range(8):
        while ctx.pending():
            ctx.iteration(False)
    assert layout_file.is_file()

    win2 = build_screen("working_tree_window")
    try:
        ws2 = win2._sg_dock_workspace  # type: ignore[attr-defined]
        assert ws2.find_frame_for_panel("files") is ws2.find_frame_for_panel("journal")
        assert ws2.find_frame_for_panel("commit") is not ws2.find_frame_for_panel("journal")
        assert win2.activate_action("win.reset_layout", None) is True
        assert ws2.find_frame_for_panel("files") is not ws2.find_frame_for_panel("journal")
    finally:
        win2.close()
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/test_main_windows_docking.py::test_working_tree_window_docking_actions_persistence_and_snapshot -v`
Expected: FAIL with `AssertionError` (`_sg_dock_workspace` is `None`)

- [ ] **Step 3: Implement shared docking helpers and `_configure_working_tree_window()` in `src/smartgit_ui/window_loader.py`**

Update `smartgit_ui.docking` imports in `src/smartgit_ui/window_loader.py`:

```python
from smartgit_ui.docking import (
    LOG_PROFILE,
    STANDARD_AGENTS_PROFILE,
    STANDARD_HISTORY_PROFILE,
    STANDARD_LOCAL_FILES_PROFILE,
    WORKING_TREE_PROFILE,
    DockProfile,
    DockWorkspace,
    PanelSpec,
    detach_widget,
)
```

Add `_convert_to_subtoolbar()` and `_mount_dock_workspace()`, refactor `_configure_log_window()` onto them, update `_configure_working_tree_window(builder, window=None, layout_path=None)`, and pass `window` in `build_screen()` (`_configure_working_tree_window(builder, window)`):

```python
def _convert_to_subtoolbar(
    builder: Gtk.Builder,
    toolbar_id: str,
    title_label_id: str | None = None,
    *,
    new_title: str | None = None,
    hide_title: bool = True,
    mute_title: bool = False,
) -> None:
    if title_label_id is not None:
        title_lbl = builder.get_object(title_label_id)
        if hide_title and isinstance(title_lbl, Gtk.Widget):
            title_lbl.set_visible(False)
        elif isinstance(title_lbl, Gtk.Label):
            if new_title is not None:
                title_lbl.set_text(new_title)
            if mute_title:
                title_lbl.add_css_class("sg-muted")
    tb = builder.get_object(toolbar_id)
    if isinstance(tb, Gtk.Widget):
        tb.remove_css_class("sg-panel-header")
        tb.remove_css_class("active")
        tb.add_css_class("sg-toolbar")
        tb.add_css_class("sg-dock-subtoolbar")


def _mount_dock_workspace(
    builder: Gtk.Builder,
    workspace_paned_id: str,
    panel_entries: Sequence[tuple[str, str]],
    profile: DockProfile,
    window: Gtk.Window | None = None,
    layout_path: Path | None = None,
    *,
    install_actions: bool = True,
    attach_close_flush: bool = True,
) -> tuple[DockWorkspace, dict[str, Gtk.Widget]] | None:
    workspace_paned = builder.get_object(workspace_paned_id)
    if not isinstance(workspace_paned, Gtk.Paned):
        return None
    main_box = workspace_paned.get_parent()
    if not isinstance(main_box, Gtk.Box):
        return None

    resolved: list[tuple[str, str, Gtk.Widget]] = []
    for pid, obj_id in panel_entries:
        widget = builder.get_object(obj_id)
        if not isinstance(widget, Gtk.Widget):
            return None
        resolved.append((pid, profile.panel_titles[pid], widget))

    panel_widgets: dict[str, Gtk.Widget] = {}
    specs: list[PanelSpec] = []
    for pid, title, widget in resolved:
        detach_widget(widget)
        widget.set_size_request(-1, -1)
        widget.set_hexpand(True)
        widget.set_vexpand(True)
        panel_widgets[pid] = widget
        specs.append(PanelSpec(panel_id=pid, title=title, widget=widget))

    prev_sibling = workspace_paned.get_prev_sibling()
    main_box.remove(workspace_paned)

    workspace = DockWorkspace(specs, layout_path=layout_path, profile=profile)
    main_box.insert_child_after(workspace, prev_sibling)

    if install_actions and isinstance(window, Gtk.ApplicationWindow):
        workspace.install_window_actions(window)
    if attach_close_flush and window is not None:
        def _on_close_request(_w: Gtk.Window) -> bool:
            if workspace._save_timer_id is not None:
                workspace.flush_save()
            return False

        window.connect("close-request", _on_close_request)
    if window is not None and attach_close_flush:
        window._sg_dock_workspace = workspace  # type: ignore[attr-defined]
    return workspace, panel_widgets
```

And in `_configure_working_tree_window`:
- Strip simple headers & add `.sg-pane-recessed` on `repositories` and `branches`.
- Add `.sg-pane` on `files`, `commit`, `changes`, `journal`.
- `_convert_to_subtoolbar(builder, "wt_files_toolbar", "wt_files_title_label", hide_title=True)`
- `_convert_to_subtoolbar(builder, "wt_commit_toolbar", "wt_commit_title_label", hide_title=True)`
- `_convert_to_subtoolbar(builder, "wt_changes_toolbar", "wt_changes_title_label", new_title="Index vs. Working Tree (EOL: Unix)", hide_title=False, mute_title=True)`
- `_convert_to_subtoolbar(builder, "wt_journal_toolbar", "wt_journal_title_label", hide_title=True)`

- [ ] **Step 4: Run docking tests to verify pass**

Run: `G_DEBUG=fatal-warnings pytest tests/test_log_docking.py tests/test_main_windows_docking.py -v`
Expected: PASS

---

### Task 5: Wire All 3 `StandardWindow` Modes, Mode-Aware `View → Panels` & Full Suite Verification

**Files:**
- Modify: `src/smartgit_ui/window_loader.py:935-1135`
- Modify: `tests/test_main_windows_docking.py`

**Interfaces:**
- Consumes: `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`, `DockWorkspace`, `_mount_dock_workspace`, `_convert_to_subtoolbar`, `_strip_simple_header`
- Produces in `src/smartgit_ui/window_loader.py`:
  - `window._sg_mode_dock_workspaces: dict[str, DockWorkspace]` on `standard_window`
  - `window._sg_dock_workspace: DockWorkspace` pointing to the active mode's `DockWorkspace`
  - Dynamic `standard_panels_menu_section` updates & `win.panel_*` / `win.reset_layout` action rebinding on mode toggle, plus single conditional `close-request` flush across all 3 mode workspaces

- [ ] **Step 1: Add failing `StandardWindow` multi-mode docking tests to `tests/test_main_windows_docking.py`**

Append to `tests/test_main_windows_docking.py`:

```python
@pytest.mark.parametrize(
    ("screen_id", "page_name", "profile", "stack_pair", "split_panel", "hide_panel"),
    [
        ("standard_history", "page_history", STANDARD_HISTORY_PROFILE, ("graph", "changes"), "commit", "sidebar"),
        ("standard_local_files", "page_local_files", STANDARD_LOCAL_FILES_PROFILE, ("files", "changes"), "commit", "directories"),
        ("standard_agents", "page_agents", STANDARD_AGENTS_PROFILE, ("sessions", "composer"), "conversation", "sessions"),
    ],
)
def test_standard_window_modes_docking_persistence_and_snapshots(
    screen_id: str,
    page_name: str,
    profile: DockProfile,
    stack_pair: tuple[str, str],
    split_panel: str,
    hide_panel: str,
    tmp_path: Path,
) -> None:
    layout_file = tmp_path / profile.layout_filename
    win = build_screen(screen_id)
    try:
        ws_map = getattr(win, "_sg_mode_dock_workspaces", None)
        assert isinstance(ws_map, dict)
        assert set(ws_map) == {"page_history", "page_local_files", "page_agents"}
        ws = win._sg_dock_workspace  # type: ignore[attr-defined]
        assert ws is ws_map[page_name]
        assert ws.profile is profile

        # Check View -> Panels Gio.Menu section matches active mode
        menu_sec = win._sg_builder.get_object("standard_panels_menu_section")  # type: ignore[attr-defined]
        assert isinstance(menu_sec, Gio.Menu)
        assert menu_sec.get_n_items() == len(profile.panel_order)

        p_a, p_b = stack_pair
        assert ws.move_panel(p_a, p_b, "center") is True
        assert ws.find_frame_for_panel(p_a) is ws.find_frame_for_panel(p_b)

        assert win.activate_action(f"win.panel_{hide_panel}", None) is True
        assert ws.find_frame_for_panel(hide_panel) is None
        assert win.activate_action(f"win.panel_{hide_panel}", None) is True
        assert ws.find_frame_for_panel(hide_panel) is not None

        png_out = tmp_path / f"{screen_id}_docked.png"
        render_widget_to_png(win, png_out)
        assert png_out.is_file() and png_out.stat().st_size > 4096

        if split_panel not in stack_pair:
            assert ws.move_panel(split_panel, p_b, "left") is True
            assert ws._save_timer_id is not None
    finally:
        win.close()

    ctx = GLib.MainContext.default()
    for _ in range(8):
        while ctx.pending():
            ctx.iteration(False)
    assert layout_file.is_file()

    win2 = build_screen(screen_id)
    try:
        ws2 = win2._sg_dock_workspace  # type: ignore[attr-defined]
        assert ws2.find_frame_for_panel(p_a) is ws2.find_frame_for_panel(p_b)
        assert win2.activate_action("win.reset_layout", None) is True
        assert ws2.find_frame_for_panel(p_a) is not ws2.find_frame_for_panel(p_b)
    finally:
        win2.close()


def test_standard_window_mode_switch_swaps_menu_actions_and_flushes_all_modes(tmp_path: Path) -> None:
    win = build_screen("standard_history")
    try:
        b = win._sg_builder  # type: ignore[attr-defined]
        ws_map = win._sg_mode_dock_workspaces  # type: ignore[attr-defined]
        menu_sec = b.get_object("standard_panels_menu_section")

        # Edit History mode
        assert ws_map["page_history"].move_panel("graph", "changes", "center") is True
        assert win.lookup_action("panel_sidebar") is not None
        assert win.lookup_action("panel_directories") is None

        # Switch to Local Files mode -> menu & actions swap cleanly, History remains modified
        b.get_object("standard_mode_local_files_btn").set_active(True)
        assert win._sg_dock_workspace is ws_map["page_local_files"]  # type: ignore[attr-defined]
        assert win.lookup_action("panel_sidebar") is None
        assert win.lookup_action("panel_directories") is not None
        assert menu_sec.get_item_attribute_value(0, "label").get_string() == "Directories"
        assert ws_map["page_local_files"].move_panel("directories", "files", "center") is True

        # Switch to Agents mode -> no stale Local Files actions, untouched Agents shouldn't save
        b.get_object("standard_mode_agents_btn").set_active(True)
        assert win._sg_dock_workspace is ws_map["page_agents"]  # type: ignore[attr-defined]
        assert win.lookup_action("panel_directories") is None
        assert win.lookup_action("panel_sessions") is not None
        assert menu_sec.get_n_items() == 3

        # Present before close so close-request fires across all 3 mode workspaces
        win.present()
        ctx = GLib.MainContext.default()
        for _ in range(12):
            while ctx.pending():
                ctx.iteration(False)
    finally:
        win.close()

    ctx = GLib.MainContext.default()
    for _ in range(8):
        while ctx.pending():
            ctx.iteration(False)

    assert (tmp_path / STANDARD_HISTORY_PROFILE.layout_filename).is_file()
    assert (tmp_path / STANDARD_LOCAL_FILES_PROFILE.layout_filename).is_file()
    assert not (tmp_path / STANDARD_AGENTS_PROFILE.layout_filename).exists()
```

- [ ] **Step 2: Run new tests to verify they fail**

Run: `pytest tests/test_main_windows_docking.py -k standard_ -v`
Expected: FAIL with `AssertionError` (`_sg_mode_dock_workspaces` is `None`)

- [ ] **Step 3: Wire all 3 mode workspaces and mode-aware `View → Panels` menu in `_configure_standard_window()`**

In `_configure_standard_window()` (`src/smartgit_ui/window_loader.py` — also add `gi.require_version("Gio", "2.0")` and import `Gio` from `gi.repository`):
1. Mount the 3 independent workspaces via `_mount_dock_workspace(..., install_actions=False, attach_close_flush=False)`:
   - **`page_history` (`STANDARD_HISTORY_PROFILE`):**
     - Strip simple header & add `.sg-pane-recessed` on `sidebar`; `.sg-pane` + strip `"Commit"` header on `commit`; `.sg-pane` on `graph`, `files`, `changes`.
     - `_convert_to_subtoolbar(builder, "std_history_graph_toolbar", "std_history_graph_title_label", hide_title=True)`
     - `_convert_to_subtoolbar(builder, "std_history_files_toolbar", "std_history_files_title_label", hide_title=True)`
     - `_convert_to_subtoolbar(builder, "std_history_changes_toolbar", "std_history_changes_title_label", new_title="propulsion.html", hide_title=False)`
   - **`page_local_files` (`STANDARD_LOCAL_FILES_PROFILE`):**
     - Strip simple header & add `.sg-pane-recessed` on `directories`; strip `"Recent Commits"` simple header & add `.sg-pane` on `recent_commits`; `.sg-pane` on `files`, `commit`, `changes`.
     - `_convert_to_subtoolbar(builder, "std_local_files_toolbar", "std_local_files_title_label", hide_title=True)`
     - `_convert_to_subtoolbar(builder, "std_local_commit_toolbar", None, hide_title=False)`
     - `_convert_to_subtoolbar(builder, "std_local_changes_toolbar", "std_local_changes_title_label", new_title="propulsion.html (EOL: Unix)", hide_title=False)`
   - **`page_agents` (`STANDARD_AGENTS_PROFILE`):**
     - `.sg-pane-recessed` on `sessions` and `composer`; `.sg-pane` on `conversation`.
     - `_convert_to_subtoolbar(builder, "std_agents_conversation_toolbar", None, hide_title=False)`
     - On `std_agents_prompt_scroll`, call `set_vexpand(True)` when extracted so resizing `Prompt Composer` expands the text box cleanly; detach and discard `std_agents_composer_sep`.

2. Implement `_activate_mode_workspace(page_name: str)` and hook into `_on_mode_toggled` + initial `target_page`:
   ```python
   mode_workspaces: dict[str, DockWorkspace] = {}
   # populated from the 3 _mount_dock_workspace calls above
   active_ws_holder: list[DockWorkspace | None] = [None]
   panels_menu_sec = builder.get_object("standard_panels_menu_section")

   def _activate_mode_workspace(page_name: str) -> None:
       ws = mode_workspaces.get(page_name)
       if ws is None:
           return
       prev = active_ws_holder[0]
       if prev is not None and prev is not ws and isinstance(window, Gtk.ApplicationWindow):
           prev.uninstall_window_actions(window)
       if isinstance(window, Gtk.ApplicationWindow) and prev is not ws:
           ws.install_window_actions(window)
       active_ws_holder[0] = ws
       window._sg_dock_workspace = ws  # type: ignore[attr-defined]
       if isinstance(panels_menu_sec, Gio.Menu):
           panels_menu_sec.remove_all()
           for pid in ws.profile.panel_order:
               panels_menu_sec.append(ws.profile.panel_titles[pid], f"win.panel_{pid}")

   window._sg_mode_dock_workspaces = mode_workspaces  # type: ignore[attr-defined]

   def _on_std_close_request(_w: Gtk.Window) -> bool:
       for ws in mode_workspaces.values():
           if ws._save_timer_id is not None:
               ws.flush_save()
       return False

   window.connect("close-request", _on_std_close_request)
   ```
   Call `_activate_mode_workspace(_page)` inside `_on_mode_toggled` when `toggle.get_active()`, and call `_activate_mode_workspace(target_page)` right after setting `target_btn.set_active(True)` (handling the case where `target_btn` was already `active=true` in `.ui` so `toggled` didn't fire!).

- [ ] **Step 4: Run full verification suite across all tests and `.ui` files**

Run:
```bash
G_DEBUG=fatal-warnings pytest tests/test_log_docking.py tests/test_main_windows_docking.py -v && \
  pytest -v && \
  gtk4-builder-tool validate ui/*.ui && \
  xmllint --noout ui/*.ui && \
  ls -la ~/.config/smartgit-ui/ 2>&1 || true
```
Expected: All docking tests pass with zero fatal GTK warnings, full `pytest -v` passes 100%, `gtk4-builder-tool validate` and `xmllint` exit 0, and `~/.config/smartgit-ui/` remains absent/untouched.
