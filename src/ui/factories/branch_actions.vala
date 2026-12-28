using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs repository-level branch, checkout, rename, delete, tag-placeholder, and copy
     * actions (`repo.*`) on main and log windows.
     */
    public class BranchActions : GLib.Object {

        public static void install (
            ActionContext ctx,
            GLib.SimpleActionGroup group
        ) {
            var branches = ctx.branches;
            if (branches == null) {
                return;
            }
            var win_ref = new WeakWindowRef (ctx.window);
            var sess_ref = new WeakObjectRef (ctx.session);
            var br_ref = new WeakObjectRef (branches);
            var g_ref = (ctx.graph != null) ? new WeakObjectRef (ctx.graph) : null;
            var stack_ref = (ctx.mode_stack != null) ? new WeakObjectRef (ctx.mode_stack) : null;
            var ops = ctx.session.operations;

            ActionRegistry.add (group, "add_branch", null, (param) => {
                var w = win_ref.get_window ();
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                var st = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
                if (w == null) {
                    return;
                }
                bool use_graph = (g != null && g.selected_commit != null
                    && (st == null || (st.get_visible_child_name () ?? "") == "page_history"));
                if (use_graph) {
                    open_add_branch_at (w, g.selected_commit.oid, g.selected_commit.oid.short_hex ());
                } else {
                    View.open_from (w, "add_branch_dialog", true);
                }
            }, ops);

            ActionRegistry.add (group, "create_branch_at", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w == null || param == null) {
                    return;
                }
                string spec = param.get_string ();
                int sep = spec.index_of_char ('|');
                string hex = (sep >= 0) ? spec.substring (0, sep) : spec;
                string? label = (sep >= 0) ? spec.substring (sep + 1) : null;
                Oid? oid = Oid.parse (hex);
                if (oid != null) {
                    open_add_branch_at (w, oid, label);
                }
            }, ops);

            ActionRegistry.add (group, "switch_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_switch_local.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "switch_remote", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                var b = br_ref.get_obj () as BranchesPanelViewModel;
                if (w != null && s != null && b != null && param != null) {
                    run_switch_remote.begin (w, s, b, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "checkout_commit", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w == null || s == null || param == null) {
                    return;
                }
                Oid? oid = Oid.parse (param.get_string ());
                if (oid != null) {
                    run_checkout_detached.begin (w, s, oid);
                }
            }, ops);

            ActionRegistry.add (group, "rename_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_rename_branch.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "delete_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_delete_branch.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "copy_ref_name", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    w.get_clipboard ().set_text (param.get_string ());
                }
            });

            // Current-HEAD disabled actions so context menus show insensitive items cleanly.
            foreach (unowned string disabled_act in new string[] {
                "switch_current_branch", "delete_current_branch"
            }) {
                ActionRegistry.add_disabled (group, disabled_act, GLib.VariantType.STRING);
            }

        }

        public static void open_add_branch_at (Gtk.Window parent, Oid commit, string? label = null) {
            var v = View.for_window (parent);
            ViewContext? ctx = (v != null && v.context != null) ? v.context.for_branch_start (commit, label) : null;
            View.open_from_context (parent, "add_branch_dialog", true, true, ctx);
        }

        public static async bool offer_stash_and_switch (
            Gtk.Window win,
            RepositorySession session,
            string error_text,
            SwitchTarget target
        ) {
            return yield run_stash_and_retry (win, session, error_text, target, null, null);
        }

        public static async bool offer_stash_and_create (
            Gtk.Window win,
            RepositorySession session,
            string error_text,
            string branch_name,
            string start_point
        ) {
            return yield run_stash_and_retry (win, session, error_text, null, branch_name, start_point);
        }

        private static async bool run_stash_and_retry (
            Gtk.Window win,
            RepositorySession session,
            string error_text,
            SwitchTarget? target,
            string? create_name,
            string? create_start
        ) {
            var ops = session.operations;
            if (ops == null) {
                return false;
            }
            var win_ref = new WeakWindowRef (win);
            var details = ErrorMapper.parse_would_overwrite_details (error_text);
            bool include_untracked = details.untracked.size > 0;
            string list = BranchCommands.format_bullet_paths (details.all);
            string untracked_note = include_untracked
                ? _("Untracked files %s will be stashed too.\n\n").printf (
                    BranchCommands.format_inline_paths (details.untracked)
                )
                : "";
            bool stash_ok = yield Confirm.ask (
                win,
                _("Local Changes Would Be Overwritten"),
                _("Your local changes would be overwritten by switching:%s\n\n%sStash your changes and switch? (The stash remains saved for you to pop later.)").printf (
                    list, untracked_note
                ),
                _("Stash and Switch"),
                _("Cancel")
            );
            if (!stash_ok) {
                return false;
            }
            var res = yield BranchCommands.stash_and_retry (session, include_untracked, target, create_name, create_start);
            if (res.status == StashRetryStatus.STASH_FAILED || res.status == StashRetryStatus.RETRY_FAILED) {
                var w = win_ref.get_window ();
                if (w != null && res.alert_outcome != null) {
                    OperationFeedback.show_custom_error (
                        w, ops, res.alert_outcome,
                        res.alert_title ?? "Operation Failed",
                        res.alert_summary ?? "Operation failed",
                        res.alert_detail ?? ""
                    );
                }
                return false;
            }
            return res.status == StashRetryStatus.DONE;
        }

        private static async bool confirm_recursive_switch (
            Gtk.Window win,
            RepositorySession session,
            SwitchTarget target
        ) {
            if (!SubmoduleCommands.is_recursive_switch_active (session)) {
                return true;
            }
            var win_ref = new WeakWindowRef (win);
            var plan = yield SubmoduleCommands.plan_recursive_switch_guard (session, target);
            if (!plan.has_risk) {
                return true;
            }
            var w = win_ref.get_window ();
            var view = w != null ? View.for_window (w) : null;
            AppServices? srv = (view != null && view.context != null) ? view.context.services : null;
            return yield SubmoduleActions.confirm_guard_plan (w, srv, plan);
        }

        private static async void run_switch_target (
            Gtk.Window win,
            RepositorySession session,
            SwitchTarget target
        ) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            string? local = (target.local_branch != null && target.remote_branch == null) ? target.local_branch : null;
            if (local != null && (yield offer_handoff (win, session, local, true))) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            if (!(yield confirm_recursive_switch (win, session, target))) {
                return;
            }
            var outcome = yield ops.switch_to (target, true);
            var w = win_ref.get_window ();
            if (outcome.ok || w == null) {
                return;
            }
            if (outcome.error is GitError.WOULD_OVERWRITE) {
                yield offer_stash_and_switch (w, session, outcome.error.message ?? "", target);
            } else if (outcome.error is GitError.CHECKED_OUT_ELSEWHERE) {
                yield handoff_after_error (w, session, local ?? target.new_local_name ?? "", outcome);
            }
        }

        private static async void run_switch_local (Gtk.Window win, RepositorySession session, string name,
                                                    bool check_worktrees = true) {
            if (check_worktrees && (yield offer_handoff (win, session, name, true))) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            if (!(yield confirm_recursive_switch (win, session, new SwitchTarget.local (name)))) {
                return;
            }
            var outcome = yield BranchCommands.switch_local_branch (session, name);
            var w = win_ref.get_window ();
            if (outcome == null || outcome.ok || w == null) {
                return;
            }
            if (outcome.error is GitError.WOULD_OVERWRITE) {
                yield offer_stash_and_switch (w, session, outcome.error.message ?? "", new SwitchTarget.local (name));
            } else if (outcome.error is GitError.CHECKED_OUT_ELSEWHERE) {
                yield handoff_after_error (w, session, name, outcome);
            }
        }

        /**
         * The checkout handoff: when local branch `name` is open in another worktree, asks
         * what to do instead (or, with "Always switch without asking" and `honor_suppressed`,
         * switches this window to that worktree straight away). True when it took over, so
         * the caller must not switch.
         */
        private static async bool offer_handoff (Gtk.Window win, RepositorySession session, string name,
                                                 bool honor_suppressed) {
            var plan = BranchCommands.plan_handoff (session, name);
            if (plan == null) {
                return false;
            }
            yield run_handoff (win, session, plan, honor_suppressed);
            return true;
        }

        /* A switch that git refused because another worktree has the branch (the list was stale). */
        private static async void handoff_after_error (Gtk.Window win, RepositorySession session, string name,
                                                       OpOutcome outcome) {
            var win_ref = new WeakWindowRef (win);
            yield session.worktrees.refresh ();
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            var plan = name != "" ? BranchCommands.plan_handoff (session, name) : null;
            if (plan != null) {
                yield run_handoff (w, session, plan, true);
                return;
            }
            // No worktree to offer after all: show git's error as the op would have.
            var ops = session.operations;
            if (ops != null && outcome.error != null) {
                var pres = ErrorPresenter.describe (outcome.error, ErrorContext.USER_WRITE, null, outcome.title);
                OperationFeedback.show_custom_error (w, ops, outcome, pres.title, pres.message, pres.copy_text);
            }
        }

        private static async void run_handoff (Gtk.Window win, RepositorySession session, WorktreeHandoffPlan plan,
                                               bool honor_suppressed) {
            var view = View.for_window (win);
            SettingsService? settings = (view != null && view.context != null && view.context.services != null)
                ? view.context.services.settings : null;
            var folder = File.new_for_path (plan.worktree.path);
            if (honor_suppressed && !plan.folder_missing && settings != null
                && settings.is_confirmation_suppressed (WorktreeHandoffPlan.SUPPRESS_ID)) {
                yield RepositorySwitch.request (win, folder, false);
                return;
            }
            var win_ref = new WeakWindowRef (win);
            var answer = yield Confirm.choose_with_option (
                win, plan.title, plan.body, plan.labels, plan.default_index, 0, plan.option_label
            );
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            switch (plan.choice_at (answer.index)) {
                case HandoffChoice.SWITCH:
                    if (answer.option_checked && settings != null) {
                        settings.suppress_confirmation (WorktreeHandoffPlan.SUPPRESS_ID);
                    }
                    yield RepositorySwitch.request (w, folder, false);
                    break;
                case HandoffChoice.NEW_WINDOW:
                    yield RepositorySwitch.request (w, folder, true);
                    break;
                case HandoffChoice.DETACHED:
                    yield run_switch_target (w, session, new SwitchTarget.detached (plan.tip));
                    break;
                case HandoffChoice.PRUNE_AND_SWITCH:
                    var ops = session.operations;
                    if (ops != null && (yield ops.worktree_prune ()).ok) {
                        var w2 = win_ref.get_window ();
                        if (w2 != null) {
                            yield run_switch_local (w2, session, plan.branch, false);
                        }
                    }
                    break;
                default:
                    break;
            }
        }

        private static async void run_switch_remote (
            Gtk.Window win,
            RepositorySession session,
            BranchesPanelViewModel branches,
            string remote_short_name
        ) {
            var win_ref = new WeakWindowRef (win);
            var plan = BranchCommands.prepare_remote_switch (session, branches, remote_short_name);
            string? local_override = null;
            if (plan.kind != RemoteSwitchKind.READY) {
                if (plan.kind == RemoteSwitchKind.TRACKING_EXISTS) {
                    int choice = yield Confirm.choose (
                        win,
                        _("Branch '%s' Already Exists").printf (plan.default_local),
                        _("Local branch '%s' already tracks %s.").printf (plan.default_local, remote_short_name),
                        { "Cancel", "Create With Another Name…", "Switch to '%s'".printf (plan.default_local) },
                        2,
                        0
                    );
                    if (choice == 2) {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            yield run_switch_local (w, session, plan.default_local);
                        }
                        return;
                    }
                    if (choice != 1) {
                        return;
                    }
                }
                var w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                var ivm = InputDialogViewModel.for_local_branch_name (session, remote_short_name, plan.default_local);
                bool ok = yield InputDialogView.ask (w, ivm);
                if (!ok) {
                    return;
                }
                local_override = ivm.value.strip ();
            }
            var w_switch = win_ref.get_window ();
            if (w_switch != null) {
                yield run_switch_target (w_switch, session, new SwitchTarget.remote (remote_short_name, local_override));
            }
        }

        private static async void run_checkout_detached (Gtk.Window win, RepositorySession session, Oid commit) {
            // A local branch at this commit (other than the checked-out one) is the usual intent;
            // one free to check out here wins over one open in another worktree.
            string? branch = null;
            string? elsewhere = null;
            if (session.refs != null) {
                foreach (var r in session.refs) {
                    if (r.kind == RefKind.LOCAL_BRANCH && !r.is_head && Oid.equal (r.peeled, commit)) {
                        if (BranchCommands.plan_handoff (session, r.short_name) == null) {
                            branch = r.short_name;
                            break;
                        }
                        elsewhere = elsewhere ?? r.short_name;
                    }
                }
            }
            if (branch == null && elsewhere != null) {
                // Its Check Out Detached Here is this commit; always ask, a commit was picked.
                yield offer_handoff (win, session, elsewhere, false);
                return;
            }
            if (branch != null) {
                int choice = yield Confirm.choose (
                    win,
                    _("Check Out Commit"),
                    _("Branch '%s' points at %s. Switch to the branch, or check out the commit as a detached HEAD?").printf (
                        branch, commit.short_hex ()
                    ),
                    { _("Cancel"), _("Check Out Detached"), _("Switch to '%s'").printf (branch) },
                    2,
                    0
                );
                if (choice == 2) {
                    yield run_switch_local (win, session, branch);
                } else if (choice == 1) {
                    yield run_switch_target (win, session, new SwitchTarget.detached (commit));
                }
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Check Out Detached HEAD?"),
                _("Checking out %s will leave you in detached HEAD state.\n\nNew commits made here will not belong to any branch until you create one.").printf (
                    commit.short_hex ()
                ),
                _("Check Out"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            yield run_switch_target (win, session, new SwitchTarget.detached (commit));
        }

        private static async void run_rename_branch (Gtk.Window win, RepositorySession session, string old_name) {
            if (session.operations == null) {
                return;
            }
            var ivm = InputDialogViewModel.for_rename_branch (session, old_name);
            bool ok = yield InputDialogView.ask (win, ivm);
            if (!ok) {
                return;
            }
            if (session.operations != null) {
                yield session.operations.rename_branch (old_name, ivm.value);
            }
        }

        private static async void run_delete_branch (Gtk.Window win, RepositorySession session, string name) {
            if (session.operations == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            var blocked = BranchCommands.precheck_delete_branch (session, name);
            if (blocked != null) {
                yield Confirm.inform (win, blocked.prompt_title ?? _("Cannot Delete Branch"), blocked.prompt_body ?? "");
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Delete Branch '%s'?").printf (name),
                _("Delete local branch '%s'?").printf (name),
                _("Delete"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            var step = yield BranchCommands.try_delete_branch (session, name, false);
            if (step.status == DeleteBranchStatus.NEEDS_FORCE) {
                var w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                bool force_ok = yield Confirm.ask (
                    w,
                    step.prompt_title ?? _("Force Delete Unmerged Branch?"),
                    step.prompt_body ?? "",
                    _("Force Delete"),
                    _("Cancel")
                );
                if (force_ok) {
                    yield BranchCommands.try_delete_branch (session, name, true);
                }
            }
        }
    }
}
