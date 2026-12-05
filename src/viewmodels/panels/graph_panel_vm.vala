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
        public string filter_text { get; set; default = ""; }
        public bool filter_active { get; private set; default = false; }
        public bool show_recyclable { get; set; default = false; }
        /** Scoped file log: only commits touching this path (null = whole repository). */
        public string? scope_path { get; construct; default = null; }
        /** With a scope: follow the file across renames (`git log --follow`). */
        public bool follow { get; set; default = false; }

        /** Rows were added or the row set was replaced (reload, filter). */
        public signal void rows_changed ();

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
        private uint reload_source = 0;

        public GraphPanelViewModel (RepositorySession session, SettingsService settings, string? scope_path = null) {
            Object (session: session, settings: settings, scope_path: scope_path);
        }

        construct {
            notify["filter-text"].connect (on_filter_changed);
            notify["follow"].connect (on_follow_changed);
            notify["show-recyclable"].connect (() => { reload (); });
            notify["selected-index"].connect (update_selection_flags);
            rows_changed.connect (update_selection_flags);
            index_refs ();
            reload ();
        }

        private void update_selection_flags () {
            var cm = selected_commit;
            has_selection = (cm != null);
            can_revert_selection = (cm != null && cm.parents.size <= 1);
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

        public Commit commit_at (int row) {
            return all_commits.get (commit_index (row));
        }

        public GraphRow graph_at (int row) {
            return graph_rows.get (commit_index (row));
        }

        public bool is_recyclable_at (int row) {
            if (!show_recyclable || row < 0 || row >= row_count) {
                return false;
            }
            return recyclable_oids.contains (commit_at (row).oid.hex);
        }

        private int commit_index (int row) {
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
            int idx = index_by_oid.get (hex);
            if (filtered == null) {
                return idx;
            }
            return filtered.index_of (idx);
        }

        /** Ref pills of a row as (label, kind) pairs; see RefPills. */
        public void pills_at (int row, out string[] labels, out string[] kinds) {
            ref_pills.pills_for (commit_at (row).oid, out labels, out kinds);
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
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            keep_selected_oid = selected_commit != null ? selected_commit.oid.hex : keep_selected_oid;
            load_cancel = new GLib.Cancellable ();
            all_commits = new Gee.ArrayList<Commit> ();
            graph_rows = new Gee.ArrayList<GraphRow> ();
            index_by_oid = new Gee.HashMap<string, int> ();
            recyclable_oids = new Gee.HashSet<string> ();
            layout = new GraphLayout ();
            max_lanes = 1;
            commit_count = 0;
            apply_filter ();
            run_log.begin (load_cancel);
        }

        private async void run_log (GLib.Cancellable cancel) {
            loading = true;
            var q = new LogQuery ();
            q.order = settings.log_order;
            build_revisions (q);
            if (scope_path != null) {
                q.paths.add (scope_path);
                q.follow = follow;
            }
            try {
                if (show_recyclable) {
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
            var rows = layout.add (batch);
            int start = all_commits.size;
            for (int i = 0; i < batch.size; i++) {
                var c = batch.get (i);
                index_by_oid.set (c.oid.hex, start + i);
                all_commits.add (c);
                var g = rows.get (i);
                graph_rows.add (g);
                if (g.lane_count > max_lanes) {
                    max_lanes = g.lane_count;
                }
            }
            commit_count = all_commits.size;
            if (filtered != null) {
                for (int i = start; i < all_commits.size; i++) {
                    if (matches (all_commits.get (i))) {
                        filtered.add (i);
                    }
                }
                row_count = filtered.size;
            } else {
                row_count = all_commits.size;
            }
            if (selected_index < 0) {
                restore_selection ();
            }
            rows_changed ();
        }

        private void restore_selection () {
            int row = -1;
            if (keep_selected_oid != null) {
                row = row_of_oid (keep_selected_oid);
            }
            if (row < 0) {
                row = head_row ();
            }
            if (row < 0 && row_count > 0 && !loading) {
                row = 0;
            }
            if (row >= 0 && row != selected_index) {
                selected_index = row;
            }
        }

        // ---- filter ----------------------------------------------------------------------------

        private string needle = "";

        private void on_filter_changed () {
            string? keep = selected_commit != null ? selected_commit.oid.hex : null;
            apply_filter ();
            selected_index = keep != null ? row_of_oid (keep) : -1;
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
                row_count = all_commits.size;
                return;
            }
            filtered = new Gee.ArrayList<int> ();
            for (int i = 0; i < all_commits.size; i++) {
                if (matches (all_commits.get (i))) {
                    filtered.add (i);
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
