using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One reflog entry: "HEAD@{2}" and its message ("commit: Add shortcut overlay tooltips"). */
    public class ReflogRow : GLib.Object {
        public ReflogEntry entry { get; construct; }
        public string selector { owned get { return entry.selector; } }
        public string message { owned get { return entry.message; } }

        public ReflogRow (ReflogEntry entry) {
            Object (entry: entry);
        }
    }

    /** The most recent reflog entries + recyclable commit tips; reloads when HEAD or refs change. */
    public class ReflogListViewModel : RepositoryViewModel {
        public const int MAX_ENTRIES = 50;

        public string reflog_ref { get; set; default = "HEAD"; }
        public GLib.ListStore rows { get; private set; }
        public GLib.ListStore recyclable_tips { get; private set; }
        public int recyclable_total { get; private set; default = 0; }
        public bool loading { get; private set; default = false; }

        private GLib.Cancellable? load_cancel = null;
        private uint reload_source = 0;

        public ReflogListViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            rows = new GLib.ListStore (typeof (ReflogRow));
            recyclable_tips = new GLib.ListStore (typeof (RecyclableTip));
            notify["reflog-ref"].connect (() => { schedule_reload (); });
            schedule_reload ();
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

        protected override void on_head_changed () {
            schedule_reload ();
        }

        protected override void on_refs_changed () {
            schedule_reload ();
        }

        private void schedule_reload () {
            if (reload_source == 0) {
                reload_source = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 16, on_reload_idle);
            }
        }

        private bool on_reload_idle () {
            reload_source = 0;
            reload.begin ();
            return GLib.Source.REMOVE;
        }

        private class CommitMapSink : GLib.Object, CommitSink {
            public Gee.HashMap<string, Commit> map = new Gee.HashMap<string, Commit> ();
            public void commits (Gee.List<Commit> batch) {
                foreach (var c in batch) {
                    map.set (c.oid.hex, c);
                }
            }
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            loading = true;
            try {
                string target = reflog_ref.strip () != "" ? reflog_ref.strip () : "HEAD";
                var entries = yield session.backend.reflog (session.info, target, MAX_ENTRIES, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                var items = new GLib.Object[entries.size];
                var entry_by_oid = new Gee.HashMap<string, ReflogEntry> ();
                for (int i = 0; i < entries.size; i++) {
                    var ent = entries.get (i);
                    items[i] = new ReflogRow (ent);
                    if (!entry_by_oid.has_key (ent.new_oid.hex)) {
                        entry_by_oid.set (ent.new_oid.hex, ent);
                    }
                }
                rows.splice (0, rows.get_n_items (), items);

                // Compute recyclable commit tips in one --no-walk=unsorted pass.
                var rec_set = yield session.backend.recyclable_commits (session.info, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                recyclable_total = rec_set.size;
                if (rec_set.size == 0) {
                    recyclable_tips.remove_all ();
                } else {
                    var q = new LogQuery ();
                    q.no_walk = true;
                    q.max_count = -1;
                    foreach (string hex in rec_set) {
                        q.extra_revisions.add (hex);
                    }
                    var sink = new CommitMapSink ();
                    yield session.backend.log (session.info, q, sink, cancel);
                    if (cancel.is_cancelled ()) {
                        return;
                    }
                    var computed = compute_tips (rec_set, sink.map, entry_by_oid);
                    var tip_objs = new GLib.Object[computed.size];
                    for (int i = 0; i < computed.size; i++) {
                        tip_objs[i] = computed.get (i);
                    }
                    recyclable_tips.splice (0, recyclable_tips.get_n_items (), tip_objs);
                }
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (cancel.is_cancelled ()) {
                    return;
                }
                // A repository without commits has no HEAD reflog yet: an empty list, not an error.
                rows.remove_all ();
                recyclable_tips.remove_all ();
                recyclable_total = 0;
            }
            loading = false;
        }

        internal static Gee.ArrayList<RecyclableTip> compute_tips (
            Gee.Set<string> rec_set,
            Gee.Map<string, Commit> commits_by_oid,
            Gee.Map<string, ReflogEntry> reflog_by_oid
        ) {
            var has_rec_child = new Gee.HashSet<string> ();
            foreach (var c in commits_by_oid.values) {
                if (!rec_set.contains (c.oid.hex)) {
                    continue;
                }
                foreach (Oid? p in c.parents) {
                    if (p != null && rec_set.contains (p.hex)) {
                        has_rec_child.add (p.hex);
                    }
                }
            }

            var tips = new Gee.ArrayList<RecyclableTip> ();
            foreach (var c in commits_by_oid.values) {
                if (!rec_set.contains (c.oid.hex) || has_rec_child.contains (c.oid.hex)) {
                    continue;
                }
                int below = count_reachable_below (c, rec_set, commits_by_oid);
                var ent = reflog_by_oid.get (c.oid.hex);
                tips.add (new RecyclableTip (
                    c,
                    ent != null ? ent.selector : null,
                    ent != null ? ent.message : null,
                    below
                ));
            }

            tips.sort ((a, b) => {
                return b.commit.committer.when.compare (a.commit.committer.when);
            });
            return tips;
        }

        private static int count_reachable_below (
            Commit tip,
            Gee.Set<string> rec_set,
            Gee.Map<string, Commit> commits_by_oid
        ) {
            var visited = new Gee.HashSet<string> ();
            var queue = new Gee.ArrayList<Commit> ();
            visited.add (tip.oid.hex);
            queue.add (tip);
            int idx = 0;
            while (idx < queue.size) {
                var cur = queue.get (idx++);
                foreach (Oid? p in cur.parents) {
                    if (p == null || !rec_set.contains (p.hex) || visited.contains (p.hex)) {
                        continue;
                    }
                    visited.add (p.hex);
                    var pc = commits_by_oid.get (p.hex);
                    if (pc != null) {
                        queue.add (pc);
                    }
                }
            }
            return visited.size - 1;
        }
    }
}
