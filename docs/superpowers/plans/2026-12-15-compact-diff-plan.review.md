# Compact Diff Mode: Implementation Review

**Date:** 2026-12-15
**Reviewed:** working tree on `main` (uncommitted; `b7106db` is HEAD)
**Plan:** [2026-12-15-compact-diff-plan.md](2026-12-15-compact-diff-plan.md)

## Verdict

The feature is implemented end to end and builds:
- a GTK-free fold computation in `src/viewmodels/panels/diff_folds.vala`;
- a `compact` property on `ChangesPanelViewModel`, backed by the `diff-compact` GSettings key (default `true`);
- fold rendering in `DiffPanes` (an invisible tag on hidden lines, a gap above or below the fold, and a `DiffFoldBar` overlay);
- a Compact toggle in the Changes toolbar and in Preferences;
- double-click opens Compare in full mode.

The main design goal holds. Folded rows are hidden, not removed, so row indices do not change. Staging hunks and selected lines, ribbons, previous/next change and scroll sync keep working without changes.

Four issues should be fixed before this ships:
1. In the Local Files lists, double-click opens the selected file, not the clicked row, and its click handler is never freed.
2. When context lines is 0, the ribbons overlap the fold bar.
3. Switching Unified/Side-by-side renders the diff twice, and toggling Compact reloads the whole text.
4. Fold bars do not follow horizontal scrolling or a horizontal resize.

None of these crashes or loses data. Issue 1 opens the wrong file in an edge case. The rest are visual or performance problems.

## Decision taken during implementation

**Plan D1 (double-click in the Local Files lists).** The implementation uses the recommended option: double-click opens Compare, and Enter keeps stage/unstage. The user had not confirmed this choice. Record it in the plan's D1 line, or change it.

## What was checked

| Check | Result |
|---|---|
| `meson compile -C build-ci` | Passes (exit 0) |
| `meson test` for `settings`, `vm_working_tree`, `layering`, `windows_main`, `windows_tools`, `accessibility`, `i18n` | 7 of 7 pass |
| Full `./ci.sh` (all suites, visual, perf) | **Not run** |
| Updated visual baselines (4 PNGs) | `standard_history.png` was opened. It shows the new Compact toggle only. The sample file is too short to fold, so no fold bar is rendered. |
| Manual check in the running app (fold bars, show / ▲ / ▼, word-wrap, scroll sync, double-click) | **Not run** |
| Read review of all new files and all diffs | Done |

## Findings

Severity:
- **Important:** user-visible behavior is wrong, and the fix is needed before shipping.
- **Medium:** visual or performance problem, or a departure from the plan that will cost time later.
- **Low:** minor, or a note for later.

### Important

**I-1. Double-click in the Local Files lists opens the selected file, not the clicked row.**
- Where: `src/ui/factories/status_lists.vala`, the `GestureClick` handler (lines 207–237).
- What happens: on the second press, the handler takes the file from the current selection (`MultiSelection`) or from `v.selected`. It never checks what is under the pointer.
  - A double-click on the empty area below the rows opens Compare for the selected file.
  - A Ctrl or Shift double-click that changes the selection can open a different file than the one clicked.
- A second problem in the same handler: it calls `dbl_click.set_state (…)`, so the closure holds the gesture strongly while the gesture holds the closure. This cycle means the gesture is never freed. The rest of this code holds widgets weakly in closures to avoid exactly this.
- Fix:
  - Hit-test the row with `list.pick (x, y)` and read the model position, as `ContextMenu.listview_position_at` does with the `"nogit-list-item"` data.
  - Do nothing when the click is not on a row.
  - Hold the gesture through a `WeakObjectRef`.
- Tests: no test covers double-click in the Local Files lists. Add a window test that double-clicks a working-tree row and checks that Compare opens for that path with `compact == false`.

### Medium

**M-1. When context lines is 0, ribbons and their click area overlap the fold bar.** Found by reading the code; not seen on screen.
- Where: `src/ui/widgets/diff_panes.vala`. `apply_folds_to_view` puts the gap on `eff_last + 1` (line 750). `line_span` (line 1557) measures rows with `get_line_yrange`, and that range includes `pixels-above-lines`.
- What happens: with `diff-context-lines = 0` (allowed, the range is 0–50), the row right after a fold is a changed row.
  - That row's ribbon starts 24 px above the changed text, over the fold bar.
  - The ribbon click area that stages a hunk also covers the bar.
  - When a fold ends the file, the gap is below the last changed row, and the ribbon reaches 24 px too low.
- Fix options:
  - (a) Subtract the gap in `line_span` when the first row has `fold-gap-above`, or the last row has `fold-gap-below`.
  - (b) Never hide the context row next to a change, so the gap is always on a context row.

**M-2. Switching Unified/Side-by-side renders the diff twice, and toggling Compact reloads all the text.**
- Where: `changes_panel_vm.vala:309` adds `notify["unified"] → on_compact_or_unified_changed`, which emits `diff_changed`. `diff_panes.vala:170` already re-renders on `notify["unified"]`.
- What happens:
  - One mode switch calls `on_diff_changed` twice. Each call fills both buffers and re-tags every line.
  - Toggling Compact emits `diff_changed`, which also fills the buffers again, though only the fold tags change.
  - Near the 16 MB diff limit this doubles the cost of a mode switch. Every other `diff_changed` listener runs again too, for example `CompareViewModel.on_diff_changed`.
- Fix:
  - Drop `notify["unified"]` from the view model. The folds do not depend on the mode, because both lists are always computed.
  - Add a `folds_changed` signal for the Compact toggle and the context-lines change. In `DiffPanes`, handle it with `reapply_current_folds ()` only.

**M-3. Fold bars do not follow horizontal scrolling or a horizontal resize.**
- Where: `diff_panes.vala:802`, `view.add_overlay (bar, 0, bar_y)`, with `set_size_request (view.get_width (), …)`. Repositioning only runs on `left_vadj.changed` (line 125) and on `wrap-mode` changes.
- What happens:
  - `add_overlay` takes buffer coordinates. With word-wrap off and long lines, scrolling right moves the bar left, out of view, and the `show` button with it.
  - Making the window wider without wrap does not change the vertical range, so the bars keep their old width.
- Fix:
  - Reposition on the horizontal adjustment's `value-changed`, with x set to the scroll offset.
  - Also reposition when the view's width changes, from a `notify["width"]`-style hook or a resize tick on the scrolled window.

### Low

**L-1. Expanded folds are remembered by row number.**
- Where: `diff_panes.vala:655` and `get_or_create_expand_state` (line 706). The state is keyed by `fold.first_row`, and it is reset only when `file_path` or the mode changes.
- Effect: after staging a hunk, the rows move, and a different fold can start on the same row number and inherit "expanded". Switching between the staged and unstaged diff of the same path also keeps the state.
- Fix: reset the state on every new diff, but keep it across a reload of the same diff, for example by comparing `rows.size` and the block positions. Or key it by the old/new line numbers of the fold's first row instead of the row index.

**L-2. The overview stripe ignores expanded folds and the unified mode.**
- Where: `diff_panes.vala:508` and `ChangesPanelViewModel.visible_fraction` (line 351). The view model always counts every side-by-side fold as collapsed.
- Effect: after you expand a fold, or in unified mode, the stripe markers drift from the viewport box. Only the Compare window has a stripe, and compact is off there by default, so few users will see it.
- Fix: compute marker positions from the pixel positions of the lines (`line_span` against the view's full height) instead of row counts.

**L-3. Applying Preferences can undo a Compact toggle made in the toolbar.**
- Where: `prefs_vm.vala:577` writes `s.diff_compact = diff_compact`, using the value read when Preferences opened.
- Effect: open Preferences, toggle Compact in the toolbar, then click Apply in Preferences. The toolbar choice is reverted. Word-wrap does not have this problem, because its toolbar toggle does not write the setting.
- Fix: write only the values the user changed in the dialog, or refresh `diff_compact` from settings while the dialog is open.

**L-4. The assert in `CompareViewModel` checks nothing useful.**
- Where: `src/viewmodels/tools/compare_vm.vala:58`, `assert (!changes.compact);`.
- Effect: `compact` defaults to `false`, and the view model was created on the line before, so the assert cannot fail. The comment above it is enough. Turning compact on later from the Compare toggle is intended.

**L-5. The copy override replaces GTK's own copy in both panes.**
- Where: `diff_panes.vala:599`, `on_copy_clipboard`.
- Effect: it copies `get_slice (…, true)` as plain text and stops GTK's handler. This is correct for hidden lines, but it also applies to the editable right pane in Compare. It is fine today, because the buffers have no child anchors or images. If any are added later, `get_slice` will insert U+FFFC characters.
- Fix: none needed now. Add a comment that names the assumption.

## Test coverage

| Area | Covered | Gap |
|---|---|---|
| Fold computation (top, middle, bottom, file edges, threshold, context 0, no changes, unified headers) | `vm_working_tree` `/viewmodels/diff_folds`, cases 1–6 | Context larger than the run; a single-row file; `\` marker in the middle of a hunk |
| View model in compact mode | `/viewmodels/diff_folds`, case 7 | Never checks that `propulsion.html` produced folds, so the `visible_fraction` fold path may not run. The staging step only checks that it finished, not that the right lines were staged. |
| Settings default and round trip | `settings` | None |
| Toolbar toggle ↔ settings ↔ view model | `windows_main` (History window) | Local Files window not checked |
| Commit Files double-click → Compare in full mode | `windows_tools` `/windows/files_list_activate_opens_compare_full_mode` | None |
| Local Files double-click → Compare | none | I-1 |
| Fold rendering (tags, gaps, bar placement, show / ▲ / ▼) | none | No widget test, and no baseline shows a fold bar |
| Ribbon geometry with folds | none | M-1 |

Suggested test additions:
1. In case 7, assert `vm.folds.size > 0`, or use a longer fixture file. Assert that the staged diff contains the first block's lines.
2. A `windows_main` test that loads a file long enough to fold. It checks that the left and right buffers both have `fold-hidden` on the same lines and that each pane has one `DiffFoldBar` per fold. It then clicks `show` and checks that the fold is gone in both panes.
3. A visual baseline with a fold bar, once M-1 and M-3 are fixed.

## Suggested order of fixes

1. I-1, with the Local Files double-click test.
2. M-2: a `folds_changed` signal, and no `notify["unified"]` in the view model. Do this before M-1 and M-3, because it changes when the fold code runs.
3. M-1 and M-3, the fold geometry.
4. L-1 to L-4.
5. The test additions above, then the full `./ci.sh` run and a manual check in the app. Record the results in this review.

## Open decisions

- **Plan D1:** confirm that double-click opens Compare and Enter stages in the Local Files lists (as implemented).
- **M-1:** adjust the ribbon geometry (a), or always keep the context row next to a change (b).

---

## Re-review and fixes (2026-12-15, second pass)

### Status of each finding

| Finding | Status | Notes |
|---|---|---|
| D1 Double-click in Local Files | **Decided** | Recorded in the plan: double-click opens Compare, and Enter keeps stage/unstage. |
| I-1 Double-click opens the selected file | **Fixed** | `status_lists.vala` hit-tests the row with `ContextMenu.listview_position_at` and does nothing on empty space. The gesture is held through a `WeakObjectRef`. A `windows_tools` test covers an empty-area double-click (no window) and a row double-click (Compare for `a.txt`, `compact == false`). |
| M-1 Ribbons overlap the fold bar at context 0 | **Fixed** | `line_span` leaves out `fold-gap-above` on the first row and `fold-gap-below` on the last row. The overview stripe uses the same correction (`buffer_line_span`). |
| M-2 Double render | **Fixed** | The view model no longer re-renders on `notify["unified"]`. A new `folds_changed` signal (Compact toggle, context lines, reveal) only re-applies the fold tags and bars. |
| M-3 Bars and horizontal scroll / resize | **Fixed** | Bars sit at the horizontal scroll offset with the page width. They move on `hadjustment` value and range changes. Bars are pooled and reused. |
| L-1 Expand state keyed by row number | **Reworked (this pass)** | See below. |
| L-2 Stripe ignores expanded folds | **Reworked (this pass)** | See below. |
| L-3 Preferences undoes the toolbar toggle | **Fixed** | `prefs_vm.vala` writes `diff_compact` only when it changed in the dialog. |
| L-4 Useless assert | **Fixed** | Removed; the comment stays. |
| L-5 Copy override | **Fixed** | A comment states the plain-text buffer assumption. |

### L-1 rework: revealed lines live in the view model

The first fix keyed the expand state by the fold's first row's line numbers in side-by-side mode, and by row index in unified mode. A different fold could no longer inherit "expanded" in side-by-side mode. But staging a hunk above an expanded fold collapsed it again, and unified mode kept the row-index problem.

Now:
- `FoldRevealState` (`src/viewmodels/panels/diff_folds.vala`, GTK-free) holds the revealed unchanged lines as `(old line, new line)` pairs. It is not keyed by fold.
- `ChangesPanelViewModel` publishes `visible_folds` and `visible_unified_folds`: the computed folds split around revealed lines. `reveal_fold (in_unified, index, TOP | BOTTOM | ALL)` adds lines and emits `folds_changed`.
- Unified context lines map to CONTEXT rows (`DiffFolds.unified_context_rows`). Both modes share one set, so lines revealed in one mode stay revealed in the other.
- On a reload of the same selection (`current_selection_key`), the set is carried over with `rebase`. Another file starts with every fold collapsed.
- Stage, unstage and discard set the side whose numbers stay valid for the next reload:
  - stage changes the index, which is the old side of `WORKTREE_VS_INDEX`, so the match uses the new side;
  - unstage changes the index, the new side of `INDEX_VS_HEAD`, so it uses the old side;
  - discard changes the worktree, the new side, so it uses the old side.

  Any other reload matches on both numbers.
- `DiffPanes` no longer keeps expand state. Fold bars carry `fold_index` and call `vm.reveal_fold`.

### L-2 rework: stripe markers from line positions in both modes

- When the view is laid out, markers are placed from the lines' real positions in both modes. In unified mode the block rows are mapped to unified lines with `unified_line_range_for_rows`.
- This follows collapsed and revealed folds, word-wrap, and the unified layout.
- Before layout, the old fallbacks remain: `visible_fraction` (now based on `visible_folds`) or the row fraction.
- `on_diff_changed` now redraws the stripes too, because a mode switch no longer emits `diff_changed`.

### Tests added in this pass

`/viewmodels/fold_reveal_state` (`tests/test_vm_working_tree.vala`):
- `rebase` after staging added lines: the new-side anchor keeps exactly the same lines, matching on both numbers drops them, and the old-side anchor shifts them by 3. This shows that the anchor matters.
- `DiffFolds.visible` splits a fold around revealed lines.
- `reveal_range` for TOP, BOTTOM, ALL and a fold shorter than 20 lines.
- `unified_context_rows`, including the count-mismatch case.
- View model: a reveal emits `folds_changed` once and hides the same number of lines in both modes. An out-of-range index is ignored. A unified-mode reveal reduces the side-by-side folds. A reload keeps the reveals, and switching to another file and back resets them.

### Verification

| Check | Result |
|---|---|
| `meson compile -C build-ci` | Passes |
| `vm_working_tree`, `layering`, `windows_main`, `windows_tools` | 4 of 4 pass; `/viewmodels/diff_folds` and `/viewmodels/fold_reveal_state` pass |
| Full `./ci.sh --keep` (functional + visual) | 112 of 113 functional pass; visual 1 of 1 passes. `history_workflow` failed once (see below) |
| Visual baselines | `visual_baseline` passes with the 4 baselines already updated by the feature. The stripe change altered no baseline. |
| Manual check in the app | **Not run** |

**`history_workflow` failure, judged pre-existing:**
- It failed once in the full run: a SIGABRT from a fatal `Gtk-WARNING`, "Trying to snapshot GtkBox … without a current allocation", during `/integration/large_conflict_solver_and_500_rebase`.
- In 6 reruns it crashed once more, with a SIGSEGV. The backtrace is inside `libnvidia-glcore.so` on a driver thread.
- After that, 0 failures in 25 runs on this build and 0 in 25 on a clean build of HEAD, without the feature.
- The system has 3 SIGABRT core dumps of the same test binary from 2026-12-14, before this feature existed.
- The failing test opens the Local Files window and the Conflict Solver. It does not open the Compare window, so the overview stripe is not involved. Its conflicted file is shown whole, which never folds.
- Conclusion: an intermittent pre-existing flake, possibly GPU or compositor timing. It is not caused by this change. This is not proven, because the GtkBox could not be identified from the core dump.

### Remaining

- Check fold bars by hand in the running app: horizontal scroll, word-wrap, ▲ / ▼ / show, stage with a fold expanded.
- No visual baseline shows a fold bar yet.
- The `history_workflow` flake can be tracked separately, for example by running UI suites headless as the configure-toolbar review suggests.
