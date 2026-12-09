using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum RepoGroupKind { ALL, FAVORITES, GROUP }

    /** One entry of the groups list: "All Repositories", "Favorites", then registry groups (nested). */
    public class RepoGroupRow : GLib.Object {
        public RepoGroupKind kind { get; construct; }
        public string? group_id { get; construct; }
        public string? parent_id { get; construct; default = null; }
        public int depth { get; construct; default = 0; }
        public string name { get; construct; }
        public uint count { get; set; }
        public Gee.Set<string>? matching_ids { get; set; default = null; }

        public RepoGroupRow (
            RepoGroupKind kind,
            string? group_id,
            string name,
            int depth = 0,
            string? parent_id = null,
            Gee.Set<string>? matching_ids = null
        ) {
            Object (kind: kind, group_id: group_id, name: name, depth: depth, parent_id: parent_id);
            this.matching_ids = matching_ids;
        }

        public bool matches (RepositoryEntry entry) {
            switch (kind) {
                case RepoGroupKind.FAVORITES: return entry.favorite;
                case RepoGroupKind.GROUP:
                    if (matching_ids != null) {
                        return entry.group_id != null && matching_ids.contains (entry.group_id);
                    }
                    return entry.group_id == group_id;
                default: return true;
            }
        }
    }

    /**
     * One repository of the list. Name, path and group come from the registry at once; branch,
     * ahead/behind and the change summary are loaded lazily from the backend.
     */
    public class RepoRow : GLib.Object {
        public RepositoryEntry entry { get; construct; }
        public string group_name { get; construct; }
        public uint position { get; set; }
        public int depth { get; set; default = 0; }
        public string? parent_path { get; set; default = null; }
        public bool is_submodule { get { return depth > 0; } }

        public string name { owned get { return entry.name; } }
        public string path { owned get { return entry.path; } }
        /** Path with the home directory shortened to "~". */
        public string display_path { owned get { return Format.display_path (entry.path); } }
        public bool favorite { get; set; }

        public string branch { get; set; default = ""; }
        public string ahead_behind { get; set; default = ""; }
        public string summary { get; set; default = ""; }
        public bool missing { get; set; default = false; }
        public bool has_error { get; set; default = false; }
        public string error_tooltip { get; set; default = ""; }
        public bool summary_loaded { get; set; default = false; }

        public RepoRow (RepositoryEntry entry, string group_name) {
            Object (entry: entry, group_name: group_name);
        }

        construct {
            favorite = entry.favorite;
            branch = entry.last_branch ?? "";
            missing = entry.missing;
        }
    }

    /**
     * Repository selection screen: groups with counts, filtered repository list, favourites,
     * open / add / remove. Summaries load lazily, at most MAX_PARALLEL_SUMMARIES at a time.
     *
     * Commands ("repo-selection." in the view): open, toggle_favorite, remove.
     */
    public class RepoSelectionViewModel : ViewModel {
        public const int MAX_PARALLEL_SUMMARIES = 4;

        public AppServices services { get; construct; }

        public GLib.ListStore groups { get; private set; }
        /** RepoRow items of the selected group that match `filter_text`. */
        public GLib.ListStore repositories { get; private set; }
        public uint selected_group { get; set; default = 0; }
        public string filter_text { get; set; default = ""; }
        public RepoRow? selected { get; set; }
        public bool can_open { get; private set; default = false; }
        public bool can_clone { get; private set; default = true; }
        public bool can_init { get; private set; default = true; }
        public GLib.Error? environment_error { get; private set; default = null; }

        /** The view opens this repository's main window. */
        public signal void open_requested (string path);
        /** Emitted when opening or adding a folder fails so the view can show actions (R1-R3, R6). */
        public signal void open_failed (string path, GLib.Error error);

        private Gee.HashMap<string, RepoRow> rows_by_id = new Gee.HashMap<string, RepoRow> ();
        private Gee.ArrayList<RepoRow> summary_queue = new Gee.ArrayList<RepoRow> ();
        private int summaries_in_flight = 0;
        private ulong git_path_sig = 0;

        public RepoSelectionViewModel (AppServices services) {
            Object (services: services);
        }

        construct {
            groups = new GLib.ListStore (typeof (RepoGroupRow));
            repositories = new GLib.ListStore (typeof (RepoRow));

            add_command ("open").activate.connect (on_open);
            add_command ("toggle_favorite").activate.connect (on_toggle_favorite);
            add_command ("remove").activate.connect (on_remove);

            services.registry.entries.items_changed.connect (on_registry_changed);
            services.registry.groups.items_changed.connect (on_registry_changed);
            notify["selected-group"].connect (on_filter_changed);
            notify["filter-text"].connect (on_filter_changed);
            notify["selected"].connect (on_selected_changed);
            git_path_sig = services.settings.notify["git-path"].connect (() => {
                check_environment_async.begin ();
            });
            rebuild ();
            check_environment_async.begin ();
        }

        public override void dispose_vm () {
            if (git_path_sig != 0) {
                services.settings.disconnect (git_path_sig);
                git_path_sig = 0;
            }
            services.registry.entries.items_changed.disconnect (on_registry_changed);
            services.registry.groups.items_changed.disconnect (on_registry_changed);
            summary_queue.clear ();
            base.dispose_vm ();
        }

        public async void check_environment_async () {
            try {
                yield services.check_git_supported (lifetime);
                environment_error = null;
                can_init = true;
                can_clone = true;
            } catch (GLib.IOError.CANCELLED e) {
                // disposed
            } catch (GLib.Error e) {
                environment_error = e;
                can_init = false;
                can_clone = false;
            }
        }

        public void open_selected () {
            if (selected != null && !selected.missing) {
                services.registry.touch_opened (selected.entry);
                open_requested (selected.path);
            }
        }

        /**
         * If {@link candidate_path} is a submodule folder inside an existing parent repository
         * (`.git` file pointing into `/modules/`), returns the canonical path of the enclosing
         * parent repository; otherwise returns `null`.
         */
        public static string? find_parent_repo_of_submodule (string candidate_path) {
            string canon = PathUtil.canonical_path (candidate_path);
            string dot_git = GLib.Path.build_filename (canon, ".git");
            if (!GLib.FileUtils.test (dot_git, GLib.FileTest.EXISTS)
                || GLib.FileUtils.test (dot_git, GLib.FileTest.IS_DIR)) {
                return null;
            }
            string? target = null;
            try {
                string contents;
                if (GLib.FileUtils.get_contents (dot_git, out contents)) {
                    foreach (var line in contents.split ("\n")) {
                        string trimmed = line.strip ();
                        if (trimmed.has_prefix ("gitdir:")) {
                            target = trimmed.substring ("gitdir:".length).strip ();
                            break;
                        }
                    }
                }
            } catch (GLib.FileError e) {
                return null;
            }
            if (target == null || (!("/modules/" in target) && !("\\modules\\" in target))) {
                return null;
            }
            GLib.File? cur = GLib.File.new_for_path (canon).get_parent ();
            while (cur != null) {
                string? cp = cur.get_path ();
                if (cp != null && cur.get_child (".git").query_exists ()) {
                    string? deeper = find_parent_repo_of_submodule (cp);
                    return deeper ?? PathUtil.canonical_path (cp);
                }
                cur = cur.get_parent ();
            }
            return null;
        }

        /** Adds a repository chosen in a folder dialog; returns its row (or null with error_message set). */
        public async RepoRow? add_existing (string path) {
            try {
                string? enclosing_parent = find_parent_repo_of_submodule (path);
                string target_path = enclosing_parent ?? path;
                var info = yield services.backend.open (GLib.File.new_for_path (target_path), lifetime);
                var root = info.work_tree ?? info.git_dir;
                var entry = services.registry.add (root.get_path () ?? target_path);
                error_message = null;
                selected_group = 0;
                filter_text = "";
                return rows_by_id.get (entry.id);
            } catch (GLib.Error e) {
                error_message = e.message;
                open_failed (path, e);
                return null;
            }
        }

        /**
         * Walks {@link path} and its parent directories to find an existing `.git` directory/file.
         * Returns the containing folder path, or `null` when none exists.
         */
        public static string? find_enclosing_repo_root (string path) {
            GLib.File? cur = GLib.File.new_for_path (path);
            while (cur != null) {
                if (cur.get_child (".git").query_exists ()) {
                    return cur.get_path ();
                }
                cur = cur.get_parent ();
            }
            return null;
        }

        /** Returns true if {@link a} and {@link b} refer to the same canonical filesystem path. */
        public static bool is_same_path (string a, string b) {
            return PathUtil.canonical_path (a) == PathUtil.canonical_path (b);
        }

        /**
         * Checks whether {@link path} is inside an existing repository (ancestor `.git`, bare repo,
         * or worktree), returning that repository's root path or `null`.
         */
        public async string? check_inside_repository (string path) {
            string? dotgit_root = find_enclosing_repo_root (path);
            if (dotgit_root != null) {
                return dotgit_root;
            }
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                try {
                    var info = yield services.backend.open (GLib.File.new_for_path (path), lifetime);
                    var root = info.work_tree ?? info.git_dir;
                    string? root_path = root.get_path ();
                    if (root_path != null && (root_path == path
                        || path.has_prefix (root_path == "/" ? "/" : root_path + "/"))) {
                        return root_path;
                    }
                } catch (GLib.Error e) {
                    // Not inside a repository
                }
            }
            return null;
        }

        /**
         * Initializes a repository at {@link path}, adds it to the registry, and returns its row.
         * Refuses folders inside an existing repository unless {@link allow_nested} is true.
         */
        public async RepoRow? init_repository (
            string path,
            string? initial_branch = null,
            bool allow_nested = false
        ) throws GLib.Error {
            if (!allow_nested) {
                string? enclosing = yield check_inside_repository (path);
                if (enclosing != null) {
                    var err = new NoGit.Core.GitError.FAILED (
                        "The folder '%s' is already inside repository '%s'.", path, enclosing
                    );
                    error_message = err.message;
                    throw err;
                }
            }
            var info = yield services.operations.init (
                GLib.File.new_for_path (path), initial_branch, lifetime
            );
            var root = info.work_tree ?? info.git_dir;
            string repo_path = root.get_path () ?? path;
            var entry = services.registry.add (repo_path);
            services.registry.touch_opened (entry);
            error_message = null;
            selected_group = 0;
            filter_text = "";
            var row = rows_by_id.get (entry.id);
            if (row != null) {
                selected = row;
            }
            return row;
        }

        public void toggle_favorite (RepoRow row) {
            services.registry.set_favorite (row.entry, !row.entry.favorite);
            row.favorite = row.entry.favorite;
            update_counts ();
            if (current_group ().kind == RepoGroupKind.FAVORITES) {
                apply_filter ();
            }
        }

        public void remove (RepoRow row) {
            services.registry.remove (row.entry.id);
        }

        // ---- building rows -------------------------------------------------------------------

        private void on_registry_changed () {
            rebuild ();
        }

        public RepositoryGroup create_group (string name, string? parent_id = null) {
            string? pid = parent_id;
            if (pid == null) {
                var cg = current_group ();
                if (cg.kind == RepoGroupKind.GROUP && cg.group_id != null) {
                    pid = cg.group_id;
                }
            }
            return services.registry.create_group (name, null, pid);
        }

        public string? selected_group_id () {
            var cg = current_group ();
            return cg.kind == RepoGroupKind.GROUP ? cg.group_id : null;
        }

        private void rebuild () {
            var group_names = new Gee.HashMap<string, string> ();
            var all_groups = new Gee.ArrayList<RepositoryGroup> ();
            for (uint i = 0; i < services.registry.groups.get_n_items (); i++) {
                var g = (RepositoryGroup) services.registry.groups.get_item (i);
                group_names.set (g.id, g.name);
                all_groups.add (g);
            }

            var group_rows = new Gee.ArrayList<GLib.Object> ();
            group_rows.add (new RepoGroupRow (RepoGroupKind.ALL, null, _("All Repositories")));
            group_rows.add (new RepoGroupRow (RepoGroupKind.FAVORITES, null, _("Favorites")));

            var visited_g = new Gee.HashSet<string> ();
            foreach (var g in all_groups) {
                if (g.parent_id == null || !group_names.has_key (g.parent_id)) {
                    append_group_tree_rows (g, 0, all_groups, visited_g, group_rows);
                }
            }
            foreach (var g in all_groups) {
                if (!visited_g.contains (g.id)) {
                    append_group_tree_rows (g, 0, all_groups, visited_g, group_rows);
                }
            }
            uint keep = selected_group < group_rows.size ? selected_group : 0;
            groups.splice (0, groups.get_n_items (), group_rows.to_array ());

            var seen = new Gee.HashSet<string> ();
            for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
                var entry = (RepositoryEntry) services.registry.entries.get_item (i);
                seen.add (entry.id);
                if (!rows_by_id.has_key (entry.id)) {
                    string gname = (entry.group_id != null && group_names.has_key (entry.group_id))
                        ? group_names.get (entry.group_id) : "";
                    var row = new RepoRow (entry, gname);
                    rows_by_id.set (entry.id, row);
                    queue_summary (row);
                }
            }
            var gone = new Gee.ArrayList<string> ();
            foreach (var id in rows_by_id.keys) {
                if (!seen.contains (id)) {
                    gone.add (id);
                }
            }
            foreach (var id in gone) {
                rows_by_id.unset (id);
            }
            update_counts ();
            if (selected_group != keep) {
                selected_group = keep;   // triggers apply_filter
            } else {
                apply_filter ();
            }
        }

        private void append_group_tree_rows (
            RepositoryGroup g,
            int depth,
            Gee.List<RepositoryGroup> all_groups,
            Gee.Set<string> visited,
            Gee.List<GLib.Object> out_rows
        ) {
            if (!visited.add (g.id)) {
                return;
            }
            var desc = services.registry.group_descendants (g.id);
            out_rows.add (new RepoGroupRow (RepoGroupKind.GROUP, g.id, g.name, depth, g.parent_id, desc));
            foreach (var child in all_groups) {
                if (child.parent_id == g.id) {
                    append_group_tree_rows (child, depth + 1, all_groups, visited, out_rows);
                }
            }
        }

        private RepoGroupRow current_group () {
            uint idx = selected_group < groups.get_n_items () ? selected_group : 0;
            return (RepoGroupRow) groups.get_item (idx);
        }

        private void update_counts () {
            for (uint g = 0; g < groups.get_n_items (); g++) {
                var group = (RepoGroupRow) groups.get_item (g);
                uint count = 0;
                for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
                    if (group.matches ((RepositoryEntry) services.registry.entries.get_item (i))) {
                        count++;
                    }
                }
                group.count = count;
            }
        }

        private void on_filter_changed () {
            apply_filter ();
        }

        private void apply_filter () {
            var group = current_group ();
            string needle = filter_text.strip ().casefold ();
            var filtered_rows = new Gee.ArrayList<RepoRow> ();
            var row_by_canon = new Gee.HashMap<string, RepoRow> ();
            for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
                var entry = (RepositoryEntry) services.registry.entries.get_item (i);
                var row = rows_by_id.get (entry.id);
                if (row == null || !group.matches (entry)) {
                    continue;
                }
                if (needle != "" &&
                    !(needle in entry.name.casefold ()) && !(needle in entry.path.casefold ())) {
                    continue;
                }
                row.depth = 0;
                row.parent_path = null;
                filtered_rows.add (row);
                row_by_canon.set (PathUtil.canonical_path (entry.path), row);
            }

            // Nest discovered/registered submodules underneath their parent repository when present.
            var children_by_parent = new Gee.HashMap<string, Gee.ArrayList<RepoRow>> ();
            var top_rows = new Gee.ArrayList<RepoRow> ();
            foreach (var r in filtered_rows) {
                string canon = PathUtil.canonical_path (r.path);
                string? immediate_parent = find_immediate_enclosing_parent (canon, row_by_canon);
                if (immediate_parent != null) {
                    r.parent_path = immediate_parent;
                    var list = children_by_parent.get (immediate_parent);
                    if (list == null) {
                        list = new Gee.ArrayList<RepoRow> ();
                        children_by_parent.set (immediate_parent, list);
                    }
                    list.add (r);
                } else {
                    top_rows.add (r);
                }
            }

            var items = new Gee.ArrayList<GLib.Object> ();
            foreach (var tr in top_rows) {
                append_repo_tree (tr, 0, children_by_parent, items);
            }
            var keep_selected = selected;
            repositories.splice (0, repositories.get_n_items (), items.to_array ());
            if (keep_selected == null || !items.contains (keep_selected)) {
                selected = items.size > 0 ? (RepoRow) items.get (0) : null;
            }
        }

        private static string? find_immediate_enclosing_parent (
            string child_canon,
            Gee.HashMap<string, RepoRow> row_by_canon
        ) {
            if (find_parent_repo_of_submodule (child_canon) == null) {
                return null;
            }
            GLib.File? cur = GLib.File.new_for_path (child_canon).get_parent ();
            while (cur != null) {
                string? cp = cur.get_path ();
                if (cp != null) {
                    string cp_canon = PathUtil.canonical_path (cp);
                    if (cp_canon != child_canon && row_by_canon.has_key (cp_canon)) {
                        return cp_canon;
                    }
                }
                cur = cur.get_parent ();
            }
            return null;
        }

        private static void append_repo_tree (
            RepoRow row,
            int depth,
            Gee.HashMap<string, Gee.ArrayList<RepoRow>> children_by_parent,
            Gee.List<GLib.Object> out_items
        ) {
            row.depth = depth;
            row.position = (uint) out_items.size;
            out_items.add (row);
            var kids = children_by_parent.get (PathUtil.canonical_path (row.path));
            if (kids != null) {
                foreach (var k in kids) {
                    append_repo_tree (k, depth + 1, children_by_parent, out_items);
                }
            }
        }

        private void on_selected_changed () {
            can_open = selected != null && !selected.missing;
        }

        // ---- lazy summaries --------------------------------------------------------------------

        private void queue_summary (RepoRow row) {
            summary_queue.add (row);
            pump_summaries ();
        }

        private void pump_summaries () {
            while (summaries_in_flight < MAX_PARALLEL_SUMMARIES && summary_queue.size > 0 && !lifetime.is_cancelled ()) {
                var row = summary_queue.remove_at (0);
                summaries_in_flight++;
                load_summary.begin (row, on_summary_done);
            }
        }

        private void on_summary_done (GLib.Object? src, GLib.AsyncResult res) {
            load_summary.end (res);
            summaries_in_flight--;
            pump_summaries ();
        }

        private async void load_summary (RepoRow row) {
            // A path that no longer exists comes back as NOT_A_REPOSITORY → "Missing".
            var dir = GLib.File.new_for_path (row.path);
            try {
                var info = yield services.backend.open (dir, lifetime);
                var head = yield services.backend.head (info, lifetime);
                row.branch = head.branch ?? (head.oid != null ? head.oid.short_hex () : "");
                int changes = 0;
                if (!info.is_bare && info.work_tree != null) {
                    var status = yield services.backend.status (info, new StatusOptions (), lifetime);
                    row.ahead_behind = Format.ahead_behind (status.branch.ahead, status.branch.behind);
                    foreach (var e in status.entries) {
                        if (e.worktree_status != FileStatus.IGNORED) {
                            changes++;
                        }
                    }
                    row.summary = Format.change_summary (changes);
                } else {
                    row.summary = _("Bare repository");
                }
                row.missing = false;
                row.has_error = false;
                row.error_tooltip = "";
                row.summary_loaded = true;
                var cached = services.summary_cache.get_or_create (row.path);
                cached.branch = row.branch;
                cached.ahead_behind = row.ahead_behind;
                cached.is_bare = info.is_bare || info.work_tree == null;
                cached.change_count = changes;
                cached.missing = false;
                cached.has_error = false;
                cached.stale = false;
                cached.loaded = true;
            } catch (GLib.IOError.CANCELLED e) {
                // view closed
            } catch (GLib.Error e) {
                if (e is GitError.NOT_A_REPOSITORY) {
                    if (!GLib.FileUtils.test (row.path, GLib.FileTest.IS_DIR)) {
                        mark_missing (row);
                    } else {
                        row.missing = false;
                        row.has_error = true;
                        row.error_tooltip = _("This folder isn't a git repository.");
                        row.summary = _("Not a git repository");
                        row.summary_loaded = true;
                    }
                } else {
                    row.missing = false;
                    row.has_error = true;
                    row.error_tooltip = e.message;
                    row.summary = (e is GitError.CORRUPT && "broken head" in e.message.ascii_down ())
                        ? _("Broken HEAD")
                        : _("Cannot open");
                    row.summary_loaded = true;
                }
            }
        }

        private void mark_missing (RepoRow row) {
            row.missing = true;
            row.has_error = true;
            row.error_tooltip = _("Folder does not exist.");
            row.summary = _("Missing");
            row.summary_loaded = true;
            if (row == selected) {
                on_selected_changed ();
            }
        }

        // ---- commands --------------------------------------------------------------------------

        private void on_open () {
            open_selected ();
        }

        private void on_toggle_favorite () {
            if (selected != null) {
                toggle_favorite (selected);
            }
        }

        private void on_remove () {
            if (selected != null) {
                remove (selected);
            }
        }
    }
}
