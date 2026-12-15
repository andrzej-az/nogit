# Configurable Top Toolbar ("Configure Toolbar…") Design

**Date:** 2026-12-15
**Status:** Draft

## Goal

Let the user choose which actions appear on the top toolbar of the main window, and in what order, from a right-click menu on the toolbar:

1. Right-click on the toolbar shows a context menu with one entry, **Configure Toolbar…**.
2. The entry opens a dialog with two lists:
   - **Available**: every toolbar-capable action (catalog entries) plus the two spacer items.
   - **Selected**: the current toolbar, in order.
3. Add >> / << Remove move items between the lists. Items in Selected can be reordered by drag and drop.
4. Two spacer items may be added any number of times:
   - `|` **separator**: a vertical line.
   - `<->` **flexible spacer**: expands to fill the free width, pushing the following items to the right.
5. "Show text below icon" is a single global option that applies to every toolbar button.
6. OK saves and applies. Cancel discards.

### Non-Goals (v1)

- Agents mode. It has no toolbar, so there is nothing to configure there.
- Actions without an icon. They are not in the catalog until an icon exists.
- Fetch, Check Out, Changes, Conflict Solver, Drop, Finish, Ignore. These have no icon yet.
- Per-window layouts. One layout is shared by every window of the same chrome.

### Decisions (from review)

- **One layout per toolbar.** The classic chrome (`ui/main_chrome_classic.ui`) has one top toolbar, used by the Log and Working Tree windows. The standard chrome (`ui/main_chrome_standard.ui`) has two, one for History mode and one for Local Files mode, and their actions differ. Each toolbar has its own saved layout: three keys in total. Changing one does not change the others.
- `<->` is a flexible spacer, not a fixed-width gap.
- The catalog contains only actions that already have an icon in `icons/hicolor/scalable/actions/`.

---

## Architecture & Layer Boundaries

Dependency direction is one-way: `core <- git <- services <- viewmodels <- ui <- app` (see [docs/architecture.md](../../architecture.md), enforced by `tests/test_layering.vala`).

### 1. Settings (services layer)

**Files:** `data/dev.nogit.NoGit.gschema.xml`, `src/services/settings/settings_service.vala`

New keys:

| Key | Type | Default |
|---|---|---|
| `toolbar-items-classic` | `as` | built-in classic default (see "Default layouts") |
| `toolbar-items-standard-history` | `as` | built-in History default (see Default Layouts) |
| `toolbar-items-standard-local-files` | `as` | built-in Local Files default (see Default Layouts) |
| `toolbar-show-text` | `b` | `true` |

Each list entry is an item id from the catalog, or a spacer id (`sep:<n>` or `gap:<n>`, where `<n>` is any unique suffix).

`SettingsService` gets matching properties, following the existing pattern (`bind_all`, `changed` signal, fallback values when GSettings is unavailable).

### 2. Catalog and layout model (viewmodels layer, GTK-free)

**New file:** `src/viewmodels/toolbar/toolbar_layout.vala`

- `ToolbarItemKind`: `BUTTON`, `MENU`, `SEPARATOR`, `SPACER`.
- `ToolbarCatalogItem`: `id`, `label`, `icon_name`, `kind`, `action` (for BUTTON, e.g. `repo.commit`), `menu_id` (for MENU, e.g. `pull_menu`).
- `ToolbarCatalog`: the static list of catalog items (see Initial Catalog).
- `ToolbarLayout`: an ordered list of ids for one chrome.
  - `normalize (string[] saved)`: drops unknown ids (including the `__empty__` sentinel for an intentionally emptied custom toolbar) and drops duplicate catalog ids (spacer ids may repeat), preserving the user's selected subset (new catalog items start in Available). If the saved list is empty (`[]`), it uses the default layout for that chrome.
  - `add`, `remove`, `move (from, to)`, `reset_to_default`.
  - `to_strv` / `from_strv` for GSettings.

Unit-testable without GTK.

### 3. View-model for the dialog (viewmodels layer)

**New file:** `src/viewmodels/dialogs/configure_toolbar_vm.vala`

- Holds a working copy of the layout and the show-text flag.
- Exposes `available` and `selected` as `GLib.ListStore`-backed models.
- Methods: `add_to_selected`, `remove_from_selected`, `move_selected`, `set_show_text`, `reset_to_default`, `apply ()` (writes to SettingsService), `cancel ()`.
- Available shows catalog items not currently selected, in catalog order. The two spacer types (`|` and `<->`) sit in a separate section at the bottom of the list. They are always available, and each can be added any number of times.

### 4. Toolbar rendering (ui layer)

**Files:** `ui/main_chrome_classic.ui` (add id `chrome_toolbar_box` to the existing toolbar `GtkBox`), new `src/ui/main/toolbar_builder.vala`, `src/ui/main/main_window_view.vala`

- `ToolbarBuilder` takes the layout, the builder, and the window's action group, and rebuilds the toolbar box children in order.
- The standard chrome has two toolbars, one inside each mode page of `main_mode_stack`:
  - `page_history` (`ui/main_chrome_standard.ui`, around line 213): Pull, Push, separator, Add Branch, Add Tag, separator, Merge, Rebase, Cherry-Pick, Revert, flexible spacer, Discover.
  - `page_local_files` (around line 369): Pull, Push, Start, separator, Stage, Index Editor, Unstage, Discard, Delete, Save Stash, flexible spacer, Discover.
  - Both are rebuilt by the same `ToolbarBuilder`, each with its own layout key.
- Spacer rendering:
  - `SEPARATOR`: `GtkSeparator` with `orientation = vertical`.
  - `SPACER`: an empty `GtkBox` with `hexpand = true`.
- Show-text toggle: each button's label is hidden when text is off. In that case the button gets a `tooltip-text` so it stays accessible.
- `MainWindowView` listens to the settings `changed` signal for the active chrome's key and rebuilds the toolbar.

**Existing widgets are reused, not recreated.** Code looks up toolbar widgets by builder id, so the toolbar is rebuilt by re-parenting the existing `.ui` widgets:

- `chrome_pull_btn`, `chrome_sync_btn`, `chrome_push_btn`, `chrome_stash_btn`, `chrome_apply_btn`, `chrome_log_btn`, `chrome_gitflow_btn` are looked up in:
  - `src/ui/main/main_menus.vala` (`TOOLBAR_BINDINGS`), which attaches the dropdown menu models.
  - `src/ui/main/main_window_view.vala` (around lines 107–108 and 192), which handles the pull/sync/push/stash/apply/log/git-flow group and the Log button.
- Stage, Unstage, Discard, and Index Editor are sensitivity-managed (`main_window_view.vala` around lines 306 and 552).
- Buttons that have no `.ui` widget (for example, Commit or Blame) are created at runtime from the catalog with `action-name` set. They get enabled/disabled state from the `GAction`.

**Items whose action is missing** in a window (for example, `repo.stage` in a bare repository, or `win.mode_agents` in the Log window) are hidden, matching the `hidden-when: action-missing` rule in `ui/main_menu.ui`. They stay in the saved layout, so they reappear in windows that have the action.

### 5. Context menu and dialog (ui layer)

- A `GLib.Menu` with one item, "Configure Toolbar…", targets a new action `win.configure_toolbar`.
- Attached with `ContextMenu.attach_with_hook` (`src/ui/factories/context_menu.vala`) to the toolbar box. Right-click on a button also reaches the box, because GtkButton does not consume button 3. This needs a manual check, because MenuButtons may behave differently.
- The dialog is a new `ui/dialogs_configure_toolbar.ui` plus `src/ui/views/dialogs/configure_toolbar_view.vala`, following the existing dialog pattern.
- Drag and drop uses `Gtk.DragSource` / `Gtk.DropTarget` on the Selected list. Up / Down buttons are also provided for keyboard use.
- Register the new `.ui` file in `resources/nogit.gresource.xml`.

---

## Default Layouts

The defaults are the current toolbars, item for item. `sep:` is a vertical separator and `gap:` a flexible spacer. The default ids are fixed strings, so the defaults are stable across runs.

Classic top toolbar (`toolbar-items-classic`; current `chrome_toolbar_box`):
`pull`, `sync`, `push`, `sep:default-1`, `stage`, `index_editor`, `unstage`, `discard`, `sep:default-2`, `stash`, `apply`, `sep:default-3`, `log`, `blame`, `investigate`, `git_flow`, `sep:default-4`, `merge`, `rebase`, `gap:default-1`, `discover`

Standard, History mode (`toolbar-items-standard-history`; current `page_history` toolbar):
`pull`, `push`, `sep:default-1`, `branch`, `tag`, `sep:default-2`, `merge`, `rebase`, `cherry_pick`, `revert`, `gap:default-1`, `discover`

Standard, Local Files mode (`toolbar-items-standard-local-files`; current `page_local_files` toolbar):
`pull`, `push`, `start`, `sep:default-1`, `stage`, `index_editor`, `unstage`, `discard`, `delete`, `stash`, `gap:default-1`, `discover`

`discover` and `start` have no action yet, so they do nothing when clicked. `push` in the two standard toolbars is also a plain button with no action today; it is kept as it is. A later change can wire these buttons without changing the layout model.

## Initial Catalog

Only actions with an existing icon. Action names were checked against the UI files and action installers.

| Catalog id | Label | Icon | Kind | Action / menu |
|---|---|---|---|---|
| `pull` | Pull | `sg-pull-symbolic` | MENU | `pull_menu` |
| `sync` | Sync | `sg-sync-symbolic` | MENU | `sync_menu` |
| `push` | Push | `sg-push-symbolic` | MENU | `push_menu` |
| `commit` | Commit | `sg-commit-dialog-symbolic` | BUTTON | `repo.commit` |
| `branch` | Add Branch | `sg-branch-symbolic` | BUTTON | `repo.add_branch` |
| `tag` | Add Tag | `sg-tag-symbolic` | BUTTON | `repo.add_tag` |
| `merge` | Merge | `sg-merge-symbolic` | BUTTON | `repo.merge` |
| `rebase` | Rebase | `sg-rebase-symbolic` | BUTTON | `repo.rebase` |
| `cherry_pick` | Cherry-Pick | `sg-cherry-pick-symbolic` | BUTTON | `repo.cherry_pick` |
| `revert` | Revert | `sg-revert-symbolic` | BUTTON | `repo.revert` |
| `stash` | Save Stash | `sg-stash-symbolic` | MENU | `stash_menu` (`repo.save_stash`) |
| `apply` | Apply | `sg-apply-symbolic` | MENU | `apply_menu` |
| `stage` | Stage | `sg-stage-symbolic` | BUTTON | `repo.stage` |
| `unstage` | Unstage | `sg-unstage-symbolic` | BUTTON | `repo.unstage` |
| `discard` | Discard | `sg-discard-symbolic` | BUTTON | `repo.discard` |
| `delete` | Delete | `sg-delete-symbolic` | BUTTON | `repo.delete_files` |
| `index_editor` | Index Editor | `sg-index-editor-symbolic` | BUTTON | `repo.index_editor` |
| `blame` | Blame | `sg-blame-symbolic` | BUTTON | `repo.blame` |
| `investigate` | Investigate | `sg-investigate-symbolic` | BUTTON | `repo.investigate` |
| `git_flow` | Git-Flow | `sg-git-flow-symbolic` | MENU | `gitflow_menu` |
| `submodules` | Submodules | `sg-submodule-symbolic` | BUTTON | `repo.manage_submodules` |
| `log` | Log | `sg-history-symbolic` | MENU | `wt_log_menu` (`app.open_log`) |
| `history` | History | `sg-history-symbolic` | BUTTON | `win.mode_history` |
| `local_files` | Local Files | `sg-local-files-symbolic` | BUTTON | `win.mode_local_files` |
| `agents` | Agents | `sg-agents-symbolic` | BUTTON | `win.mode_agents` |
| `start` | Start | `sg-ai-sparkle-symbolic` | BUTTON | none yet |
| `discover` | Discover | `sg-discover-symbolic` | BUTTON | none yet |

Icons that exist but are not used by the catalog yet: `sg-folder`, `sg-repo`, `sg-save`, and the `sg-file-*` status icons. They can be added later.

Entries with a `MENU` kind reuse the existing menu models in `ui/menus/toolbar_menus.ui`. Entries marked `(repo.x)` in the table are the actions behind those menus.

---

## Testing

- **Unit (`tests/test_settings.vala`, new `tests/test_toolbar_layout.vala`):** normalize (unknown ids dropped, duplicates removed, missing items appended, empty list gives default), spacer ids may repeat, add/remove/move, round-trip through `to_strv` / `from_strv`.
- **Settings:** `toolbar-show-text` and the two layout keys read and write through the GSettings memory backend.
- **Dialog VM:** Available/Selected contents after add, remove, reorder, reset, cancel.
- **Windows (`tests/test_windows_main.vala`):** after applying a layout, the toolbar box children are in order; a hidden item stays in settings when its action is missing; the Log and Standard windows keep separate layouts.
- **Accessibility (`tests/test_accessibility.vala`):** icon-only buttons have a tooltip; the new `win.configure_toolbar` action has no shortcut conflict.
- **Layering (`tests/test_layering.vala`):** no GTK imports in `src/viewmodels/toolbar/` or `src/viewmodels/dialogs/configure_toolbar_vm.vala`.
- **Visual baselines (`tests/test_visual_baseline.vala`, `tests/baseline/`):** new baseline for the configured toolbar and for the dialog. Existing toolbar baselines (`log_window.png`, `standard_history.png`, `scoped_git_log.png`) will change when the default layout is applied; regenerate them deliberately.

---

## Adding a New Action Later

How much work depends on what the action already is:

| Case | Work | Files to touch |
|---|---|---|
| **A. Action exists** (already in a menu or a `.ui` button) and should go on the toolbar | Small. A catalog entry, plus an icon if none exists. | `src/viewmodels/toolbar/toolbar_layout.vala` (`ToolbarCatalog`). For a new icon, also an SVG under `icons/hicolor/scalable/actions/` and a line in `resources/nogit.gresource.xml`. |
| **B. New UI-only action** (no git work; opens a dialog or switches a view) | Medium. | Action installer in `src/ui/factories/*_actions.vala` (see `tag_stash_actions.vala` for the pattern: `SimpleAction`, `ActionState.bind_not_busy`, `group.add_action`). Call it from `src/ui/main/main_window_view.vala` (around lines 491–502). Menu entry in `ui/main_menu.ui` and/or `ui/menus/toolbar_menus.ui`. Optional shortcut in `src/ui/shortcut_registry.vala` (`ShortcutEntry`). Catalog entry. Tests. |
| **C. New git operation** (writes to the repository or talks to a remote) | Largest. | Everything in B, plus: a `RepoOp` subclass in `src/services/operations/ops/*.vala` (set `title`, `refresh_after`, `job_kind`, `ok_summary`, implement `execute`); a 1–3 line wrapper on `RepositoryOperations` (`src/services/operations/repository_operations.vala`); a characterization row in `tests/test_operation_outcomes.vala`; tests in `tests/test_services_operations.vala`. This is the path described in [docs/architecture.md](../../architecture.md) §2. |

Notes:
- Case A is the most common. Most toolbar candidates already exist as menu items. The toolbar only references action names, so no new action code is needed.
- If the action is only in a dropdown menu and not in a `.ui` button, a new toolbar `BUTTON` needs `action-name` set to the existing action. Nothing else changes.
- Every new action must also appear in the shortcut registry if it has an accelerator, or `tests/test_accessibility.vala` will flag it.

---

## Open Questions

1. **Resolved:** one layout per toolbar (three keys), since the standard History and Local Files toolbars hold different actions.
2. **Resolved:** the spacers `|` and `<->` appear in their own section at the bottom of the Available list.

## Implementation Order

1. Settings keys and `ToolbarLayout` / `ToolbarCatalog`, with unit tests.
2. `ToolbarBuilder` and re-parenting in the classic chrome, with the show-text toggle.
3. Context menu entry and `win.configure_toolbar`.
4. Configure Toolbar dialog (`.ui`, view, VM), with drag and drop and Up / Down.
5. Window tests, accessibility and layering tests, visual baselines.
