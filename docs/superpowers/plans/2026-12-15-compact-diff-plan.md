# Compact Diff Mode Implementation Plan

> **For agentic workers:** Implement task by task. Steps use checkbox (`- [ ]`) syntax for tracking. Each task ends with a checkpoint that must pass before the next task starts.

**Goal:** The Changes panel (History and Local Files windows, scoped log) shows diffs in **compact** mode by default. Long runs of unchanged lines collapse into a one-line bar, `⇡ 12 lines hidden  ▲ show ▼`, in both panes and in unified mode. A **Compact** toggle on the Changes toolbar switches between compact and full. Double-clicking a file in a changed-files list opens the Compare window, which always starts in **full** mode.

**Architecture:**
- The view model computes *which* rows fold (pure logic, GTK-free, unit-testable). Row indices do not change: `rows`, `blocks`, `stage_rows`, `scroll_to_row` and `row_range_for_unified_lines` keep working as they do now.
- The view hides folded rows with an `invisible` `Gtk.TextTag`. It leaves a gap above the first visible row after the fold (`pixels-above-lines`) and places a fold-bar widget in that gap with `Gtk.TextView.add_overlay`. Both panes get the same folds and the same gaps, so the existing 1:1 scroll sync and ribbon geometry (`DiffPanes.line_span`) keep lining up.
- The diff is still fetched with `FULL_CONTEXT`, so expanding a fold does not reload anything.

**Tech stack:** Vala, GTK 4, GSettings, Gee, Meson, the existing `tests/` executables.

---

## Global Constraints

- Layering: the fold computation lives in `src/viewmodels/` and must not use `Gtk`/`Gdk` (`tests/test_layering.vala`).
- Do not rename existing widget ids in `ui/panels/changes.ui` or the compare editor `.ui`.
- Build with `-Dfatal_vala_warnings=true`. Tests run with `G_DEBUG=fatal-warnings`.
- Do not commit unless the user asks.

## Build and Test Commands

```bash
./ci.sh --keep --no-visual --no-perf
meson compile -C build-ci
meson test -C build-ci vm_working_tree --print-errorlogs
meson test -C build-ci vm_history --print-errorlogs
meson test -C build-ci settings --print-errorlogs
meson test -C build-ci windows_main --print-errorlogs
meson test -C build-ci windows_tools --print-errorlogs
```

---

## Open Decisions

**D1. Double-click in the Local Files (working tree) lists.** Today `list.activate` in `src/ui/factories/status_lists.vala:203` **stages or unstages** the file. In GTK, `activate` fires for both double-click and Enter.
- **Recommended:** a double-click opens Compare. Enter keeps stage/unstage. This uses a `Gtk.GestureClick` (`n_press == 2`, capture phase, claims the sequence) placed in front of `activate`.
- Alternative: double-click opens Compare in the commit Files list only. The working tree keeps double-click = stage.

`[x] D1 decided: double-click opens Compare; Enter keeps stage/unstage.`

**D2. Does the Compact toggle persist?** **Recommended: yes.** The toggle writes the GSettings key `diff-compact` (default `true`). The History, Local Files and scoped-log Changes panels share it, and the choice survives restarts. Compare never reads it.

**D3. How many unchanged lines stay around a change.** Use the existing `diff-context-lines` setting (default 3, range 0–50, already in Preferences). The Changes panel does not use it today: it always fetches `FULL_CONTEXT`. A run is folded only when it would hide at least `MIN_FOLD = 4` lines, because hiding 1–3 lines behind a bar of about the same height saves nothing.

---

## File Map

| File | Change |
|---|---|
| `data/dev.nogit.NoGit.gschema.xml` | Add key `diff-compact` (b, default `true`) |
| `src/services/settings/settings_service.vala` | `public bool diff_compact { get; set; default = true; }` + gsettings bind |
| `src/viewmodels/panels/diff_folds.vala` | **Create.** `DiffFold` (first_row, last_row, kept for the view's expand state) + `DiffFolds.compute (rows, context, min_fold)` + `DiffFolds.compute_unified (unified_text, context, min_fold)` |
| `src/viewmodels/panels/changes_panel_vm.vala` | `compact` property; `folds` / `unified_folds` lists recomputed in `replace_rows` and on `notify::compact`; `visible_fraction (row)` helper for the overview stripe |
| `src/viewmodels/meson.build` | add `diff_folds.vala` |
| `src/ui/widgets/diff_fold_bar.vala` | **Create.** Small `Gtk.Box`: icon, "N lines hidden", `▲` (reveal 20 more above), `show` (expand all), `▼` (reveal 20 more below). CSS class `sg-diff-fold-bar` |
| `src/ui/widgets/diff_panes.vala` | Apply/clear folds after populate; overlay placement; expand state; stripe mapping |
| `src/ui/widgets.vala` | `ensure_diff_tags`: add `fold-hidden` (`invisible = true`) and `fold-gap` (`pixels-above-lines = FOLD_BAR_HEIGHT`) tags |
| `ui/panels/changes.ui` | New `GtkToggleButton id="@P@_diff_compact"` (label "Compact", class `flat`) between Side by Side and Word-Wrap |
| `src/ui/panels/changes_panel.vala` | Bind `@P@_diff_compact` ↔ `changes_vm.compact` |
| `src/ui/main/main_window_models.vala` (lines 76, 92, 112, 114) and `src/ui/views/tools/scoped_log_view.vala:30` | Bind `settings.diff-compact` → `vm.compact` (`SYNC_CREATE \| BIDIRECTIONAL`) |
| `src/viewmodels/tools/compare_vm.vala` | Leave `changes.compact = false` (the VM default). Optional compare-only toggle, not persisted, insensitive while `editing` |
| compare editor `.ui` + `src/ui/views/tools/compare_editor_view.vala` | Optional `compare_compact_btn` |
| `src/ui/factories/commit_panels.vala` `bind_files_list` | `list.activate` → `ToolActions.open (win, "compare", new FileTarget.from_file_row (commit, row))` |
| `src/ui/factories/status_lists.vala` `bind_status_list` | Per D1: double-click → `ToolActions.open (win, "compare", new FileTarget.from_working_row (row))` |
| `styles/*.css` | `.sg-diff-fold-bar` styling (muted bg, small font, link-style buttons) |
| `src/ui/views/setup/prefs_view.vala`, `src/viewmodels/setup/prefs_vm.vala` | Checkbox "Compact diffs (hide unchanged lines)" next to context lines; low-level pref row + reset |
| `po/POTFILES.in` | add new `.vala` files with `_()` strings |
| tests (see each task) | |

---

## Task 1 — Setting

- [ ] Add `diff-compact` to the gschema (default `true`, summary "Collapse unchanged lines in diff panels").
- [ ] `SettingsService.diff_compact` + `gsettings.bind` next to `diff-word-wrap`.
- [ ] `PrefsViewModel`: `diff_compact` property, load/apply/reset, `LowLevelPrefRow ("diff-compact", …, "true")`.
- [ ] `tests/test_settings.vala`: default is `true`, round-trips.

**Checkpoint:** `meson test -C build-ci settings vm_tools_and_setup` is green.

## Task 2 — Fold computation (GTK-free)

`DiffFolds.compute (Gee.List<DiffRow> rows, int context, int min_fold) → Gee.List<DiffFold>`:

1. Walk the maximal runs of `DiffRowKind.CONTEXT` rows `[a..b]`.
2. Keep `context` rows after the previous change (none if the run starts at row 0) and `context` rows before the next change (none if the run ends at the last row).
3. Hidden span = `[a + keep_top .. b - keep_bottom]`. Emit a fold if its length is at least `min_fold`.
4. **No changes at all** (`blocks.size == 0`: a whitespace-only diff with Ignore WS, a conflict or untracked file shown whole, a submodule or binary notice) → **no folds**. The full file stays visible, so the panel is never empty.

`compute_unified` does the same over `unified_text` lines. A line is context when it starts with `' '`. `@@` header lines and `\ No newline` markers break runs and are never hidden.

ChangesPanelViewModel:
- [ ] `public bool compact { get; set; default = false; }`. The default is false so Compare and existing tests are unaffected. The main-window bindings turn it on.
- [ ] `public Gee.List<DiffFold> folds` / `unified_folds`. They are empty when `!compact` or `notice != null`. They are recomputed in `replace_rows` and on `notify["compact"]` / `notify["unified"]`, and `diff_changed` is emitted after.
- [ ] Recompute on `settings.notify["diff-context-lines"]`.
- [ ] `public double visible_fraction (int row)` maps a row to its position among visible rows. All folds count as collapsed here, so the stripe matches the default view.

Tests (`tests/test_vm_working_tree.vala` or a new `test_diff_folds.vala` registered in `tests/meson.build`):
- [ ] A change at the top, middle and bottom of a 200-line file gives the expected spans with context 3.
- [ ] The leading and trailing runs keep no rows at the file edge.
- [ ] A run shorter than `2*context + min_fold` is not folded.
- [ ] Context 0 hides everything between changes.
- [ ] No blocks gives no folds. `compact = false` gives no folds.
- [ ] The unified variant never hides `@@` lines.
- [ ] Staging a block (`stage_block`) on a compact VM still stages the same lines. Row indices do not change.

**Checkpoint:** new tests are green. `test_layering` is green.

## Task 3 — Rendering folds in DiffPanes

In `on_diff_changed`, after `populate_diff_side` / `populate_unified_diff_view`:

- [ ] `apply_folds (view, folds, expanded)` on **both** panes with the same list:
  - `fold-hidden` on lines `first..last` (from the iter at the start of `first` to the start of `last+1`, so the newlines are hidden too).
  - `fold-gap` on line `last+1`. If the fold reaches the end of the file, put `pixels-below-lines` on line `first-1` instead.
- [ ] One `DiffFoldBar` per fold per pane, added with `view.add_overlay (bar, 0, y)`. `y` is the top of the gap line from `get_line_yrange`. The bar width follows `view.get_width ()`. Reposition with `move_overlay` in an idle after populate and on width/wrap changes. Keep the bars in a list on `DiffPanes` and remove them on the next populate.
- [ ] Side by side: one bar in each pane, as in the screenshots. Unified: one bar in the left pane only. Both panes always get the gap, so the rows line up.
- [ ] Expand state: a `Gee.HashMap<int, (top_revealed, bottom_revealed)>` keyed by the fold's `first_row` and owned by `DiffPanes`.
  - `show` expands the whole fold. `▲`/`▼` reveal 20 more rows from the top or bottom.
  - The state resets when `vm.file_path` changes. It is kept across reloads of the same file (stage/unstage) when the same `first_row` is still a fold.
  - A click on either pane's bar updates both panes.
- [ ] `right_editing == true` (Compare edit mode): clear all folds on both panes and disable the Compact toggle. The editable buffer is the raw file, so its rows do not match.
- [ ] `attach_overview`: put markers at `vm.visible_fraction (b.first_row)` when `vm.folds` is non-empty, so stripe markers line up with the pixel-based viewport box.
- [ ] Ribbons need no change. `line_span` measures real yranges, and hidden lines have zero height.
- [ ] Check that copying a selection that spans a fold copies the hidden lines too. If GTK drops invisible text, override `copy-clipboard` to use `get_slice (…, include_hidden_chars = true)`.

**Checkpoint:** `windows_main` and `windows_tools` are green. Manual check: a 2000-line file with 3 hunks shows 3–4 bars. Scrolling keeps the panes aligned. Ribbons and stage-by-ribbon-click still work. Prev/next change lands on the right rows.

## Task 4 — Toolbar toggle

- [ ] `ui/panels/changes.ui`: `@P@_diff_compact` toggle, tooltip "Hide unchanged lines".
- [ ] `ChangesPanel.bind`: `changes_vm.bind_property ("compact", btn, "active", SYNC_CREATE | BIDIRECTIONAL)`.
- [ ] `MainWindowModels` (4 sites) + `ScopedLogView`: `settings.bind_property ("diff-compact", vm, "compact", SYNC_CREATE | BIDIRECTIONAL)`.
- [ ] `tests/test_windows_main.vala`: the toggle exists for both prefixes, it is active by default, and toggling it changes `settings.diff_compact`.

**Checkpoint:** `windows_main` is green.

## Task 5 — Double-click opens Compare in full mode

- [ ] `CommitPanels.bind_files_list`: `list.set_single_click_activate (false)` plus `list.activate.connect` → resolve the `FileRow` and the commit oid from `FilesPanelViewModel`, then call `ToolActions.open (root_window, "compare", new FileTarget.from_file_row (oid, row))`.
- [ ] `StatusLists.bind_status_list` (per D1): double-click gesture → `ToolActions.open (win, "compare", new FileTarget.from_working_row (row))`. `activate` (Enter) keeps `toggle_row`.
- [ ] Submodule rows: open the existing submodule card behavior instead of Compare, or do nothing. Compare does not apply to a gitlink.
- [ ] `CompareViewModel`: assert `changes.compact == false`. Add a comment that Compare always opens in full mode.
- [ ] Optional: the `compare_compact_btn` toggle in the compare toolbar. It is not persisted, starts off, and is insensitive while `editing`.
- [ ] `tests/test_windows_tools.vala`: activating a row in the commit Files list opens a `compare_editor` window whose `view_model.changes.compact` is false. Repeat for a working-tree row under D1.

**Checkpoint:** `windows_tools` and `windows_main` are green.

## Task 6 — Polish and verification

- [ ] CSS for `.sg-diff-fold-bar` in light and dark themes (`tests/test_theme_and_icons.vala` if it lists classes).
- [ ] Add new strings to `po/POTFILES.in`. `"%d lines hidden"` uses `ngettext`.
- [ ] Accessibility: the fold bar buttons have labels ("Show 12 hidden lines", "Reveal 20 lines above/below"). `test_accessibility` is green.
- [ ] Visual baselines: the default Changes panel now renders compact, so expect the existing baselines that show a diff to change. Regenerate only those, review each PNG diff, and record which ones changed.
- [ ] `./ci.sh --keep` full run.

---

## Edge Cases Covered

| Case | Behavior |
|---|---|
| Untracked / conflict whole-file view | No blocks or all-added: no folds |
| Ignore WS hides every change | No blocks: full file shown |
| Large-file notice, image preview, LFS, submodule card | `notice` / rich bar: no folds |
| Word-wrap on | Gaps and bars are placed from real yranges, so they stay correct. Bars are repositioned on wrap toggle |
| Unified ↔ side-by-side switch | Folds recomputed from `unified_folds` / `folds`. Expand state is per mode and resets on switch |
| Selection-based stage across a fold | Hidden rows are CONTEXT, which `apply_rows` already ignores |
| Compare edit mode | Folds cleared, toggle disabled |
| Context-lines pref changed | Folds recomputed live |

## Deferred

- Folding in the Conflict Solver and Index Editor.
- A "Expand all / Collapse all" shortcut.
