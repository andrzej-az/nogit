# SmartGit GTK 4 Vala + Meson Rewrite & Commit / Add Branch Dialogs — Design Specification

**Date:** 2026-12-03
**Target Workspace:** `/home/az/Projects/az/smartgit`
**Status:** Draft for review

---

## 1. Goal & Scope

1. Add two missing standalone workflow dialogs modeled directly on SmartGit:
   - **Commit** dialog (`commit_dialog` / `dialog_commit`)
   - **Add Branch** dialog (`add_branch_dialog` / `dialog_add_branch`)
2. Wire both dialogs into the launcher (`21 → 23` registered screens) and existing main-window actions/buttons (`Local -> Commit...` in `working_tree_window`, `Branch -> Add Branch...` and the `Add Branch` toolbar button in `standard_*` windows).
3. Rewrite the entire Python/PyGObject codebase (`src/smartgit_ui/*.py`, `tests/*.py`, `smartgit-ui`, build/test configuration) into native **Vala** built and tested with **Meson**.
4. Keep pure GTK 4 UI widgets (`<requires lib="gtk" version="4.0"/>` across all `.ui` files; zero `libadwaita-1` or `libpanel-1` dependencies).
5. Preserve existing UI assets (`ui/*.ui`, `styles/smartgit-dark.css`, `icons/hicolor/**`) and existing feature parity (all 23 screens, Cairo renderers, 5 dockable main window views with JSON layout persistence, PNG snapshot rendering, CLI `--list` / `--screen` / `--render-all`).
6. Remove Python source (`src/smartgit_ui/`), `pyproject.toml`, Python tests (`tests/*.py`), and Python cache directories (`__pycache__/`, `.pytest_cache/`, `.ruff_cache/`) **only once** the Vala build, CLI wrapper, and full `meson test` parity suite pass.

---

## 2. Build System, Dependencies & Assets (Meson)

### 2.1 Root `meson.build`

- Project declaration: `project('smartgit-ui', 'vala', 'c', version: '0.1.0', meson_version: '>= 0.62')`.
- Required dependencies (verified installed):
  - `gtk4` (`>= 4.12`, system `4.24.1`)
  - `gio-2.0`, `glib-2.0`, `gobject-2.0` (`2.90.1`)
  - `cairo` (`1.18.6`), `pangocairo` (`1.58.2`)
  - `json-glib-1.0` (`1.10.8`)
  - `gee-0.8` (`0.20.8`)
  - `m` library via `cc.find_library('m', required: false)`
- Core targets:
  1. **Compiled GResources (`resources/smartgit.gresource.xml`):** Compiled via `gnome.compile_resources('smartgit-resources', 'resources/smartgit.gresource.xml', source_dir: meson.project_source_root())`. Bundles:
     - All 15 `ui/*.ui` files under `/com/syntevo/SmartGitUI/ui/`
     - `styles/smartgit-dark.css` under `/com/syntevo/SmartGitUI/styles/smartgit-dark.css`
     - All SVG icons and `index.theme` under `/com/syntevo/SmartGitUI/icons/hicolor/...`
  2. **`smartgit_ui_lib` (`static_library`):** Compiles `src/theme.vala`, `src/sample_data.vala`, `src/renderers.vala`, `src/docking.vala`, `src/window_loader.vala`, plus compiled GResource sources.
  3. **`smartgit-ui` (`executable`, `install: true`):** Compiles `src/main.vala`, linking `smartgit_ui_lib`.
  4. **Test targets (`meson test -C build`):** Native Vala `GLib.Test` executables linked against `smartgit_ui_lib`, plus Meson external program tests for `xmllint` and `gtk4-builder-tool`.

### 2.2 Root Launcher Script (`./smartgit-ui`)

- Keeps existing developer invocation (`./smartgit-ui --list`, `./smartgit-ui --screen <id>`, `./smartgit-ui --render-all <dir>`):
  - Configures `build/` with `meson setup build` if `build/build.ninja` is absent.
  - Compiles cleanly via `meson compile -C build` (quiet no-op when up to date).
  - Replaces itself via `exec build/smartgit-ui "$@"`.

---

## 3. Vala Architecture (`namespace SmartGitUI`)

### 3.1 `src/theme.vala`

- Registers bundled GResource CSS (`/com/syntevo/SmartGitUI/styles/smartgit-dark.css`) via `Gtk.CssProvider.load_from_resource()` onto the default or supplied `Gdk.Display`, collecting any `parsing_error` diagnostics cleanly (`assert errors.size == 0` in tests).
- Sets dark theme preference (`gtk-application-prefer-dark-theme` and `gtk-interface-color-scheme` when present).
- Registers the bundled icon theme resource path on `Gtk.IconTheme.get_for_display(...)` (`add_resource_path("/com/syntevo/SmartGitUI/icons/hicolor")` or `/com/syntevo/SmartGitUI/icons`, verified via `has_icon` across `REQUIRED_ICONS` — all 32 existing symbolic icons plus `sg-commit-dialog-symbolic`).
- Parses `@define-color sg_*` CSS variables from the GResource stylesheet stream via `GLib.Regex` so `Renderers` reads exact theme palette hex colors.

### 3.2 `src/sample_data.vala`

- Strongly typed immutable data classes (`RepoEntry`, `BranchEntry`, `RefPill`, `GraphCommit`, `JournalCommit`, `FileEntry`, `CommitDialogFile`, `RibbonSpec`, `ConflictPaneData`, `AgentMessage`, `AgentSession`, `BlameLine`, `DeepGitCandidate`) preserving exact repository names, commits, branch pills, diffs, conflict snippets, blame annotations, and AI agent transcripts.
- Adds realistic `Local Changes` (`8 files`, including `en.json`, `fancom.eyegrow.yaml`, `eyegrow_device.hh`, `poller.hh`, `properties.hh`, etc. or matching project files) and `Staged Changes` collections for `CommitDialog` toggling.

### 3.3 `src/renderers.vala`

- Ports all Cairo + PangoCairo drawing callbacks verbatim in layout and palette:
  - `draw_commit_graph`
  - `draw_journal_graph`
  - `draw_diff_ribbons`
  - `draw_conflict_ribbons`
  - `draw_overview_stripe`
  - `draw_lane_swatch`

### 3.4 `src/docking.vala`

- Full 1:1 port of the generalized `DockProfile`, `DockNode` (`TabGroupNode`, `SplitNode`), `DockLayoutState`, `DockFrame`, and `DockWorkspace`:
  - Uses `json-glib-1.0` (`Json.Builder`, `Json.Parser`, `Json.Generator`) for strict `version: 1` layout serialization/deserialization, corrupted/partial JSON fallback recovery, and duplicate/unknown panel validation.
  - Preserves `resolve_layout_path()` using `SMARTGIT_UI_LAYOUT_DIR` / `SMARTGIT_UI_LOG_LAYOUT_PATH` (defaulting to `Environment.get_user_config_dir()/smartgit-ui`) and atomic temp+replace saves.
  - Preserves all 5 profiles (`LOG_PROFILE`, `WORKING_TREE_PROFILE`, `STANDARD_HISTORY_PROFILE`, `STANDARD_LOCAL_FILES_PROFILE`, `STANDARD_AGENTS_PROFILE`) with exact panel IDs, titles, `restore_sides`, `restore_ratios`, and verified split ratios (including the `0.65`/`0.56` `working_tree_window` and `0.56` `standard_local_files` geometry fixes).
  - Preserves `DockFrame` (single-tab-always-shown tab bar, close button, drag handle, D&D `Gtk.DragSource` / `Gtk.DropTarget`), `DockWorkspace` (drop preview `Gtk.Overlay`, debounced `Timeout.add` save with clean timer cancellation in `flush_save()`, `EmptyState` restore banner), and `install_window_actions` / `uninstall_window_actions` on `Gtk.ApplicationWindow`.

### 3.5 `src/window_loader.vala` & `src/main.vala`

- `SCREEN_REGISTRY` holds all **23 screens** (`21` existing + `"commit_dialog"` + `"add_branch_dialog"`), plus `LAUNCHER_SPEC`.
- Loads UI definitions from GResource paths via `Gtk.Builder.from_resource(...)`, extracts target root `Gtk.Window`, and destroys sibling top-level `Gtk.Window`s in multi-window `.ui` files (`dialogs_workflow.ui`).
- Ports every configurator helper:
  - `_configure_standard_window`: 3 independent `DockWorkspace`s (`page_history`, `page_local_files`, `page_agents`), dynamic `standard_panels_menu_section` (`Gio.Menu`) updates, action swapping, multi-mode `close_request` save flush, plus wiring `Branch -> Add Branch...` and `std_btn_add_branch` to open `add_branch_dialog`.
  - `_configure_log_window`, `_configure_working_tree_window` (including `wt_diff_da.set_content_height(48)` and wiring `Local -> Commit...` to open `commit_dialog`), `_configure_conflict_solver` (`All` ↔ `Merge Below`), `_configure_compare_editor`, `_configure_index_editor`, `_configure_blame_window`, `_configure_deepgit_window`, `_configure_agent_window`, `_configure_scoped_log_window`, `_configure_prefs_window`, `_configure_repo_selection`, `_configure_dialog_workflow`, and `_configure_launcher_window`.
- `render_widget_to_png(Gtk.Widget widget, string out_path)`: pumps `GLib.MainContext.default()`, renders via `Gtk.WidgetPaintable` → `Gtk.Snapshot` → `Gsk.CairoRenderer` onto `Cairo.ImageSurface` and writes PNG cleanly.
- `src/main.vala`: `Gtk.Application` (`com.syntevo.SmartGitUI`, `ApplicationFlags.NON_UNIQUE`) + CLI parser supporting `--list`, `--screen <id>`, `--render-all <dir>`, `--help`. Also exposes `app.commit` and `app.add_branch` application actions when an `Application` is active.

---

## 4. New Dialogs & Main-Window Integration

### 4.1 Commit Dialog (`dialog_commit` / `commit_dialog` in `ui/dialogs_workflow.ui`)

Matches the Commit modal screenshot:
- **Window:** `GtkWindow` (`id="dialog_commit"`, `title="Commit"`, `default-width="610"`, `default-height="540"`, `.sg-window`) with `GtkHeaderBar` (`show-title-buttons="true"`).
- **Top Banner:**
  - Left column: bold `"Commit local or staged changes"` title (`sg-dialog-banner-title`) + indented `"Select the files you want to commit and provide a commit message."` subtitle.
  - Right: new `sg-commit-dialog-symbolic.svg` (`pixel-size="32"`) styled peach/coral via CSS class `.sg-icon-commit-dialog`.
- **Mode & Count Strip:**
  - Radio buttons (`GtkCheckButton` group): `commit_radio_staged` (`"Staged Changes"`) and `commit_radio_local` (`"Local Changes"`, active by default).
  - Right-aligned summary label `commit_count_label` (`"8 files (~8)"` / updates dynamically when toggled or checked) + `commit_info_btn` info badge/tooltip (`GtkMenuButton` popover explaining local vs staged commit behavior).
- **Checklist Table (`GtkFrame`):**
  - Header bar: empty `26px` checkbox spacer, `Name` (`hexpand`), `Directory` + upward sort chevron `▲`.
  - Scrollable `GtkListBox` (`commit_files_list`): rows contain `GtkCheckButton` (interactive check toggle updating count/button sensitivity), reddish file icon (`sg-file-modified-symbolic` / state icon tinted `.sg-commit-file-icon`), filename, and directory. Toggling between `Local Changes` and `Staged Changes` repopulates the list cleanly.
- **Selection Controls:**
  - Right-aligned `commit_select_btn` (`GtkMenuButton` labeled `"Select"` with dropdown popover actions: `Select All`, `Deselect All`, `Invert Selection`).
- **Commit Message & Options:**
  - `"Commit Message:"` label + `GtkFrame` → `GtkScrolledWindow` → `GtkTextView` (`id="commit_message_view"`).
  - `GtkCheckButton` `id="commit_amend_check"` (`"Amend last commit"`).
  - `GtkCheckButton` `id="commit_more_options_check"` (`"More Options"`) controlling `GtkRevealer` `id="commit_more_options_revealer"` (displays optional `--signoff`, `--no-verify`, and author override entry when toggled on).
- **Action Footer (right-aligned):**
  - `Cancel` (`id="commit_cancel_btn"`) → closes dialog.
  - `Commit` (`id="commit_ok_btn"`) & `Commit & Push` (`id="commit_push_btn"`) → dynamically `sensitive = (checked_count > 0 && message.strip().length > 0)`; clicking closes dialog cleanly.

### 4.2 Add Branch Dialog (`dialog_add_branch` / `add_branch_dialog` in `ui/dialogs_workflow.ui`)

Matches the Add Branch modal screenshot:
- **Window:** `GtkWindow` (`id="dialog_add_branch"`, `title="Add Branch"`, `default-width="420"`, `default-height="210"`, `resizable="false"` or compact default, `.sg-window`) with `GtkHeaderBar` (`show-title-buttons="true"`).
- **Top Banner:**
  - Left column: bold `"Add branch at current HEAD commit"` title (`sg-dialog-banner-title`) + indented `"Enter the name of the local branch to create."` subtitle.
  - Right: `sg-branch-symbolic` (`pixel-size="32"`) styled bright green via CSS class `.sg-icon-add-branch`.
- **Input Row:**
  - `"Branch:"` label + composite editable combo (`GtkBox` `.sg-combo-entry`): `GtkEntry` (`id="add_branch_entry"`, blue focus outline matching theme) paired with `GtkMenuButton` (`id="add_branch_suggestions_btn"`, down-arrow icon) offering quick prefix/recent suggestions (`feature/`, `bugfix/`, `hotfix/`, `release/4.2.x`, `feature/keyboard-shortcuts`).
- **Action Footer (right-aligned):**
  - `Cancel` (`id="add_branch_cancel_btn"`) → closes dialog.
  - `Add Branch` (`id="add_branch_create_btn"`) & `Add Branch & Checkout` (`id="add_branch_checkout_btn"`) → disabled while `add_branch_entry.text.strip() == ""` and enabled once non-empty; `Enter` inside `add_branch_entry` activates when valid.

### 4.3 Launcher & Trigger Wiring

- [launcher_window.ui](file:///home/az/Projects/az/smartgit/ui/launcher_window.ui):
  - Group 4 (`Workflow Dialogs`) updated to `"8 dialogs"` with row 2 buttons `btn_open_commit_dialog` and `btn_open_add_branch_dialog`.
  - Bottom `launcher_status_label` updated to `"Ready — 23 SmartGit screens registered"` (`smartgit-ui · Vala GTK 4 Dark Theme`).
- Main windows:
  - [main_working_tree_window.ui](file:///home/az/Projects/az/smartgit/ui/main_working_tree_window.ui#L47): wire `app.commit` / `win.commit` to open `commit_dialog` transiently on the parent window.
  - [main_standard_window.ui](file:///home/az/Projects/az/smartgit/ui/main_standard_window.ui#L47): add `id="std_btn_add_branch"` on the toolbar `Add Branch` button and wire both it and `app.add_branch` / `win.add_branch` to open `add_branch_dialog` transiently on the parent window.

---

## 5. Verification Plan & Python Cleanup Gate

All tests run under `meson test -C build` with `SMARTGIT_UI_LAYOUT_DIR` and `SMARTGIT_UI_LOG_LAYOUT_PATH` pointed to `g_mkdtemp` directories per test so `/home/az/.config/smartgit-ui/` is never read or modified:

1. **XML & Builder Checks (Meson tests):**
   - `ui-xmllint`: `xmllint --noout ui/*.ui`
   - `ui-gtk4-builder`: `gtk4-builder-tool validate ui/*.ui`
2. **Native Vala `GLib.Test` Executables (`tests/*.vala`):**
   - `test_theme_and_icons.vala`: dark CSS loads with 0 `parsing_error`s; all `REQUIRED_ICONS` (including `sg-commit-dialog-symbolic`) resolve in `Gtk.IconTheme`.
   - `test_renderers.vala`: palette extraction and Cairo image surface smoke/non-blank pixel checks across all 5 Cairo renderer entrypoints.
   - `test_log_docking.vala`: full unit + GTK D&D + persistence + edge-case coverage mirroring existing `test_log_docking.py`.
   - `test_main_windows_docking.vala`: `DockProfile` unit tests, `uninstall_window_actions`, `working_tree_window`, all 3 `standard_*` modes, mode switching & multi-mode close-request save flush, plus `1600×900` realized `Gtk.Paned` bounds check (`0` clipping across all 5 main window views).
   - `test_window_instantiation.vala`: asserts all `23` screens in `SCREEN_REGISTRY`, verifies all UI IDs & GTK widget types across all 15 `.ui` files (including `dialog_commit` and `dialog_add_branch` controls), launcher opens all 23 screens, CLI `--list` and `--render-all` produce non-blank PNGs (threshold `380×180` for compact modal `add_branch_dialog`; `500×350` for all other 22 screens + launcher), `conflict_solver` `"Merge Below"` layout, `standard_*` mode switching, `CommitDialog` mode-toggle / `Select All`/`Deselect All` / sensitivity / `More Options`, `AddBranchDialog` entry sensitivity / suggestion pick, and main-window trigger wiring for both dialogs.
3. **Visual Inspection & Fatal Warnings:**
   - Render `commit_dialog` and `add_branch_dialog` (plus representative main windows) via `build/smartgit-ui --render-all` or direct PNG render into a scratch folder and visually inspect against the user's screenshots.
   - Run `G_DEBUG=fatal-warnings meson test -C build`.
4. **Python Removal:**
   - Only after every check in (1)–(3) passes cleanly, remove `src/smartgit_ui/`, `tests/*.py`, `pyproject.toml`, `__pycache__/`, `.pytest_cache/`, and `.ruff_cache/`, then re-run `meson test -C build` and `./smartgit-ui --list` to confirm the clean Vala-only repository builds and passes from scratch.
