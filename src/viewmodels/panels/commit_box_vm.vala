using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Collects Commit entries pushed by a {@link GitBackend.log} stream.
     */
    internal class CommitListSink : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items { get; private set; }

        public CommitListSink () {
            items = new Gee.ArrayList<Commit> ();
        }

        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    /**
     * Pure helper logic shared between embedded commit boxes and the Commit dialog.
     */
    public class CommitHelpers : GLib.Object {
        public static bool has_identity (ConfigSnapshot? cfg) {
            if (cfg == null) {
                return false;
            }
            string? name = cfg.get_string ("user.name");
            string? email = cfg.get_string ("user.email");
            return name != null && name.strip () != "" && email != null && email.strip () != "";
        }

        /**
         * Validates an optional author override ("Name <mail>").
         * Returns null if empty or valid, otherwise a user-facing validation message.
         */
        public static string? validate_author (string? author_text) {
            if (author_text == null || author_text.strip () == "") {
                return null;
            }
            string trimmed = author_text.strip ();
            int lt = trimmed.index_of_char ('<');
            int gt = trimmed.last_index_of_char ('>');
            if (lt <= 0 || gt <= lt + 1) {
                return "Author must be formatted as Name <email>";
            }
            string tail = trimmed.substring (gt + 1).strip ();
            if (tail != "") {
                return "Author must be formatted as Name <email>";
            }
            string name = trimmed.substring (0, lt).strip ();
            string email = trimmed.substring (lt + 1, gt - lt - 1).strip ();
            if (name == "" || name.contains (">") || email == "" ||
                email.contains (" ") || email.contains ("<") || !email.contains ("@")) {
                return "Author must be formatted as Name <email>";
            }
            return null;
        }

        public static string format_amend_note (HeadInfo? head) {
            if (head == null || head.unborn || head.oid == null) {
                return "";
            }
            return "Amending %s".printf (head.oid.short_hex ());
        }

        public static string format_branch_target (HeadInfo? head) {
            if (head == null) {
                return "HEAD";
            }
            if (head.detached) {
                return head.oid != null ? "HEAD (%s)".printf (head.oid.short_hex ()) : "HEAD (detached)";
            }
            if (head.branch != null && head.branch != "") {
                return head.branch;
            }
            return head.unborn ? "Unborn" : "HEAD";
        }

        public static bool has_staged_entries (StatusSnapshot? status) {
            return status != null && status.has_staged;
        }

        public static async string? load_amend_message (RepositorySession session, GLib.Cancellable? c = null) {
            if (session.head == null || session.head.unborn || session.head.oid == null) {
                return null;
            }
            try {
                var details = yield session.backend.commit_details (session.info, session.head.oid, c);
                return details.message;
            } catch (GLib.Error e) {
                return null;
            }
        }

        public static async string? load_merge_msg (RepositorySession session, GLib.Cancellable? c = null) {
            try {
                string? raw = yield session.backend.read_git_file (session.info, "MERGE_MSG", c);
                if (raw == null || raw.strip () == "") {
                    raw = yield session.backend.read_git_file (session.info, "SQUASH_MSG", c);
                }
                if (raw == null || raw.strip () == "") {
                    return null;
                }
                return raw.chomp ();
            } catch (GLib.Error e) {
                return null;
            }
        }

        public static async Gee.List<string> load_message_history (
            RepositorySession session,
            SettingsService? settings,
            GLib.Cancellable? c = null
        ) {
            var history = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            string? author_filter = null;
            if (session.config != null) {
                string? email = session.config.get_string ("user.email");
                string? name = session.config.get_string ("user.name");
                if (email != null && email.strip () != "") {
                    author_filter = email.strip ();
                } else if (name != null && name.strip () != "") {
                    author_filter = name.strip ();
                }
            }

            if (session.head != null && !session.head.unborn) {
                var q = new LogQuery ();
                q.max_count = 20;
                q.author = author_filter;
                var sink = new CommitListSink ();
                try {
                    yield session.backend.log (session.info, q, sink, c);
                    foreach (var cm in sink.items) {
                        string subj = cm.subject != null ? cm.subject.strip () : "";
                        if (subj != "" && seen.add (subj)) {
                            history.add (subj);
                            if (history.size >= 20) {
                                break;
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    // Best-effort history lookup; fall back to any stored messages below.
                }
            }

            if (history.size == 0 && settings != null) {
                foreach (string m in settings.recent_commit_messages) {
                    string subj = m.strip ();
                    if (subj != "" && seen.add (subj)) {
                        history.add (subj);
                        if (history.size >= 20) {
                            break;
                        }
                    }
                }
            }
            return history.read_only_view;
        }

        public static void record_commit_success (
            RepositorySession session,
            SettingsService? settings,
            string message
        ) {
            if (settings == null) {
                return;
            }
            settings.set_commit_draft (session.repo_key, "");
            string trimmed = message.strip ();
            if (trimmed != "") {
                settings.add_commit_message (trimmed);
            }
        }

        public static async OpOutcome? execute_commit (
            RepositorySession session,
            SettingsService? settings,
            CommitRequest req,
            out string? error_out
        ) {
            error_out = null;
            if (!has_identity (session.config)) {
                error_out = "Configure user.name and user.email in Repository Settings before committing.";
                return null;
            }
            string? author_err = validate_author (req.author);
            if (author_err != null) {
                error_out = author_err;
                return null;
            }
            var ops = session.operations;
            if (ops == null) {
                error_out = "Repository operations are not available.";
                return null;
            }
            var outcome = yield ops.commit (req);
            if (outcome.ok) {
                record_commit_success (session, settings, req.message);
            } else {
                error_out = outcome.error != null ? outcome.error.message : "Commit failed";
            }
            return outcome;
        }
    }

    /**
     * Manages per-repo draft loading/saving, MERGE_MSG prefill, and amend message prefill/restore
     * so embedded commit boxes and the full Commit dialog never duplicate draft logic.
     */
    public class CommitDraftHelper : GLib.Object {
        private weak RepositorySession? session;
        private weak SettingsService? settings;
        private string saved_non_amend = "";
        private GLib.Cancellable? pending_cancel = null;
        public bool suppress_save { get; private set; default = false; }
        /* Drafts are written after typing pauses (not to GSettings on every keystroke). */
        public const uint DRAFT_SAVE_DELAY_MS = 500;
        private uint save_source = 0;
        private string pending_text = "";

        public CommitDraftHelper (RepositorySession session, SettingsService? settings) {
            this.session = session;
            this.settings = settings;
        }

        public void cancel_pending () {
            if (pending_cancel != null) {
                pending_cancel.cancel ();
                pending_cancel = null;
            }
        }

        public void save_draft (string text, bool is_amend) {
            if (suppress_save || is_amend || session == null || settings == null) {
                return;
            }
            pending_text = text;
            if (save_source == 0) {
                save_source = GLib.Timeout.add (DRAFT_SAVE_DELAY_MS, on_save_timeout);
            }
        }

        private bool on_save_timeout () {
            save_source = 0;
            flush_draft ();
            return GLib.Source.REMOVE;
        }

        /** Writes a pending draft now (dispose, commit). */
        public void flush_draft () {
            if (save_source != 0) {
                GLib.Source.remove (save_source);
                save_source = 0;
                if (session != null && settings != null) {
                    settings.set_commit_draft (session.repo_key, pending_text);
                }
            } else if (pending_text != "" && session != null && settings != null) {
                settings.set_commit_draft (session.repo_key, pending_text);
                pending_text = "";
            }
        }

        /** Forgets a pending draft (the message was committed). */
        public void drop_pending () {
            if (save_source != 0) {
                GLib.Source.remove (save_source);
                save_source = 0;
            }
            pending_text = "";
        }

        public async string? load_initial_draft () {
            var sess = session;
            if (sess == null) {
                return null;
            }
            if (settings != null) {
                string saved = settings.get_commit_draft (sess.repo_key);
                if (saved != "") {
                    return saved;
                }
            }
            return yield CommitHelpers.load_merge_msg (sess);
        }

        public string? begin_amend_toggle (string current_text, bool amend_on) {
            cancel_pending ();
            if (amend_on) {
                saved_non_amend = current_text;
                return null;
            }
            suppress_save = true;
            return saved_non_amend;
        }

        public void finish_restore () {
            suppress_save = false;
        }

        public async string? fetch_amend_message () {
            var sess = session;
            if (sess == null) {
                return null;
            }
            cancel_pending ();
            var cancel = new GLib.Cancellable ();
            pending_cancel = cancel;
            string? msg = yield CommitHelpers.load_amend_message (sess, cancel);
            if (cancel.is_cancelled ()) {
                return null;
            }
            return msg;
        }
    }

    /**
     * Shared view model for embedded commit boxes (Working Tree panel and Standard Local Files).
     * Commits currently staged index changes, or amends HEAD when requested.
     */
    public class CommitBoxViewModel : RepositoryViewModel {
        public SettingsService? settings { get; construct; default = null; }

        public string message { get; set; default = ""; }
        public bool amend { get; set; default = false; }
        public bool can_amend { get; private set; default = false; }
        public string? amend_note { get; private set; default = null; }
        public bool can_commit { get; private set; default = false; }
        public bool committing { get; private set; default = false; }
        public bool identity_missing { get; private set; default = false; }
        public string? commit_error { get; private set; default = null; }
        public string branch_label { get; private set; default = "HEAD"; }
        /** Unresolved conflicts: git refuses to commit until they are resolved. */
        public uint conflict_count { get; private set; default = 0; }
        public bool push_after_commit { get; set; default = false; }
        public bool generating_message { get; private set; default = false; }
        public string? generate_error { get; private set; default = null; }

        private CommitDraftHelper draft_helper;
        private GLib.Cancellable? gen_cancel = null;
        private bool awaiting_retry = false;
        private ulong msg_sig = 0;
        private ulong amend_sig = 0;
        private ulong ops_sig = 0;
        private ulong drafts_sig = 0;

        public signal void commit_succeeded ();
        public signal void commit_and_push_requested (Oid? commit_oid);

        public CommitBoxViewModel (RepositorySession session, SettingsService? settings = null) {
            Object (session: session, settings: settings);
        }

        construct {
            draft_helper = new CommitDraftHelper (session, settings);
            msg_sig = notify["message"].connect (on_message_changed);
            amend_sig = notify["amend"].connect (on_amend_changed);
            if (session.operations != null) {
                ops_sig = session.operations.operation_finished.connect (on_operation_finished);
            }
            if (settings != null) {
                drafts_sig = settings.changed.connect (on_settings_changed);
            }
            sync_from_session ();
            recompute ();
            init_draft.begin ();
        }

        /** Flushes any pending debounced draft immediately so external actions read the latest text. */
        public void flush_draft () {
            draft_helper.flush_draft ();
        }

        public override void dispose_vm () {
            cancel_generate ();
            draft_helper.cancel_pending ();
            draft_helper.flush_draft ();
            if (msg_sig != 0) {
                disconnect (msg_sig);
                msg_sig = 0;
            }
            if (amend_sig != 0) {
                disconnect (amend_sig);
                amend_sig = 0;
            }
            if (ops_sig != 0 && session.operations != null) {
                session.operations.disconnect (ops_sig);
                ops_sig = 0;
            }
            if (drafts_sig != 0 && settings != null) {
                settings.disconnect (drafts_sig);
                drafts_sig = 0;
            }
            base.dispose_vm ();
        }

        private void on_settings_changed (string key) {
            if (key != "commit-drafts") {
                return;
            }
            if (settings == null || amend || committing) {
                return;
            }
            string d = settings.get_commit_draft (session.repo_key);
            if (d != "" && d != message) {
                draft_helper.drop_pending ();
                message = d;
            }
        }

        private async void init_draft () {
            string? initial = yield draft_helper.load_initial_draft ();
            if (initial != null && !amend && message == "") {
                message = initial;
            }
        }

        protected override void on_head_changed () {
            recompute ();
        }

        protected override void on_status_changed () {
            recompute ();
        }

        protected override void on_config_changed () {
            recompute ();
        }

        private void on_message_changed () {
            commit_error = null;
            draft_helper.save_draft (message, amend);
            recompute ();
        }

        private void on_amend_changed () {
            commit_error = null;
            if (amend) {
                if (!can_amend) {
                    amend = false;
                    return;
                }
                amend_note = CommitHelpers.format_amend_note (session.head);
                draft_helper.begin_amend_toggle (message, true);
                apply_amend_prefill.begin ();
            } else {
                amend_note = null;
                string? restored = draft_helper.begin_amend_toggle (message, false);
                if (restored != null) {
                    message = restored;
                }
                draft_helper.finish_restore ();
            }
            recompute ();
        }

        /* The HEAD message the amend prefill put in the box; edits are measured against it. */
        private string? amend_baseline = null;

        /** True while amend is on and the message differs from the HEAD message it was prefilled with. */
        public bool amend_message_dirty {
            get { return amend && amend_baseline != null && message != amend_baseline; }
        }

        private async void apply_amend_prefill () {
            string? msg = yield draft_helper.fetch_amend_message ();
            if (msg != null && amend) {
                message = msg.chomp ();
                amend_baseline = message;
            }
        }

        private void on_operation_finished (OpOutcome outcome) {
            if (!awaiting_retry || !outcome.is_commit) {
                return;   // other operations do not end the wait for a retried commit
            }
            awaiting_retry = false;
            if (outcome.ok && outcome.commit_oid != null) {
                CommitHelpers.record_commit_success (session, settings, message);
                commit_error = null;
                if (amend) {
                    amend = false;
                    amend_note = null;
                }
                if (message != "") {
                    message = "";
                }
                recompute ();
                commit_succeeded ();
                if (push_after_commit) {
                    commit_and_push_requested (outcome.commit_oid);
                }
            }
        }

        private void recompute () {
            bool unborn = (session.head == null || session.head.unborn || session.head.oid == null);
            can_amend = !unborn;
            if (amend && !can_amend) {
                amend = false;
                amend_note = null;
            } else if (amend) {
                amend_note = CommitHelpers.format_amend_note (session.head);
            }
            branch_label = CommitHelpers.format_branch_target (session.head);
            identity_missing = !CommitHelpers.has_identity (session.config);
            bool has_staged = CommitHelpers.has_staged_entries (session.status);
            uint conflicts = session.status != null ? session.status.conflict_count : 0;
            conflict_count = conflicts;
            can_commit = !committing && !identity_missing && conflicts == 0 && message.strip () != ""
                && (has_staged || amend);
        }

        public async bool commit () {
            if (committing) {
                return false;
            }
            committing = true;
            commit_error = null;
            recompute ();

            var req = new CommitRequest () {
                message = message,
                amend = amend
            };
            string? err;
            var outcome = yield CommitHelpers.execute_commit (session, settings, req, out err);

            committing = false;
            if (outcome != null && outcome.ok) {
                awaiting_retry = false;
                commit_error = null;
                amend = false;
                amend_note = null;
                message = "";
                recompute ();
                commit_succeeded ();
                if (push_after_commit) {
                    commit_and_push_requested (outcome.commit_oid);
                }
                return true;
            }
            awaiting_retry = (outcome != null && outcome.error is GitError.HOOK_FAILED);
            commit_error = err ?? "Commit failed";
            recompute ();
            return false;
        }

        public void cancel_generate () {
            if (gen_cancel != null) {
                gen_cancel.cancel ();
                gen_cancel = null;
            }
            generating_message = false;
        }

        public async void generate_message_async (
            AgentService agents,
            AgentProviderId provider,
            string prompt
        ) {
            cancel_generate ();
            var cancel = new GLib.Cancellable ();
            gen_cancel = cancel;
            generating_message = true;
            generate_error = null;
            try {
                GLib.File? wd = session.info.work_tree ?? session.info.git_dir;
                string reply = yield agents.run_one_shot_async (provider, prompt, wd, 120, cancel);
                if (!cancel.is_cancelled () && reply != "") {
                    message = reply;
                }
            } catch (GLib.Error e) {
                if (!(e is GLib.IOError.CANCELLED)) {
                    generate_error = e.message;
                }
            } finally {
                if (gen_cancel == cancel) {
                    gen_cancel = null;
                }
                generating_message = false;
            }
        }
    }
}
