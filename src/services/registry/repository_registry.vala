namespace NoGit.Services {
    using NoGit.Core;

    /**
     * Persists the user's known repositories and groups to `$NOGIT_CONFIG_DIR/repositories.json`
     * (default `$XDG_CONFIG_HOME/nogit/repositories.json`), deduplicating by canonical path
     * and preserving unknown JSON fields.
     */
    public class RepositoryRegistry : GLib.Object {
        public const int SCHEMA_VERSION = 1;
        public const uint DEFAULT_SAVE_DEBOUNCE_MS = 500;

        public string file_path { get; construct; }
        public uint save_debounce_ms { get; construct; }
        public GLib.ListStore entries { get; private set; }
        public GLib.ListStore groups { get; private set; }
        public string? last_backup_path { get; private set; default = null; }
        /** In-memory registry (demo mode, tests): nothing is loaded from or saved to disk. */
        public bool in_memory { get; construct; default = false; }

        private Debouncer save_debouncer;
        private Json.Object? unknown_root_fields = null;
        private bool dirty = false;

        public RepositoryRegistry (string? config_dir = null,
                                   uint save_debounce_ms = DEFAULT_SAVE_DEBOUNCE_MS,
                                   bool in_memory = false) {
            string dir = resolve_config_dir (config_dir);
            Object (
                file_path: GLib.Path.build_filename (dir, "repositories.json"),
                save_debounce_ms: save_debounce_ms,
                in_memory: in_memory
            );
        }

        construct {
            entries = new GLib.ListStore (typeof (RepositoryEntry));
            groups = new GLib.ListStore (typeof (RepositoryGroup));
            save_debouncer = new Debouncer (save_debounce_ms);
            save_debouncer.triggered.connect (() => {
                save_now ();
            });
            if (!in_memory) {
                load ();
            }
        }

        public static string resolve_config_dir (string? override_dir = null) {
            if (override_dir != null && override_dir != "") {
                return override_dir;
            }
            string? env_dir = GLib.Environment.get_variable ("NOGIT_CONFIG_DIR");
            if (env_dir != null && env_dir != "") {
                return env_dir;
            }
            return GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "nogit");
        }

        /**
         * Adds {@link path} (deduplicated by canonical path) and returns the resulting entry.
         */
        public RepositoryEntry add (string path, string? name = null, string? group_id = null) {
            string canon = PathUtil.canonical_path (path);
            uint n = entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var existing = (RepositoryEntry) entries.get_item (i);
                if (PathUtil.canonical_path (existing.path) == canon) {
                    bool updated = false;
                    if (name != null && name != "" && existing.name != name) {
                        existing.name = name;
                        updated = true;
                    }
                    if (group_id != null && existing.group_id != group_id) {
                        existing.group_id = group_id;
                        updated = true;
                    }
                    if (updated) {
                        schedule_save ();
                    }
                    return existing;
                }
            }

            var entry = new RepositoryEntry (GLib.Uuid.string_random (), canon, name, group_id);
            entries.append (entry);
            schedule_save ();
            return entry;
        }

        /**
         * Adds the submodule at {@link path} as a repository of its own (see
         * {@link RepositoryEntry.explicit_submodule}) and returns its entry.
         */
        public RepositoryEntry add_submodule (string path) {
            var entry = add (path);
            if (!entry.explicit_submodule) {
                entry.explicit_submodule = true;
                schedule_save ();
            }
            return entry;
        }

        /**
         * The main worktree's folder when {@link path} is a linked worktree, read from disk: its
         * `.git` file points into `<common>/worktrees/<id>`, whose `commondir` names the common
         * dir. Null for anything else (a main worktree, a submodule, a missing folder).
         */
        public static string? linked_worktree_main_root (string path) {
            string dot_git = GLib.Path.build_filename (path, ".git");
            if (!GLib.FileUtils.test (dot_git, GLib.FileTest.IS_REGULAR)) {
                return null;
            }
            string? gitdir = null;
            try {
                string contents;
                GLib.FileUtils.get_contents (dot_git, out contents);
                foreach (var line in contents.split ("\n")) {
                    string t = line.strip ();
                    if (t.has_prefix ("gitdir:")) {
                        gitdir = t.substring ("gitdir:".length).strip ();
                        break;
                    }
                }
                if (gitdir == null || gitdir == "") {
                    return null;
                }
                if (!GLib.Path.is_absolute (gitdir)) {
                    gitdir = GLib.Path.build_filename (path, gitdir);
                }
                string commondir_file = GLib.Path.build_filename (gitdir, "commondir");
                if (!GLib.FileUtils.test (commondir_file, GLib.FileTest.IS_REGULAR)) {
                    return null; // a submodule's .git file: no commondir
                }
                string common;
                GLib.FileUtils.get_contents (commondir_file, out common);
                common = common.strip ();
                if (!GLib.Path.is_absolute (common)) {
                    common = GLib.Path.build_filename (gitdir, common);
                }
                var common_file = GLib.File.new_for_path (common);
                if (common_file.get_basename () == ".git") {
                    var parent = common_file.get_parent ();
                    return parent != null ? PathUtil.canonical_path (parent.get_path ()) : null;
                }
                return PathUtil.canonical_path (common);
            } catch (GLib.FileError e) {
                return null;
            }
        }

        /**
         * Lists the repository of a linked worktree instead of the worktree: the panel shows
         * linked worktrees under their repository. An entry for {@link linked_path} itself (from
         * older builds) is dropped when {@link main_root} is listed already, and otherwise becomes
         * the entry for {@link main_root}, keeping its group. Returns the entry for main_root.
         */
        public RepositoryEntry fold_linked_worktree (string linked_path, string main_root) {
            var main_entry = find_by_path (main_root);
            var stray = find_by_path (linked_path);
            if (stray != null && stray != main_entry) {
                if (main_entry == null) {
                    string canon = PathUtil.canonical_path (main_root);
                    bool default_name = stray.name == GLib.Path.get_basename (stray.path);
                    stray.path = canon;
                    if (default_name) {
                        stray.name = GLib.Path.get_basename (canon);
                    }
                    stray.last_branch = null;
                    schedule_save ();
                    // Replace the item so list views see the new path.
                    uint pos;
                    if (entries.find (stray, out pos)) {
                        entries.splice (pos, 1, { stray });
                    }
                    return stray;
                }
                remove (stray.id);
            }
            return main_entry ?? add (main_root);
        }

        /* Folds entries that point into linked worktrees (see fold_linked_worktree). */
        private void fold_linked_worktree_entries () {
            var strays = new Gee.ArrayList<RepositoryEntry> ();
            var roots = new Gee.ArrayList<string> ();
            for (uint i = 0; i < entries.get_n_items (); i++) {
                var e = (RepositoryEntry) entries.get_item (i);
                string? main_root = linked_worktree_main_root (e.path);
                if (main_root != null) {
                    strays.add (e);
                    roots.add (main_root);
                }
            }
            for (int i = 0; i < strays.size; i++) {
                fold_linked_worktree (strays[i].path, roots[i]);
            }
        }

        /**
         * Removes an entry matching either {@link id_or_path} as ID or canonical path.
         */
        public bool remove (string id_or_path) {
            string canon = PathUtil.canonical_path (id_or_path);
            uint n = entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var entry = (RepositoryEntry) entries.get_item (i);
                if (entry.id == id_or_path || entry.path == id_or_path ||
                    PathUtil.canonical_path (entry.path) == canon) {
                    entries.remove (i);
                    schedule_save ();
                    return true;
                }
            }
            return false;
        }

        public RepositoryEntry? find_by_path (string path) {
            string canon = PathUtil.canonical_path (path);
            uint n = entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var entry = (RepositoryEntry) entries.get_item (i);
                if (PathUtil.canonical_path (entry.path) == canon) {
                    return entry;
                }
            }
            return null;
        }

        public void touch_opened (RepositoryEntry entry, string? branch = null) {
            entry.last_opened = new GLib.DateTime.now_utc ();
            if (branch != null) {
                entry.last_branch = branch;
            }
            entry.missing = false;
            schedule_save ();
        }

        public void set_favorite (RepositoryEntry entry, bool favorite) {
            if (entry.favorite != favorite) {
                entry.favorite = favorite;
                schedule_save ();
            }
        }

        public RepositoryGroup? find_group (string group_id) {
            uint n = groups.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var g = (RepositoryGroup) groups.get_item (i);
                if (g.id == group_id) {
                    return g;
                }
            }
            return null;
        }

        public Gee.List<RepositoryEntry> recent (uint limit = 10) {
            var all = new Gee.ArrayList<RepositoryEntry> ();
            uint n = entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                all.add ((RepositoryEntry) entries.get_item (i));
            }
            all.sort ((a, b) => {
                if (a.last_opened == null && b.last_opened == null) return 0;
                if (a.last_opened == null) return 1;
                if (b.last_opened == null) return -1;
                return b.last_opened.compare (a.last_opened);
            });
            if (all.size > (int) limit) {
                var trimmed = new Gee.ArrayList<RepositoryEntry> ();
                for (int i = 0; i < (int) limit; i++) {
                    trimmed.add (all.get (i));
                }
                return trimmed;
            }
            return all;
        }

        public RepositoryGroup create_group (string name, string? id = null, string? parent_id = null) {
            string gid = (id != null && id != "") ? id : GLib.Uuid.string_random ();
            string? pid = (parent_id != null && parent_id != "" && find_group (parent_id) != null) ? parent_id : null;
            var group = new RepositoryGroup (gid, name, true, pid);
            groups.append (group);
            schedule_save ();
            return group;
        }

        public bool rename_group (string group_id, string new_name) {
            var g = find_group (group_id);
            string trimmed = new_name.strip ();
            if (g == null || trimmed == "" || g.name == trimmed) {
                return false;
            }
            g.name = trimmed;
            groups.items_changed (0, 0, 0);
            schedule_save ();
            return true;
        }

        public bool remove_group (string group_id) {
            uint n = groups.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var g = (RepositoryGroup) groups.get_item (i);
                if (g.id == group_id) {
                    string? next_parent = g.parent_id;
                    for (uint k = 0; k < n; k++) {
                        var child_g = (RepositoryGroup) groups.get_item (k);
                        if (child_g.parent_id == group_id) {
                            child_g.parent_id = next_parent;
                        }
                    }
                    groups.remove (i);
                    uint m = entries.get_n_items ();
                    for (uint j = 0; j < m; j++) {
                        var e = (RepositoryEntry) entries.get_item (j);
                        if (e.group_id == group_id) {
                            e.group_id = next_parent;
                        }
                    }
                    schedule_save ();
                    return true;
                }
            }
            return false;
        }

        private static string? normalize_group_id (string? group_id) {
            return (group_id != null && group_id != "") ? group_id : null;
        }

        /**
         * Returns `true` if `candidate_id` equals `ancestor_id` or has `ancestor_id` as an ancestor.
         */
        public bool is_self_or_descendant_group (string ancestor_id, string candidate_id) {
            var visited = new Gee.HashSet<string> ();
            string? cur = candidate_id;
            while (cur != null && cur != "" && visited.add (cur)) {
                if (cur == ancestor_id) {
                    return true;
                }
                var g = find_group (cur);
                cur = g != null ? g.parent_id : null;
            }
            return false;
        }

        /**
         * Moves a repository to `target_group_id` (or Top Level when `null` / empty).
         * Registers an unregistered repository when moving into a group.
         */
        public bool move_repository (string path, string? target_group_id, string? name = null) {
            string? target = normalize_group_id (target_group_id);
            if (target != null && find_group (target) == null) {
                return false;
            }
            var entry = find_by_path (path);
            if (entry == null) {
                if (target == null) {
                    return false;
                }
                add (path, name, target);
                return true;
            }
            if (normalize_group_id (entry.group_id) == target) {
                return false;
            }
            entry.group_id = target;
            entries.items_changed (0, 0, 0);
            schedule_save ();
            return true;
        }

        /**
         * Reparents `group_id` under `target_parent_id` (or Top Level when `null` / empty),
         * rejecting nonexistent targets and self/descendant cycles.
         */
        public bool move_group (string group_id, string? target_parent_id) {
            string? target = normalize_group_id (target_parent_id);
            var g = find_group (group_id);
            if (g == null || normalize_group_id (g.parent_id) == target) {
                return false;
            }
            if (target != null) {
                if (find_group (target) == null || is_self_or_descendant_group (group_id, target)) {
                    return false;
                }
            }
            g.parent_id = target;
            groups.items_changed (0, 0, 0);
            schedule_save ();
            return true;
        }

        /**
         * Updates {@link RepositoryEntry.missing} for all stored repositories using a worker thread.
         */
        public async void check_missing_async (GLib.Cancellable? cancellable = null) {
            var paths = new Gee.ArrayList<string> ();
            uint n = entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                paths.add (((RepositoryEntry) entries.get_item (i)).path);
            }
            if (paths.size == 0) {
                return;
            }

            try {
                var status_map = yield AsyncUtil.run_in_thread<Gee.HashMap<string, bool>> (() => {
                    var res = new Gee.HashMap<string, bool> ();
                    foreach (var p in paths) {
                        bool exists = GLib.FileUtils.test (p, GLib.FileTest.EXISTS);
                        res.set (p, !exists);
                    }
                    return res;
                }, cancellable);

                uint m = entries.get_n_items ();
                for (uint i = 0; i < m; i++) {
                    var e = (RepositoryEntry) entries.get_item (i);
                    if (status_map.has_key (e.path)) {
                        bool is_missing = status_map.get (e.path);
                        if (e.missing != is_missing) {
                            e.missing = is_missing;
                        }
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("check_missing_async aborted: %s", e.message);
            }
        }

        public void flush_save () {
            if (save_debouncer.is_pending || dirty) {
                save_debouncer.cancel ();
                save_now ();
            }
        }

        private void schedule_save () {
            if (in_memory) {
                return;
            }
            dirty = true;
            save_debouncer.trigger ();
        }

        private void load () {
            string? backup = null;
            Json.Node? root = JsonStore.load_or_backup (file_path, out backup);
            last_backup_path = backup;
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                if (root != null) {
                    GLib.message ("Unexpected root JSON type in '%s'; starting with empty registry", file_path);
                }
                return;
            }

            var obj = root.get_object ();
            var extras = new Json.Object ();
            obj.foreach_member ((o, k, node) => {
                if (k != "version" && k != "repositories" && k != "groups") {
                    extras.set_member (k, node.copy ());
                }
            });
            if (extras.get_size () > 0) {
                unknown_root_fields = extras;
            }

            if (obj.has_member ("groups") && obj.get_member ("groups").get_node_type () == Json.NodeType.ARRAY) {
                var arr = obj.get_array_member ("groups");
                arr.foreach_element ((a, idx, node) => {
                    if (node.get_node_type () == Json.NodeType.OBJECT) {
                        var grp = RepositoryGroup.from_json_object (node.get_object ());
                        if (grp != null) {
                            groups.append (grp);
                        }
                    }
                });
            }

            if (obj.has_member ("repositories") && obj.get_member ("repositories").get_node_type () == Json.NodeType.ARRAY) {
                var seen = new Gee.HashSet<string> ();
                var arr = obj.get_array_member ("repositories");
                arr.foreach_element ((a, idx, node) => {
                    if (node.get_node_type () == Json.NodeType.OBJECT) {
                        var entry = RepositoryEntry.from_json_object (node.get_object ());
                        if (entry != null) {
                            string canon = PathUtil.canonical_path (entry.path);
                            if (!seen.contains (canon)) {
                                seen.add (canon);
                                entries.append (entry);
                            }
                        }
                    }
                });
            }
            fold_linked_worktree_entries ();
        }

        private void save_now () {
            dirty = false;
            var obj = new Json.Object ();
            if (unknown_root_fields != null) {
                unknown_root_fields.foreach_member ((o, k, node) => {
                    obj.set_member (k, node.copy ());
                });
            }
            obj.set_int_member ("version", SCHEMA_VERSION);

            var grp_arr = new Json.Array ();
            uint ng = groups.get_n_items ();
            for (uint i = 0; i < ng; i++) {
                grp_arr.add_element (((RepositoryGroup) groups.get_item (i)).to_json_node ());
            }
            obj.set_array_member ("groups", grp_arr);

            var rep_arr = new Json.Array ();
            uint ne = entries.get_n_items ();
            for (uint i = 0; i < ne; i++) {
                rep_arr.add_element (((RepositoryEntry) entries.get_item (i)).to_json_node ());
            }
            obj.set_array_member ("repositories", rep_arr);

            var root = new Json.Node (Json.NodeType.OBJECT);
            root.take_object (obj);

            try {
                JsonStore.save_atomic (file_path, root);
            } catch (GLib.Error e) {
                GLib.message ("Failed to save repository registry '%s': %s", file_path, e.message);
            }
        }
    }
}
