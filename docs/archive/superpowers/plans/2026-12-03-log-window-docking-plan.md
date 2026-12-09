# LogWindow Dockable & Tab-Stackable Panels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Refactor `LogWindow` (`ui/main_log_window.ui` + `src/smartgit_ui/window_loader.py`) so all 7 workspace panels (`Repositories`, `Branches`, `Graph`, `Commit`, `Files`, `Comments`, `Changes`) are equal, dockable, splittable, tab-stackable, hideable/restorable, and persisted to JSON across restarts.

**Architecture:** Introduce a focused pure-GTK4 docking engine (`src/smartgit_ui/docking.py`) backed by a recursive binary split/tab-group state tree (`DockLayoutState`), atomic JSON persistence (`resolve_log_layout_path`, `load_layout`, `save_layout`), and GTK 4 widgets (`DockFrame`, `DockWorkspace`) built from `Gtk.Paned`, `Gtk.Stack`, `Gtk.DragSource`, `Gtk.DropTarget`, and a `Gtk.Overlay` drop-zone preview. Keep `ui/main_log_window.ui` valid pure GTK 4 XML (preserving fallback `GtkPaned` geometry and existing `EXPECTED_UI_IDS`) and reparent the 7 panel containers into `DockWorkspace` inside `_configure_log_window()`.

**Tech Stack:** Python >= 3.10, PyGObject >= 3.46 (GTK 4 `4.24`, Gdk, Gio, GLib, GObject, Graphene), GTK CSS (`styles/smartgit-dark.css`), `pytest 9.2.0`, `gtk4-builder-tool`, `xmllint`.

**Spec:** [docs/superpowers/specs/2026-12-03-log-window-docking-design.md](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-03-log-window-docking-design.md)

## Global Constraints

- Pure GTK 4 only (`<requires lib="gtk" version="4.0"/>`); do **not** add `Adw` or `Panel` (`libpanel`) dependencies to `pyproject.toml`, `.ui` XML, or runtime imports.
- Every `.ui` file under `ui/` must continue passing `xmllint --noout`, `gtk4-builder-tool validate`, and all `EXPECTED_UI_IDS` / realized geometry checks in `tests/test_ui_xml_validation.py` (including preserving `log_right_notebook` and the static `505` paned fallback in `main_log_window.ui`).
- `styles/smartgit-dark.css` must load with zero GTK CSS `parsing-error` emissions (`tests/test_theme_and_icons.py`).
- Running `pytest` must never read or modify the user's real `~/.config/smartgit-ui/log_layout.json`.
- Note: `/home/az/Projects/az/smartgit` is not a git repository, so task checkpoints use test verification commands rather than `git commit`.

---

### File Map

| File | Responsibility |
|---|---|
| `tests/conftest.py` (create) | Autouse fixture isolating `SMARTGIT_UI_LOG_LAYOUT_PATH` into `tmp_path` for every pytest test |
| `src/smartgit_ui/docking.py` (create) | Pure tree model (`TabGroupNode`, `SplitNode`, `DockLayoutState`), `compute_drop_zone`, JSON persistence (`resolve_log_layout_path`, `load_layout`, `save_layout`), and GTK 4 engine (`PanelSpec`, `DockFrame`, `DockWorkspace`) |
| `styles/smartgit-dark.css` (modify) | `.sg-dock-frame`, `.sg-dock-tabbar`, `.sg-dock-tab`, `.sg-dock-tab.active`, `.sg-dock-tab-close`, `.sg-dock-subtoolbar`, `.sg-dock-drop-preview`, `.sg-dock-empty-state` |
| `ui/main_log_window.ui` (modify) | `View → Panels` (`win.panel_*`) + `Reset Layout` (`win.reset_layout`) menu model items, plus `id` attributes on `log_workspace_paned`, all 7 panel boxes, and graph/changes title labels/toolbars |
| `src/smartgit_ui/window_loader.py` (modify) | Pass `window` into `_configure_log_window(builder, window, layout_path=None)`, extract/normalize the 7 panels, mount `DockWorkspace`, register `win.*` actions, flush persistence on `close-request` |
| `tests/test_ui_xml_validation.py` (modify) | Assert the new `main_log_window.ui` panel IDs exist alongside existing `EXPECTED_UI_IDS` |
| `tests/test_log_docking.py` (create) | Unit tests for tree operations, drop-zone math, persistence/recovery, and live GTK `log_window` docking/reparenting/PNG snapshot tests |

---

### Task 1: Test Isolation Fixture & Pure Docking Tree State Model

**Files:**
- Create: `tests/conftest.py`
- Create: `src/smartgit_ui/docking.py`
- Test: `tests/test_log_docking.py`

**Interfaces:**
- Produces in `src/smartgit_ui/docking.py`:
  - `LOG_PANEL_ORDER: tuple[str, ...]`
  - `DropZone = Literal["center", "left", "right", "top", "bottom"]`
  - `SplitOrientation = Literal["horizontal", "vertical"]`
  - `@dataclass class TabGroupNode(panel_ids: list[str], active_id: str)`
  - `@dataclass class SplitNode(orientation: SplitOrientation, ratio: float, first: DockNode, second: DockNode)`
  - `@dataclass class DockLayoutState(root: DockNode | None, hidden_ids: list[str], version: int = 1, last_known_group: dict[str, list[str]] = field(default_factory=dict))`
  - `default_log_layout_state() -> DockLayoutState`
  - `compute_drop_zone(width: float, height: float, x: float, y: float) -> DropZone`
  - Methods on `DockLayoutState`: `find_tab_group(panel_id: str) -> TabGroupNode | None`, `iter_tab_groups() -> list[TabGroupNode]`, `is_visible(panel_id: str) -> bool`, `activate_tab(panel_id: str) -> bool`, `move_panel(panel_id: str, target_panel_id: str, zone: DropZone, insert_index: int | None = None) -> bool`, `hide_panel(panel_id: str) -> bool`, `show_panel(panel_id: str) -> bool`, `reset() -> None`

- [ ] **Step 1: Create `tests/conftest.py` and write failing tree model tests in `tests/test_log_docking.py`**

Create `tests/conftest.py`:

```python
"""Pytest fixtures ensuring SmartGit UI tests never touch user config files."""

from __future__ import annotations

from pathlib import Path

import pytest


@pytest.fixture(autouse=True)
def _isolate_log_layout_path(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    layout_file = tmp_path / "log_layout.json"
    monkeypatch.setenv("SMARTGIT_UI_LOG_LAYOUT_PATH", str(layout_file))
    return layout_file
```

Create `tests/test_log_docking.py`:

```python
"""Unit and GTK integration tests for LogWindow dockable & tab-stackable panels."""

from __future__ import annotations

from smartgit_ui.docking import (
    LOG_PANEL_ORDER,
    SplitNode,
    TabGroupNode,
    compute_drop_zone,
    default_log_layout_state,
)


def test_default_layout_has_all_7_panels_and_stacked_files_comments() -> None:
    state = default_log_layout_state()
    assert state.hidden_ids == []
    groups = state.iter_tab_groups()
    visible_ids = [pid for grp in groups for pid in grp.panel_ids]
    assert sorted(visible_ids) == sorted(LOG_PANEL_ORDER)
    assert len(visible_ids) == 7

    files_group = state.find_tab_group("files")
    assert files_group is not None
    assert files_group.panel_ids == ["files", "comments"]
    assert files_group.active_id == "files"

    assert isinstance(state.root, SplitNode)
    assert state.root.orientation == "vertical"
    assert isinstance(state.root.second, TabGroupNode)
    assert state.root.second.panel_ids == ["changes"]


def test_move_panel_stacks_as_tab_and_collapses_empty_source_split() -> None:
    state = default_log_layout_state()
    moved = state.move_panel("graph", "changes", "center")
    assert moved is True

    changes_grp = state.find_tab_group("changes")
    assert changes_grp is not None
    assert changes_grp.panel_ids == ["changes", "graph"]
    assert changes_grp.active_id == "graph"
    assert state.find_tab_group("graph") is changes_grp

    # Moving the last panel out of a frame collapses its parent SplitNode cleanly
    visible_ids = [pid for grp in state.iter_tab_groups() for pid in grp.panel_ids]
    assert sorted(visible_ids) == sorted(LOG_PANEL_ORDER)
    assert all(len(grp.panel_ids) >= 1 for grp in state.iter_tab_groups())


def test_move_panel_splits_four_directions_and_separates_tab() -> None:
    state = default_log_layout_state()
    assert state.move_panel("comments", "graph", "left") is True

    files_grp = state.find_tab_group("files")
    comments_grp = state.find_tab_group("comments")
    graph_grp = state.find_tab_group("graph")
    assert files_grp is not None and files_grp.panel_ids == ["files"]
    assert comments_grp is not None and comments_grp.panel_ids == ["comments"]
    assert graph_grp is not None and graph_grp.panel_ids == ["graph"]
    assert comments_grp is not graph_grp


def test_reorder_tab_within_same_frame() -> None:
    state = default_log_layout_state()
    assert state.move_panel("comments", "files", "center", insert_index=0) is True
    grp = state.find_tab_group("files")
    assert grp is not None
    assert grp.panel_ids == ["comments", "files"]
    assert grp.active_id == "comments"


def test_hide_show_all_panels_and_reset() -> None:
    state = default_log_layout_state()
    assert state.hide_panel("comments") is True
    assert "comments" in state.hidden_ids
    assert state.find_tab_group("comments") is None

    # Restoring comments stacks back beside sibling 'files'
    assert state.show_panel("comments") is True
    assert "comments" not in state.hidden_ids
    grp = state.find_tab_group("comments")
    assert grp is not None and "files" in grp.panel_ids

    # Hide all 7 panels -> root becomes None
    for pid in LOG_PANEL_ORDER:
        assert state.hide_panel(pid) is True
    assert state.root is None
    assert sorted(state.hidden_ids) == sorted(LOG_PANEL_ORDER)

    # Restore one panel from empty root
    assert state.show_panel("graph") is True
    assert isinstance(state.root, TabGroupNode)
    assert state.root.panel_ids == ["graph"]

    # Reset restores full default layout
    state.reset()
    assert state.hidden_ids == []
    assert len([pid for g in state.iter_tab_groups() for pid in g.panel_ids]) == 7


def test_compute_drop_zone_edges_and_center() -> None:
    assert compute_drop_zone(400, 400, 200, 200) == "center"
    assert compute_drop_zone(400, 400, 20, 200) == "left"
    assert compute_drop_zone(400, 400, 380, 200) == "right"
    assert compute_drop_zone(400, 400, 200, 20) == "top"
    assert compute_drop_zone(400, 400, 200, 380) == "bottom"
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pytest tests/test_log_docking.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'smartgit_ui.docking'`

- [ ] **Step 3: Implement the pure layout tree model in `src/smartgit_ui/docking.py`**

Create `src/smartgit_ui/docking.py` with the pure data model and tree operations:

```python
"""Pure-GTK4 dockable, splittable, and tab-stackable workspace engine for LogWindow."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Literal, Union

DropZone = Literal["center", "left", "right", "top", "bottom"]
SplitOrientation = Literal["horizontal", "vertical"]

LOG_PANEL_ORDER: tuple[str, ...] = (
    "repositories",
    "branches",
    "graph",
    "commit",
    "files",
    "comments",
    "changes",
)
LOG_PANEL_SET: frozenset[str] = frozenset(LOG_PANEL_ORDER)

_DEFAULT_RESTORE_SIDE: dict[str, DropZone] = {
    "repositories": "left",
    "branches": "left",
    "graph": "left",
    "commit": "right",
    "files": "right",
    "comments": "right",
    "changes": "bottom",
}


def clamp_ratio(ratio: float) -> float:
    """Clamp split ratio so neither pane can collapse to zero."""
    return max(0.08, min(0.92, float(ratio)))


def compute_drop_zone(width: float, height: float, x: float, y: float) -> DropZone:
    """Resolve pointer coordinates within a frame body into a 5-zone drop target."""
    if width <= 0 or height <= 0:
        return "center"
    edge_x = width * 0.25
    edge_y = height * 0.25
    candidates: list[tuple[float, DropZone]] = []
    if x < edge_x:
        candidates.append((x / edge_x, "left"))
    if x > width - edge_x:
        candidates.append(((width - x) / edge_x, "right"))
    if y < edge_y:
        candidates.append((y / edge_y, "top"))
    if y > height - edge_y:
        candidates.append(((height - y) / edge_y, "bottom"))
    if not candidates:
        return "center"
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1]


@dataclass
class TabGroupNode:
    """Leaf node holding one or more stacked panel tabs."""

    panel_ids: list[str]
    active_id: str

    def __post_init__(self) -> None:
        if not self.panel_ids:
            raise ValueError("TabGroupNode.panel_ids cannot be empty")
        if self.active_id not in self.panel_ids:
            self.active_id = self.panel_ids[0]


@dataclass
class SplitNode:
    """Binary paned split node with proportional position."""

    orientation: SplitOrientation
    ratio: float
    first: DockNode
    second: DockNode

    def __post_init__(self) -> None:
        self.ratio = clamp_ratio(self.ratio)


DockNode = Union[SplitNode, TabGroupNode]


def _clone_node(node: DockNode | None) -> DockNode | None:
    if node is None:
        return None
    if isinstance(node, TabGroupNode):
        return TabGroupNode(panel_ids=list(node.panel_ids), active_id=node.active_id)
    first = _clone_node(node.first)
    second = _clone_node(node.second)
    assert first is not None and second is not None
    return SplitNode(orientation=node.orientation, ratio=node.ratio, first=first, second=second)


def _iter_groups(node: DockNode | None, out: list[TabGroupNode]) -> None:
    if node is None:
        return
    if isinstance(node, TabGroupNode):
        out.append(node)
    else:
        _iter_groups(node.first, out)
        _iter_groups(node.second, out)


def _remove_panel_from_node(node: DockNode | None, panel_id: str) -> tuple[DockNode | None, bool]:
    if node is None:
        return None, False
    if isinstance(node, TabGroupNode):
        if panel_id not in node.panel_ids:
            return node, False
        remaining = [pid for pid in node.panel_ids if pid != panel_id]
        if not remaining:
            return None, True
        active = node.active_id if node.active_id in remaining else remaining[0]
        return TabGroupNode(panel_ids=remaining, active_id=active), True

    new_first, removed_first = _remove_panel_from_node(node.first, panel_id)
    if removed_first:
        if new_first is None:
            return node.second, True
        node.first = new_first
        return node, True

    new_second, removed_second = _remove_panel_from_node(node.second, panel_id)
    if removed_second:
        if new_second is None:
            return node.first, True
        node.second = new_second
        return node, True

    return node, False


def _insert_into_node(
    node: DockNode,
    target_panel_id: str,
    panel_id: str,
    zone: DropZone,
    insert_index: int | None = None,
) -> tuple[DockNode, bool]:
    if isinstance(node, TabGroupNode):
        if target_panel_id not in node.panel_ids:
            return node, False
        if zone == "center":
            ids = list(node.panel_ids)
            if insert_index is None:
                ids.append(panel_id)
            else:
                idx = max(0, min(insert_index, len(ids)))
                ids.insert(idx, panel_id)
            return TabGroupNode(panel_ids=ids, active_id=panel_id), True

        new_leaf = TabGroupNode(panel_ids=[panel_id], active_id=panel_id)
        if zone == "left":
            return SplitNode("horizontal", 0.5, new_leaf, node), True
        if zone == "right":
            return SplitNode("horizontal", 0.5, node, new_leaf), True
        if zone == "top":
            return SplitNode("vertical", 0.5, new_leaf, node), True
        return SplitNode("vertical", 0.5, node, new_leaf), True

    new_first, inserted_first = _insert_into_node(
        node.first, target_panel_id, panel_id, zone, insert_index
    )
    if inserted_first:
        node.first = new_first
        return node, True

    new_second, inserted_second = _insert_into_node(
        node.second, target_panel_id, panel_id, zone, insert_index
    )
    if inserted_second:
        node.second = new_second
        return node, True

    return node, False


def default_log_layout_root() -> DockNode:
    """Return the default 7-panel SmartGit Log Window split/tab tree."""
    return SplitNode(
        orientation="vertical",
        ratio=0.62,
        first=SplitNode(
            orientation="horizontal",
            ratio=0.16,
            first=SplitNode(
                orientation="vertical",
                ratio=0.35,
                first=TabGroupNode(panel_ids=["repositories"], active_id="repositories"),
                second=TabGroupNode(panel_ids=["branches"], active_id="branches"),
            ),
            second=SplitNode(
                orientation="horizontal",
                ratio=0.69,
                first=TabGroupNode(panel_ids=["graph"], active_id="graph"),
                second=SplitNode(
                    orientation="vertical",
                    ratio=0.41,
                    first=TabGroupNode(panel_ids=["commit"], active_id="commit"),
                    second=TabGroupNode(panel_ids=["files", "comments"], active_id="files"),
                ),
            ),
        ),
        second=TabGroupNode(panel_ids=["changes"], active_id="changes"),
    )


@dataclass
class DockLayoutState:
    """Mutable layout state covering visible split/tab nodes and hidden panels."""

    root: DockNode | None
    hidden_ids: list[str] = field(default_factory=list)
    version: int = 1
    last_known_group: dict[str, list[str]] = field(default_factory=dict)

    def iter_tab_groups(self) -> list[TabGroupNode]:
        groups: list[TabGroupNode] = []
        _iter_groups(self.root, groups)
        return groups

    def find_tab_group(self, panel_id: str) -> TabGroupNode | None:
        for grp in self.iter_tab_groups():
            if panel_id in grp.panel_ids:
                return grp
        return None

    def is_visible(self, panel_id: str) -> bool:
        return self.find_tab_group(panel_id) is not None

    def activate_tab(self, panel_id: str) -> bool:
        grp = self.find_tab_group(panel_id)
        if grp is None or grp.active_id == panel_id:
            return False
        grp.active_id = panel_id
        return True

    def move_panel(
        self,
        panel_id: str,
        target_panel_id: str,
        zone: DropZone,
        insert_index: int | None = None,
    ) -> bool:
        """Move a visible panel to stack with or split around target_panel_id."""
        if panel_id not in LOG_PANEL_SET or target_panel_id not in LOG_PANEL_SET:
            return False
        src_grp = self.find_tab_group(panel_id)
        dst_grp = self.find_tab_group(target_panel_id)
        if src_grp is None or dst_grp is None:
            return False

        # Reordering within the same tab strip
        if src_grp is dst_grp:
            if zone != "center" and len(src_grp.panel_ids) == 1:
                return False
            if zone == "center":
                old_idx = src_grp.panel_ids.index(panel_id)
                ids = [pid for pid in src_grp.panel_ids if pid != panel_id]
                if insert_index is None:
                    ids.append(panel_id)
                else:
                    adj = insert_index - 1 if insert_index > old_idx else insert_index
                    adj = max(0, min(adj, len(ids)))
                    ids.insert(adj, panel_id)
                changed = ids != src_grp.panel_ids or src_grp.active_id != panel_id
                src_grp.panel_ids = ids
                src_grp.active_id = panel_id
                return changed

        snapshot = _clone_node(self.root)
        new_root, removed = _remove_panel_from_node(self.root, panel_id)
        if not removed or new_root is None:
            self.root = snapshot
            return False

        updated_root, inserted = _insert_into_node(
            new_root, target_panel_id, panel_id, zone, insert_index
        )
        if not inserted:
            self.root = snapshot
            return False

        self.root = updated_root
        self.hidden_ids = [pid for pid in self.hidden_ids if pid != panel_id]
        return True

    def hide_panel(self, panel_id: str) -> bool:
        """Hide a visible panel and record its former tab siblings for restore."""
        if panel_id not in LOG_PANEL_SET:
            return False
        grp = self.find_tab_group(panel_id)
        if grp is None:
            return False
        siblings = [pid for pid in grp.panel_ids if pid != panel_id]
        if siblings:
            self.last_known_group[panel_id] = siblings

        new_root, removed = _remove_panel_from_node(self.root, panel_id)
        if not removed:
            return False
        self.root = new_root
        if panel_id not in self.hidden_ids:
            self.hidden_ids.append(panel_id)
        return True

    def show_panel(self, panel_id: str) -> bool:
        """Restore a hidden panel into its former sibling frame or default dock side."""
        if panel_id not in LOG_PANEL_SET or self.is_visible(panel_id):
            return False
        self.hidden_ids = [pid for pid in self.hidden_ids if pid != panel_id]

        if self.root is None:
            self.root = TabGroupNode(panel_ids=[panel_id], active_id=panel_id)
            return True

        for sibling in self.last_known_group.get(panel_id, ()):
            if self.is_visible(sibling):
                new_root, inserted = _insert_into_node(self.root, sibling, panel_id, "center")
                if inserted:
                    self.root = new_root
                    return True

        side = _DEFAULT_RESTORE_SIDE.get(panel_id, "right")
        new_leaf = TabGroupNode(panel_ids=[panel_id], active_id=panel_id)
        if side == "left":
            self.root = SplitNode("horizontal", 0.25, new_leaf, self.root)
        elif side == "right":
            self.root = SplitNode("horizontal", 0.75, self.root, new_leaf)
        elif side == "top":
            self.root = SplitNode("vertical", 0.30, new_leaf, self.root)
        else:
            self.root = SplitNode("vertical", 0.70, self.root, new_leaf)
        return True

    def reset(self) -> None:
        """Restore the default SmartGit Log Window layout."""
        self.root = default_log_layout_root()
        self.hidden_ids = []
        self.last_known_group = {}


def default_log_layout_state() -> DockLayoutState:
    """Create a fresh DockLayoutState initialized to the default LogWindow layout."""
    return DockLayoutState(root=default_log_layout_root(), hidden_ids=[], version=1)
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pytest tests/test_log_docking.py -v`
Expected: PASS (6 passed)

---

### Task 2: Layout JSON Persistence, Validation & Recovery

**Files:**
- Modify: `src/smartgit_ui/docking.py`
- Test: `tests/test_log_docking.py`

**Interfaces:**
- Consumes: `DockLayoutState`, `SplitNode`, `TabGroupNode`, `LOG_PANEL_ORDER`, `LOG_PANEL_SET`, `clamp_ratio`, `default_log_layout_state`
- Produces in `src/smartgit_ui/docking.py`:
  - `resolve_log_layout_path(explicit_path: Path | None = None) -> Path`
  - `layout_to_dict(state: DockLayoutState) -> dict[str, Any]`
  - `layout_from_dict(raw: Any) -> DockLayoutState`
  - `load_layout(path: Path | None = None) -> DockLayoutState`
  - `save_layout(state: DockLayoutState, path: Path | None = None) -> Path | None`

- [ ] **Step 1: Add failing persistence & recovery tests to `tests/test_log_docking.py`**

Append to `tests/test_log_docking.py`:

```python
import json
from pathlib import Path

from smartgit_ui.docking import (
    layout_from_dict,
    layout_to_dict,
    load_layout,
    resolve_log_layout_path,
    save_layout,
)


def test_layout_json_round_trip_and_atomic_save(tmp_path: Path) -> None:
    target = tmp_path / "nested" / "log_layout.json"
    state = default_log_layout_state()
    state.move_panel("graph", "changes", "center")
    state.hide_panel("comments")
    if isinstance(state.root, SplitNode):
        state.root.ratio = 0.71

    saved = save_layout(state, target)
    assert saved == target
    assert target.is_file()

    loaded = load_layout(target)
    assert loaded.hidden_ids == ["comments"]
    assert isinstance(loaded.root, SplitNode)
    assert abs(loaded.root.ratio - 0.71) < 1e-6
    changes_grp = loaded.find_tab_group("changes")
    assert changes_grp is not None
    assert changes_grp.panel_ids == ["changes", "graph"]
    assert changes_grp.active_id == "graph"


def test_load_layout_recovers_from_missing_corrupt_and_partial_files(tmp_path: Path) -> None:
    # Missing file -> default
    missing = load_layout(tmp_path / "does_not_exist.json")
    assert missing.hidden_ids == []
    assert len([p for g in missing.iter_tab_groups() for p in g.panel_ids]) == 7

    # Corrupt JSON -> default
    corrupt_path = tmp_path / "corrupt.json"
    corrupt_path.write_text("{not valid json", encoding="utf-8")
    recovered = load_layout(corrupt_path)
    assert recovered.hidden_ids == []
    assert len([p for g in recovered.iter_tab_groups() for p in g.panel_ids]) == 7

    # Wrong version -> default
    wrong_ver = layout_from_dict({"version": 99, "root": None, "hidden_ids": []})
    assert wrong_ver.hidden_ids == []
    assert len([p for g in wrong_ver.iter_tab_groups() for p in g.panel_ids]) == 7

    # Unknown, duplicate, and omitted panels -> normalized cleanly
    partial = layout_from_dict(
        {
            "version": 1,
            "root": {
                "type": "split",
                "orientation": "horizontal",
                "ratio": 0.4,
                "first": {
                    "type": "tabs",
                    "panel_ids": ["bogus", "graph", "graph"],
                    "active_id": "bogus",
                },
                "second": {
                    "type": "tabs",
                    "panel_ids": ["only_unknown"],
                    "active_id": "only_unknown",
                },
            },
            "hidden_ids": ["graph", "changes", "unknown_hidden"],
        }
    )
    assert partial.find_tab_group("graph") is not None
    assert "changes" in partial.hidden_ids
    # Every known panel absent from root & hidden_ids is added to hidden_ids
    visible = {p for g in partial.iter_tab_groups() for p in g.panel_ids}
    assert visible == {"graph"}
    assert set(partial.hidden_ids) == set(LOG_PANEL_ORDER) - {"graph"}


def test_resolve_log_layout_path_uses_env_override(tmp_path: Path) -> None:
    resolved = resolve_log_layout_path()
    assert resolved.parent == tmp_path
    assert resolved.name == "log_layout.json"
    explicit = tmp_path / "custom.json"
    assert resolve_log_layout_path(explicit) == explicit
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `pytest tests/test_log_docking.py -v`
Expected: FAIL with `ImportError: cannot import name 'layout_from_dict' from 'smartgit_ui.docking'`

- [ ] **Step 3: Implement serialization, validation, and atomic persistence in `src/smartgit_ui/docking.py`**

Add imports (`json`, `logging`, `os`, `tempfile`, `Path`, `Any`, `gi`, `GLib`) and persistence functions to `src/smartgit_ui/docking.py`:

```python
import json
import logging
import os
from pathlib import Path
import tempfile
from typing import Any, Literal, Union

import gi

gi.require_version("GLib", "2.0")
from gi.repository import GLib

_LOGGER = logging.getLogger(__name__)
```

And add these functions to `src/smartgit_ui/docking.py`:

```python
def resolve_log_layout_path(explicit_path: Path | None = None) -> Path:
    """Resolve the JSON persistence path for LogWindow layout state."""
    if explicit_path is not None:
        return Path(explicit_path)
    env_override = os.environ.get("SMARTGIT_UI_LOG_LAYOUT_PATH", "").strip()
    if env_override:
        return Path(env_override)
    return Path(GLib.get_user_config_dir()) / "smartgit-ui" / "log_layout.json"


def _node_to_dict(node: DockNode) -> dict[str, Any]:
    if isinstance(node, TabGroupNode):
        return {
            "type": "tabs",
            "panel_ids": list(node.panel_ids),
            "active_id": node.active_id,
        }
    return {
        "type": "split",
        "orientation": node.orientation,
        "ratio": round(node.ratio, 6),
        "first": _node_to_dict(node.first),
        "second": _node_to_dict(node.second),
    }


def layout_to_dict(state: DockLayoutState) -> dict[str, Any]:
    """Serialize a DockLayoutState into a JSON-compatible dictionary."""
    return {
        "version": 1,
        "root": _node_to_dict(state.root) if state.root is not None else None,
        "hidden_ids": list(state.hidden_ids),
    }


def _parse_node(raw: Any, seen: set[str]) -> DockNode | None:
    if not isinstance(raw, dict):
        raise ValueError("Layout node must be a dict")
    kind = raw.get("type")
    if kind == "tabs":
        raw_ids = raw.get("panel_ids")
        if not isinstance(raw_ids, list):
            raise ValueError("Tab node requires panel_ids list")
        cleaned: list[str] = []
        for pid in raw_ids:
            if isinstance(pid, str) and pid in LOG_PANEL_SET and pid not in seen:
                seen.add(pid)
                cleaned.append(pid)
        if not cleaned:
            return None
        active = raw.get("active_id")
        if not isinstance(active, str) or active not in cleaned:
            active = cleaned[0]
        return TabGroupNode(panel_ids=cleaned, active_id=active)

    if kind == "split":
        orient = raw.get("orientation")
        if orient not in {"horizontal", "vertical"}:
            raise ValueError(f"Invalid split orientation: {orient!r}")
        ratio_raw = raw.get("ratio", 0.5)
        if not isinstance(ratio_raw, (int, float)):
            raise ValueError(f"Invalid split ratio: {ratio_raw!r}")
        first = _parse_node(raw.get("first"), seen)
        second = _parse_node(raw.get("second"), seen)
        if first is None and second is None:
            return None
        if first is None:
            return second
        if second is None:
            return first
        return SplitNode(orientation=orient, ratio=clamp_ratio(float(ratio_raw)), first=first, second=second)

    raise ValueError(f"Unknown node type: {kind!r}")


def layout_from_dict(raw: Any) -> DockLayoutState:
    """Validate and deserialize raw JSON dict into DockLayoutState, falling back safely."""
    try:
        if not isinstance(raw, dict) or raw.get("version") != 1:
            raise ValueError("Invalid layout schema or version")
        seen: set[str] = set()
        raw_root = raw.get("root")
        root = None if raw_root is None else _parse_node(raw_root, seen)

        raw_hidden = raw.get("hidden_ids", [])
        if not isinstance(raw_hidden, list):
            raise ValueError("hidden_ids must be a list")
        hidden: list[str] = []
        for pid in raw_hidden:
            if isinstance(pid, str) and pid in LOG_PANEL_SET and pid not in seen:
                seen.add(pid)
                hidden.append(pid)

        # Ensure every known panel remains reachable via View -> Panels
        for pid in LOG_PANEL_ORDER:
            if pid not in seen:
                seen.add(pid)
                hidden.append(pid)

        return DockLayoutState(root=root, hidden_ids=hidden, version=1)
    except Exception as exc:
        _LOGGER.warning("Invalid LogWindow layout data (%s); falling back to default.", exc)
        return default_log_layout_state()


def load_layout(path: Path | None = None) -> DockLayoutState:
    """Load persisted LogWindow layout JSON or fall back cleanly to default."""
    target = resolve_log_layout_path(path)
    if not target.is_file():
        return default_log_layout_state()
    try:
        data = json.loads(target.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        _LOGGER.warning("Failed to read layout file %s (%s); using default.", target, exc)
        return default_log_layout_state()
    return layout_from_dict(data)


def save_layout(state: DockLayoutState, path: Path | None = None) -> Path | None:
    """Persist LogWindow layout JSON atomically; logs and returns None on OS errors."""
    target = resolve_log_layout_path(path)
    payload = json.dumps(layout_to_dict(state), indent=2)
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".log_layout_", suffix=".tmp", dir=str(target.parent))
        tmp_path = Path(tmp_name)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(payload)
            os.replace(tmp_path, target)
        except Exception:
            tmp_path.unlink(missing_ok=True)
            raise
        return target
    except OSError as exc:
        _LOGGER.warning("Unable to save LogWindow layout to %s: %s", target, exc)
        return None
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pytest tests/test_log_docking.py -v`
Expected: PASS (9 passed)

---

### Task 3: SmartGit Dark CSS Dock Rules & `main_log_window.ui` Menu + Panel IDs

**Files:**
- Modify: `styles/smartgit-dark.css:840-849`
- Modify: `ui/main_log_window.ui:18-24,305-755`
- Modify: `tests/test_ui_xml_validation.py:55-69`

**Interfaces:**
- Produces in `ui/main_log_window.ui`:
  - `log_menu_model` `View` submenu with `<section><attribute name="label">Panels</attribute>...` bound to `win.panel_repositories`, `win.panel_branches`, `win.panel_graph`, `win.panel_commit`, `win.panel_files`, `win.panel_comments`, `win.panel_changes`, and `win.reset_layout`.
  - Deterministic IDs: `log_workspace_paned`, `log_panel_repositories`, `log_panel_branches`, `log_panel_graph`, `log_graph_toolbar`, `log_graph_title_label`, `log_panel_commit`, `log_panel_files`, `log_panel_comments`, `log_panel_changes`, `log_changes_toolbar`, `log_changes_title_label`.
- Produces in `styles/smartgit-dark.css`:
  - `.sg-dock-frame`, `.sg-dock-tabbar`, `.sg-dock-tab`, `.sg-dock-tab.active`, `.sg-dock-tab-close`, `.sg-dock-subtoolbar`, `.sg-dock-drop-preview`, `.sg-dock-empty-state`.

- [ ] **Step 1: Add failing `EXPECTED_UI_IDS` entries in `tests/test_ui_xml_validation.py`**

Update `EXPECTED_UI_IDS["main_log_window.ui"]` in `tests/test_ui_xml_validation.py:55-69`:

```python
    "main_log_window.ui": {
        "log_window": Gtk.ApplicationWindow,
        "log_menubar": Gtk.PopoverMenuBar,
        "log_workspace_paned": Gtk.Paned,
        "log_panel_repositories": Gtk.Box,
        "log_panel_branches": Gtk.Box,
        "log_panel_graph": Gtk.Box,
        "log_graph_toolbar": Gtk.Box,
        "log_graph_title_label": Gtk.Label,
        "log_panel_commit": Gtk.Box,
        "log_panel_files": Gtk.Box,
        "log_panel_comments": Gtk.ScrolledWindow,
        "log_panel_changes": Gtk.Box,
        "log_changes_toolbar": Gtk.Box,
        "log_changes_title_label": Gtk.Label,
        "log_repos_list": Gtk.ListBox,
        "log_branches_list": Gtk.ListBox,
        "log_graph_filter_entry": Gtk.SearchEntry,
        "log_graph_canvas": Gtk.DrawingArea,
        "log_commit_header": Gtk.Box,
        "log_right_notebook": Gtk.Notebook,
        "log_files_list": Gtk.ListBox,
        "log_comments_list": Gtk.ListBox,
        "log_diff_left": Gtk.TextView,
        "log_diff_right": Gtk.TextView,
        "log_diff_ribbon": Gtk.DrawingArea,
    },
```

- [ ] **Step 2: Run XML validation test to verify it fails**

Run: `pytest "tests/test_ui_xml_validation.py" -k "main_log_window" -v`
Expected: FAIL with missing required object ID `'log_workspace_paned'`

- [ ] **Step 3: Add dock CSS classes to `styles/smartgit-dark.css` and update `ui/main_log_window.ui`**

Append dock styles to the end of `styles/smartgit-dark.css`:

```css
/* Dockable LogWindow Frames, Draggable Tabs & Drop Preview */
.sg-dock-frame {
    background-color: @sg_bg_app;
    border: 1px solid @sg_border_subtle;
}

.sg-dock-tabbar {
    background-color: @sg_bg_toolbar;
    border-bottom: 1px solid @sg_border_subtle;
    min-height: 28px;
    padding: 0 2px;
}

.sg-dock-tab {
    background-color: transparent;
    background-image: none;
    color: @sg_text_secondary;
    border-right: 1px solid @sg_border_subtle;
    border-bottom: 2px solid transparent;
    padding: 2px 6px 2px 10px;
    min-height: 26px;
    font-size: 12px;
}

.sg-dock-tab:hover {
    background-color: @sg_hover_bg;
    color: @sg_text_primary;
}

.sg-dock-tab.active {
    background-color: @sg_bg_titlebar;
    color: @sg_text_primary;
    border-bottom: 2px solid @sg_accent_primary;
    font-weight: 600;
}

.sg-dock-tab-close,
button.sg-dock-tab-close {
    background-color: transparent;
    background-image: none;
    border: 1px solid transparent;
    border-radius: 3px;
    color: @sg_text_muted;
    min-width: 18px;
    min-height: 18px;
    padding: 0 2px;
}

.sg-dock-tab-close:hover,
button.sg-dock-tab-close:hover {
    background-color: @sg_hover_bg;
    color: @sg_text_primary;
    border-color: @sg_border_control;
}

.sg-dock-subtoolbar {
    min-height: 30px;
    padding: 3px 6px;
}

.sg-dock-drop-preview {
    background-color: rgba(43, 114, 214, 0.24);
    border: 2px solid @sg_accent_border;
    border-radius: 3px;
}

.sg-dock-empty-state {
    background-color: @sg_bg_recessed;
    color: @sg_text_secondary;
    padding: 24px;
}
```

Update `ui/main_log_window.ui`:
1. Replace the `View` submenu (lines 18-22) with:

```xml
    <submenu>
      <attribute name="label">View</attribute>
      <item><attribute name="label">Show Recyclable Commits</attribute><attribute name="action">app.show_recyclable</attribute></item>
      <item><attribute name="label">Show Auxiliary Lanes</attribute><attribute name="action">app.show_aux</attribute></item>
      <section>
        <attribute name="label">Panels</attribute>
        <item><attribute name="label">Repositories</attribute><attribute name="action">win.panel_repositories</attribute></item>
        <item><attribute name="label">Branches</attribute><attribute name="action">win.panel_branches</attribute></item>
        <item><attribute name="label">Graph</attribute><attribute name="action">win.panel_graph</attribute></item>
        <item><attribute name="label">Commit</attribute><attribute name="action">win.panel_commit</attribute></item>
        <item><attribute name="label">Files</attribute><attribute name="action">win.panel_files</attribute></item>
        <item><attribute name="label">Comments</attribute><attribute name="action">win.panel_comments</attribute></item>
        <item><attribute name="label">Changes</attribute><attribute name="action">win.panel_changes</attribute></item>
      </section>
      <section>
        <item><attribute name="label">Reset Layout</attribute><attribute name="action">win.reset_layout</attribute></item>
      </section>
    </submenu>
```

2. Add the deterministic `id` attributes on the existing elements in `ui/main_log_window.ui` (leaving all properties and hierarchy intact so standalone `.ui` geometry tests stay identical):
- Line 306: `<object class="GtkPaned" id="log_workspace_paned">`
- Line 338: `<object class="GtkBox" id="log_panel_repositories">`
- Line 387: `<object class="GtkBox" id="log_panel_branches">`
- Line 463: `<object class="GtkBox" id="log_panel_graph">`
- Line 467: `<object class="GtkBox" id="log_graph_toolbar">`
- Line 470: `<object class="GtkLabel" id="log_graph_title_label"><property name="label">Graph</property></object>`
- Line 536: `<object class="GtkBox" id="log_panel_commit">`
- Line 589: `<object class="GtkBox" id="log_panel_files">`
- Line 645: `<object class="GtkScrolledWindow" id="log_panel_comments">`
- Line 679: `<object class="GtkBox" id="log_panel_changes">`
- Line 683: `<object class="GtkBox" id="log_changes_toolbar">`
- Line 686: `<object class="GtkLabel" id="log_changes_title_label"><property name="label">Changes of propulsion.html (Modified)</property></object>`

- [ ] **Step 4: Run CSS, XML, and `gtk4-builder-tool` checks**

Run: `pytest tests/test_theme_and_icons.py tests/test_ui_xml_validation.py -v && gtk4-builder-tool validate ui/*.ui`
Expected: PASS across all tests and zero `gtk4-builder-tool` errors.

---

### Task 4: GTK 4 `DockFrame` & `DockWorkspace` Widget Engine

**Files:**
- Modify: `src/smartgit_ui/docking.py`
- Test: `tests/test_log_docking.py`

**Interfaces:**
- Consumes: `DockLayoutState`, `DockNode`, `SplitNode`, `TabGroupNode`, `DropZone`, `clamp_ratio`, `compute_drop_zone`, `load_layout`, `save_layout`, `resolve_log_layout_path`
- Produces in `src/smartgit_ui/docking.py`:
  - `@dataclass(frozen=True) class PanelSpec(panel_id: str, title: str, widget: Gtk.Widget)`
  - `class DockFrame(Gtk.Box)`: tab strip (`.sg-dock-tabbar`) + `Gtk.Stack`, drag sources on tabs, drop targets on tab bar and body
  - `class DockWorkspace(Gtk.Overlay)`:
    - `__init__(self, panels: Sequence[PanelSpec], layout_path: Path | None = None, on_visibility_change: Callable[[str, bool], None] | None = None)`
    - `state: DockLayoutState`
    - `frames: list[DockFrame]`
    - `find_frame_for_panel(panel_id: str) -> DockFrame | None`
    - `move_panel(panel_id: str, target_panel_id: str, zone: DropZone, insert_index: int | None = None) -> bool`
    - `activate_tab(panel_id: str) -> bool`
    - `hide_panel(panel_id: str) -> bool`
    - `show_panel(panel_id: str) -> bool`
    - `set_panel_visible(panel_id: str, visible: bool) -> bool`
    - `reset_layout() -> None`
    - `flush_save() -> None`
    - `install_window_actions(window: Gtk.ApplicationWindow) -> dict[str, Gio.SimpleAction]`

- [ ] **Step 1: Add failing GTK `DockWorkspace` widget tests to `tests/test_log_docking.py`**

Append to `tests/test_log_docking.py`:

```python
import gi

gi.require_version("Gtk", "4.0")
from gi.repository import GLib, Gtk

from smartgit_ui.docking import DockWorkspace, PanelSpec


def _make_dummy_panels() -> list[PanelSpec]:
    return [
        PanelSpec(panel_id=pid, title=pid.title(), widget=Gtk.Label(label=pid))
        for pid in LOG_PANEL_ORDER
    ]


def _drain(win: Gtk.Window) -> None:
    ctx = GLib.MainContext.default()
    for _ in range(12):
        while ctx.pending():
            ctx.iteration(False)
        win.present()


def test_dock_workspace_builds_reparents_and_persists_without_widget_loss(tmp_path: Path) -> None:
    layout_file = tmp_path / "ws_layout.json"
    panels = _make_dummy_panels()
    ws = DockWorkspace(panels, layout_path=layout_file)

    win = Gtk.Window(default_width=1200, default_height=800)
    win.set_child(ws)
    _drain(win)

    try:
        files_frame = ws.find_frame_for_panel("files")
        comments_frame = ws.find_frame_for_panel("comments")
        assert files_frame is not None and files_frame is comments_frame
        assert ws.find_frame_for_panel("graph") is not files_frame

        # Stack graph into changes and split commit left of graph (after moving commit)
        assert ws.move_panel("graph", "changes", "center") is True
        assert ws.find_frame_for_panel("graph") is ws.find_frame_for_panel("changes")
        assert ws.move_panel("commit", "changes", "left") is True
        assert ws.find_frame_for_panel("commit") is not ws.find_frame_for_panel("changes")

        # Hide all -> empty state visible, then restore via reset_layout
        for pid in LOG_PANEL_ORDER:
            assert ws.hide_panel(pid) is True
        assert ws.empty_state.get_visible() is True
        ws.reset_layout()
        assert ws.empty_state.get_visible() is False

        # Hide branches, flush to disk, verify reloaded workspace matches
        assert ws.hide_panel("branches") is True
        assert ws.move_panel("commit", "files", "center") is True
        ws.flush_save()
    finally:
        win.close()

    ws2 = DockWorkspace(_make_dummy_panels(), layout_path=layout_file)
    assert ws2.find_frame_for_panel("branches") is None
    assert ws2.find_frame_for_panel("commit") is ws2.find_frame_for_panel("files")
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/test_log_docking.py::test_dock_workspace_builds_reparents_and_persists_without_widget_loss -v`
Expected: FAIL with `ImportError: cannot import name 'DockWorkspace' from 'smartgit_ui.docking'`

- [ ] **Step 3: Implement `PanelSpec`, `DockFrame`, and `DockWorkspace` in `src/smartgit_ui/docking.py`**

Add GTK 4 / Gdk / Gio / GObject / Graphene imports to `src/smartgit_ui/docking.py`:

```python
from typing import Any, Callable, Literal, Sequence, Union

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("Gio", "2.0")
gi.require_version("Graphene", "1.0")
from gi.repository import Gdk, Gio, GLib, GObject, Graphene, Gtk
```

And append `PanelSpec`, `DockFrame`, and `DockWorkspace` to `src/smartgit_ui/docking.py`:

```python
@dataclass(frozen=True)
class PanelSpec:
    """Descriptor tying a panel ID and tab title to its live GTK content widget."""

    panel_id: str
    title: str
    widget: Gtk.Widget


class DockFrame(Gtk.Box):
    """Tabbed container frame holding one or more PanelSpec widgets."""

    def __init__(self, workspace: DockWorkspace, node: TabGroupNode) -> None:
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.workspace = workspace
        self.node = node
        self.add_css_class("sg-dock-frame")
        self.set_hexpand(True)
        self.set_vexpand(True)

        self.tab_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        self.tab_bar.add_css_class("sg-dock-tabbar")
        self.append(self.tab_bar)

        self.stack = Gtk.Stack()
        self.stack.set_hexpand(True)
        self.stack.set_vexpand(True)
        self.stack.set_transition_type(Gtk.StackTransitionType.NONE)
        self.append(self.stack)

        self._tab_widgets: dict[str, Gtk.Box] = {}
        self._build_tabs_and_pages()
        self._install_drop_targets()

    def _build_tabs_and_pages(self) -> None:
        for pid in self.node.panel_ids:
            spec = self.workspace.panel_specs[pid]
            widget = spec.widget
            parent = widget.get_parent()
            if isinstance(parent, Gtk.Stack):
                parent.remove(widget)
            elif parent is not None and hasattr(parent, "remove"):
                parent.remove(widget)
            self.stack.add_named(widget, pid)

            tab = self._create_tab_widget(spec, active=(pid == self.node.active_id))
            self._tab_widgets[pid] = tab
            self.tab_bar.append(tab)

        spacer = Gtk.Box()
        spacer.set_hexpand(True)
        self.tab_bar.append(spacer)
        self.stack.set_visible_child_name(self.node.active_id)

    def _create_tab_widget(self, spec: PanelSpec, active: bool) -> Gtk.Box:
        pid = spec.panel_id
        tab = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
        tab.add_css_class("sg-dock-tab")
        if active:
            tab.add_css_class("active")

        lbl = Gtk.Label(label=spec.title)
        lbl.set_xalign(0.0)
        tab.append(lbl)

        close_btn = Gtk.Button()
        close_btn.add_css_class("sg-dock-tab-close")
        close_btn.set_has_frame(False)
        close_btn.set_focusable(False)
        close_btn.set_tooltip_text(f"Hide {spec.title}")
        close_img = Gtk.Image.new_from_icon_name("window-close-symbolic")
        close_img.set_pixel_size(12)
        close_btn.set_child(close_img)
        close_btn.connect("clicked", lambda _btn, p=pid: self.workspace.hide_panel(p))
        tab.append(close_btn)

        click = Gtk.GestureClick()
        click.connect("pressed", lambda _g, _n, _x, _y, p=pid: self.workspace.activate_tab(p))
        tab.add_controller(click)

        drag = Gtk.DragSource()
        drag.set_actions(Gdk.DragAction.MOVE)
        drag.connect("prepare", lambda _s, _x, _y, p=pid: self.workspace._prepare_drag(p))
        drag.connect("drag-begin", lambda _s, _d, p=pid: self.workspace._on_drag_begin(p))
        drag.connect("drag-end", lambda _s, _d, _del: self.workspace._on_drag_end())
        drag.connect("drag-cancel", lambda _s, _d, _r: self.workspace._on_drag_end())
        tab.add_controller(drag)

        tab_drop = Gtk.DropTarget.new(str, Gdk.DragAction.MOVE)
        tab_drop.connect("enter", lambda _dt, _x, _y, p=pid: self._on_tab_hover(p))
        tab_drop.connect("motion", lambda _dt, _x, _y, p=pid: self._on_tab_hover(p))
        tab_drop.connect("leave", lambda _dt: self.workspace.clear_drop_preview())
        tab_drop.connect("drop", lambda _dt, val, _x, _y, p=pid: self._on_tab_drop(val, p))
        tab.add_controller(tab_drop)

        return tab

    def _on_tab_hover(self, target_pid: str) -> Gdk.DragAction:
        drag_pid = self.workspace.active_drag_panel_id
        if drag_pid is None:
            return Gdk.DragAction(0)
        self.workspace.show_drop_preview(self.tab_bar, "center")
        return Gdk.DragAction.MOVE

    def _on_tab_drop(self, value: Any, target_pid: str) -> bool:
        self.workspace.clear_drop_preview()
        if not isinstance(value, str) or value not in self.workspace.panel_specs:
            return False
        idx = self.node.panel_ids.index(target_pid)
        return self.workspace.move_panel(value, target_pid, "center", insert_index=idx)

    def _install_drop_targets(self) -> None:
        bar_drop = Gtk.DropTarget.new(str, Gdk.DragAction.MOVE)
        bar_drop.connect("enter", lambda _dt, _x, _y: self._on_bar_hover())
        bar_drop.connect("motion", lambda _dt, _x, _y: self._on_bar_hover())
        bar_drop.connect("leave", lambda _dt: self.workspace.clear_drop_preview())
        bar_drop.connect("drop", lambda _dt, val, _x, _y: self._on_bar_drop(val))
        self.tab_bar.add_controller(bar_drop)

        body_drop = Gtk.DropTarget.new(str, Gdk.DragAction.MOVE)
        body_drop.connect("enter", lambda _dt, x, y: self._on_body_hover(x, y))
        body_drop.connect("motion", lambda _dt, x, y: self._on_body_hover(x, y))
        body_drop.connect("leave", lambda _dt: self.workspace.clear_drop_preview())
        body_drop.connect("drop", lambda _dt, val, x, y: self._on_body_drop(val, x, y))
        self.stack.add_controller(body_drop)

    def _on_bar_hover(self) -> Gdk.DragAction:
        if self.workspace.active_drag_panel_id is None:
            return Gdk.DragAction(0)
        self.workspace.show_drop_preview(self.tab_bar, "center")
        return Gdk.DragAction.MOVE

    def _on_bar_drop(self, value: Any) -> bool:
        self.workspace.clear_drop_preview()
        if not isinstance(value, str) or value not in self.workspace.panel_specs:
            return False
        target_pid = self.node.active_id
        return self.workspace.move_panel(value, target_pid, "center")

    def _on_body_hover(self, x: float, y: float) -> Gdk.DragAction:
        drag_pid = self.workspace.active_drag_panel_id
        if drag_pid is None:
            return Gdk.DragAction(0)
        if drag_pid in self.node.panel_ids and len(self.node.panel_ids) == 1:
            self.workspace.clear_drop_preview()
            return Gdk.DragAction(0)
        zone = compute_drop_zone(self.stack.get_width(), self.stack.get_height(), x, y)
        self.workspace.show_drop_preview(self.stack, zone)
        return Gdk.DragAction.MOVE

    def _on_body_drop(self, value: Any, x: float, y: float) -> bool:
        self.workspace.clear_drop_preview()
        if not isinstance(value, str) or value not in self.workspace.panel_specs:
            return False
        zone = compute_drop_zone(self.stack.get_width(), self.stack.get_height(), x, y)
        return self.workspace.move_panel(value, self.node.active_id, zone)

    def set_active_tab(self, panel_id: str) -> None:
        if panel_id not in self._tab_widgets:
            return
        self.stack.set_visible_child_name(panel_id)
        for pid, tab in self._tab_widgets.items():
            if pid == panel_id:
                tab.add_css_class("active")
            else:
                tab.remove_css_class("active")

    def detach_all_panel_widgets(self) -> None:
        for pid in list(self.node.panel_ids):
            widget = self.workspace.panel_specs[pid].widget
            if widget.get_parent() is self.stack:
                self.stack.remove(widget)


class DockWorkspace(Gtk.Overlay):
    """Top-level dockable workspace rendering a DockLayoutState inside a Gtk.Overlay."""

    def __init__(
        self,
        panels: Sequence[PanelSpec],
        layout_path: Path | None = None,
        on_visibility_change: Callable[[str, bool], None] | None = None,
    ) -> None:
        super().__init__()
        self.set_hexpand(True)
        self.set_vexpand(True)

        self.panel_specs: dict[str, PanelSpec] = {spec.panel_id: spec for spec in panels}
        self.layout_path: Path = resolve_log_layout_path(layout_path)
        self.state: DockLayoutState = load_layout(self.layout_path)
        self._on_visibility_change = on_visibility_change

        self.frames: list[DockFrame] = []
        self._panel_frames: dict[str, DockFrame] = {}
        self._actions: dict[str, Gio.SimpleAction] = {}
        self._syncing_actions = False
        self._save_timer_id: int | None = None
        self.active_drag_panel_id: str | None = None

        self._container = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        self._container.set_hexpand(True)
        self._container.set_vexpand(True)
        self.set_child(self._container)

        self.empty_state = self._build_empty_state()

        self._preview_layer = Gtk.Fixed()
        self._preview_layer.set_hexpand(True)
        self._preview_layer.set_vexpand(True)
        self._preview_layer.set_can_target(False)
        self._preview_box = Gtk.Box()
        self._preview_box.add_css_class("sg-dock-drop-preview")
        self._preview_box.set_can_target(False)
        self._preview_box.set_visible(False)
        self._preview_layer.put(self._preview_box, 0.0, 0.0)
        self.add_overlay(self._preview_layer)
        self.set_measure_overlay(self._preview_layer, False)

        self.rebuild()

    def _build_empty_state(self) -> Gtk.Box:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        box.add_css_class("sg-dock-empty-state")
        box.set_hexpand(True)
        box.set_vexpand(True)
        box.set_halign(Gtk.Align.CENTER)
        box.set_valign(Gtk.Align.CENTER)

        title = Gtk.Label(label="All Log panels are hidden")
        title.add_css_class("sg-muted")
        box.append(title)

        btn = Gtk.Button(label="Restore Default Layout")
        btn.add_css_class("sg-primary-btn")
        btn.connect("clicked", lambda _b: self.reset_layout())
        box.append(btn)
        return box

    def _prepare_drag(self, panel_id: str) -> Gdk.ContentProvider:
        self.active_drag_panel_id = panel_id
        return Gdk.ContentProvider.new_for_value(GObject.Value(str, panel_id))

    def _on_drag_begin(self, panel_id: str) -> None:
        self.active_drag_panel_id = panel_id

    def _on_drag_end(self) -> None:
        self.active_drag_panel_id = None
        self.clear_drop_preview()

    def show_drop_preview(self, target_widget: Gtk.Widget, zone: DropZone) -> None:
        w = target_widget.get_width()
        h = target_widget.get_height()
        if w <= 0 or h <= 0:
            return
        pt = Graphene.Point()
        pt.init(0.0, 0.0)
        ok, origin = target_widget.compute_point(self, pt)
        if not ok:
            return
        rx, ry, rw, rh = origin.x, origin.y, float(w), float(h)
        if zone == "left":
            rw *= 0.5
        elif zone == "right":
            rx += rw * 0.5
            rw *= 0.5
        elif zone == "top":
            rh *= 0.5
        elif zone == "bottom":
            ry += rh * 0.5
            rh *= 0.5
        self._preview_layer.move(self._preview_box, max(0.0, rx), max(0.0, ry))
        self._preview_box.set_size_request(max(12, int(rw)), max(12, int(rh)))
        self._preview_box.set_visible(True)

    def clear_drop_preview(self) -> None:
        self._preview_box.set_visible(False)

    def rebuild(self) -> None:
        for frame in self.frames:
            frame.detach_all_panel_widgets()
        self.frames.clear()
        self._panel_frames.clear()

        child = self._container.get_first_child()
        while child is not None:
            nxt = child.get_next_sibling()
            self._container.remove(child)
            child = nxt

        if self.state.root is None:
            self.empty_state.set_visible(True)
            self._container.append(self.empty_state)
        else:
            self.empty_state.set_visible(False)
            self._container.append(self._build_node(self.state.root))

        self._sync_action_states()

    def _build_node(self, node: DockNode) -> Gtk.Widget:
        if isinstance(node, TabGroupNode):
            frame = DockFrame(self, node)
            self.frames.append(frame)
            for pid in node.panel_ids:
                self._panel_frames[pid] = frame
            return frame

        gtk_orient = (
            Gtk.Orientation.HORIZONTAL
            if node.orientation == "horizontal"
            else Gtk.Orientation.VERTICAL
        )
        paned = Gtk.Paned(orientation=gtk_orient)
        paned.set_hexpand(True)
        paned.set_vexpand(True)
        paned.set_resize_start_child(True)
        paned.set_shrink_start_child(False)
        paned.set_resize_end_child(True)
        paned.set_shrink_end_child(False)
        paned.set_start_child(self._build_node(node.first))
        paned.set_end_child(self._build_node(node.second))

        applying_ratio = False
        has_initial_span = False

        def _span() -> int:
            return paned.get_width() if gtk_orient == Gtk.Orientation.HORIZONTAL else paned.get_height()

        def _apply_ratio() -> None:
            nonlocal applying_ratio, has_initial_span
            span = _span()
            if span <= 40:
                return
            applying_ratio = True
            try:
                paned.set_position(max(24, min(span - 24, int(round(span * node.ratio)))))
                has_initial_span = True
            finally:
                applying_ratio = False

        def _on_span_changed(_w: Gtk.Widget, _pspec: GObject.ParamSpec) -> None:
            if not has_initial_span:
                _apply_ratio()

        def _on_pos_changed(_w: Gtk.Widget, _pspec: GObject.ParamSpec) -> None:
            if applying_ratio or not has_initial_span:
                return
            span = _span()
            if span > 40:
                node.ratio = clamp_ratio(paned.get_position() / float(span))
                self.schedule_save()

        prop_name = "width" if gtk_orient == Gtk.Orientation.HORIZONTAL else "height"
        paned.connect(f"notify::{prop_name}", _on_span_changed)
        paned.connect("notify::position", _on_pos_changed)
        return paned

    def find_frame_for_panel(self, panel_id: str) -> DockFrame | None:
        return self._panel_frames.get(panel_id)

    def activate_tab(self, panel_id: str) -> bool:
        changed = self.state.activate_tab(panel_id)
        frame = self.find_frame_for_panel(panel_id)
        if frame is not None:
            frame.set_active_tab(panel_id)
        if changed:
            self.schedule_save()
        return changed

    def move_panel(
        self,
        panel_id: str,
        target_panel_id: str,
        zone: DropZone,
        insert_index: int | None = None,
    ) -> bool:
        if not self.state.move_panel(panel_id, target_panel_id, zone, insert_index):
            return False
        self.rebuild()
        self.schedule_save()
        return True

    def hide_panel(self, panel_id: str) -> bool:
        if not self.state.hide_panel(panel_id):
            return False
        self.rebuild()
        self.schedule_save()
        if self._on_visibility_change is not None:
            self._on_visibility_change(panel_id, False)
        return True

    def show_panel(self, panel_id: str) -> bool:
        if not self.state.show_panel(panel_id):
            return False
        self.rebuild()
        self.schedule_save()
        if self._on_visibility_change is not None:
            self._on_visibility_change(panel_id, True)
        return True

    def set_panel_visible(self, panel_id: str, visible: bool) -> bool:
        return self.show_panel(panel_id) if visible else self.hide_panel(panel_id)

    def reset_layout(self) -> None:
        self.state.reset()
        self.rebuild()
        self.schedule_save()
        if self._on_visibility_change is not None:
            for pid in self.panel_specs:
                self._on_visibility_change(pid, True)

    def schedule_save(self, delay_ms: int = 250) -> None:
        if self._save_timer_id is not None:
            GLib.source_remove(self._save_timer_id)
            self._save_timer_id = None

        def _fire() -> bool:
            self._save_timer_id = None
            save_layout(self.state, self.layout_path)
            return False

        self._save_timer_id = GLib.timeout_add(delay_ms, _fire)

    def flush_save(self) -> None:
        if self._save_timer_id is not None:
            GLib.source_remove(self._save_timer_id)
            self._save_timer_id = None
        save_layout(self.state, self.layout_path)

    def _sync_action_states(self) -> None:
        if not self._actions:
            return
        self._syncing_actions = True
        try:
            for pid, action in self._actions.items():
                action.set_state(GLib.Variant.new_boolean(self.state.is_visible(pid)))
        finally:
            self._syncing_actions = False

    def install_window_actions(self, window: Gtk.ApplicationWindow) -> dict[str, Gio.SimpleAction]:
        """Register stateful win.panel_<id> and win.reset_layout actions on log_window."""
        actions: dict[str, Gio.SimpleAction] = {}
        for pid in self.panel_specs:
            action = Gio.SimpleAction.new_stateful(
                f"panel_{pid}",
                None,
                GLib.Variant.new_boolean(self.state.is_visible(pid)),
            )

            def _on_activate(act: Gio.SimpleAction, _param: GLib.Variant | None) -> None:
                cur = act.get_state()
                next_val = not bool(cur.get_boolean()) if cur is not None else True
                act.change_state(GLib.Variant.new_boolean(next_val))

            def _on_change(act: Gio.SimpleAction, value: GLib.Variant, p: str = pid) -> None:
                target = bool(value.get_boolean())
                act.set_state(GLib.Variant.new_boolean(target))
                if self._syncing_actions:
                    return
                self.set_panel_visible(p, target)

            action.connect("activate", _on_activate)
            action.connect("change-state", _on_change)
            window.add_action(action)
            actions[pid] = action

        reset_action = Gio.SimpleAction.new("reset_layout", None)
        reset_action.connect("activate", lambda _a, _v: self.reset_layout())
        window.add_action(reset_action)

        self._actions = actions
        self._sync_action_states()
        return actions
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `pytest tests/test_log_docking.py -v`
Expected: PASS (10 passed)

---

### Task 5: Wire `DockWorkspace` into `_configure_log_window()` & End-to-End Verification

**Files:**
- Modify: `src/smartgit_ui/window_loader.py:1135-1176,1892-1894`
- Modify: `tests/test_log_docking.py`

**Interfaces:**
- Consumes: `DockWorkspace`, `PanelSpec` from `smartgit_ui.docking`
- Produces:
  - `_configure_log_window(builder: Gtk.Builder, window: Gtk.Window | None = None, layout_path: Path | None = None) -> DockWorkspace | None`
  - `window._sg_dock_workspace: DockWorkspace` when `build_screen("log_window")` runs

- [ ] **Step 1: Add failing end-to-end `log_window` integration tests to `tests/test_log_docking.py`**

Append to `tests/test_log_docking.py`:

```python
from smartgit_ui.docking import LOG_PANEL_ORDER
from smartgit_ui.window_loader import build_screen, render_widget_to_png


def test_log_window_docking_actions_persistence_and_snapshot(tmp_path: Path) -> None:
    win = build_screen("log_window")
    try:
        ws = getattr(win, "_sg_dock_workspace", None)
        assert isinstance(ws, DockWorkspace)
        assert ws.layout_path.name == "log_layout.json"

        builder = win._sg_builder  # type: ignore[attr-defined]
        assert builder.get_object("log_graph_canvas").get_parent() is not None
        assert builder.get_object("log_diff_left").get_parent() is not None

        files_frame = ws.find_frame_for_panel("files")
        comments_frame = ws.find_frame_for_panel("comments")
        assert files_frame is not None and files_frame is comments_frame

        # Verify View -> Panels stateful actions & Reset Layout work
        win.activate_action("panel_branches", None)
        assert ws.find_frame_for_panel("branches") is None
        win.activate_action("panel_branches", None)
        assert ws.find_frame_for_panel("branches") is not None

        # Stack Graph with Changes and split Commit left of Changes
        assert ws.move_panel("graph", "changes", "center") is True
        assert ws.find_frame_for_panel("graph") is ws.find_frame_for_panel("changes")
        assert ws.move_panel("commit", "changes", "left") is True

        png_out = tmp_path / "log_window_docked.png"
        render_widget_to_png(win, png_out)
        assert png_out.is_file() and png_out.stat().st_size > 4096

        ws.flush_save()
    finally:
        win.close()

    # Re-open a fresh log_window and assert persisted layout reloaded
    win2 = build_screen("log_window")
    try:
        ws2 = win2._sg_dock_workspace  # type: ignore[attr-defined]
        assert ws2.find_frame_for_panel("graph") is ws2.find_frame_for_panel("changes")
        assert ws2.find_frame_for_panel("commit") is not ws2.find_frame_for_panel("changes")
        win2.activate_action("reset_layout", None)
        assert ws2.find_frame_for_panel("graph") is not ws2.find_frame_for_panel("changes")
        assert sorted(p for g in ws2.state.iter_tab_groups() for p in g.panel_ids) == sorted(LOG_PANEL_ORDER)
    finally:
        win2.close()
```

- [ ] **Step 2: Run integration test to verify it fails**

Run: `pytest tests/test_log_docking.py::test_log_window_docking_actions_persistence_and_snapshot -v`
Expected: FAIL with `AssertionError` (`_sg_dock_workspace` is `None`)

- [ ] **Step 3: Implement `_configure_log_window` docking integration in `src/smartgit_ui/window_loader.py`**

Import `DockWorkspace` and `PanelSpec` at the top of `src/smartgit_ui/window_loader.py`:

```python
from smartgit_ui.docking import DockWorkspace, PanelSpec
```

Update `_configure_log_window` (`window_loader.py:1135-1176`) and its call in `build_screen` (`window_loader.py:1892-1894`):

```python
def _detach_from_parent(widget: Gtk.Widget) -> None:
    parent = widget.get_parent()
    if parent is None:
        return
    if isinstance(parent, Gtk.Paned):
        if parent.get_start_child() is widget:
            parent.set_start_child(None)
        elif parent.get_end_child() is widget:
            parent.set_end_child(None)
    elif isinstance(parent, Gtk.Notebook):
        page_num = parent.page_num(widget)
        if page_num >= 0:
            parent.remove_page(page_num)
    elif hasattr(parent, "remove"):
        parent.remove(widget)


def _strip_simple_header(panel_box: Gtk.Widget) -> None:
    first = panel_box.get_first_child()
    if isinstance(first, Gtk.Box) and first.has_css_class("sg-panel-header") and hasattr(panel_box, "remove"):
        panel_box.remove(first)


def _configure_log_window(
    builder: Gtk.Builder,
    window: Gtk.Window | None = None,
    layout_path: Path | None = None,
) -> DockWorkspace | None:
    _populate_repo_list(builder.get_object("log_repos_list"), REPOSITORIES[:4], selected_id="features-odyssey")
    _populate_branch_rows_with_swatches(
        builder.get_object("log_branches_list"),
        BRANCH_TREE["Local Branches"],
        with_checkboxes=True,
        extra_rows=[("Recyclable Commits (2)", None, False)],
    )
    _bind_drawing_area(builder, "log_graph_canvas", draw_commit_graph, GRAPH_COMMITS)
    _populate_commit_header(builder.get_object("log_commit_header"), GRAPH_COMMITS[0], include_refs=False)

    log_files = builder.get_object("log_files_list")
    if isinstance(log_files, Gtk.ListBox):
        _clear_listbox(log_files)
        for idx, finfo in enumerate(GRAPH_COMMITS[0]["files"]):
            log_files.append(_make_file_row(finfo, state_width=74, alt=(idx % 2 == 1)))
        _select_row(log_files, 0)

    comments_list = builder.get_object("log_comments_list")
    if isinstance(comments_list, Gtk.ListBox):
        _clear_listbox(comments_list)
        for title_txt, body_txt in (
            (
                "PR #419 · Review Comment (Maya Singh)",
                "Verified Ctrl+Shift+P shortcut aria-hint on HIL console bench.",
            ),
            (
                "PR #419 · CI Gate (Odyssey HIL Bench)",
                "All 14 keyboard shortcut checks and throttle step transitions passed.",
            ),
        ):
            row = Gtk.ListBoxRow()
            col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
            col.append(_make_label(title_txt))
            col.append(_make_label(body_txt, css_class="sg-muted", wrap=True))
            row.set_child(col)
            comments_list.append(row)

    _populate_diff_side(builder.get_object("log_diff_left"), PROPULSION_DIFF_LEFT, PROPULSION_DIFF_RIGHT, is_right_side=False)
    _populate_diff_side(builder.get_object("log_diff_right"), PROPULSION_DIFF_RIGHT, PROPULSION_DIFF_LEFT, is_right_side=True)
    _bind_drawing_area(builder, "log_diff_ribbon", draw_diff_ribbons, _PROPULSION_RIBBONS)

    workspace_paned = builder.get_object("log_workspace_paned")
    if not isinstance(workspace_paned, Gtk.Paned):
        return None
    main_vbox = workspace_paned.get_parent()
    if not isinstance(main_vbox, Gtk.Box):
        return None

    panel_specs_raw: list[tuple[str, str, str]] = [
        ("repositories", "Repositories", "log_panel_repositories"),
        ("branches", "Branches", "log_panel_branches"),
        ("graph", "Graph", "log_panel_graph"),
        ("commit", "Commit", "log_panel_commit"),
        ("files", "Files", "log_panel_files"),
        ("comments", "Comments", "log_panel_comments"),
        ("changes", "Changes", "log_panel_changes"),
    ]
    specs: list[PanelSpec] = []
    for pid, title, obj_id in panel_specs_raw:
        widget = builder.get_object(obj_id)
        if not isinstance(widget, Gtk.Widget):
            return None
        _detach_from_parent(widget)
        widget.set_hexpand(True)
        widget.set_vexpand(True)
        specs.append(PanelSpec(panel_id=pid, title=title, widget=widget))

    # Keep sidebar contrast and remove redundant headers now carried by DockFrame tabs
    for pid in ("repositories", "branches", "commit"):
        panel_w = builder.get_object(f"log_panel_{pid}")
        if isinstance(panel_w, Gtk.Widget):
            _strip_simple_header(panel_w)
            panel_w.add_css_class("sg-pane-recessed" if pid in {"repositories", "branches"} else "sg-pane")

    graph_title = builder.get_object("log_graph_title_label")
    if isinstance(graph_title, Gtk.Widget):
        graph_title.set_visible(False)
    graph_tb = builder.get_object("log_graph_toolbar")
    if isinstance(graph_tb, Gtk.Widget):
        graph_tb.remove_css_class("sg-panel-header")
        graph_tb.remove_css_class("active")
        graph_tb.add_css_class("sg-toolbar")
        graph_tb.add_css_class("sg-dock-subtoolbar")

    changes_title = builder.get_object("log_changes_title_label")
    if isinstance(changes_title, Gtk.Label):
        changes_title.set_text("propulsion.html (Modified)")
        changes_title.add_css_class("sg-muted")
    changes_tb = builder.get_object("log_changes_toolbar")
    if isinstance(changes_tb, Gtk.Widget):
        changes_tb.remove_css_class("sg-panel-header")
        changes_tb.add_css_class("sg-toolbar")
        changes_tb.add_css_class("sg-dock-subtoolbar")

    prev_sibling = workspace_paned.get_prev_sibling()
    main_vbox.remove(workspace_paned)

    workspace = DockWorkspace(specs, layout_path=layout_path)
    main_vbox.insert_child_after(workspace, prev_sibling)

    if isinstance(window, Gtk.ApplicationWindow):
        workspace.install_window_actions(window)
        window.connect("close-request", lambda _w: (workspace.flush_save(), False)[1])
    if window is not None:
        window._sg_dock_workspace = workspace  # type: ignore[attr-defined]
    return workspace
```

And in `build_screen()` (`window_loader.py:1892-1893`):

```python
    elif screen_id == "log_window":
        _configure_log_window(builder, window)
```

- [ ] **Step 4: Run full verification suite (`pytest -v` and `gtk4-builder-tool validate`)**

Run: `pytest -v && gtk4-builder-tool validate ui/*.ui`
Expected: ALL tests in `test_log_docking.py`, `test_ui_xml_validation.py`, `test_theme_and_icons.py`, `test_window_instantiation.py`, and `test_renderers.py` PASS, and `gtk4-builder-tool validate ui/*.ui` exits 0.

---

### Self-Review Checklist (Verified Against Spec)

1. **All 7 panels equal peers?** Yes — `repositories`, `branches`, `graph`, `commit`, `files`, `comments`, `changes` all use the same `PanelSpec` + `DockFrame` + 5-zone drop engine.
2. **Stacked like tabs (`Files | Comments` default) or split anywhere?** Yes — `default_log_layout_root()` stacks `["files", "comments"]`, and `DockWorkspace.move_panel()` handles center stacking, tab reordering, and 4-edge splitting with empty-frame collapse.
3. **Hide / show via `View` menu + close button + `Reset Layout`?** Yes — `win.panel_*` stateful boolean actions + `win.reset_layout` in `log_menu_model` + `×` tab close button + empty-state reset guardrail.
4. **JSON persistence + error recovery + test isolation?** Yes — `resolve_log_layout_path`, `load_layout`, atomic `save_layout`, corrupt/partial recovery, `close-request` flush, and `tests/conftest.py` isolation.
5. **XML/CSS/existing suite compatibility?** Yes — `main_log_window.ui` keeps pure GTK 4 widgets and existing IDs (`log_right_notebook`, `log_diff_left`, etc.) while `_configure_log_window()` extracts and wraps the 7 panels cleanly.
