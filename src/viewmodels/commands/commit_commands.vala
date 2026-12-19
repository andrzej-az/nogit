using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** Result of a precheck for a commit-menu command: allowed, or refused with a message. */
    public class CommitCommandPlan : GLib.Object {
        public bool allowed { get; construct; }
        public string? refuse_title { get; construct; }
        public string? refuse_body { get; construct; }
        /** The checked-out branch (short name), when there is one. */
        public string branch { get; set; default = ""; }
        /** Push Up To: remote name and the full destination ref on it. */
        public string remote { get; set; default = ""; }
        public string dst_ref { get; set; default = ""; }
        /** Push Up To: upstream as shown to the user ("origin/main"). */
        public string upstream_short { get; set; default = ""; }

        public CommitCommandPlan.ready () {
            Object (allowed: true, refuse_title: null, refuse_body: null);
        }

        public CommitCommandPlan.refused (string title, string body) {
            Object (allowed: false, refuse_title: title, refuse_body: body);
        }
    }

    /**
     * Prechecks for the graph commit menu's commands that need the checked-out branch, an
     * upstream, or a clean operation state. GTK-free so tests can drive them.
     */
    public class CommitCommands : GLib.Object {

        private static CommitCommandPlan? refuse_busy_or_detached (RepositorySession session, string action) {
            if (session.operation.kind != RepoState.CLEAN) {
                return new CommitCommandPlan.refused (
                    _("Operation in Progress"),
                    /* TRANSLATORS: %s is an action such as "pushing" or "fast-forwarding". */
                    _("Finish or abort the current operation before %s.").printf (action)
                );
            }
            if (session.head == null || session.head.unborn || session.head.detached
                || session.head.branch == null || session.head.branch == "") {
                return new CommitCommandPlan.refused (_("Detached HEAD"), _("Check out a branch first."));
            }
            return null;
        }

        /** Fast-forward the checked-out branch to another commit. */
        public static CommitCommandPlan plan_fast_forward (RepositorySession session) {
            var refused = refuse_busy_or_detached (session, _("fast-forwarding"));
            if (refused != null) {
                return refused;
            }
            var plan = new CommitCommandPlan.ready ();
            plan.branch = session.head.branch;
            return plan;
        }

        /** Push the checked-out branch's commits up to a given commit to its upstream branch. */
        public static CommitCommandPlan plan_push_up_to (RepositorySession session) {
            var refused = refuse_busy_or_detached (session, _("pushing"));
            if (refused != null) {
                return refused;
            }
            Ref? local = null;
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH && r.short_name == session.head.branch) {
                        local = r;
                        break;
                    }
                }
            }
            if (local == null || local.upstream == null || local.upstream.gone) {
                return new CommitCommandPlan.refused (
                    _("No Upstream Branch"),
                    _("'%s' does not track a remote branch. Push the branch once with Push… to set one.").printf (
                        session.head.branch
                    )
                );
            }
            string up = local.upstream.upstream_ref;   // refs/remotes/<remote>/<branch>
            if (!up.has_prefix ("refs/remotes/")) {
                return new CommitCommandPlan.refused (
                    _("No Upstream Branch"),
                    _("The upstream of '%s' is not a remote branch.").printf (session.head.branch)
                );
            }
            string rest = up.substring ("refs/remotes/".length);
            string remote = RefPills.remote_name (up);
            if (remote == "" || !rest.has_prefix (remote + "/")) {
                return new CommitCommandPlan.refused (
                    _("No Upstream Branch"),
                    _("The upstream of '%s' is not a remote branch.").printf (session.head.branch)
                );
            }
            var plan = new CommitCommandPlan.ready ();
            plan.branch = session.head.branch;
            plan.remote = remote;
            plan.dst_ref = "refs/heads/" + rest.substring (remote.length + 1);
            plan.upstream_short = rest;
            return plan;
        }

        /** Splits a space-separated list of commit ids (the multi-commit menu targets). */
        public static Gee.List<Oid?> parse_ids (string ids) {
            var list = new Gee.ArrayList<Oid?> ();
            foreach (string part in ids.split_set (" \n\t")) {
                Oid? oid = Oid.parse (part.strip ());
                if (oid != null) {
                    list.add (oid);
                }
            }
            return list;
        }
    }

    /**
     * Builds the interactive rebase requests behind the commit menu's history rewrites on
     * commits older than HEAD: reword, change author, squash a chain, and stop to edit. Each
     * loads the plan for `base..HEAD` headlessly through {@link RebasePlanViewModel}, so the
     * same todo/plan-file format and sequence-editor checks are used as in the dialog.
     */
    public class CommitRewrite : GLib.Object {

        /** Loads the rebase plan for `base_hex..HEAD`; throws when it cannot start. */
        public static async RebasePlanViewModel load_plan (RepositorySession session, string base_hex) throws GLib.Error {
            var vm = new RebasePlanViewModel (session, base_hex);
            if (vm.loading) {
                SourceFunc resume = load_plan.callback;
                ulong sig = vm.notify["loading"].connect (() => {
                    if (!vm.loading) {
                        GLib.Idle.add ((owned) resume);
                    }
                });
                yield;
                vm.disconnect (sig);
            }
            vm.credit_contributors = false;
            if (vm.rows.size == 0 || (!vm.can_start && vm.validation_error != null)) {
                string err = vm.validation_error ?? _("No commits to rewrite.");
                vm.dispose_vm ();
                throw new GitError.FAILED ("%s", err);
            }
            return vm;
        }

        public static int index_of (RebasePlanViewModel vm, Oid oid) {
            for (int i = 0; i < vm.rows.size; i++) {
                if (Oid.equal (vm.rows.get (i).oid, oid)) {
                    return i;
                }
            }
            return -1;
        }

        private static int require_row (RebasePlanViewModel vm, Oid oid) throws GLib.Error {
            int i = index_of (vm, oid);
            if (i < 0) {
                throw new GitError.FAILED (_("Commit %s is not in the current branch's history.").printf (oid.short_hex ()));
            }
            return i;
        }

        /** Rebase that replaces the message of `target` (whose parent is `base_hex`). */
        public static async RebaseRequest reword_request (
            RepositorySession session, string base_hex, Oid target, string message
        ) throws GLib.Error {
            var vm = yield load_plan (session, base_hex);
            try {
                int i = require_row (vm, target);
                vm.set_action (i, RebaseAction.REWORD);
                vm.selected_index = i;
                vm.update_selected_message (message);
                return vm.build_request ();
            } finally {
                vm.dispose_vm ();
            }
        }

        /** Rebase that stops after applying `target` so it can be amended or split. */
        public static async RebaseRequest edit_request (
            RepositorySession session, string base_hex, Oid target
        ) throws GLib.Error {
            var vm = yield load_plan (session, base_hex);
            try {
                vm.set_action (require_row (vm, target), RebaseAction.EDIT);
                return vm.build_request ();
            } finally {
                vm.dispose_vm ();
            }
        }

        /** Rebase that re-commits `target` with author `author` ("Name <email>"), keeping its message. */
        public static async RebaseRequest author_request (
            RepositorySession session, string base_hex, Oid target, string author
        ) throws GLib.Error {
            var vm = yield load_plan (session, base_hex);
            RebaseRequest? req = null;
            try {
                require_row (vm, target);
                req = vm.build_request ();
            } finally {
                vm.dispose_vm ();
            }
            string todo = req.interactive_plan_files.get ("todo");
            string quoted = "'" + author.strip ().replace ("'", "'\\''") + "'";
            var sb = new GLib.StringBuilder ();
            bool inserted = false;
            foreach (string line in todo.split ("\n")) {
                if (line == "") {
                    continue;
                }
                sb.append (line);
                sb.append_c ('\n');
                if (!inserted && line.has_prefix ("pick " + target.hex + " ")) {
                    sb.append ("exec git commit --amend --no-edit --no-verify -q --author=" + quoted + "\n");
                    inserted = true;
                }
            }
            if (!inserted) {
                throw new GitError.FAILED (_("Commit %s is not in the current branch's history.").printf (target.short_hex ()));
            }
            req.interactive_plan_files.set ("todo", sb.str);
            return req;
        }

        /**
         * Plan that squashes `oldest_first` (a first-parent chain whose oldest commit's parent is
         * `base_hex`) into its oldest commit. Read the proposed message from
         * {@link squash_default_message}, then finish with {@link squash_request}.
         */
        public static async RebasePlanViewModel prepare_squash (
            RepositorySession session, string base_hex, Gee.List<Oid?> oldest_first
        ) throws GLib.Error {
            var vm = yield load_plan (session, base_hex);
            try {
                int first = require_row (vm, oldest_first.get (0));
                for (int k = 1; k < oldest_first.size; k++) {
                    int i = require_row (vm, oldest_first.get (k));
                    if (i != first + k) {
                        throw new GitError.FAILED (_("The selected commits are not consecutive."));
                    }
                    vm.set_action (i, RebaseAction.SQUASH);
                }
                vm.selected_index = first;
            } catch (GLib.Error e) {
                vm.dispose_vm ();
                throw e;
            }
            return vm;
        }

        public static string squash_default_message (RebasePlanViewModel vm) {
            return vm.build_group_default_message (vm.selected_index).chomp ();
        }

        /** Finishes a squash plan from {@link prepare_squash} with the final message; disposes `vm`. */
        public static RebaseRequest squash_request (RebasePlanViewModel vm, string message) throws GLib.Error {
            try {
                vm.update_selected_message (message);
                return vm.build_request ();
            } finally {
                vm.dispose_vm ();
            }
        }
    }
}
