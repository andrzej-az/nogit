using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Commit graph of one repository. Streams `git log` (topological order) through GraphLayout
     * into parallel arrays — no object per row, so very long histories stay cheap — and exposes
     * rows by index for a virtualised canvas.
     *
     * - Reloads when refs or HEAD change, keeping the selected commit if it still exists.
     * - Branch visibility: local branches hidden in the branches panel are left out of the walk.
     * - Text filter: case-insensitive match on subject, author or commit id; while a filter is
     *   active, `row_count` / `*_at` address the matching rows only and the graph lanes are hidden.
     */
    public class GraphPanelViewModel : RepositoryViewModel, CommitSink {
        public SettingsService settings { get; construct; }

        /** Rows currently addressable (all commits, or the filter matches). */
        public int row_count { get; private set; default = 0; }
        /** Commits loaded so far (unfiltered). */
        public int commit_count { get; private set; default = 0; }
        /** Widest graph so far, in lanes (for the graph column width). */
        public int max_lanes { get; private set; default = 1; }
        public bool loading { get; private set; default = false; }
        public int selected_index { get; set; default = -1; }
        public bool has_selection { get; private set; default = false; }
        public bool can_revert_selection { get; private set; default = false; }
        public bool can_cherry_pick_selection { get; private set; default = false; }
        public Gee.ArrayList<Oid?> selected_oids { get; private set; default = new Gee.ArrayList<Oid?> (); }
        public string working_tree_oid_hex { get; private set; }
        public bool has_working_tree_row { get; private set; default = false; }
        public bool selected_is_working_tree { get; private set; default = false; }
        public uint working_tree_changed_count { get; private set; default = 0; }
        public uint working_tree_unstaged_count { get; private set; default = 0; }
        public uint working_tree_staged_count { get; private set; default = 0; }
        public string working_tree_label { get; private set; default = ""; }
        public int working_tree_lane { get; private set; default = 0; }
        public Oid? working_tree_parent_oid { get; private set; default = null; }
        public string filter_text { get; set; default = ""; }
        public bool filter_active { get; private set; default = false; }
        public bool show_recyclable { get; set; default = false; }
        /** Scoped file log: only commits touching this path (null = whole repository). */
        public string? scope_path { get; construct; default = null; }
        /** Reflog mode: walk reflog entries of this ref (e.g. "HEAD" or "refs/heads/main"). */
        public string? reflog_ref { get; construct; default = null; }
        /** With a scope: follow the file across renames (`git log --follow`). */
        public bool follow { get; set; default = false; }

        /** Rows were added or the row set was replaced (reload, filter). */
        public signal void rows_changed ();
        /** Working tree / index status affecting the top row changed. */
        public signal void working_tree_changed ();

        private Gee.ArrayList<Commit> all_commits = new Gee.ArrayList<Commit> ();
        private Gee.ArrayList<GraphRow> graph_rows = new Gee.ArrayList<GraphRow> ();
        private Gee.HashMap<string, int> index_by_oid = new Gee.HashMap<string, int> ();
        private Gee.ArrayList<int>? filtered = null;
        private GraphLayout layout = new GraphLayout ();
        private RefPills ref_pills = new RefPills ();
        private Gee.Set<string> hidden_branches = new Gee.HashSet<string> ();
        private Gee.Set<string> recyclable_oids = new Gee.HashSet<string> ();
        private GLib.Cancellable? load_cancel = null;
        private string? keep_selected_oid = null;
        private bool keep_selected_is_wt = false;
        private bool needs_selection_restore = false;
        private uint reload_source = 0;
        private Gee.HashSet<int> selected_row_set = new Gee.HashSet<int> ();
        private int anchor_index = -1;
        private bool keep_multi_set = false;

        public GraphPanelViewModel (
            RepositorySession session,
            SettingsService settings,
            string? scope_path = null,
            string? reflog_ref = null
        ) {
            Object (
                session: session,
                settings: settings,
                scope_path: scope_path,
                reflog_ref: reflog_ref
            );
        }

        construct {
            working_tree_oid_hex = string.nfill (session.info.object_format == "sha256" ? 64 : 40, '0');
            notify["filter-text"].connect (on_filter_changed);
            notify["follow"].connect (on_follow_changed);
            notify["show-recyclable"].connect (() => { reload (); });
            notify["selected-index"].connect (on_selected_index_changed);
            rows_changed.connect (update_selection_flags);
            recompute_status_counts ();
            index_refs ();
            reload ();
        }

        private void on_selected_index_changed () {
            if (!keep_multi_set) {
                selected_row_set.clear ();
                if (selected_index >= 0 && selected_index < row_count) {
                    selected_row_set.add (selected_index);
                }
                anchor_index = selected_index;
            }
            update_selection_flags ();
        }

        private void update_selection_flags () {
            if (selected_row_set.is_empty && selected_index >= 0 && selected_index < row_count && !keep_multi_set) {
                selected_row_set.add (selected_index);
                anchor_index = selected_index;
            }
            var next_oids = new Gee.ArrayList<Oid?> ();
            bool all_single_parent = true;
            for (int r = 0; r < row_count; r++) {
                if (!selected_row_set.contains (r)) {
                    continue;
                }
                var row_cm = commit_at (r);
                if (row_cm == null) {
                    continue;
                }
                next_oids.add (row_cm.oid);
                if (row_cm.parents.size > 1) {
                    all_single_parent = false;
                }
            }
            selected_oids = next_oids;

            var cm = selected_commit;
            selected_is_working_tree = (
                selected_index >= 0
                && selected_index < row_count
                && is_working_tree_at (selected_index)
            );
            has_selection = (cm != null || selected_is_working_tree || selected_oids.size > 0);
            can_cherry_pick_selection = (selected_oids.size > 0);
            can_revert_selection = (selected_oids.size > 0 && all_single_parent);
        }

        public bool is_row_selected (int row) {
            return (row == selected_index) || selected_row_set.contains (row);
        }

        public int selected_row_count () {
            return selected_row_set.size;
        }

        public Gee.ArrayList<Commit> selected_commits_oldest_first () {
            var res = new Gee.ArrayList<Commit> ();
            for (int r = row_count - 1; r >= 0; r--) {
                if (selected_row_set.contains (r)) {
                    var cm = commit_at (r);
                    if (cm != null) {
                        res.add (cm);
                    }
                }
            }
            return res;
        }

        public void select_single (int row) {
            keep_multi_set = false;
            if (row == selected_index) {
                selected_row_set.clear ();
                if (row >= 0 && row < row_count) {
                    selected_row_set.add (row);
                }
                anchor_index = row;
                update_selection_flags ();
                rows_changed ();
            } else {
                selected_index = row;
            }
        }

        public void toggle_select (int row) {
            if (row < 0 || row >= row_count) {
                return;
            }
            if (is_working_tree_at (row)) {
                select_single (row);
                return;
            }
            if (is_working_tree_at (0)) {
                selected_row_set.remove (0);
            }
            keep_multi_set = true;
            if (selected_row_set.contains (row)) {
                selected_row_set.remove (row);
                int fallback = -1;
                for (int r = 0; r < row_count; r++) {
                    if (selected_row_set.contains (r)) {
                        fallback = r;
                        break;
                    }
                }
                if (fallback == selected_index) {
                    update_selection_flags ();
                    rows_changed ();
                } else {
                    selected_index = fallback;
                    rows_changed ();
                }
            } else {
                selected_row_set.add (row);
                anchor_index = row;
                if (row == selected_index) {
                    update_selection_flags ();
                    rows_changed ();
                } else {
                    selected_index = row;
                    rows_changed ();
                }
            }
            keep_multi_set = false;
        }

        public void select_range (int to_row) {
            if (to_row < 0 || to_row >= row_count) {
                return;
            }
            if (is_working_tree_at (to_row) && anchor_index < 0) {
                select_single (to_row);
                return;
            }
            int a = (anchor_index >= 0 && anchor_index < row_count) ? anchor_index : to_row;
            int lo = int.min (a, to_row);
            int hi = int.max (a, to_row);
            selected_row_set.clear ();
            for (int r = lo; r <= hi; r++) {
                if (!is_working_tree_at (r)) {
                    selected_row_set.add (r);
                }
            }
            if (selected_row_set.is_empty) {
                select_single (to_row);
                return;
            }
            keep_multi_set = true;
            if (to_row == selected_index) {
                update_selection_flags ();
                rows_changed ();
            } else {
                selected_index = to_row;
                rows_changed ();
            }
            keep_multi_set = false;
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (reload_source != 0) {
                GLib.Source.remove (reload_source);
                reload_source = 0;
            }
            base.dispose_vm ();
        }

        // ---- rows ------------------------------------------------------------------------------

        private int wt_offset () {
            return (has_working_tree_row && graph_rows.size > 0) ? 1 : 0;
        }

        public bool is_working_tree_at (int row) {
            if (!has_working_tree_row || graph_rows.size == 0 || row < 0 || row >= row_count) {
                return false;
            }
            return model_index (row) == 0;
        }

        /** Row of the Working Tree node's parent commit (HEAD, or newest scoped commit), or -1. */
        public int working_tree_target_row () {
            if (!has_working_tree_row || working_tree_parent_oid == null) {
                return -1;
            }
            return row_of_oid (working_tree_parent_oid.hex);
        }

        public Commit? commit_at (int row) {
            if (is_working_tree_at (row)) {
                return null;
            }
            return all_commits.get (model_index (row) - wt_offset ());
        }

        public GraphRow graph_at (int row) {
            return graph_rows.get (model_index (row));
        }

        public bool is_recyclable_at (int row) {
            if (!show_recyclable || row < 0 || row >= row_count || is_working_tree_at (row)) {
                return false;
            }
            var c = commit_at (row);
            return c != null && recyclable_oids.contains (c.oid.hex);
        }

        private int model_index (int row) {
            return filtered != null ? filtered.get (row) : row;
        }

        public Commit? selected_commit {
            owned get {
                return (selected_index >= 0 && selected_index < row_count) ? commit_at (selected_index) : null;
            }
        }

        /** Row of the commit HEAD points at, or -1. */
        public int head_row () {
            if (session.head == null || session.head.oid == null) {
                return -1;
            }
            return row_of_oid (session.head.oid.hex);
        }

        public int row_of_oid (string hex) {
            if (!index_by_oid.has_key (hex)) {
                return -1;
            }
            int idx = index_by_oid.get (hex) + wt_offset ();
            if (filtered == null) {
                return idx;
            }
            return filtered.index_of (idx);
        }

        /** Ref pills of a row as (label, kind) pairs; see RefPills. */
        public void pills_at (int row, out string[] labels, out string[] kinds) {
            var cm = commit_at (row);
            if (cm == null) {
                labels = {};
                kinds = {};
                return;
            }
            string[] ref_labels;
            string[] ref_kinds;
            ref_pills.pills_for (cm.oid, out ref_labels, out ref_kinds);
            if (reflog_ref != null && reflog_ref != "" && cm.reflog_selector != null && cm.reflog_selector != "") {
                labels = new string[ref_labels.length + 1];
                kinds = new string[ref_kinds.length + 1];
                labels[0] = cm.reflog_selector;
                kinds[0] = "remote";
                for (int i = 0; i < ref_labels.length; i++) {
                    labels[i + 1] = ref_labels[i];
                    kinds[i + 1] = ref_kinds[i];
                }
            } else {
                labels = ref_labels;
                kinds = ref_kinds;
            }
        }

        public string row_display_subject (int row) {
            var cm = commit_at (row);
            if (cm == null) {
                return "";
            }
            if (reflog_ref != null && reflog_ref != "" && cm.reflog_message != null && cm.reflog_message != "") {
                return cm.reflog_message;
            }
            return cm.subject;
        }

        public bool select_oid (Oid oid) {
            int row = row_of_oid (oid.hex);
            if (row >= 0) {
                selected_index = row;
                return true;
            }
            keep_selected_oid = oid.hex;
            keep_selected_is_wt = false;
            return false;
        }

        /** Local branches (full names) to leave out of the walk; reloads the graph. */
        public void set_hidden_branches (Gee.Set<string> hidden) {
            hidden_branches = new Gee.HashSet<string> ();
            hidden_branches.add_all (hidden);
            schedule_reload ();
        }

        // ---- loading ---------------------------------------------------------------------------

        protected override void on_refs_changed () {
            index_refs ();
            schedule_reload ();
        }

        protected override void on_head_changed () {
            schedule_reload ();
        }

        protected override void on_status_changed () {
            // Capture selection BEFORE recompute_status_counts () flips has_working_tree_row / wt_offset ().
            bool prev_is_wt = selected_is_working_tree;
            string? prev_oid = (!prev_is_wt && selected_commit != null) ? selected_commit.oid.hex : null;

            bool was_dirty = has_working_tree_row;
            recompute_status_counts ();
            bool now_dirty = has_working_tree_row;
            if (was_dirty == now_dirty) {
                if (now_dirty) {
                    rows_changed ();
                }
                working_tree_changed ();
                return;
            }
            if (prev_is_wt) {
                keep_selected_is_wt = true;
                keep_selected_oid = null;
            } else if (prev_oid != null) {
                keep_selected_is_wt = false;
                keep_selected_oid = prev_oid;
            }
            reload_internal (false);
            working_tree_changed ();
        }

        private void recompute_status_counts () {
            uint changed = 0;
            uint unstaged = 0;
            uint staged = 0;
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    if (scope_path != null && !FilesPanelViewModel.path_matches_scope (e.path, scope_path)
                        && !FilesPanelViewModel.path_matches_scope (e.orig_path, scope_path)) {
                        continue;
                    }
                    bool u = e.unstaged || e.conflict != ConflictKind.NONE;
                    bool s = e.staged && e.conflict == ConflictKind.NONE;
                    if (u) {
                        unstaged++;
                    }
                    if (s) {
                        staged++;
                    }
                    if (u || s) {
                        changed++;
                    }
                }
            }
            working_tree_changed_count = changed;
            working_tree_unstaged_count = unstaged;
            working_tree_staged_count = staged;
            has_working_tree_row = (reflog_ref == null || reflog_ref == "") && (changed > 0);
            working_tree_label = changed > 0 ? "Working Tree/Index (%u changed)".printf (changed) : "";
        }

        private class FirstCommitSink : GLib.Object, CommitSink {
            public Oid? first_oid = null;

            public void commits (Gee.List<Commit> batch) {
                if (first_oid == null && batch.size > 0) {
                    first_oid = batch.get (0).oid;
                }
            }
        }

        private bool is_head_branch_hidden () {
            if (hidden_branches.size == 0 || session.head == null || session.head.unborn || session.head.detached) {
                return false;
            }
            if (session.head.branch != null) {
                return hidden_branches.contains ("refs/heads/" + session.head.branch);
            }
            return false;
        }

        private async Oid? resolve_working_tree_parent (GLib.Cancellable cancel) throws GLib.Error {
            if (session.head == null || session.head.oid == null || session.head.unborn || is_head_branch_hidden ()) {
                return null;
            }
            if (scope_path == null) {
                return session.head.oid;
            }
            var q = new LogQuery ();
            q.order = settings.log_order;
            q.max_count = 1;
            q.revisions.add (session.head.oid.hex);
            q.paths.add (scope_path);
            q.follow = follow;
            var sink = new FirstCommitSink ();
            yield session.backend.log (session.info, q, sink, cancel);
            return sink.first_oid;
        }

        private void prepend_working_tree_placeholder (Oid? parent) {
            working_tree_parent_oid = parent;
            var parents = new Gee.ArrayList<Oid?> ();
            if (parent != null) {
                parents.add (parent);
            }
            var sig = new Signature ("Working Tree", "", new GLib.DateTime.now_utc ());
            var placeholder = new Commit (Oid (working_tree_oid_hex), parents, sig, sig, working_tree_label);
            var wt_batch = new Gee.ArrayList<Commit> ();
            wt_batch.add (placeholder);
            var wt_rows = layout.add (wt_batch);
            if (wt_rows.size > 0) {
                var g = wt_rows.get (0);
                graph_rows.add (g);
                working_tree_lane = g.lane;
                if (g.lane_count > max_lanes) {
                    max_lanes = g.lane_count;
                }
            }
        }

        /* Coalesce bursts (a checkout changes HEAD and refs at once). */
        private void schedule_reload () {
            if (reload_source != 0) {
                return;
            }
            reload_source = GLib.Idle.add (on_reload_idle);
        }

        private void on_follow_changed () {
            if (scope_path != null) {
                reload ();
            }
        }

        private bool on_reload_idle () {
            reload_source = 0;
            reload ();
            return GLib.Source.REMOVE;
        }

        private void index_refs () {
            ref_pills.index (session.refs);
        }

        public void reload () {
            reload_internal (true);
        }

        private void reload_internal (bool capture_selection) {
            if (reload_source != 0) {
                GLib.Source.remove (reload_source);
                reload_source = 0;
            }
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (capture_selection) {
                if (selected_is_working_tree) {
                    keep_selected_is_wt = true;
                    keep_selected_oid = null;
                } else if (selected_commit != null) {
                    keep_selected_is_wt = false;
                    keep_selected_oid = selected_commit.oid.hex;
                }
            }
            load_cancel = new GLib.Cancellable ();
            all_commits = new Gee.ArrayList<Commit> ();
            graph_rows = new Gee.ArrayList<GraphRow> ();
            index_by_oid = new Gee.HashMap<string, int> ();
            recyclable_oids = new Gee.HashSet<string> ();
            layout = new GraphLayout ();
            max_lanes = 1;
            commit_count = 0;
            working_tree_lane = 0;
            working_tree_parent_oid = null;
            if (has_working_tree_row && scope_path == null) {
                Oid? wt_parent = (
                    session.head != null
                    && session.head.oid != null
                    && !session.head.unborn
                    && !is_head_branch_hidden ()
                ) ? session.head.oid : null;
                prepend_working_tree_placeholder (wt_parent);
            }
            apply_filter ();
            needs_selection_restore = true;
            run_log.begin (load_cancel);
        }

        private async void run_log (GLib.Cancellable cancel) {
            loading = true;
            var q = new LogQuery ();
            q.order = settings.log_order;
            if (reflog_ref != null && reflog_ref != "") {
                q.walk_reflogs = true;
                q.revisions.add (reflog_ref);
            } else {
                build_revisions (q);
                if (scope_path != null) {
                    q.paths.add (scope_path);
                    q.follow = follow;
                }
            }
            try {
                if (has_working_tree_row && scope_path != null && reflog_ref == null) {
                    Oid? wt_parent = yield resolve_working_tree_parent (cancel);
                    if (cancel.is_cancelled ()) {
                        return;
                    }
                    prepend_working_tree_placeholder (wt_parent);
                    apply_filter ();
                }
                if (show_recyclable && reflog_ref == null) {
                    recyclable_oids = yield session.backend.recyclable_commits (session.info, cancel);
                    foreach (string hex in recyclable_oids) {
                        q.extra_revisions.add (hex);
                    }
                }
                yield session.backend.log (session.info, q, this, cancel);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                }
            }
            if (!cancel.is_cancelled ()) {
                loading = false;
                restore_selection ();
                rows_changed ();
            }
        }

        /* Default walk (all branches, remotes, tags, HEAD) unless some local branches are hidden. */
        private void build_revisions (LogQuery q) {
            if (hidden_branches.size == 0 || session.refs == null) {
                return;
            }
            foreach (var r in session.refs) {
                if (r.kind == RefKind.LOCAL_BRANCH && hidden_branches.contains (r.full_name)) {
                    continue;
                }
                if (r.kind == RefKind.LOCAL_BRANCH || r.kind == RefKind.REMOTE_BRANCH || r.kind == RefKind.TAG) {
                    q.revisions.add (r.full_name);
                }
            }
            if (session.head != null && session.head.detached && session.head.oid != null) {
                q.revisions.add (session.head.oid.hex);
            }
        }

        /** CommitSink: one streamed batch from `git log`. */
        public void commits (Gee.List<Commit> batch) {
            if (load_cancel == null || load_cancel.is_cancelled ()) {
                return;
            }
            bool is_reflog = (reflog_ref != null && reflog_ref != "");
            Gee.List<GraphRow>? rows = is_reflog ? null : layout.add (batch);
            int start = all_commits.size;
            for (int i = 0; i < batch.size; i++) {
                var c = batch.get (i);
                index_by_oid.set (c.oid.hex, start + i);
                all_commits.add (c);
                GraphRow g = (rows != null)
                    ? rows.get (i)
                    : new GraphRow (c.oid, 0, 0, {}, 1, false, true);
                graph_rows.add (g);
                if (g.lane_count > max_lanes) {
                    max_lanes = g.lane_count;
                }
            }
            commit_count = all_commits.size;
            int off = wt_offset ();
            if (filtered != null) {
                for (int i = start; i < all_commits.size; i++) {
                    if (matches (all_commits.get (i))) {
                        filtered.add (i + off);
                    }
                }
                row_count = filtered.size;
            } else {
                row_count = off + all_commits.size;
            }
            if (needs_selection_restore || selected_index < 0) {
                restore_selection ();
            }
            rows_changed ();
        }

        private void restore_selection () {
            int row = -1;
            if (keep_selected_is_wt && has_working_tree_row) {
                row = 0;
            } else if (keep_selected_oid != null) {
                row = row_of_oid (keep_selected_oid);
            }
            if (row < 0) {
                row = head_row ();
            }
            if (row < 0 && row_count > 0 && !loading) {
                row = 0;
            }
            if (row >= 0) {
                needs_selection_restore = false;
                if (row != selected_index) {
                    selected_index = row;
                } else if (selected_is_working_tree != is_working_tree_at (row)) {
                    update_selection_flags ();
                    notify_property ("selected-index");
                }
            } else if (!loading) {
                needs_selection_restore = false;
                if (selected_index >= row_count) {
                    selected_index = -1;
                }
            }
            if (!loading) {
                keep_selected_is_wt = false;
                keep_selected_oid = null;
            }
        }

        // ---- filter ----------------------------------------------------------------------------

        private string needle = "";

        private void on_filter_changed () {
            bool keep_wt = selected_is_working_tree;
            string? keep = selected_commit != null ? selected_commit.oid.hex : null;
            apply_filter ();
            if (keep_wt && has_working_tree_row) {
                selected_index = 0;
            } else {
                selected_index = keep != null ? row_of_oid (keep) : -1;
            }
            if (selected_index < 0 && row_count > 0) {
                selected_index = 0;
            }
            rows_changed ();
        }

        private void apply_filter () {
            needle = filter_text.strip ().casefold ();
            filter_active = needle != "";
            if (!filter_active) {
                filtered = null;
                row_count = wt_offset () + all_commits.size;
                return;
            }
            filtered = new Gee.ArrayList<int> ();
            int off = wt_offset ();
            if (off > 0) {
                filtered.add (0);
            }
            for (int i = 0; i < all_commits.size; i++) {
                if (matches (all_commits.get (i))) {
                    filtered.add (i + off);
                }
            }
            row_count = filtered.size;
        }

        private bool matches (Commit c) {
            return needle in c.subject.casefold ()
                || needle in c.author.name.casefold ()
                || c.oid.hex.has_prefix (needle);
        }
    }
}
