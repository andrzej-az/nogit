# Configurable Toolbar (Configure Toolbar…) Implementation Plan

> **For agentic workers:** Implement task by task. Steps use checkbox (`- [ ]`) syntax for tracking. Each task ends with a checkpoint that must pass before the next task starts.

**Goal:** Let the user choose and order the actions on three toolbars (classic top toolbar, standard History toolbar, standard Local Files toolbar) from a right-click menu entry "Configure Toolbar…". The dialog has Available and Selected lists, `|` and `<->` spacers, and a global "Show text below icon" option.

**Architecture:** A GTK-free catalog and layout model in `src/viewmodels/toolbar/` holds the rules (normalize, add, remove, move). Settings are stored as three GSettings string arrays. A `ToolbarBuilder` in `src/ui/main/` rebuilds each toolbar box by re-parenting the existing `.ui` widgets, so builder-id lookups keep working. A dialog view-model in `src/viewmodels/dialogs/` backs the dialog, which is a `View` subclass in `src/ui/views/dialogs/`.

**Spec:** [docs/superpowers/specs/2026-12-15-configure-toolbar-design.md](../specs/2026-12-15-configure-toolbar-design.md)

**Tech stack:** Vala, GTK 4, GLib/GIO (GSettings), Gee, Meson, the existing `tests/` Vala test executables.

---

## Global Constraints

- Layering (`core <- git <- services <- viewmodels <- ui <- app`): `src/viewmodels/toolbar/` and `src/viewmodels/dialogs/configure_toolbar_vm.vala` must not import `Gtk`, `Gdk` or `Gdk.Display`. The GTK-only parts live in `src/ui/`. `tests/test_layering.vala` must keep passing.
- Do not rename or remove existing toolbar widget ids. Existing code (`src/ui/main/main_menus.vala` `TOOLBAR_BINDINGS`, `src/ui/main/main_window_view.vala`) looks them up by id.
- Action names (`repo.*`, `win.mode_*`, `app.open_log`) are not renamed.
- Build with `-Dfatal_vala_warnings=true` (already the default in `ci.sh`). Tests run with `G_DEBUG=fatal-warnings`, so any warning fails the run.
- Do not commit unless the user asks. The repository is a git repository on `main`.

## Build and Test Commands

```bash
# Configure build-ci once, then run the full non-visual suite
./ci.sh --keep --no-visual --no-perf

# Iterate on one suite (suite names are the first argument of test() in tests/meson.build)
meson compile -C build-ci
meson test -C build-ci settings --print-errorlogs
meson test -C build-ci toolbar_layout --print-errorlogs
meson test -C build-ci vm_toolbar --print-errorlogs
meson test -C build-ci windows_main --print-errorlogs

# Visual baselines (only after the UI is final; see Task 11)
NOGIT_UPDATE_BASELINE=1 ./ci.sh --keep   # only for the new configure_toolbar.png; existing baselines must not change
```

Run `meson test -C build-ci --list` to confirm the exact names of the suites in the build.

---

## Open Decisions

**D1. Discover and Start buttons. Resolved: kept.** The default layouts are the current toolbars item for item. That includes the `discover` button in all three toolbars and the `start` button in the Local Files toolbar. Both have no action yet. They are catalog entries with no action.

**Related finding:** the `push` button in both standard toolbars also has no action today. It stays as it is, and the layout treats it as a normal `push` item.

Decision recorded here: `[x] D1 accepted (keep current layout as default)`

**D2. Action refactor before the toolbar work. Accepted.** Task 0 adds a small action helper, moves the eight installers onto it, adds one context object for installer dependencies, and adds a consistency test for action names. Behavior does not change. The single action table is deferred (see "Deferred" after Task 12).

---

## File Map

| File | Change |
|---|---|
| `src/ui/factories/action_registry.vala` | **Create (Task 0).** `ActionRegistry.add`: idempotent action registration, weak references, optional busy binding |
| `src/ui/factories/action_context.vala` | **Create (Task 0).** `ActionContext`: the window, session, settings and view-models that installers need |
| `src/ui/factories/*_actions.vala` (8 files) | **Modify (Task 0).** Register through `ActionRegistry`; take an `ActionContext` |
| `tests/test_action_consistency.vala` | **Create (Task 0).** Every action named in menus and shortcuts is registered |
| `src/viewmodels/toolbar/toolbar_layout.vala` | **Create.** `ToolbarItemKind`, `ToolbarCatalogItem`, `ToolbarCatalog`, `ToolbarLayout` (pure functions) |
| `src/viewmodels/meson.build` | Add the new viewmodel sources |
| `data/dev.nogit.NoGit.gschema.xml` | Add `toolbar-items-classic`, `toolbar-items-standard-history`, `toolbar-items-standard-local-files` (`as`), `toolbar-show-text` (`b`) |
| `src/services/settings/settings_service.vala` | Add `toolbar_show_text`, `get_toolbar_layout`, `set_toolbar_layout`, bind in `bind_all`, add fallback values |
| `src/viewmodels/dialogs/configure_toolbar_vm.vala` | **Create.** Dialog view-model (working copy, Available/Selected, apply/cancel) |
| `src/ui/main/toolbar_builder.vala` | **Create.** Rebuilds a toolbar box from a layout; re-parents existing widgets; creates spacers and missing buttons |
| `src/ui/main/main_window_view.vala` | Attach builders to the classic and standard toolbars; listen to settings changes; install the action and the context menu |
| `src/ui/main/main_menus.vala` | No change expected (reuse `TOOLBAR_BINDINGS` for menu models) |
| `ui/main_chrome_classic.ui` | Add id `chrome_toolbar_box`; add ids to unnamed toolbar buttons |
| `ui/main_chrome_standard.ui` | Add ids `std_history_toolbar_box` and `std_local_toolbar_box`; add ids to unnamed toolbar buttons |
| `ui/menus/toolbar_menus.ui` | Add `toolbar_context_menu` with "Configure Toolbar…" |
| `src/ui/factories/toolbar_actions.vala` | **Create.** Installs `win.configure_toolbar` and attaches the context menu |
| `ui/dialogs_configure_toolbar.ui` | **Create.** Dialog layout |
| `src/ui/views/dialogs/configure_toolbar_view.vala` | **Create.** `View` subclass: list factories, drag and drop, buttons |
| `src/ui/meson.build` | Add the new UI sources |
| `resources/nogit.gresource.xml` | Add `ui/dialogs_configure_toolbar.ui` |
| `tests/test_toolbar_layout.vala` | **Create.** Pure-model unit tests |
| `tests/test_vm_toolbar.vala` | **Create.** Dialog view-model tests |
| `tests/test_settings.vala` | Extend with the new keys |
| `tests/test_theme_and_icons.vala` | Extend with the catalog icons |
| `tests/test_windows_main.vala` | Extend with toolbar ids, toolbar contents and the action |
| `tests/test_accessibility.vala` | Extend with tooltips and action-conflict checks |
| `tests/meson.build` | Register the new test executables |
| `tests/baseline/configure_toolbar.png` | New dialog baseline only (Task 11) |
| `docs/architecture.md` | One paragraph describing the toolbar layout module |

---

### Task 0: Action registration refactor (prerequisite)

**Goal:** make adding an action a small, local change. Remove the repeated guard and weak-reference code, give installers one context object, and catch missing or misspelled action names in a test.

**Files:**
- Create: `src/ui/factories/action_registry.vala`, `src/ui/factories/action_context.vala`, `tests/test_action_consistency.vala`
- Modify: the eight `src/ui/factories/*_actions.vala` files, `src/ui/main/main_window_view.vala` (installer call sites, around lines 490–502), `src/ui/views/tools/scoped_log_view.vala` (around line 33), `src/ui/meson.build`, `tests/meson.build`

**Size:** M

**Constraints:**
- Action names, labels, parameter types, sensitivity and the order of registration stay the same. This is a behavior-preserving refactor, so the existing tests are the main check.
- Each installer is migrated in its own step and checked before the next one.

- [ ] **Step 1: ActionRegistry helper**

Create `src/ui/factories/action_registry.vala`:

```vala
namespace NoGit.UI {

    public delegate void ActionHandler (GLib.Variant? param);

    /**
     * Registers actions on a group. Replaces the hand-written
     * `if (group.lookup_action (name) == null)` guard, the weak-reference setup and the
     * `bind_not_busy` call that every installer repeats.
     */
    public class ActionRegistry : GLib.Object {

        /**
         * Adds `name` to `group` unless it already exists (the existing guard's behavior).
         * Returns true when the action was added.
         */
        public static bool add (
            GLib.SimpleActionGroup group,
            string name,
            GLib.VariantType? param_type,
            owned ActionHandler handler,
            RepositoryOperations? busy_ops = null
        ) { ... }
    }
}
```

Implementation rules:
- Return `false` without changing the group if the action exists.
- Keep the handler in a box object (as `HandlerBox` in `input_dialog_view.vala` does) so the closure's captures are released with the action.
- If `busy_ops` is non-null, call `ActionState.bind_not_busy (act, busy_ops)` after `group.add_action`.
- Do not hold a strong reference to the window or session inside the helper.

Test: a unit test in `tests/test_action_consistency.vala` that adds a name twice and checks the second call returns `false`, the handler fires once per activation, and `busy_ops` disables the action during an operation.

- [ ] **Step 2: Pilot on one installer**

Migrate `tag_stash_actions.vala` first. It has a clear pattern (`add_tag`, `delete_tag`, `save_stash`, and others). Replace each guarded block with an `ActionRegistry.add` call. Keep the names and the `run_*` helpers as they are.

Checkpoint: `meson test -C build-ci windows_main --print-errorlogs` passes unchanged.

- [ ] **Step 3: Migrate the other seven installers**

One file per step, in this order: `branch_actions`, `remote_actions`, `submodule_actions`, `repository_actions`, `history_actions`, `working_tree_actions`, `tool_actions`. After each file, run `windows_main`. Do not change behavior in the same step as the migration.

Goal state: `grep -rn 'lookup_action' src/ui/factories` returns only `action_registry.vala`.

- [ ] **Step 4: ActionContext**

Create `src/ui/factories/action_context.vala`. It holds the objects installers need, and every field is nullable as it is today:

```vala
public class ActionContext : GLib.Object {
    public Gtk.Window window { get; construct; }
    public RepositorySession session { get; construct; }
    public NoGit.Services.SettingsService? settings { get; construct; default = null; }
    public RepositoryStatusViewModel? status_vm { get; construct; default = null; }
    public GraphPanelViewModel? graph { get; construct; default = null; }
    public BranchesPanelViewModel? branches { get; construct; default = null; }
    public WorkingTreeViewModel? working_tree { get; construct; default = null; }
    public CommitBoxViewModel? commit_box { get; construct; default = null; }
    public Gtk.Stack? mode_stack { get; construct; default = null; }
}
```

Change each installer's `install (...)` to `install (ActionContext ctx, GLib.SimpleActionGroup group)`, or to the group pair it needs (`repo` and `view`). Build the context once in `main_window_view.vala` and once in `scoped_log_view.vala`. Migrate one installer per step, as in Step 3.

Note: the view-models in the context are weak references, as they are today. Do not turn them into strong references, because that would create cycles (`docs/architecture.md` §3).

- [ ] **Step 5: Consistency test**

Create `tests/test_action_consistency.vala`. It collects every action name the UI refers to and checks that each one is registered:
1. Read `ui/*.ui` and `ui/menus/*.ui` (from the resource bundle or the source tree) and collect the values of `attribute name="action"` and `property name="action-name"`. Strip any detailed-action target, for example `win.configure_toolbar('classic')` becomes `win.configure_toolbar`.
2. Collect `action` from `ShortcutRegistry.entries ()`.
3. Build the main windows with the existing demo fixtures (the same way `windows_main` does) and check that each name resolves through `lookup_action` on the window, `repo_actions`, `view_actions`, or the application, according to its prefix (`repo.`, `view.`, `win.`, `app.`).
4. Allowlist: `dialog.*` (installed inside dialogs, not on main windows), and names listed as stubs in the spec (none at this point; `discover` and `start` have no action, so they are not named anywhere).

Failure output lists every missing name in one message, so one run shows all of them.

Checkpoint: `meson test -C build-ci action_consistency --print-errorlogs`.

- [ ] **Step 6: Checkpoint for the whole task**

```bash
./ci.sh --keep --no-visual --no-perf
```

Expected: all suites pass, and the grep in Step 3 returns only the helper. Visual baselines must not change, so run the visual suite as well (`./ci.sh --keep`).

**After Task 1:** add the names from `ToolbarCatalog.all ()` to the consistency test. Each catalog action must resolve like a menu action.

---

### Task 1: Catalog and layout model (pure, GTK-free)

**Files:**
- Create: `src/viewmodels/toolbar/toolbar_layout.vala`
- Modify: `src/viewmodels/meson.build`
- Create: `tests/test_toolbar_layout.vala`
- Modify: `tests/meson.build`

**Size:** M

- [ ] **Step 1: Create the model file**

Namespace: `NoGit.ViewModels`. Contents:

```vala
using Gee;

namespace NoGit.ViewModels {

    public enum ToolbarItemKind {
        BUTTON,
        MENU,
        SEPARATOR,
        SPACER
    }

    /** One entry in the toolbar catalog. Spacers are not catalog entries; see ToolbarLayout. */
    public class ToolbarCatalogItem : GLib.Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public string icon_name { get; construct; }
        public ToolbarItemKind kind { get; construct; }
        /** Action name for BUTTON (e.g. "repo.commit"); null when the button has no action yet. */
        public string? action { get; construct; }
        /** Menu id in ui/menus/toolbar_menus.ui for MENU (e.g. "pull_menu"). */
        public string? menu_id { get; construct; }

        public ToolbarCatalogItem (string id, string label, string icon_name,
                                   ToolbarItemKind kind, string? action, string? menu_id) {
            Object (id: id, label: label, icon_name: icon_name, kind: kind,
                    action: action, menu_id: menu_id);
        }
    }

    public class ToolbarCatalog : GLib.Object {
        // Entries listed in the order they appear in the Available list.
        // Only actions with an icon in icons/hicolor/scalable/actions/ are listed.
        public static Gee.List<ToolbarCatalogItem> all () { ... }
        public static ToolbarCatalogItem? find (string id) { ... }
    }
}
```

Fill `all ()` with the 27 entries from the spec's Initial Catalog table (including `discover` and `start`). Build the list once with a static field, so `find` is cheap. Use `_()` labels only in the UI layer. In the viewmodel, keep labels as plain strings and translate them in the view, so the model stays GTK-free.

- [ ] **Step 2: Add the defaults and the layout rules**

Add `ToolbarDefaults` with three `string[]` constants (the spec's Default Layouts section gives the values) and `for_key (string toolbar_key)`:

```vala
public class ToolbarDefaults : GLib.Object {
    public const string[] CLASSIC = { "pull", "sync", "push", "sep:default-1", "stage", "index_editor", "unstage", "discard", "sep:default-2", "stash", "apply", "sep:default-3", "log", "blame", "investigate", "git_flow", "sep:default-4", "merge", "rebase", "gap:default-1", "discover" };
    public const string[] STANDARD_HISTORY = { "pull", "push", "sep:default-1", "branch", "tag", "sep:default-2", "merge", "rebase", "cherry_pick", "revert", "gap:default-1", "discover" };
    public const string[] STANDARD_LOCAL_FILES = { "pull", "push", "start", "sep:default-1", "stage", "index_editor", "unstage", "discard", "delete", "stash", "gap:default-1", "discover" };

    public static string[] for_key (string toolbar_key) { ... }
}
```

The default separator ids are fixed strings (`sep:default-1`, and so on), so the defaults are stable across runs. Only user-added separators use random ids.

Layout rules:

In the same file, add `public class ToolbarLayout : GLib.Object` with static functions. Keep them pure so tests can call them without any setup:

```vala
public const string SEPARATOR_PREFIX = "sep:";
public const string SPACER_PREFIX = "gap:";

public static bool is_spacer_id (string id) {
    return id.has_prefix (SEPARATOR_PREFIX) || id.has_prefix (SPACER_PREFIX);
}

public static bool is_separator_id (string id) { return id.has_prefix (SEPARATOR_PREFIX); }

public static string new_separator_id () {
    return SEPARATOR_PREFIX + GLib.Uuid.string_random ();
}

public static string new_spacer_id () {
    return SPACER_PREFIX + GLib.Uuid.string_random ();
}

/** Returns the layout to show for `saved`, falling back to `defaults` when `saved` is empty. */
public static string[] normalize (string[] saved, string[] defaults) { ... }

public static string[] add (string[] layout, string id, int index = -1) { ... }
public static string[] remove_at (string[] layout, int index) { ... }
public static string[] move (string[] layout, int from, int to) { ... }
```

`normalize` rules, in order:
1. If `saved` is empty (`[]`), return `defaults` (normalized the same way).
2. Drop any id that is not a spacer and is not in the catalog (including the `__empty__` sentinel for an intentionally emptied custom layout).
3. Drop a catalog id if it appears again later (keep the first). Spacer ids may repeat. Missing catalog items stay in Available rather than being appended.

- [ ] **Step 3: Register the source**

Add `'toolbar/toolbar_layout.vala',` to the viewmodel source list in `src/viewmodels/meson.build`, next to `'dialogs/input_dialog_vm.vala'`.

- [ ] **Step 4: Write unit tests**

Create `tests/test_toolbar_layout.vala` with `namespace NoGitTests` and a `main` that uses `Test.init` and `Test.add_func`, in the same style as `tests/test_layering.vala`. Test cases:
- `normalize` with empty saved input returns defaults.
- Unknown id is dropped.
- Duplicate catalog id keeps the first occurrence.
- Two `sep:` ids with different suffixes are both kept.
- A catalog item missing from `saved` is not added to the layout (it stays in Available).
- `add` with `index = -1` appends. `add` with an index inserts there.
- `remove_at` and `move` keep the other items in order, and out-of-range indexes do nothing.
- `new_separator_id ()` gives unique values across ten calls.

Register in `tests/meson.build` as a `unit` suite named `toolbar_layout`, linking `nogit_viewmodels_dep` (or the same dependency the other viewmodel tests use; copy `test_vm_tools_and_setup`'s entry).

- [ ] **Step 5: Checkpoint**

```bash
meson compile -C build-ci && meson test -C build-ci toolbar_layout --print-errorlogs
```

Expected: all `toolbar_layout` cases pass with zero warnings. Then run `meson test -C build-ci layering --print-errorlogs`, which must pass.

---

### Task 2: GSettings keys and SettingsService API

**Files:**
- Modify: `data/dev.nogit.NoGit.gschema.xml`
- Modify: `src/services/settings/settings_service.vala`
- Modify: `tests/test_settings.vala`

**Size:** S

- [ ] **Step 1: Add the schema keys**

Insert after `investigate-ignore-ws` (near line 190), following the `recent-commit-messages` style (`type="as"`, default `[]`):

```xml
<key name="toolbar-items-classic" type="as">
  <default>[]</default>
  <summary>Items on the classic top toolbar, in order (empty means the built-in default)</summary>
</key>
<key name="toolbar-items-standard-history" type="as">
  <default>[]</default>
  <summary>Items on the standard History toolbar, in order (empty means the built-in default)</summary>
</key>
<key name="toolbar-items-standard-local-files" type="as">
  <default>[]</default>
  <summary>Items on the standard Local Files toolbar, in order (empty means the built-in default)</summary>
</key>
<key name="toolbar-show-text" type="b">
  <default>true</default>
  <summary>Show a text label below each toolbar icon</summary>
</key>
```

- [ ] **Step 2: Add the service API**

In `settings_service.vala`:
- Add `public bool toolbar_show_text { get; set; default = true; }` next to the other properties (around line 66).
- Add `gsettings.bind ("toolbar-show-text", this, "toolbar-show-text", GLib.SettingsBindFlags.DEFAULT);` in `bind_all` (around line 201).
- Add a public method that maps a chrome key to its GSettings key:

```vala
/** Layout keys: "classic", "standard-history", "standard-local-files". */
public string[] get_toolbar_layout (string toolbar_key) {
    return get_strv_setting ("toolbar-items-" + toolbar_key);
}

public void set_toolbar_layout (string toolbar_key, string[] layout) {
    set_strv_setting ("toolbar-items-" + toolbar_key, layout);
}
```

Check the existing `get_strv_setting` / `set_strv_setting` (around lines 322 and 334). They already use the fallback store when GSettings is unavailable, so reuse them and do not add a new fallback.

- [ ] **Step 3: Extend the settings tests**

In `tests/test_settings.vala`, in the defaults block, assert `toolbar_show_text == true` and `get_toolbar_layout ("classic").length == 0`. In the read/write block, round-trip `set_toolbar_layout ("standard-history", { "pull", "sep:a" })` and read it back. Check `changed` is emitted for `toolbar-show-text`.

- [ ] **Step 4: Checkpoint**

```bash
meson compile -C build-ci && meson test -C build-ci settings --print-errorlogs
```

---

### Task 3: Icon check for the catalog

**Files:** Modify `tests/test_theme_and_icons.vala`

**Size:** S

- [ ] **Step 1:** In the `/theme/required_svg_icons_resolve` test (around line 24), add the icon name of every `ToolbarCatalog.all ()` entry to the list of names it checks. Each one must resolve through the icon theme. This test is the guard for the rule "only actions with icons go in the catalog".
- [ ] **Step 2: Checkpoint:** `meson test -C build-ci theme_and_icons --print-errorlogs` (use the suite name from `meson test --list`).

---

### Task 4: Dialog view-model

**Files:**
- Create: `src/viewmodels/dialogs/configure_toolbar_vm.vala`
- Modify: `src/viewmodels/meson.build`
- Create: `tests/test_vm_toolbar.vala`
- Modify: `tests/meson.build`

**Size:** M

The view-model holds a working copy of one toolbar's layout and the show-text flag, so Cancel discards changes.

- [ ] **Step 1: Define the row object**

`ToolbarListRow : GLib.Object` with `id`, `label`, `icon_name`, `is_spacer`, and `is_separator`. The Available and Selected `GLib.ListStore`s hold these rows. Rows are regenerated on every change, not mutated in place, so `GLib.ListStore` change notifications are simple.

- [ ] **Step 2: Define the view-model**

```vala
public class ConfigureToolbarViewModel : GLib.Object {
    public string toolbar_key { get; construct; }        // "classic", "standard-history", "standard-local-files"
    public string[] defaults { get; construct; }
    public bool show_text { get; set; }

    public GLib.ListStore available { get; private set; }
    public GLib.ListStore selected { get; private set; }

    public signal void changed ();

    public ConfigureToolbarViewModel (string toolbar_key, string[] defaults, string[] saved_layout, bool show_text) { ... }

    public void add_from_available (uint available_index, int selected_index = -1);
    public void remove_selected (uint index);
    public void move_selected (uint from, uint to);
    public void reset_to_default ();
    public string[] layout () { ... }
    public void rebuild_lists () { ... }
}
```

- `available` = catalog items not in the layout (in catalog order), then `|` and `<->` at the bottom (spec decision).
- `selected` = the layout, in order.
- Spacers in the Available list create a **new** spacer id each time they are added, using `new_separator_id ()` or `new_spacer_id ()`.
- Adding a catalog item removes it from Available. Removing it from Selected returns it to Available, at its catalog position.
- `reset_to_default ()` sets the layout to `defaults` and the show-text flag to `true`.

- [ ] **Step 3: Persist on OK, not in the view-model**

The view-model does not write settings. The view calls `settings.set_toolbar_layout (toolbar_key, vm.layout ())` and `settings.toolbar_show_text = vm.show_text` when OK is clicked. This keeps the VM free of settings and easy to test.

- [ ] **Step 4: Register and test**

Add the source to `src/viewmodels/meson.build`. Create `tests/test_vm_toolbar.vala` with cases:
- Initial lists match the saved layout, and Available excludes selected catalog ids.
- Spacers always stay in Available, at the bottom.
- Add a catalog item: it moves from Available to Selected, at the given index.
- Add a spacer: Selected gains a new `sep:` id, and Available still has the spacers.
- Remove from Selected: the item returns to Available in catalog order.
- Move up and down keep the other items' order.
- `reset_to_default` restores defaults and sets `show_text` to `true`.
- `layout ()` returns the Selected ids in order.

Register in `tests/meson.build` as the `vm_toolbar` unit suite.

- [ ] **Step 5: Checkpoint:** `meson test -C build-ci vm_toolbar --print-errorlogs` and `layering`.

---

### Task 5: Add ids to toolbar widgets in the UI files

**Files:**
- Modify: `ui/main_chrome_classic.ui`
- Modify: `ui/main_chrome_standard.ui`

**Size:** S

The builder needs a stable id for every toolbar item. Items that already have an id keep it. Add ids only to the rest. Do not change any layout, class, action or order.

**Classic (`ui/main_chrome_classic.ui`):**
- Box: `chrome_toolbar_box` (the `GtkBox` with class `sg-toolbar`, no id today).
- Existing ids, keep: `chrome_pull_btn`, `chrome_sync_btn`, `chrome_push_btn`, `chrome_stash_btn`, `chrome_apply_btn`, `chrome_log_btn`, `chrome_gitflow_btn`, `chrome_btn_merge`, `chrome_btn_rebase`.
- Add: `chrome_btn_stage`, `chrome_btn_index_editor`, `chrome_btn_unstage`, `chrome_btn_discard`, `chrome_btn_blame`, `chrome_btn_investigate`, `chrome_btn_discover`.

**Standard History (`page_history` box, around line 213):**
- Box: `std_history_toolbar_box`.
- Existing ids, keep: `std_history_pull_btn`, `std_btn_add_branch`, `std_btn_merge`, `std_btn_rebase`, `std_btn_cherry_pick`, `std_history_revert_btn`.
- Add: `std_history_push_btn` (the `GtkButton` that contains `std_history_push_badge`), `std_history_btn_tag` (the Add Tag button), `std_history_btn_discover`.

**Standard Local Files (`page_local_files` box, around line 369):**
- Box: `std_local_toolbar_box`.
- Existing ids, keep: `std_local_pull_btn`.
- Add: `std_local_push_btn` (the `GtkButton` that contains `std_local_push_badge`), `std_local_btn_start`, `std_local_btn_stage`, `std_local_btn_index_editor`, `std_local_btn_unstage`, `std_local_btn_discard`, `std_local_btn_delete`, `std_local_btn_stash`, `std_local_btn_discover`.

Every id must be unique within its file. Add the three box ids and every new button id to the `test_all_ui_ids_and_types_present` list in `tests/test_windows_main.vala` (around line 800).

Checkpoint: `meson compile -C build-ci && meson test -C build-ci windows_main --print-errorlogs`.

---

### Task 6: ToolbarBuilder (UI)

**Files:**
- Create: `src/ui/main/toolbar_builder.vala`
- Modify: `src/ui/meson.build`

**Size:** L

This is the core task. It rebuilds a toolbar box in the order of a layout, reusing the existing widgets.

- [ ] **Step 1: Mapping from catalog id to builder id**

Each toolbar has one slot map from catalog id to builder id. Only the items that have a widget in that toolbar are listed.

| Toolbar | Catalog id → builder id |
|---|---|
| Classic (`chrome_toolbar_box`) | `pull` → `chrome_pull_btn`, `sync` → `chrome_sync_btn`, `push` → `chrome_push_btn`, `stage` → `chrome_btn_stage`, `index_editor` → `chrome_btn_index_editor`, `unstage` → `chrome_btn_unstage`, `discard` → `chrome_btn_discard`, `stash` → `chrome_stash_btn`, `apply` → `chrome_apply_btn`, `log` → `chrome_log_btn`, `blame` → `chrome_btn_blame`, `investigate` → `chrome_btn_investigate`, `git_flow` → `chrome_gitflow_btn`, `merge` → `chrome_btn_merge`, `rebase` → `chrome_btn_rebase`, `discover` → `chrome_btn_discover` |
| Standard History (`std_history_toolbar_box`) | `pull` → `std_history_pull_btn`, `push` → `std_history_push_btn`, `branch` → `std_btn_add_branch`, `tag` → `std_history_btn_tag`, `merge` → `std_btn_merge`, `rebase` → `std_btn_rebase`, `cherry_pick` → `std_btn_cherry_pick`, `revert` → `std_history_revert_btn`, `discover` → `std_history_btn_discover` |
| Standard Local Files (`std_local_toolbar_box`) | `pull` → `std_local_pull_btn`, `push` → `std_local_push_btn`, `start` → `std_local_btn_start`, `stage` → `std_local_btn_stage`, `index_editor` → `std_local_btn_index_editor`, `unstage` → `std_local_btn_unstage`, `discard` → `std_local_btn_discard`, `delete` → `std_local_btn_delete`, `stash` → `std_local_btn_stash`, `discover` → `std_local_btn_discover` |

The local `stash` button is a `BUTTON` with `repo.save_stash`, while the classic `stash` is a `MENU`. Each toolbar uses its own widget, so the difference only matters when a user adds Stash to a toolbar that has no widget for it. In that case `ToolbarBuilder` creates the catalog kind (`MENU`).

- [ ] **Step 2: Attach**

```vala
public class ToolbarBuilder : GLib.Object {
    public Gtk.Box box { get; construct; }
    public Gtk.Builder builder { get; construct; }
    public Gee.HashMap<string, string> slots { get; construct; }  // from Step 1
    // Originals, looked up once and kept alive by the builder.
    private Gee.HashMap<string, Gtk.Widget> originals = new Gee.HashMap<string, Gtk.Widget> ();

    public ToolbarBuilder (Gtk.Builder builder, Gtk.Box box, Gee.HashMap<string, string> slots) { ... }

    /** Rebuilds `box` in `layout` order. `show_text` applies to every button. */
    public void apply (string[] layout, bool show_text) { ... }
}
```

In `attach` (or the constructor):
- For each `slots` entry, `builder.get_object (slots[catalog_id])` returns the widget. Store it in `originals`.

- [ ] **Step 3: apply()**

1. Remove every child from `box` (`box.remove (child)` for each child from `box.get_first_child ()`). The `Gtk.Builder` keeps the originals alive, so nothing is destroyed.
2. For each id in `layout`:
   - If it is a separator id: `new Gtk.Separator (Gtk.Orientation.VERTICAL)`, append it.
   - If it is a spacer id (`gap:`): `new Gtk.Box (HORIZONTAL, 0)` with `hexpand = true`, append it.
   - Otherwise, look up the catalog item. If `originals` has a widget, use it. If not, create one (Step 4). Append it.
3. Set the show-text state on each button (Step 5).

Re-parenting is safe because a widget has only one parent. Each original is removed from `box` before it is appended, and only one copy of each catalog id is in the layout (see `normalize`).

- [ ] **Step 4: Create missing buttons**

When a catalog id has no original widget in this toolbar (for example `commit` in the classic toolbar):
- `BUTTON`: a `Gtk.Button` with `action_name = item.action` (skip if action is null), and a child box with a `Gtk.Image` (`icon-name`, `pixel-size` 16) and a `Gtk.Label` (the label), vertical, as in `ui/main_chrome_classic.ui`.
- `MENU`: a `Gtk.MenuButton`, same child layout, with `menu_model` from `builder.get_object (item.menu_id)`.
- Set `tooltip_text = item.label` on each created button.

Reuse of MENU and BUTTON widgets is the same as for originals, and `MainMenus.install` runs before the builder, so the menu models are already set on the originals.

- [ ] **Step 5: Show-text**

Write `find_label (Gtk.Widget w)`: depth-first search for the first `Gtk.Label` descendant. For each button in the layout:
- `label.visible = show_text`.
- `button.tooltip_text = catalog label` (always set, so icon-only buttons still have a tooltip).

If `find_label` returns null (an icon-only button), leave it alone.

- [ ] **Step 6: Register the source**

Add `main/toolbar_builder.vala` to `src/ui/meson.build` next to `main/main_menus.vala`.

- [ ] **Step 7: Checkpoint:** `meson compile -C build-ci`. The build must pass with fatal warnings. The window tests come in Task 9.

---

### Task 7: Wire the builders into the main windows

**Files:**
- Modify: `src/ui/main/main_window_view.vala`

**Size:** M

- [ ] **Step 1: Classic chrome**

Find where `chrome_pull_btn` and the other chrome buttons are configured (around lines 92–118, next to `MainMenus.install (builder, "chrome_menubar", layout.window_kind)`). After `MainMenus.install`:
1. Create `ToolbarBuilder (builder, chrome_toolbar_box, classic_slots ())`.
2. Read the layout with `settings.get_toolbar_layout ("classic")`, normalize it with `ToolbarLayout.normalize (saved, ToolbarDefaults.CLASSIC)`, and call `apply (layout, settings.toolbar_show_text)`.
3. Connect `settings.changed` so that when `toolbar-items-classic` or `toolbar-show-text` changes, the same code runs again.

Define the defaults in one place, in `toolbar_layout.vala`: `ToolbarDefaults.CLASSIC`, `STANDARD_HISTORY`, `STANDARD_LOCAL_FILES` as `string[]`. The spec's Default Layouts section is the source for these values.

- [ ] **Step 2: Standard chrome**

In `configure_standard_chrome` (around line 667), create two builders (`std_history_toolbar_box` with `history_slots ()`, `std_local_toolbar_box` with `local_slots ()`). Apply each one with its own key. Connect `settings.changed` for both keys.

- [ ] **Step 3: Pass settings in**

`context.services.settings` is already available in this file (around line 482). Pass `settings` into `configure_standard_chrome` and the classic configuration as a new parameter. Do not reach into globals.

- [ ] **Step 4: Disconnect on close**

The `changed` handler captures the builder. Connect it with a weak reference to the `ToolbarBuilder`, or disconnect when the window is destroyed, following the `WeakObjectRef` pattern in `src/ui/views/view.vala`. Check `docs/architecture.md` §3 for the closure-cycle rule.

- [ ] **Step 5: Checkpoint:** build passes. Run `meson test -C build-ci windows_main --print-errorlogs`. The existing window tests must still pass with the default layouts. A failure here usually means a missing id from Task 5.

---

### Task 8: Action, context menu and entry point

**Files:**
- Modify: `ui/menus/toolbar_menus.ui`
- Create: `src/ui/factories/toolbar_actions.vala`
- Modify: `src/ui/meson.build`
- Modify: `src/ui/main/main_window_view.vala`

**Size:** S

- [ ] **Step 1: Parameterized action**

The action takes the toolbar key as a string parameter, so one action serves all three toolbars and the dialog knows which toolbar was right-clicked:

- Action name: `win.configure_toolbar`, parameter type `s`. Values: `"classic"`, `"standard-history"`, `"standard-local-files"`.
- Menu: built in code, one `GLib.Menu` per toolbar, with one item `Configure Toolbar…` whose detailed action name is `win.configure_toolbar('<key>')`. Translate the label with `_()` in this file.

Do not add the menu to `ui/menus/toolbar_menus.ui`, because a static model cannot carry a different target per toolbar.

- [ ] **Step 2: Action and attachment**

Create `src/ui/factories/toolbar_actions.vala` (`namespace NoGit.UI`, `public class ToolbarActions : GLib.Object`):

```vala
public static void install (Gtk.Window window, Gee.Map<string, Gtk.Box> boxes_by_key,
                            NoGit.Services.SettingsService settings) {
    var act = new GLib.SimpleAction ("configure_toolbar", GLib.VariantType.STRING);
    var win_ref = new WeakWindowRef (window);
    var settings_ref = new WeakObjectRef (settings);
    act.activate.connect ((param) => {
        var w = win_ref.get_window ();
        var s = settings_ref.get_obj () as NoGit.Services.SettingsService;
        if (w == null || s == null || param == null) {
            return;
        }
        string key = param.get_string ();
        ConfigureToolbarView.present (w, s, key, ToolbarDefaults.for_key (key));
    });
    ((GLib.ActionMap) window).add_action (act);

    foreach (var entry in boxes_by_key.entries) {
        var menu = new GLib.Menu ();
        menu.append (_("Configure Toolbar…"), "win.configure_toolbar('%s')".printf (entry.key));
        ContextMenu.attach_with_hook (entry.value, menu);
    }
}
```

`ToolbarDefaults.for_key (key)` returns the default `string[]` for a key. Define it in `toolbar_layout.vala` next to the defaults (Task 1, Step 2). Use `WeakWindowRef` and `WeakObjectRef` as in `src/ui/factories/tag_stash_actions.vala`.

Pass the attached menu model's lifetime: `ContextMenu.attach_with_hook` keeps a weak reference to the menu, so keep the `GLib.Menu` alive by storing it on the box (`box.set_data ("nogit-toolbar-menu", menu)`) or in a list owned by the window.

- [ ] **Step 3: Call it**

In `main_window_view.vala`, after the `install_refresh_action (repo_actions, session);` call (around line 490), call `ToolbarActions.install` for the classic window, or for each standard mode box, with the toolbar key and the box list. Add `src/ui/factories/toolbar_actions.vala` to `src/ui/meson.build`.

- [ ] **Step 4: Checkpoint:** build passes. Right-click on each toolbar in `--demo` mode (Task 12) shows the menu.

---

### Task 9: Dialog UI and view

**Files:**
- Create: `ui/dialogs_configure_toolbar.ui`
- Create: `src/ui/views/dialogs/configure_toolbar_view.vala`
- Modify: `resources/nogit.gresource.xml`
- Modify: `src/ui/meson.build`

**Size:** L

- [ ] **Step 1: Dialog XML**

Follow the structure of `dialog_input` in `ui/dialogs_workflow.ui`: a top-level `GtkWindow` (modal, `default-width` about 560), a title and banner label, a horizontal box with three columns:
- Left: `GtkScrolledWindow` containing `GtkListView` with id `cfg_tb_available_list`.
- Middle: `GtkBox` (vertical) with buttons `cfg_tb_add_btn` ("Add >>") and `cfg_tb_remove_btn` ("<< Remove"), and under them `cfg_tb_up_btn` and `cfg_tb_down_btn` (use `go-up-symbolic` / `go-down-symbolic` icon names if they exist, otherwise text "Up" / "Down"; check `icons/` first).
- Right: `GtkScrolledWindow` containing `GtkListView` with id `cfg_tb_selected_list`.
- Bottom row: `GtkCheckButton` `cfg_tb_show_text_check` ("Show text below icon"), a `GtkButton` `cfg_tb_reset_btn` ("Restore Defaults"), `cfg_tb_cancel_btn` and `cfg_tb_ok_btn` (`suggested-action` style).

Add `ui/dialogs_configure_toolbar.ui` to `resources/nogit.gresource.xml`.

- [ ] **Step 2: View class**

```vala
public class ConfigureToolbarView : View {
    private ConfigureToolbarViewModel vm;
    private NoGit.Services.SettingsService settings;

    public static void present (Gtk.Window parent, NoGit.Services.SettingsService settings,
                                string toolbar_key, string[] defaults) { ... }

    protected override void configure () { ... }
}
```

Read `src/ui/views/view.vala` and an existing dialog such as `src/ui/views/dialogs/input_dialog_view.vala` first, and follow how they set up `builder` and `window`. Use `ViewHelpers.wire_close_button` for Cancel and OK.

- [ ] **Step 3: List factories**

Each list uses a `Gtk.SignalListItemFactory` with `setup` (a horizontal `Gtk.Box` with `Gtk.Image` and `Gtk.Label`) and `bind` (set the icon, and the label text).
- Catalog rows: the translated label (`_(row.label)`) and the icon.
- Spacer rows: the literal text `|` or `<->` as the label, and a "separator" or "spacer" hint as the tooltip. Do not translate `|` or `<->`.

Translate catalog labels only here (`_()` in the view), never in the viewmodel.

- [ ] **Step 4: Drag and drop**

Payloads are strings:
- Available row: `"avail:" + id`.
- Selected row: `"sel:" + index`.

Selected list:
- `Gtk.DragSource` on each row, `actions = MOVE`, prepare returns the `"sel:<index>"` payload.
- `Gtk.DropTarget` for `typeof (string)` on the list. On drop, compute the insertion index from `y` and the row allocation. If the payload starts with `avail:`, call `vm.add_from_available`. If it starts with `sel:`, call `vm.move_selected (from, to)`.

Available list:
- `Gtk.DragSource` on each row, prepare returns `"avail:<id>"`.

Follow the drop-target pattern in `src/ui/factories/panel_rows.vala` (around line 696). Do not add cross-window drag. A drag started in one toolbar's dialog cannot drop into another, because each dialog has its own view-model.

- [ ] **Step 5: Buttons and OK**

- `cfg_tb_add_btn`: adds the selected Available row (or the first one if none is selected).
- `cfg_tb_remove_btn`: removes the selected Selected row.
- `cfg_tb_up_btn` / `cfg_tb_down_btn`: `vm.move_selected`.
- `cfg_tb_reset_btn`: `vm.reset_to_default ()`.
- `cfg_tb_ok_btn`: `settings.set_toolbar_layout (toolbar_key, vm.layout ())`, `settings.toolbar_show_text = vm.show_text`, then close.
- `cfg_tb_cancel_btn`: close without writing.
- Disable Add when no Available row is selected; disable Remove, Up and Down when no Selected row is selected.

- [ ] **Step 6: Register and build**

Add `views/dialogs/configure_toolbar_view.vala` to `src/ui/meson.build`. Build with `meson compile -C build-ci`.

- [ ] **Step 7: Gallery and registry**

If `test_registry_covers_all_screens` (`tests/test_windows_main.vala` around line 659) requires every `.ui` dialog to have a screen-registry entry, add `configure_toolbar` to the screen registry (see `src/app/` for the registry). Confirm the exact requirement by reading that test before editing.

- [ ] **Step 8: Checkpoint:** build passes. Run `meson test -C build-ci windows_main --print-errorlogs`.

---

### Task 10: Window-level behavior tests

**Files:** Modify `tests/test_windows_main.vala`; `tests/test_accessibility.vala`

**Size:** M

- [ ] **Step 0: Defaults equal the current toolbars**

For each of the three toolbars, open the window with no saved layout and read the children of the toolbar box in order. The sequence must equal the current toolbar, item for item, as listed in the spec's Default Layouts section (for example, the classic toolbar ends with `merge`, `rebase`, a flexible spacer, and `discover`). Check the kind of each child too: separator, flexible spacer, menu button or button. This test is the guard for the requirement that defaults keep the current layout.

- [ ] **Step 1: Toolbar contents**

Add a test that opens the classic window (`--demo` fixture, as other tests do) with a saved layout of `pull, sep:x, stage` and checks that `chrome_toolbar_box` has these children in order: the Pull button, a `GtkSeparator`, and the Stage button.

- [ ] **Step 2: Missing actions**

Use a layout that contains `stage`, open a window with no working tree (Log window or bare mode). Check that the Stage button is still in the toolbar box and is insensitive, as `configure_bare_mode` and `install_disabled_index_actions` already make it. Check that the saved layout still contains `stage`, so the item returns when the window type changes.

- [ ] **Step 3: Spacer**

With `gap:x` in the layout, check that the spacer is a `GtkBox` with `hexpand == true`.

- [ ] **Step 4: Show-text**

Set `toolbar_show_text = false`, rebuild, and check each button's label is not visible and its tooltip equals the catalog label.

- [ ] **Step 5: Separate layouts**

Set a different layout for `standard-history` and `standard-local-files`, open the standard window, and check each mode's toolbar box has its own order.

- [ ] **Step 6: Action and menu**

Check `win.configure_toolbar` exists on each window that has a toolbar, and that its menu model has one item with the label "Configure Toolbar…".

- [ ] **Step 7: Accessibility**

In `tests/test_accessibility.vala`, check every icon-only button created by `ToolbarBuilder` has a tooltip, and that `ShortcutRegistry.find_conflicts ()` remains empty (the new action has no accelerator).

- [ ] **Step 8: Checkpoint:** `meson test -C build-ci windows_main accessibility --print-errorlogs`.

---

### Task 11: Visual baselines

**Files:** `tests/baseline/configure_toolbar.png` (new, dialog only), `tests/test_visual_baseline.vala` (only if a new screen id is added)

**Size:** S

Because the defaults equal the current toolbars, the existing toolbar baselines must not change. A change in any existing baseline means the defaults or the rendering are wrong, so fix the code and do not regenerate the baseline.

- [ ] **Step 1: Confirm no change**

Run the visual suite without the update flag. `log_window.png`, `working_tree_window.png`, `standard_history.png`, `standard_local_files.png` and `scoped_git_log.png` must pass unchanged.

- [ ] **Step 2: Add the dialog baseline**

If the dialog has a screen id in the registry (see Task 9, Step 7), render it and save `tests/baseline/configure_toolbar.png`. `NOGIT_UPDATE_BASELINE=1` rewrites every baseline the suite renders, not just the new one, so after the run restore any existing PNG that changed (`git checkout -- tests/baseline/<file>.png`). Review the new PNG by eye before keeping it.

```bash
./ci.sh --keep   # must pass, with no baseline changes except configure_toolbar.png
```

---

### Task 12: Documentation and final verification

**Files:** `docs/architecture.md`, `docs/superpowers/specs/2026-12-15-configure-toolbar-design.md`

**Size:** S

- [ ] **Step 1:** Add a short paragraph to `docs/architecture.md` under the `src/ui/` and `src/viewmodels/` bullets, describing `ToolbarLayout` / `ToolbarCatalog` (viewmodels) and `ToolbarBuilder` (ui).
- [ ] **Step 2:** The spec already has the catalog with `discover` and `start`, and defaults equal to the current toolbars (D1).
- [ ] **Step 3: Full suite:**

```bash
./ci.sh --keep
```

All suites must pass with fatal warnings. If a visual suite fails only because of fonts on this machine, run `./ci.sh --keep --no-visual` and report that the visual suite was skipped.

- [ ] **Step 4: Manual check:**

```bash
meson devenv -C build-ci nogit --demo
```

Check each item:
- Right-click on the classic top toolbar: "Configure Toolbar…" appears. Open it.
- Drag an item from Available into Selected, and drag one within Selected. Add `|` and `<->`. Click OK. The toolbar updates without a restart.
- Reopen, press Cancel after a change. The toolbar is unchanged.
- Turn off "Show text below icon". Labels hide and tooltips remain.
- Restore Defaults returns the original layout.
- Repeat for the standard window's History and Local Files toolbars. Each keeps its own layout.
- Restart the app. The layouts are kept.

---

## Deferred (not in this plan)

- **Single action table.** One table with name, label, icon, shortcut and menu, feeding the menus, the shortcut registry and the toolbar catalog. This removes the remaining repetition, but it changes how menus are built, so it is a separate plan. Start it after the toolbar work ships.
- **Generated operation wrappers.** Each of the 53 `RepoOp` classes has a hand-written wrapper on `RepositoryOperations`. Vala has no code generation here, so this stays as it is.

## Summary of Files Touched

- **Created (11):** `src/ui/factories/action_registry.vala`, `src/ui/factories/action_context.vala`, `tests/test_action_consistency.vala`, `src/viewmodels/toolbar/toolbar_layout.vala`, `src/viewmodels/dialogs/configure_toolbar_vm.vala`, `src/ui/main/toolbar_builder.vala`, `src/ui/factories/toolbar_actions.vala`, `src/ui/views/dialogs/configure_toolbar_view.vala`, `ui/dialogs_configure_toolbar.ui`, `tests/test_toolbar_layout.vala`, `tests/test_vm_toolbar.vala`
- **Modified:** the eight `src/ui/factories/*_actions.vala` files, `src/ui/views/tools/scoped_log_view.vala`, `data/dev.nogit.NoGit.gschema.xml`, `src/services/settings/settings_service.vala`, `src/ui/main/main_window_view.vala`, `ui/main_chrome_classic.ui`, `ui/main_chrome_standard.ui`, `resources/nogit.gresource.xml`, `src/viewmodels/meson.build`, `src/ui/meson.build`, `tests/meson.build`, `tests/test_settings.vala`, `tests/test_theme_and_icons.vala`, `tests/test_windows_main.vala`, `tests/test_accessibility.vala`, `docs/architecture.md`, `tests/baseline/configure_toolbar.png` (new)
- **Not modified:** `ui/menus/toolbar_menus.ui` (the context menu is built in code; see Task 8)

## Risks and Mitigations

| Risk | Mitigation |
|---|---|
| Re-parenting a widget that is still in use (for example a MenuButton with an open popover) | Rebuild only on the settings `changed` signal, never during a popover; test in Task 10 |
| A missing id in the `.ui` files silently drops a button from the layout | `test_all_ui_ids_and_types_present` lists every new id (Task 5); the builder logs a warning for each missing mapping |
| Closure reference cycles (`docs/architecture.md` §3) | Use `WeakObjectRef` and static helpers in the builder and the action, as `tag_stash_actions.vala` does |
| The default layout differs from the current toolbars | Task 10 Step 0 compares the child order and kinds with the current toolbars; Task 11 requires the existing baselines to pass unchanged |
| Drag and drop is hard to test headlessly | Keep all list logic in the viewmodel (Task 4); the view only translates drag positions to indexes |
| Actions missing in some windows | Items stay in the layout and are hidden or insensitive, matching `ui/main_menu.ui` (`hidden-when: action-missing`) |
