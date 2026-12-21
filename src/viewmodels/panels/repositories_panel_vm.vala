using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum RepoTreeRowKind {
        GROUP,
        REPOSITORY,
        SUBMODULE
    }

    /** Where a repository from the panel opens: this window (switch) or a new one. */
    public enum RepoOpenMode {
        SAME_WINDOW,
        NEW_WINDOW
    }

    /**
     * One node in the Repositories panel tree: a registry group, a repository, or a (possibly
     * nested) submodule.
     */
    public class RepoTreeRow : GLib.Object {
        public RepoTreeRowKind kind { get; construct; }
        public string node_key { get; construct; }
        public string name { get; construct; }
        public string path { get; construct; }
        /** The window's own repository. Settable: a submodule row is marked once its parent's tree loads. */
        public bool is_current { get; construct set; default = false; }
        public string? group_id { get; construct; default = null; }
        public string? submodule_path { get; construct; default = null; }
        public string? parent_repo_path { get; construct; default = null; }
        public bool is_placeholder { get; construct; default = false; }

        public string? submodule_url { get; set; default = null; }
        public string? submodule_active_url { get; set; default = null; }
        public string? submodule_branch { get; set; default = null; }
        public Oid? recorded_oid { get; set; default = null; }
        public Oid? checked_out_oid { get; set; default = null; }
        public SubmoduleState submodule_state { get; set; default = SubmoduleState.SYNCED; }
        public bool has_embedded_git_dir { get; set; default = false; }

        public bool bold { get; set; default = false; }
        public bool stale { get; set; default = false; }
        public bool out_of_sync { get; set; default = false; }
        public string out_of_sync_tooltip { get; set; default = ""; }
        public bool uninitialised { get; set; default = false; }
        public bool missing { get; set; default = false; }
        public string label { get; set; default = ""; }
        public bool expanded { get; set; default = false; }
        public bool submodules_requested { get; set; default = false; }
        public bool child_flags_requested { get; set; default = false; }

        public bool is_submodule { get { return kind == RepoTreeRowKind.SUBMODULE; } }
        public bool can_restore { get { return is_submodule && missing; } }

        public GLib.ListStore children { get; private set; }

        /**
         * What a screen reader announces for the row: its state in words, for example
         * "Current repository, Uncommitted changes". Empty for a plain row.
         */
        public string accessible_description {
            owned get {
                var parts = new GLib.GenericArray<string> ();
                if (is_current) {
                    parts.add (_("Current repository"));
                }
                if (bold) {
                    parts.add (_("Uncommitted changes"));
                }
                if (missing) {
                    parts.add (_("Missing"));
                }
                if (uninitialised) {
                    parts.add (_("Not initialised"));
                }
                if (out_of_sync) {
                    parts.add (_("Submodules out of date"));
                }
                var sb = new GLib.StringBuilder ();
                for (uint i = 0; i < parts.length; i++) {
                    if (i > 0) {
                        sb.append (", ");
                    }
                    sb.append (parts[i]);
                }
                return sb.str;
            }
        }

        public RepoTreeRow (
            RepoTreeRowKind kind,
            string node_key,
            string name,
            string path,
            bool is_current = false,
            string? group_id = null,
            string? submodule_path = null,
            string? parent_repo_path = null,
            bool is_placeholder = false
        ) {
            Object (
                kind: kind,
                node_key: node_key,
                name: name,
                path: path,
                is_current: is_current,
                group_id: group_id,
                submodule_path: submodule_path,
                parent_repo_path: parent_repo_path,
                is_placeholder: is_placeholder
            );
            this.children = new GLib.ListStore (typeof (RepoTreeRow));
        }

        public static RepoTreeRow new_placeholder (string key_prefix) {
            return new RepoTreeRow (
                RepoTreeRowKind.SUBMODULE,
                "%s::placeholder".printf (key_prefix),
                _("Loading submodules…"),
                "",
                false, null, null, null, true
            );
        }

        public static RepoTreeRow for_submodule (
            SubmoduleInfo sub,
            string parent_canon_root,
            string? parent_raw_root = null
        ) {
            string root_base = (parent_raw_root != null && parent_raw_root != "") ? parent_raw_root : parent_canon_root;
            string full_path = GLib.Path.build_filename (root_base, sub.path);
            string base_name = GLib.Path.get_basename (sub.path);
            string display_name = (base_name != "" && sub.parent_key != "") ? base_name : sub.path;
            string key = "sub:%s::%s".printf (parent_canon_root, sub.path);

            var row = new RepoTreeRow (
                RepoTreeRowKind.SUBMODULE,
                key,
                display_name,
                full_path,
                false,
                null,
                sub.path,
                parent_canon_root
            );
            row.apply_submodule_info (sub, parent_canon_root, root_base);
            return row;
        }

        internal void apply_submodule_info (SubmoduleInfo sub, string parent_canon_root, string root_base) {
            submodule_url = sub.url;
            submodule_active_url = sub.active_url;
            submodule_branch = sub.branch;
            recorded_oid = sub.recorded_oid;
            checked_out_oid = sub.head_oid;
            submodule_state = sub.state;
            has_embedded_git_dir = sub.has_embedded_git_dir;
            uninitialised = (sub.state == SubmoduleState.UNINITIALIZED);
            missing = (sub.state == SubmoduleState.MISSING);
            out_of_sync = (sub.state == SubmoduleState.OUT_OF_DATE);
            if (out_of_sync && sub.head_oid != null && sub.recorded_oid != null) {
                Oid ho = (Oid) sub.head_oid;
                Oid ro = (Oid) sub.recorded_oid;
                out_of_sync_tooltip = _("Checked out %s, parent records %s").printf (
                    ho.short_hex (7),
                    ro.short_hex (7)
                );
            } else {
                out_of_sync_tooltip = "";
            }
            bold = sub.dirty;

            if (sub.state == SubmoduleState.UNINITIALIZED) {
                label = _("not initialised");
            } else if (sub.state == SubmoduleState.MISSING) {
                label = _("missing");
            } else if (sub.state == SubmoduleState.CONFLICT) {
                label = _("conflict");
            } else if (sub.state == SubmoduleState.SPARSE_EXCLUDED) {
                label = _("sparse-excluded");
            } else if (sub.head_label != "") {
                label = sub.head_label;
            } else if (sub.on_branch != null && sub.on_branch != "") {
                label = sub.on_branch;
            } else if (sub.branch != null && sub.branch != "") {
                label = sub.branch;
            } else if (sub.head_oid != null) {
                label = ((Oid) sub.head_oid).short_hex ();
            } else if (sub.recorded_oid != null) {
                label = ((Oid) sub.recorded_oid).short_hex ();
            } else {
                label = "";
            }

            if (sub.children.size > 0) {
                var child_rows = new Gee.ArrayList<GLib.Object> ();
                foreach (var ch in sub.children) {
                    if (ch.state == SubmoduleState.SPARSE_EXCLUDED) {
                        continue;
                    }
                    child_rows.add (RepoTreeRow.for_submodule (ch, parent_canon_root, root_base));
                }
                children.splice (0, children.get_n_items (), child_rows.to_array ());
            } else if (children.get_n_items () > 0) {
                children.remove_all ();
            }
        }
    }

    /** Destination group item for the Repositories panel "Move to" menu. */
    public class MoveTargetGroup : GLib.Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public int depth { get; construct; }

        public MoveTargetGroup (string id, string label, int depth) {
            Object (id: id, label: label, depth: depth);
        }
    }

    /**
     * Repositories panel tree of nested registry groups, all registered repositories, and recursive
     * submodules. Live session data drives the current window's repository; other repositories load
     * summaries and submodule trees lazily via {@link RepositorySummaryCache} (max 4 in parallel).
     */
    public class RepositoriesPanelViewModel : RepositoryViewModel {
        public const int MAX_PARALLEL_CHILD_FLAGS = 4;

        public AppServices services { get; construct; }
        public GLib.ListStore root_items { get; private set; }
        public string filter_text { get; set; default = ""; }
        /*
         * Row being dragged in this panel, or null. Ending a drag restores the expansion state
         * from before it began, so groups that were only spring-loaded open while hovering are
         * not kept (and not saved).
         */
        private string? drag_node_key = null;
        private Gee.HashSet<string>? drag_start_expanded = null;
        public string? active_drag_node_key {
            get { return drag_node_key; }
            set {
                if (drag_node_key == value) {
                    return;
                }
                bool was_dragging = drag_node_key != null;
                bool is_dragging = value != null;
                if (!was_dragging && is_dragging) {
                    drag_start_expanded = new Gee.HashSet<string> ();
                    drag_start_expanded.add_all (expanded_keys);
                }
                drag_node_key = value;
                if (was_dragging && !is_dragging) {
                    restore_expansion_after_drag ();
                }
                notify_property ("active-drag-node-key");
            }
        }
        public Gee.HashSet<string> expanded_keys { get; private set; default = new Gee.HashSet<string> (); }

        /** Show this repository in the current window. */
        public signal void switch_requested (string path);
        /** Open this repository in a new window. */
        public signal void open_in_new_window_requested (string path);
        public signal void expansion_state_changed ();
        public signal void tree_rebuilt ();
        /** Rows were replaced (e.g. a parent's submodules arrived): the view re-applies `expanded`. */
        public signal void expansion_sync_needed ();

        private string current_canon = "";
        private string current_raw = "";
        private RepoTreeRow? current_repo_row = null;
        /* For a submodule window: the listed repository it is shown under, or null. */
        private string? owner_canon = null;
        /* Set by dispose_vm: expansion changes are ignored from then on. */
        private bool disposed = false;
        /* True while this view model replaces rows itself (see replace_rows). */
        private bool replacing_rows = false;
        private Gee.HashMap<string, RepoTreeRow> rows_by_key = new Gee.HashMap<string, RepoTreeRow> ();
        private Gee.ArrayList<RepoTreeRow> all_roots = new Gee.ArrayList<RepoTreeRow> ();
        private Gee.HashMap<string, Gee.HashMap<string, SubmoduleFlags>> lazy_child_flags = new Gee.HashMap<string, Gee.HashMap<string, SubmoduleFlags>> ();
        private Gee.ArrayList<RepoTreeRow> child_flag_queue = new Gee.ArrayList<RepoTreeRow> ();
        private Gee.HashSet<string> child_flag_queued = new Gee.HashSet<string> ();
        private int child_flags_in_flight = 0;
        private bool suppress_expand_save = false;

        public RepositoriesPanelViewModel (AppServices services, RepositorySession session) {
            Object (services: services, session: session);
        }

        construct {
            root_items = new GLib.ListStore (typeof (RepoTreeRow));

            var root = session.info.work_tree ?? session.info.git_dir;
            current_raw = root.get_path () ?? "";
            current_canon = PathUtil.canonical_path (current_raw);
            expanded_keys.add ("repo:%s".printf (current_canon));

            services.registry.entries.items_changed.connect (on_registry_changed);
            services.registry.groups.items_changed.connect (on_registry_changed);
            services.summary_cache.summary_updated.connect (on_summary_updated);
            services.summary_cache.submodules_updated.connect (on_cached_submodules_updated);
            session.submodules_changed.connect (on_submodules_changed);
            notify["filter-text"].connect (on_filter_changed);

            rebuild ();
            sync_from_session ();
            refresh_live_status_and_cache ();
        }

        public override void dispose_vm () {
            disposed = true;
            services.registry.entries.items_changed.disconnect (on_registry_changed);
            services.registry.groups.items_changed.disconnect (on_registry_changed);
            services.summary_cache.summary_updated.disconnect (on_summary_updated);
            services.summary_cache.submodules_updated.disconnect (on_cached_submodules_updated);
            session.submodules_changed.disconnect (on_submodules_changed);
            child_flag_queue.clear ();
            child_flag_queued.clear ();
            base.dispose_vm ();
        }

        /** Applies saved per-window expansion keys (union with auto-expanded current ancestors). */
        public void apply_saved_expanded_keys (Gee.Collection<string>? saved) {
            suppress_expand_save = true;
            if (saved != null && saved.size > 0) {
                foreach (string k in saved) {
                    if (k != "") {
                        expanded_keys.add (k);
                    }
                }
            }
            ensure_current_ancestors_expanded ();
            apply_expanded_to_nodes (all_roots);
            suppress_expand_save = false;
            apply_filter ();
        }

        /** Marks closed registered repositories stale and kicks off max-4 summary refreshes. */
        public void refresh_summaries () {
            var paths = new Gee.ArrayList<string> ();
            uint n = services.registry.entries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var e = (RepositoryEntry) services.registry.entries.get_item (i);
                paths.add (e.path);
            }
            services.summary_cache.refresh_paths (paths, current_canon);
            refresh_tree_labels_from_cache ();
        }

        /**
         * Activates a repository or submodule row. SAME_WINDOW switches this window (a no-op on the
         * current row); NEW_WINDOW opens another window, also for the current row. Missing and
         * uninitialised rows do nothing.
         */
        public void activate_row (RepoTreeRow? row, RepoOpenMode mode = RepoOpenMode.SAME_WINDOW) {
            if (row == null || row.is_placeholder || row.kind == RepoTreeRowKind.GROUP) {
                return;
            }
            if (row.missing || row.uninitialised || row.path == "") {
                return;
            }
            if (mode == RepoOpenMode.NEW_WINDOW) {
                // The current repository is already in this window: a second window of it would only be focused.
                if (!row.is_current) {
                    open_in_new_window_requested (row.path);
                }
            } else if (!row.is_current) {
                switch_requested (row.path);
            }
        }

        /** Called by the view when a tree row is expanded or collapsed. */
        public void set_row_expanded (RepoTreeRow row, bool is_expanded) {
            // After dispose (the window switched or closed), the old tree is torn down later and
            // reports every row as collapsed; saving that would collapse the next window's tree.
            if (disposed || replacing_rows) {
                return;
            }
            // A row object from an earlier tree (rebuilt since) must not change the shared keys.
            if (filter_text.strip () == "" && rows_by_key.get (row.node_key) != row) {
                return;
            }
            if (row.expanded == is_expanded && filter_text.strip () == "") {
                if (is_expanded) {
                    trigger_lazy_expand_loads (row);
                }
                return;
            }
            row.expanded = is_expanded;
            if (filter_text.strip () == "") {
                if (is_expanded) {
                    expanded_keys.add (row.node_key);
                } else {
                    expanded_keys.remove (row.node_key);
                }
                if (row.kind == RepoTreeRowKind.GROUP && row.group_id != null &&
                    (active_drag_node_key == null || active_drag_node_key == "")) {
                    var grp = services.registry.find_group (row.group_id);
                    if (grp != null && grp.expanded != is_expanded) {
                        grp.expanded = is_expanded;
                        services.registry.flush_save ();
                    }
                }
                if (!suppress_expand_save && (active_drag_node_key == null || active_drag_node_key == "")) {
                    expansion_state_changed ();
                }
            }
            if (is_expanded) {
                trigger_lazy_expand_loads (row);
            }
        }

        public RepoTreeRow? find_row (string node_key) {
            return rows_by_key.get (node_key);
        }

        /* Test hook: tests look up a submodule's tree row by path. */
        public RepoTreeRow? find_submodule_row (string sub_path, string? owner_canon = null) {
            string owner = owner_canon ?? current_canon;
            return rows_by_key.get ("sub:%s::%s".printf (owner, sub_path));
        }

        /** Creates a group (optionally nested inside {@link parent_id}). */
        public RepositoryGroup create_group (string name, string? parent_id = null) {
            var grp = services.registry.create_group (name.strip (), null, parent_id);
            if (parent_id != null && parent_id != "") {
                expanded_keys.add ("grp:%s".printf (parent_id));
            }
            expanded_keys.add ("grp:%s".printf (grp.id));
            return grp;
        }

        public bool rename_group (string group_id, string new_name) {
            return services.registry.rename_group (group_id, new_name);
        }

        public bool remove_group (string group_id) {
            expanded_keys.remove ("grp:%s".printf (group_id));
            return services.registry.remove_group (group_id);
        }

        public bool remove_repository (string path) {
            return services.registry.remove (path);
        }

        /*
         * Drag ended: drop the expansion changes made by hovering (spring-loading) and go back to
         * the state from before the drag. Moves that follow expand their own destination chain.
         */
        private void restore_expansion_after_drag () {
            if (drag_start_expanded == null) {
                return;
            }
            expanded_keys.clear ();
            expanded_keys.add_all (drag_start_expanded);
            drag_start_expanded = null;
            if (filter_text.strip () == "") {
                apply_expanded_to_nodes (all_roots);
                expansion_sync_needed ();
            }
        }

        /** Returns the row currently being dragged in this panel, or `null` when idle. */
        public RepoTreeRow? active_drag_row () {
            if (active_drag_node_key == null || active_drag_node_key == "") {
                return null;
            }
            return find_row (active_drag_node_key);
        }

        /** Returns the ID of the group containing `row`, or `null` if at Top Level / not movable. */
        public string? parent_group_id_of (RepoTreeRow? row) {
            if (row == null || row.is_placeholder) {
                return null;
            }
            if (row.kind == RepoTreeRowKind.REPOSITORY) {
                return (row.group_id != null && row.group_id != "") ? row.group_id : null;
            }
            if (row.kind == RepoTreeRowKind.GROUP && row.group_id != null && row.group_id != "") {
                var g = services.registry.find_group (row.group_id);
                return (g != null && g.parent_id != null && g.parent_id != "") ? g.parent_id : null;
            }
            return null;
        }

        /** Validates whether `dragged` can be reparented into `target_group_id` (`null` = Top Level). */
        public bool can_move_row (RepoTreeRow? dragged, string? target_group_id) {
            if (dragged == null || dragged.is_placeholder || dragged.kind == RepoTreeRowKind.SUBMODULE) {
                return false;
            }
            string? target = (target_group_id != null && target_group_id != "") ? target_group_id : null;
            if (parent_group_id_of (dragged) == target) {
                return false;
            }
            if (target != null && services.registry.find_group (target) == null) {
                return false;
            }
            if (dragged.kind == RepoTreeRowKind.GROUP) {
                if (dragged.group_id == null || dragged.group_id == "") {
                    return false;
                }
                if (target != null && services.registry.is_self_or_descendant_group (dragged.group_id, target)) {
                    return false;
                }
            }
            return true;
        }

        /**
         * Resolves the destination group ID when dropping onto `target_row` (or `null` for empty
         * list area / Top-Level drop strip). Sets `valid = false` for non-targetable rows.
         */
        public string? resolve_drop_group_id (RepoTreeRow? target_row, out bool valid) {
            if (target_row == null) {
                valid = true;
                return null;
            }
            if (target_row.is_placeholder || target_row.kind == RepoTreeRowKind.SUBMODULE) {
                valid = false;
                return null;
            }
            if (target_row.kind == RepoTreeRowKind.GROUP) {
                if (target_row.group_id != null && target_row.group_id != "") {
                    valid = true;
                    return target_row.group_id;
                }
                valid = false;
                return null;
            }
            valid = true;
            return (target_row.group_id != null && target_row.group_id != "") ? target_row.group_id : null;
        }

        /** Moves `dragged` into `target_group_id` (or Top Level when `null` / empty). */
        public bool move_row (RepoTreeRow? dragged, string? target_group_id) {
            string? target = (target_group_id != null && target_group_id != "") ? target_group_id : null;
            if (!can_move_row (dragged, target)) {
                return false;
            }
            if (target != null) {
                expand_group_and_ancestors (target);
            }
            bool moved = false;
            if (dragged.kind == RepoTreeRowKind.REPOSITORY) {
                moved = services.registry.move_repository (dragged.path, target, dragged.name);
            } else if (dragged.kind == RepoTreeRowKind.GROUP && dragged.group_id != null) {
                moved = services.registry.move_group (dragged.group_id, target);
            }
            if (moved && target != null) {
                expansion_state_changed ();
            }
            return moved;
        }

        /** Returns valid destination groups for `row` in depth-first tree order. */
        public Gee.ArrayList<MoveTargetGroup> move_targets_for (RepoTreeRow? row) {
            var res = new Gee.ArrayList<MoveTargetGroup> ();
            if (row == null || row.is_placeholder || row.kind == RepoTreeRowKind.SUBMODULE) {
                return res;
            }
            var groups_by_id = new Gee.HashMap<string, RepositoryGroup> ();
            var ordered_groups = new Gee.ArrayList<RepositoryGroup> ();
            for (uint i = 0; i < services.registry.groups.get_n_items (); i++) {
                var g = (RepositoryGroup) services.registry.groups.get_item (i);
                ordered_groups.add (g);
                groups_by_id.set (g.id, g);
            }
            var children_by_parent = new Gee.HashMap<string, Gee.ArrayList<RepositoryGroup>> ();
            var roots = new Gee.ArrayList<RepositoryGroup> ();
            foreach (var g in ordered_groups) {
                if (g.parent_id != null && g.parent_id != "" && groups_by_id.has_key (g.parent_id)) {
                    var list = children_by_parent.get (g.parent_id);
                    if (list == null) {
                        list = new Gee.ArrayList<RepositoryGroup> ();
                        children_by_parent.set (g.parent_id, list);
                    }
                    list.add (g);
                } else {
                    roots.add (g);
                }
            }
            string? excluded_parent = parent_group_id_of (row);
            string? excluded_subtree = (row.kind == RepoTreeRowKind.GROUP) ? row.group_id : null;
            var visited = new Gee.HashSet<string> ();
            foreach (var r in roots) {
                collect_move_targets_recursive (r, "", 0, excluded_parent, excluded_subtree, children_by_parent, visited, res);
            }
            return res;
        }

        private static void collect_move_targets_recursive (
            RepositoryGroup g,
            string prefix,
            int depth,
            string? excluded_parent,
            string? excluded_subtree,
            Gee.HashMap<string, Gee.ArrayList<RepositoryGroup>> children_by_parent,
            Gee.HashSet<string> visited,
            Gee.ArrayList<MoveTargetGroup> out_targets
        ) {
            if (!visited.add (g.id)) {
                return;
            }
            if (excluded_subtree != null && g.id == excluded_subtree) {
                return;
            }
            string label = (prefix != "") ? "%s / %s".printf (prefix, g.name) : g.name;
            if (excluded_parent == null || g.id != excluded_parent) {
                out_targets.add (new MoveTargetGroup (g.id, label, depth));
            }
            var children = children_by_parent.get (g.id);
            if (children != null) {
                foreach (var ch in children) {
                    collect_move_targets_recursive (ch, label, depth + 1, excluded_parent, excluded_subtree, children_by_parent, visited, out_targets);
                }
            }
        }

        private void expand_group_and_ancestors (string group_id) {
            var visited = new Gee.HashSet<string> ();
            string? cur = group_id;
            while (cur != null && cur != "" && visited.add (cur)) {
                expanded_keys.add ("grp:%s".printf (cur));
                var g = services.registry.find_group (cur);
                if (g == null) {
                    break;
                }
                g.expanded = true;
                cur = g.parent_id;
            }
        }

        protected override void on_head_changed () {
            if (current_repo_row != null && session.head != null) {
                current_repo_row.label = branch_label (session.head);
            }
            services.summary_cache.update_from_session (session);
        }

        protected override void on_status_changed () {
            refresh_live_status_and_cache ();
        }

        private void on_registry_changed () {
            rebuild ();
        }

        private void on_submodules_changed () {
            rebuild ();
        }

        private void on_filter_changed () {
            apply_filter ();
        }

        private void on_summary_updated (string canon) {
            if (canon == current_canon) {
                return;
            }
            var row = rows_by_key.get ("repo:%s".printf (canon));
            if (row == null) {
                return;
            }
            var sum = services.summary_cache.peek (canon);
            if (sum != null) {
                apply_summary_to_row (row, sum);
            }
        }

        private void on_cached_submodules_updated (string canon) {
            if (canon == current_canon) {
                return;
            }
            var row = rows_by_key.get ("repo:%s".printf (canon));
            if (row == null) {
                return;
            }
            var sum = services.summary_cache.peek (canon);
            if (sum != null && sum.submodules != null) {
                populate_repo_submodules (row, sum.submodules, canon, row.path);
            }
        }

        private void trigger_lazy_expand_loads (RepoTreeRow row) {
            if (row.kind == RepoTreeRowKind.REPOSITORY && !row.is_current && !row.submodules_requested) {
                var sum = services.summary_cache.peek (row.path);
                if (sum == null || !sum.submodules_loaded) {
                    row.submodules_requested = true;
                    services.summary_cache.enqueue_submodules (row.path);
                }
            } else if (row.kind == RepoTreeRowKind.SUBMODULE
                && !row.child_flags_requested
                && !row.uninitialised
                && !row.missing
                && row.parent_repo_path == current_canon
                && row.children.get_n_items () > 0) {
                row.child_flags_requested = true;
                enqueue_child_flags (row);
            }
        }

        private void enqueue_child_flags (RepoTreeRow row) {
            if (row.submodule_path == null || child_flag_queued.contains (row.node_key)) {
                return;
            }
            child_flag_queued.add (row.node_key);
            child_flag_queue.add (row);
            pump_child_flags ();
        }

        private void pump_child_flags () {
            while (child_flags_in_flight < MAX_PARALLEL_CHILD_FLAGS && child_flag_queue.size > 0 && !lifetime.is_cancelled ()) {
                var row = child_flag_queue.remove_at (0);
                child_flag_queued.remove (row.node_key);
                child_flags_in_flight++;
                load_child_flags_async.begin (row, (o, r) => {
                    load_child_flags_async.end (r);
                    child_flags_in_flight--;
                    pump_child_flags ();
                });
            }
        }

        private async void load_child_flags_async (RepoTreeRow parent_row) {
            if (parent_row.submodule_path == null) {
                return;
            }
            try {
                var map = yield session.backend.submodule_child_flags (session.info, parent_row.submodule_path, lifetime);
                lazy_child_flags.set (parent_row.submodule_path, map);
                for (uint i = 0; i < parent_row.children.get_n_items (); i++) {
                    var ch = parent_row.children.get_item (i) as RepoTreeRow;
                    if (ch != null && ch.submodule_path != null && map.has_key (ch.submodule_path)) {
                        ch.bold = map.get (ch.submodule_path).dirty;
                    }
                }
            } catch (GLib.Error e) {
                // best-effort lazy child status
            }
        }

        private void rebuild () {
            all_roots.clear ();
            rows_by_key.clear ();
            current_repo_row = null;

            var group_rows_by_id = new Gee.HashMap<string, RepoTreeRow> ();
            var ordered_groups = new Gee.ArrayList<RepositoryGroup> ();
            for (uint i = 0; i < services.registry.groups.get_n_items (); i++) {
                var g = (RepositoryGroup) services.registry.groups.get_item (i);
                ordered_groups.add (g);
                string gkey = "grp:%s".printf (g.id);
                var grow = new RepoTreeRow (RepoTreeRowKind.GROUP, gkey, g.name, g.id, false, g.id);
                if (g.expanded) {
                    expanded_keys.add (gkey);
                }
                grow.expanded = expanded_keys.contains (gkey);
                group_rows_by_id.set (g.id, grow);
                rows_by_key.set (gkey, grow);
            }

            foreach (var g in ordered_groups) {
                var grow = group_rows_by_id.get (g.id);
                if (g.parent_id != null && group_rows_by_id.has_key (g.parent_id)) {
                    group_rows_by_id.get (g.parent_id).children.append (grow);
                } else {
                    all_roots.add (grow);
                }
            }

            // A submodule window shows its repository under the nearest registered parent, not as a
            // top-level row of its own (submodules are not in the repository list), unless the user
            // added that submodule on its own with Open….
            owner_canon = (session.info.is_submodule && services.registry.find_by_path (current_canon) == null)
                ? registered_owner_of_current () : null;
            if (owner_canon != null) {
                expanded_keys.add ("repo:%s".printf (owner_canon));
                expand_group_chain (services.registry.find_by_path (owner_canon));
            }

            bool seen_current = false;
            for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
                var entry = (RepositoryEntry) services.registry.entries.get_item (i);
                string canon = PathUtil.canonical_path (entry.path);
                bool is_cur = (canon == current_canon);
                if (is_cur) {
                    seen_current = true;
                }
                var rrow = build_repo_row (entry.name, entry.path, canon, is_cur, entry.group_id);
                rows_by_key.set (rrow.node_key, rrow);
                if (entry.group_id != null && group_rows_by_id.has_key (entry.group_id)) {
                    group_rows_by_id.get (entry.group_id).children.append (rrow);
                } else {
                    all_roots.add (rrow);
                }
            }

            if (!seen_current && owner_canon == null) {
                // Not in the list and not under a listed parent: a row for this window only.
                var cur_row = build_repo_row (repository_name, current_raw, current_canon, true, null);
                rows_by_key.set (cur_row.node_key, cur_row);
                all_roots.insert (0, cur_row);
            }

            ensure_current_ancestors_expanded ();
            apply_expanded_to_nodes (all_roots);
            apply_filter ();
            refresh_live_status_and_cache ();
            tree_rebuilt ();
        }

        private RepoTreeRow build_repo_row (
            string name,
            string raw_path,
            string canon_path,
            bool is_cur,
            string? group_id
        ) {
            string rkey = "repo:%s".printf (canon_path);
            var row = new RepoTreeRow (RepoTreeRowKind.REPOSITORY, rkey, name, is_cur ? current_raw : raw_path, is_cur, group_id);
            if (is_cur) {
                current_repo_row = row;
                row.label = session.head != null ? branch_label (session.head) : "";
                expanded_keys.add (rkey);
                row.expanded = true;
                if (session.submodules != null) {
                    populate_repo_submodules (row, session.submodules, canon_path, current_raw);
                }
            } else {
                var sum = services.summary_cache.peek (canon_path);
                if (sum != null) {
                    apply_summary_to_row (row, sum);
                    if (sum.submodules != null) {
                        populate_repo_submodules (row, sum.submodules, canon_path, raw_path);
                    } else if (!sum.submodules_loaded && has_disk_gitmodules (canon_path)) {
                        row.children.append (RepoTreeRow.new_placeholder (rkey));
                    }
                } else {
                    row.stale = true;
                    services.summary_cache.enqueue_summary (canon_path);
                    if (has_disk_gitmodules (canon_path)) {
                        row.children.append (RepoTreeRow.new_placeholder (rkey));
                    }
                }
                row.expanded = expanded_keys.contains (rkey);
                if (row.expanded && has_disk_gitmodules (canon_path)) {
                    trigger_lazy_expand_loads (row);
                }
            }
            return row;
        }

        private static bool has_disk_gitmodules (string canon_path) {
            return GLib.FileUtils.test (GLib.Path.build_filename (canon_path, ".gitmodules"), GLib.FileTest.EXISTS);
        }

        private void apply_summary_to_row (RepoTreeRow row, RepositorySummaryInfo sum) {
            row.label = sum.branch;
            row.bold = sum.dirty;
            row.stale = !sum.loaded || sum.stale;
            row.missing = sum.missing;
        }

        private void populate_repo_submodules (
            RepoTreeRow repo_row,
            Gee.List<SubmoduleInfo> subs,
            string canon_root,
            string raw_root
        ) {
            var child_rows = new Gee.ArrayList<GLib.Object> ();
            foreach (var sub in subs) {
                if (sub.state == SubmoduleState.SPARSE_EXCLUDED) {
                    continue;
                }
                var srow = RepoTreeRow.for_submodule (sub, canon_root, raw_root);
                register_submodule_row_recursive (srow);
                child_rows.add (srow);
            }
            replace_rows (repo_row.children, child_rows.to_array ());
        }

        private void register_submodule_row_recursive (RepoTreeRow row) {
            if (!row.is_placeholder) {
                rows_by_key.set (row.node_key, row);
                row.expanded = expanded_keys.contains (row.node_key);
                if (owner_canon != null) {
                    // The window shows a submodule: mark its row, and open the rows on the way to it.
                    string rc = PathUtil.canonical_path (row.path);
                    if (rc == current_canon) {
                        row.is_current = true;
                    } else if (current_canon.has_prefix (rc + "/")) {
                        row.expanded = true;
                        expanded_keys.add (row.node_key);
                    }
                }
                if (row.submodule_path != null && lazy_child_flags.has_key (row.submodule_path)) {
                    var map = lazy_child_flags.get (row.submodule_path);
                    for (uint i = 0; i < row.children.get_n_items (); i++) {
                        var ch = row.children.get_item (i) as RepoTreeRow;
                        if (ch != null && ch.submodule_path != null && map.has_key (ch.submodule_path)) {
                            ch.bold = map.get (ch.submodule_path).dirty;
                        }
                    }
                }
            }
            for (uint i = 0; i < row.children.get_n_items (); i++) {
                var ch = row.children.get_item (i) as RepoTreeRow;
                if (ch != null) {
                    register_submodule_row_recursive (ch);
                }
            }
        }

        private void refresh_live_status_and_cache () {
            bool cur_dirty = false;
            var status_flags_by_path = new Gee.HashMap<string, SubmoduleFlags> ();
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.worktree_status != FileStatus.IGNORED) {
                        cur_dirty = true;
                    }
                    if (e.is_submodule && e.submodule_flags != null) {
                        status_flags_by_path.set (e.path, e.submodule_flags);
                    }
                }
            }
            if (current_repo_row != null) {
                current_repo_row.bold = cur_dirty;
                current_repo_row.stale = false;
                if (session.head != null) {
                    current_repo_row.label = branch_label (session.head);
                }
                for (uint i = 0; i < current_repo_row.children.get_n_items (); i++) {
                    var srow = current_repo_row.children.get_item (i) as RepoTreeRow;
                    if (srow == null || srow.submodule_path == null) {
                        continue;
                    }
                    if (status_flags_by_path.has_key (srow.submodule_path)) {
                        srow.bold = status_flags_by_path.get (srow.submodule_path).dirty;
                    } else if (session.submodules != null) {
                        foreach (var sm in session.submodules) {
                            if (sm.path == srow.submodule_path) {
                                srow.bold = sm.dirty;
                                break;
                            }
                        }
                    }
                }
            }
            services.summary_cache.update_from_session (session);
        }

        private void refresh_tree_labels_from_cache () {
            foreach (var row in rows_by_key.values) {
                if (row.kind == RepoTreeRowKind.REPOSITORY && !row.is_current) {
                    var sum = services.summary_cache.peek (row.path);
                    if (sum != null) {
                        apply_summary_to_row (row, sum);
                    }
                }
            }
        }

        /* The nearest listed repository that contains this window's (submodule) repository. */
        private string? registered_owner_of_current () {
            string? best = null;
            for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
                var entry = (RepositoryEntry) services.registry.entries.get_item (i);
                string canon = PathUtil.canonical_path (entry.path);
                if (current_canon.has_prefix (canon + "/") && (best == null || canon.length > best.length)) {
                    best = canon;
                }
            }
            return best;
        }

        private void expand_group_chain (RepositoryEntry? entry) {
            string? gid = entry != null ? entry.group_id : null;
            var visited = new Gee.HashSet<string> ();
            while (gid != null && gid != "" && visited.add (gid)) {
                expanded_keys.add ("grp:%s".printf (gid));
                var g = services.registry.find_group (gid);
                gid = g != null ? g.parent_id : null;
            }
        }

        private void ensure_current_ancestors_expanded () {
            expanded_keys.add ("repo:%s".printf (current_canon));
            var entry = services.registry.find_by_path (current_canon);
            string? gid = entry != null ? entry.group_id : null;
            var visited = new Gee.HashSet<string> ();
            while (gid != null && gid != "" && visited.add (gid)) {
                expanded_keys.add ("grp:%s".printf (gid));
                var g = services.registry.find_group (gid);
                gid = g != null ? g.parent_id : null;
            }
        }

        private void apply_expanded_to_nodes (Gee.List<RepoTreeRow> nodes) {
            foreach (var node in nodes) {
                apply_expanded_recursive (node);
            }
        }

        private void apply_expanded_recursive (RepoTreeRow node) {
            node.expanded = expanded_keys.contains (node.node_key) || node.is_current;
            for (uint i = 0; i < node.children.get_n_items (); i++) {
                var ch = node.children.get_item (i) as RepoTreeRow;
                if (ch != null && !ch.is_placeholder) {
                    apply_expanded_recursive (ch);
                }
            }
        }

        private void apply_filter () {
            string needle = filter_text.strip ().casefold ();
            if (needle == "") {
                apply_expanded_to_nodes (all_roots);
                replace_rows (root_items, all_roots.to_array ());
                return;
            }
            var filtered = new Gee.ArrayList<GLib.Object> ();
            foreach (var node in all_roots) {
                var fnode = filter_clone_recursive (node, needle);
                if (fnode != null) {
                    filtered.add (fnode);
                }
            }
            replace_rows (root_items, filtered.to_array ());
        }

        /*
         * Replaces the rows of `store`. GTK drops its tree rows for the old items and reports each
         * one as collapsed, even when the same row objects come back; that is not the user
         * collapsing them, so expansion changes are ignored meanwhile, and the view re-applies the
         * rows' `expanded` afterwards.
         */
        private void replace_rows (GLib.ListStore store, GLib.Object[] items) {
            replacing_rows = true;
            store.splice (0, store.get_n_items (), items);
            replacing_rows = false;
            expansion_sync_needed ();
        }

        private static bool node_matches_needle (RepoTreeRow node, string needle) {
            if (node.is_placeholder) {
                return false;
            }
            if (needle in node.name.casefold ()) {
                return true;
            }
            if (needle in node.path.casefold ()) {
                return true;
            }
            if (node.submodule_path != null && (needle in node.submodule_path.casefold ())) {
                return true;
            }
            if (node.label != "" && (needle in node.label.casefold ())) {
                return true;
            }
            return false;
        }

        private RepoTreeRow? filter_clone_recursive (RepoTreeRow node, string needle) {
            if (node.is_placeholder) {
                return null;
            }
            bool self_match = node_matches_needle (node, needle);
            var matched_children = new Gee.ArrayList<GLib.Object> ();
            for (uint i = 0; i < node.children.get_n_items (); i++) {
                var ch = node.children.get_item (i) as RepoTreeRow;
                if (ch == null) {
                    continue;
                }
                if (self_match && !ch.is_placeholder) {
                    // Self matches: keep descendants (still expand matching branch if needed)
                    var full_ch = filter_clone_recursive (ch, "") ?? ch;
                    matched_children.add (full_ch);
                } else {
                    var sub = filter_clone_recursive (ch, needle);
                    if (sub != null) {
                        matched_children.add (sub);
                    }
                }
            }
            if (!self_match && matched_children.size == 0) {
                return null;
            }
            var clone = new RepoTreeRow (
                node.kind,
                node.node_key,
                node.name,
                node.path,
                node.is_current,
                node.group_id,
                node.submodule_path,
                node.parent_repo_path,
                node.is_placeholder
            );
            clone.submodule_url = node.submodule_url;
            clone.submodule_active_url = node.submodule_active_url;
            clone.submodule_branch = node.submodule_branch;
            clone.recorded_oid = node.recorded_oid;
            clone.checked_out_oid = node.checked_out_oid;
            clone.submodule_state = node.submodule_state;
            clone.has_embedded_git_dir = node.has_embedded_git_dir;
            clone.bold = node.bold;
            clone.stale = node.stale;
            clone.out_of_sync = node.out_of_sync;
            clone.out_of_sync_tooltip = node.out_of_sync_tooltip;
            clone.uninitialised = node.uninitialised;
            clone.missing = node.missing;
            clone.label = node.label;
            clone.expanded = matched_children.size > 0;
            clone.children.splice (0, 0, matched_children.to_array ());
            return clone;
        }

        private static string branch_label (HeadInfo head) {
            if (head.branch != null) {
                return head.branch;
            }
            return head.oid != null ? ((Oid) head.oid).short_hex () : "";
        }
    }
}
