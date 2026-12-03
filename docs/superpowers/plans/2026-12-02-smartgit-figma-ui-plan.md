# SmartGit UI Suite in Figma (Dark Theme) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the complete SmartGit Dark Theme UI suite (foundations, reusable component kit, 5 Main Window views, 7 Tool Windows, 3 Preferences/Startup views, and 6 Core Workflow Dialogs) as an editable multi-page Figma Design file.

**Architecture:** A design-system-first 3-page Figma architecture (adapted for the Figma Starter 3-page limit using labeled `SectionNode` groups per domain) constructed sequentially via the `figma_figma` MCP server (`create_new_file`, `create_session`, `get_libraries`, `search_design_system`, `use_figma`, `get_screenshot`). All colors, spacing, radii, and typography live in Figma Variables and Text Styles; repeated UI elements are authored once as Component Sets / SVG Components and instantiated across all 21 screens. Persistent node/variable/component IDs are stored in `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json` between sequential calls.

**Tech Stack:** Figma MCP (`figma_figma`), Figma Plugin API (`use_figma` JavaScript), SmartGit Latest Manual (`https://docs.smartgit.dev/latest/manual/`), DeepGit Latest Manual (`https://docs.syntevo.com/DeepGit/Latest/Manual/`), Node/Python state helpers.

**Spec:** [`docs/superpowers/specs/2026-12-02-smartgit-figma-ui-design.md`](file:///home/az/Projects/az/smartgit/docs/superpowers/specs/2026-12-02-smartgit-figma-ui-design.md)

## Global Constraints

- **Mandatory Skills:** Load `figma-create-new-file` before `create_new_file`, and load `figma-use`, `figma-generate-library`, and `figma-generate-design` before mutating `use_figma` calls. Pass `skillNames` on every `use_figma` call (`"figma-use,figma-generate-library"` or `"figma-use,figma-generate-design"`).
- **Starter Plan 3-Page Mapping:** All 6 spec groups live in 3 Figma pages organized by `SectionNode`s:
  - Page 1 `"01 · Foundations & Components"` (`Section: Foundations & Tokens` at `x=0`, `Section: UI Components & Icons` at `x=1800`)
  - Page 2 `"02 · Main Windows"` (`Section: Main Windows` for `03.1`–`03.5`)
  - Page 3 `"03 · Tools, Preferences & Dialogs"` (`Section: Tool Windows` at `y=0`, `Section: Preferences & Startup` at `y=1960`, `Section: Core Workflow Dialogs` at `y=2920`)
- **Sequential Mutations:** NEVER run mutating `use_figma` calls in parallel against the Figma file. Wait for each call to finish and persist returned IDs into `smartgit-figma-state.json` before starting the next.
- **One Page Switch Per Script:** Call `await figma.setCurrentPageAsync(page)` at most once per `use_figma` script; resolve `page` by saved page ID.
- **No Flattened Screenshots:** Never upload or embed full-UI or partial-UI screenshots inside the deliverable Figma file. All screens must be editable frames, text, component instances, and SVG vectors (`figma.createNodeFromSvg()`).
- **Plugin API Rules:** Colors in `{r, g, b}` 0–1 range (paint opacity at paint level; `{r, g, b, a}` only for `COLOR` variable values); `await` every Promise; load fonts before any text write (`listAvailableFontsAsync()` first); set `variable.scopes` explicitly (never leave `ALL_SCOPES`); `resize()` before `layoutSizingHorizontal/Vertical` (`resizeWithoutConstraints()` on Section/ComponentSet); use `textAutoResize = "HEIGHT"` + `FIXED` width for wrapping text; return all `createdNodeIds` / `mutatedNodeIds`.

---

### Task 1: Create Figma File, Session, Library Check, 3-Page Skeleton & Font Resolution

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: Existing `state.fileKey` (`sA6mBFt7Ju3vval2umFz5i`), `state.sessionId` (`34e81e1e-0306-49d4-8dbf-ce291c4e19aa`), `state.fonts` (`Noto Sans` + `JetBrains Mono`)
- Produces: `state.pages` (`"01 · Foundations & Components"`, `"02 · Main Windows"`, `"03 · Tools, Preferences & Dialogs"`) and `state.sections` (`foundations`, `components`, `mainWindows`, `toolWindows`, `prefsStartup`, `dialogs`)

- [ ] **Step 1: Reuse already-created Figma file & session (`sA6mBFt7Ju3vval2umFz5i`)**

Verify `smartgit-figma-state.json` has `fileKey: "sA6mBFt7Ju3vval2umFz5i"` and `sessionId: "34e81e1e-0306-49d4-8dbf-ce291c4e19aa"`. (File, session, library discovery, and font verification already completed cleanly.)

- [ ] **Step 2: Initialize the 3 Figma pages & labeled `SectionNode`s via `use_figma`**

Run one `use_figma` call (`skillNames: "figma-use,figma-generate-library"`) on `sA6mBFt7Ju3vval2umFz5i`:
```javascript
const PAGE_NAMES = [
  "01 · Foundations & Components",
  "02 · Main Windows",
  "03 · Tools, Preferences & Dialogs"
];

const firstPage = figma.root.children[0];
firstPage.name = PAGE_NAMES[0];
const pages = { [PAGE_NAMES[0]]: firstPage.id };

for (let i = 1; i < PAGE_NAMES.length; i++) {
  const p = figma.root.children[i] || figma.createPage();
  p.name = PAGE_NAMES[i];
  pages[PAGE_NAMES[i]] = p.id;
}

await figma.setCurrentPageAsync(firstPage);
const secFoundations = figma.createSection();
secFoundations.name = "01 · Foundations & Tokens";
secFoundations.x = 0; secFoundations.y = 0;
secFoundations.resizeWithoutConstraints(1680, 1200);

const secComponents = figma.createSection();
secComponents.name = "02 · UI Components & SVG Icons";
secComponents.x = 1800; secComponents.y = 0;
secComponents.resizeWithoutConstraints(2200, 1800);

return {
  createdNodeIds: [pages[PAGE_NAMES[1]], pages[PAGE_NAMES[2]], secFoundations.id, secComponents.id],
  mutatedNodeIds: [firstPage.id],
  pages,
  sectionsPage1: { foundations: secFoundations.id, components: secComponents.id }
};
```
Then run one `use_figma` call for Page 2 (`"02 · Main Windows"`) creating `SectionNode` `"03 · Main Windows"` (`x=0, y=0, 5200×2100`), and one `use_figma` call for Page 3 (`"03 · Tools, Preferences & Dialogs"`) creating 3 `SectionNode`s (`"04 · Tool Windows"` at `x=0, y=0, 6280×1840`; `"05 · Preferences & Startup"` at `x=0, y=1960, 3360×880`; `"06 · Core Workflow Dialogs"` at `x=0, y=2960, 2520×1340`).

- [ ] **Step 3: Persist updated 3-page & section IDs to state ledger**

Update `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json` with `pages`, `sections`, and clear `task1Status: "DONE"`.

---

### Task 2: Build Foundations, Variables, Text Styles & Specimen Page (`01 · Foundations & Tokens`)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["01 · Foundations & Components"]`, `state.sections.foundations`, `state.fonts`
- Produces: `state.collections` (`darkColors`, `graphPalette`, `spacingRadii`), `state.variables` (color, graph, spacing, radius IDs), `state.textStyles` (9 style IDs)

- [ ] **Step 1: Create Variables & Text Styles via `use_figma`**

On page `01 · Foundations & Components`, execute a `use_figma` script (`skillNames: "figma-use,figma-generate-library"`) that:
1. Switches once to `PAGE_ID`: `await figma.setCurrentPageAsync(page)`.
2. Helper `hexToRgba(hex)` converting `#RRGGBB` to `{r, g, b, a: 1}`.
3. Creates collection `SmartGit / Dark Color` (rename mode 0 to `"Dark"`), creates all 26 semantic color variables from Spec §2.1 (`bg/app` `#1E1E21`, `bg/panel-recessed` `#17171A`, `bg/toolbar` `#27272B`, `bg/titlebar` `#2E2E33`, `bg/titlebar-active` `#3C3C3C`, `bg/row-alt` `#212124`, `bg/selection` `#434E90`, `bg/input` `#17171A`, `border/subtle` `#353535`, `border/control` `#515259`, `text/primary` `#E0E0E0`, `text/secondary` `#CFCFCF`, `text/muted` `#A0A0A0`, `accent/primary` `#2B72D6`, `ref/head` `#B95835`, `ref/local` `#3B4B6B`, `ref/remote` `#2B2B30`, `ref/tag` `#3A382C`, `status/ahead` `#E07B39`, `status/incoming` `#4EA854`, `status/conflict` `#D94A38`, `diff/added-bg` `#364736`, `diff/added-inline` `#006600`, `diff/modified-bg` `#3A3428`, `diff/modified-inline` `#805500`, `diff/conflict-bg` `#80200D`), sets explicit scopes (`FRAME_FILL`/`SHAPE_FILL`, `TEXT_FILL`, or `STROKE_COLOR`), and sets `WEB` code syntax (`var(--sg-bg-app)`, etc.).
4. Creates collection `SmartGit / Graph Palette` (mode `"Dark"`) with 16 lane colors (`graph/connector/1` through `graph/connector/16`: `#D98245`, `#4FA4D8`, `#5CB874`, `#C86D9E`, `#B9A64C`, `#67B7B1`, `#9E7AD6`, `#D46666`, `#8BC34A`, `#4DB6AC`, `#7986CB`, `#FFB74D`, `#BA68C8`, `#4FC3F7`, `#AED581`, `#E57373`) plus `graph/headarrow` (`#E0E0E0`), `graph/ahead` (`#E07B39`), `graph/behind` (`#4EA854`), `graph/common` (`#7A7A82`), `graph/signed` (`#4EA854`), `graph/bisect-good` (`#4EA854`), `graph/bisect-bad` (`#D94A38`), scoped to `["FRAME_FILL", "SHAPE_FILL", "STROKE_COLOR"]`.
5. Creates collection `SmartGit / Spacing & Radii` (mode `"Default"`) with `space/2` (`2`), `space/4` (`4`), `space/6` (`6`), `space/8` (`8`), `space/12` (`12`), `space/16` (`16`) scoped to `["GAP"]` and `radius/xs` (`2`), `radius/sm` (`3`), `radius/md` (`4`), `radius/pill` (`999`) scoped to `["CORNER_RADIUS"]`.
6. Loads verified UI + Monospace fonts from `state.fonts` via `Promise.all` and creates the 9 Text Styles (`UI / Window Title` 13px SemiBold, `UI / Menu & Tab` 12px Regular, `UI / Panel Header` 12px SemiBold, `UI / Body & Tree` 12px Regular, `UI / Body Bold` 12px Bold, `UI / Toolbar Caption` 11px Regular, `UI / Micro Badge` 10px SemiBold, `Code / Diff & Blame` 12px Mono 18px lineHeight, `Code / Line Number` 11px Mono 18px lineHeight).

- [ ] **Step 2: Render Foundation Specimen Boards inside `Section: 01 · Foundations & Tokens`**

Run one `use_figma` call (`skillNames: "figma-use,figma-generate-library"`) on `01 · Foundations & Components`, placing inside `state.sections.foundations` (at `x=40, y=60`, resizing section afterward via `resizeWithoutConstraints()`) a clean dark (`#1E1E21`) documentation frame (`1600px` wide) displaying:
- Header banner (`SmartGit UI — Dark Theme Foundations`)
- Surface, Diff, Ref & Status Color Swatch Grid (each swatch bound to its real Figma Variable)
- 16-Lane Graph Palette Swatch Row (bound to `Graph Palette` variables)
- Spacing/Radius Scale & Live Typography Specimen (each text line bound to its real `TextStyle`).
Take inline `await board.screenshot()` to verify zero overlaps or clipped labels.

- [ ] **Step 3: Persist IDs to state ledger**

Update `smartgit-figma-state.json` with all variable collection IDs, variable IDs by token name, and text style IDs.

---

### Task 3: Build SVG Icon Library & Atomic UI Components (`Section: 02 · UI Components` — Part 1)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["01 · Foundations & Components"]`, `state.sections.components`, `state.variables`, `state.textStyles`, `state.fonts`
- Produces: `state.icons` (40+ `ComponentNode` IDs), `state.components` (`WindowChrome`, `ToolbarAction`, `ModeTab`, `PanelHeader`, `PrimaryButton`, `Checkbox`, `SearchFilterInput`, `RefPill`, `StatusBadge`, `AuthorAvatar`)

- [ ] **Step 1: Import 40+ SVG icons as swap-ready Figma Components**

On `01 · Foundations & Components`, run one `use_figma` script (`skillNames: "figma-use,figma-generate-library"`) that imports crisp `16x16` / `20x20` SVG strings via `figma.createNodeFromSvg()` wrapped into `ComponentNode`s inside an `Icons` frame inside `state.sections.components` (`x=40, y=60`):
- **Toolbar Actions (20×20):** `icon/pull`, `icon/push`, `icon/sync`, `icon/stage`, `icon/unstage`, `icon/index-editor`, `icon/discard`, `icon/delete`, `icon/stash`, `icon/apply`, `icon/start-feature`, `icon/finish-feature`, `icon/branch`, `icon/tag`, `icon/merge`, `icon/rebase`, `icon/cherry-pick`, `icon/revert`, `icon/blame`, `icon/investigate`, `icon/git-flow`, `icon/discover`, `icon/local-files`, `icon/history`, `icon/agents`, `icon/save`, `icon/base-changes`, `icon/layout-all`, `icon/layout-left`, `icon/layout-right`, `icon/layout-below`.
- **Trees, Files & Controls (16×16):** `icon/repo`, `icon/folder`, `icon/file-modified`, `icon/file-staged`, `icon/file-added`, `icon/file-removed`, `icon/file-untracked`, `icon/file-missing`, `icon/file-renamed`, `icon/file-conflict`, `icon/search`, `icon/filter`, `icon/menu-hamburger`, `icon/close`, `icon/chevron-down`, `icon/chevron-right`, `icon/arrow-up`, `icon/arrow-down`, `icon/hunk-left`, `icon/hunk-right`, `icon/ai-sparkle`, `icon/mic`.
Return `{ createdNodeIds, icons }` and save to state ledger.

- [ ] **Step 2: Build Atomic Component Sets & Components**

On `01 · Foundations & Components`, run one `use_figma` script (`skillNames: "figma-use,figma-generate-library"`) placing inside `state.sections.components` (below `Icons`) using `state.variables`, `state.textStyles`, and `state.icons` to create:
1. `WindowChrome` (Component): `32px` titlebar (`bg/titlebar`) with SmartGit icon, `TITLE` text property, minimize/maximize/close vectors + `26px` MenuBar (`Repository  Edit  View  Remote  Local  Branch  Query  Tools  Review  Window  Help`).
2. `ToolbarAction` (ComponentSet: `State=Default|Active|Disabled`, `Dropdown=False|True`, `HasBadge=False|True`): vertical `20×20` `INSTANCE_SWAP` icon + `Label` TEXT property + optional `#E07B39` count pill (`3`).
3. `ModeTab` (ComponentSet: `Selected=True|False`, `HasBadge=False|True`): `Local Files` / `History` / `Agents` switcher item with `#2B72D6` bottom active rule.
4. `PanelHeader` (Component): `26px` bar (`bg/toolbar`) with `Title` TEXT property, optional `Close` icon, and `≡` hamburger menu icon.
5. `PrimaryButton` (ComponentSet: `Kind=Primary|Secondary`, `State=Default|Disabled`): `Commit` / `OK` / `Cancel` / `Start` buttons bound to `accent/primary` or `bg/toolbar` + `border/control`.
6. `Checkbox` (ComponentSet: `Checked=True|False`) & `SearchFilterInput` (Component with `Placeholder` TEXT property + `icon/search` + `.*` regex toggle).
7. `RefPill` (ComponentSet: `Type=Head|Local|Remote|Tag`): `origin = ▶ branch` (`ref/head`), `develop` (`ref/local`), `origin/feature` (`ref/remote`), `1 tag` (`ref/tag`) with `border/control` 1px stroke.
8. `StatusBadge` (ComponentSet: `Tone=Pass|Ahead|Conflict|Neutral`): `[Pass]` green pill, `+3-1` ahead/behind pill, conflict pill.
9. `AuthorAvatar` (Component): `18×18` rounded-xs square with 2-letter `Initials` TEXT property.

After `combineAsVariants`, position every ComponentSet in a clean grid (`maxX + 40`, `maxY + 40`), append inside `state.sections.components`, resize section with `resizeWithoutConstraints()`, and return all component/set IDs.

- [ ] **Step 3: Persist icon and atomic component IDs**

Update `smartgit-figma-state.json`.

---

### Task 4: Build Composite Row, Graph & Diff Components (`Section: 02 · UI Components` — Part 2)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["01 · Foundations & Components"]`, `state.sections.components`, Task 2 tokens/styles + Task 3 icons & atomic components
- Produces: `state.components` (`RepoRow`, `BranchTreeRow`, `FileStatusRow`, `GraphCommitRow`, `DiffToolbar`, `DiffLineRow`, `CommitComposer`)

- [ ] **Step 1: Create composite components inside `state.sections.components`**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-library"`) on `01 · Foundations & Components`, placed cleanly below Task 3's components inside `state.sections.components` (updating section bounds with `resizeWithoutConstraints()`):
1. `RepoRow` (ComponentSet: `Selected=True|False`, `ActiveRepo=True|False`): `icon/repo` instance + `Name` TEXT (Bold when `ActiveRepo=True`) + `(branch)` muted TEXT.
2. `BranchTreeRow` (ComponentSet: `Selected=True|False`, `ShowCheckbox=True|False`, `IsHead=True|False`): chevron + colored `12×12` graph checkbox + optional `▶` triangle + `BranchName` TEXT + tracking status `= origin` + optional `StatusBadge` instance.
3. `FileStatusRow` (ComponentSet: `Selected=True|False`, `Columns=Simple|Detailed`): `icon/file-*` `INSTANCE_SWAP` + `FileName` TEXT + optional `State` column (`Modified`, `Added`, `Staged`, `Untracked`, `Missing`) + `RelativeDirectory` muted TEXT.
4. `GraphCommitRow` (ComponentSet: `Selected=True|False`, `Alternate=True|False`): `52px` graph-lane slot + optional `RefPill` instance + `Subject` TEXT + optional `[Pass]` badge + `AuthorAvatar` instance + `Timestamp` muted TEXT.
5. `DiffToolbar` (Component): `+1~3`, `Unified`, `Side by Side` (active underline), `Compact`, `Word-Wrap`, `Ignore WS`, `↑`, `↓`, `≡`.
6. `DiffLineRow` (ComponentSet: `DiffState=Normal|Added|Modified|Conflict`): `36px` line-number gutter + monospace `Code` TEXT bound to `Code / Diff & Blame` and diff background token.
7. `CommitComposer` (ComponentSet: `Mode=WorkingTree|Audit`):
   - `Mode=WorkingTree`: `Commit to: <branch>` header with AI sparkle icon & `≡`, `#17171A` message box, `Amend last commit` + `Push` checkboxes, `Commit` `PrimaryButton`.
   - `Mode=Audit`: `48×48` avatar, `Commit <sha>` link, `by <Author>, <Date>`, `parent <sha>` link, bold commit message, `branches` ref summary.

- [ ] **Step 2: Validate `state.sections.components` visually**

Take one `get_screenshot` of `state.sections.components` (and `state.sections.foundations` if needed), confirm no variant overlaps, clipped labels, or broken layouts; apply targeted fix + 1 post-fix screenshot only if needed. Save all IDs to `smartgit-figma-state.json`.

---

### Task 5: Compose Main Windows — Standard Window Layouts (`02 · Main Windows` — Part 1)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["02 · Main Windows"]`, `state.sections.mainWindows`, `state.variables`, `state.textStyles`, `state.components`, `state.icons`
- Produces: `state.screens.standardHistory`, `state.screens.standardLocalFiles`, `state.screens.standardAgents`

- [ ] **Step 1: Build `03.1 Standard Window — History` (`1600×900` at `x=40, y=60` inside `state.sections.mainWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`) creating `03.1 Standard Window — History`:
- `WindowChrome` (`features-odyssey - SmartGit`), repo tab bar (`odyssey`, `features-odyssey` active, `+`), `ModeTab` switcher (`Local Files` | `History` active | `Agents`), and workflow `ToolbarAction` row (`Pull ▾`, `Push [3]`, `Add Branch`, `Add Tag`, `Merge`, `Rebase`, `Cherry-Pick`, `Revert`, `Discover`).
- 3-column upper body (`height: 446px`) + bottom `Side by Side` Changes pane (`height: 318px`) + `24px` status bar (`Ready`):
  - **Left Accordion (`224px`):** `My History ≡` expanded (`develop`, `docs/thermal-readiness`, active `▶ feature/2284-...tcuts +3-1`, `origin`, `release/4.2.0`), followed at bottom by collapsed `All Branches + Tags`, `Stashes`, `Reflog`, `Agents` bars.
  - **Center Graph (`860px`):** `All my branches ▾` dropdown + filter/menu icons, 14 `GraphCommitRow` instances with crisp multi-lane SVG commit graph rails/nodes (`HEAD` ring, merge/fork arcs, `origin = ▶` pill, `review/keyboard-ready` pill, `[Pass]`, `SC`/`CL`/`HR`/`MS` avatar badges).
  - **Right Commit & Changed Files (`516px`):** `CommitComposer` (`Mode=Audit`), `Changed files ▾` filter bar, `FileStatusRow` instances (`console.md`, `propulsion.html` selected).
  - **Bottom Diff (`318px`):** `propulsion.html` header + `DiffToolbar`, side-by-side HTML template diff with `DiffLineRow` instances (`#364736` added lines, `#3A3428` modified lines, `#006600` / `#805500` inline highlights) and curved SVG Bezier hunk connectors between left/right panes.

- [ ] **Step 2: Build `03.2 Standard Window — Local Files` (`1600×900` at `x=1760, y=60` inside `state.sections.mainWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- Same `WindowChrome`, repo tabs, `ModeTab` (`Local Files [3]` active), and Local Files toolbar (`Pull ▾`, `Push [3]`, `Start`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Delete`, `Save Stash`, `Discover`).
- **Left `Directories` (`224px`):** `.` root + `comms`, `config`, `console`, `contracts`, `docs`, `flight`, `sim`, `tools` folders.
- **Center `Changed files ▾` (`860px`):** Working Tree rows (`README.md`, selected `console/web/templates/propulsion.html`), horizontal Index sash divider, Staged row (`docs/features-review.md`).
- **Right `Commit` (`516px`):** `CommitComposer` (`Mode=WorkingTree`) with message `"Document keyboard safeguards and refine the throttle review"`, `Amend last commit`, `Push`, `Commit` button + abbreviated 9-commit recent history list below.
- **Bottom Diff (`318px`):** `propulsion.html (EOL: Unix)` side-by-side diff (`Index` vs `Working Tree`) with `>>` / `<<` / `x` hunk controls.

- [ ] **Step 3: Build `03.3 Standard Window — Agents` (`1600×900` at `x=3480, y=60` inside `state.sections.mainWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome`, repo tabs, `ModeTab` (`Agents [2]` active).
- **Left Sessions Sidebar (`280px`):** `New Codex Conversation` + `New Claude Conversation` buttons, session list with running (blue), unread (amber), and read (muted) status dots (`"Keyboard shortcut accessibility audit"` on `agent/codex-2284`, `"Throttle form test coverage"` on `agent/claude-2284`, `"Draft prompt"`).
- **Main Conversation View (`1320px`):** Header with summary title, execution branch pill (`agent/codex-2284`), worktree badge, and `Stop` / `Open Worktree` actions; expandable `Launch Parameters` card; collapsible `Bash (4)` & `Tool Uses (6)` sections with grouped Git/test commands; formatted Markdown assistant response; bottom prompt composer with Model (`gpt-6.1-sol`), Reasoning (`xhigh`), Sandboxing (`Workspace Write`), `Prompts ▾`, `Mic`, and `Steer` / `Resume` button.

- [ ] **Step 4: Save Standard Window screen IDs to state ledger**

Update `smartgit-figma-state.json`.

---

### Task 6: Compose Main Windows — Log Window & Working Tree Window (`02 · Main Windows` — Part 2)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["02 · Main Windows"]`, `state.sections.mainWindows`, Task 2–4 assets
- Produces: `state.screens.logWindow`, `state.screens.workingTreeWindow`

- [ ] **Step 1: Build `03.4 Log Window` (`1600×900` at `x=40, y=1080` inside `state.sections.mainWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`features-odyssey - SmartGit (Log)`), Log toolbar (`Pull ▾`, `Sync ▾`, `Push ▾`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Save Stash ▾`, `Apply ▾`, `Blame`, `Investigate`, `Git-Flow ▾`, `Merge`, `Rebase`, `Discover`).
- **Left Stack (`248px`):** `Repositories ×` (`features-odyssey` bold, `odyssey`) over `Branches ×` tree (`HEAD (4e1167f1)`, `Local Branches (4)` with colored graph checkboxes + `▶ 2284-keyboa +3-1`, `origin (5)`, `Tags (15)`, `Stashes (2)`, `Recyclable Commits`).
- **Center `Graph` (`836px`):** `Filter` `SearchFilterInput` + `.*` + anchor/HEAD/options icons, Working Tree dot attached to `HEAD`, multi-lane commit graph.
- **Right Stack (`516px`):** `Commit ×` (`Mode=Audit`) over tabbed `Files × | Comments` (`File Filter`, file-type filter icons, 3-column table `Name | State | Relative Directory`).
- **Bottom `Changes` (`310px`):** `Changes of propulsion.html (Modified) ×` side-by-side diff with curved ribbons + `Ready | 1 File` status bar.

- [ ] **Step 2: Build `03.5 Working Tree Window` (`1600×900` at `x=1760, y=1080` inside `state.sections.mainWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`working-tree-odyssey - SmartGit (Working Tree)`), toolbar (`Pull ▾`, `Sync ▾`, `Push ▾`, `Stage`, `Index Editor`, `Unstage`, `Discard`, `Save Stash ▾`, `Apply ▾`, `Log ▾`, `Blame`, `Investigate`, `Git-Flow ▾`, `Merge`, `Rebase`, `Discover`).
- **Left Stack (`248px`):** `Repositories ×` (`conflict-example`, `features-odyssey`, `odyssey`, active `working-tree-odyssey`) over `Branches ×` (`Local Branches (2)`, `origin (5)`, `Tags (12)`).
- **Top Center `Files ×` (`916px × 360px`):** `"196 files hidden"` label + `File Filter` + `.*` + 7 file-status toggle buttons; upper Working Tree table (`console.md`, `ground-station-notes.md`, `mission-preview.json`, `nominal.csv`, `propulsion.html`, `README.md`) and lower Index/Staged table (`deployment-checklist.md`, `mission-control.md`, `release.toml`).
- **Top Right `Commit ×` (`436px × 360px`):** commit message input + `Amend last commit` checkbox + `Commit` button.
- **Middle `Changes` (`1352px × 210px`):** `Changes of console.md - Index vs. Working Tree (EOL: Unix) ×`, vertical `HEAD ▲` bar on left, side-by-side wrapped diff with `>>` / `<<` stage/unstage hunk buttons.
- **Bottom `Journal ×` (`1352px × 200px`):** linear branch history showing orange ahead dots + `origin = ▶` pill + gray common commits + initials/timestamps.

- [ ] **Step 3: Visually validate `02 · Main Windows`**

Run a structural read-back on `02 · Main Windows` (counts + text family check) and capture `get_screenshot` of `state.sections.mainWindows`; fix any defects if found, then save screen IDs to `smartgit-figma-state.json`.

---

### Task 7: Compose Tool Windows — Conflict Solver, Compare Editor & Index Editor (`03 · Tools, Preferences & Dialogs` — Part 1)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["03 · Tools, Preferences & Dialogs"]`, `state.sections.toolWindows`, Task 2–4 assets
- Produces: `state.screens.conflictSolver`, `state.screens.compareEditor`, `state.screens.indexEditor`

- [ ] **Step 1: Build `04.1 Conflict Solver` (`1520×780` at `x=40, y=60` inside `state.sections.toolWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`[README.md] - Conflict Solver`, menu `File Edit View Go To Window`).
- Toolbar: `Base Changes`, `Save`, `Prev. Change`, `Next Change`, `Take Left, Right`, `Take Left`, `Take Right`, `Take Right, Left`, `Left + Merge`, `All` (active `#2B72D6` bottom bar), `Merge + Right`, `Merge Below`, `Prev. Conflict`, `Next Conflict`.
- 3 equal panes separated by `28px` SVG connector gutters + `12px` right overview stripe:
  - Left: `main ("ours", f70e9570)`
  - Center: `Working Tree` (showing `<<<<<<< HEAD`, `=======`, `>>>>>>> incoming` lines in `#80200D` conflict blocks + amber `#805500` resolved/inner-line block)
  - Right: `incoming ("theirs", 8bddecb5)`
- Connectors with `>>` / `<<` take buttons and curved conflict ribbons + `Ready | 4:14` status bar.

- [ ] **Step 2: Build `04.2 Compare Editor` (`1440×840` at `x=1680, y=60` inside `state.sections.toolWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`Compare — propulsion.html`, menu `File Edit View Go To Window`).
- Toolbar (`Save`, `Prev. Change`, `Next Change`, `Unified / Side by Side`, `Compact`, `Word-Wrap`, `Ignore WS`) + inline `Find` bar (`Text to Find`, `Replace With`, `Case-sensitive`, `Regex`, `< Find`, `Find >`).
- 2 panes (`HEAD: 4e1167f1` | `Working Tree (Editable)`), each flanked on its outer edge by a `12px` vertical overview stripe showing red/green/amber change tick marks and a translucent viewport thumb, connected by curved hunk ribbons with `>>` / `<<` apply buttons.

- [ ] **Step 3: Build `04.3 Index Editor` (`1520×780` at `x=3240, y=60` inside `state.sections.toolWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`[propulsion.html] - Index Editor`, menu `File Edit View Go To Window`).
- Toolbar (`Save`, `Prev. Change`, `Next Change`, `Stage Hunk >>`, `Unstage Hunk <<`, `Revert Hunk ×`, `Word-Wrap`, `Ignore WS`).
- 3 synchronized panes: `Repository (HEAD, Read-Only)` | `Index (Staged, Editable)` | `Working Tree (Editable)`, showing partially staged hunks between HEAD↔Index (`#364736`) and remaining unstaged edits between Index↔Working Tree (`#3A3428`) with `>>`, `<<`, and `×` controls in both gutters.

- [ ] **Step 4: Save Part 1 Tool Window IDs**

Update `smartgit-figma-state.json`.

---

### Task 8: Compose Tool Windows — Blame, Investigate (DeepGit), AI Agent & Scoped Log (`03 · Tools, Preferences & Dialogs` — Part 2)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["03 · Tools, Preferences & Dialogs"]`, `state.sections.toolWindows`, Task 2–4 assets
- Produces: `state.screens.blameWindow`, `state.screens.investigateDeepGit`, `state.screens.agentWindow`, `state.screens.scopedGitLog`

- [ ] **Step 1: Build `04.4 Blame Window` (`1440×820` at `x=40, y=960` inside `state.sections.toolWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`Blame — propulsion.html`, menu `File Edit View Go To Window`).
- Top `Document` controls (`View Commit: 4e1167f1 ▾`, `Highlight: Age (Time) | Author | Changes Since` segmented/dropdown controls).
- Upper split `Document` view (`520px` tall): left compact `info area` table (`SHA`, `Status` `~`/`M`, `Author`, `Date` e.g. `2d`/`21d`, `Line #`) + right read-only syntax/age-tinted code view with active line highlighted.
- Bottom `History of current line` pane (`210px` tall): chronological revisions of selected line (commit SHA, date, author, line diff snippet, pale active border around current `View Commit` row).

- [ ] **Step 2: Build `04.5 Investigate — DeepGit` (`1520×840` at `x=1600, y=960` inside `state.sections.toolWindows`)**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- `WindowChrome` (`DeepGit — propulsion.html (Blame+Origins)`), toolbar (`Open`, `Blame (go deeper)`, `Follow Renames` active, `Ignore Whitespace`, perspective tabs `Blame | Blame+Origins (active) | Origins | Diff | Log`).
- Left `Navigation` pane (`320px`): file revision & rename history graph (`propulsion.html` ← `controls.html`).
- Top-right `Blame` pane (`1200×420`): line-annotated file view highlighting selected block (`line 11–15`).
- Bottom-left `Origin Candidates` (`520×300`): candidate commits/files with match % (`94%`, `78%`), SHA, author, path.
- Bottom-right `Diff / Origins` (`680×300`): side-by-side origin comparison showing moved/refactored block.

- [ ] **Step 3: Build `04.6 Standalone AI Agent Window` (`1360×820` at `x=3240, y=960`) & `04.7 Git Log (Scoped File Log)` (`1440×820` at `x=4720, y=960`) inside `state.sections.toolWindows`**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`):
- **`04.6 Standalone AI Agent Window`:** Multi-repo tab bar (`odyssey (1)`, `features-odyssey (2)` active, `+`), left session list (`Codex` / `Claude` threads + drafts with gray/blue/amber status dots), right conversation view (`Launch Parameters`, collapsible `Bash` / `Tool Uses`, Markdown output, `Steer` / `Stop` / `Resume` prompt bar).
- **`04.7 Git Log (Scoped File Log)`:** `Log — propulsion.html` window with `Branches` panel, filtered `Graph` showing `~` mapped refs (`~ release/4.2.0`), `Commit` audit header with `same state tags` section, `Files` list, and two-commit `Changes` comparison.

- [ ] **Step 4: Visually validate `state.sections.toolWindows`**

Capture `get_screenshot` of `state.sections.toolWindows`, fix any layout/clipping issues if found, and update `smartgit-figma-state.json`.

---

### Task 9: Compose Preferences & Startup (`Section: 05 · Preferences & Startup` on Page 3)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["03 · Tools, Preferences & Dialogs"]`, `state.sections.prefsStartup`, Task 2–4 assets
- Produces: `state.screens.preferencesWindow`, `state.screens.repoSelectionView`, `state.screens.welcomeWizard`

- [ ] **Step 1: Build all 3 frames inside `state.sections.prefsStartup`**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`) placing inside `state.sections.prefsStartup`:
1. **`05.1 Preferences Window` (`980×700` at `x=40, y=60`):** `WindowChrome` (`Preferences`), left `Search` input + tree (`Main Window`, `Commands`, `Git Executable`, `Git Config`, `Authentication`, active `User Interface` `#434E90`, `Built-In Text Editors`, `Spell Checker`, `Keyboard Shortcuts`, `Hosting Providers`, `Tools`, `AI Integration -> Codex / Claude`, `Proxy`, `SmartGit Updates`, `Privacy`, `Low-level Properties`); right `User Interface` form (`Language*`, `Theme*: Dark (independent of system)`, `Show welcome dialog...`, `Double-Clicking Local File` radios, `File Name Matches*` radios, `Date Format*` / `Time Format*` + examples, `Restore all confirmation dialogs`, restart notice, `Cancel` / `OK`).
2. **`05.2 Standard Window — Repository Selection View` (`1200×760` at `x=1140, y=60`):** Standard Window `+` tab active, search filter bar, Favorite (`*`) & grouped repositories cards/rows with branch/path metadata, and `Open Repository…`, `Clone…`, `Init…` buttons.
3. **`05.3 Welcome / Setup Wizard` (`780×560` at `x=2460, y=60`):** Wizard header (`SmartGit Setup — Main Window Style`), 3 selectable preview cards (`Standard (workflow oriented)`, `Log Graph (commit oriented)`, `Working Tree (file oriented)`), `Theme: Dark` selector, and `Back` / `Next` / `Finish` footer.

- [ ] **Step 2: Visually validate `state.sections.prefsStartup`**

Take 1 `get_screenshot` of `state.sections.prefsStartup`, fix any visual issues if present, and save screen IDs to `smartgit-figma-state.json`.

---

### Task 10: Compose Core Workflow Dialogs (`Section: 06 · Core Workflow Dialogs` on Page 3)

**Files:**
- Modify: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: `state.pages["03 · Tools, Preferences & Dialogs"]`, `state.sections.dialogs`, Task 2–4 assets
- Produces: `state.screens` entries for all 6 dialogs

- [ ] **Step 1: Build the 6 Core Dialogs in a clean 3×2 grid inside `state.sections.dialogs`**

Run one `use_figma` script (`skillNames: "figma-use,figma-generate-design"`) placing inside `state.sections.dialogs`:
- **Row 1 (`y=60`):**
  1. **`06.1 Clone Wizard` (`720×560` at `x=40`):** Hosting Provider strip (`URL`, `GitHub`, `GitLab`, `Azure DevOps`, `Bitbucket`), `User` & `Organization` repository tree (`smartgit-examples/odyssey`), `Include Submodules`, `Fetch all Heads and Tags`, `Configure SmartGit as credential helper`, `Cancel` / `Next`.
  2. **`06.2 Repository Settings` (`720×560` at `x=860`):** Left tabs (`Git Config`, `Credential Helper`, `Tag-Grouping` active, `Remotes`, `Git LFS`), right `Tag-Grouping` pattern inputs + `Credential Helper` toggle, `Cancel` / `OK`.
  3. **`06.3 Stage View Dialog` (`720×560` at `x=1680`):** `Stage Changes` prompt with checked `FileStatusRow` checklist (`Name`, `State`, `Relative Directory`) + compact inline diff preview + `Stage` / `Cancel`.
- **Row 2 (`y=700`):**
  4. **`06.4 Interactive Rebase / Squash` (`720×560` at `x=40`):** Rebase commit table (`Pick` / `Squash` / `Reword` / `Edit` / `Drop` pills, SHA, subject, author), consolidated commit message editor, `Credit contributors` checkbox, `Start Rebase`.
  5. **`06.5 Merge / Rebase / Cherry-Pick Dialog` (`720×560` at `x=860`):** Top section: `Merge Branch` selector (`develop` → `feature/2284`), `Create Merge-Commit` / `Fast-Forward` radios, `Merge` / `Cancel`; bottom showcase card: `Rebase / Merge in Progress` repository banner (`Continue`, `Skip`, `Abort`, `Conflict Solver`).
  6. **`06.6 Credential Helper Dialog` (`560×380` at `x=1680`):** CLI authentication prompt (`Repository URL`, `Hosting Provider` account profile selector, `Master Password` masked input, `Remember selection`, `Cancel` / `Authenticate`).

- [ ] **Step 2: Visually validate `state.sections.dialogs`**

Take 1 `get_screenshot` of `state.sections.dialogs`, fix any visual issues if present, and save screen IDs to `smartgit-figma-state.json`.

---

### Task 11: Final Cross-Page Structural, Font & Token Audit

**Files:**
- Read: `/home/az/.gemini/antigravity/brain/4a0796e9-fe4f-4d0d-a8b1-5c52f3e069a2/scratch/smartgit-figma-state.json`

**Interfaces:**
- Consumes: All 3 `state.pages`, all 6 `state.sections`, `state.fonts`
- Produces: Verified pass report across all 21 screens/dialogs, components, variables, and fonts

- [ ] **Step 1: Run parallel read-only audit across all 3 pages (`use_figma` fan-out)**

Issue 3 **read-only** `use_figma` calls in parallel (one per page ID, each calling `setCurrentPageAsync(page)` once) verifying:
1. `placeholder === false` on every node (zero leftover shimmer overlays).
2. Zero `TEXT` nodes with `width <= 2 && height > 100` (zero collapsed text threads) and zero `IMAGE` fills containing flattened full-UI captures.
3. Every `TEXT` node's `fontName.family` matches `state.fonts.uiFamily` (`Noto Sans`) or `state.fonts.monoFamily` (`JetBrains Mono`).
4. Total descendant counts, `INSTANCE` counts, and top-level screen bounds across all 6 sections match expected targets.

- [ ] **Step 2: Apply targeted fixes if any audit flags arise**

If any page reports a font mismatch, clipped text, or leftover placeholder, execute a targeted sequential fix on that page only and take one post-fix screenshot. Once clean, report the clickable Figma file URL and complete build summary to the user.
