using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Details of the commit selected in a graph: header (id, author, date, parents), message and
     * the list of changed files (`details.changes`, against the first parent for merges).
     * show_commit () is debounced and cancels the previous load, so scrolling through the graph
     * with the keyboard does not start one git process per row.
     */
    public class CommitDetailsViewModel : RepositoryViewModel {
        public const uint LOAD_DELAY_MS = 60;

        public CommitDetails? details { get; private set; }
        public bool has_commit { get; private set; default = false; }
        public bool is_working_tree { get; private set; default = false; }
        public string short_id { get; private set; default = ""; }
        /** Full SHA of the shown commit ("" for the working tree). */
        public string full_id { get; private set; default = ""; }
        public string author { get; private set; default = ""; }
        public string author_email { get; private set; default = ""; }
        public string initials { get; private set; default = ""; }
        public string date_text { get; private set; default = ""; }
        /** Author date as "2026-02-02 10:22" (local time). */
        public string date_full { get; private set; default = ""; }
        /** "parent abc12345", "parents abc12345, def67890" or "root commit". */
        public string parents_text { get; private set; default = ""; }
        public string subject { get; private set; default = ""; }
        /** Full message (subject + body). */
        public string message { get; private set; default = ""; }
        /** Parents of the commit (empty for a root commit or the working tree). */
        public Gee.List<Oid?> parent_oids { get; private set; default = new Gee.ArrayList<Oid?> (); }
        /** Children known to the linked graph, newest first. */
        public Gee.List<Oid?> child_oids { get; private set; default = new Gee.ArrayList<Oid?> (); }
        /** Short names of the local and remote branches pointing at the commit. */
        public Gee.List<string> branch_names { get; private set; default = new Gee.ArrayList<string> (); }
        /** Names of the tags pointing at the commit. */
        public Gee.List<string> tag_names { get; private set; default = new Gee.ArrayList<string> (); }
        /**
         * Branches whose history contains the commit, the ones pointing at it left out. Filled
         * in after the details load (it needs a git call).
         */
        public Gee.List<Ref> containing_branches { get; private set; default = new Gee.ArrayList<Ref> (); }

        /** Graph the commit was selected in: children are taken from its loaded rows. */
        public weak GraphPanelViewModel? graph = null;

        /** All header fields (and, after loading, the message) were updated together. */
        public signal void header_changed ();

        private Commit? pending = null;
        private uint delay_source = 0;
        private GLib.Cancellable? load_cancel = null;

        public CommitDetailsViewModel (RepositorySession session) {
            Object (session: session);
        }

        public override void dispose_vm () {
            if (delay_source != 0) {
                GLib.Source.remove (delay_source);
                delay_source = 0;
            }
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            base.dispose_vm ();
        }

        /**
         * Shows `commit` (null clears). The header fills in at once; message and files follow
         * after a short delay, or at once with `immediate` (e.g. the first selection of a window).
         */
        public void show_commit (Commit? commit, bool immediate = false) {
            pending = commit;
            if (commit == null) {
                clear ();
                return;
            }
            if (details != null && Oid.equal (details.commit.oid, commit.oid)) {
                return;
            }
            details = null;   // files of the previous commit must not show under the new header
            fill_header (commit);
            if (delay_source != 0) {
                GLib.Source.remove (delay_source);
                delay_source = 0;
            }
            if (immediate) {
                load.begin (commit);
            } else {
                delay_source = GLib.Timeout.add (LOAD_DELAY_MS, on_delay);
            }
        }

        /** Loads immediately (tests; no debounce). */
        /* Test hook: loads a commit without the debounce, so tests can await it. */
        public async void load_now (Commit commit) {
            pending = commit;
            fill_header (commit);
            yield load (commit);
        }

        private bool on_delay () {
            delay_source = 0;
            if (pending != null) {
                load.begin (pending);
            }
            return GLib.Source.REMOVE;
        }

        private async void load (Commit commit) {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            busy = true;
            bool loaded = false;
            try {
                var d = yield session.backend.commit_details (session.info, commit.oid, cancel);
                if (cancel.is_cancelled () || pending == null || !Oid.equal (pending.oid, commit.oid)) {
                    return;
                }
                message = d.message.strip ();
                parents_text = parents_of (d.commit);
                parent_oids = d.commit.parents;
                error_message = null;
                details = d;
                header_changed ();
                loaded = true;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
            if (loaded) {
                yield load_containing (commit.oid, cancel);
            }
        }

        /* Branches containing `oid`; errors only leave the list empty. */
        private async void load_containing (Oid oid, GLib.Cancellable cancel) {
            Gee.List<string> names;
            try {
                names = yield session.backend.refs_containing (session.info, oid, cancel);
            } catch (GLib.Error e) {
                return;
            }
            if (cancel.is_cancelled () || pending == null || !Oid.equal (pending.oid, oid)) {
                return;
            }
            var by_name = new Gee.HashMap<string, Ref> ();
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    by_name[r.full_name] = r;
                }
            }
            var list = new Gee.ArrayList<Ref> ();
            foreach (string n in names) {
                var r = by_name[n];
                if (r != null && r.symref_target == null && !Oid.equal (r.peeled, oid)) {
                    list.add (r);
                }
            }
            containing_branches = list;
            header_changed ();
        }

        /* A branch or tag was created, moved or removed: the ref lines may change. */
        protected override void on_refs_changed () {
            if (!has_commit || pending == null) {
                return;
            }
            fill_refs (pending.oid);
            header_changed ();
            if (details != null) {
                if (load_cancel != null) {
                    load_cancel.cancel ();
                }
                var cancel = new GLib.Cancellable ();
                load_cancel = cancel;
                load_containing.begin (pending.oid, cancel);
            }
        }

        private void fill_refs (Oid oid) {
            var branches = new Gee.ArrayList<string> ();
            var tags = new Gee.ArrayList<string> ();
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.symref_target != null || !Oid.equal (r.peeled, oid)) {
                        continue;
                    }
                    if (r.kind == RefKind.LOCAL_BRANCH || r.kind == RefKind.REMOTE_BRANCH) {
                        branches.add (r.short_name);
                    } else if (r.kind == RefKind.TAG) {
                        tags.add (r.short_name);
                    }
                }
            }
            branch_names = branches;
            tag_names = tags;
        }

        public void show_working_tree (StatusSnapshot? status, HeadInfo? head) {
            if (delay_source != 0) {
                GLib.Source.remove (delay_source);
                delay_source = 0;
            }
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            pending = null;
            details = null;
            has_commit = false;
            is_working_tree = true;
            short_id = "WT";
            full_id = "";
            initials = "WT";
            author = "";
            author_email = "";
            date_text = "";
            date_full = "";
            reset_lists ();
            parents_text = (head != null && head.branch != null)
                ? _("on branch %s").printf (head.branch)
                : ((head != null && head.oid != null && !head.unborn) ? _("on %s").printf (head.oid.short_hex ()) : _("unborn HEAD"));
            uint unstaged_n = 0;
            uint staged_n = 0;
            uint changed_n = 0;
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    bool u = e.unstaged || e.conflict != ConflictKind.NONE;
                    bool s = e.staged && e.conflict == ConflictKind.NONE;
                    if (u) {
                        unstaged_n++;
                    }
                    if (s) {
                        staged_n++;
                    }
                    if (u || s) {
                        changed_n++;
                    }
                }
            }
            subject = _("Working Tree / Index");
            message = _("%u changed (%u unstaged, %u staged)").printf (changed_n, unstaged_n, staged_n);
            header_changed ();
        }

        private void fill_header (Commit c) {
            has_commit = true;
            is_working_tree = false;
            short_id = c.oid.short_hex ();
            full_id = c.oid.hex;
            author = c.author.name;
            author_email = c.author.email;
            initials = Format.initials (c.author.name);
            date_text = Format.relative_date (c.author.when);
            date_full = Format.full_date (c.author.when);
            subject = c.subject;
            message = c.subject;
            parents_text = parents_of (c);
            parent_oids = c.parents;
            var g = graph;
            child_oids = g != null ? g.children_of (c.oid) : new Gee.ArrayList<Oid?> ();
            containing_branches = new Gee.ArrayList<Ref> ();
            fill_refs (c.oid);
            header_changed ();
        }

        /*
         * A graph row's parents may be rewritten (path-limited logs list the nearest commits that
         * touch the path), so the header takes them again from the loaded commit.
         */
        private static string parents_of (Commit c) {
            if (c.parents.size == 0) {
                return _("root commit");
            }
            var sb = new GLib.StringBuilder (c.parents.size == 1 ? _("parent ") : _("parents "));
            for (int i = 0; i < c.parents.size; i++) {
                if (i > 0) {
                    sb.append (", ");
                }
                sb.append (c.parents.get (i).short_hex ());
            }
            return sb.str;
        }

        private void clear () {
            has_commit = false;
            is_working_tree = false;
            details = null;
            short_id = full_id = author = author_email = initials = date_text = date_full = "";
            parents_text = subject = message = "";
            reset_lists ();
            header_changed ();
        }

        private void reset_lists () {
            parent_oids = new Gee.ArrayList<Oid?> ();
            child_oids = new Gee.ArrayList<Oid?> ();
            branch_names = new Gee.ArrayList<string> ();
            tag_names = new Gee.ArrayList<string> ();
            containing_branches = new Gee.ArrayList<Ref> ();
        }
    }
}
