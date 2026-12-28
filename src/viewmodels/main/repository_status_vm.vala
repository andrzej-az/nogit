using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Live status of an active network job (fetch / push) for the repository status bar. */
    public class NetworkJobStatus : GLib.Object {
        public string title { get; set; default = ""; }
        public string phase_text { get; set; default = ""; }
        public double fraction { get; set; default = -1.0; }
        public bool can_cancel { get; set; default = true; }
    }

    /**
     * Title, header and status bar of a repository window: the repository name, the checked-out
     * branch, how far it is from its upstream, a one-line summary and what the repository is
     * doing right now ("Ready", "Refreshing…", "Merge in progress", a refresh error).
     */
    public class RepositoryStatusViewModel : RepositoryViewModel {
        /** Folder name of the repository ("features-odyssey"). */
        public string repo_name { get; private set; default = ""; }
        /** "Ready", "Refreshing…", "Merge in progress — …", "Refresh failed: …". */
        public string activity_text { get; private set; default = ""; }
        /** "▶ branch", or "HEAD 1a2b3c4d" when detached, "" when unborn. */
        public string head_pill_text { get; private set; default = ""; }
        /** "+5-1" against the upstream, "" when in sync or without one. */
        public string ahead_behind { get; private set; default = ""; }
        /** Commits to push ("" when none), for the Push button badge. */
        public string push_count_text { get; private set; default = ""; }
        /** Branch name for "Commit to:" (the short commit id when detached). */
        public string commit_branch { get; private set; default = ""; }
        /** "repo · HEAD 1a2b3c4d · 5 ahead, 1 behind" (or "· up to date", nothing without an upstream). */
        public string status_text { get; private set; default = ""; }
        public bool in_abortable_state { get; private set; default = false; }
        public string abort_label { get; private set; default = ""; }
        public bool can_undo_commit { get; private set; default = false; }
        public bool can_reset { get; private set; default = true; }
        public bool is_sparse_checkout { get; private set; default = false; }
        public bool is_network_polling { get; private set; default = false; }
        public NetworkJobStatus? network_job { get; private set; default = null; }
        public string? background_note { get; set; default = null; }
        public string? server_messages_text { get; private set; default = null; }
        public string server_messages_title { get; private set; default = ""; }
        /**
         * The folder of the linked worktree this window shows ("features-odyssey-login"); ""
         * for the main worktree or when the repository has only one.
         */
        public string worktree_folder { get; private set; default = ""; }
        /** The window's mode for its title ("Log", "History"); the view sets it. */
        public string title_mode { get; set; default = ""; }
        /** title_for (title_mode), kept up to date for the window title. */
        public string window_title { get; private set; default = ""; }
        /** The main worktree's folder: the repository's name in the title. */
        private string main_name = "";
        private bool worktrees_listening = false;

        private uint flash_timeout_id = 0;
        private string? flash_text = null;
        private RepositoryOperations? ops = null;
        private JobQueue? job_queue = null;
        private Job? tracked_network_job = null;
        private Job? tracked_write_job = null;
        private ulong net_started_sig = 0;
        private ulong net_finished_sig = 0;
        private ulong net_frac_sig = 0;
        private ulong net_msg_sig = 0;
        private ulong write_frac_sig = 0;
        private ulong write_msg_sig = 0;
        private ulong bg_note_sig = 0;
        public string write_progress_text { get; private set; default = ""; }
        public double write_progress_fraction { get; private set; default = -1.0; }
        public bool write_job_active { get; private set; default = false; }
        public bool write_job_cancellable { get; private set; default = false; }
        public string? active_write_cancel_noun { get; private set; default = null; }
        private Oid? tracked_head_oid = null;
        private bool head_has_single_parent = false;
        private GLib.Cancellable? head_check_cancel = null;
        private uint head_check_idle_id = 0;

        public RepositoryStatusViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            activity_text = _("Ready");
            var dir = session.info.work_tree ?? session.info.git_dir;
            repo_name = dir.get_basename () ?? "";
            session.notify["is-refreshing"].connect (on_refreshing_changed);
            session.notify["is-network-polling"].connect (on_network_polling_changed);
            is_network_polling = session.is_network_polling;
            bg_note_sig = session.notify["background-note"].connect (on_session_bg_note_changed);
            background_note = session.background_note;
            notify["error-message"].connect (update_activity);
            notify["background-note"].connect (update_activity);
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                ops.notify["current-operation-title"].connect (on_ops_busy_changed);
                ops.operation_finished.connect (on_operation_finished);
            }
            job_queue = session.job_queue;
            if (job_queue != null) {
                net_started_sig = job_queue.job_started.connect (on_job_started);
                net_finished_sig = job_queue.job_finished.connect (on_job_finished);
                var existing_net = job_queue.active_network_job (session.repo_key);
                if (existing_net != null) {
                    attach_network_job (existing_net);
                }
            }
            session.worktrees.changed.connect (refresh_worktree_title);
            worktrees_listening = true;
            notify["title-mode"].connect (refresh_window_title);
            refresh_worktree_title ();
            update ();
            update_activity ();
        }

        private void refresh_worktree_title () {
            var svc = session.worktrees;
            var cur = svc.current;
            var main_wt = svc.main_worktree;
            main_name = main_wt != null ? main_wt.display_name : repo_name;
            string folder = (cur != null && !cur.is_main && svc.summaries.get_n_items () > 1) ? cur.display_name : "";
            if (worktree_folder != folder) {
                worktree_folder = folder;
            }
            refresh_window_title ();
        }

        private void refresh_window_title () {
            string t = title_for (title_mode);
            if (window_title != t) {
                window_title = t;
            }
        }

        public override void dispose_vm () {
            if (worktrees_listening) {
                session.worktrees.changed.disconnect (refresh_worktree_title);
                worktrees_listening = false;
            }
            if (head_check_idle_id != 0) {
                GLib.Source.remove (head_check_idle_id);
                head_check_idle_id = 0;
            }
            if (head_check_cancel != null) {
                head_check_cancel.cancel ();
                head_check_cancel = null;
            }
            clear_flash_timer ();
            detach_network_job ();
            detach_write_job ();
            if (job_queue != null) {
                if (net_started_sig != 0) {
                    job_queue.disconnect (net_started_sig);
                    net_started_sig = 0;
                }
                if (net_finished_sig != 0) {
                    job_queue.disconnect (net_finished_sig);
                    net_finished_sig = 0;
                }
                job_queue = null;
            }
            if (head_check_cancel != null) {
                head_check_cancel.cancel ();
                head_check_cancel = null;
            }
            session.notify["is-refreshing"].disconnect (on_refreshing_changed);
            session.notify["is-network-polling"].disconnect (on_network_polling_changed);
            if (bg_note_sig != 0) {
                session.disconnect (bg_note_sig);
                bg_note_sig = 0;
            }
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops.notify["current-operation-title"].disconnect (on_ops_busy_changed);
                ops.operation_finished.disconnect (on_operation_finished);
                ops = null;
            }
            base.dispose_vm ();
        }

        public void cancel_network_job () {
            if (tracked_network_job != null) {
                tracked_network_job.cancel ();
            }
        }

        /**
         * Cancels the currently active cancellable write job (rebase / cherry-pick / revert) and
         * waits until both the job and its post-operation repository refresh settle.
         */
        public async void cancel_active_write_job_and_wait () {
            var job = tracked_write_job;
            if (job == null) {
                return;
            }
            write_job_cancellable = false;
            if (job.state == JobState.RUNNING || job.state == JobState.QUEUED) {
                GLib.SourceFunc cb = cancel_active_write_job_and_wait.callback;
                bool resumed = false;
                ulong sig = 0;
                sig = job.finished.connect ((_st) => {
                    if (!resumed) {
                        resumed = true;
                        cb ();
                    }
                });
                job.cancel ();
                if (!resumed && (job.state == JobState.RUNNING || job.state == JobState.QUEUED)) {
                    yield;
                }
                if (sig != 0) {
                    job.disconnect (sig);
                }
            } else {
                job.cancel ();
            }
            if (ops != null && ops.busy) {
                GLib.SourceFunc cb2 = cancel_active_write_job_and_wait.callback;
                bool resumed2 = false;
                ulong bsig = 0;
                bsig = ops.notify["busy"].connect (() => {
                    if (ops == null || (!ops.busy && !resumed2)) {
                        resumed2 = true;
                        cb2 ();
                    }
                });
                if (!resumed2 && ops != null && ops.busy) {
                    yield;
                }
                if (bsig != 0 && ops != null) {
                    ops.disconnect (bsig);
                }
            }
        }

        private void on_job_started (Job job) {
            if (job.repo_key != session.repo_key) {
                return;
            }
            if (job.kind == JobKind.NETWORK) {
                attach_network_job (job);
            } else if (job.kind == JobKind.WRITE) {
                attach_write_job (job);
            }
        }

        private void on_job_finished (Job job, JobState state) {
            if (job == tracked_network_job) {
                detach_network_job ();
                update_activity ();
            } else if (job == tracked_write_job) {
                detach_write_job ();
                update_activity ();
            }
        }

        private void attach_write_job (Job job) {
            detach_write_job ();
            tracked_write_job = job;
            write_frac_sig = job.progress.notify["fraction"].connect (sync_write_progress);
            write_msg_sig = job.progress.notify["message"].connect (sync_write_progress);
            sync_write_progress ();
        }

        private void detach_write_job () {
            if (tracked_write_job != null) {
                if (write_frac_sig != 0) {
                    tracked_write_job.progress.disconnect (write_frac_sig);
                    write_frac_sig = 0;
                }
                if (write_msg_sig != 0) {
                    tracked_write_job.progress.disconnect (write_msg_sig);
                    write_msg_sig = 0;
                }
                tracked_write_job = null;
            }
            write_job_active = false;
            write_job_cancellable = false;
            active_write_cancel_noun = null;
            write_progress_text = "";
            write_progress_fraction = -1.0;
        }

        private void sync_write_progress () {
            if (tracked_write_job == null) {
                return;
            }
            string msg = tracked_write_job.progress.message.strip ();
            write_progress_text = msg;
            write_progress_fraction = tracked_write_job.progress.fraction;
            active_write_cancel_noun = tracked_write_job.write_cancel_noun;
            write_job_cancellable = (tracked_write_job.write_cancel_noun != null && !tracked_write_job.is_cancelled);
            write_job_active = (msg != "" || tracked_write_job.write_cancel_noun != null);
            update_activity ();
        }

        private void attach_network_job (Job job) {
            detach_network_job ();
            tracked_network_job = job;
            net_frac_sig = job.progress.notify["fraction"].connect (sync_network_progress);
            net_msg_sig = job.progress.notify["message"].connect (sync_network_progress);
            network_job = new NetworkJobStatus () {
                title = job.title,
                phase_text = format_network_phase (job),
                fraction = job.progress.fraction,
                can_cancel = !job.is_cancelled
            };
            update_activity ();
        }

        private void detach_network_job () {
            if (tracked_network_job != null) {
                if (net_frac_sig != 0) {
                    tracked_network_job.progress.disconnect (net_frac_sig);
                    net_frac_sig = 0;
                }
                if (net_msg_sig != 0) {
                    tracked_network_job.progress.disconnect (net_msg_sig);
                    net_msg_sig = 0;
                }
                tracked_network_job = null;
            }
            if (network_job != null) {
                network_job = null;
            }
        }

        private void sync_network_progress () {
            if (tracked_network_job == null || network_job == null) {
                return;
            }
            network_job.phase_text = format_network_phase (tracked_network_job);
            network_job.fraction = tracked_network_job.progress.fraction;
            network_job.can_cancel = !tracked_network_job.is_cancelled;
            update_activity ();
        }

        private static string format_network_phase (Job job) {
            string msg = job.progress.message.strip ();
            if (msg == "") {
                return job.title;
            }
            return "%s — %s".printf (job.title, msg);
        }

        /**
         * Window title: "features-odyssey - NoGit (Log)", or for a linked worktree
         * "features-odyssey — features-odyssey-login - NoGit (Log)".
         */
        public string title_for (string mode) {
            if (worktree_folder != "") {
                return "%s — %s - NoGit (%s)".printf (main_name != "" ? main_name : repo_name, worktree_folder, mode);
            }
            return "%s - NoGit (%s)".printf (repo_name, mode);
        }

        protected override void on_state_changed () {
            update_activity ();
            update_abort_and_undo ();
        }

        private void on_refreshing_changed () {
            update_activity ();
        }

        private void on_session_bg_note_changed () {
            background_note = session.background_note;
        }

        private void on_ops_busy_changed () {
            if (ops != null && ops.busy) {
                clear_flash ();
            }
            update_activity ();
            update_abort_and_undo ();
        }

        private class WeakVmRef : GLib.Object {
            private GLib.WeakRef _ref;
            public WeakVmRef (RepositoryStatusViewModel vm) { _ref = GLib.WeakRef (vm); }
            public RepositoryStatusViewModel? get_vm () { return _ref.get () as RepositoryStatusViewModel; }
        }

        public void clear_server_messages () {
            server_messages_text = null;
            server_messages_title = "";
        }

        private void on_operation_finished (OpOutcome outcome) {
            clear_flash_timer ();
            if (outcome.ok && outcome.summary != null && outcome.summary != "") {
                flash_text = outcome.summary;
                flash_timeout_id = start_flash_timer (new WeakVmRef (this));
            }
            if (outcome.server_messages != null && outcome.server_messages.size > 0) {
                var sb = new GLib.StringBuilder ();
                foreach (string msg in outcome.server_messages) {
                    if (sb.len > 0) {
                        sb.append_c ('\n');
                    }
                    sb.append (msg);
                }
                server_messages_text = sb.str;
                string remote = extract_remote_for_messages (outcome.title);
                server_messages_title = _("Messages from %s").printf (remote);
            } else if (outcome.push_result != null || outcome.pull_result != null ||
                       outcome.title.has_prefix ("Fetching")) {
                clear_server_messages ();
            }
            update_activity ();
        }

        private static string extract_remote_for_messages (string op_title) {
            if (op_title.has_prefix ("Pushing to ")) {
                return op_title.substring ("Pushing to ".length);
            }
            if (op_title.has_prefix ("Fetching ")) {
                string r = op_title.substring ("Fetching ".length);
                return (r == "all remotes" || r == "") ? "remote" : r;
            }
            if (op_title.has_prefix ("Pulling ")) {
                string r = op_title.substring ("Pulling ".length);
                int slash = r.index_of_char ('/');
                return (slash > 0) ? r.substring (0, slash) : r;
            }
            return "remote";
        }

        /* Static so the timeout closure holds only the weak reference (instance closures capture `this`). */
        private static uint start_flash_timer (WeakVmRef self_ref) {
            return GLib.Timeout.add_seconds (5, () => {
                var vm = self_ref.get_vm ();
                if (vm != null) {
                    vm.flash_timeout_id = 0;
                    vm.flash_text = null;
                    vm.update_activity ();
                }
                return GLib.Source.REMOVE;
            });
        }

        private void clear_flash_timer () {
            if (flash_timeout_id != 0) {
                GLib.Source.remove (flash_timeout_id);
                flash_timeout_id = 0;
            }
        }

        private void clear_flash () {
            clear_flash_timer ();
            flash_text = null;
        }

        private void update_activity () {
            string text;
            if (error_message != null) {
                text = "Refresh failed: " + error_message;
            } else if (network_job != null) {
                text = network_job.phase_text;
            } else if (ops != null && ops.busy) {
                if (write_progress_text != "") {
                    text = write_progress_text;
                } else {
                    string op_title = ops.current_operation_title ?? _("Working");
                    text = (op_title.has_suffix ("…") || op_title.has_suffix ("..."))
                        ? op_title
                        : op_title + "…";
                }
            } else {
                switch (session.state) {
                    case RepoState.MERGING: text = "Merge in progress"; break;
                    case RepoState.SQUASH_MERGING: text = "Squash merge in progress"; break;
                    case RepoState.REBASING:
                    case RepoState.REBASE_INTERACTIVE: text = "Rebase in progress"; break;
                    case RepoState.APPLYING_MAILBOX: text = "Applying patches (git am)"; break;
                    case RepoState.CHERRY_PICKING: text = "Cherry-pick in progress"; break;
                    case RepoState.REVERTING: text = _("Revert in progress"); break;
                    case RepoState.UNMERGED: text = _("Unmerged files"); break;
                    case RepoState.BISECTING: text = _("Bisecting"); break;
                    default:
                        if (session.is_refreshing) {
                            text = _("Refreshing…");
                        } else if (flash_text != null) {
                            text = flash_text;
                        } else if (background_note != null && background_note != "") {
                            text = background_note;
                        } else {
                            text = _("Ready");
                        }
                        break;
                }
            }
            if (text != activity_text) {
                activity_text = text;
            }
        }

        protected override void on_head_changed () {
            update ();
        }

        protected override void on_refs_changed () {
            update ();
            update_abort_and_undo ();
        }

        protected override void on_status_changed () {
            update_abort_and_undo ();
        }

        protected override void on_config_changed () {
            update ();
        }

        private void on_network_polling_changed () {
            is_network_polling = session.is_network_polling;
            update ();
        }

        private void update () {
            var cfg = session.config;
            string? sc = cfg != null ? cfg.get_string ("core.sparsecheckout") : null;
            is_sparse_checkout = (sc != null && (sc.ascii_down () == "true" || sc == "1"));
            is_network_polling = session.is_network_polling;
            var head = session.head;
            string repo = repo_name;
            string sparse_suffix = is_sparse_checkout ? " · Sparse checkout" : "";
            string net_suffix = is_network_polling ? " · Polling (network folder)" : "";
            string bare_suffix = session.info.is_bare ? " · Bare repository" : "";
            if (head == null || head.oid == null || head.unborn) {
                if (head_check_idle_id != 0) {
                    GLib.Source.remove (head_check_idle_id);
                    head_check_idle_id = 0;
                }
                if (head_check_cancel != null) {
                    head_check_cancel.cancel ();
                    head_check_cancel = null;
                }
                tracked_head_oid = null;
                head_has_single_parent = false;
                head_pill_text = head != null && head.branch != null ? "▶ " + head.branch : "";
                commit_branch = head != null && head.branch != null ? head.branch : "";
                ahead_behind = "";
                push_count_text = "";
                status_text = "%s%s%s%s".printf (repo, bare_suffix, sparse_suffix, net_suffix);
                update_abort_and_undo ();
                return;
            }
            if (tracked_head_oid == null || !Oid.equal (tracked_head_oid, head.oid)) {
                tracked_head_oid = head.oid;
                head_has_single_parent = false;
                schedule_check_head_parent (head.oid);
            }
            string short_id = head.oid.short_hex ();
            head_pill_text = head.branch != null ? "▶ " + head.branch : "HEAD " + short_id;
            commit_branch = head.branch ?? short_id;

            UpstreamTrack? up = null;
            if (head.branch != null && session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH && r.is_head) {
                        up = r.upstream;
                    }
                }
            }
            string tracking = "";
            if (up != null && !up.gone) {
                ahead_behind = Format.ahead_behind (up.ahead, up.behind);
                push_count_text = up.ahead > 0 ? up.ahead.to_string () : "";
                tracking = (up.ahead == 0 && up.behind == 0) ? _(" · up to date")
                    : _(" · %d ahead, %d behind").printf (up.ahead, up.behind);
            } else {
                ahead_behind = "";
                push_count_text = "";
                if (up != null) {
                    tracking = _(" · upstream gone");
                }
            }
            /* TRANSLATORS: Status bar summary: repo name, short HEAD, tracking/bare/sparse/polling suffixes. */
            status_text = _("%s · HEAD %s%s%s%s%s").printf (repo, short_id, tracking, bare_suffix, sparse_suffix, net_suffix);
            update_abort_and_undo ();
        }

        private void schedule_check_head_parent (Oid oid) {
            if (head_check_idle_id != 0) {
                GLib.Source.remove (head_check_idle_id);
                head_check_idle_id = 0;
            }
            Oid copy = oid;
            head_check_idle_id = GLib.Idle.add_full (GLib.Priority.DEFAULT_IDLE + 20, () => {
                head_check_idle_id = 0;
                check_head_parent.begin (copy);
                return GLib.Source.REMOVE;
            });
        }

        private async void check_head_parent (Oid oid) {
            if (head_check_cancel != null) {
                head_check_cancel.cancel ();
            }
            var cancel = new GLib.Cancellable ();
            head_check_cancel = cancel;
            try {
                var det = yield session.backend.commit_details (session.info, oid, cancel);
                if (!cancel.is_cancelled () && session.head != null && session.head.oid != null
                    && Oid.equal (session.head.oid, oid)) {
                    head_has_single_parent = (det.commit.parents.size == 1);
                    update_abort_and_undo ();
                }
            } catch (GLib.Error e) {
                // Keep false on transient error or cancellation
            }
        }

        private void update_abort_and_undo () {
            string ab = "";
            switch (session.state) {
                case RepoState.REVERTING: ab = "Abort Revert"; break;
                case RepoState.MERGING:
                case RepoState.SQUASH_MERGING: ab = "Abort Merge"; break;
                case RepoState.CHERRY_PICKING: ab = "Abort Cherry-Pick"; break;
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE: ab = "Abort Rebase"; break;
                case RepoState.APPLYING_MAILBOX: ab = "Abort Apply"; break;
                case RepoState.UNMERGED: ab = "Reset Conflicted Files"; break;
                default: break;
            }
            bool busy_now = ops != null && ops.busy;
            in_abortable_state = (ab != "");
            abort_label = ab;

            bool has_head = session.head != null && !session.head.unborn && session.head.oid != null;
            bool not_in_upstream = true;
            if (has_head && !session.head.detached && session.head.branch != null) {
                if (session.status != null && session.status.branch != null
                    && session.status.branch.upstream != null && session.status.branch.upstream != "") {
                    not_in_upstream = session.status.branch.ahead > 0;
                } else if (session.refs != null) {
                    foreach (var rf in session.refs) {
                        if (rf.kind == RefKind.LOCAL_BRANCH && rf.is_head && rf.upstream != null && !rf.upstream.gone) {
                            not_in_upstream = rf.upstream.ahead > 0;
                            break;
                        }
                    }
                }
            }
            can_reset = !busy_now && !in_abortable_state;
            // Conservative choice: when upstream is [gone], ahead is 0 so Undo stays disabled.
            can_undo_commit = !busy_now && session.state == RepoState.CLEAN
                && has_head && head_has_single_parent && not_in_upstream;
        }
    }

    /** Standard window: the repository status plus nothing mode-specific (modes have their own view models). */
    public class StandardWindowViewModel : RepositoryStatusViewModel {
        public StandardWindowViewModel (RepositorySession session) {
            Object (session: session);
        }
    }
}
