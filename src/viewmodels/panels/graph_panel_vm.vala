using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum GoToCommitOutcome {
        FOUND,
        NOT_IN_HISTORY,
        CANCELLED
    }

    /** Answer of a graph ancestry question; UNKNOWN when the needed history is not loaded. */
    public enum Ancestry {
        YES,
        NO,
        UNKNOWN
    }

    /**
     * Commit graph of one repository. Streams `git log` (topological order) through GraphLayout
     * into compact {@link CommitStore} and {@link GraphRowStore} column arrays with natural pipe
     * backpressure, and exposes rows by index for a virtualised canvas.
     *
     * - Reloads when refs or HEAD change, keeping the selected commit if it still exists.
     * - Branch visibility: local branches hidden in the branches panel are left out of the walk.
     * - Text filter: case-insensitive match on subject, author or commit id; when no loaded row
     *   matches while paused, resumes streaming with progress + Cancel until a match or the end.
     */
    public class GraphPanelViewModel : RepositoryViewModel, CommitSink, RawCommitSink {
        public const int READ_AHEAD = 20000;
        private const int FILTER_SCROLL_AHEAD = 30;

        public SettingsService settings { get; construct; }

        /** Rows currently addressable (all commits, or the filter matches). */
        public int row_count { get; private set; default = 0; }
        /** Commits loaded so far (unfiltered). */
        public int commit_count { get; private set; default = 0; }
        /** Widest graph so far, in lanes (for the graph column width). */
        public int max_lanes { get; private set; default = 1; }
        public bool loading { get; private set; default = false; }
        public bool stream_paused { get; private set; default = false; }
        public bool stream_completed { get; private set; default = false; }
        public bool had_backpressure { get; private set; default = false; }
        public bool searching_unloaded { get; private set; default = false; }
        public string search_status_text { get; private set; default = ""; }
        public bool search_banner_visible { get; private set; default = false; }
        public bool can_search_all { get; private set; default = false; }
        public bool can_cancel_search { get; private set; default = false; }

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
        /** Pill colors changed (a worktree's color or branch); the rows themselves did not. */
        public signal void pills_changed ();
        /** Working tree / index status affecting the top row changed. */
        public signal void working_tree_changed ();

        private CommitStore store;
        private GraphRowStore graph_rows;
        private Gee.ArrayList<int>? filtered = null;
        private GraphLayout layout = new GraphLayout ();
        private RefPills ref_pills = new RefPills ();
        /* Which refs the walk starts from; null walks everything (git's usual walk). */
        private GraphRefFilter? ref_filter = null;
        /* Commit ids of the stashes this walk starts from: drawn with their base commit as only parent. */
        private Gee.HashSet<string> stash_tips = new Gee.HashSet<string> ();
        /* The "index on …" and "untracked files on …" commits of those stashes: left out of the rows. */
        private Gee.HashSet<string> stash_helpers = new Gee.HashSet<string> ();
        private Gee.Set<string> recyclable_oids = new Gee.HashSet<string> ();
        private GLib.Cancellable? load_cancel = null;
        private LogStream? log_stream = null;
        private int visible_end = 100;
        private bool load_all_requested = false;
        private string? target_oid_hex = null;
        private bool search_cancelled_by_user = false;
        private bool in_filter_change = false;
        private int filter_scroll_target = -1;
        private string[] tmp_parent_hexes = new string[16];

        private Gee.ArrayList<AsyncWaiter> load_all_waiters = new Gee.ArrayList<AsyncWaiter> ();
        private Gee.ArrayList<AsyncWaiter> search_waiters = new Gee.ArrayList<AsyncWaiter> ();

        /*
         * The Working Tree row sits right above its parent commit (HEAD, or the newest scoped
         * commit), so it is clear which branch a commit goes to. It is laid out in the stream
         * just before that commit arrives: wt_model is its model index once placed (-1 before),
         * wt_pending says it still waits for its parent, wt_filtered that `filtered` holds it.
         */
        private int wt_model = -1;
        private bool wt_pending = false;
        private bool wt_filtered = false;

        private string? keep_selected_oid = null;
        private bool keep_selected_is_wt = false;
        private bool needs_selection_restore = false;
        private uint reload_source = 0;
        private bool pending_capture_selection = true;
        private Gee.HashSet<int> selected_row_set = new Gee.HashSet<int> ();
        private int anchor_index = -1;
        private bool keep_multi_set = false;

        private class AsyncWaiter : GLib.Object {
            private GLib.SourceFunc? cb = null;
            private bool done = false;

            public async void wait_async () {
                if (done) {
                    return;
                }
                cb = wait_async.callback;
                yield;
            }

            public void resolve () {
                if (done) {
                    return;
                }
                done = true;
                if (cb != null) {
                    var fn = (owned) cb;
                    cb = null;
                    fn ();
                }
            }
        }

        /** The ref filter of the first walk (set_ref_filter replaces it), so the graph loads once. */
        public GraphRefFilter? initial_ref_filter { get; construct; default = null; }

        public GraphPanelViewModel (
            RepositorySession session,
            SettingsService settings,
            string? scope_path = null,
            string? reflog_ref = null,
            GraphRefFilter? ref_filter = null
        ) {
            Object (
                session: session,
                settings: settings,
                scope_path: scope_path,
                reflog_ref: reflog_ref,
                initial_ref_filter: ref_filter
            );
        }

        construct {
            bool sha256 = (session.info.object_format == "sha256");
            store = new CommitStore (sha256);
            graph_rows = new GraphRowStore ();
            clear_row_caches ();
            working_tree_oid_hex = string.nfill (sha256 ? 64 : 40, '0');
            notify["filter-text"].connect (on_filter_changed);
            notify["follow"].connect (on_follow_changed);
            notify["show-recyclable"].connect (() => { reload (); });
            notify["selected-index"].connect (on_selected_index_changed);
            rows_changed.connect (update_selection_flags);
            recompute_status_counts ();
            index_refs ();
            ref_pills.apply_worktrees (session.worktrees);
            session.worktrees.changed.connect (on_worktrees_changed);
            session.worktrees.start ();
            if (initial_ref_filter != null) {
                ref_filter = initial_ref_filter;
                ref_filter.changed.connect (on_ref_filter_changed);
                show_recyclable = ref_filter.recyclable_visible;
            }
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
            foreach (int r in selected_row_set) {
                if (r < 0 || r >= row_count) {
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
            var rows_desc = new Gee.ArrayList<int> ();
            foreach (int r in selected_row_set) {
                if (r >= 0 && r < row_count) {
                    rows_desc.add (r);
                }
            }
            rows_desc.sort ((a, b) => b - a);
            var res = new Gee.ArrayList<Commit> ();
            foreach (int r in rows_desc) {
                var cm = commit_at (r);
                if (cm != null) {
                    res.add (cm);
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
            int wt_row = working_tree_row ();
            if (wt_row >= 0) {
                selected_row_set.remove (wt_row);
            }
            keep_multi_set = true;
            if (selected_row_set.contains (row)) {
                selected_row_set.remove (row);
                int fallback = -1;
                foreach (int r in selected_row_set) {
                    if (r >= 0 && r < row_count && (fallback < 0 || r < fallback)) {
                        fallback = r;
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
            resolve_waiters (load_all_waiters);
            resolve_waiters (search_waiters);
            if (ref_filter != null) {
                ref_filter.changed.disconnect (on_ref_filter_changed);
                ref_filter = null;
            }
            session.worktrees.changed.disconnect (on_worktrees_changed);
            base.dispose_vm ();
        }

        private void on_worktrees_changed () {
            if (ref_pills.apply_worktrees (session.worktrees)) {
                pills_changed ();
            }
        }

        protected override void on_stashes_changed () {
            // Shown stashes are tips of the walk: a new or dropped stash changes the graph.
            if (ref_filter != null
                && (ref_filter.stashes_default || ref_filter.exception_count (GraphRefFilter.STASH) > 0)) {
                schedule_reload ();
            }
        }

        // ---- backpressure & streaming ----------------------------------------------------------

        public void set_visible_end (int end) {
            if (end > visible_end) {
                visible_end = end;
            }
            if (!in_filter_change && filter_active && stream_paused && !stream_completed
                && end + FILTER_SCROLL_AHEAD >= row_count) {
                searching_unloaded = true;
                filter_scroll_target = (filtered != null) ? filtered.size : 0;
                /* TRANSLATORS: %d is loaded commit count scanned so far while searching filtered history. */
                search_status_text = _("Searching… (%d commits scanned)").printf (commit_count);
                update_search_banner ();
                resume_stream ();
                return;
            }
            if (stream_paused && should_read_more ()) {
                resume_stream ();
            }
        }

        private bool should_read_more () {
            if (load_all_requested || searching_unloaded || target_oid_hex != null || wt_pending) {
                return true;
            }
            if (filter_active) {
                return false;
            }
            return store.count < visible_end + READ_AHEAD;
        }

        private void resume_stream () {
            if (log_stream != null && log_stream.paused) {
                stream_paused = false;
                log_stream.resume ();
            }
        }

        private void pause_if_needed () {
            if (log_stream == null || !loading) {
                return;
            }
            if (!should_read_more () && !log_stream.paused) {
                log_stream.pause ();
                stream_paused = true;
                had_backpressure = true;
            }
            update_search_banner ();
        }

        private void update_search_banner () {
            if (searching_unloaded) {
                search_banner_visible = true;
                can_search_all = false;
                can_cancel_search = true;
            } else if (filter_active && stream_paused && !stream_completed) {
                int matches = (filtered != null) ? int.max (0, filtered.size - (wt_filtered ? 1 : 0)) : 0;
                /* TRANSLATORS: First %d is matching commits found so far; second %d is loaded commits scanned before pausing. */
                search_status_text = ngettext (
                    "%d match in the first %d commits",
                    "%d matches in the first %d commits",
                    (ulong) matches
                ).printf (matches, commit_count);
                search_banner_visible = true;
                can_search_all = true;
                can_cancel_search = false;
            } else {
                search_banner_visible = false;
                can_search_all = false;
                can_cancel_search = false;
                search_status_text = "";
            }
        }

        public void search_all_filtered () {
            if (!filter_active || stream_completed || !loading) {
                return;
            }
            load_all_requested = true;
            searching_unloaded = true;
            filter_scroll_target = -1;
            search_status_text = _("Searching… (%d commits scanned)").printf (commit_count);
            update_search_banner ();
            resume_stream ();
            rows_changed ();
        }

        public void cancel_search () {
            bool changed = searching_unloaded || target_oid_hex != null;
            if (changed) {
                search_cancelled_by_user = true;
            }
            searching_unloaded = false;
            target_oid_hex = null;
            filter_scroll_target = -1;
            if (filter_active) {
                load_all_requested = false;
            }
            if (changed) {
                resolve_waiters (search_waiters);
                pause_if_needed ();
                update_search_banner ();
                rows_changed ();
            }
        }

        /* Test hook: loads the whole history at once (used by the scale tests). */
        public async void load_all_async (GLib.Cancellable? c = null) {
            load_all_requested = true;
            resume_stream ();
            if (!loading) {
                return;
            }
            var w = new AsyncWaiter ();
            load_all_waiters.add (w);
            ulong cid = 0;
            if (c != null) {
                cid = c.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        w.resolve ();
                        return GLib.Source.REMOVE;
                    });
                });
                if (c.is_cancelled ()) {
                    w.resolve ();
                }
            }
            yield w.wait_async ();
            if (c != null && cid != 0) {
                c.disconnect (cid);
            }
            load_all_waiters.remove (w);
        }

        public async GoToCommitOutcome go_to_commit_async (Oid oid, GLib.Cancellable? c = null) {
            if (filter_active) {
                int loaded_idx = store.index_of_hex (oid.hex);
                if (loaded_idx >= 0) {
                    filter_text = "";
                }
            }
            int existing = row_of_oid (oid.hex);
            if (existing >= 0) {
                select_single (existing);
                return GoToCommitOutcome.FOUND;
            }
            if (!loading && stream_completed) {
                return GoToCommitOutcome.NOT_IN_HISTORY;
            }

            try {
                string[]? tips = active_walk_tips ();
                if (tips == null) {
                    return GoToCommitOutcome.NOT_IN_HISTORY;
                }
                bool reachable = yield session.backend.is_ancestor_of_any (
                    session.info, oid, tips, c
                );
                if (!reachable) {
                    return GoToCommitOutcome.NOT_IN_HISTORY;
                }
            } catch (GLib.IOError.CANCELLED e) {
                return GoToCommitOutcome.CANCELLED;
            } catch (GLib.Error e) {
                // Fall back to scanning if ancestor check errored.
            }

            if (c != null && c.is_cancelled ()) {
                return GoToCommitOutcome.CANCELLED;
            }

            existing = row_of_oid (oid.hex);
            if (existing >= 0) {
                select_single (existing);
                return GoToCommitOutcome.FOUND;
            }
            if (!loading) {
                return GoToCommitOutcome.NOT_IN_HISTORY;
            }

            target_oid_hex = oid.hex;
            search_cancelled_by_user = false;
            searching_unloaded = true;
            /* TRANSLATORS: %s is short commit OID, %d is loaded commit count while searching. */
            search_status_text = _("Finding %s… (%d commits loaded)").printf (oid.short_hex (8), commit_count);
            update_search_banner ();
            resume_stream ();
            rows_changed ();

            var w = new AsyncWaiter ();
            search_waiters.add (w);
            ulong cid = 0;
            if (c != null) {
                cid = c.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        if (target_oid_hex == oid.hex) {
                            cancel_search ();
                        }
                        w.resolve ();
                        return GLib.Source.REMOVE;
                    });
                });
                if (c.is_cancelled ()) {
                    cancel_search ();
                    w.resolve ();
                }
            }
            yield w.wait_async ();
            if (c != null && cid != 0) {
                c.disconnect (cid);
            }
            search_waiters.remove (w);

            if ((c != null && c.is_cancelled ()) || search_cancelled_by_user) {
                return GoToCommitOutcome.CANCELLED;
            }
            int found = row_of_oid (oid.hex);
            if (found >= 0) {
                select_single (found);
                return GoToCommitOutcome.FOUND;
            }
            return GoToCommitOutcome.NOT_IN_HISTORY;
        }

        /* The walk's tips, {} for every ref, null when nothing is walked. */
        private string[]? active_walk_tips () {
            var q = new LogQuery ();
            build_revisions (q);
            var sel = q.selection;
            if (sel == null || session.refs == null) {
                return {};
            }
            var tips = new Gee.ArrayList<string> ();
            foreach (var r in session.refs) {
                bool take = (sel.branches && r.kind == RefKind.LOCAL_BRANCH)
                    || (sel.tags && r.kind == RefKind.TAG)
                    || (r.kind == RefKind.REMOTE_BRANCH && r.remote_name != null && sel.remotes.contains (r.remote_name));
                if (take) {
                    tips.add (r.full_name);
                }
            }
            if (sel.head && session.head != null && session.head.oid != null && !session.head.unborn) {
                tips.add (session.head.oid.hex);
            }
            tips.add_all (sel.tips);
            return tips.size > 0 ? tips.to_array () : null;
        }

        private static void resolve_waiters (Gee.ArrayList<AsyncWaiter> list) {
            if (list.size == 0) {
                return;
            }
            var copy = new Gee.ArrayList<AsyncWaiter> ();
            copy.add_all (list);
            list.clear ();
            foreach (var w in copy) {
                w.resolve ();
            }
        }

        // ---- rows ------------------------------------------------------------------------------

        /* Store index of the commit at model index `m` (not the Working Tree row's). */
        private int store_of_model (int m) {
            return (wt_model >= 0 && m > wt_model) ? m - 1 : m;
        }

        private int model_of_store (int idx) {
            return (wt_model >= 0 && idx >= wt_model) ? idx + 1 : idx;
        }

        /* Row showing model index `m`, or -1 when the filter hides it. */
        private int row_of_model (int m) {
            if (filtered == null) {
                return m;
            }
            int lo = 0;
            int hi = filtered.size - 1;
            while (lo <= hi) {
                int mid = (lo + hi) / 2;
                int v = filtered.get (mid);
                if (v == m) {
                    return mid;
                } else if (v < m) {
                    lo = mid + 1;
                } else {
                    hi = mid - 1;
                }
            }
            return -1;
        }

        public bool is_working_tree_at (int row) {
            if (wt_model < 0 || row < 0 || row >= row_count) {
                return false;
            }
            return model_index (row) == wt_model;
        }

        /** Row of the Working Tree node (right above its parent commit), or -1 while it is not shown. */
        public int working_tree_row () {
            if (wt_model < 0) {
                return -1;
            }
            int row = row_of_model (wt_model);
            return (row >= 0 && row < row_count) ? row : -1;
        }

        /** Row of the Working Tree node's parent commit (HEAD, or newest scoped commit), or -1. */
        public int working_tree_target_row () {
            if (!has_working_tree_row || working_tree_parent_oid == null) {
                return -1;
            }
            return row_of_oid (working_tree_parent_oid.hex);
        }

        private Commit?[] commit_cache = new Commit?[64];
        private int[] commit_cache_idx = new int[64];
        private GraphRow?[] graph_cache = new GraphRow?[64];
        private int[] graph_cache_idx = new int[64];

        private void clear_row_caches () {
            for (int i = 0; i < 64; i++) {
                commit_cache[i] = null;
                commit_cache_idx[i] = -1;
                graph_cache[i] = null;
                graph_cache_idx[i] = -1;
            }
        }

        public Commit? commit_at (int row) {
            if (is_working_tree_at (row)) {
                return null;
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                return null;
            }
            int slot = idx & 63;
            if (commit_cache_idx[slot] == idx && commit_cache[slot] != null) {
                return commit_cache[slot];
            }
            var c = store.commit_at (idx);
            commit_cache_idx[slot] = idx;
            commit_cache[slot] = c;
            return c;
        }

        public GraphRow graph_at (int row) {
            int m = model_index (row);
            int slot = m & 63;
            if (graph_cache_idx[slot] == m && graph_cache[slot] != null) {
                return graph_cache[slot];
            }
            GraphRow g;
            if (wt_model >= 0 && m == wt_model) {
                g = graph_rows.row_at (m, Oid (working_tree_oid_hex));
            } else {
                g = graph_rows.row_at (m, store.oid_at (store_of_model (m)));
            }
            graph_cache_idx[slot] = m;
            graph_cache[slot] = g;
            return g;
        }

        public bool is_recyclable_at (int row) {
            if (!show_recyclable || row < 0 || row >= row_count || is_working_tree_at (row)) {
                return false;
            }
            int c_idx = store_of_model (model_index (row));
            if (c_idx < 0 || c_idx >= store.count) {
                return false;
            }
            return recyclable_oids.contains (store.oid_hex_at (c_idx));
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
            int idx = store.index_of_hex (hex);
            if (idx < 0) {
                return -1;
            }
            return row_of_model (model_of_store (idx));
        }

        /**
         * Loaded commits that have `oid` as a parent, newest first. The store keeps children
         * before their parents, so only the rows above `oid` are scanned. Children outside the
         * walked refs (a ref filter) are not known here.
         */
        public Gee.List<Oid?> children_of (Oid oid) {
            var list = new Gee.ArrayList<Oid?> ((Gee.EqualDataFunc<Oid?>) Oid.equal);
            int target = store.index_of_hex (oid.hex);
            for (int i = 0; i < target; i++) {
                int n = store.parent_count_at (i);
                for (int p = 0; p < n; p++) {
                    if (store.parent_index_at (i, p) == target) {
                        list.add (store.oid_at (i));
                        break;
                    }
                }
            }
            return list;
        }

        /** Ref pills of a row as (label, kind) pairs; see RefPills. */
        public void pills_at (int row, out string[] labels, out string[] kinds) {
            string[] colors;
            pills_with_colors_at (row, out labels, out kinds, out colors);
        }

        /**
         * Ref pills of a row with their worktree colors: a branch open in another worktree has
         * that worktree's color, the checked-out branch this one's (with several worktrees).
         */
        public void pills_with_colors_at (int row, out string[] labels, out string[] kinds, out string[] colors) {
            if (is_working_tree_at (row)) {
                labels = {};
                kinds = {};
                colors = {};
                return;
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                labels = {};
                kinds = {};
                colors = {};
                return;
            }
            Oid oid = store.oid_at (idx);
            string[] ref_labels;
            string[] ref_kinds;
            string[] ref_targets;
            string[] ref_colors;
            ref_pills.pills_with_targets_for (oid, out ref_labels, out ref_kinds, out ref_targets, out ref_colors);
            string? sel = store.reflog_selector_at (idx);
            if (reflog_ref != null && reflog_ref != "" && sel != null && sel != "") {
                labels = new string[ref_labels.length + 1];
                kinds = new string[ref_kinds.length + 1];
                colors = new string[ref_colors.length + 1];
                labels[0] = sel;
                kinds[0] = "remote";
                colors[0] = "";
                for (int i = 0; i < ref_labels.length; i++) {
                    labels[i + 1] = ref_labels[i];
                    kinds[i + 1] = ref_kinds[i];
                    colors[i + 1] = ref_colors[i];
                }
            } else {
                labels = ref_labels;
                kinds = ref_kinds;
                colors = ref_colors;
            }
        }

        /** The tooltip of pill `pill` of `row`: where its branch is checked out, or null. */
        public string? pill_tooltip (int row, int pill) {
            if (is_working_tree_at (row)) {
                return null;
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                return null;
            }
            string[] labels;
            string[] kinds;
            string[] targets;
            string[] colors;
            ref_pills.pills_with_targets_for (store.oid_at (idx), out labels, out kinds, out targets, out colors);
            string? sel = store.reflog_selector_at (idx);
            if (reflog_ref != null && reflog_ref != "" && sel != null && sel != "") {
                pill--;   // pills_at puts the reflog selector first
            }
            if (pill < 0 || pill >= kinds.length || colors[pill] == "") {
                return null;
            }
            string tip = ref_pills.worktree_tooltip (kinds[pill], targets[pill]);
            return tip != "" ? tip : null;
        }

        /** The name of the tag shown as pill `pill` of `row`, or null when that pill is not a tag. */
        public string? pill_tag_name (int row, int pill) {
            if (is_working_tree_at (row)) {
                return null;
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                return null;
            }
            string[] labels;
            string[] kinds;
            ref_pills.pills_for (store.oid_at (idx), out labels, out kinds);
            string? sel = store.reflog_selector_at (idx);
            if (reflog_ref != null && reflog_ref != "" && sel != null && sel != "") {
                pill--;   // pills_at puts the reflog selector first
            }
            if (pill < 0 || pill >= kinds.length || kinds[pill] != "tag") {
                return null;
            }
            return labels[pill];
        }

        /**
         * The repository action a double-click on pill `pill` of `row` runs, with its string
         * target, matching what activating the ref in the Branches panel does: a local branch
         * switches to it, a remote branch switches to / creates its tracking branch, a tag checks
         * out its commit. The checked-out branch, review refs and reflog selectors give false.
         */
        public bool pill_switch_action (int row, int pill, out string action, out string target) {
            action = "";
            target = "";
            if (is_working_tree_at (row)) {
                return false;
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                return false;
            }
            string[] labels;
            string[] kinds;
            string[] targets;
            string[] colors;
            ref_pills.pills_with_targets_for (store.oid_at (idx), out labels, out kinds, out targets, out colors);
            string? sel = store.reflog_selector_at (idx);
            if (reflog_ref != null && reflog_ref != "" && sel != null && sel != "") {
                pill--;   // pills_at puts the reflog selector first
            }
            if (pill < 0 || pill >= kinds.length || targets[pill] == "") {
                return false;
            }
            switch (kinds[pill]) {
                case "local":
                    action = "repo.switch_branch";
                    break;
                case "remote":
                    action = "repo.switch_remote";
                    break;
                case "tag":
                    action = "repo.checkout_commit";
                    break;
                default:
                    return false;
            }
            target = targets[pill];
            return true;
        }

        // ---- ancestry (commit menu) --------------------------------------------------------------

        /** Store index of the commit at `row`, or -1 for the Working Tree row / out of range. */
        private int store_index_of_row (int row) {
            if (row < 0 || row >= row_count || is_working_tree_at (row)) {
                return -1;
            }
            int idx = store_of_model (model_index (row));
            return (idx >= 0 && idx < store.count) ? idx : -1;
        }

        /**
         * Whether commit `target` is reachable from any of `sources` (store indices) through the
         * loaded parent links, the commit itself included. The store keeps parents after their
         * children, so a walk never needs to go past `target`'s index. UNKNOWN when a walk
         * reached a parent that is not loaded before finding `target`.
         */
        private Ancestry reaches (int[] sources, int target) {
            if (target < 0) {
                return Ancestry.UNKNOWN;
            }
            var seen = new Gee.HashSet<int> ();
            var stack = new Gee.ArrayList<int> ();
            foreach (int s in sources) {
                if (s == target) {
                    return Ancestry.YES;
                }
                if (s >= 0 && s < target && seen.add (s)) {
                    stack.add (s);
                }
            }
            bool incomplete = false;
            while (stack.size > 0) {
                int i = stack.remove_at (stack.size - 1);
                int n = store.parent_count_at (i);
                for (int p = 0; p < n; p++) {
                    int pi = store.parent_index_at (i, p);
                    if (pi < 0) {
                        incomplete = true;
                    } else if (pi == target) {
                        return Ancestry.YES;
                    } else if (pi < target && seen.add (pi)) {
                        stack.add (pi);
                    }
                }
            }
            return incomplete ? Ancestry.UNKNOWN : Ancestry.NO;
        }

        private int head_store_index () {
            if (session.head == null || session.head.oid == null) {
                return -1;
            }
            return store.index_of_hex (session.head.oid.hex);
        }

        /** Whether the commit at `row` is HEAD or an ancestor of HEAD. */
        public Ancestry is_ancestor_of_head (int row) {
            int idx = store_index_of_row (row);
            int head = head_store_index ();
            if (idx < 0 || head < 0) {
                return Ancestry.UNKNOWN;
            }
            return reaches ({ head }, idx);
        }

        /** Whether HEAD is the commit at `row` or one of its ancestors (a fast-forward is possible). */
        public Ancestry head_is_ancestor_of (int row) {
            int idx = store_index_of_row (row);
            int head = head_store_index ();
            if (idx < 0 || head < 0) {
                return Ancestry.UNKNOWN;
            }
            return reaches ({ idx }, head);
        }

        /** Whether the commit at `row` is reachable from the tip of ref `full_name`. */
        public Ancestry reachable_from_ref (int row, string full_name) {
            int idx = store_index_of_row (row);
            if (idx < 0 || session.refs == null) {
                return Ancestry.UNKNOWN;
            }
            foreach (var r in session.refs) {
                if (r.full_name == full_name) {
                    int tip = store.index_of_hex (r.peeled.hex);
                    return tip < 0 ? Ancestry.UNKNOWN : reaches ({ tip }, idx);
                }
            }
            return Ancestry.UNKNOWN;
        }

        /** Whether the commit at `row` is on any remote-tracking branch (rewriting it needs a force push). */
        public bool is_published (int row) {
            int idx = store_index_of_row (row);
            if (idx < 0 || session.refs == null) {
                return false;
            }
            var tips = new Gee.ArrayList<int> ();
            foreach (var r in session.refs) {
                if (r.kind == RefKind.REMOTE_BRANCH && r.symref_target == null) {
                    int tip = store.index_of_hex (r.peeled.hex);
                    if (tip >= 0) {
                        tips.add (tip);
                    }
                }
            }
            return tips.size > 0 && reaches (tips.to_array (), idx) == Ancestry.YES;
        }

        /** The checked-out local branch, or null when HEAD is detached or unborn. */
        public Ref? head_branch_ref () {
            if (session.head == null || session.head.detached || session.head.branch == null || session.refs == null) {
                return null;
            }
            foreach (var r in session.refs) {
                if (r.kind == RefKind.LOCAL_BRANCH && (r.is_head || r.short_name == session.head.branch)) {
                    return r;
                }
            }
            return null;
        }

        /**
         * True when the selected commits (two or more) form one first-parent chain with no merge
         * commits: each one's first parent is the next older selected commit.
         */
        public bool selection_is_linear_chain () {
            var commits = selected_commits_oldest_first ();
            if (commits.size < 2) {
                return false;
            }
            for (int i = 0; i < commits.size; i++) {
                var c = commits.get (i);
                if (c.parents.size > 1) {
                    return false;
                }
                if (i > 0 && (c.parents.size == 0 || !Oid.equal (c.parents.get (0), commits.get (i - 1).oid))) {
                    return false;
                }
            }
            return true;
        }

        /**
         * The friendliest name for the commit at `row` as a merge/rebase target: a local branch,
         * else a remote branch, else a tag, else the full commit id.
         */
        public string best_ref_name_at (int row) {
            var cm = commit_at (row);
            if (cm == null) {
                return "";
            }
            string? remote = null;
            string? tag = null;
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (!Oid.equal (r.peeled, cm.oid)) {
                        continue;
                    }
                    if (r.kind == RefKind.LOCAL_BRANCH) {
                        return r.short_name;
                    } else if (r.kind == RefKind.REMOTE_BRANCH && r.symref_target == null && remote == null) {
                        remote = r.short_name;
                    } else if (r.kind == RefKind.TAG && tag == null) {
                        tag = r.short_name;
                    }
                }
            }
            return remote ?? tag ?? cm.oid.hex;
        }

        public string row_display_subject (int row) {
            if (is_working_tree_at (row)) {
                return "";
            }
            int idx = store_of_model (model_index (row));
            if (idx < 0 || idx >= store.count) {
                return "";
            }
            string? rmsg = store.reflog_message_at (idx);
            if (reflog_ref != null && reflog_ref != "" && rmsg != null && rmsg != "") {
                return rmsg;
            }
            return store.subject_at (idx);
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

        /** Which refs the graph walks (null: all of them); the graph reloads when it changes. */
        public void set_ref_filter (GraphRefFilter? filter) {
            if (ref_filter == filter) {
                return;
            }
            if (ref_filter != null) {
                ref_filter.changed.disconnect (on_ref_filter_changed);
            }
            ref_filter = filter;
            if (ref_filter != null) {
                ref_filter.changed.connect (on_ref_filter_changed);
            }
            schedule_reload ();
        }

        private void on_ref_filter_changed () {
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
            // Capture selection BEFORE recompute_status_counts () flips has_working_tree_row.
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
            pending_capture_selection = false;
            loading = true;
            schedule_reload ();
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
            working_tree_label = changed > 0 ? _("Working Tree/Index (%u changed)").printf (changed) : "";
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
            return ref_filter != null && !ref_filter.walks_head (session.head);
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

        /*
         * Sets up the Working Tree row before the walk: with no parent it goes at the top now,
         * else it waits for its parent commit and is placed right above it (place_working_tree).
         */
        private void queue_working_tree (Oid? parent) {
            working_tree_parent_oid = parent;
            if (parent == null) {
                place_working_tree ();
            } else {
                wt_pending = true;
            }
        }

        /* Lays out the Working Tree row as the next row of the stream. */
        private void place_working_tree () {
            wt_pending = false;
            var parents = new Gee.ArrayList<Oid?> ();
            if (working_tree_parent_oid != null) {
                parents.add (working_tree_parent_oid);
            }
            var sig = new Signature ("Working Tree", "", new GLib.DateTime.now_utc ());
            var placeholder = new Commit (Oid (working_tree_oid_hex), parents, sig, sig, working_tree_label);
            var g = layout.add_one (placeholder);
            wt_model = graph_rows.count;
            graph_rows.append_graph_row (g);
            working_tree_lane = g.lane;
            if (g.lane_count > max_lanes) {
                max_lanes = g.lane_count;
            }
        }

        private inline void maybe_place_working_tree (string oid_hex) {
            if (wt_pending && oid_hex == working_tree_parent_oid.hex) {
                place_working_tree ();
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
            bool capture = pending_capture_selection;
            pending_capture_selection = true;
            reload_internal (capture);
            return GLib.Source.REMOVE;
        }

        private void index_refs () {
            ref_pills.index (session.refs);
        }

        public void reload () {
            reload_internal (true);
        }

        private void reload_internal (bool capture_selection) {
            pending_capture_selection = true;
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
            log_stream = new LogStream ();
            stream_paused = false;
            stream_completed = false;
            had_backpressure = false;
            searching_unloaded = false;
            search_status_text = "";
            target_oid_hex = null;
            load_all_requested = false;
            resolve_waiters (load_all_waiters);
            resolve_waiters (search_waiters);

            bool sha256 = (session.info.object_format == "sha256");
            store = new CommitStore (sha256);
            graph_rows = new GraphRowStore ();
            clear_row_caches ();
            recyclable_oids = new Gee.HashSet<string> ();
            layout = new GraphLayout ();
            max_lanes = 1;
            commit_count = 0;
            working_tree_lane = 0;
            working_tree_parent_oid = null;
            wt_model = -1;
            wt_pending = false;
            if (has_working_tree_row && scope_path == null) {
                Oid? wt_parent = (
                    session.head != null
                    && session.head.oid != null
                    && !session.head.unborn
                    && !is_head_branch_hidden ()
                ) ? session.head.oid : null;
                queue_working_tree (wt_parent);
            }
            apply_filter ();
            needs_selection_restore = true;
            run_log.begin (load_cancel, log_stream);
        }

        private async void run_log (GLib.Cancellable cancel, LogStream stream_ctl) {
            loading = true;
            var q = new LogQuery ();
            q.order = settings.log_order;
            if (reflog_ref != null && reflog_ref != "") {
                q.walk_reflogs = true;
                q.revisions.add (reflog_ref);
            } else {
                build_revisions (q);
                stash_tips.clear ();
                stash_helpers.clear ();
                if (q.selection != null && session.stashes != null) {
                    foreach (var st in session.stashes) {
                        if (q.selection.tips.contains (st.oid.hex)) {
                            stash_tips.add (st.oid.hex);
                        }
                    }
                }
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
                    queue_working_tree (wt_parent);
                    apply_filter ();
                }
                if (show_recyclable && reflog_ref == null) {
                    recyclable_oids = yield session.backend.recyclable_commits (session.info, cancel);
                    foreach (string hex in recyclable_oids) {
                        q.extra_revisions.add (hex);
                    }
                }
                yield session.backend.log_stream (session.info, q, this, stream_ctl, cancel);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                }
            }
            if (!cancel.is_cancelled ()) {
                if (wt_pending) {
                    // The parent never came: show the row at the end rather than not at all.
                    working_tree_parent_oid = null;
                    place_working_tree ();
                    apply_filter ();
                }
                loading = false;
                stream_paused = false;
                stream_completed = true;
                searching_unloaded = false;
                filter_scroll_target = -1;
                target_oid_hex = null;
                update_search_banner ();
                restore_selection ();
                resolve_waiters (load_all_waiters);
                resolve_waiters (search_waiters);
                rows_changed ();
            }
        }

        /* git's usual walk (all branches, remotes, tags, HEAD) unless the ref filter narrows it. */
        private void build_revisions (LogQuery q) {
            if (ref_filter == null || session.refs == null) {
                return;
            }
            q.selection = ref_filter.selection_for (session.refs, session.stashes);
        }

        /** RawCommitSink fast path: consumes raw NUL fields straight into CommitStore + GraphRowStore. */
        public void raw_commit_records (string[] records, int start, int count, int stride) throws GitError {
            if (load_cancel == null || load_cancel.is_cancelled ()) {
                return;
            }
            bool is_reflog = (reflog_ref != null && reflog_ref != "");
            int prev_count = store.count;
            bool stashes = !is_reflog && stash_tips.size > 0;
            for (int pos = start; pos < start + count; pos += stride) {
                if (stashes && stash_helpers.contains (records[pos])) {
                    continue;
                }
                if (wt_pending) {
                    maybe_place_working_tree (records[pos]);
                }
                int c_idx = store.append_raw_fields (records, pos, stride);
                if (is_reflog) {
                    graph_rows.append_raw (0, 0, 1, false, true, {}, 0);
                } else {
                    int n_p = store.parent_count_at (c_idx);
                    if (n_p > tmp_parent_hexes.length) {
                        tmp_parent_hexes.resize (n_p);
                    }
                    for (int p = 0; p < n_p; p++) {
                        tmp_parent_hexes[p] = store.parent_hex_at (c_idx, p);
                    }
                    // A stash joins its base commit only; its helper commits (topo order: they come later) are skipped.
                    if (stashes && n_p > 1 && stash_tips.contains (records[pos])) {
                        for (int p = 1; p < n_p; p++) {
                            stash_helpers.add (tmp_parent_hexes[p]);
                        }
                        n_p = 1;
                    }
                    int lane;
                    int col;
                    int lc;
                    bool is_m;
                    bool is_r;
                    unowned GraphEdge[] edges;
                    int n_e;
                    layout.process_raw (
                        store.oid_hex_at (c_idx), tmp_parent_hexes, n_p,
                        out lane, out col, out lc, out is_m, out is_r, out edges, out n_e
                    );
                    graph_rows.append_raw (lane, col, lc, is_m, is_r, edges, n_e);
                    if (lc > max_lanes) {
                        max_lanes = lc;
                    }
                }
            }
            on_commits_appended (prev_count);
        }

        /** CommitSink: one streamed batch from the backend / tests. */
        public void commits (Gee.List<Commit> in_batch) {
            if (load_cancel == null || load_cancel.is_cancelled ()) {
                return;
            }
            bool is_reflog = (reflog_ref != null && reflog_ref != "");
            Gee.List<Commit> batch = (!is_reflog && stash_tips.size > 0) ? without_stash_helpers (in_batch) : in_batch;
            int prev_count = store.count;
            for (int i = 0; i < batch.size; i++) {
                var c = batch.get (i);
                if (wt_pending) {
                    maybe_place_working_tree (c.oid.hex);
                }
                store.append_commit (c);
                if (!is_reflog) {
                    var g = layout.add_one (c);
                    graph_rows.append_graph_row (g);
                    if (g.lane_count > max_lanes) {
                        max_lanes = g.lane_count;
                    }
                } else {
                    graph_rows.append_raw (0, 0, 1, false, true, {}, 0);
                }
            }
            on_commits_appended (prev_count);
        }

        /* The batch with stash helper commits left out and stashes reduced to their base parent. */
        private Gee.List<Commit> without_stash_helpers (Gee.List<Commit> batch) {
            var out_list = new Gee.ArrayList<Commit> ();
            foreach (var c in batch) {
                if (stash_helpers.contains (c.oid.hex)) {
                    continue;
                }
                if (c.parents.size > 1 && stash_tips.contains (c.oid.hex)) {
                    var first = new Gee.ArrayList<Oid?> ();
                    first.add (c.parents.get (0));
                    for (int p = 1; p < c.parents.size; p++) {
                        stash_helpers.add (c.parents.get (p).hex);
                    }
                    out_list.add (new Commit (c.oid, first, c.author, c.committer, c.subject,
                                              c.reflog_selector, c.reflog_message));
                    continue;
                }
                out_list.add (c);
            }
            return out_list;
        }

        private int64 last_ui_notify_us = 0;
        private int last_ui_notify_count = 0;

        private void on_commits_appended (int prev_count) {
            commit_count = store.count;
            bool found_match_now = false;
            if (filtered != null) {
                int before_filtered = filtered.size;
                filter_store_range (prev_count);
                row_count = filtered.size;
                found_match_now = (filtered.size > before_filtered);
            } else {
                row_count = unfiltered_row_count ();
            }

            int64 now = GLib.get_monotonic_time ();
            bool throttle_tick = (now - last_ui_notify_us >= 50000) || (commit_count - last_ui_notify_count >= 5000);

            if (target_oid_hex != null) {
                int found_idx = store.index_of_hex (target_oid_hex);
                if (found_idx >= 0) {
                    target_oid_hex = null;
                    searching_unloaded = false;
                    resolve_waiters (search_waiters);
                    update_search_banner ();
                    found_match_now = true;
                } else if (throttle_tick) {
                    search_status_text = _("Finding commit… (%d commits scanned)").printf (commit_count);
                    update_search_banner ();
                }
            } else if (searching_unloaded) {
                int match_goal = (filter_scroll_target >= 0) ? filter_scroll_target : (wt_filtered ? 1 : 0);
                if (!load_all_requested && filtered != null && filtered.size > match_goal) {
                    searching_unloaded = false;
                    filter_scroll_target = -1;
                    found_match_now = true;
                } else if (throttle_tick) {
                    search_status_text = _("Searching… (%d commits scanned)").printf (commit_count);
                }
                update_search_banner ();
            }

            if (needs_selection_restore || selected_index < 0) {
                restore_selection ();
            }
            pause_if_needed ();

            bool scanning = searching_unloaded || load_all_requested;
            if (!scanning || found_match_now || prev_count == 0 || throttle_tick || stream_paused) {
                last_ui_notify_us = now;
                last_ui_notify_count = commit_count;
                rows_changed ();
            }
        }

        private void restore_selection () {
            int row = -1;
            if (keep_selected_is_wt && has_working_tree_row) {
                row = working_tree_row ();
                if (row < 0 && wt_pending && loading) {
                    return;   // placed once its parent commit streams in
                }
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
        private bool needle_is_ascii = true;

        private static bool is_ascii_str (string s) {
            for (int i = 0; i < s.length; i++) {
                if ((uint8) s[i] >= 0x80) {
                    return false;
                }
            }
            return true;
        }

        private void on_filter_changed () {
            bool keep_wt = selected_is_working_tree;
            string? keep = selected_commit != null ? selected_commit.oid.hex : null;
            apply_filter ();
            if (keep_wt && working_tree_row () >= 0) {
                selected_index = working_tree_row ();
            } else {
                selected_index = keep != null ? row_of_oid (keep) : -1;
            }
            if (selected_index < 0 && row_count > 0) {
                selected_index = 0;
            }
            filter_scroll_target = -1;
            if (filter_active && filtered != null && filtered.size <= (wt_filtered ? 1 : 0) && stream_paused) {
                searching_unloaded = true;
                filter_scroll_target = filtered.size;
                search_status_text = _("Searching… (%d commits scanned)").printf (commit_count);
                resume_stream ();
            } else if (!filter_active && searching_unloaded && target_oid_hex == null) {
                searching_unloaded = false;
                load_all_requested = false;
                pause_if_needed ();
            }
            update_search_banner ();
            in_filter_change = true;
            rows_changed ();
            in_filter_change = false;
        }

        private void apply_filter () {
            needle = filter_text.strip ().casefold ();
            needle_is_ascii = is_ascii_str (needle);
            filter_active = needle != "";
            wt_filtered = false;
            if (!filter_active) {
                filtered = null;
                row_count = unfiltered_row_count ();
                return;
            }
            filtered = new Gee.ArrayList<int> ();
            filter_store_range (0);
            row_count = filtered.size;
        }

        private int unfiltered_row_count () {
            return store.count + (wt_model >= 0 ? 1 : 0);
        }

        /*
         * Adds the filter matches among store commits `from`.. to `filtered`, in model order.
         * The Working Tree row always matches and goes in once, before the first commit below it.
         */
        private void filter_store_range (int from) {
            for (int i = from; i < store.count; i++) {
                int m = model_of_store (i);
                if (!wt_filtered && wt_model >= 0 && wt_model < m) {
                    filtered.add (wt_model);
                    wt_filtered = true;
                }
                if (store.matches_filter (i, needle, needle_is_ascii)) {
                    filtered.add (m);
                }
            }
            if (!wt_filtered && wt_model >= 0) {
                filtered.add (wt_model);
                wt_filtered = true;
            }
        }
    }
}
