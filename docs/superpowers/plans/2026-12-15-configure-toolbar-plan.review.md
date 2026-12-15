# Configure Toolbar: Implementation Review

**Date:** 2026-12-15
**Reviewed:** working tree on `main` (uncommitted; `adb2ad6` is HEAD)
**Plan:** [2026-12-15-configure-toolbar-plan.md](2026-12-15-configure-toolbar-plan.md)
**Spec:** [../specs/2026-12-15-configure-toolbar-design.md](../specs/2026-12-15-configure-toolbar-design.md)

## Verdict

The feature is implemented end to end and builds. The layers follow the plan: a GTK-free catalog and layout model, GSettings storage, a `ToolbarBuilder` that re-parents the existing `.ui` widgets, and a dialog view-model. The eight action installers have been moved to `ActionRegistry` and `ActionContext`.

Three issues need fixing before this ships:
1. Removing every toolbar item resets the toolbar to its defaults.
2. Drag-and-drop in the Selected list computes the drop position from the wrong geometry.
3. Dragging an item down the Selected list lands one slot too far.

Nothing here is a crash or a data-loss bug. All three are behavior bugs visible to the user.

## What was checked

| Check | Result |
|---|---|
| `meson compile -C build-ci` | Passes (exit 0) |
| `meson test` for `toolbar_layout`, `vm_toolbar`, `action_consistency`, `settings`, `layering`, `theme_and_icons`, `accessibility`, `windows_main` | 8 of 8 pass |
| Visual baselines (`./ci.sh` visual suite) | **Not run** |
| Manual check of the dialog (drag and drop, OK/Cancel, show text) | **Not run** |
| Read review of all new files and the diffs of the factories, `main_window_view.vala`, `settings_service.vala` and the two chrome `.ui` files | Done |

Because the visual suite and the manual check were not run, the default layouts are only verified by the window test `assert_toolbar_matches_default` (in `tests/test_windows_main.vala`), which compares the toolbar children with the defaults. The render comparison still has to be run.

## Findings

Severity:
- **Important:** user-visible behavior is wrong, and the fix is needed before shipping.
- **Medium:** the code departs from the plan or spec, or has a quality issue that will cost time later.
- **Low:** minor, or a note for later.

### Important

**I-1. Removing every toolbar item resets the toolbar to its defaults.**
- Where: `src/viewmodels/toolbar/toolbar_layout.vala`, `ToolbarLayout.normalize` (around lines 160–165). The settings key description says "empty means the built-in default" (`data/dev.nogit.NoGit.gschema.xml`, around lines 196–204). `ToolbarBuilder` and `configure_toolbars` in `src/ui/main/main_window_view.vala` both call `normalize (saved, defaults)`.
- What happens: the user removes every item and clicks OK. The saved list is `[]`, so the `changed` handler rebuilds the toolbar from the defaults at once. On restart the same thing happens.
- Fix options:
  - (a) Store a separate boolean such as `toolbar-customized-<key>`. An empty list is then valid.
  - (b) Store a sentinel item, for example `"none"`, when the list is empty. The normalizer drops it.
- Tests: add a settings-level test where an empty custom layout round-trips as empty, and a window test where it stays empty after `apply`.

**I-2. Drop position in the Selected list uses the list's height, not its rows.**
- Where: `src/ui/views/dialogs/configure_toolbar_view.vala`, `attach_selected_drop_target` (around lines 299–303). The drop index is `(y / list_height) * n`.
- What happens: the list is usually taller than its rows. With three rows in a 400-pixel list, a drop at 200 pixels gives index 1, though the rows end at 90 pixels. Drops below the last row land in the wrong place.
- Fix: compute the index from the row allocations. Iterate the rows of the `ListView` (or use `Gtk.ListView`'s row widgets) and insert before the first row whose vertical midpoint is below `y`. Insert at the end when no row matches.
- Tests: not covered today. The drop-index calculation should move into a pure function (`index_for_drop (row_mid_ys, y)`) so it can be unit-tested.

**I-3. Dragging an item down the Selected list lands one slot too far.**
- Where: `configure_toolbar_view.vala`, the `sel:` branch (around line 320): `to = insert_idx.clamp (0, n - 1)`.
- What happens: `ToolbarLayout.move (layout, from, to)` removes the item and then inserts it at `to`. When the target is below the source, the removal shifts the target by one. The item therefore ends one slot after where the user dropped it. Moving up is correct.
- Fix: when `from < insert_idx`, use `insert_idx - 1`.
- Tests: `test_vm_toolbar.vala` should cover moving down by one and by several slots.

### Medium

**M-1. Missing catalog items are never appended to a saved layout.**
- Plan: Task 1, Step 2, rule 4 says `normalize` appends catalog items that the saved list is missing.
- Code: `normalize_items` in `toolbar_layout.vala` (around lines 167–183) does not append them.
- Effect: a catalog item added later does not appear in a user's saved toolbar. It appears only in Available. This is acceptable, but it differs from the plan and the spec.
- Decision needed: implement the append rule, or change the plan and spec to say that new items start in Available.

**M-2. The gallery path always shows the classic toolbar.**
- Where: `ConfigureToolbarView.configure ()` (`configure_toolbar_view.vala`, around lines 41–47) hard-codes `"classic"` and `ToolbarDefaults.CLASSIC`. `src/app/screen_registry.vala` (around line 281) creates the view this way.
- Effect: the gallery preview always shows the classic toolbar. The real dialog path, `ConfigureToolbarView.present`, is correct.
- Fix: pass the toolbar key through the registry, or use the `classic` key only as a documented default for the preview.

**M-3. One guard still uses the old pattern.**
- Where: `src/ui/factories/toolbar_actions.vala`, line 17: `((GLib.ActionMap) window).lookup_action ("configure_toolbar") == null`.
- Why it remains: `ActionRegistry` works on a `SimpleActionGroup`, and this action is added to the window's `ActionMap`.
- Effect: none today. It breaks the Task 0 goal that the guard appears only in the helper.
- Fix: add an `ActionRegistry.add_to_map` overload, or accept the exception and note it in the plan.

**M-4. The drag-and-drop logic has no tests.**
- The drop-index calculation and the move-down case are both untested, and the bugs in I-2 and I-3 were not caught for that reason.
- Fix: follows from I-2 and I-3 (a pure index function and tests for move-down).

### Low

**L-1. `TagAndStashActions` now returns early when `branches` is null.**
- Where: `src/ui/factories/tag_stash_actions.vala` (`install`, first lines).
- Before the refactor the function did not check for null, so the actions were registered even without a branches view-model. Now they are skipped.
- Check: confirm that every window that installs these actions passes a non-null `branches`. If one does not, the change is a regression.

**L-2. Unused helper.**
- `ActionRegistry.has` (`src/ui/factories/action_registry.vala`) may be unused. Remove it or use it.

**L-3. Label of Stash.**
- The catalog labels the `stash` item "Stash" (`toolbar_layout.vala`). The plan said "Save Stash". This is cosmetic. The toolbar buttons keep their own labels; only the dialog shows the catalog label.

## Refactor (Task 0) review

The eight installers now use `ActionRegistry.add`, `add_bound`, `add_disabled` and `ActionContext`. The busy binding that the old `bind_not_busy` calls provided is passed through the `busy_ops` argument of `ActionRegistry`. I checked the counts: 36 `bind_not_busy` calls before, and 37 `ActionRegistry` calls with an operations argument now (grep, so approximate).

The one remaining raw guard is M-3. The goal of a single guard in the helper is otherwise met.

## Test coverage

| Area | Covered | Gap |
|---|---|---|
| Layout normalize, add, remove, move | `test_toolbar_layout` | Empty custom layout (I-1); append of missing items (M-1) |
| Dialog view-model | `test_vm_toolbar` | Move down by several slots (I-3) |
| Settings round trip | `test_settings` | Empty layout (I-1) |
| Window toolbars and defaults | `windows_main` (`assert_toolbar_matches_default`) | Render comparison (visual suite not run) |
| Action names | `action_consistency` | Catalog action names are not yet in the test (plan Task 0, after Task 1) |
| Drag and drop | none | I-2, I-3, M-4 |

## Suggested order of fixes

1. I-2 and I-3, together with the pure drop-index function and its tests (M-4).
2. I-1, after deciding between a flag and a sentinel.
3. M-1 and M-2, after deciding on append behavior and the gallery key.
4. M-3, L-1, L-2 and L-3.
5. Run the visual suite and the manual check, then record the result in this review.

## Open decisions

- **I-1:** flag or sentinel for "customized but empty".
- **M-1:** append missing catalog items to saved layouts, or start them in Available.
- **M-2:** pass the toolbar key to the gallery view, or accept the classic preview.

---

## Re-review and fixes (2026-12-15, second pass)

### Status of each finding

| Finding | Status | Notes |
|---|---|---|
| I-1 Empty layout resets to defaults | **Fixed** (first fix round) | `ToolbarLayout.encode_saved` stores an empty custom layout as the sentinel `__empty__`; `normalize` drops it. Covered in `windows_main`. |
| I-2 Drop position | **Fixed** (this pass) | The first fix counted the ListView's child widgets, which breaks once the list scrolls, because GtkListView only creates widgets for visible rows. The drop now picks the row under the pointer, reads its model position from the `"nogit-list-item"` data (the convention used by `ContextMenu.listview_position_at`), and uses the pure `ToolbarLayout.insert_index_for_hit`. `index_for_drop` was removed. Unit tests cover unscrolled, scrolled (row 12 drawn at the top), last-row and empty-area drops. |
| I-3 Move-down off-by-one | **Fixed** (first fix round) | `ToolbarLayout.move_target_for_drop`, with unit tests. |
| M-1 Missing catalog items not appended | **Resolved by decision** | New catalog items start in Available and are not added to saved layouts. Plan wording updated (Task 1 rule 3 and test list). |
| M-2 Gallery shows the classic toolbar | **Accepted** | Only the gallery preview uses `"classic"`; the real dialog gets the right key from `present`. Commented in `configure ()`. |
| M-3 Raw guard in `toolbar_actions.vala` | **Fixed** (first fix round) | `ActionRegistry.add_to_map`. This pass also made `add_get` reuse `add_to_map` instead of a second copy of the same code. The second review wrongly listed M-3 as open. |
| M-4 No drag-and-drop tests | **Fixed** | Pure helpers for the drop index and move target are unit-tested. The widget-level drop is still not tested. |
| L-1 `TagAndStashActions` early return | **No change needed** | `MainWindowModels` creates `branches_vm` in all three constructors, so the null branch is not reached. |
| L-2 `ActionRegistry.has` unused | **Withdrawn** | It is used in `history_actions.vala` (`show_recyclable`). |
| L-3 Stash label | **Fixed** | Catalog label is now "Save Stash", matching the toolbar buttons; spec table updated; `po/nogit.pot` regenerated (`ninja -C build-ci nogit-pot`). |

### Verification

| Check | Result |
|---|---|
| `meson compile -C build-ci` | Passes |
| `./ci.sh --keep --headless --no-visual --no-perf` | 112 of 112 pass (plus 5 of 5 in the second group) |
| First headless run | `pot_currency` failed because of the label rename (fixed by regenerating the pot). `docking` timed out once waiting for dock geometry in `log_window`; it passed on the rerun, so it is treated as a flake. |
| `accessibility` on the live GNOME desktop | Fails intermittently (2 of 3 runs) on a fatal `Gdk-WARNING` about `gdk_frame_timings_presented()` from the compositor. It passes under headless Weston. This is environmental, not caused by the toolbar code. |
| Visual suite | **Not run** |
| Manual drag-and-drop check in the dialog | **Not run** |

### Remaining

- Run the visual suite and confirm the existing baselines are unchanged.
- Check drag and drop by hand in a scrolled Selected list.
- Optional: run the UI suites headless by default when the desktop compositor emits frame-timing warnings, or filter that warning in the test harness.
