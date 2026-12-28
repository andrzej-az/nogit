using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One commit of the journal: on the current branch only ("ahead"), on its upstream only ("incoming"), or both ("common"). */
    public class JournalRow : GLib.Object {
        public Commit commit { get; construct; }
        public string state { get; construct; }
        public bool is_head { get; construct; }

        public JournalRow (Commit commit, string state, bool is_head) {
            Object (commit: commit, state: state, is_head: is_head);
        }
    }

    /**
     * Journal of the checked-out branch against its upstream: outgoing commits, incoming commits,
     * then shared history (at most MAX_COMMON). Without an upstream it lists the branch's recent
     * commits. Reloads when HEAD or refs change.
     */
    public class JournalPanelViewModel : RepositoryViewModel {
        public const int MAX_SIDE = 200;
        public const int MAX_COMMON = 50;

        public GLib.ListStore rows { get; private set; }
        /** "▶ branch" (or the short commit id when detached). */
        public string branch_label { get; private set; default = ""; }
        /** "+3 ahead · 1 incoming", "up to date", "no upstream". */
        public string tracking_text { get; private set; default = ""; }
        public int ahead { get; private set; default = 0; }
        public int incoming { get; private set; default = 0; }
        public bool loading { get; private set; default = false; }

        private RefPills ref_pills = new RefPills ();
        private GLib.Cancellable? load_cancel = null;
        private uint reload_source = 0;

        public JournalPanelViewModel (RepositorySession session) {
            Object (session: session);
        }

        /** Pill colors changed (a worktree's color or branch); the rows did not. */
        public signal void pills_changed ();

        construct {
            rows = new GLib.ListStore (typeof (JournalRow));
            ref_pills.index (session.refs);
            ref_pills.apply_worktrees (session.worktrees);
            session.worktrees.changed.connect (on_worktrees_changed);
            session.worktrees.start ();
            schedule_reload ();
        }

        private void on_worktrees_changed () {
            if (ref_pills.apply_worktrees (session.worktrees)) {
                pills_changed ();
            }
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (reload_source != 0) {
                GLib.Source.remove (reload_source);
                reload_source = 0;
            }
            session.worktrees.changed.disconnect (on_worktrees_changed);
            base.dispose_vm ();
        }

        public void pills_for (JournalRow row, out string[] labels, out string[] kinds) {
            ref_pills.pills_for (row.commit.oid, out labels, out kinds);
        }

        /** {@link pills_for} with each pill's worktree color ("" for none). */
        public void pills_with_colors_for (JournalRow row, out string[] labels, out string[] kinds, out string[] colors) {
            string[] targets;
            ref_pills.pills_with_targets_for (row.commit.oid, out labels, out kinds, out targets, out colors);
        }

        protected override void on_head_changed () {
            schedule_reload ();
        }

        protected override void on_refs_changed () {
            ref_pills.index (session.refs);
            schedule_reload ();
        }

        private void schedule_reload () {
            if (reload_source == 0) {
                reload_source = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 12, on_reload_idle);
            }
        }

        private bool on_reload_idle () {
            reload_source = 0;
            reload.begin ();
            return GLib.Source.REMOVE;
        }

        /** The checked-out local branch, or null when HEAD is detached. */
        public Ref? head_branch_ref () {
            if (session.refs == null) {
                return null;
            }
            foreach (var r in session.refs) {
                if (r.kind == RefKind.LOCAL_BRANCH && r.is_head) {
                    return r;
                }
            }
            return null;
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var head = session.head;
            if (head == null || head.oid == null) {
                branch_label = "";
                tracking_text = "";
                rows.remove_all ();
                return;
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            loading = true;
            branch_label = head.branch != null ? "▶ " + head.branch : head.oid.short_hex ();
            var branch = head_branch_ref ();
            string? upstream = (branch != null && branch.upstream != null && !branch.upstream.gone)
                ? branch.upstream.upstream_ref : null;
            try {
                var items = new Gee.ArrayList<GLib.Object> ();
                if (upstream == null) {
                    tracking_text = branch != null && branch.upstream != null ? "upstream gone" : "no upstream";
                    ahead = incoming = 0;
                    foreach (var c in yield log ({ "HEAD" }, MAX_COMMON, cancel)) {
                        items.add (new JournalRow (c, "common", Oid.equal (c.oid, head.oid)));
                    }
                } else {
                    var outgoing = yield log ({ upstream + "..HEAD" }, MAX_SIDE, cancel);
                    var incoming_list = yield log ({ "HEAD.." + upstream }, MAX_SIDE, cancel);
                    var shared = yield log ({ "HEAD", upstream }, outgoing.size + incoming_list.size + MAX_COMMON, cancel);
                    ahead = outgoing.size;
                    incoming = incoming_list.size;
                    tracking_text = (ahead == 0 && incoming == 0) ? _("up to date")
                        : _("+%d ahead · %d incoming").printf (ahead, incoming);
                    var out_set = new Gee.HashSet<string> ();
                    foreach (var c in outgoing) {
                        out_set.add (c.oid.hex);
                    }
                    var in_set = new Gee.HashSet<string> ();
                    foreach (var c in incoming_list) {
                        in_set.add (c.oid.hex);
                    }
                    int common = 0;
                    foreach (var c in shared) {
                        string state = out_set.contains (c.oid.hex) ? "ahead"
                            : (in_set.contains (c.oid.hex) ? "incoming" : "common");
                        if (state == "common" && ++common > MAX_COMMON) {
                            break;
                        }
                        items.add (new JournalRow (c, state, Oid.equal (c.oid, head.oid)));
                    }
                }
                if (cancel.is_cancelled ()) {
                    return;
                }
                rows.splice (0, rows.get_n_items (), items.to_array ());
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
            }
        }

        private async Gee.List<Commit> log (string[] revisions, int max, GLib.Cancellable cancel) throws GLib.Error {
            var q = new LogQuery ();
            foreach (unowned string r in revisions) {
                q.revisions.add (r);
            }
            q.max_count = max;
            var sink = new CollectingSink ();
            yield session.backend.log (session.info, q, sink, cancel);
            return sink.collected;
        }

        private class CollectingSink : GLib.Object, CommitSink {
            public Gee.ArrayList<Commit> collected = new Gee.ArrayList<Commit> ();

            public void commits (Gee.List<Commit> batch) {
                collected.add_all (batch);
            }
        }
    }
}
