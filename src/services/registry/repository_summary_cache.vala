using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * Cached branch, change-count, error, and lazy submodule summary for one known repository,
     * shared by the selection screen and the repositories panel tree.
     */
    public class RepositorySummaryInfo : GLib.Object {
        public string path { get; construct; }
        public string branch { get; set; default = ""; }
        public string ahead_behind { get; set; default = ""; }
        public int ahead { get; set; default = 0; }
        public int behind { get; set; default = 0; }
        public int change_count { get; set; default = 0; }
        public bool is_bare { get; set; default = false; }
        public bool missing { get; set; default = false; }
        public bool has_error { get; set; default = false; }
        public string error_message { get; set; default = ""; }
        public bool loaded { get; set; default = false; }
        public bool stale { get; set; default = true; }
        public Gee.List<SubmoduleInfo>? submodules { get; set; default = null; }
        public bool submodules_loaded { get; set; default = false; }
        /** The repository's worktrees (main first), once {@link worktrees_loaded}. */
        public Gee.List<WorktreeSummary>? worktrees { get; set; default = null; }
        public bool worktrees_loaded { get; set; default = false; }

        public bool dirty { get { return change_count > 0; } }

        public RepositorySummaryInfo (string canonical_path) {
            Object (path: canonical_path);
        }
    }

    /**
     * Bounded-concurrency (max 4 READ operations in flight) summary and submodule-tree cache
     * for closed repositories. Refreshed on selection-screen load, panel show, or window focus
     * — never polled.
     */
    public class RepositorySummaryCache : GLib.Object {
        public const int MAX_PARALLEL = 4;

        private GitBackend backend;
        private Gee.HashMap<string, RepositorySummaryInfo> cache = new Gee.HashMap<string, RepositorySummaryInfo> ();
        private Gee.ArrayList<string> summary_queue = new Gee.ArrayList<string> ();
        private Gee.HashSet<string> summary_queued = new Gee.HashSet<string> ();
        private Gee.HashSet<string> summary_in_flight_paths = new Gee.HashSet<string> ();
        private int summaries_in_flight = 0;

        private Gee.ArrayList<string> sub_queue = new Gee.ArrayList<string> ();
        private Gee.HashSet<string> sub_queued = new Gee.HashSet<string> ();
        private int subs_in_flight = 0;
        private Gee.ArrayList<string> wt_queue = new Gee.ArrayList<string> ();
        private Gee.HashSet<string> wt_queued = new Gee.HashSet<string> ();
        private int wts_in_flight = 0;
        private GLib.Cancellable lifetime = new GLib.Cancellable ();

        public signal void summary_updated (string canonical_path);
        public signal void submodules_updated (string canonical_path);
        public signal void worktrees_updated (string canonical_path);

        /* Clears itself: a load still running after the app's services are gone must not reach them. */
        private GLib.WeakRef agents_ref = GLib.WeakRef (null);

        /** Marks agent worktrees in the lists of closed repositories. */
        public AgentService? agents {
            owned get { return agents_ref.get () as AgentService; }
            set { agents_ref.set (value); }
        }

        public RepositorySummaryCache (GitBackend backend) {
            this.backend = backend;
        }

        public void dispose_cache () {
            lifetime.cancel ();
            summary_queue.clear ();
            summary_queued.clear ();
            sub_queue.clear ();
            sub_queued.clear ();
            wt_queue.clear ();
            wt_queued.clear ();
        }

        public RepositorySummaryInfo? peek (string raw_path) {
            return cache.get (PathUtil.canonical_path (raw_path));
        }

        public RepositorySummaryInfo get_or_create (string raw_path) {
            string canon = PathUtil.canonical_path (raw_path);
            var existing = cache.get (canon);
            if (existing == null) {
                existing = new RepositorySummaryInfo (canon);
                cache.set (canon, existing);
            }
            return existing;
        }

        /** Updates cached summary immediately from an open live {@link RepositorySession}. */
        public void update_from_session (RepositorySession session) {
            var root = session.info.work_tree ?? session.info.git_dir;
            string? raw = root.get_path ();
            if (raw == null) {
                return;
            }
            string canon = PathUtil.canonical_path (raw);
            var info = get_or_create (canon);
            if (session.head != null) {
                info.branch = session.head.branch ?? (session.head.oid != null ? ((Oid) session.head.oid).short_hex () : "");
            }
            if (session.status != null) {
                int changes = 0;
                foreach (var e in session.status.entries) {
                    if (e.worktree_status != FileStatus.IGNORED) {
                        changes++;
                    }
                }
                info.change_count = changes;
            }
            if (session.submodules != null) {
                info.submodules = session.submodules;
                info.submodules_loaded = true;
            }
            info.missing = false;
            info.has_error = false;
            info.stale = false;
            info.loaded = true;
        }

        /** Marks closed repositories stale and queues bounded summary refreshes. */
        public void refresh_paths (Gee.List<string> paths, string? skip_canon_path = null) {
            foreach (string raw in paths) {
                string canon = PathUtil.canonical_path (raw);
                if (skip_canon_path != null && canon == skip_canon_path) {
                    continue;
                }
                var info = get_or_create (canon);
                if (info.loaded) {
                    info.stale = true;
                }
                enqueue_summary (canon);
            }
            pump_summaries ();
        }

        public void enqueue_summary (string raw_path) {
            string canon = PathUtil.canonical_path (raw_path);
            if (lifetime.is_cancelled () || summary_in_flight_paths.contains (canon)) {
                return;
            }
            if (summary_queued.add (canon)) {
                summary_queue.add (canon);
            }
            pump_summaries ();
        }

        public void enqueue_submodules (string raw_path) {
            string canon = PathUtil.canonical_path (raw_path);
            if (lifetime.is_cancelled ()) {
                return;
            }
            if (sub_queued.add (canon)) {
                sub_queue.add (canon);
            }
            pump_submodules ();
        }

        /** Loads the worktree list of a closed repository; see {@link worktrees_updated}. */
        public void enqueue_worktrees (string raw_path) {
            string canon = PathUtil.canonical_path (raw_path);
            if (lifetime.is_cancelled ()) {
                return;
            }
            if (wt_queued.add (canon)) {
                wt_queue.add (canon);
            }
            pump_worktrees ();
        }

        private void pump_worktrees () {
            while (wts_in_flight < MAX_PARALLEL && wt_queue.size > 0 && !lifetime.is_cancelled ()) {
                string canon = wt_queue.remove_at (0);
                wt_queued.remove (canon);
                wts_in_flight++;
                load_worktrees_for.begin (canon, (o, r) => {
                    load_worktrees_for.end (r);
                    wts_in_flight--;
                    pump_worktrees ();
                });
            }
        }

        private async void load_worktrees_for (string canon) {
            var info = get_or_create (canon);
            var dir = GLib.File.new_for_path (canon);
            try {
                var rinfo = yield backend.open (dir, lifetime);
                var list = yield backend.worktrees (rinfo, lifetime);
                ConfigSnapshot? cfg = null;
                try {
                    cfg = yield backend.config (rinfo, lifetime);
                } catch (GLib.IOError.CANCELLED e) {
                    throw e;
                } catch (GLib.Error e) {
                    // default colors
                }
                backend.close (rinfo);
                var ag = agents;
                string? agent_root = ag != null ? ag.effective_worktree_root () : null;
                info.worktrees = WorktreeService.summarize (list, cfg, null, agent_root, this).read_only_view;
                info.worktrees_loaded = true;
                // The other worktrees' counts arrive as their summaries load.
                var paths = new Gee.ArrayList<string> ();
                foreach (var wt in info.worktrees) {
                    if (!wt.is_missing && !wt.info.is_bare && wt.path != "" && PathUtil.canonical_path (wt.path) != canon) {
                        paths.add (wt.path);
                    }
                }
                if (!lifetime.is_cancelled ()) {
                    worktrees_updated (canon);
                    if (paths.size > 0) {
                        refresh_paths (paths);
                    }
                }
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                info.worktrees = new Gee.ArrayList<WorktreeSummary> ().read_only_view;
                info.worktrees_loaded = true;
            }
        }

        private void pump_summaries () {
            while (summaries_in_flight < MAX_PARALLEL && summary_queue.size > 0 && !lifetime.is_cancelled ()) {
                string canon = summary_queue.remove_at (0);
                summary_queued.remove (canon);
                summary_in_flight_paths.add (canon);
                summaries_in_flight++;
                load_summary_for.begin (canon, (o, r) => {
                    load_summary_for.end (r);
                    summary_in_flight_paths.remove (canon);
                    summaries_in_flight--;
                    pump_summaries ();
                });
            }
        }

        private void pump_submodules () {
            while (subs_in_flight < MAX_PARALLEL && sub_queue.size > 0 && !lifetime.is_cancelled ()) {
                string canon = sub_queue.remove_at (0);
                sub_queued.remove (canon);
                subs_in_flight++;
                load_submodules_for.begin (canon, (o, r) => {
                    load_submodules_for.end (r);
                    subs_in_flight--;
                    pump_submodules ();
                });
            }
        }

        private async void load_summary_for (string canon) {
            var info = get_or_create (canon);
            var dir = GLib.File.new_for_path (canon);
            try {
                var rinfo = yield backend.open (dir, lifetime);
                var head = yield backend.head (rinfo, lifetime);
                info.branch = head.branch ?? (head.oid != null ? ((Oid) head.oid).short_hex () : "");
                info.is_bare = rinfo.is_bare || rinfo.work_tree == null;
                if (!info.is_bare) {
                    var status = yield backend.status (rinfo, new StatusOptions (), lifetime);
                    int changes = 0;
                    foreach (var e in status.entries) {
                        if (e.worktree_status != FileStatus.IGNORED) {
                            changes++;
                        }
                    }
                    info.change_count = changes;
                    info.ahead = status.branch.ahead;
                    info.behind = status.branch.behind;
                    if (status.branch.ahead > 0 || status.branch.behind > 0) {
                        info.ahead_behind = "+%d-%d".printf (status.branch.ahead, status.branch.behind);
                    } else {
                        info.ahead_behind = "";
                    }
                } else {
                    info.change_count = 0;
                    info.ahead = 0;
                    info.behind = 0;
                    info.ahead_behind = "";
                }
                info.missing = false;
                info.has_error = false;
                info.error_message = "";
                info.stale = false;
                info.loaded = true;
                backend.close (rinfo);
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                info.missing = (e is GitError.NOT_A_REPOSITORY)
                    && !GLib.FileUtils.test (canon, GLib.FileTest.IS_DIR);
                info.has_error = true;
                info.error_message = e.message;
                info.stale = false;
                info.loaded = true;
            }
            if (!lifetime.is_cancelled ()) {
                summary_updated (canon);
            }
        }

        private async void load_submodules_for (string canon) {
            var info = get_or_create (canon);
            var dir = GLib.File.new_for_path (canon);
            try {
                var rinfo = yield backend.open (dir, lifetime);
                if (!rinfo.is_bare && rinfo.work_tree != null) {
                    info.submodules = yield backend.submodules (rinfo, lifetime);
                } else {
                    info.submodules = new Gee.ArrayList<SubmoduleInfo> ().read_only_view;
                }
                info.submodules_loaded = true;
                backend.close (rinfo);
                if (!lifetime.is_cancelled ()) {
                    submodules_updated (canon);
                }
            } catch (GLib.Error e) {
                info.submodules = new Gee.ArrayList<SubmoduleInfo> ().read_only_view;
                info.submodules_loaded = true;
            }
        }
    }
}
