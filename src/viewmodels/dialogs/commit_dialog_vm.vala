using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One row of the commit dialog's file checklist. */
    public class CommitFileItem : GLib.Object {
        public string path { get; construct; }
        public string name { get; construct; }
        public string relative_dir { get; construct; }
        /** Old path of a rename (committed together with the new path). */
        public string? orig_path { get; construct; }
        public bool is_conflict { get; construct; }
        public FileStatus status { get; construct; }
        /** Position in the list (used by the view for alternating row colours). */
        public uint position { get; construct; }
        public bool checked { get; set; }

        public CommitFileItem (
            StatusEntry entry,
            FileStatus status,
            uint position,
            bool initially_checked = true
        ) {
            Object (
                path: entry.path,
                name: GLib.Path.get_basename (entry.path),
                relative_dir: GLib.Path.get_dirname (entry.path),
                orig_path: entry.orig_path,
                is_conflict: entry.conflict != ConflictKind.NONE,
                status: status,
                position: position,
                checked: initially_checked
            );
        }
    }

    /**
     * Commit dialog: choose local vs staged changes, pick files, write a message.
     *
     * The checks follow the index: while something is staged the staged files are checked and
     * the rest are not (nothing staged: every file is checked). A file the user checks or
     * unchecks keeps that choice across status refreshes. Checks that match the index exactly
     * commit the index as staged (also the staged part only of a partly staged file).
     *
     * Commands (insert `actions` as "dialog"): select_all, deselect_all, invert_selection.
     */
    public class CommitDialogViewModel : ViewModel {
        private Gee.List<StatusEntry> local_files;
        private Gee.List<StatusEntry> staged_files;
        /** Checks the user set (path -> checked); other files follow the index. */
        private Gee.Map<string, bool> check_overrides = new Gee.HashMap<string, bool> ();
        private bool bulk_update = false;

        public RepositorySession? session { get; private set; default = null; }
        public SettingsService? settings { get; private set; default = null; }
        private CommitDraftHelper? draft_helper = null;
        private bool awaiting_retry = false;

        private ulong status_sig = 0;
        private ulong head_sig = 0;
        private ulong config_sig = 0;
        private ulong state_sig = 0;
        private ulong ops_sig = 0;

        /** CommitFileItem rows for the current mode. */
        public GLib.ListStore files { get; private set; }

        /** false: Local Changes, true: Staged Changes. */
        public bool staged_mode { get; set; default = false; }
        public string message { get; set; default = ""; }
        public bool more_options { get; set; default = false; }
        public bool amend { get; set; default = false; }
        public bool can_amend { get; private set; default = true; }
        public string? amend_note { get; private set; default = null; }
        public bool sign_off { get; set; default = false; }
        public bool no_verify { get; set; default = false; }
        public string author { get; set; default = ""; }
        public string? author_error { get; private set; default = null; }
        public bool committing { get; private set; default = false; }
        public string? commit_error { get; private set; default = null; }
        public bool identity_missing { get; private set; default = false; }
        public Gee.List<string> message_history { get; private set; }

        public uint total_count { get; private set; default = 0; }
        public uint checked_count { get; private set; default = 0; }
        /** "8 files (~8)" when all are checked, otherwise "3 of 8 files selected". */
        public string summary_text { get; private set; default = ""; }
        public bool can_commit { get; private set; default = false; }
        /**
         * Why the commit works differently or not at all right now: a merge (cherry-pick,
         * revert) in progress commits the whole index; unresolved conflicts block committing.
         */
        public string? state_note { get; private set; default = null; }
        /** A merge / cherry-pick / revert is being concluded: the whole index is committed. */
        public bool concluding_operation { get; private set; default = false; }
        public uint conflict_count { get; private set; default = 0; }
        /** A merge is in progress (MERGE_HEAD): the user may commit it as a merge or a normal commit. */
        public bool can_choose_merge_commit { get; private set; default = false; }
        /** With {@link can_choose_merge_commit}: record the merged commit as second parent. */
        public bool merge_commit { get; set; default = true; }
        public Oid? last_committed_oid { get; private set; default = null; }
        public bool pending_push_after_commit { get; private set; default = false; }

        public bool generating_message { get; private set; default = false; }
        public string generate_button_label { get; private set; default = ""; }

        construct {
            generate_button_label = _("Generate Message");
        }
        public string? generate_error { get; private set; default = null; }
        public string? pending_generated_message { get; private set; default = null; }

        private bool edited_since_gen = false;
        private string? message_at_gen_start = null;
        private GLib.Cancellable? gen_cancel = null;

        public signal void history_changed ();
        public signal void commit_succeeded ();
        public signal void commit_and_push_succeeded (Oid? oid);
        public signal void continue_sequence_offered (string op_word, int commits_left);

        public CommitDialogViewModel (
            Gee.List<StatusEntry> local_files,
            Gee.List<StatusEntry> staged_files,
            Gee.Set<string>? unchecked_paths = null
        ) {
            this.local_files = local_files;
            this.staged_files = staged_files;
            if (unchecked_paths != null) {
                foreach (var p in unchecked_paths) {
                    check_overrides.set (p, false);
                }
            }
            files = new GLib.ListStore (typeof (CommitFileItem));
            message_history = new Gee.ArrayList<string> ().read_only_view;

            init_commands_and_signals ();
            reload ();
        }

        public CommitDialogViewModel.for_session (
            RepositorySession session,
            SettingsService? settings = null
        ) {
            this.session = session;
            this.settings = settings;
            this.local_files = new Gee.ArrayList<StatusEntry> ();
            this.staged_files = new Gee.ArrayList<StatusEntry> ();
            this.draft_helper = new CommitDraftHelper (session, settings);
            files = new GLib.ListStore (typeof (CommitFileItem));
            message_history = new Gee.ArrayList<string> ().read_only_view;

            init_commands_and_signals ();
            status_sig = session.status_changed.connect (on_session_status_changed);
            head_sig = session.head_changed.connect (on_session_head_changed);
            config_sig = session.config_changed.connect (on_session_config_changed);
            state_sig = session.state_changed.connect (on_session_config_changed);   // merge started / ended
            if (session.operations != null) {
                ops_sig = session.operations.operation_finished.connect (on_operation_finished);
            }

            sync_session_entries ();
            sync_session_meta ();
            reload ();
            load_session_extras.begin ();
        }

        private void init_commands_and_signals () {
            add_command ("select_all").activate.connect (on_select_all);
            add_command ("deselect_all").activate.connect (on_deselect_all);
            add_command ("invert_selection").activate.connect (on_invert_selection);

            notify["staged-mode"].connect (on_mode_changed);
            notify["message"].connect (on_message_changed);
            notify["amend"].connect (on_amend_changed);
            notify["author"].connect (on_author_changed);
            notify["merge-commit"].connect (on_merge_commit_changed);
        }

        private void on_merge_commit_changed () {
            sync_session_meta ();
        }

        public override void dispose_vm () {
            cancel_generate ();
            if (draft_helper != null) {
                draft_helper.cancel_pending ();
                draft_helper.flush_draft ();
            }
            if (session != null) {
                if (status_sig != 0) {
                    session.disconnect (status_sig);
                    status_sig = 0;
                }
                if (head_sig != 0) {
                    session.disconnect (head_sig);
                    head_sig = 0;
                }
                if (config_sig != 0) {
                    session.disconnect (config_sig);
                    config_sig = 0;
                }
                if (state_sig != 0) {
                    session.disconnect (state_sig);
                    state_sig = 0;
                }
                if (ops_sig != 0 && session.operations != null) {
                    session.operations.disconnect (ops_sig);
                    ops_sig = 0;
                }
            }
            base.dispose_vm ();
        }

        private async void load_session_extras () {
            if (draft_helper == null || session == null) {
                return;
            }
            string? initial = yield draft_helper.load_initial_draft ();
            if (initial != null && !amend && message == "") {
                message = initial;
            }
            var hist = yield CommitHelpers.load_message_history (session, settings);
            message_history = hist;
            history_changed ();
        }

        private void sync_session_entries () {
            var loc = new Gee.ArrayList<StatusEntry> ();
            var stg = new Gee.ArrayList<StatusEntry> ();
            if (session != null && session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.worktree_status != FileStatus.UNMODIFIED || e.index_status != FileStatus.UNMODIFIED) {
                        loc.add (e);
                    }
                    if (e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED) {
                        stg.add (e);
                    }
                }
            }
            local_files = loc;
            staged_files = stg;
        }

        private void sync_session_meta () {
            if (session == null) {
                return;
            }
            bool unborn = (session.head == null || session.head.unborn || session.head.oid == null);
            can_amend = !unborn;
            if (amend && !can_amend) {
                amend = false;
                amend_note = null;
            } else if (amend) {
                amend_note = CommitHelpers.format_amend_note (session.head);
            }
            identity_missing = !CommitHelpers.has_identity (session.config);
            var st = session.state;
            concluding_operation = st == RepoState.MERGING || st == RepoState.SQUASH_MERGING
                || st == RepoState.CHERRY_PICKING || st == RepoState.REVERTING;
            can_choose_merge_commit = (st == RepoState.MERGING);
            uint conflicts = 0;
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.conflict != ConflictKind.NONE) {
                        conflicts++;
                    }
                }
            }
            conflict_count = conflicts;
            if (conflicts > 0) {
                state_note = ngettext (
                    "Resolve the conflicted file before committing.",
                    "Resolve the %u conflicted files before committing.",
                    conflicts
                ).printf (conflicts);
            } else if (concluding_operation) {
                string op_word = _("merge");
                if (st == RepoState.MERGING && !merge_commit) {
                    op_word = _("merge as a normal commit");
                } else if (st == RepoState.SQUASH_MERGING) {
                    op_word = _("squash merge");
                } else if (st == RepoState.CHERRY_PICKING) {
                    op_word = _("cherry-pick");
                } else if (st == RepoState.REVERTING) {
                    op_word = _("revert");
                }
                state_note = _("Concluding the %s: all staged changes are committed.").printf (op_word);
            } else {
                state_note = null;
            }
        }

        private void on_session_status_changed () {
            sync_session_entries ();
            // The user's own checks stay (also for later mode switches); the rest follow the index.
            sync_session_meta ();
            reload ();
        }

        private void on_session_head_changed () {
            sync_session_meta ();
            recompute ();
        }

        private void on_session_config_changed () {
            sync_session_meta ();
            recompute ();
        }

        private void on_operation_finished (OpOutcome outcome) {
            if (!awaiting_retry || session == null || !outcome.is_commit) {
                return;   // other operations do not end the wait for a retried commit
            }
            awaiting_retry = false;
            if (outcome.ok && outcome.commit_oid != null) {
                last_committed_oid = outcome.commit_oid;
                CommitHelpers.record_commit_success (session, settings, message);
                commit_error = null;
                amend = false;
                amend_note = null;
                message = "";
                recompute ();
                emit_post_commit_signals ();
            } else {
                pending_push_after_commit = false;
            }
        }

        public void set_all_checked (bool active) {
            bulk_update = true;
            for (uint i = 0; i < files.get_n_items (); i++) {
                var item = (CommitFileItem) files.get_item (i);
                item.checked = active;
                check_overrides.set (item.path, active);
            }
            bulk_update = false;
            recompute ();
        }

        public void invert_selection () {
            bulk_update = true;
            for (uint i = 0; i < files.get_n_items (); i++) {
                var item = (CommitFileItem) files.get_item (i);
                item.checked = !item.checked;
                check_overrides.set (item.path, item.checked);
            }
            bulk_update = false;
            recompute ();
        }

        /* Without a choice of the user's: staged files when something is staged, else all. */
        private bool default_checked (StatusEntry entry, Gee.Set<string> staged_paths) {
            return staged_mode || staged_paths.size == 0 || staged_paths.contains (entry.path);
        }

        /* Files with staged changes (a conflict is in the index but is not staged). */
        private Gee.Set<string> staged_path_set () {
            var set = new Gee.HashSet<string> ();
            foreach (var e in staged_files) {
                if (e.staged && e.conflict == ConflictKind.NONE) {
                    set.add (e.path);
                }
            }
            return set;
        }

        /**
         * The checked files are exactly the staged ones (none other, none missing): committing
         * them is committing the index.
         */
        public bool checks_match_index () {
            var staged_paths = staged_path_set ();
            if (staged_paths.size == 0) {
                return false;
            }
            uint checked_staged = 0;
            for (uint i = 0; i < files.get_n_items (); i++) {
                var item = (CommitFileItem) files.get_item (i);
                if (!item.checked) {
                    continue;
                }
                if (!staged_paths.contains (item.path)) {
                    return false;
                }
                checked_staged++;
            }
            return checked_staged == staged_paths.size;
        }

        private void reload () {
            for (uint i = 0; i < files.get_n_items (); i++) {
                ((CommitFileItem) files.get_item (i)).notify["checked"].disconnect (on_item_checked);
            }
            var source = staged_mode ? staged_files : local_files;
            var staged_paths = staged_path_set ();
            var items = new GLib.Object[source.size];
            for (int i = 0; i < source.size; i++) {
                var entry = source.get (i);
                // Local changes include staged ones: a file changed only in the index (e.g. a
                // newly added file) shows its index status instead of "unmodified".
                FileStatus st = staged_mode || entry.worktree_status == FileStatus.UNMODIFIED
                    ? entry.index_status
                    : entry.worktree_status;
                bool init_checked = check_overrides.has_key (entry.path)
                    ? check_overrides.get (entry.path)
                    : default_checked (entry, staged_paths);
                var item = new CommitFileItem (entry, st, (uint) i, init_checked);
                item.notify["checked"].connect (on_item_checked);
                items[i] = item;
            }
            files.splice (0, files.get_n_items (), items);
            recompute ();
        }

        private void recompute () {
            uint total = files.get_n_items ();
            uint checked = 0;
            for (uint i = 0; i < total; i++) {
                if (((CommitFileItem) files.get_item (i)).checked) {
                    checked++;
                }
            }
            total_count = total;
            checked_count = checked;
            summary_text = (checked == total)
                ? ngettext ("%u file (~%u)", "%u files (~%u)", total).printf (total, total)
                : ngettext ("%u of %u file selected", "%u of %u files selected", total).printf (checked, total);
            bool has_files = concluding_operation ? (staged_files.size > 0 || amend) : (checked > 0 || amend);
            can_commit = !committing && !identity_missing && author_error == null && conflict_count == 0
                && has_files && message.strip ().length > 0;
        }

        private void on_item_checked (GLib.Object obj, GLib.ParamSpec pspec) {
            if (bulk_update) {
                return;
            }
            var item = obj as CommitFileItem;
            if (item != null) {
                check_overrides.set (item.path, item.checked);
            }
            recompute ();
        }

        private void on_mode_changed () {
            reload ();
        }

        private void on_message_changed () {
            commit_error = null;
            if (generating_message && message != message_at_gen_start) {
                edited_since_gen = true;
            }
            if (draft_helper != null) {
                draft_helper.save_draft (message, amend);
            }
            recompute ();
        }

        private void on_author_changed () {
            commit_error = null;
            author_error = CommitHelpers.validate_author (author);
            recompute ();
        }

        private void on_amend_changed () {
            commit_error = null;
            if (amend) {
                if (!can_amend) {
                    amend = false;
                    return;
                }
                if (session != null) {
                    amend_note = CommitHelpers.format_amend_note (session.head);
                }
                if (draft_helper != null) {
                    draft_helper.begin_amend_toggle (message, true);
                    apply_amend_prefill.begin ();
                }
            } else {
                amend_note = null;
                if (draft_helper != null) {
                    string? restored = draft_helper.begin_amend_toggle (message, false);
                    if (restored != null) {
                        message = restored;
                    }
                    draft_helper.finish_restore ();
                }
            }
            recompute ();
        }

        private async void apply_amend_prefill () {
            if (draft_helper == null) {
                return;
            }
            string? msg = yield draft_helper.fetch_amend_message ();
            if (msg != null && amend) {
                message = msg.chomp ();
            }
        }

        public Gee.List<string> selected_paths () {
            var list = new Gee.ArrayList<string> ();
            for (uint i = 0; i < files.get_n_items (); i++) {
                var item = (CommitFileItem) files.get_item (i);
                if (item.checked) {
                    list.add (item.path);
                    if (item.orig_path != null && item.orig_path != "" && item.orig_path != item.path) {
                        list.add (item.orig_path);   // a rename commits both sides
                    }
                }
            }
            return list;
        }

        public async bool commit () {
            if (session == null) {
                commit_succeeded ();
                return true;
            }
            if (committing) {
                return false;
            }
            committing = true;
            commit_error = null;
            recompute ();

            var selected = selected_paths ();
            Gee.List<string>? only_paths = null;
            Gee.List<string>? index_paths = null;
            if (concluding_operation) {
                // git refuses partial commits while concluding a merge: commit the whole index.
            } else if (staged_mode) {
                if (selected.size > 0 && selected.size < (int) files.get_n_items ()) {
                    index_paths = selected;   // their staged content; the rest stays staged
                }
            } else if (checks_match_index ()) {
                // Local changes checked as staged: commit the index as it is, so a partly staged
                // file commits its staged part only (the rest stays a local change).
            } else {
                // Local changes: exactly the checked files' working-tree content. With amend and
                // nothing checked this amends the message only (the index is not swept in).
                only_paths = selected;
            }

            string? author_val = (author.strip () != "") ? author.strip () : null;
            var req = new CommitRequest () {
                message = message,
                amend = amend,
                sign_off = sign_off,
                no_verify = no_verify,
                author = author_val,
                only_paths = only_paths,
                index_paths = index_paths,
                drop_merge_head = can_choose_merge_commit && !merge_commit
            };
            string? err;
            var outcome = yield CommitHelpers.execute_commit (session, settings, req, out err);

            committing = false;
            if (outcome != null && outcome.ok) {
                last_committed_oid = outcome.commit_oid;
                awaiting_retry = false;
                commit_error = null;
                amend = false;
                amend_note = null;
                message = "";
                recompute ();
                emit_post_commit_signals ();
                return true;
            }
            awaiting_retry = (outcome != null && outcome.error is GitError.HOOK_FAILED && !no_verify);
            if (!awaiting_retry) {
                pending_push_after_commit = false;
            }
            commit_error = err ?? "Commit failed";
            recompute ();
            return false;
        }

        private void emit_post_commit_signals () {
            string? op_word = null;
            int commits_left = 0;
            if (session != null && session.operation != null
                && session.operation.stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE) {
                if (session.operation.kind == RepoState.CHERRY_PICKING) {
                    op_word = "cherry-pick";
                } else if (session.operation.kind == RepoState.REVERTING) {
                    op_word = "revert";
                }
                if (op_word != null) {
                    commits_left = session.operation.total > 0
                        ? int.max (1, session.operation.total - session.operation.step)
                        : 1;
                }
            }
            bool do_push = pending_push_after_commit;
            pending_push_after_commit = false;
            if (do_push) {
                commit_and_push_succeeded (last_committed_oid);
            }
            commit_succeeded ();
            if (op_word != null && commits_left > 0) {
                continue_sequence_offered (op_word, commits_left);
            }
        }

        public async bool commit_and_push () {
            pending_push_after_commit = true;
            return yield commit ();
        }

        private void on_select_all () {
            set_all_checked (true);
        }

        private void on_deselect_all () {
            set_all_checked (false);
        }

        public void cancel_generate () {
            if (gen_cancel != null) {
                gen_cancel.cancel ();
                gen_cancel = null;
            }
            generating_message = false;
            generate_button_label = _("Generate Message");
        }

        public void accept_pending_generated_message () {
            if (pending_generated_message != null && pending_generated_message != "") {
                message = pending_generated_message;
                pending_generated_message = null;
            }
        }

        public void dismiss_pending_generated_message () {
            pending_generated_message = null;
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
            generate_button_label = _("Cancel");
            generate_error = null;
            pending_generated_message = null;
            edited_since_gen = false;
            message_at_gen_start = message;

            try {
                GLib.File? wd = (session != null) ? (session.info.work_tree ?? session.info.git_dir) : null;
                string reply = yield agents.run_one_shot_async (provider, prompt, wd, 120, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (!edited_since_gen) {
                    message = reply;
                } else {
                    pending_generated_message = reply;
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
                generate_button_label = _("Generate Message");
            }
        }

        private void on_invert_selection () {
            invert_selection ();
        }
    }
}
