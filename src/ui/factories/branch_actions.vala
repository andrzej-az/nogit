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
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            RepositorySession session,
            BranchesPanelViewModel branches,
            GraphPanelViewModel? graph = null,
            Gtk.Stack? mode_stack = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var sess_ref = new WeakObjectRef (session);
            var br_ref = new WeakObjectRef (branches);
            var g_ref = (graph != null) ? new WeakObjectRef (graph) : null;
            var stack_ref = (mode_stack != null) ? new WeakObjectRef (mode_stack) : null;
            var ops = session.operations;

            if (group.lookup_action ("add_branch") == null) {
                var act_add = new GLib.SimpleAction ("add_branch", null);
                act_add.activate.connect (() => {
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
                });
                group.add_action (act_add);
                ActionState.bind_not_busy (act_add, ops);
            }

            if (group.lookup_action ("create_branch_at") == null) {
                var act_at = new GLib.SimpleAction ("create_branch_at", GLib.VariantType.STRING);
                act_at.activate.connect ((param) => {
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
                });
                group.add_action (act_at);
                ActionState.bind_not_busy (act_at, ops);
            }

            if (group.lookup_action ("switch_branch") == null) {
                var act_sw = new GLib.SimpleAction ("switch_branch", GLib.VariantType.STRING);
                act_sw.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_switch_local.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act_sw);
                ActionState.bind_not_busy (act_sw, ops);
            }

            if (group.lookup_action ("switch_remote") == null) {
                var act_rm = new GLib.SimpleAction ("switch_remote", GLib.VariantType.STRING);
                act_rm.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    if (w != null && s != null && b != null && param != null) {
                        run_switch_remote.begin (w, s, b, param.get_string ());
                    }
                });
                group.add_action (act_rm);
                ActionState.bind_not_busy (act_rm, ops);
            }

            if (group.lookup_action ("checkout_commit") == null) {
                var act_det = new GLib.SimpleAction ("checkout_commit", GLib.VariantType.STRING);
                act_det.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w == null || s == null || param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ());
                    if (oid != null) {
                        run_checkout_detached.begin (w, s, oid);
                    }
                });
                group.add_action (act_det);
                ActionState.bind_not_busy (act_det, ops);
            }

            if (group.lookup_action ("rename_branch") == null) {
                var act_ren = new GLib.SimpleAction ("rename_branch", GLib.VariantType.STRING);
                act_ren.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_rename_branch.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act_ren);
                ActionState.bind_not_busy (act_ren, ops);
            }

            if (group.lookup_action ("delete_branch") == null) {
                var act_del = new GLib.SimpleAction ("delete_branch", GLib.VariantType.STRING);
                act_del.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_delete_branch.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act_del);
                ActionState.bind_not_busy (act_del, ops);
            }

            if (group.lookup_action ("copy_ref_name") == null) {
                var act_copy = new GLib.SimpleAction ("copy_ref_name", GLib.VariantType.STRING);
                act_copy.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        w.get_clipboard ().set_text (param.get_string ());
                    }
                });
                group.add_action (act_copy);
            }

            // Current-HEAD disabled actions so context menus show insensitive items cleanly.
            foreach (unowned string disabled_act in new string[] {
                "switch_current_branch", "delete_current_branch"
            }) {
                if (group.lookup_action (disabled_act) == null) {
                    var act = new GLib.SimpleAction (disabled_act, GLib.VariantType.STRING);
                    act.set_enabled (false);
                    group.add_action (act);
                }
            }

            if (group.lookup_action ("open_worktree") == null) {
                var act_owt = new GLib.SimpleAction ("open_worktree", GLib.VariantType.STRING);
                act_owt.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        run_open_worktree.begin (w, param.get_string ());
                    }
                });
                group.add_action (act_owt);
            }
            if (group.lookup_action ("reveal_worktree") == null) {
                var act_rwt = new GLib.SimpleAction ("reveal_worktree", GLib.VariantType.STRING);
                act_rwt.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        var launcher = new Gtk.FileLauncher (GLib.File.new_for_path (param.get_string ()));
                        launcher.open_containing_folder.begin (w, null);
                    }
                });
                group.add_action (act_rwt);
            }
            if (group.lookup_action ("remove_worktree") == null) {
                var act_rmwt = new GLib.SimpleAction ("remove_worktree", GLib.VariantType.STRING);
                act_rmwt.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    if (w != null && s != null && param != null) {
                        run_remove_worktree.begin (w, s, b, param.get_string ());
                    }
                });
                group.add_action (act_rmwt);
                ActionState.bind_not_busy (act_rmwt, ops);
            }
            if (group.lookup_action ("prune_worktrees") == null) {
                var act_pwt = new GLib.SimpleAction ("prune_worktrees", null);
                act_pwt.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    var b = br_ref.get_obj () as BranchesPanelViewModel;
                    if (s != null) {
                        run_prune_worktrees.begin (s, b);
                    }
                });
                group.add_action (act_pwt);
                ActionState.bind_not_busy (act_pwt, ops);
            }
        }

        private static async void run_open_worktree (Gtk.Window from, string path) {
            var view = View.for_window (from);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            string screen_id = (view != null && view.screen_id != "") ? view.screen_id : "log_window";
            if (nav == null) {
                return;
            }
            try {
                var win = yield nav.open_repository_window (screen_id, GLib.File.new_for_path (path), from.get_application ());
                win.present ();
            } catch (GLib.Error e) {
                ErrorPresenter.present_dialog (from, e, ErrorContext.REPO_OPEN);
            }
        }

        private static async void run_remove_worktree (
            Gtk.Window win,
            RepositorySession session,
            BranchesPanelViewModel? branches,
            string wt_path
        ) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            bool dirty = false;
            try {
                var wt_dir = GLib.File.new_for_path (wt_path);
                if (wt_dir.query_exists ()) {
                    var info = yield session.backend.open (wt_dir, null);
                    var st = yield session.backend.status (info, new StatusOptions (), null);
                    dirty = (st.entries.size > 0);
                }
            } catch (GLib.Error e) {
                // ignore status probe failure; git worktree remove will still refuse if dirty
            }
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            if (dirty) {
                bool force_ok = yield Confirm.ask (
                    w,
                    _("Remove Dirty Worktree?"),
                    _("Worktree \"%s\" contains uncommitted or untracked changes.\n\nForce removal anyway? Local changes in that worktree will be permanently lost.").printf (wt_path),
                    _("Force Remove"),
                    _("Cancel")
                );
                if (!force_ok) {
                    return;
                }
                yield ops.worktree_remove (wt_path, true);
            } else {
                bool ok = yield Confirm.ask (
                    w,
                    _("Remove Worktree?"),
                    _("Remove linked worktree \"%s\"?").printf (wt_path),
                    _("Remove Worktree"),
                    _("Cancel")
                );
                if (!ok) {
                    return;
                }
                var outcome = yield ops.worktree_remove (wt_path, false);
                if (outcome.failed && outcome.error is GitError.WORKTREE_DIRTY) {
                    var w2 = win_ref.get_window ();
                    if (w2 != null) {
                        bool force_ok = yield Confirm.ask (
                            w2,
                            _("Remove Dirty Worktree?"),
                            _("Worktree \"%s\" has modified or untracked files.\n\nForce removal anyway?").printf (wt_path),
                            _("Force Remove"),
                            _("Cancel")
                        );
                        if (force_ok) {
                            yield ops.worktree_remove (wt_path, true);
                        }
                    }
                }
            }
            if (branches != null) {
                yield branches.refresh_worktrees_async ();
            }
        }

        private static async void run_prune_worktrees (RepositorySession session, BranchesPanelViewModel? branches) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            yield ops.worktree_prune ();
            if (branches != null) {
                yield branches.refresh_worktrees_async ();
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
            var win_ref = new WeakWindowRef (win);
            if (!(yield confirm_recursive_switch (win, session, target))) {
                return;
            }
            var outcome = yield ops.switch_to (target, true);
            if (!outcome.ok && outcome.error is GitError.WOULD_OVERWRITE) {
                var w = win_ref.get_window ();
                if (w != null) {
                    yield offer_stash_and_switch (w, session, outcome.error.message ?? "", target);
                }
            }
        }

        private static async void run_switch_local (Gtk.Window win, RepositorySession session, string name) {
            var win_ref = new WeakWindowRef (win);
            if (!(yield confirm_recursive_switch (win, session, new SwitchTarget.local (name)))) {
                return;
            }
            var outcome = yield BranchCommands.switch_local_branch (session, name);
            if (outcome != null && !outcome.ok && outcome.error is GitError.WOULD_OVERWRITE) {
                var w = win_ref.get_window ();
                if (w != null) {
                    yield offer_stash_and_switch (w, session, outcome.error.message ?? "", new SwitchTarget.local (name));
                }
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
