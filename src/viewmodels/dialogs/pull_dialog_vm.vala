using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * ViewModel for `dialog_pull` (`pull_dialog` screen): remote, remote branch, merge/rebase/ff-only
     * mode, autostash option, and incoming commit count (`HEAD..<remote>/<branch>`).
     */
    public class PullDialogViewModel : RepositoryViewModel {
        public SettingsService? settings { get; construct; default = null; }

        public Gee.List<string> remotes { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.List<string> remote_branches { get; private set; default = new Gee.ArrayList<string> (); }

        public string selected_remote { get; set; default = ""; }
        public string selected_branch { get; set; default = ""; }
        public int mode_index { get; set; default = 0; }
        public bool autostash { get; set; default = false; }
        public bool include_submodules { get; set; default = false; }

        public bool can_pull { get; private set; default = false; }
        public string incoming_text { get; private set; default = ""; }
        public int incoming_count { get; private set; default = -1; }
        public string? validation_message { get; private set; default = null; }

        public signal void lists_changed ();

        private int count_seq = 0;
        private string count_basis = "as of last fetch";

        public PullDialogViewModel (RepositorySession session, SettingsService? settings = null) {
            Object (session: session, settings: settings);
        }

        construct {
            incoming_text = _("Checking incoming commits…");
            count_basis = _("as of last fetch");
            notify["selected-remote"].connect (on_remote_changed);
            notify["selected-branch"].connect (on_branch_changed);
            notify["mode-index"].connect (update_state);
            reload_from_session (true);
        }

        protected override void on_state_changed () {
            reload_from_session (false);
        }

        private void reload_from_session (bool apply_defaults) {
            var rlist = new Gee.ArrayList<string> ();
            rlist.add_all (RemoteCommands.configured_remotes (session));
            remotes = rlist;

            var plan = RemoteCommands.plan_pull (session, settings);
            if (apply_defaults || selected_remote == "") {
                if (plan.remote != null && plan.remote != "") {
                    selected_remote = plan.remote;
                } else if (remotes.size > 0) {
                    selected_remote = remotes.get (0);
                }
            }
            if (apply_defaults) {
                mode_index = mode_to_index (plan.mode);
                autostash = plan.autostash;
                include_submodules = plan.recurse_submodules;
            }

            rebuild_remote_branches (apply_defaults ? plan.remote_branch : null);
            lists_changed ();
            update_state ();
            refresh_incoming_count.begin ();
        }

        private void on_remote_changed () {
            rebuild_remote_branches (null);
            lists_changed ();
            update_state ();
            refresh_incoming_count.begin ();
        }

        private void on_branch_changed () {
            update_state ();
            refresh_incoming_count.begin ();
        }

        private void rebuild_remote_branches (string? preferred) {
            var list = new Gee.ArrayList<string> ();
            if (session.refs != null && selected_remote != "") {
                string prefix = "refs/remotes/%s/".printf (selected_remote);
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null
                        && rf.full_name.has_prefix (prefix)) {
                        list.add (rf.full_name.substring (prefix.length));
                    }
                }
            }
            remote_branches = list;
            if (preferred != null && preferred in list) {
                selected_branch = preferred;
            } else if (!(selected_branch in list)) {
                string? cur = (session.head != null && !session.head.detached) ? session.head.branch : null;
                if (cur != null && cur in list) {
                    selected_branch = cur;
                } else if (list.size > 0) {
                    selected_branch = list.get (0);
                } else {
                    selected_branch = "";
                }
            }
        }

        private void update_state () {
            if (remotes.size == 0 || selected_remote.strip () == "") {
                validation_message = _("No remote selected");
                can_pull = false;
                return;
            }
            if (selected_branch.strip () == "") {
                validation_message = _("Select a remote branch to pull");
                can_pull = false;
                return;
            }
            if (session.head != null && session.head.detached) {
                validation_message = _("Create a branch first");
                can_pull = false;
                return;
            }
            validation_message = null;
            can_pull = true;
        }

        private async void refresh_incoming_count () {
            int seq = ++count_seq;
            string r = selected_remote.strip ();
            string rb = selected_branch.strip ();
            if (r == "" || rb == "") {
                incoming_count = -1;
                incoming_text = _("Select a remote branch (%s)").printf (count_basis);
                return;
            }
            string remote_ref = "refs/remotes/%s/%s".printf (r, rb);
            if (RemoteCommands.remote_tracking_oid (session, r, rb) == null) {
                incoming_count = -1;
                incoming_text = _("Remote branch %s/%s not fetched yet").printf (r, rb);
                return;
            }
            string head_rev = (session.head != null && !session.head.unborn) ? "HEAD" : "";
            int n = (head_rev != "")
                ? yield RemoteCommands.count_commits_between (session, head_rev, remote_ref)
                : -1;
            if (seq != count_seq || session.closed) {
                return;
            }
            incoming_count = n;
            if (n < 0) {
                incoming_text = "%s/%s (%s)".printf (r, rb, count_basis);
            } else if (n == 0) {
                incoming_text = _("Up to date (%s)").printf (count_basis);
            } else {
                incoming_text = n == 1
                    ? "1 incoming commit from %s/%s (%s)".printf (r, rb, count_basis)
                    : "%d incoming commits from %s/%s (%s)".printf (n, r, rb, count_basis);
            }
        }

        public async void quick_fetch () {
            if (selected_remote.strip () == "") {
                return;
            }
            var out_res = yield RemoteCommands.fetch_with_options (
                session, selected_remote.strip (), false, false, include_submodules
            );
            if (out_res != null && out_res.ok) {
                count_basis = "just fetched";
                yield refresh_incoming_count ();
            }
        }

        public PullMode selected_mode () {
            switch (mode_index) {
                case 1: return PullMode.REBASE;
                case 2: return PullMode.FF_ONLY;
                default: return PullMode.MERGE;
            }
        }

        private static int mode_to_index (PullMode mode) {
            switch (mode) {
                case PullMode.REBASE: return 1;
                case PullMode.FF_ONLY: return 2;
                default: return 0;
            }
        }

        public PullPlan build_plan () {
            return RemoteCommands.plan_pull (
                session,
                settings,
                selected_remote.strip (),
                selected_branch.strip (),
                selected_mode (),
                autostash,
                include_submodules
            );
        }

        public async OpOutcome? pull (bool? autostash_override = null, bool suppress_not_ff = false) {
            if (!can_pull || session.operations == null) {
                return null;
            }
            var plan = build_plan ();
            var before_recorded = SubmoduleCommands.snapshot_recorded_oids (session);
            var out_res = yield session.operations.pull (
                plan.to_request (autostash_override), false, suppress_not_ff
            );
            if (out_res.ok && out_res.status != OpStatus.CONFLICTS && plan.recurse_submodules) {
                var sub_out = yield SubmoduleCommands.update_after_pull_unattended (session, before_recorded);
                if (sub_out != null && !sub_out.ok) {
                    return sub_out;
                }
            }
            return out_res;
        }
    }
}
