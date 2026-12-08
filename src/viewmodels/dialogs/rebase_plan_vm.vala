using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum RebaseAction {
        PICK,
        REWORD,
        SQUASH,
        FIXUP,
        EDIT,
        DROP;

        public string label () {
            switch (this) {
                case PICK: return _("Pick");
                case REWORD: return _("Reword");
                case SQUASH: return _("Squash");
                case FIXUP: return _("Fixup");
                case EDIT: return _("Edit");
                case DROP: return _("Drop");
                default: return _("Pick");
            }
        }

        public string badge_css () {
            switch (this) {
                case PICK: return "sg-badge-pass";
                case REWORD: return "sg-pill-local";
                case SQUASH: return "sg-badge-ahead";
                case FIXUP: return "sg-pill-ahead";
                case EDIT: return "sg-pill-tag";
                case DROP: return "sg-badge-conflict";
                default: return "sg-badge-pass";
            }
        }
    }

    /** One commit row inside {@link RebasePlanViewModel}. */
    public class RebasePlanRow : GLib.Object {
        public RebaseAction action { get; set; default = RebaseAction.PICK; }
        public Oid oid { get; construct; }
        public string short_oid { owned get { return oid.short_hex (); } }
        public string subject { get; construct; }
        public string author_name { get; construct; }
        public string author_email { get; construct; }
        public string full_message { get; set; }
        public string? edited_message { get; set; default = null; }
        public bool already_pushed { get; set; default = false; }

        public RebasePlanRow (
            Oid oid,
            string subject,
            string author_name,
            string author_email,
            string full_message
        ) {
            Object (
                oid: oid,
                subject: subject,
                author_name: author_name,
                author_email: author_email,
                full_message: full_message
            );
        }
    }

    /**
     * ViewModel for `dialog_interactive_rebase`: loads oldest-first commits in `base..HEAD`,
     * supports reordering, Pick/Reword/Squash/Fixup/Edit/Drop actions, squash group message
     * editing with `Co-authored-by:` contributor trailers, upstream force-push warnings,
     * validation, and `.git/nogit-rebase/` serialization. No GTK.
     */
    public class RebasePlanViewModel : RepositoryViewModel {
        public string base_ref { get; private set; default = ""; }
        public string branch_name { get; private set; default = ""; }
        public string header_title { get; private set; default = ""; }
        public string onto_label { get; private set; default = ""; }
        public string summary_text { get; private set; default = ""; }
        public string? warning_text { get; private set; default = null; }
        public bool has_warning { get; private set; default = false; }
        public string? validation_error { get; private set; default = null; }
        public bool loading { get; private set; default = false; }
        public bool can_start { get; private set; default = false; }
        public bool all_dropped { get; private set; default = false; }
        public bool credit_contributors { get; set; default = true; }
        public int selected_index { get; set; default = 0; }
        public string message_title { get; private set; default = ""; }

        construct {
            header_title = _("Interactive Rebase");
            message_title = _("Commit Message");
        }
        public bool message_editable { get; private set; default = false; }
        public string selected_message_text { get; private set; default = ""; }

        public Gee.ArrayList<RebasePlanRow> rows { get; private set; default = new Gee.ArrayList<RebasePlanRow> (); }
        private Gee.ArrayList<string> original_oids = new Gee.ArrayList<string> ();
        private GLib.Cancellable? load_cancel = null;
        private int load_seq = 0;

        public signal void rows_changed ();
        public signal void message_editor_sync (string text, bool editable, string title);

        public RebasePlanViewModel (RepositorySession session, string base_ref = "") {
            Object (session: session);
            notify["credit-contributors"].connect (on_credit_toggled);
            notify["selected-index"].connect (on_selection_changed);
            if (base_ref != "") {
                load.begin (base_ref);
            } else {
                load_default.begin ();
            }
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
                load_cancel = null;
            }
            base.dispose_vm ();
        }

        private async void load_default () {
            string? target = null;
            if (session.head != null && session.head.branch != null) {
                if (session.refs != null) {
                    foreach (var rf in session.refs) {
                        if (rf.is_head && rf.upstream != null && !rf.upstream.gone && rf.upstream.upstream_ref != "") {
                            target = rf.upstream.upstream_ref;
                            break;
                        }
                    }
                    if (target == null) {
                        string[] cands = { "main", "master", "develop", "origin/main", "origin/master" };
                        foreach (string cand in cands) {
                            if (cand == session.head.branch) {
                                continue;
                            }
                            foreach (var rf in session.refs) {
                                if (rf.short_name == cand) {
                                    target = cand;
                                    break;
                                }
                            }
                            if (target != null) {
                                break;
                            }
                        }
                    }
                }
            }
            if (target == null || target == "") {
                target = "HEAD~5";
                // Fall back to HEAD~1 if fewer commits exist, resolved safely in load()
                var sink = new CommitListSink ();
                var q = new LogQuery ();
                q.max_count = 6;
                try {
                    yield session.backend.log (session.info, q, sink, null);
                    if (sink.items.size > 1) {
                        target = sink.items.get (sink.items.size - 1).oid.hex;
                    }
                } catch (GLib.Error e) {}
            } else {
                // If the auto-detected upstream/base range contains a historical merge commit,
                // narrow the default range to the linear commits since the most recent merge
                // (so Interactive Rebase starts on the editable tail; explicit base refs still
                // validate the full range strictly).
                var msink = new CommitListSink ();
                var mq = new LogQuery ();
                mq.revisions.add ("%s..HEAD".printf (target));
                try {
                    yield session.backend.log (session.info, mq, msink, null);
                    if (msink.items.size > 1 && msink.items.get (0).parents.size <= 1) {
                        foreach (var cm in msink.items) {
                            if (cm.parents.size > 1) {
                                target = cm.oid.hex;
                                break;
                            }
                        }
                    }
                } catch (GLib.Error e) {}
            }
            yield load (target);
        }

        public async void load (string base_ref_in) {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            int seq = ++load_seq;

            base_ref = base_ref_in.strip ();
            loading = true;
            rows.clear ();
            original_oids.clear ();
            validation_error = null;
            warning_text = null;
            has_warning = false;

            if (session.head == null || session.head.unborn) {
                loading = false;
                validation_error = _("Cannot start interactive rebase on an unborn branch.");
                recompute_state (true);
                return;
            }
            if (session.head.detached || session.head.branch == null || session.head.branch == "") {
                loading = false;
                validation_error = _("Detached HEAD: check out a branch first before interactive rebasing.");
                recompute_state (true);
                return;
            }
            if (session.operation.kind != RepoState.CLEAN) {
                loading = false;
                validation_error = _("Finish or abort the current operation before starting an interactive rebase.");
                recompute_state (true);
                return;
            }

            branch_name = session.head.branch;
            header_title = _("Interactive Rebase — %s").printf (branch_name);
            onto_label = _("Onto: %s").printf (base_ref);

            if (base_ref == "") {
                loading = false;
                validation_error = _("No base commit or branch selected for interactive rebase.");
                recompute_state (true);
                return;
            }

            onto_label = _("Onto: %s").printf (base_ref.length > 10 ? base_ref.substring (0, 8) : base_ref);
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.short_name == base_ref || rf.full_name == base_ref) {
                        onto_label = _("Onto: %s (%s)").printf (rf.short_name, rf.peeled.short_hex ());
                        break;
                    }
                }
            }

            var sink = new CommitListSink ();
            var q = new LogQuery ();
            q.revisions.add ("%s..HEAD".printf (base_ref));
            try {
                yield session.backend.log (session.info, q, sink, cancel);
            } catch (GLib.Error e) {
                if (cancel.is_cancelled () || seq != load_seq) return;
                loading = false;
                validation_error = e.message;
                recompute_state (true);
                return;
            }
            if (cancel.is_cancelled () || seq != load_seq) {
                return;
            }
            if (sink.items.size == 0) {
                loading = false;
                validation_error = _("No commits between %s and %s to rebase.").printf (base_ref, branch_name);
                recompute_state (true);
                return;
            }

            // Reject ranges containing merge commits
            for (int i = sink.items.size - 1; i >= 0; i--) {
                var cm = sink.items.get (i);
                if (cm.parents.size > 1) {
                    loading = false;
                    validation_error = _("Range contains merge commits, not supported in Interactive Rebase.");
                    recompute_state (true);
                    return;
                }
            }

            // Detect commits already pushed to current upstream (if configured)
            var unpushed_oids = new Gee.HashSet<string> ();
            bool has_upstream = false;
            if (session.refs != null) {
                string? up_name = null;
                foreach (var rf in session.refs) {
                    if (rf.is_head && rf.upstream != null && !rf.upstream.gone && rf.upstream.upstream_ref != "") {
                        up_name = rf.upstream.upstream_ref;
                        break;
                    }
                }
                if (up_name != null) {
                    has_upstream = true;
                    var uq = new LogQuery ();
                    uq.revisions.add ("%s..HEAD".printf (up_name));
                    var usink = new CommitListSink ();
                    try {
                        yield session.backend.log (session.info, uq, usink, cancel);
                        foreach (var uc in usink.items) {
                            unpushed_oids.add (uc.oid.hex);
                        }
                    } catch (GLib.Error e) {
                        has_upstream = false;
                    }
                }
            }
            if (cancel.is_cancelled () || seq != load_seq) {
                return;
            }

            // Reverse so oldest commit is at index 0 (`git log --reverse`)
            int pushed_count = 0;
            for (int i = sink.items.size - 1; i >= 0; i--) {
                var cm = sink.items.get (i);
                string full_msg = cm.subject;
                try {
                    var det = yield session.backend.commit_details (session.info, cm.oid, cancel);
                    if (det != null && det.message != "") {
                        full_msg = det.message.chomp ();
                    }
                } catch (GLib.Error e) {
                    // Keep subject fallback
                }
                if (cancel.is_cancelled () || seq != load_seq) {
                    return;
                }
                var row = new RebasePlanRow (
                    cm.oid, cm.subject, cm.author.name, cm.author.email, full_msg
                );
                if (has_upstream && !unpushed_oids.contains (cm.oid.hex)) {
                    row.already_pushed = true;
                    pushed_count++;
                }
                rows.add (row);
                original_oids.add (cm.oid.hex);
            }

            if (pushed_count > 0) {
                warning_text = pushed_count == 1
                    ? "1 of these commits is already pushed; rewriting it will need a force push."
                    : "%d of these commits are already pushed; rewriting them will need a force push.".printf (pushed_count);
                has_warning = true;
            }

            loading = false;
            selected_index = rows.size > 0 ? 0 : -1;
            recompute_state (true);
        }

        public void set_action (int index, RebaseAction act) {
            if (index < 0 || index >= rows.size) {
                return;
            }
            rows.get (index).action = act;
            int lidx = squash_leader_for (index);
            if (lidx >= 0 && has_squash_followers (lidx)) {
                var leader = rows.get (lidx);
                if (leader.edited_message != null) {
                    leader.edited_message = apply_trailers_setting (leader.edited_message, lidx);
                }
            }
            recompute_state (true);
        }

        public void move_row (int from_index, int to_index) {
            if (from_index < 0 || from_index >= rows.size || to_index < 0 || to_index >= rows.size
                || from_index == to_index) {
                return;
            }
            var item = rows.remove_at (from_index);
            rows.insert (to_index, item);
            selected_index = to_index;
            recompute_state (true);
        }

        public void update_selected_message (string new_text) {
            int leader_idx = squash_leader_for (selected_index);
            if (leader_idx < 0 || leader_idx >= rows.size) {
                return;
            }
            var leader = rows.get (leader_idx);
            bool in_squash = has_squash_followers (leader_idx);
            if (leader.action != RebaseAction.REWORD && !in_squash) {
                return;
            }
            leader.edited_message = new_text;
            selected_message_text = new_text;
            validate ();
        }

        private void on_credit_toggled () {
            for (int i = 0; i < rows.size; i++) {
                if (has_squash_followers (i)) {
                    var row = rows.get (i);
                    if (row.edited_message != null) {
                        row.edited_message = apply_trailers_setting (row.edited_message, i);
                    }
                }
            }
            sync_message_editor ();
            validate ();
        }

        private void on_selection_changed () {
            sync_message_editor ();
        }

        private int squash_leader_for (int index) {
            if (index < 0 || index >= rows.size) {
                return -1;
            }
            var r = rows.get (index);
            if (r.action == RebaseAction.SQUASH || r.action == RebaseAction.FIXUP) {
                for (int j = index - 1; j >= 0; j--) {
                    var a = rows.get (j).action;
                    if (a == RebaseAction.DROP) continue;
                    if (a == RebaseAction.SQUASH || a == RebaseAction.FIXUP) continue;
                    return j;
                }
                return -1;
            }
            return index;
        }

        private bool has_squash_followers (int leader_idx) {
            if (leader_idx < 0 || leader_idx >= rows.size) return false;
            var la = rows.get (leader_idx).action;
            if (la == RebaseAction.DROP || la == RebaseAction.SQUASH || la == RebaseAction.FIXUP) {
                return false;
            }
            for (int j = leader_idx + 1; j < rows.size; j++) {
                var a = rows.get (j).action;
                if (a == RebaseAction.DROP) continue;
                return (a == RebaseAction.SQUASH || a == RebaseAction.FIXUP);
            }
            return false;
        }

        private Gee.ArrayList<string> collect_group_trailers (int leader_idx) {
            var trailers = new Gee.ArrayList<string> ();
            if (leader_idx < 0 || leader_idx >= rows.size) return trailers;
            var leader = rows.get (leader_idx);
            var seen = new Gee.HashSet<string> ();
            string leader_sig = "%s <%s>".printf (leader.author_name, leader.author_email);
            seen.add (leader_sig);
            for (int j = leader_idx + 1; j < rows.size; j++) {
                var r = rows.get (j);
                if (r.action == RebaseAction.DROP) continue;
                if (r.action != RebaseAction.SQUASH && r.action != RebaseAction.FIXUP) break;
                string sig = "%s <%s>".printf (r.author_name, r.author_email);
                if (!seen.contains (sig) && r.author_name.strip () != "" && r.author_email.strip () != "") {
                    seen.add (sig);
                    trailers.add ("Co-authored-by: %s".printf (sig));
                }
            }
            return trailers;
        }

        private string apply_trailers_setting (string body, int leader_idx) {
            var trailers = collect_group_trailers (leader_idx);
            // Strip any existing trailers matching Co-authored-by from our group
            var lines = new Gee.ArrayList<string> ();
            foreach (string l in body.chomp ().split ("\n")) {
                if (l.has_prefix ("Co-authored-by: ")) {
                    bool is_group = false;
                    foreach (string tr in trailers) {
                        if (l == tr) {
                            is_group = true;
                            break;
                        }
                    }
                    if (is_group) continue;
                }
                lines.add (l);
            }
            while (lines.size > 0 && lines.get (lines.size - 1).strip () == "") {
                lines.remove_at (lines.size - 1);
            }
            if (credit_contributors && trailers.size > 0) {
                if (lines.size > 0) lines.add ("");
                foreach (string tr in trailers) {
                    lines.add (tr);
                }
            }
            return string.joinv ("\n", lines.to_array ());
        }

        public string build_group_default_message (int leader_idx) {
            var sb = new GLib.StringBuilder ();
            var leader = rows.get (leader_idx);
            sb.append (leader.full_message.chomp ());
            for (int j = leader_idx + 1; j < rows.size; j++) {
                var r = rows.get (j);
                if (r.action == RebaseAction.DROP) continue;
                if (r.action != RebaseAction.SQUASH && r.action != RebaseAction.FIXUP) break;
                if (r.action == RebaseAction.SQUASH) {
                    string fm = r.full_message.chomp ();
                    if (fm != "") {
                        sb.append ("\n\n");
                        sb.append (fm);
                    }
                }
            }
            return apply_trailers_setting (sb.str, leader_idx);
        }

        public string effective_message_for_leader (int leader_idx) {
            if (leader_idx < 0 || leader_idx >= rows.size) return "";
            var row = rows.get (leader_idx);
            if (has_squash_followers (leader_idx)) {
                return row.edited_message ?? build_group_default_message (leader_idx);
            }
            return row.edited_message ?? row.full_message.chomp ();
        }

        private void sync_message_editor () {
            int leader_idx = squash_leader_for (selected_index);
            if (leader_idx < 0 || leader_idx >= rows.size) {
                message_title = _("Commit Message");
                message_editable = false;
                selected_message_text = "";
                message_editor_sync ("", false, message_title);
                return;
            }
            var leader = rows.get (leader_idx);
            bool is_squash_group = has_squash_followers (leader_idx);
            bool editable = (leader.action == RebaseAction.REWORD) || is_squash_group;
            string title = is_squash_group
                ? _("Consolidated Commit Message (Squash)")
                : (leader.action == RebaseAction.REWORD
                    ? _("Reword Commit Message (%s)").printf (leader.short_oid)
                    : _("Commit Message (%s — read-only unless Reword or Squash)").printf (leader.short_oid));
            string text = effective_message_for_leader (leader_idx);
            message_title = title;
            message_editable = editable;
            selected_message_text = text;
            message_editor_sync (text, editable, title);
        }

        private void validate () {
            if (loading) {
                can_start = false;
                return;
            }
            // If load set a permanent refusal (detached head / merges / empty) keep it when rows.size == 0
            if (rows.size == 0) {
                can_start = false;
                all_dropped = false;
                return;
            }

            string? err = null;
            int drops = 0;
            int squashes = 0;
            int rewords = 0;
            int edits = 0;

            for (int i = 0; i < rows.size; i++) {
                var r = rows.get (i);
                switch (r.action) {
                    case RebaseAction.DROP: drops++; break;
                    case RebaseAction.SQUASH:
                    case RebaseAction.FIXUP: squashes++; break;
                    case RebaseAction.REWORD: rewords++; break;
                    case RebaseAction.EDIT: edits++; break;
                    default: break;
                }
            }

            // First row and any row before first non-drop commit cannot be Squash or Fixup
            if (rows.get (0).action == RebaseAction.SQUASH || rows.get (0).action == RebaseAction.FIXUP) {
                err = _("The first commit cannot be Squash or Fixup.");
            } else {
                bool saw_kept = false;
                for (int i = 0; i < rows.size; i++) {
                    var a = rows.get (i).action;
                    if (a == RebaseAction.DROP) continue;
                    if ((a == RebaseAction.SQUASH || a == RebaseAction.FIXUP) && !saw_kept) {
                        err = _("A Squash or Fixup commit needs a preceding non-dropped commit.");
                        break;
                    }
                    saw_kept = true;
                }
            }

            if (err == null) {
                for (int i = 0; i < rows.size; i++) {
                    var r = rows.get (i);
                    if (r.action == RebaseAction.REWORD || has_squash_followers (i)) {
                        if (effective_message_for_leader (i).strip () == "") {
                            err = _("Reword and Squash messages cannot be empty.");
                            break;
                        }
                    }
                }
            }

            all_dropped = (drops == rows.size && rows.size > 0);
            validation_error = err;
            can_start = (err == null);

            var parts = new Gee.ArrayList<string> ();
            parts.add (ngettext ("1 commit", "%d commits", (ulong) rows.size).printf (rows.size));
            if (squashes > 0) parts.add (_("%d squash/fixup").printf (squashes));
            if (rewords > 0) parts.add (_("%d reword").printf (rewords));
            if (edits > 0) parts.add (_("%d edit").printf (edits));
            if (drops > 0) parts.add (_("%d drop").printf (drops));
            summary_text = string.joinv (" · ", parts.to_array ());
        }

        private void recompute_state (bool emit_rows) {
            validate ();
            sync_message_editor ();
            if (emit_rows) {
                rows_changed ();
            }
        }

        /**
         * Prepares interactive rebase plan files (`expected`, `todo`, `msg-<n>`) in memory on the
         * returned {@link RebaseRequest} for atomic materialization inside the write job.
         */
        public RebaseRequest build_request () throws GLib.Error {
            validate ();
            if (!can_start) {
                throw new GitError.FAILED (validation_error ?? _("Interactive rebase plan is not valid."));
            }
            string? git_path = session.info.git_dir.get_path ();
            if (git_path == null) {
                throw new GitError.FAILED (_("Repository .git directory path is unavailable."));
            }
            string plan_dir = GLib.Path.build_filename (git_path, "nogit-rebase");
            var plan_files = new Gee.HashMap<string, string> ();

            var exp_sb = new GLib.StringBuilder ();
            foreach (string oid in original_oids) {
                exp_sb.append (oid);
                exp_sb.append_c ('\n');
            }
            plan_files.set ("expected", exp_sb.str);

            var todo_sb = new GLib.StringBuilder ();
            int msg_seq = 0;
            for (int i = 0; i < rows.size; i++) {
                var r = rows.get (i);
                switch (r.action) {
                    case RebaseAction.DROP:
                        todo_sb.append_printf ("drop %s %s\n", r.oid.hex, r.subject);
                        break;
                    case RebaseAction.SQUASH:
                    case RebaseAction.FIXUP:
                        todo_sb.append_printf ("fixup %s %s\n", r.oid.hex, r.subject);
                        // If this ends a squash group, emit exec commit --amend -F msg-N
                        bool ends_group = true;
                        for (int j = i + 1; j < rows.size; j++) {
                            var na = rows.get (j).action;
                            if (na == RebaseAction.DROP) continue;
                            ends_group = (na != RebaseAction.SQUASH && na != RebaseAction.FIXUP);
                            break;
                        }
                        if (ends_group) {
                            int lidx = squash_leader_for (i);
                            if (lidx >= 0) {
                                string msg_name = "msg-%d".printf (++msg_seq);
                                string msg_path = GLib.Path.build_filename (plan_dir, msg_name);
                                string txt = effective_message_for_leader (lidx).chomp () + "\n";
                                plan_files.set (msg_name, txt);
                                todo_sb.append_printf (
                                    "exec git commit --amend --no-verify -q -F '%s'\n",
                                    msg_path.replace ("'", "'\\''")
                                );
                            }
                        }
                        break;
                    case RebaseAction.EDIT:
                        todo_sb.append_printf ("edit %s %s\n", r.oid.hex, r.subject);
                        break;
                    case RebaseAction.REWORD:
                        todo_sb.append_printf ("pick %s %s\n", r.oid.hex, r.subject);
                        if (!has_squash_followers (i)) {
                            string msg_name = "msg-%d".printf (++msg_seq);
                            string msg_path = GLib.Path.build_filename (plan_dir, msg_name);
                            string txt = effective_message_for_leader (i).chomp () + "\n";
                            plan_files.set (msg_name, txt);
                            todo_sb.append_printf (
                                "exec git commit --amend --no-verify -q -F '%s'\n",
                                msg_path.replace ("'", "'\\''")
                            );
                        }
                        break;
                    case RebaseAction.PICK:
                    default:
                        todo_sb.append_printf ("pick %s %s\n", r.oid.hex, r.subject);
                        break;
                }
            }
            plan_files.set ("todo", todo_sb.str);

            var req = new RebaseRequest ();
            req.upstream = base_ref;
            req.interactive_dir = plan_dir;
            req.interactive_plan_files = plan_files;
            return req;
        }
    }
}
