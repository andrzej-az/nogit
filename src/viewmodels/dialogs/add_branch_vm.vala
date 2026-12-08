using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * View model for Add Branch dialog: live ref-name validation, duplicate-branch checks,
     * dynamic prefix suggestions computed from repository refs, and start-point tracking.
     */
    public class AddBranchViewModel : RepositoryViewModel {
        public string branch_name { get; set; default = ""; }
        public string start_point { get; private set; default = "HEAD"; }
        public string banner_title { get; private set; default = ""; }
        public string banner_subtitle { get; private set; default = ""; }
        public bool is_unborn { get; private set; default = false; }
        public bool has_error { get; private set; default = false; }
        public bool can_create { get; private set; default = false; }
        public bool can_create_only { get; private set; default = false; }
        public Gee.List<string> suggestions { get; private set; }

        public signal void suggestions_changed ();

        private RepositoryOperations? ops = null;
        private ulong busy_sig = 0;
        private bool explicit_start = false;

        public AddBranchViewModel (
            RepositorySession session,
            Oid? start_commit = null,
            string? start_label = null
        ) {
            Object (session: session);
            banner_title = _("Add branch at current HEAD commit");
            banner_subtitle = _("Enter the name of the local branch to create.");
            suggestions = new Gee.ArrayList<string> ();
            if (start_commit != null) {
                explicit_start = true;
                start_point = start_commit.hex;
                string short_id = start_commit.short_hex ();
                if (start_label != null && start_label.strip () != "" && start_label.strip () != short_id) {
                    banner_title = _("Add branch at %s (%s)").printf (start_label.strip (), short_id);
                } else {
                    banner_title = _("Add branch at %s").printf (short_id);
                }
            }
            ops = session.operations;
            if (ops != null) {
                busy_sig = ops.notify["busy"].connect (on_ops_busy_changed);
            }
            notify["branch-name"].connect (revalidate);
            sync_from_session ();
            update_head_banner ();
            rebuild_suggestions ();
            revalidate ();
        }

        public override void dispose_vm () {
            if (ops != null && busy_sig != 0) {
                ops.disconnect (busy_sig);
                busy_sig = 0;
            }
            ops = null;
            base.dispose_vm ();
        }

        protected override void on_head_changed () {
            update_head_banner ();
            revalidate ();
        }

        protected override void on_refs_changed () {
            rebuild_suggestions ();
            revalidate ();
        }

        private void update_head_banner () {
            if (explicit_start) {
                return;
            }
            var h = session.head;
            if (h != null && h.unborn) {
                is_unborn = true;
                start_point = "";
                string unborn_name = (h.branch != null && h.branch != "") ? h.branch : "HEAD";
                banner_title = _("Add branch at %s (no commits yet)").printf (unborn_name);
                banner_subtitle = _("No commits yet — only 'Create and switch' is possible.");
                return;
            }
            is_unborn = false;
            start_point = "HEAD";
            banner_subtitle = _("Enter the name of the local branch to create.");
            if (h != null && !h.detached && h.branch != null && h.branch != "" && h.oid != null) {
                banner_title = _("Add branch at HEAD (%s, %s)").printf (h.branch, h.oid.short_hex ());
            } else if (h != null && h.oid != null) {
                banner_title = _("Add branch at HEAD (detached, %s)").printf (h.oid.short_hex ());
            } else {
                banner_title = _("Add branch at current HEAD commit");
            }
        }

        private void on_ops_busy_changed () {
            busy = ops != null && ops.busy;
            revalidate ();
        }

        private void rebuild_suggestions () {
            suggestions = RefNameRules.suggest_branch_prefixes (session.refs);
            suggestions_changed ();
        }

        public bool branch_exists (string name) {
            if (session.refs == null) {
                return false;
            }
            foreach (var rf in session.refs) {
                if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == name) {
                    return true;
                }
            }
            return false;
        }

        private void revalidate () {
            if (branch_name.length == 0) {
                has_error = false;
                error_message = "";
                can_create = false;
                can_create_only = false;
                return;
            }
            string? err = validate_new_branch_name (session, branch_name);
            if (err != null) {
                has_error = true;
                error_message = err;
                can_create = false;
                can_create_only = false;
                return;
            }
            has_error = false;
            error_message = "";
            can_create = !(ops != null && ops.busy);
            can_create_only = can_create && !is_unborn;
        }

        /**
         * Shared branch-name + duplicate/path-collision check used by AddBranch and input dialogs.
         * Pass `exclude_branch` when renaming so the branch's own old name is ignored.
         */
        public static string? validate_new_branch_name (
            RepositorySession session,
            string raw,
            string? exclude_branch = null
        ) {
            return RefNameRules.validate_unique_ref_name (
                session.refs, RefKind.LOCAL_BRANCH, "branch", "Branch", raw, exclude_branch
            );
        }

        public async OpOutcome? create (bool checkout, bool suppress_would_overwrite = false) {
            revalidate ();
            bool allowed = checkout ? can_create : can_create_only;
            if (!allowed || ops == null) {
                return null;
            }
            var outcome = yield ops.create_branch (branch_name, start_point, checkout, suppress_would_overwrite);
            if (!outcome.ok) {
                has_error = true;
                error_message = outcome.error != null ? outcome.error.message : "Could not create branch.";
            }
            return outcome;
        }
    }
}
