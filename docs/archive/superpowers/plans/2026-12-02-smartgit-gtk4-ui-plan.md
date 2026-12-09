# SmartGit UI Suite in GTK 4 (`.ui` XML + CSS + Python Launcher) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the complete SmartGit Dark Theme UI suite (21 SmartGit windows/views/dialogs + interactive launcher) as declarative GTK 4 `.ui` XML files, a Dark Theme GTK CSS stylesheet, symbolic SVG icons, and a runnable PyGObject (`gi`) application with Cairo commit-graph/diff/conflict renderers.

**Architecture:** All layouts, menus (`GtkPopoverMenuBar`), toolbars, splitters (`GtkPaned`), trees/lists (`GtkListBox`/`GtkColumnView`), code panes (`GtkTextView`), preferences, and dialogs live declaratively in `ui/*.ui` (`GtkBuilder` 4.0 XML). Visual styling lives in `styles/smartgit-dark.css` + `icons/hicolor/scalable/actions/*.svg`, while `src/smartgit_ui/` loads the `.ui` files via `Gtk.Builder`, injects realistic repository/diff/blame/AI sample data, and binds Cairo `GtkDrawingArea` renderers for multi-lane commit graphs, curved diff/conflict ribbons, and overview stripes.

**Tech Stack:** GTK 4 (`4.24.1`), `gtk4-builder-tool`, `xmllint`, Python 3 + PyGObject (`gi 3.58.1`, `pycairo`), `pytest 9.2.0`.

**Spec:** [`docs/superpowers/specs/2026-12-02-smartgit-gtk4-ui-design.md`](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-02-smartgit-gtk4-ui-design.md)

## Global Constraints

- **GTK 4 Strict XML:** Every `.ui` file under `ui/` MUST start with `<?xml version="1.0" encoding="UTF-8"?>` and `<interface><requires lib="gtk" version="4.0"/>`, use ONLY valid GTK 4 widget classes (`GtkPopoverMenuBar`, `GtkBox`, `GtkPaned`, `GtkStack`, `GtkNotebook`, `GtkListBox`, `GtkTextView`, `GtkDrawingArea`, `GtkCheckButton`, etc. — NEVER GTK 3-only `GtkMenuBar`, `GtkToolbar`, `GtkTreeView`, `GtkRadioButton`), and pass both `xmllint --noout` and `gtk4-builder-tool validate`.
- **Measured SmartGit Dark Colors:** `@define-color sg_bg_app #1e1e21;`, `sg_bg_recessed #17171a;`, `sg_bg_toolbar #27272b;`, `sg_bg_titlebar #2e2e33;`, `sg_bg_row_alt #212124;`, `sg_bg_selection #434e90;`, `sg_border_subtle #353535;`, `sg_border_control #515259;`, `sg_text_primary #e0e0e0;`, `sg_text_secondary #cfcfcf;`, `sg_text_muted #a0a0a0;`, `sg_accent_primary #2b72d6;`, `sg_ref_head #b95835;`, `sg_ref_local #3b4b6b;`, `sg_ref_remote #2b2b30;`, `sg_ref_tag #3a382c;`, `sg_status_ahead #e07b39;`, `sg_status_incoming #4ea854;`, `sg_status_conflict #d94a38;`, `sg_diff_added_bg #364736;`, `sg_diff_modified_bg #3a3428;`, `sg_diff_conflict_bg #80200d;`.
- **Fonts:** UI uses `Noto Sans` (`11–13px`), code/diff/line-number views use `JetBrains Mono` (`11–12px`).
- **No `GtkSourceView` in `.ui`:** Use `GtkTextView` in `.ui` XML so `gtk4-builder-tool validate` runs cleanly without custom external GType libraries.
- **No Git Commits Unasked:** `/home/az/Projects/az/smartgit` has no `.git` repository; keep workspace clean without initializing git.

---

### Task 1: Project Scaffold, Theme CSS, SVG Icon Set & Validation Helpers

**Files:**
- Create: `pyproject.toml`
- Create: `styles/smartgit-dark.css`
- Create: `icons/hicolor/scalable/actions/*.svg` (32 symbolic SVG action & file-status icons)
- Create: `src/smartgit_ui/__init__.py`
- Create: `src/smartgit_ui/theme.py`
- Test: `tests/test_theme_and_icons.py`

**Interfaces:**
- Produces: `smartgit_ui.theme.apply_dark_theme(display=None) -> tuple[Gtk.CssProvider, list[str]]`, `smartgit_ui.theme.register_icon_theme(display=None) -> Gtk.IconTheme`, `smartgit_ui.theme.PROJECT_ROOT`, `smartgit_ui.theme.REQUIRED_ICONS`

- [ ] **Step 1: Write the failing test**

Create `tests/test_theme_and_icons.py`:
```python
from pathlib import Path
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, Gtk

from smartgit_ui.theme import REQUIRED_ICONS, apply_dark_theme, register_icon_theme


def test_css_loads_without_parsing_errors():
    display = Gdk.Display.get_default()
    provider, errors = apply_dark_theme(display)
    assert provider is not None
    assert errors == [], f"GTK CSS parsing errors: {errors}"


def test_required_svg_icons_exist_and_resolve():
    display = Gdk.Display.get_default()
    icon_theme = register_icon_theme(display)
    for icon_name in REQUIRED_ICONS:
        assert icon_theme.has_icon(icon_name), f"Missing icon in Gtk.IconTheme: {icon_name}"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `PYTHONPATH=src python3 -m pytest tests/test_theme_and_icons.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'smartgit_ui'`

- [ ] **Step 3: Create `pyproject.toml`, `smartgit-dark.css`, SVG icons, and `src/smartgit_ui/theme.py`**

1. Write `pyproject.toml` with package `smartgit_ui` (`src/` layout, `python_requires = ">=3.10"`, `pytest` pythonpath `["src"]`).
2. Write `styles/smartgit-dark.css` defining all SmartGit `@define-color` palette variables (`@sg_bg_app` `#1e1e21` through `@sg_diff_conflict_bg` `#80200d`), `Noto Sans` base UI typography, `JetBrains Mono` `.sg-code-view` styling, `.sg-menubar`, `.sg-toolbar`, `.sg-mode-tab` (with `border-bottom: 2px solid @sg_accent_primary` on `:checked`), `.sg-panel-header`, `.sg-sidebar`, `.sg-pane`, `.sg-status-bar`, `.sg-pill-head`/`.sg-pill-local`/`.sg-pill-remote`/`.sg-pill-tag`, `.sg-badge-pass`/`.sg-badge-ahead`/`.sg-badge-conflict`, `.sg-avatar`, `.sg-primary-btn`, `.sg-diff-added`/`.sg-diff-modified`/`.sg-diff-conflict`, and `paned > separator` `#353535` styling.
3. Create 32 clean `16x16` / `20x20` SVG icons under `icons/hicolor/scalable/actions/` matching `REQUIRED_ICONS` (`sg-pull-symbolic.svg`, `sg-push-symbolic.svg`, `sg-sync-symbolic.svg`, `sg-stage-symbolic.svg`, `sg-unstage-symbolic.svg`, `sg-index-editor-symbolic.svg`, `sg-discard-symbolic.svg`, `sg-delete-symbolic.svg`, `sg-stash-symbolic.svg`, `sg-apply-symbolic.svg`, `sg-branch-symbolic.svg`, `sg-tag-symbolic.svg`, `sg-merge-symbolic.svg`, `sg-rebase-symbolic.svg`, `sg-cherry-pick-symbolic.svg`, `sg-revert-symbolic.svg`, `sg-blame-symbolic.svg`, `sg-investigate-symbolic.svg`, `sg-git-flow-symbolic.svg`, `sg-discover-symbolic.svg`, `sg-local-files-symbolic.svg`, `sg-history-symbolic.svg`, `sg-agents-symbolic.svg`, `sg-save-symbolic.svg`, `sg-repo-symbolic.svg`, `sg-folder-symbolic.svg`, `sg-file-modified-symbolic.svg`, `sg-file-added-symbolic.svg`, `sg-file-removed-symbolic.svg`, `sg-file-untracked-symbolic.svg`, `sg-file-conflict-symbolic.svg`, `sg-ai-sparkle-symbolic.svg`) plus `icons/hicolor/index.theme` so `Gtk.IconTheme` indexes `scalable/actions` deterministically!
4. Implement `src/smartgit_ui/__init__.py` and `src/smartgit_ui/theme.py` (attaching `parsing-error` signal listener to collect any CSS diagnostics, registering `icons/` search path with `Gtk.IconTheme.get_for_display(display)`).

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_theme_and_icons.py -v`
Expected: 2/2 PASS

---

### Task 2: Sample Data & Cairo Renderers (`sample_data.py` & `renderers.py`)

**Files:**
- Create: `src/smartgit_ui/sample_data.py`
- Create: `src/smartgit_ui/renderers.py`
- Test: `tests/test_renderers.py`

**Interfaces:**
- Consumes: SmartGit palette constants from `styles/smartgit-dark.css` / spec
- Produces:
  - `sample_data.py`: `GRAPH_COMMITS`, `JOURNAL_COMMITS`, `PROPULSION_DIFF_LEFT`, `PROPULSION_DIFF_RIGHT`, `CONFLICT_PANES`, `BLAME_LINES`, `DEEPGIT_CANDIDATES`, `AGENT_SESSIONS`, `REPOSITORIES`, `BRANCH_TREE`, `LOCAL_FILES`
  - `renderers.py`: `draw_commit_graph(area, cr, width, height, commits=None)`, `draw_journal_graph(area, cr, width, height, commits=None)`, `draw_diff_ribbons(area, cr, width, height, ribbons=None)`, `draw_conflict_ribbons(area, cr, width, height, side="left")`, `draw_overview_stripe(area, cr, width, height, markers=None)`

- [ ] **Step 1: Write the failing test**

Create `tests/test_renderers.py`:
```python
import cairo
from smartgit_ui.sample_data import GRAPH_COMMITS, JOURNAL_COMMITS, CONFLICT_PANES, BLAME_LINES
from smartgit_ui.renderers import (
    draw_commit_graph,
    draw_conflict_ribbons,
    draw_diff_ribbons,
    draw_journal_graph,
    draw_overview_stripe,
)


def _render_to_bytes(fn, w=320, h=240, *args):
    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, w, h)
    cr = cairo.Context(surface)
    fn(None, cr, w, h, *args)
    surface.flush()
    return bytes(surface.get_data())


def test_sample_datasets_non_empty():
    assert len(GRAPH_COMMITS) >= 12
    assert len(JOURNAL_COMMITS) >= 5
    assert "ours" in CONFLICT_PANES and "working" in CONFLICT_PANES and "theirs" in CONFLICT_PANES
    assert len(BLAME_LINES) >= 10


def test_cairo_renderers_draw_non_empty_pixels():
    for fn, args in [
        (draw_commit_graph, (GRAPH_COMMITS,)),
        (draw_journal_graph, (JOURNAL_COMMITS,)),
        (draw_diff_ribbons, ()),
        (draw_conflict_ribbons, ("left",)),
        (draw_overview_stripe, ()),
    ]:
        buf = _render_to_bytes(fn, 240, 260, *args)
        assert any(b != 0 for b in buf), f"{fn.__name__} painted nothing"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_renderers.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'smartgit_ui.sample_data'`

- [ ] **Step 3: Implement `sample_data.py` and `renderers.py`**

Implement rich, authentic Odyssey repository data matching the SmartGit manual examples (`features-odyssey`, `feature/2284-keyboard-command-shortcuts`, `origin = ▶`, `[Pass]`, `SC`/`CL`/`HR`/`MS`/`GG`/`DG`, `propulsion.html` diff, `README.md` 3-way conflict, blame line metadata, DeepGit `94%`/`78%` origin candidates, Codex/Claude runs) and Cairo drawing functions using the 16-lane graph palette, Bezier merge/fork/ribbon paths, `HEAD` ring, and overview tick marks.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_renderers.py -v`
Expected: 2/2 PASS

---

### Task 3: Main Windows `.ui` XML (`main_standard_window.ui`, `main_log_window.ui`, `main_working_tree_window.ui`)

**Files:**
- Create: `ui/main_standard_window.ui`
- Create: `ui/main_log_window.ui`
- Create: `ui/main_working_tree_window.ui`
- Create: `tests/test_ui_xml_validation.py`

**Interfaces:**
- Consumes: `icons/hicolor/scalable/actions/*.svg`, `styles/smartgit-dark.css`
- Produces: Top-level GTK 4 IDs `standard_window` (with `main_mode_stack` pages `page_history`, `page_local_files`, `page_agents`), `log_window`, `working_tree_window`, plus named `GtkDrawingArea`, `GtkListBox`, and `GtkTextView` containers populated by `window_loader.py`

- [ ] **Step 1: Write the failing test**

Create `tests/test_ui_xml_validation.py` covering `EXPECTED_UI_IDS` for the 3 Main Windows `.ui` files: running `xmllint --noout`, `gtk4-builder-tool validate`, and `Gtk.Builder.new_from_file(...)` asserting each required object ID exists (`standard_window`, `main_mode_stack`, `page_history`, `page_local_files`, `page_agents`, `standard_graph_canvas`, `standard_diff_left`, `standard_diff_right`, `log_window`, `log_graph_canvas`, `log_files_list`, `working_tree_window`, `wt_journal_canvas`, `wt_unstaged_list`, `wt_staged_list`).

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: FAIL (`FileNotFoundError` / missing `.ui` files)

- [ ] **Step 3: Author `main_standard_window.ui`, `main_log_window.ui`, and `main_working_tree_window.ui`**

Author valid GTK 4 `<interface>` XML files faithful to SmartGit Dark Theme:
1. **`ui/main_standard_window.ui`** (`1600×900`): `GtkApplicationWindow` (`id="standard_window"`), `GtkPopoverMenuBar` (`Repository Edit View Remote Local Branch Query Tools Window Help`), repository tab strip (`odyssey`, `features-odyssey`, `+`), `Local Files [3] | History | Agents [2]` `GtkToggleButton` / `GtkStackSwitcher`, `GtkStack` (`id="main_mode_stack"`) containing:
   - `page_history`: `GtkPaned` split into Left Accordion (`My History` expanded, `All Branches + Tags`, `Stashes`, `Reflog`, `Agents` collapsible bars), Center `Graph` (`All my branches` dropdown + filter/menu + `GtkDrawingArea` `id="standard_graph_canvas"`), Right `Commit` audit header + `Changed files` list, Bottom `Side by Side` Changes diff (`GtkTextView` `standard_diff_left`/`standard_diff_right` + `GtkDrawingArea` `standard_diff_ribbon`) + `Ready` status bar.
   - `page_local_files`: Left `Directories` tree, Center `Changed files` (Working Tree + Index divider + Staged), Right `Commit to: feature/2284-keyboard-command-shortcuts` composer (`Amend last commit`, `Push`, `Commit` + mini graph `GtkDrawingArea` `standard_mini_graph`), Bottom `Side by Side` diff.
   - `page_agents`: Left Codex/Claude sessions list (`New Codex Conversation`, `New Claude Conversation`), Right conversation pane (`Launch Parameters` `GtkExpander`, `Bash (4)` / `Tool Uses (6)` expanders, Markdown output, bottom composer with Model/Effort/Sandboxing + `Mic` + `Steer`/`Resume`).
2. **`ui/main_log_window.ui`** (`1600×900`, `id="log_window"`): Power-user toolbar (`Pull`, `Sync`, `Push`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Save Stash`, `Apply`, `Blame`, `Investigate`, `Git-Flow`, `Merge`, `Rebase`, `Discover`), Left `Repositories` + `Branches` (with colored lane checkboxes + `Recyclable Commits`), Center `Graph` (`Filter` + `.*` + `id="log_graph_canvas"`), Right `Commit` + `Files | Comments` `GtkNotebook` (`id="log_files_list"`), Bottom `Changes` (`log_diff_left`, `log_diff_right`, `log_diff_ribbon`) + `Ready | 1 File`.
3. **`ui/main_working_tree_window.ui`** (`1600×900`, `id="working_tree_window"`): Toolbar, Left `Repositories` + `Branches`, Top-Center `Files` (`196 files hidden`, `File Filter`, status filter icon buttons, `wt_unstaged_list` & `wt_staged_list`), Top-Right `Commit` (`Amend last commit`, `Commit`), Middle `Changes` (`Index vs. Working Tree`, `HEAD ▲`, `>>` / `<<` hunk buttons, `wt_diff_left`/`wt_diff_right`), Bottom `Journal` (`id="wt_journal_canvas"`).

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: PASS for all 3 Main Windows `.ui` files

---

### Task 4: Tool Windows `.ui` XML — Conflict Solver, Compare Editor & Index Editor

**Files:**
- Create: `ui/tool_conflict_solver.ui`
- Create: `ui/tool_compare_editor.ui`
- Create: `ui/tool_index_editor.ui`
- Modify: `tests/test_ui_xml_validation.py`

**Interfaces:**
- Produces: `conflict_solver_window`, `conflict_ours_view`, `conflict_working_view`, `conflict_theirs_view`, `conflict_ribbon_left`, `conflict_ribbon_right`, `compare_editor_window`, `compare_left_view`, `compare_right_view`, `compare_stripe_left`, `compare_stripe_right`, `index_editor_window`, `index_head_view`, `index_staged_view`, `index_wt_view`

- [ ] **Step 1: Extend `tests/test_ui_xml_validation.py` with Tool Part 1 assertions**

Add `tool_conflict_solver.ui`, `tool_compare_editor.ui`, `tool_index_editor.ui` and their required object IDs to `EXPECTED_UI_IDS`.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: FAIL on missing `tool_*.ui` files

- [ ] **Step 3: Author `tool_conflict_solver.ui`, `tool_compare_editor.ui`, and `tool_index_editor.ui`**

1. `tool_conflict_solver.ui` (`1520×780`): Menu (`File Edit View Go To Window`), full toolbar (`Base Changes`, `Save`, `Prev. Change`, `Next Change`, `Take Left, Right`, `Take Left`, `Take Right`, `Take Right, Left`, `Left + Merge`, `All` checked, `Merge + Right`, `Merge Below`, `Prev. Conflict`, `Next Conflict`), 3 synchronized `GtkTextView` panes (`main ("ours", f70e9570)`, `Working Tree`, `incoming ("theirs", 8bddecb5)`) separated by `GtkDrawingArea` connector ribbons (`conflict_ribbon_left`, `conflict_ribbon_right`) + right overview stripe (`conflict_overview_stripe`) + `Ready | 4:14` status bar.
2. `tool_compare_editor.ui` (`1440×840`): Toolbar (`Save`, `Prev. Change`, `Next Change`, `Unified / Side by Side`, `Compact`, `Word-Wrap`, `Ignore WS`) + inline `Find & Replace` bar (`Text to Find`, `Replace With`, `Case-sensitive`, `Regex`, `< Find`, `Find >`) + 2 panes (`HEAD: 4e1167f1` | `Working Tree (Editable)`) flanked by outer `GtkDrawingArea` overview stripes (`compare_stripe_left`, `compare_stripe_right`) and center connector (`compare_ribbon_center`).
3. `tool_index_editor.ui` (`1520×780`): Toolbar (`Save`, `Prev. Change`, `Next Change`, `Stage Hunk >>`, `Unstage Hunk <<`, `Revert Hunk ×`, `Word-Wrap`, `Ignore WS`) + 3 panes (`Repository (HEAD, Read-Only)` | `Index (Staged, Editable)` | `Working Tree (Editable)`) with `index_ribbon_left` & `index_ribbon_right`.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: PASS

---

### Task 5: Tool Windows `.ui` XML — Blame, Investigate (DeepGit), AI Agent & Scoped Log

**Files:**
- Create: `ui/tool_blame_window.ui`
- Create: `ui/tool_investigate_deepgit.ui`
- Create: `ui/tool_agent_window.ui`
- Create: `ui/tool_scoped_git_log.ui`
- Modify: `tests/test_ui_xml_validation.py`

**Interfaces:**
- Produces: `blame_window`, `blame_info_list`, `blame_code_view`, `blame_line_history_list`, `deepgit_window`, `deepgit_nav_canvas`, `deepgit_blame_view`, `deepgit_candidates_list`, `deepgit_diff_view`, `agent_window`, `agent_repo_tabs`, `scoped_log_window`, `scoped_log_graph_canvas`

- [ ] **Step 1: Extend `tests/test_ui_xml_validation.py` with Tool Part 2 assertions**

Add the 4 `.ui` files and their required object IDs to `EXPECTED_UI_IDS`.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: FAIL on missing files

- [ ] **Step 3: Author `tool_blame_window.ui`, `tool_investigate_deepgit.ui`, `tool_agent_window.ui`, `tool_scoped_git_log.ui`**

1. `tool_blame_window.ui` (`1440×820`): Top controls (`View Commit: 4e1167f1`, `Highlight: Age (Time) | Author | Changes Since`), vertical `GtkPaned`: upper split (`blame_info_list` `SHA | Status | Author | Date | Line` + `blame_code_view`), lower `History of current line` (`blame_line_history_list`).
2. `tool_investigate_deepgit.ui` (`1520×840`): Toolbar (`Open`, `Blame (go deeper)`, `Follow Renames`, `Ignore Whitespace`) + perspective switcher (`Blame | Blame+Origins | Origins | Diff | Log`), left `Navigation` (`deepgit_nav_canvas`), right split (`deepgit_blame_view`, `deepgit_candidates_list`, `deepgit_diff_view`).
3. `tool_agent_window.ui` (`1360×820`): Multi-repo `GtkNotebook` (`odyssey (1)`, `features-odyssey (2)`), left Codex/Claude session list + drafts, right conversation output (`Launch Parameters`, `Bash`, `Tool Uses`) + `Steer` / `Stop` / `Resume` prompt bar.
4. `tool_scoped_git_log.ui` (`1440×820`): `Log — propulsion.html` with `Branches`, filtered `Graph` (`scoped_log_graph_canvas` showing `~` mapped refs), `Commit` (`same state tags`), `Files`, and two-commit `Changes`.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: PASS

---

### Task 6: Preferences, Startup & Core Workflow Dialogs `.ui` XML

**Files:**
- Create: `ui/prefs_window.ui`
- Create: `ui/repo_selection_view.ui`
- Create: `ui/welcome_wizard.ui`
- Create: `ui/dialogs_workflow.ui`
- Modify: `tests/test_ui_xml_validation.py`

**Interfaces:**
- Produces: `preferences_window`, `prefs_category_list`, `repo_selection_window`, `welcome_wizard_window`, `dialog_clone_wizard`, `dialog_repo_settings`, `dialog_stage_view`, `dialog_interactive_rebase`, `dialog_merge_rebase_cherrypick`, `dialog_credential_helper`

- [ ] **Step 1: Extend `tests/test_ui_xml_validation.py` with Preferences, Startup & Dialog assertions**

Add all 4 `.ui` files and their 9 top-level window/dialog IDs to `EXPECTED_UI_IDS`.

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: FAIL on missing files

- [ ] **Step 3: Author `prefs_window.ui`, `repo_selection_view.ui`, `welcome_wizard.ui`, `dialogs_workflow.ui`**

1. `prefs_window.ui` (`980×700`): Search box + 16-category tree (`User Interface` selected), right `User Interface` settings (`Language*`, `Theme*: Dark (independent of system)`, `Show welcome dialog...`, `Double-Clicking Local File` grouped `GtkCheckButton` radios, `File Name Matches*` radios, `Date Format*` / `Time Format*` + examples, `Restore all confirmation dialogs`, restart notice, `Cancel` / `OK`).
2. `repo_selection_view.ui` (`1200×760`): Standard Window `+` tab header (`odyssey`, `features-odyssey`, `+` active), search bar, favorite `*` & grouped repos list, `Open Repository…`, `Clone…`, `Init…` buttons.
3. `welcome_wizard.ui` (`780×560`): `SmartGit Setup` window with 3 selectable Main Window cards (`Standard`, `Log Graph`, `Working Tree`), `Theme: Dark` dropdown, `Back` / `Next` / `Finish`.
4. `dialogs_workflow.ui`: 6 standalone `GtkWindow` definitions matching Spec §3 item 3 (`dialog_clone_wizard`, `dialog_repo_settings`, `dialog_stage_view`, `dialog_interactive_rebase`, `dialog_merge_rebase_cherrypick` with `Rebase / Merge in Progress` banner, `dialog_credential_helper`).

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest tests/test_ui_xml_validation.py -v`
Expected: PASS

---

### Task 7: Launcher UI, `window_loader.py`, `app.py` & Offscreen Render Verification

**Files:**
- Create: `ui/launcher_window.ui`
- Create: `src/smartgit_ui/window_loader.py`
- Create: `src/smartgit_ui/app.py`
- Test: `tests/test_window_instantiation.py`

**Interfaces:**
- Consumes: `theme.py`, `sample_data.py`, `renderers.py`, all 14 `.ui` files in `ui/`
- Produces: `window_loader.SCREEN_REGISTRY` (21 screens + `launcher`), `window_loader.build_screen(screen_id, app=None) -> Gtk.Window`, `window_loader.render_widget_to_png(widget, out_path)`, `app.main(argv=None)`

- [ ] **Step 1: Write the failing test**

Create `tests/test_window_instantiation.py`:
```python
from pathlib import Path
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk

from smartgit_ui.window_loader import SCREEN_REGISTRY, build_screen, render_widget_to_png


def test_registry_covers_all_21_smartgit_screens():
    assert len(SCREEN_REGISTRY) == 21


def test_all_screens_build_and_populate_cleanly(tmp_path):
    for screen_id in SCREEN_REGISTRY:
        win = build_screen(screen_id)
        assert isinstance(win, Gtk.Window)
        win.present()
        # Drain main context briefly so GTK realizes layout
        ctx = win.get_display()
        assert ctx is not None
        win.close()

    # Render key screenshots to PNG via Gtk.WidgetPaintable
    for key in ["standard_history", "log_window", "working_tree_window", "conflict_solver", "prefs_window"]:
        win = build_screen(key)
        out = tmp_path / f"{key}.png"
        render_widget_to_png(win, out)
        assert out.exists() and out.stat().st_size > 4096
        win.close()
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python3 -m pytest tests/test_window_instantiation.py -v`
Expected: FAIL with `ModuleNotFoundError: No module named 'smartgit_ui.window_loader'`

- [ ] **Step 3: Implement `ui/launcher_window.ui`, `src/smartgit_ui/window_loader.py`, and `src/smartgit_ui/app.py`**

1. `ui/launcher_window.ui`: Clean Dark Theme launcher window (`SmartGit GTK 4 UI Suite — Launcher`) with grouped buttons for all 21 screens across Main Windows, Tool Windows, Preferences & Startup, and Workflow Dialogs.
2. `src/smartgit_ui/window_loader.py`:
   - `SCREEN_REGISTRY` mapping all 21 screen IDs (`standard_history`, `standard_local_files`, `standard_agents`, `log_window`, `working_tree_window`, `conflict_solver`, `compare_editor`, `index_editor`, `blame_window`, `investigate_deepgit`, `agent_window`, `scoped_git_log`, `prefs_window`, `repo_selection_view`, `welcome_wizard`, `clone_wizard`, `repo_settings`, `stage_view`, `interactive_rebase`, `merge_rebase_cherrypick`, `credential_helper`) to `(ui_file, root_id, title, mode_page)`.
   - `build_screen(screen_id)` loads `.ui`, binds `smartgit-dark.css` & SVG icon theme, switches stack mode if needed (`standard_history`/`standard_local_files`/`standard_agents`), attaches Cairo `set_draw_func(...)` on all `GtkDrawingArea` nodes (`standard_graph_canvas`, `log_graph_canvas`, `wt_journal_canvas`, `conflict_ribbon_*`, `compare_stripe_*`, etc.), and populates `GtkTextView` tags (diff added/modified/conflict lines + monospace styling) and `GtkListBox` rows from `sample_data.py`.
   - `render_widget_to_png(widget, out_path)` uses `Gtk.WidgetPaintable` + `Gtk.Snapshot` + `GskRenderer` (software/Cairo or GL fallback) to save crisp PNG screenshots cleanly even headless.
3. `src/smartgit_ui/app.py` and `src/smartgit_ui/__main__.py`: CLI entrypoint supporting `python3 -m smartgit_ui`, `--screen <id>`, `--list`, and `--render-all <out_dir>`.

- [ ] **Step 4: Run test to verify it passes**

Run: `python3 -m pytest -v`
Expected: All tests across `test_theme_and_icons.py`, `test_renderers.py`, `test_ui_xml_validation.py`, and `test_window_instantiation.py` PASS!

---

### Task 8: Visual Inspection & Final Polish

**Files:**
- Render: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/gtk4_renders/*.png`
- Modify (if defects found): `styles/smartgit-dark.css`, `ui/*.ui`, `src/smartgit_ui/renderers.py`

**Interfaces:**
- Consumes: `python3 -m smartgit_ui --render-all` + `gtk4-builder-tool validate`
- Produces: Visually verified PNG renders for Main Windows, Tool Windows, Preferences, and Workflow Dialogs + clean full `pytest` run

- [ ] **Step 1: Render all 21 screens + launcher PNGs**

Run: `python3 -m smartgit_ui --render-all /home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/gtk4_renders`
Expected: Generates 22 PNG files cleanly.

- [ ] **Step 2: Inspect representative renders visually & fix any alignment/clipping/contrast issues**

Inspect key renders (`standard_history.png`, `standard_local_files.png`, `log_window.png`, `working_tree_window.png`, `conflict_solver.png`, `compare_editor.png`, `blame_window.png`, `investigate_deepgit.png`, `prefs_window.png`, `interactive_rebase.png`) with `read_file`. Fix any clipped labels, unreadable contrast, or layout compression in CSS/XML/Cairo, then re-run `pytest -v` and `gtk4-builder-tool validate ui/*.ui` as final verification.
