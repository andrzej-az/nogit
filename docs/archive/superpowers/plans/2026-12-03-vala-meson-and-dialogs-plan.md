# SmartGit GTK 4 Vala + Meson Rewrite & Commit / Add Branch Dialogs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the standalone **Commit** (`commit_dialog`) and **Add Branch** (`add_branch_dialog`) workflow dialogs (with launcher integration and main-window triggers), rewrite the entire Python/PyGObject GTK 4 application and test suite into native **Vala** built with **Meson**, verify full parity under `meson test`, and then remove the Python codebase.

**Architecture:** Modular `SmartGitUI` Vala static library (`src/theme.vala`, `src/sample_data.vala`, `src/renderers.vala`, `src/docking.vala`, `src/widgets.vala`, `src/window_loader.vala`) bundling all `ui/*.ui`, `styles/smartgit-dark.css`, and `icons/` via `gnome.compile_resources()` (`resources/smartgit.gresource.xml`), linked by the `smartgit-ui` CLI binary (`src/main.vala`) and native `GLib.Test` Meson test executables alongside `xmllint` and `gtk4-builder-tool validate`. Python source and pytest files remain intact until all Vala tests pass at full parity in Task 7.

**Tech Stack:** Vala `0.56.19`, Meson `1.12.1`, Ninja `1.13.2`, GTK 4 `4.24.1`, Cairo `1.18.6`, PangoCairo `1.58.2`, GLib/Gio `2.90.1`, `json-glib-1.0` `1.10.8`, `gee-0.8` `0.20.8`, `xmllint`, `gtk4-builder-tool`.

**Spec:** [2026-12-03-vala-meson-and-dialogs-design.md](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-03-vala-meson-and-dialogs-design.md)

## Global Constraints

- Pure GTK 4 widgets only across all 15 `.ui` files (`<requires lib="gtk" version="4.0"/>`) and Vala code (`gtk4`, `cairo`, `pangocairo`, `gio-2.0`, `glib-2.0`, `json-glib-1.0`, `gee-0.8`; zero `libadwaita-1` or `libpanel-1` dependencies).
- All `.ui` edits must pass `xmllint --noout ui/*.ui` and `gtk4-builder-tool validate ui/*.ui`.
- `styles/smartgit-dark.css` must load with zero GTK `parsing-error` signals.
- All Vala tests and verification renders must isolate persistence via `SMARTGIT_UI_LAYOUT_DIR` and `SMARTGIT_UI_LOG_LAYOUT_PATH` inside temporary directories so `/home/az/.config/smartgit-ui/` is never read or modified.
- Target workspace `/home/az/Projects/az/smartgit` has no `.git` repository; verification gates replace git commits with `meson compile`, `G_DEBUG=fatal-warnings meson test`, XML validation, and rendered PNG inspection.
- Existing Python files (`src/smartgit_ui/`, `tests/*.py`, `pyproject.toml`) must NOT be deleted until Task 7 after Tasks 1–6 pass full verification.

---

## File Map

- Create: `icons/hicolor/scalable/actions/sg-commit-dialog-symbolic.svg`
- Modify: `styles/smartgit-dark.css` (banner, icon tints, combo-entry CSS)
- Modify: `ui/dialogs_workflow.ui` (add `dialog_commit` and `dialog_add_branch`)
- Modify: `ui/main_standard_window.ui` (add `id="std_btn_add_branch"` on toolbar button)
- Modify: `ui/launcher_window.ui` (add row 2 cards `btn_open_commit_dialog`, `btn_open_add_branch_dialog`; update counts `8 dialogs`, `23 SmartGit screens registered`)
- Create: `resources/smartgit.gresource.xml`
- Create: `meson.build`, `tests/meson/meson.build` (migrated to `tests/meson.build` in Task 7)
- Create: `src/theme.vala`
- Create: `src/sample_data.vala`
- Create: `src/renderers.vala`
- Create: `src/docking.vala`
- Create: `src/widgets.vala`
- Create: `src/window_loader.vala`
- Create: `src/main.vala`
- Modify: `smartgit-ui` (root wrapper running Meson build + `build/smartgit-ui`)
- Create: `tests/meson/test_theme_and_icons.vala`
- Create: `tests/meson/test_renderers.vala`
- Create: `tests/meson/test_log_docking.vala`
- Create: `tests/meson/test_main_windows_docking.vala`
- Create: `tests/meson/test_window_instantiation.vala`
- Remove in Task 7 (after parity passes): `src/smartgit_ui/`, `tests/*.py`, `tests/__pycache__/`, `tests/conftest.py`, `pyproject.toml`, `.pytest_cache/`, `.ruff_cache/`

---

### Task 1: Commit & Add Branch UI Definitions, SVG Icon, CSS & Launcher Cards

**Files:**
- Create: `icons/hicolor/scalable/actions/sg-commit-dialog-symbolic.svg`
- Modify: `styles/smartgit-dark.css:895-921`
- Modify: `ui/dialogs_workflow.ui:2450-2458`
- Modify: `ui/main_standard_window.ui:392-405`
- Modify: `ui/launcher_window.ui:552-560,680-725`

**Interfaces:**
- Produces UI IDs:
  - `dialog_commit`: `commit_radio_staged` (`Gtk.CheckButton`), `commit_radio_local` (`Gtk.CheckButton`), `commit_count_label` (`Gtk.Label`), `commit_info_btn` (`Gtk.MenuButton`), `commit_files_list` (`Gtk.ListBox`), `commit_select_btn` (`Gtk.MenuButton`), `commit_message_view` (`Gtk.TextView`), `commit_amend_check` (`Gtk.CheckButton`), `commit_more_options_check` (`Gtk.CheckButton`), `commit_more_options_revealer` (`Gtk.Revealer`), `commit_signoff_check` (`Gtk.CheckButton`), `commit_noverify_check` (`Gtk.CheckButton`), `commit_author_entry` (`Gtk.Entry`), `commit_cancel_btn` (`Gtk.Button`), `commit_ok_btn` (`Gtk.Button`), `commit_push_btn` (`Gtk.Button`).
  - `dialog_add_branch`: `add_branch_entry` (`Gtk.Entry`), `add_branch_suggestions_btn` (`Gtk.MenuButton`), `add_branch_cancel_btn` (`Gtk.Button`), `add_branch_create_btn` (`Gtk.Button`), `add_branch_checkout_btn` (`Gtk.Button`).
  - `main_standard_window.ui`: `std_btn_add_branch` (`Gtk.Button`).
  - `launcher_window.ui`: `btn_open_commit_dialog` (`Gtk.Button`), `btn_open_add_branch_dialog` (`Gtk.Button`).

- [ ] **Step 1: Add the peach commit-file symbolic icon `icons/hicolor/scalable/actions/sg-commit-dialog-symbolic.svg`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
  <path fill="currentColor" d="M3 1.5A1.5 1.5 0 0 0 1.5 3v10A1.5 1.5 0 0 0 3 14.5h6.5a.75.75 0 0 0 0-1.5H3V3h6.25L12 5.75V7.5a.75.75 0 0 0 1.5 0V5.25a.75.75 0 0 0-.22-.53l-3.0-3.0A.75.75 0 0 0 9.75 1.5H3Z"/>
  <path fill="currentColor" d="M5 6.5h4.5a.65.65 0 0 1 0 1.3H5a.65.65 0 0 1 0-1.3Zm0 2.7h3.2a.65.65 0 0 1 0 1.3H5a.65.65 0 0 1 0-1.3Z"/>
  <path fill="currentColor" d="M14.7 9.3a.75.75 0 0 1 0 1.06l-3.6 3.6a.75.75 0 0 1-1.06 0l-1.7-1.7a.75.75 0 1 1 1.06-1.06l1.17 1.17 3.07-3.07a.75.75 0 0 1 1.06 0Z"/>
</svg>
```

- [ ] **Step 2: Append dialog banner, icon tint, and combo-entry styles to `styles/smartgit-dark.css`**

Append cleanly to the end of `styles/smartgit-dark.css` (after `.sg-dock-empty-state`):

```css
/* Workflow Modal Dialogs (Commit & Add Branch) */
.sg-dialog-banner-title {
    font-weight: 700;
    font-size: 13px;
    color: @sg_text_primary;
}

.sg-icon-commit-dialog {
    color: #e89c80;
}

.sg-icon-add-branch {
    color: #46c858;
}

.sg-commit-file-icon {
    color: #e09c96;
}

.sg-combo-entry {
    background-color: @sg_bg_app;
    border: 1px solid @sg_border_control;
    border-radius: 3px;
}

.sg-combo-entry:focus-within {
    border-color: @sg_accent_primary;
}

.sg-combo-entry entry {
    border: none;
    background-color: transparent;
    box-shadow: none;
    min-height: 28px;
}

.sg-combo-entry button {
    border: none;
    border-left: 1px solid @sg_border_subtle;
    border-radius: 0 2px 2px 0;
    min-width: 26px;
    padding: 0 6px;
}
```

- [ ] **Step 3: Add `dialog_commit` (`610x540`) and `dialog_add_branch` (`420x210`) before `</interface>` in `ui/dialogs_workflow.ui`**

Insert right before `</interface>` in `ui/dialogs_workflow.ui`:
- `dialog_commit`:
  - `GtkWindow` (`id="dialog_commit"`, `title="Commit"`, `default-width="610"`, `default-height="540"`, `.sg-window`) with `GtkHeaderBar` (`title="Commit"`, `show-title-buttons="true"`).
  - Top banner `GtkBox` (`margin=14`, horizontal): left vertical box with bold `"Commit local or staged changes"` (`.sg-dialog-banner-title`) + indented (`margin-start="18"`) subtitle `"Select the files you want to commit and provide a commit message."`; right `GtkImage` (`icon-name="sg-commit-dialog-symbolic"`, `pixel-size="32"`, `.sg-icon-commit-dialog`).
  - Horizontal `GtkSeparator`.
  - Mode strip: `GtkCheckButton` `id="commit_radio_staged"` (`"Staged Changes"`) and `commit_radio_local` (`"Local Changes"`, `group="commit_radio_staged"`, `active="true"`), hexpand spacer, `GtkLabel` `id="commit_count_label"` (`"8 files (~8)"`), `GtkMenuButton` `id="commit_info_btn"` (`icon-name="dialog-information-symbolic"`, `.flat`, tooltip + `GtkPopover` explaining commit scope).
  - Checklist `GtkFrame` (`vexpand="true"`): header `GtkBox` (`.sg-panel-header`, columns: `26px` spacer, `Name` `hexpand="true"`, `Directory` + `pan-up-symbolic` 12px icon), `GtkScrolledWindow` (`vexpand="true"`, `min-content-height="140"`) containing `GtkListBox` `id="commit_files_list"` (`.sg-table`).
  - Right-aligned `GtkMenuButton` `id="commit_select_btn"` (`label="Select"`, `menu-model="commit_select_menu"` with `<menu id="commit_select_menu">` containing `Select All` -> `dialog.select_all`, `Deselect All` -> `dialog.deselect_all`, `Invert Selection` -> `dialog.invert_selection`).
  - Label `"Commit Message:"` (`xalign="0"`), `GtkFrame` containing `GtkScrolledWindow` (`min-content-height="92"`, `vexpand="false"`) containing `GtkTextView` `id="commit_message_view"` (`wrap-mode="word-char"`, `left-margin="8"`, `right-margin="8"`, `top-margin="6"`).
  - Options: `GtkCheckButton` `id="commit_amend_check"` (`"Amend last commit"`), `GtkCheckButton` `id="commit_more_options_check"` (`"More Options"`), `GtkRevealer` `id="commit_more_options_revealer"` (`reveal-child="false"`) holding horizontal options box (`commit_signoff_check` `"Sign off (-s)"`, `commit_noverify_check` `"Bypass hooks (--no-verify)"`, `commit_author_entry` placeholder `"Override author (Name <email>)"`).
  - Footer `GtkBox` (`sg-toolbar`, `sg-action-bar`): spacer, `commit_cancel_btn` (`"Cancel"`), `commit_ok_btn` (`"Commit"`, `sensitive="false"`, `.sg-primary-btn`), `commit_push_btn` (`"Commit & Push"`, `sensitive="false"`).
- `dialog_add_branch`:
  - `GtkWindow` (`id="dialog_add_branch"`, `title="Add Branch"`, `default-width="420"`, `default-height="210"`, `resizable="false"`, `.sg-window`) with `GtkHeaderBar` (`title="Add Branch"`, `show-title-buttons="true"`).
  - Top banner `GtkBox`: left vertical box with bold `"Add branch at current HEAD commit"` (`.sg-dialog-banner-title`) + indented (`margin-start="18"`) subtitle `"Enter the name of the local branch to create."`; right `GtkImage` (`icon-name="sg-branch-symbolic"`, `pixel-size="32"`, `.sg-icon-add-branch`).
  - Horizontal `GtkSeparator`.
  - Form row (`margin=16`): `"Branch:"` `GtkLabel` (`valign="center"`), `GtkBox` (`.sg-combo-entry`, `hexpand="true"`) containing `GtkEntry` `id="add_branch_entry"` (`hexpand="true"`) + `GtkMenuButton` `id="add_branch_suggestions_btn"` (`icon-name="pan-down-symbolic"`, `menu-model="add_branch_suggest_menu"` with suggestions `feature/`, `bugfix/`, `hotfix/`, `release/4.2.x`, `feature/keyboard-shortcuts`).
  - Footer `GtkBox` (`sg-toolbar`, `sg-action-bar`): spacer, `add_branch_cancel_btn` (`"Cancel"`), `add_branch_create_btn` (`"Add Branch"`, `sensitive="false"`), `add_branch_checkout_btn` (`"Add Branch & Checkout"`, `sensitive="false"`, `.sg-primary-btn`).

- [ ] **Step 4: Add `id="std_btn_add_branch"` in `ui/main_standard_window.ui` and add both workflow dialog cards in `ui/launcher_window.ui`**

In `ui/main_standard_window.ui`:
```xml
                        <child>
                          <object class="GtkButton" id="std_btn_add_branch">
                            <property name="child">
```
In `ui/launcher_window.ui`:
- Change `"6 dialogs"` to `"8 dialogs"`.
- In row 2 (`row=2`) of the Workflow Dialogs `GtkGrid`, add `btn_open_commit_dialog` (`column=0, row=2`, icon `sg-commit-dialog-symbolic`, title `"Commit Dialog"`, subtitle `"Staged/local toggle, checklist, Amend & More Options"`) and `btn_open_add_branch_dialog` (`column=1, row=2`, icon `sg-branch-symbolic`, title `"Add Branch Dialog"`, subtitle `"Create branch at HEAD & optional checkout"`).
- Update `launcher_status_label` to `"Ready — 23 SmartGit screens registered"`.

- [ ] **Step 5: Validate XML and CSS syntax**

Run:
```bash
cd /home/az/Projects/az/smartgit && xmllint --noout ui/*.ui && gtk4-builder-tool validate ui/*.ui && echo "TASK1_UI_OK"
```
Expected: `TASK1_UI_OK` (exit code 0). Check CSS parsing in Python once right here to ensure zero CSS errors in `smartgit-dark.css`:
```bash
cd /home/az/Projects/az/smartgit && python3 -c "from smartgit_ui.theme import apply_dark_theme; _, errs = apply_dark_theme(); assert errs == [], errs; print('CSS_OK')"
```
Expected: `CSS_OK`.

---

### Task 2: Meson Build System, GResources, `Theme` & `SampleData` (`src/theme.vala`, `src/sample_data.vala`)

**Files:**
- Create: `resources/smartgit.gresource.xml`
- Create: `meson.build`
- Create: `tests/meson/meson.build`
- Create: `src/theme.vala`
- Create: `src/sample_data.vala`
- Create: `tests/meson/test_theme_and_icons.vala`

**Interfaces:**
- Produces (`namespace SmartGitUI`):
  - `Theme.RESOURCE_PREFIX = "/com/syntevo/SmartGitUI"`
  - `Theme.REQUIRED_ICONS` (33 icon names: original 32 + `"sg-commit-dialog-symbolic"`)
  - `Theme.apply_dark_theme(Gdk.Display? display = null) throws GLib.Error` -> returns `ThemeLoadResult { public Gtk.CssProvider provider; public Gee.ArrayList<string> errors; }`
  - `Theme.register_icon_theme(Gdk.Display? display = null) : Gtk.IconTheme`
  - `Theme.load_palette() : Gee.HashMap<string, string>` (reads bundled CSS `@define-color sg_*` into fallback defaults)
  - `SampleData`: typed classes `RepoEntry`, `BranchEntry`, `RefPill`, `GraphCommit`, `JournalCommit`, `FileEntry`, `CommitDialogFile`, `DiffLine`, `RibbonSpec`, `ConflictPaneData`, `AgentMessage`, `AgentSession`, `BlameLine`, `DeepGitCandidate`, plus static accessors matching `src/smartgit_ui/sample_data.py` datasets and `SampleData.commit_local_files()` (8 files), `SampleData.commit_staged_files()` (4 files), `SampleData.branch_suggestions()`.

- [ ] **Step 1: Create `resources/smartgit.gresource.xml` with all 15 `.ui` files, `smartgit-dark.css`, `index.theme`, and all 33 SVGs**

Verify list against `ls ui/*.ui icons/hicolor/scalable/actions/*.svg`:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<gresources>
  <gresource prefix="/com/syntevo/SmartGitUI">
    <file>styles/smartgit-dark.css</file>
    <file>ui/dialogs_workflow.ui</file>
    <file>ui/launcher_window.ui</file>
    <file>ui/main_log_window.ui</file>
    <file>ui/main_standard_window.ui</file>
    <file>ui/main_working_tree_window.ui</file>
    <file>ui/prefs_window.ui</file>
    <file>ui/repo_selection_view.ui</file>
    <file>ui/tool_agent_window.ui</file>
    <file>ui/tool_blame_window.ui</file>
    <file>ui/tool_compare_editor.ui</file>
    <file>ui/tool_conflict_solver.ui</file>
    <file>ui/tool_index_editor.ui</file>
    <file>ui/tool_investigate_deepgit.ui</file>
    <file>ui/tool_scoped_git_log.ui</file>
    <file>ui/welcome_wizard.ui</file>
    <file>icons/hicolor/index.theme</file>
    <!-- All 33 scalable/actions/*.svg entries -->
  </gresource>
</gresources>
```
(Write every exact `<file>icons/hicolor/scalable/actions/sg-*.svg</file>` line explicitly — no wildcard/glob, since `glib-compile-resources` requires explicit paths.)

- [ ] **Step 2: Write `tests/meson/test_theme_and_icons.vala` first (TDD)**

```vala
using SmartGitUI;

int main (string[] args) {
    Gtk.init ();
    Test.init (ref args);

    Test.add_func ("/theme/css_loads_without_parsing_errors", () => {
        var display = Gdk.Display.get_default ();
        assert (display != null);
        try {
            var res = Theme.apply_dark_theme (display);
            assert (res.provider != null);
            assert (res.errors.size == 0);
        } catch (Error e) {
            error ("Unexpected error loading CSS: %s", e.message);
        }
    });

    Test.add_func ("/theme/required_svg_icons_resolve", () => {
        assert (Theme.REQUIRED_ICONS.length == 33);
        var display = Gdk.Display.get_default ();
        assert (display != null);
        var icon_theme = Theme.register_icon_theme (display);
        foreach (string name in Theme.REQUIRED_ICONS) {
            assert (icon_theme.has_icon (name));
            var paintable = icon_theme.lookup_icon (
                name, null, 16, 1, Gtk.TextDirection.LTR, 0
            );
            assert (paintable != null);
        }
    });

    Test.add_func ("/sample_data/odyssey_and_dialog_datasets", () => {
        var palette = Theme.load_palette ();
        assert (palette.get ("bg_app") == "#1e1e21");
        assert (SampleData.graph_commits ().size >= 12);
        assert (SampleData.journal_commits ().size >= 5);
        assert (SampleData.commit_local_files ().size == 8);
        assert (SampleData.commit_staged_files ().size == 4);
        assert (SampleData.branch_suggestions ().length >= 4);
    });

    return Test.run ();
}
```

- [ ] **Step 3: Implement `src/theme.vala` and `src/sample_data.vala`**

Key Vala notes for `src/theme.vala`:
- Track active `Gtk.CssProvider` per display cleanly so calling `apply_dark_theme()` repeatedly replaces the prior provider (`Gtk.StyleContext.remove_provider_for_display` + `add_provider_for_display`).
- Notice in GTK 4 `Gtk.IconTheme.add_resource_path("/com/syntevo/SmartGitUI/icons/hicolor")` treats `/com/syntevo/SmartGitUI/icons/hicolor` as an icon theme directory containing `scalable/actions/*.svg`; test directly with `has_icon` (if GTK 4 expects `/com/syntevo/SmartGitUI/icons` or `/com/syntevo/SmartGitUI/icons/hicolor`, `test_theme_and_icons` verifies `has_icon(name)` AND `lookup_icon(...)` against the real bundled SVG icons!).
- Populate all fixture collections in `src/sample_data.vala` verbatim matching `src/smartgit_ui/sample_data.py` (`REPOSITORIES`, `BRANCH_TREE`, `GRAPH_COMMITS`, `JOURNAL_COMMITS`, `LOCAL_FILES`, `PROPULSION_DIFF_LEFT`, `PROPULSION_DIFF_RIGHT`, `CONFLICT_PANES`, `AGENT_SESSIONS`, `BLAME_LINES`, `DEEPGIT_CANDIDATES`, `INDEX_EDITOR_DATA`, `SCOPED_LOG_DATA`, `COMMIT_LOCAL_FILES`, `COMMIT_STAGED_FILES`, `BRANCH_SUGGESTIONS`).

- [ ] **Step 4: Create `meson.build` and `tests/meson/meson.build`**

Root `meson.build`:
```meson
project('smartgit-ui', 'vala', 'c',
  version: '0.1.0',
  meson_version: '>= 0.62',
  default_options: ['warning_level=1']
)

gnome = import('gnome')
cc = meson.get_compiler('c')

gtk4_dep = dependency('gtk4', version: '>= 4.12')
gio_dep = dependency('gio-2.0')
glib_dep = dependency('glib-2.0')
gobject_dep = dependency('gobject-2.0')
cairo_dep = dependency('cairo')
pangocairo_dep = dependency('pangocairo')
json_glib_dep = dependency('json-glib-1.0')
gee_dep = dependency('gee-0.8')
m_dep = cc.find_library('m', required: false)

smartgit_deps = [
  gtk4_dep,
  gio_dep,
  glib_dep,
  gobject_dep,
  cairo_dep,
  pangocairo_dep,
  json_glib_dep,
  gee_dep,
  m_dep,
]

smartgit_resources = gnome.compile_resources(
  'smartgit-resources',
  'resources/smartgit.gresource.xml',
  source_dir: meson.project_source_root(),
)

smartgit_ui_lib = static_library(
  'smartgit_ui',
  sources: [
    'src/theme.vala',
    'src/sample_data.vala',
    smartgit_resources,
  ],
  dependencies: smartgit_deps,
  vala_args: ['--target-glib=2.76'],
)

xmllint = find_program('xmllint', required: true)
gtk4_builder_tool = find_program('gtk4-builder-tool', required: true)

ui_files = [
  'ui/dialogs_workflow.ui',
  'ui/launcher_window.ui',
  'ui/main_log_window.ui',
  'ui/main_standard_window.ui',
  'ui/main_working_tree_window.ui',
  'ui/prefs_window.ui',
  'ui/repo_selection_view.ui',
  'ui/tool_agent_window.ui',
  'ui/tool_blame_window.ui',
  'ui/tool_compare_editor.ui',
  'ui/tool_conflict_solver.ui',
  'ui/tool_index_editor.ui',
  'ui/tool_investigate_deepgit.ui',
  'ui/tool_scoped_git_log.ui',
  'ui/welcome_wizard.ui',
]

foreach ui_rel : ui_files
  ui_abs = meson.project_source_root() / ui_rel
  slug = ui_rel.underscorify()
  test('xmllint_' + slug, xmllint, args: ['--noout', ui_abs], suite: 'ui')
  test('gtk4_builder_' + slug, gtk4_builder_tool, args: ['validate', ui_abs], suite: 'ui')
endforeach

subdir('tests/meson')
```

`tests/meson/meson.build`:
```meson
t_theme = executable(
  'test-theme-and-icons',
  ['test_theme_and_icons.vala'],
  link_with: smartgit_ui_lib,
  dependencies: smartgit_deps,
)
test('theme_and_icons', t_theme, suite: 'unit')
```

- [ ] **Step 5: Compile and run Task 2 verification**

Run:
```bash
cd /home/az/Projects/az/smartgit && meson setup build && meson compile -C build && G_DEBUG=fatal-warnings meson test -C build --suite ui --suite unit -v
```
Expected: All 30 UI validation tests (`15 xmllint_* + 15 gtk4_builder_*`) + `theme_and_icons` PASS with 0 warnings/failures.

---

### Task 3: Cairo Vector Renderers (`src/renderers.vala` & `tests/meson/test_renderers.vala`)

**Files:**
- Create: `src/renderers.vala`
- Create: `tests/meson/test_renderers.vala`
- Modify: `meson.build` (add `'src/renderers.vala'` to `smartgit_ui_lib`)
- Modify: `tests/meson/meson.build` (add `test-renderers`)

**Interfaces:**
- Consumes: `Theme.load_palette()`, `SampleData` (`GraphCommit`, `JournalCommit`, `RibbonSpec`)
- Produces (`SmartGitUI.Renderers`):
  - `GRAPH_LANE_COLORS` (16 hex colors)
  - `draw_commit_graph(Gtk.DrawingArea? da, Cairo.Context cr, int width, int height, Gee.List<GraphCommit> commits)`
  - `draw_journal_graph(Gtk.DrawingArea? da, Cairo.Context cr, int width, int height, Gee.List<JournalCommit> commits)`
  - `draw_diff_ribbons(Gtk.DrawingArea? da, Cairo.Context cr, int width, int height, Gee.List<RibbonSpec> ribbons)`
  - `draw_conflict_ribbons(Gtk.DrawingArea? da, Cairo.Context cr, int width, int height, Gee.List<RibbonSpec> ribbons)`
  - `draw_overview_stripe(Gtk.DrawingArea? da, Cairo.Context cr, int width, int height, Gee.List<RibbonSpec> markers, double thumb_start = 0.14, double thumb_end = 0.38)`
  - `draw_lane_swatch(Cairo.Context cr, int width, int height, string hex_color, bool is_head = false)`

- [ ] **Step 1: Write `tests/meson/test_renderers.vala` (TDD)**

Port tests mirroring `tests/test_renderers.py`:
- `/renderers/palette_and_16_lane_colors`: verifies 16 distinct colors (`#` + 6 hex digits) and palette keys (`bg_app`, `bg_selection`, `accent_primary`).
- `/renderers/draw_non_empty_pixels`: renders each of the 5 renderers onto `Cairo.ImageSurface(Cairo.Format.ARGB32, 320, 240)` and asserts distinct sampled pixels (`>= 8` unique colors for commit/journal graphs, `>= 2` for ribbons/overview stripe).
- `/renderers/wide_narrow_and_empty_inputs`: renders `commits = empty`, narrow `90px` and wide `1100px` without crashing.
- `/renderers/guard_zero_and_negative_dimensions`: calls all 5 functions with `0, 0` and `-10, -5` cleanly with zero Cairo errors.
- `/renderers/journal_multi_incoming_and_zero_ahead`: tests custom `JournalCommit` lists (`0` ahead, `>= 2` incoming).
- `/renderers/commit_graph_many_lanes_avoids_metadata_overlap`: tests lane `11` + long subject + SHA/author right columns at `360px` width without overlapping.
- `/renderers/overview_stripe_tiny_height_clamps_thumb`: tests height `6px` thumb clamp.

- [ ] **Step 2: Register `test-renderers` in `tests/meson/meson.build` and verify initial build fails until `src/renderers.vala` is written**

Run `meson compile -C build` -> Expected FAIL (missing `Renderers`).

- [ ] **Step 3: Implement `src/renderers.vala`**

Translate `src/smartgit_ui/renderers.py` cleanly using `Cairo.Context` and `Pango.CairoHelper` (`Pango.Layout` for clean UTF-8 truncation/Pango text rendering or Cairo `show_text` / Pango font description matching `"Sans 9.5"` / `"Sans Bold 9.5"` cleanly!). Guard `width <= 0 || height <= 0` up front via `_prepare_context()`, draw rounded ref pills, HEAD orange ring + triangle, Bézier lane forks/merges, right-aligned metadata (`Ci` badge, `Author`, `Timestamp`, `SHA`), ribbon curves with inline `>>` / `x` badges, and scrollbar overview stripe.

- [ ] **Step 4: Add `'src/renderers.vala'` to `meson.build` and run `meson test`**

Run:
```bash
cd /home/az/Projects/az/smartgit && meson compile -C build && G_DEBUG=fatal-warnings meson test -C build test_renderers -v
```
Expected: `test_renderers` PASS (7/7 subtests, 0 fatal warnings).

---

### Task 4: Generalized Docking Engine & JSON Persistence (`src/docking.vala` & `tests/meson/test_log_docking.vala`)

**Files:**
- Create: `src/docking.vala`
- Create: `tests/meson/test_log_docking.vala`
- Modify: `meson.build` (add `'src/docking.vala'` to `smartgit_ui_lib`)
- Modify: `tests/meson/meson.build` (add `test-log-docking`)

**Interfaces:**
- Produces (`SmartGitUI`):
  - `enum DropZone { LEFT, RIGHT, TOP, BOTTOM, CENTER }`
  - `class DockNode`, `class TabGroupNode : DockNode`, `class SplitNode : DockNode`
  - `class DockProfile` (`screen_id`, `string[] panel_order`, `Gee.Map<string, string> panel_titles`, `Gee.Map<string, DropZone> restore_sides`, `Gee.Map<string, double?> restore_ratios`, `LayoutRootFactory default_root_factory`, `string layout_filename`)
  - Profiles: `Docking.LOG_PROFILE`, `Docking.WORKING_TREE_PROFILE`, `Docking.STANDARD_HISTORY_PROFILE`, `Docking.STANDARD_LOCAL_FILES_PROFILE`, `Docking.STANDARD_AGENTS_PROFILE`, `Docking.MAIN_DOCK_PROFILES`
  - `class DockLayoutState` (`move_panel`, `reorder_tab`, `hide_panel`, `show_panel`, `activate_tab`, `reset`, `is_visible`, `find_tab_group`, `iter_tab_groups`)
  - `Docking.layout_to_json(DockLayoutState state)`, `Docking.layout_from_json(Json.Node? root, DockProfile profile)`, `Docking.load_layout(string? path, DockProfile profile)`, `Docking.save_layout(DockLayoutState state, string? path)` (atomic write via temp file + `GLib.File.replace_contents`)
  - `Docking.resolve_layout_path(DockProfile profile, string? explicit_path = null)` (honors `SMARTGIT_UI_LOG_LAYOUT_PATH` for `LOG_PROFILE` when `SMARTGIT_UI_LAYOUT_DIR` unset, and `SMARTGIT_UI_LAYOUT_DIR` for all profiles)
  - `Docking.compute_drop_zone(double width, double height, double x, double y) : DropZone`
  - `class PanelSpec` (`panel_id`, `title`, `Gtk.Widget widget`)
  - `class DockFrame : Gtk.Box`
  - `class DockWorkspace : Gtk.Overlay` (`install_window_actions`, `uninstall_window_actions`, `move_panel`, `reorder_tab`, `hide_panel`, `show_panel`, `set_panel_visible`, `reset_layout`, `activate_tab`, `find_frame_for_panel`, `schedule_save`, `flush_save`, `connect_close_flush`)
  - `Docking.detach_widget(Gtk.Widget widget)`

- [ ] **Step 1: Write `tests/meson/test_log_docking.vala` (TDD)**

Port all 18 tests from `tests/test_log_docking.py` (wrapped in an isolation helper creating/cleaning a temp dir and setting `SMARTGIT_UI_LAYOUT_DIR` / `SMARTGIT_UI_LOG_LAYOUT_PATH` per test so user config is never touched):
- Default 7-panel layout with `["files", "comments"]` stacked
- Stack tab + collapse empty source split
- 4-way split (`LEFT`/`RIGHT`/`TOP`/`BOTTOM`) + separate tab
- Tab reorder (`0..2`, both directions)
- Hide/show all panels + reset + `last_known_group` clearing & `0.50` `graph` restore ratio
- `compute_drop_zone` edges & center
- `Json-GLib` round-trip, atomic save (only `log_layout.json`, zero `.tmp` leftover), recovery from missing/corrupt/partial/duplicate/non-object JSON
- Read-only / directory-as-file permission fallback
- `resolve_layout_path` env override
- `DockWorkspace` widget reparenting, actions, tab activation, `Gtk.Paned` ratio setting, startup without spurious save, D&D target drops (`handle_drop`), self-hover/self-drop/spacer bar drop, `LogWindow` close-without-edits skip save & pending-edit flush (run directly inside `test_main_windows_docking` or with a stub window here and real `LogWindow` in Task 5!).

- [ ] **Step 2: Register `test-log-docking` in `tests/meson/meson.build` and verify initial build fails until `src/docking.vala` exists**

- [ ] **Step 3: Implement `src/docking.vala`**

Important Vala details to enforce cleanly:
- Use `Json.Builder` + `Json.Generator` (`pretty = true`) for writing and `Json.Parser` for reading so layout JSON matches the Python format (`version`, `root`, `hidden_ids`) byte-for-byte semantically.
- Store `DockLayoutState.profile` as non-serialized reference.
- Preserve exact split ratios verified in Task 1..5 of Phase 2:
  - `working_tree_window`: horizontal `0.16`, left vertical `0.33`, right outer vertical `0.65`, right inner vertical `0.56`, top files/commit horizontal `0.62`.
  - `standard_local_files`: vertical `0.56`, left horizontal `0.15`, mid horizontal `0.64`, right vertical (`commit`/`recent_commits`) `0.56`.
  - `standard_history`: vertical `0.56`, left horizontal `0.15`, mid horizontal `0.67`, right vertical `0.42`.
  - `standard_agents`: horizontal `0.22`, vertical `0.78`.
  - `log_window`: vertical `0.56`, left horizontal `0.17`, left vertical `0.34`, right horizontal `0.67`, right vertical `0.38`.
- In `DockWorkspace._build_node`: store closure state in a small `PanedState` helper class attached or captured cleanly per `Gtk.Paned` (`applying_ratio`, `has_initial_span`, `last_span`) so Vala closures never share/corrupt C struct captures; cancel `_save_timer_id` safely in `destroy` signal as well as `flush_save()`.
- Remember `DockFrame` tab bar uses `.sg-dock-tabbar`, `.sg-dock-tab` / `.active`, `.sg-dock-tab-close`, `.sg-dock-frame`, `.sg-dock-drop-preview`, `.sg-dock-empty-state`.

- [ ] **Step 4: Add `'src/docking.vala'` to `meson.build` and run `G_DEBUG=fatal-warnings meson test`**

Run:
```bash
cd /home/az/Projects/az/smartgit && meson compile -C build && G_DEBUG=fatal-warnings meson test -C build test_log_docking -v
```
Expected: All unit + GTK docking tests PASS with zero fatal warnings.

---

### Task 5: Widget Helpers, Window Loader (21 Existing Screens), CLI & Main-Window Docking Tests

**Files:**
- Create: `src/widgets.vala`
- Create: `src/window_loader.vala`
- Create: `src/main.vala`
- Modify: `smartgit-ui`
- Create: `tests/meson/test_main_windows_docking.vala`
- Modify: `meson.build` (add `src/widgets.vala`, `src/window_loader.vala`, `smartgit-ui` binary)
- Modify: `tests/meson/meson.build` (add `test-main-windows-docking`)

**Interfaces:**
- Produces (`SmartGitUI.Widgets`):
  - `clear_listbox`, `clear_box`, `select_row`, `make_lane_swatch`, `disable_horizontal_scroll`, `make_pill`, `make_label`, `state_icon_name`, `state_css_class`, `make_file_row`, `bind_drawing_area`, `populate_diff_side`, `populate_unified_diff_view`, `populate_blame_code_view`, `populate_commit_header`, `populate_agent_log_box`, `populate_agent_sessions_list`, `populate_branch_rows_with_swatches`, `populate_repo_list`, `render_widget_to_png(Gtk.Widget widget, string out_path) throws GLib.Error`
- Produces (`SmartGitUI.WindowLoader`):
  - `ScreenSpec` (`ui_file`, `root_id`, `title`, `mode_page`)
  - `LAUNCHER_SPEC`, `SCREEN_REGISTRY` (initial 21 screens here, extended to 23 in Task 6)
  - `build_screen(string screen_id, Gtk.Application? app = null) throws GLib.Error : Gtk.Window`
  - `get_builder(Gtk.Window win)`, `get_workspace(Gtk.Window win)`, `get_mode_workspaces(Gtk.Window win)` (clean typed wrappers using `GLib.Object.set_data` / `get_data` instead of Python monkey-patched attributes!)
  - `WindowLoader.main_cli(string[] args) : int` (`--list`, `--screen`, `--render-all`) — tested directly from tests or invoked by `src/main.vala`

- [ ] **Step 1: Write `tests/meson/test_main_windows_docking.vala` (TDD)**

Port all tests from `tests/test_main_windows_docking.py` + `LogWindow` live persistence tests from `tests/test_log_docking.py`:
- `test_profiles_default_layouts_moves_hide_restore_and_persistence` (for `WORKING_TREE_PROFILE`, `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`)
- `test_dock_workspace_install_and_uninstall_window_actions`
- `test_log_window_docking_actions_persistence_and_snapshot` & close-without-edits skip
- `test_working_tree_window_docking_actions_persistence_and_snapshot`
- `test_standard_window_modes_docking_persistence_and_snapshots` (`standard_history`, `standard_local_files`, `standard_agents`)
- `test_standard_window_mode_switch_swaps_menu_actions_and_flushes_all_modes`
- `test_default_main_window_dock_frames_fit_within_paned_bounds` (all 5 main views realized at `1600×900`, zero clipping + `std_local_commit_toolbar` `y >= 0`)

- [ ] **Step 2: Implement `src/widgets.vala`, `src/window_loader.vala`, `src/main.vala`**

Key implementation invariants:
- Store builder/workspace pointers on the `Gtk.Window` via `win.set_data<Gtk.Builder>("sg-builder", builder)`, `win.set_data<DockWorkspace>("sg-dock-workspace", ws)`, `win.set_data<Gee.HashMap<string, DockWorkspace>>("sg-mode-workspaces", map)` (plus launcher callback `on_open_window` delegate cleanly typed!).
- Attach UI assets from `/com/syntevo/SmartGitUI/ui/<ui_file>` via `new Gtk.Builder.from_resource(...)`. Destroy sibling top-level `Gtk.Window`s in multi-window `.ui` files (`dialogs_workflow.ui`).
- Configure all 21 screens identically to `src/smartgit_ui/window_loader.py` (all 5 dockable main windows with `_mount_dock_workspace` + `_convert_to_subtoolbar` + `wt_diff_da.set_content_height(48)` + `_activate_mode_workspace`, all 7 tool windows including `conflict_solver` `"Merge Below"` layout, `prefs_window`, `repo_selection_view`, `welcome_wizard`, all 6 existing workflow dialogs, and `launcher_window`).
- `render_widget_to_png`: uses `Gtk.WidgetPaintable`, `Gtk.Snapshot`, `Gsk.CairoRenderer.new()`, `renderer.realize(null)`, `renderer.render_texture(node, bounds)`, `texture.save_to_png(out_path)`.
- `src/main.vala`: CLI parser handling `--list`, `--screen <id>`, `--render-all <out_dir>`, `--help`; prints errors cleanly to stderr and returns non-zero on unknown `--screen`.

- [ ] **Step 3: Update root `smartgit-ui` wrapper & extend `meson.build` / `tests/meson/meson.build`**

Update `smartgit-ui` (executable `+x`):
```bash
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -f "${ROOT}/build/build.ninja" ]]; then
  meson setup "${ROOT}/build" "${ROOT}" >/dev/null
fi
meson compile -C "${ROOT}/build" >/dev/null
exec "${ROOT}/build/smartgit-ui" "$@"
```
Add `'src/widgets.vala'`, `'src/window_loader.vala'` to `smartgit_ui_lib` and add `executable('smartgit-ui', ['src/main.vala'], link_with: smartgit_ui_lib, dependencies: smartgit_deps, install: true)` in `meson.build`.

- [ ] **Step 4: Build & run `test_main_windows_docking` and CLI smoke test**

Run:
```bash
cd /home/az/Projects/az/smartgit && meson compile -C build && G_DEBUG=fatal-warnings meson test -C build test_main_windows_docking -v && ./smartgit-ui --list
```
Expected: `test_main_windows_docking` PASS (including all 5 `1600×900` paned bounds checks), and `./smartgit-ui --list` lists launcher + registered screens.

---

### Task 6: Commit & Add Branch Dialog Configurators, Main-Window Trigger Wiring & 23-Screen Verification Suite

**Files:**
- Modify: `src/window_loader.vala` (register `commit_dialog` & `add_branch_dialog`, implement configurators, wire `commit` & `add_branch` triggers on `working_tree_window` and `standard_*` windows)
- Modify: `src/main.vala` (register `app.commit` and `app.add_branch` application actions forwarding to the active window)
- Create: `tests/meson/test_window_instantiation.vala`
- Modify: `tests/meson/meson.build`

**Interfaces:**
- Consumes UI IDs from Task 1 (`dialog_commit`, `dialog_add_branch`, `std_btn_add_branch`, `btn_open_commit_dialog`, `btn_open_add_branch_dialog`).
- Produces (`SCREEN_REGISTRY` extended to **23 screens**):
  - `"commit_dialog" => ScreenSpec("dialogs_workflow.ui", "dialog_commit", "Commit", null)`
  - `"add_branch_dialog" => ScreenSpec("dialogs_workflow.ui", "dialog_add_branch", "Add Branch", null)`
  - Window helper methods `open_commit_dialog(Gtk.Window parent)` and `open_add_branch_dialog(Gtk.Window parent)` bound to `app.commit` / `win.commit` and `app.add_branch` / `win.add_branch` + `std_btn_add_branch.clicked`.

- [ ] **Step 1: Write `tests/meson/test_window_instantiation.vala` (TDD)**

Covers every remaining assertion from `tests/test_window_instantiation.py` and `tests/test_ui_xml_validation.py` plus interactive testing of the 2 new dialogs:
- `/windows/registry_covers_all_23_screens`: `SCREEN_REGISTRY.size == 23`, includes `"commit_dialog"` & `"add_branch_dialog"`, exact `mode_page` rules.
- `/windows/all_ui_ids_and_types_present`: verifies required widget IDs & types across all 15 GResource `.ui` files (including `dialog_commit` controls, `dialog_add_branch` controls, `std_btn_add_branch`, `btn_open_commit_dialog`, `btn_open_add_branch_dialog`, and static `Gtk.Paned` / bounds checks).
- `/windows/all_23_screens_build_and_render`: builds & presents all 23 screens + `launcher`; renders key PNGs cleanly (with threshold `width >= 380 && height >= 180` for compact modal `add_branch_dialog` and `width >= 500 && height >= 350` for all other screens).
- `/windows/all_19_drawing_areas_attached`: asserts all 19 `Gtk.DrawingArea` widgets exist with positive content size.
- `/windows/standard_mode_switcher` & `/windows/text_tags_and_branch_swatches` & `/windows/conflict_solver_merge_below`.
- `/windows/launcher_opens_all_23_screens` & `/windows/cli_list_and_render_all` (runs CLI subprocess into temp out dir and verifies 24 PNGs!).
- `/dialogs/commit_dialog_interactions`:
  - Verifies `commit_radio_local` starts active (`"8 files (~8)"`), 8 rows populated in `commit_files_list`.
  - Toggling `commit_radio_staged` swaps list to 4 staged rows (`"4 files (~4)"`) and toggling back restores 8 rows.
  - Triggers `Select -> Deselect All` -> `commit_ok_btn.sensitive == false`, `commit_count_label` updates to `"0 of 8 files selected"` or `"0 files (~0)"`; triggers `Select All` + enters text in `commit_message_view` -> `commit_ok_btn.sensitive == true && commit_push_btn.sensitive == true`.
  - Toggling `commit_more_options_check` reveals `commit_more_options_revealer` (`reveal_child == true`).
- `/dialogs/add_branch_dialog_interactions`:
  - Verifies `add_branch_create_btn.sensitive == false && add_branch_checkout_btn.sensitive == false` initially.
  - Setting `add_branch_entry.text = "feature/vala-rewrite"` enables both buttons; whitespace `"   "` disables them again.
  - Selecting suggestion menu action fills `add_branch_entry.text` cleanly.
- `/dialogs/main_window_triggers`:
  - `working_tree_window`: activating `win.commit` opens a modal transient `Gtk.Window` titled `"Commit"`.
  - `standard_history`: clicking `std_btn_add_branch` and activating `win.add_branch` opens a modal transient `Gtk.Window` titled `"Add Branch"`.

- [ ] **Step 2: Register `test-window-instantiation` in `tests/meson/meson.build` and verify initial build fails until dialog wiring is added**

- [ ] **Step 3: Implement `commit_dialog` & `add_branch_dialog` configurators + modal trigger wiring in `src/window_loader.vala` and `src/main.vala`**

Details:
- `_configure_dialog_workflow()` handles `"commit_dialog"`:
  - Registers `SimpleActionGroup` `"dialog"` on `dialog_commit` (`select_all`, `deselect_all`, `invert_selection`), populates checkbox rows using `SampleData.commit_local_files()` / `SampleData.commit_staged_files()`, binds `check.toggled` & `commit_message_view.buffer.changed` to `_update_commit_state()`, connects `commit_more_options_check.toggled` to `commit_more_options_revealer.set_reveal_child(...)`, connects `commit_cancel_btn`/`commit_ok_btn`/`commit_push_btn` to `window.close()`.
- `_configure_dialog_workflow()` handles `"add_branch_dialog"`:
  - Registers `SimpleActionGroup` `"suggest"` (`pick_suggestion(s)` -> populates `add_branch_entry.text` and moves cursor to end), connects `add_branch_entry.changed` to update `add_branch_create_btn.sensitive` & `add_branch_checkout_btn.sensitive`, connects `add_branch_entry.activate` & action buttons to `window.close()`.
- On `working_tree_window`: attach `win.commit` (and `app.commit` if `app != null`) -> `open_commit_dialog(window)`.
- On `standard_*`: attach `win.add_branch` (and `app.add_branch` if `app != null`) and `std_btn_add_branch.clicked` -> `open_add_branch_dialog(window)`.

- [ ] **Step 4: Compile, run all Meson tests, render PNGs, and visually inspect both new dialogs**

Run:
```bash
cd /home/az/Projects/az/smartgit && meson compile -C build && G_DEBUG=fatal-warnings meson test -C build -v
```
Render `commit_dialog.png` and `add_branch_dialog.png` to `/home/az/.gemini/antigravity/brain/106293f2-cf2e-4a5b-8ad9-5960c489fe95/scratch/` with temp layout env vars and inspect both PNGs via `read_file` against the user's original screenshots! Verify banner text, icons (peach commit icon, green branch icon), table columns, checkboxes, focus styles, and footer buttons match faithfully.

---

### Task 7: Remove Python Codebase, Finalize `tests/` & Clean Rebuild Verification

**Files:**
- Move: `tests/meson/*.vala` → `tests/*.vala`, `tests/meson/meson.build` → `tests/meson.build`
- Modify: `meson.build` (`subdir('tests/meson')` → `subdir('tests')`)
- Delete: `src/smartgit_ui/`, `tests/conftest.py`, `tests/test_*.py`, `tests/__pycache__/`, `pyproject.toml`, `.pytest_cache/`, `.ruff_cache/`

**Interfaces:**
- None changed; repository becomes 100% pure Vala + Meson + static `.ui`/CSS/SVG assets.

- [ ] **Step 1: Verify Tasks 1–6 pass completely before deleting any Python file**

Confirm `G_DEBUG=fatal-warnings meson test -C build -v` exits 0 across all suites (`ui`, `unit`, `integration`, etc.).

- [ ] **Step 2: Move Meson test files to `tests/`, update `meson.build`, and delete Python codebase + caches**

```bash
cd /home/az/Projects/az/smartgit && \
  mv tests/meson/*.vala tests/ && \
  mv tests/meson/meson.build tests/meson.build && \
  rmdir tests/meson && \
  rm -rf src/smartgit_ui tests/*.py tests/__pycache__ pyproject.toml .pytest_cache .ruff_cache
```
Update `meson.build`: `subdir('tests/meson')` → `subdir('tests')`.

- [ ] **Step 3: Clean rebuild & full verification from scratch**

Run:
```bash
cd /home/az/Projects/az/smartgit && \
  rm -rf build && \
  meson setup build && \
  meson compile -C build && \
  G_DEBUG=fatal-warnings meson test -C build -v && \
  ./smartgit-ui --list
```
And verify CLI `--render-all` into scratch + check `/home/az/.config/smartgit-ui/` is unchanged:
```bash
SMARTGIT_UI_LAYOUT_DIR=/home/az/.gemini/antigravity/brain/106293f2-cf2e-4a5b-8ad9-5960c489fe95/scratch/final_layout \
SMARTGIT_UI_LOG_LAYOUT_PATH=/home/az/.gemini/antigravity/brain/106293f2-cf2e-4a5b-8ad9-5960c489fe95/scratch/final_layout/log_layout.json \
./smartgit-ui --render-all /home/az/.gemini/antigravity/brain/106293f2-cf2e-4a5b-8ad9-5960c489fe95/scratch/final_renders && \
ls -la --full-time ~/.config/smartgit-ui/
```
Expected: All Meson tests PASS cleanly with zero warnings, 24 PNGs rendered (`launcher` + 23 screens), zero Python files remaining, and `/home/az/.config/smartgit-ui/` untouched.

---

## Plan Self-Review

1. **Spec coverage:**
   - Commit & Add Branch UI + icon + CSS + launcher (`23` screens) + main-window triggers -> Task 1 & Task 6.
   - Meson + GResources + `smartgit_ui_lib` + `smartgit-ui` CLI wrapper -> Task 2 & Task 5.
   - All Vala modules (`theme.vala`, `sample_data.vala`, `renderers.vala`, `docking.vala`, `widgets.vala`, `window_loader.vala`, `main.vala`) -> Tasks 2–6.
   - Full Meson test suite + `xmllint` + `gtk4-builder-tool validate` + visual inspection -> Tasks 1–6.
   - Python removal only after Vala works -> Task 7.
2. **Placeholder scan:** No TBD/TODO/stub steps; every task lists exact files, interfaces, test assertions, and commands.
3. **Type & symbol consistency:** Namespace `SmartGitUI`, classes `Theme`, `SampleData`, `Renderers`, `DockProfile`, `DockLayoutState`, `DockWorkspace`, `DockFrame`, `Widgets`, `WindowLoader`, widget IDs `dialog_commit` / `dialog_add_branch` / `std_btn_add_branch` / `btn_open_commit_dialog` / `btn_open_add_branch_dialog` match consistently across Tasks 1–7 and match the design spec.
