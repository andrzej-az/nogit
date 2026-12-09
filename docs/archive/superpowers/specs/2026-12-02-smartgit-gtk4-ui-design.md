# SmartGit UI Suite in GTK 4 (`.ui` XML + CSS + Python Launcher) — Design Specification

**Date:** 2026-12-02
**Source Reference:** [SmartGit Latest Manual](https://docs.smartgit.dev/latest/manual/) & [DeepGit Latest Manual](https://docs.syntevo.com/DeepGit/Latest/Manual/)
**Target Workspace:** `/home/az/Projects/az/smartgit`
**Stack:** GTK 4 (`4.24.1`, `GtkBuilder` `.ui` XML), GTK CSS (`styles/smartgit-dark.css`), Symbolic SVG Icons (`icons/scalable/actions/`), Python `gi` (`PyGObject 3.58.1` + Cairo `GtkDrawingArea`), `pytest 9.2.0`, `gtk4-builder-tool`, `xmllint`.

---

## 1. Scope & Architecture

This specification defines a faithful **Dark Theme** GTK 4 UI implementation of SmartGit's desktop suite across **21 documented windows/views/dialogs** plus an interactive launcher shell:

### 1.1 Directory Layout
```text
/home/az/Projects/az/smartgit/
├── pyproject.toml
├── styles/
│   └── smartgit-dark.css
├── icons/
│   └── hicolor/scalable/actions/          # Symbolic & color-coded SmartGit action/status SVGs
├── ui/
│   ├── launcher_window.ui                 # Gallery/launcher window to open all 21 SmartGit screens
│   ├── main_standard_window.ui            # 03.1 History, 03.2 Local Files, 03.3 Agents (GtkStack)
│   ├── main_log_window.ui                 # 03.4 Log Window
│   ├── main_working_tree_window.ui        # 03.5 Working Tree Window
│   ├── tool_conflict_solver.ui            # 04.1 Conflict Solver (3-way ours | Working Tree | theirs)
│   ├── tool_compare_editor.ui             # 04.2 Compare Editor (2-pane + overview stripes + Find)
│   ├── tool_index_editor.ui               # 04.3 Index Editor (3-pane HEAD | Index | Working Tree)
│   ├── tool_blame_window.ui               # 04.4 Blame Window (Document + History of current line)
│   ├── tool_investigate_deepgit.ui        # 04.5 Investigate / DeepGit (Blame+Origins perspective)
│   ├── tool_agent_window.ui               # 04.6 Standalone AI Agent Window (multi-repo tabs)
│   ├── tool_scoped_git_log.ui             # 04.7 Git Log (Scoped File Log with ~ refs & tags)
│   ├── prefs_window.ui                    # 05.1 Preferences Window
│   ├── repo_selection_view.ui             # 05.2 Standard Window '+' Repository Selection View
│   ├── welcome_wizard.ui                  # 05.3 Welcome / Setup Wizard
│   └── dialogs_workflow.ui                # 06.1–06.6 (Clone, Repo Settings, Stage View, Interactive Rebase, Merge/Rebase/Cherry-Pick, Credential Helper)
├── src/smartgit_ui/
│   ├── __init__.py
│   ├── theme.py                           # Loads smartgit-dark.css & adds icons/ to Gtk.IconTheme
│   ├── sample_data.py                     # Realistic Odyssey repo commits, refs, diffs, conflicts, blame, AI runs
│   ├── renderers.py                       # Cairo GtkDrawingArea renderers (16-lane commit graph, curved diff/conflict ribbons, overview stripes)
│   ├── window_loader.py                   # Gtk.Builder wrapper, populates models/trees/diffs & attaches Cairo renderers
│   └── app.py                             # Gtk.Application CLI & gallery launcher (--screen <id>, --snapshot <dir>)
└── tests/
    ├── test_ui_xml_validation.py          # xmllint + gtk4-builder-tool validate + Gtk.Builder load for all 15 .ui files
    ├── test_theme_and_icons.py            # CSS zero-warning load + SVG icon resolution check
    └── test_window_instantiation.py       # Realizes all 21 screens/dialogs, populates sample models, checks non-zero geometry & renders PNGs
```

### 1.2 Declarative XML Contract
Every `.ui` file under `ui/`:
- Uses valid GTK 4 `<interface>` XML (`<requires lib="gtk" version="4.0"/>`) with no GTK 3 legacy widgets (`GtkMenuBar`, `GtkToolbar`, `GtkTreeView`, `GtkRadioButton` are replaced by GTK 4 `GtkPopoverMenuBar`, `GtkBox` toolbars with `GtkButton`/`GtkMenuButton`/`GtkToggleButton`, `GtkListBox`/`GtkColumnView`, grouped `GtkCheckButton`, `GtkPaned`, `GtkNotebook`, `GtkStack`, `GtkTextView`, `GtkDrawingArea`).
- Passes both `xmllint --noout` and `gtk4-builder-tool validate` cleanly without deprecation or schema errors.
- Assigns deterministic `id` attributes for top-level windows/dialogs and dynamic containers (graphs, diffs, lists, trees) plus semantic CSS classes (`sg-window`, `sg-menubar`, `sg-toolbar`, `sg-panel-header`, `sg-sidebar`, `sg-pane`, `sg-code-view`, `sg-diff-added`, `sg-diff-modified`, `sg-diff-conflict`, `sg-pill-head`, `sg-pill-local`, `sg-pill-remote`, `sg-pill-tag`, `sg-badge-pass`, `sg-badge-ahead`, `sg-status-bar`, `sg-primary-btn`).
- Separates top-level windows (`GtkWindow` / `GtkApplicationWindow`) so each `.ui` file can be both previewed standalone via `gtk4-builder-tool preview/screenshot` and launched richly populated by `smartgit_ui`.

---

## 2. Dark Theme CSS Specification (`styles/smartgit-dark.css`)

Colors measured directly from SmartGit's Dark Theme screenshots and `theme-customization.html`:

| Semantic Role | CSS Custom Property / Value | Usage |
|---|---|---|
| `@define-color sg_bg_app` | `#1e1e21` | Main panes (Graph, Files, Diff editor, Commit body) |
| `@define-color sg_bg_recessed` | `#17171a` | Sidebars (`My History`, `Branches`, `Directories`), gutters, text inputs |
| `@define-color sg_bg_toolbar` | `#27272b` | Main toolbar, panel headers, sub-toolbars, status bar |
| `@define-color sg_bg_titlebar` | `#2e2e33` | Window headerbar, active tabs (`#3c3c3c` active header) |
| `@define-color sg_bg_row_alt` | `#212124` | Alternating rows, hover highlight |
| `@define-color sg_bg_selection` | `#434e90` | Active selected list/tree/graph row |
| `@define-color sg_border_subtle` | `#353535` | `GtkPaned` separators, pane borders, list dividers |
| `@define-color sg_border_control` | `#515259` | Input/dropdown/button/ref borders |
| `@define-color sg_text_primary` | `#e0e0e0` | Primary labels, commit subjects, code |
| `@define-color sg_text_secondary` | `#cfcfcf` | Toolbar captions, inactive tabs |
| `@define-color sg_text_muted` | `#a0a0a0` | Relative directories, timestamps, line numbers |
| `@define-color sg_accent_primary` | `#2b72d6` | `Commit`/`OK`/`Start` primary buttons, active mode-tab indicator |
| `@define-color sg_ref_head` | `#b95835` | Checked-out `HEAD` pill (`origin = ▶ branch`) |
| `@define-color sg_ref_local` | `#3b4b6b` | Local branch pill |
| `@define-color sg_ref_remote` | `#2b2b30` | Remote ref pill |
| `@define-color sg_ref_tag` | `#3a382c` | Tag pill (`graph.tag`) |
| `@define-color sg_status_ahead` | `#e07b39` | Ahead badge (`+3-1`), push badge (`3`), Journal ahead node |
| `@define-color sg_status_incoming` | `#4ea854` | `[Pass]` badge, clean working-tree dot, incoming node |
| `@define-color sg_status_conflict` | `#d94a38` | Conflict marker, dirty dot, bisect bad dot |
| `@define-color sg_diff_added_bg` | `#364736` | Added diff block (`#006600` inline) |
| `@define-color sg_diff_modified_bg` | `#3a3428` | Modified diff block (`#805500` inline) |
| `@define-color sg_diff_conflict_bg` | `#80200d` | Conflict block & ribbon fill |

Typography uses `Noto Sans` (`11px–13px`) for dense desktop UI and `JetBrains Mono` (`12px`) for code/diff/blame views.

---

## 3. Complete Screen Inventory (All 21 SmartGit Views + Launcher)

1. **Main Windows (5 views across 3 `.ui` files):**
   - `main_standard_window.ui`: `StandardWindow` (`1600×900`) with repo tabs (`odyssey`, `features-odyssey`, `+`), `Local Files [3] | History | Agents [2]` switcher `GtkStack`:
     - **03.1 History** (`page_history`): Accordion sidebar (`My History` expanded, `All Branches + Tags`, `Stashes`, `Reflog`, `Agents`), `All my branches` Graph, Audit Commit + `Changed files`, `Side by Side` Changes diff.
     - **03.2 Local Files** (`page_local_files`): `Directories` tree, `Changed files` with Working Tree / Index separator, `Commit to: <branch>` + mini recent commits graph, `Side by Side` diff.
     - **03.3 Agents** (`page_agents`): Codex/Claude session sidebar with status dots, `Launch Parameters`, collapsible `Bash`/`Tool Uses`, Markdown output, model/effort/worktree/sandboxing composer (`Start`/`Resume`/`Steer`/`Stop`/`Mic`).
   - `main_log_window.ui`: **03.4 Log Window** (`1600×900`) — `Repositories`, `Branches` with colored graph checkboxes + `Recyclable Commits`, full `Graph` with `Filter` (`.*`, anchor, HEAD jump), `Commit`, `Files | Comments`, `Changes`.
   - `main_working_tree_window.ui`: **03.5 Working Tree Window** (`1600×900`) — `Repositories`, `Branches`, split Working Tree & Index `Files` tables with `"196 files hidden"` & status filter icons, `Commit`, `Changes` (`Index vs. Working Tree` + `HEAD ▲` + `>>`/`<<`), `Journal` linear branch view.

2. **Tool Windows (7 `.ui` files):**
   - `tool_conflict_solver.ui` (**04.1 Conflict Solver**, `1520×780`) — Toolbar (`Base Changes`, `Save`, `Prev./Next Change`, `Take Left, Right`, `Take Left`, `Take Right`, `Take Right, Left`, `Left + Merge`, `All`, `Merge + Right`, `Merge Below`, `Prev./Next Conflict`) + 3 code panes (`main ("ours")`, `Working Tree` with `<<<<<<<`/`=======`/`>>>>>>>`, `incoming ("theirs")`) + Cairo conflict/inner-line ribbon gutters + overview stripe.
   - `tool_compare_editor.ui` (**04.2 Compare Editor**, `1440×840`) — Toolbar + inline `Find & Replace` bar + 2 panes (`HEAD` vs `Working Tree`) flanked by outer Cairo overview stripes & viewport thumbs + curved hunk gutter.
   - `tool_index_editor.ui` (**04.3 Index Editor**, `1520×780`) — 3-pane `Repository (HEAD, Read-Only)` | `Index (Editable)` | `Working Tree (Editable)` with `>>` / `<<` / `×` staging controls.
   - `tool_blame_window.ui` (**04.4 Blame Window**, `1440×820`) — Top `View Commit` & `Highlight` (`Age` / `Author` / `Changes Since`), `Document` split (`info area` `SHA | Status | Author | Date | Line` + code), bottom `History of current line` pane.
   - `tool_investigate_deepgit.ui` (**04.5 Investigate — DeepGit**, `1520×840`) — Toolbar + `Blame | Blame+Origins | Origins | Diff | Log` perspective tabs, `Navigation` file history, `Blame` code pane, `Origin Candidates` list, `Diff / Origins` comparison.
   - `tool_agent_window.ui` (**04.6 Standalone AI Agent Window**, `1360×820`) — Multi-repo tabs (`odyssey (1)`, `features-odyssey (2)`), session list, collapsible tool/Git sections, `Steer`/`Stop`/`Resume` prompt bar.
   - `tool_scoped_git_log.ui` (**04.7 Git Log — Scoped File Log**, `1440×820`) — Scoped `Log — propulsion.html` with `Branches`, filtered `Graph` (`~ release/4.2.0`), `Commit` (`same state tags`), `Files`, and two-commit `Changes`.

3. **Preferences, Startup & Core Workflow Dialogs (4 `.ui` files):**
   - `prefs_window.ui` (**05.1 Preferences Window**, `980×700`) — Left search + 16-category tree (`User Interface` active), right form (`Language*`, `Theme*: Dark`, `Double-Clicking Local File`, `File Name Matches*`, `Date/Time Format*`, restart notice, `Cancel` / `OK`).
   - `repo_selection_view.ui` (**05.2 Repository Selection View**, `1200×760`) — Standard Window `+` tab view with search, Favorite (`*`) & grouped repos, `Open Repository…`, `Clone…`, `Init…`.
   - `welcome_wizard.ui` (**05.3 Welcome / Setup Wizard**, `780×560`) — Window style cards (`Standard`, `Log Graph`, `Working Tree`), `Theme: Dark`, `Back` / `Next` / `Finish`.
   - `dialogs_workflow.ui` (**06.1–06.6 Core Workflow Dialogs**) — Six standalone `GtkWindow` dialog definitions in one clean file (`dialog_clone_wizard`, `dialog_repo_settings`, `dialog_stage_view`, `dialog_interactive_rebase`, `dialog_merge_rebase_cherrypick` with in-progress banner, `dialog_credential_helper`).

4. **Gallery & CLI Launcher (`launcher_window.ui` + `src/smartgit_ui/app.py`):**
   - Running `python3 -m smartgit_ui` opens the SmartGit GTK 4 Showcase Launcher listing all 21 screens/dialogs grouped by category so any window opens interactively with one click.
   - Running `python3 -m smartgit_ui --screen <id>` opens any specific window directly; `--render-all <out_dir>` renders PNG screenshots via GTK 4 `Gtk.WidgetPaintable` for headless verification.

---

## 4. Verification Plan

1. **XML & Builder Schema Checks:** Every `.ui` file passes `xmllint --noout` and `gtk4-builder-tool validate`.
2. **CSS & Icon Resolution:** `Gtk.CssProvider` loads `styles/smartgit-dark.css` with zero parsing errors (`parsing-error` signal fails tests); all icon names in `.ui` files exist in `icons/hicolor/scalable/actions/`.
3. **Live GTK 4 Instantiation & Snapshot Render:** `pytest` instantiates every top-level window/dialog via `smartgit_ui.window_loader`, populates realistic sample data & Cairo renderers, verifies positive realized bounds, and exports representative PNGs for visual inspection.
