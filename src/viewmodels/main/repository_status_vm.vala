using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Title, header and status bar of a repository window: the repository name, the checked-out
     * branch, how far it is from its upstream, a one-line summary and what the repository is
     * doing right now ("Ready", "Refreshing…", "Merge in progress", a refresh error).
     */
    public class RepositoryStatusViewModel : RepositoryViewModel {
        /** Folder name of the repository ("features-odyssey"). */
        public string repo_name { get; private set; default = ""; }
        /** "Ready", "Refreshing…", "Merge in progress — …", "Refresh failed: …". */
        public string activity_text { get; private set; default = "Ready"; }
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

        private uint flash_timeout_id = 0;
        private string? flash_text = null;
        private RepositoryOperations? ops = null;
        private Oid? tracked_head_oid = null;
        private bool head_has_single_parent = false;
        private GLib.Cancellable? head_check_cancel = null;

        public RepositoryStatusViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            var dir = session.info.work_tree ?? session.info.git_dir;
            repo_name = dir.get_basename () ?? "";
            session.notify["is-refreshing"].connect (on_refreshing_changed);
            notify["error-message"].connect (update_activity);
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                ops.notify["current-operation-title"].connect (on_ops_busy_changed);
                ops.operation_finished.connect (on_operation_finished);
            }
            update ();
            update_activity ();
        }

        public override void dispose_vm () {
            clear_flash_timer ();
            if (head_check_cancel != null) {
                head_check_cancel.cancel ();
                head_check_cancel = null;
            }
            session.notify["is-refreshing"].disconnect (on_refreshing_changed);
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops.notify["current-operation-title"].disconnect (on_ops_busy_changed);
                ops.operation_finished.disconnect (on_operation_finished);
                ops = null;
            }
            base.dispose_vm ();
        }

        /** Window title: "features-odyssey - NoGit (Log)". */
        public string title_for (string mode) {
            return "%s - NoGit (%s)".printf (repo_name, mode);
        }

        protected override void on_state_changed () {
            update_activity ();
            update_abort_and_undo ();
        }

        private void on_refreshing_changed () {
            update_activity ();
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

        private void on_operation_finished (OpOutcome outcome) {
            clear_flash_timer ();
            if (outcome.ok && outcome.summary != null && outcome.summary != "") {
                flash_text = outcome.summary;
                flash_timeout_id = start_flash_timer (new WeakVmRef (this));
            }
            update_activity ();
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
            } else if (ops != null && ops.busy) {
                string op_title = ops.current_operation_title ?? "Working";
                text = (op_title.has_suffix ("…") || op_title.has_suffix ("..."))
                    ? op_title
                    : op_title + "…";
            } else {
                switch (session.state) {
                    case RepoState.MERGING: text = "Merge in progress"; break;
                    case RepoState.REBASING:
                    case RepoState.REBASE_INTERACTIVE: text = "Rebase in progress"; break;
                    case RepoState.APPLYING_MAILBOX: text = "Applying patches (git am)"; break;
                    case RepoState.CHERRY_PICKING: text = "Cherry-pick in progress"; break;
                    case RepoState.REVERTING: text = "Revert in progress"; break;
                    case RepoState.BISECTING: text = "Bisecting"; break;
                    default:
                        if (session.is_refreshing) {
                            text = "Refreshing…";
                        } else if (flash_text != null) {
                            text = flash_text;
                        } else {
                            text = "Ready";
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

        private void update () {
            var head = session.head;
            string repo = repo_name;
            if (head == null || head.oid == null || head.unborn) {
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
                status_text = repo;
                update_abort_and_undo ();
                return;
            }
            if (tracked_head_oid == null || !Oid.equal (tracked_head_oid, head.oid)) {
                tracked_head_oid = head.oid;
                head_has_single_parent = false;
                check_head_parent.begin (head.oid);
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
                tracking = (up.ahead == 0 && up.behind == 0) ? " · up to date"
                    : " · %d ahead, %d behind".printf (up.ahead, up.behind);
            } else {
                ahead_behind = "";
                push_count_text = "";
                if (up != null) {
                    tracking = " · upstream gone";
                }
            }
            status_text = "%s · HEAD %s%s".printf (repo, short_id, tracking);
            update_abort_and_undo ();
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
                case RepoState.MERGING: ab = "Abort Merge"; break;
                case RepoState.CHERRY_PICKING: ab = "Abort Cherry-Pick"; break;
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE: ab = "Abort Rebase"; break;
                case RepoState.APPLYING_MAILBOX: ab = "Abort Apply"; break;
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
