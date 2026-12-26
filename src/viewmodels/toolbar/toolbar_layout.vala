using Gee;

namespace NoGit.ViewModels {

    public enum ToolbarItemKind {
        BUTTON,
        MENU,
        /** A button running `action`, with a ▾ arrow beside it that opens `menu_id`. */
        SPLIT,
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

        public ToolbarCatalogItem (
            string id,
            string label,
            string icon_name,
            ToolbarItemKind kind,
            string? action,
            string? menu_id
        ) {
            Object (
                id: id,
                label: label,
                icon_name: icon_name,
                kind: kind,
                action: action,
                menu_id: menu_id
            );
        }
    }

    public class ToolbarCatalog : GLib.Object {
        private static Gee.ArrayList<ToolbarCatalogItem>? _items = null;
        private static Gee.HashMap<string, ToolbarCatalogItem>? _by_id = null;

        private static void ensure_loaded () {
            if (_items != null) {
                return;
            }
            _items = new Gee.ArrayList<ToolbarCatalogItem> ();
            _by_id = new Gee.HashMap<string, ToolbarCatalogItem> ();

            ToolbarCatalogItem[] defs = {
                new ToolbarCatalogItem ("pull", N_ ("Pull"), "sg-pull-symbolic", ToolbarItemKind.SPLIT, "repo.pull", "pull_menu"),
                new ToolbarCatalogItem ("fetch", N_ ("Fetch"), "sg-fetch-symbolic", ToolbarItemKind.BUTTON, "repo.fetch", null),
                new ToolbarCatalogItem ("sync", N_ ("Sync"), "sg-sync-symbolic", ToolbarItemKind.SPLIT, "repo.sync", "sync_menu"),
                new ToolbarCatalogItem ("push", N_ ("Push"), "sg-push-symbolic", ToolbarItemKind.SPLIT, "repo.push_confirm", "push_menu"),
                new ToolbarCatalogItem ("commit", N_ ("Commit"), "sg-commit-dialog-symbolic", ToolbarItemKind.BUTTON, "repo.commit", null),
                new ToolbarCatalogItem ("branch", N_ ("Add Branch"), "sg-branch-symbolic", ToolbarItemKind.BUTTON, "repo.add_branch", null),
                new ToolbarCatalogItem ("tag", N_ ("Add Tag"), "sg-tag-symbolic", ToolbarItemKind.BUTTON, "repo.add_tag", null),
                new ToolbarCatalogItem ("merge", N_ ("Merge"), "sg-merge-symbolic", ToolbarItemKind.BUTTON, "repo.merge", null),
                new ToolbarCatalogItem ("rebase", N_ ("Rebase"), "sg-rebase-symbolic", ToolbarItemKind.BUTTON, "repo.rebase", null),
                new ToolbarCatalogItem ("cherry_pick", N_ ("Cherry-Pick"), "sg-cherry-pick-symbolic", ToolbarItemKind.BUTTON, "repo.cherry_pick", null),
                new ToolbarCatalogItem ("revert", N_ ("Revert"), "sg-revert-symbolic", ToolbarItemKind.BUTTON, "repo.revert", null),
                new ToolbarCatalogItem ("stash", N_ ("Save Stash"), "sg-stash-symbolic", ToolbarItemKind.SPLIT, "repo.save_stash", "stash_menu"),
                new ToolbarCatalogItem ("apply", N_ ("Apply"), "sg-apply-symbolic", ToolbarItemKind.SPLIT, "repo.apply_stash", "apply_menu"),
                new ToolbarCatalogItem ("stage", N_ ("Stage"), "sg-stage-symbolic", ToolbarItemKind.BUTTON, "repo.stage", null),
                new ToolbarCatalogItem ("unstage", N_ ("Unstage"), "sg-unstage-symbolic", ToolbarItemKind.BUTTON, "repo.unstage", null),
                new ToolbarCatalogItem ("discard", N_ ("Discard"), "sg-discard-symbolic", ToolbarItemKind.BUTTON, "repo.discard", null),
                new ToolbarCatalogItem ("delete", N_ ("Delete"), "sg-delete-symbolic", ToolbarItemKind.BUTTON, "repo.delete_files", null),
                new ToolbarCatalogItem ("index_editor", N_ ("Index Editor"), "sg-index-editor-symbolic", ToolbarItemKind.BUTTON, "repo.index_editor", null),
                new ToolbarCatalogItem ("blame", N_ ("Blame"), "sg-blame-symbolic", ToolbarItemKind.BUTTON, "repo.blame", null),
                new ToolbarCatalogItem ("investigate", N_ ("Investigate"), "sg-investigate-symbolic", ToolbarItemKind.BUTTON, "repo.investigate", null),
                new ToolbarCatalogItem ("git_flow", N_ ("Git-Flow"), "sg-git-flow-symbolic", ToolbarItemKind.MENU, null, "gitflow_menu"),
                new ToolbarCatalogItem ("submodules", N_ ("Submodules"), "sg-submodule-symbolic", ToolbarItemKind.BUTTON, "repo.manage_submodules", null),
                new ToolbarCatalogItem ("log", N_ ("Log"), "sg-history-symbolic", ToolbarItemKind.SPLIT, "app.open_log", "wt_log_menu"),
                new ToolbarCatalogItem ("history", N_ ("History"), "sg-history-symbolic", ToolbarItemKind.BUTTON, "win.mode_history", null),
                new ToolbarCatalogItem ("local_files", N_ ("Local Files"), "sg-local-files-symbolic", ToolbarItemKind.BUTTON, "win.mode_local_files", null),
                new ToolbarCatalogItem ("agents", N_ ("Agents"), "sg-agents-symbolic", ToolbarItemKind.BUTTON, "win.mode_agents", null),
                new ToolbarCatalogItem ("start", N_ ("Start"), "sg-ai-sparkle-symbolic", ToolbarItemKind.BUTTON, null, null),
                new ToolbarCatalogItem ("discover", N_ ("Discover"), "sg-discover-symbolic", ToolbarItemKind.BUTTON, null, null)
            };

            foreach (var item in defs) {
                _items.add (item);
                _by_id.set (item.id, item);
            }
        }

        public static Gee.List<ToolbarCatalogItem> all () {
            ensure_loaded ();
            return _items;
        }

        public static ToolbarCatalogItem? find (string id) {
            ensure_loaded ();
            return _by_id.get (id);
        }
    }

    public class ToolbarDefaults : GLib.Object {
        public const string[] CLASSIC = {
            "pull", "sync", "push", "sep:default-1",
            "stage", "index_editor", "unstage", "discard", "sep:default-2",
            "stash", "apply", "sep:default-3",
            "log", "blame", "investigate", "git_flow", "sep:default-4",
            "merge", "rebase", "gap:default-1", "discover"
        };

        public const string[] STANDARD_HISTORY = {
            "pull", "push", "sep:default-1",
            "branch", "tag", "sep:default-2",
            "merge", "rebase", "cherry_pick", "revert", "gap:default-1", "discover"
        };

        public const string[] STANDARD_LOCAL_FILES = {
            "pull", "push", "start", "sep:default-1",
            "stage", "index_editor", "unstage", "discard", "delete", "stash",
            "gap:default-1", "discover"
        };

        public static string[] for_key (string toolbar_key) {
            switch (toolbar_key) {
                case "classic":
                    return CLASSIC;
                case "standard-history":
                    return STANDARD_HISTORY;
                case "standard-local-files":
                    return STANDARD_LOCAL_FILES;
                default:
                    return CLASSIC;
            }
        }
    }

    public class ToolbarLayout : GLib.Object {
        public const string SEPARATOR_PREFIX = "sep:";
        public const string SPACER_PREFIX = "gap:";
        public const string EMPTY_SENTINEL = "__empty__";

        public static bool is_spacer_id (string id) {
            return id.has_prefix (SEPARATOR_PREFIX) || id.has_prefix (SPACER_PREFIX);
        }

        public static bool is_separator_id (string id) {
            return id.has_prefix (SEPARATOR_PREFIX);
        }

        public static string new_separator_id () {
            return SEPARATOR_PREFIX + GLib.Uuid.string_random ();
        }

        public static string new_spacer_id () {
            return SPACER_PREFIX + GLib.Uuid.string_random ();
        }

        /**
         * Encodes a user-edited layout for storage in GSettings.
         * An empty custom layout is stored as `{ EMPTY_SENTINEL }` so it is
         * distinguished from an unset (`[]`) setting that falls back to defaults.
         */
        public static string[] encode_saved (string[] layout) {
            if (layout.length == 0) {
                return { EMPTY_SENTINEL };
            }
            return layout;
        }

        /**
         * Returns the normalized layout for `saved`, falling back to `defaults` when `saved`
         * is empty. Drops unknown non-spacer ids (including `EMPTY_SENTINEL`) and duplicate
         * catalog ids (keeping the first). Spacer ids may repeat.
         */
        public static string[] normalize (string[] saved, string[] defaults) {
            if (saved.length == 0) {
                return normalize_items (defaults);
            }
            return normalize_items (saved);
        }

        private static string[] normalize_items (string[] items) {
            var seen = new Gee.HashSet<string> ();
            var out = new Gee.ArrayList<string> ();
            foreach (unowned string id in items) {
                if (is_spacer_id (id)) {
                    out.add (id);
                    continue;
                }
                if (ToolbarCatalog.find (id) == null) {
                    continue;
                }
                if (seen.add (id)) {
                    out.add (id);
                }
            }
            return out.to_array ();
        }

        public static string[] add (string[] layout, string id, int index = -1) {
            var list = new Gee.ArrayList<string> ();
            foreach (unowned string item in layout) {
                list.add (item);
            }
            if (index < 0 || index >= list.size) {
                list.add (id);
            } else {
                list.insert (index, id);
            }
            return list.to_array ();
        }

        public static string[] remove_at (string[] layout, int index) {
            if (index < 0 || index >= layout.length) {
                return layout;
            }
            var list = new Gee.ArrayList<string> ();
            for (int i = 0; i < layout.length; i++) {
                if (i != index) {
                    list.add (layout[i]);
                }
            }
            return list.to_array ();
        }

        public static string[] move (string[] layout, int from, int to) {
            if (from < 0 || from >= layout.length || to < 0 || to >= layout.length || from == to) {
                return layout;
            }
            var list = new Gee.ArrayList<string> ();
            foreach (unowned string item in layout) {
                list.add (item);
            }
            string moved = list.remove_at (from);
            list.insert (to, moved);
            return list.to_array ();
        }

        /**
         * Computes the insertion gap in `[0, count]` for a drop at `y`.
         *
         * `hit_pos` is the model position of the row under the pointer (negative when the drop
         * lands below the last row or on an empty list). `row_top` and `row_height` are that
         * row's bounds in the same coordinates as `y`. Using the hit row's model position keeps
         * the result correct when the list is scrolled and only some rows have widgets.
         */
        public static int insert_index_for_hit (int hit_pos, double row_top, double row_height, double y, int count) {
            if (hit_pos < 0 || count <= 0) {
                return int.max (count, 0);
            }
            int idx = (y < row_top + row_height * 0.5) ? hit_pos : hit_pos + 1;
            return idx.clamp (0, count);
        }

        /**
         * Computes the destination index for `move (from, to)` given an insertion
         * gap `insert_idx` in `[0, count]`. When dragging downward (`from < insert_idx`),
         * removing `from` shifts subsequent items left by one.
         */
        public static int move_target_for_drop (int from, int insert_idx, int count) {
            if (count <= 1) {
                return 0;
            }
            int to = (from < insert_idx) ? (insert_idx - 1) : insert_idx;
            return to.clamp (0, count - 1);
        }
    }
}
