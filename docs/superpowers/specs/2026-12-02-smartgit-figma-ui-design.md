# SmartGit UI Suite in Figma (Dark Theme) — Design Specification

**Date:** 2026-12-02
**Source Reference:** [SmartGit Latest Manual](https://docs.smartgit.dev/latest/manual/) & [DeepGit Latest Manual](https://docs.syntevo.com/DeepGit/Latest/Manual/)
**Target Platform:** Figma Design File (`SmartGit UI — Dark Theme`) in `Andrzej Zacharski's team` (`team::1709950870134651497`)
**Architecture Approach:** Design-System-First Multi-Page Architecture (Figma Variables + Reusable Component Sets + Composed Screens & Dialogs)

---

## 1. Scope & File Architecture

This specification covers a faithful **Dark Theme** recreation of SmartGit's desktop UI across **6 Figma pages**, built as editable Figma nodes, variables, text styles, SVG icons, and reusable component instances (never flattened screenshots).

### Figma Pages
1. **`01 · Foundations & Tokens`** — Variable collections, semantic color tokens, 16-lane graph connector palette, diff/conflict tokens, spacing/radius scale, and UI + monospace typography ramp.
2. **`02 · UI Components`** — Reusable component sets and components (chrome, toolbars, tabs, trees, file status rows, ref pills, graph rows, diff rows, form controls, and imported SVG icons).
3. **`03 · Main Windows`** — All 3 Main Windows and their documented sub-layouts (`1600×900` desktop frames).
4. **`04 · Tool Windows`** — All standalone tool windows (`Blame`, `Index Editor`, `Conflict Solver`, `Compare Editor`, `Investigate / DeepGit`, `Standalone AI Agent Window`, and `Scoped Git Log`).
5. **`05 · Preferences & Startup`** — `Preferences`, `Repository Selection View (+ Tab)`, and `Welcome / Setup Wizard`.
6. **`06 · Core Workflow Dialogs`** — `Clone Wizard`, `Repository Settings`, `Stage View`, `Interactive Rebase / Squash`, `Merge / Rebase / Cherry-Pick` (+ conflict banner), and `Credential Helper`.

> **Access Prerequisite Note:** `whoami` currently reports `seat: "View"` on `Andrzej Zacharski's team` (`tier: "starter"`). During execution, `create_new_file` will attempt to create the target file under that team; if Figma rejects file creation or writes due to the `View` seat, execution stops immediately and reports the exact error so an Editor/Full seat can be enabled or an editable file URL supplied.

---

## 2. Design Foundations (`01 · Foundations & Tokens`)

### 2.1 Color Variable Collection (`SmartGit / Dark Color`)
Measured directly from SmartGit's official Dark theme interface documentation and `theme-customization.html` keys:

| Token Name | Hex | Scope | Usage |
|---|---|---|---|
| `bg/app` | `#1E1E21` | `FRAME_FILL`, `SHAPE_FILL` | Primary pane canvas (Graph, Files, Diff code area, Commit body) |
| `bg/panel-recessed` | `#17171A` | `FRAME_FILL`, `SHAPE_FILL` | Left sidebars (`My History`, `Branches`, `Directories`), gutters, footer |
| `bg/toolbar` | `#27272B` | `FRAME_FILL`, `SHAPE_FILL` | Top action toolbar, pane headers, sub-toolbars |
| `bg/titlebar` | `#2E2E33` | `FRAME_FILL`, `SHAPE_FILL` | Window titlebar & active tab surface (`#3C3C3C` active window bar) |
| `bg/row-alt` | `#212124` | `FRAME_FILL`, `SHAPE_FILL` | Alternating/grouped graph rows & hover states |
| `bg/selection` | `#434E90` | `FRAME_FILL`, `SHAPE_FILL` | Active row selection across Trees, Graph, Files, and Branches |
| `bg/input` | `#17171A` | `FRAME_FILL`, `SHAPE_FILL` | Filter boxes, commit message editor, preferences inputs |
| `border/subtle` | `#353535` | `STROKE_COLOR` | Pane splitters, section dividers, table gridlines |
| `border/control` | `#515259` | `STROKE_COLOR` | Input borders, dropdowns, buttons, ref borders (`graph.ref.border`) |
| `text/primary` | `#E0E0E0` | `TEXT_FILL` | Commit subjects, active labels, menu items, code identifiers |
| `text/secondary` | `#CFCFCF` | `TEXT_FILL` | Toolbar labels, inactive tab titles, standard tree items |
| `text/muted` | `#A0A0A0` | `TEXT_FILL` | Relative directory paths, timestamps, line numbers, dimmed refs |
| `accent/primary` | `#2B72D6` | `FRAME_FILL`, `SHAPE_FILL` | Primary CTA buttons (`Commit`, `OK`, `Start`), active blue tab indicator |
| `ref/head` | `#B95835` | `FRAME_FILL`, `SHAPE_FILL` | Checked-out `HEAD` branch pill (`origin = ▶ feature/...`) |
| `ref/local` | `#3B4B6B` | `FRAME_FILL`, `SHAPE_FILL` | Local branch pill (`develop`, `main`) |
| `ref/remote` | `#2B2B30` | `FRAME_FILL`, `SHAPE_FILL` | Remote branch pill (`origin/...`) |
| `ref/tag` | `#3A382C` | `FRAME_FILL`, `SHAPE_FILL` | Tag pill (`graph.tag`) |
| `status/ahead` | `#E07B39` | `FRAME_FILL`, `TEXT_FILL` | Outgoing/ahead badge & Journal ahead dots (`ahead#branches`) |
| `status/incoming` | `#4EA854` | `FRAME_FILL`, `TEXT_FILL` | Incoming commits, `[Pass]` CI badge, clean working-tree dot |
| `status/conflict` | `#D94A38` | `FRAME_FILL`, `TEXT_FILL` | Conflict markers, dirty/conflict working-tree icon, bisect bad dot |
| `diff/added-bg` | `#364736` | `FRAME_FILL`, `SHAPE_FILL` | Added diff block background |
| `diff/added-inline` | `#006600` | `FRAME_FILL`, `SHAPE_FILL` | Added inner-line token highlight |
| `diff/modified-bg` | `#3A3428` | `FRAME_FILL`, `SHAPE_FILL` | Modified diff block background |
| `diff/modified-inline` | `#805500` | `FRAME_FILL`, `SHAPE_FILL` | Modified inner-line token highlight |
| `diff/conflict-bg` | `#80200D` | `FRAME_FILL`, `SHAPE_FILL` | Conflict/removed hunk & Conflict Solver ribbon fill |

### 2.2 Graph Connector & Lane Tokens (`Graph Palette`)
16 numbered lane/connector colors (`graph.connector.1` through `graph.connector.16`) plus semantic graph states (`graph.connector.ahead`, `graph.connector.behind`, `graph.connector.common`, `graph.connector.auxiliary`, `graph.headarrow`, `graph.signed`, `graph.dot.bisectGood`, `graph.dot.bisectBad`) for crisp multi-branch commit graphs.

### 2.3 Spacing, Radii & Typography
- **Spacing & Radii Variable Collection (`Spacing & Radii`)**: `space/2` (`2px`), `space/4` (`4px`), `space/6` (`6px`), `space/8` (`8px`), `space/12` (`12px`), `space/16` (`16px`); `radius/xs` (`2px`), `radius/sm` (`3px`), `radius/md` (`4px`), `radius/pill` (`999px`).
- **Typography** (verified against `figma.listAvailableFontsAsync()` at build time, using installed UI Sans such as `Inter` / `Noto Sans` and Monospace such as `JetBrains Mono` / `Roboto Mono`):
  - `UI / Window Title`: `13px` Semi Bold
  - `UI / Menu & Tab`: `12px` Regular / Medium
  - `UI / Panel Header`: `12px` Semi Bold
  - `UI / Body & Tree`: `12px` Regular / Bold (active repo/branch)
  - `UI / Toolbar Caption`: `11px` Regular
  - `UI / Micro Badge`: `10px` Semi Bold
  - `Code / Diff & Blame`: `12px` Monospace (`18px` line height)
  - `Code / Line Number`: `11px` Monospace

---

## 3. Reusable Component System (`02 · UI Components`)

All repeated UI elements are built once as Figma Components / Component Sets and instantiated across screens:
1. **`WindowChrome`** — Linux/desktop titlebar (`32px`, window title, minimize/maximize/close glyphs) + top menu bar (`Repository Edit View Remote Local Branch Query Tools Review Window Help`).
2. **`ToolbarAction`** — Vertical icon + `11px` caption button with variants: `State=Default | Active | Disabled`, `Dropdown=True | False`, and optional numeric badge (`Push [3]`, `Local Files [3]`).
3. **`ModeTab`** — `Local Files` / `History` / `Agents` switcher item (`Active` with `#2B72D6` bottom indicator vs `Inactive`).
4. **`PanelHeader`** — `26px` panel bar with title/tabs (`Files ×`, `Comments`, `Branches ×`, `Graph`, `Commit ×`), inline filter/action icons, and hamburger menu `≡`.
5. **`RepoRow`** — Repository icon + name + `(current-branch)` + favorite `*` / `<bare>` marker (`Active=True | False`).
6. **`BranchTreeRow`** — Disclosure caret, optional Graph lane color checkbox, `▶` HEAD / `▷` same-commit triangle, branch/tag/remote name, tracking state (`=`, `>`, `<`, `= origin`), and ahead/behind pill (`+3-1`).
7. **`FileStatusRow`** — File-state SVG icon (`Modified`, `Staged`, `Added`, `Removed`, `Untracked`, `Missing`, `Renamed`, `Conflict`), filename, `State` column, and muted `Relative Directory`.
8. **`RefPill` & `AuthorBadge`** — `HEAD` pill (`origin = ▶ branch`), remote pill, tag pill (`1 tag`), `[Pass]` CI pill, and `20×20` / `48×48` author initial squares (`SC`, `CL`, `HR`, `MS`, `GG`, `DG`).
9. **`GraphCommitRow`** — Graph lane tracks/dots (`HEAD` ring, commit dot, merge/fork, collapsed `+`, working tree dot), inline ref pills, bold/regular commit subject, `[Pass]` / note icons, author badge, timestamp.
10. **`DiffToolbar` & `DiffLineRow`** — `+1~3  Unified | Side by Side | Compact | Word-Wrap | Ignore WS | ↑ ↓ ≡` header + line-number gutter + syntax-colored code line + hunk connector ribbon (`>>` / `<<` / `x`).
11. **`SearchFilterInput` & `FormControls`** — Filter input with search icon & `.*` regex toggle, Checkbox, Radio, Dropdown, and Primary/Secondary Buttons.
12. **`SVG Icon Set`** — Imported via `figma.createNodeFromSvg()` for crisp 16px/20px vector toolbar and file-status icons (no rotated primitive hacks).

---

## 4. Screen Specifications (`03 · Main Windows` through `06 · Core Workflow Dialogs`)

### Page 3: `03 · Main Windows` (`1600×900` each)
1. **`03.1 Standard Window — History`**
   - Repo tabs (`odyssey`, `features-odyssey`, `+`), `Local Files | History | Agents` bar (`History` active), workflow toolbar (`Pull ▾`, `Push [3]`, `Add Branch`, `Add Tag`, `Merge`, `Rebase`, `Cherry-Pick`, `Revert`, `Discover`).
   - Left accordion (`My History` open with grouped `docs/`, `feature/`, `release/` branches and `+3-1` pills; collapsed `All Branches + Tags`, `Stashes`, `Reflog`, `Agents`).
   - Center `Graph` (`All my branches ▾`, filter & options icons, multi-lane commit history with `origin = ▶` pill, `[Pass]`, `SC`/`CL`/`HR` badges).
   - Right `Commit` audit header (`48×48` `SC` avatar, `Commit 4e1167f1`, `by Stuart Corrans`, message, `branches` links, `Changed files ▾` table).
   - Bottom `Side by Side` Changes pane (`propulsion.html`, curved added `#364736` and modified `#3a3428` connector ribbons, inner-line highlights, wrapped `↳` markers).
2. **`03.2 Standard Window — Local Files`**
   - `Local Files [3]` active; toolbar (`Pull ▾`, `Push [3]`, `Start`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Delete`, `Save Stash`, `Discover`).
   - Left `Directories` tree; center `Changed files ▾` split by Index/Working Tree sash; right `Commit to: feature/...` composer (`Amend last commit`, `Push`, `Commit` button + mini recent commits graph); bottom `Side by Side` Changes pane.
3. **`03.3 Standard Window — Agents`**
   - `Agents` mode tab active with session badge; left repository/session sidebar (`New Codex Conversation`, `New Claude Conversation`, active/unread/read status dots, execution branches); main conversation pane (`Launch Parameters` expandable, collapsible `Bash` / `Tool Uses` / `Sub-agent Activity` sections, Markdown assistant output); bottom prompt composer with Model / Reasoning Effort / Worktree / Sandboxing selectors, `Prompts` history, `Mic`, and `Start` / `Resume` / `Steer` / `Stop` controls.
4. **`03.4 Log Window`**
   - Power-user toolbar (`Pull ▾`, `Sync ▾`, `Push ▾`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Save Stash ▾`, `Apply ▾`, `Blame`, `Investigate`, `Git-Flow ▾`, `Merge`, `Rebase`, `Discover`).
   - Left `Repositories` + `Branches` tree (`HEAD`, colored graph checkboxes on `Local Branches`, `origin`, `Tags`, `Other Refs`, `Recyclable Commits`).
   - Center `Graph` with `Filter` input (`.*`, anchor, HEAD jump, options) and Working Tree node attached to `HEAD`.
   - Right `Commit` audit + `Files | Comments` tabs (with `Name`, `State`, `Relative Directory` + file-type filter toggles); bottom `Changes` pane.
5. **`03.5 Working Tree Window`**
   - Left `Repositories` + `Branches`; top-center `Files` view (`196 files hidden`, `File Filter`, status-filter toggle icons, split Working Tree and Index/Staged tables); top-right `Commit` composer (`Amend last commit`, `Commit`).
   - Middle `Changes` pane (`Index vs. Working Tree`, `HEAD ▲` indicator, `>>` / `<<` hunk stage/unstage buttons); bottom `Journal` linear branch view (orange ahead, green incoming, gray common dots).

### Page 4: `04 · Tool Windows`
1. **`04.1 Conflict Solver` (`1520×780`)** — `[README.md] - Conflict Solver`, menu `File Edit View Go To Window`, toolbar (`Base Changes`, `Save`, `Prev./Next Change`, `Take Left, Right`, `Take Left`, `Take Right`, `Take Right, Left`, `Left + Merge`, `All` active, `Merge + Right`, `Merge Below`, `Prev./Next Conflict`). Three panes: `main ("ours", f70e9570)` | `Working Tree` (showing `<<<<<<< HEAD` / `=======` / `>>>>>>> incoming` conflict blocks) | `incoming ("theirs", 8bddecb5)` with `#80200d` conflict ribbons and `#805500` inner-line change ribbons + right conflict overview stripe.
2. **`04.2 Compare Editor` (`1440×840`)** — `Compare — propulsion.html`, toolbar (`Save`, `Prev. Change`, `Next Change`, `Unified / Side by Side`, `Compact`, `Word-Wrap`, `Ignore WS`, inline `Find` bar with case/regex toggles), 2-pane diff with outer vertical overview stripes + viewport thumb and `>>` / `<<` inline apply/revert arrows.
3. **`04.3 Index Editor` (`1520×780`)** — 3-pane staging editor (`Repository (HEAD)` read-only | `Index` editable | `Working Tree` editable), toolbar (`Save`, `Prev./Next Change`, `Stage Hunk >>`, `Unstage Hunk <<`, `Revert Hunk x`), and synchronized diff connectors between all 3 panes.
4. **`04.4 Blame Window` (`1440×820`)** — `Blame — propulsion.html`; top `Document` view with control bar (`View Commit` selector, `Highlight`: `Changes Since` / `Age (Commit Index | Time)` / `Author`), left `info area` (`SHA`, `Status` `~`/`M`, `Author`, `Date`, `Line`), right read-only syntax/age-highlighted code; bottom `History of current line` pane showing past/future line revisions with pale active-line border.
5. **`04.5 Investigate — DeepGit` (`1520×840`)** — `DeepGit — propulsion.html` in `Blame+Origins` perspective; top toolbar (`Open`, `Blame (go deeper)`, `Follow Renames`, `Ignore Whitespace`, perspective tabs `Blame | Blame+Origins | Origins | Diff | Log`); left `Navigation` file-commit graph; top-right `Blame` pane highlighting target block; bottom-left `Origin Candidates` table (similarity %, commit, author, file path); bottom-right `Diff / Origins` preview.
6. **`04.6 Standalone AI Agent Window` (`1360×820`)** — Multi-repository tab bar (`odyssey (1)`, `features-odyssey (2 running)`, `+`), left session list (`Codex` / `Claude` threads with running/unread/read indicators), right conversation header + collapsible tool/Git sections + bottom `Steer` / `Stop` / `Resume` prompt input.
7. **`04.7 Git Log (Scoped File Log)` (`1440×820`)** — `Log — propulsion.html` opened via `Query -> Log` on a single file: `Branches` selector, filtered `Graph` showing `~` mapped refs and `same state tags`, `Commit` details, and `Changes` comparison between two selected historical commits.

### Page 5: `05 · Preferences & Startup`
1. **`05.1 Preferences Window` (`980×700`)** — Searchable left tree (`Main Window`, `Commands`, `Git Executable`, `Git Config`, `Authentication`, `User Interface` selected, `Built-In Text Editors`, `Spell Checker`, `Keyboard Shortcuts`, `Hosting Providers`, `Tools`, `AI Integration -> Codex / Claude`, `Proxy`, `SmartGit Updates`, `Privacy`, `Low-level Properties`), right `User Interface` panel (`Language*`, `Theme*: Dark (independent of system)`, `Double-Clicking Local File`, `File Name Matches*`, `Date/Time Format*`, restart notice, `Cancel` / `OK`).
2. **`05.2 Standard Window — Repository Selection View` (`1200×760`)** — `+` new repository tab view showing search filter, favorite `*` & grouped repositories, recent paths, and `Open Repository` / `Clone…` / `Init…` actions.
3. **`05.3 Welcome / Setup Wizard` (`780×560`)** — Startup window style selector cards (`Standard (workflow oriented)`, `Log Graph (commit oriented)`, `Working Tree (file oriented)`), theme selector (`Dark`), and `Back` / `Next` / `Finish` footer.

### Page 6: `06 · Core Workflow Dialogs`
Structured grid of 6 dialog frames (`560–760px` wide):
1. **`06.1 Clone Wizard`** — Hosting provider icon strip (`GitHub`, `GitLab`, `Azure DevOps`, `Bitbucket`), URL / repository browser tree (`User` & `Organization` repos), `Next` / `Shallow Depth` / `Include Submodules` / `Credential Helper` checkbox.
2. **`06.2 Repository Settings`** — Left categories (`Git Config`, `Credential Helper`, `Tag-Grouping`, `Remotes`, `Git LFS`), right `Tag-Grouping` + `Credential Helper` form controls.
3. **`06.3 Stage View Dialog`** — File checklist (`Name`, `State`, `Relative Directory`) + inline diff preview for selecting files when staging/unstaging with no selection.
4. **`06.4 Interactive Rebase / Squash`** — Commit sequence table (`Action` dropdown: `Pick` / `Squash` / `Reword` / `Edit` / `Drop`, SHA, message, author), consolidated commit message editor, `Credit contributors`, `Start Rebase`.
5. **`06.5 Merge / Rebase / Cherry-Pick Dialog`** — Target/source ref selector, options (`Create Merge Commit`, `Fast-Forward`, `Rebase Interactive`, `Append source commit ID`), plus an inline `Merge / Rebase in Progress` repository banner (`Continue`, `Skip`, `Abort`, `Conflict Solver`).
6. **`06.6 Credential Helper Dialog`** — CLI authentication prompt (`Master Password` / `Hosting Provider` account profile selector, `Remember selection`, `Cancel` / `Authenticate`).

---

## 5. Verification Plan (Post-Build)

After constructing the Figma file sequentially per `figma-use` and `figma-generate-design` / `figma-generate-library` rules:
1. Verify all variable collections, modes, scopes, and text styles exist and are bound (no hardcoded raw hex fills where semantic tokens apply).
2. Read back descendant counts, node types, and font families across pages (`assert font family matches verified UI Sans & Monospace fonts`).
3. Capture composition screenshots of each page/screen via `get_screenshot` or `node.screenshot()` to confirm zero clipped text, zero overlapping panels, crisp SVG icons, and faithful Dark Theme contrast, fixing any defects with targeted patches.
