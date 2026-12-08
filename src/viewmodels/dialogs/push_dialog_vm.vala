using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * ViewModel for `dialog_push` (`push_dialog` screen): selects remote, local & remote branch,
     * upstream tracking, tag push mode, and force-with-lease, and computes pushable commit counts.
     */
    public class PushDialogViewModel : RepositoryViewModel {
        public Gee.List<string> remotes { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.List<string> local_branches { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.List<string> remote_branch_suggestions { get; private set; default = new Gee.ArrayList<string> (); }

        public string selected_remote { get; set; default = ""; }
        public string local_branch { get; set; default = ""; }
        public string remote_branch { get; set; default = ""; }
        public bool set_upstream { get; set; default = false; }
        public int tag_mode_index { get; set; default = 0; }
        public bool force_with_lease { get; set; default = false; }

        public bool can_push { get; private set; default = false; }
        public bool show_lease_warning { get; private set; default = false; }
        public string lease_warning_text { get; private set; default = ""; }
        public string commit_count_text { get; private set; default = ""; }
        public int commit_count { get; private set; default = -1; }
        public string? validation_message { get; private set; default = null; }
        public string? post_commit_note { get; set; default = null; }

        public signal void lists_changed ();

        private int count_seq = 0;
        private string? upstream_init_branch = null;

        public PushDialogViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            lease_warning_text = _("Force-with-lease overwrites the remote branch only if it has not moved since your last fetch.");
            notify["selected-remote"].connect (on_remote_changed);
            notify["local-branch"].connect (on_target_changed);
            notify["remote-branch"].connect (on_target_changed);
            notify["force-with-lease"].connect (update_state);
            notify["tag-mode-index"].connect (update_state);
            reload_from_session ();
        }

        protected override void on_state_changed () {
            reload_from_session ();
        }

        private void reload_from_session () {
            var rlist = new Gee.ArrayList<string> ();
            rlist.add_all (RemoteCommands.configured_remotes (session));
            remotes = rlist;

            var locals = new Gee.ArrayList<string> ();
            string? head_b = (session.head != null && !session.head.detached && !session.head.unborn)
                ? session.head.branch
                : null;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH) {
                        locals.add (rf.short_name);
                    }
                }
            }
            local_branches = locals;

            if (local_branch == "" && head_b != null) {
                local_branch = head_b;
            } else if (local_branch == "" && locals.size > 0) {
                local_branch = locals.get (0);
            }

            var plan = RemoteCommands.plan_push (session);
            if (selected_remote == "") {
                if (plan.remote != null && plan.remote != "") {
                    selected_remote = plan.remote;
                } else if (remotes.size > 0) {
                    selected_remote = remotes.get (0);
                }
            }
            if (remote_branch == "") {
                if (plan.remote_branch != null && plan.remote_branch != "") {
                    remote_branch = plan.remote_branch;
                } else {
                    remote_branch = local_branch;
                }
            }
            apply_default_upstream_if_needed ();

            rebuild_remote_suggestions ();
            lists_changed ();
            update_state ();
            refresh_commit_count.begin ();
        }

        private void on_remote_changed () {
            rebuild_remote_suggestions ();
            lists_changed ();
            update_state ();
            refresh_commit_count.begin ();
        }

        private void on_target_changed () {
            apply_default_upstream_if_needed ();
            update_state ();
            refresh_commit_count.begin ();
        }

        private void apply_default_upstream_if_needed () {
            string lb = local_branch.strip ();
            if (lb == "" || lb == upstream_init_branch) {
                return;
            }
            upstream_init_branch = lb;
            bool has_up = false;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == lb
                        && rf.upstream != null && !rf.upstream.gone) {
                        has_up = true;
                        break;
                    }
                }
            }
            set_upstream = !has_up;
        }

        private void rebuild_remote_suggestions () {
            var sugs = new Gee.ArrayList<string> ();
            if (session.refs != null && selected_remote != "") {
                string prefix = "refs/remotes/%s/".printf (selected_remote);
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null
                        && rf.full_name.has_prefix (prefix)) {
                        sugs.add (rf.full_name.substring (prefix.length));
                    }
                }
            }
            remote_branch_suggestions = sugs;
        }

        private void update_state () {
            show_lease_warning = force_with_lease;
            if (remotes.size == 0 || selected_remote.strip () == "") {
                validation_message = _("No remote selected");
                can_push = false;
                return;
            }
            if (local_branch.strip () == "") {
                validation_message = _("Create or switch to a branch first");
                can_push = false;
                return;
            }
            string dst = remote_branch.strip ();
            if (dst == "") {
                validation_message = _("Enter a remote branch name");
                can_push = false;
                return;
            }
            string? branch_err = RefNameRules.validate_branch_name (dst);
            if (branch_err != null) {
                validation_message = branch_err;
                can_push = false;
                return;
            }
            validation_message = null;
            can_push = true;
        }

        private async void refresh_commit_count () {
            int seq = ++count_seq;
            string r = selected_remote.strip ();
            string lb = local_branch.strip ();
            string rb = remote_branch.strip ();
            if (r == "" || lb == "" || rb == "") {
                commit_count = -1;
                commit_count_text = "";
                return;
            }
            if (RemoteCommands.remote_tracking_oid (session, r, rb) == null) {
                commit_count = -1;
                commit_count_text = _("New remote branch %s/%s").printf (r, rb);
                return;
            }
            string tracking = "refs/remotes/%s/%s".printf (r, rb);
            int n = yield RemoteCommands.count_commits_between (session, tracking, "refs/heads/" + lb);
            if (seq != count_seq || session.closed) {
                return;
            }
            commit_count = n;
            if (n < 0) {
                commit_count_text = "%s/%s..%s".printf (r, rb, lb);
            } else if (n == 0) {
                commit_count_text = _("0 commits ahead of %s/%s").printf (r, rb);
            } else {
                /* TRANSLATORS: First placeholder is commit count; remaining placeholders are remote, remote branch, local branch. */
                commit_count_text = ngettext (
                    "%d commit to push (%s/%s..%s)",
                    "%d commits to push (%s/%s..%s)",
                    (ulong) n
                ).printf (n, r, rb, lb);
            }
        }

        public PushTagMode selected_tag_mode () {
            switch (tag_mode_index) {
                case 1: return PushTagMode.NONE;
                case 2: return PushTagMode.ALL_TAGS;
                default: return PushTagMode.FOLLOW_TAGS;
            }
        }

        public PushPlan build_plan () {
            var plan = new PushPlan ();
            plan.kind = PushPlanKind.READY;
            plan.remote = selected_remote.strip ();
            plan.local_branch = local_branch.strip ();
            plan.remote_branch = remote_branch.strip ();
            plan.set_upstream = set_upstream;
            plan.ahead_count = commit_count;
            return plan;
        }

        public async DroppedCommitsInfo? inspect_force_push_drops () {
            if (!force_with_lease) {
                return null;
            }
            return yield RemoteCommands.commits_dropped_by_force_push (
                session,
                selected_remote.strip (),
                remote_branch.strip (),
                local_branch.strip ()
            );
        }

        public async OpOutcome? push () {
            return yield push_with_lease_oid (null);
        }

        public async OpOutcome? push_with_lease_oid (string? lease_oid_override) {
            if (!can_push) {
                return null;
            }
            var plan = build_plan ();
            string? lease_oid = null;
            if (force_with_lease) {
                if (lease_oid_override != null) {
                    lease_oid = lease_oid_override;
                } else {
                    lease_oid = RemoteCommands.remote_tracking_oid (
                        session, plan.remote, plan.remote_branch) ?? "";
                }
            }
            return yield RemoteCommands.execute_push (
                session, plan, selected_tag_mode (), lease_oid, post_commit_note
            );
        }
    }
}
