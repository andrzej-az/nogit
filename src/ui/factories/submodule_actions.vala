using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs repository-scoped submodule menu/panel actions (`repo.submodule_*`,
     * `repo.manage_submodules`) and hosts shared UI flows: the detached-work guard dialog and
     * two-step submodule removal.
     */
    public class SubmoduleActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            AppServices? services,
            RepositorySession session
        ) {
            var win_ref = new WeakWindowRef (window);
            var srv_ref = services != null ? new WeakObjectRef (services) : null;
            var sess_ref = new WeakObjectRef (session);

            var add_act = new GLib.SimpleAction ("submodule_add", null);
            add_act.activate.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "add_submodule_dialog", true);
                }
            });
            group.add_action (add_act);

            var init_act = new GLib.SimpleAction ("submodule_init_all", null);
            init_act.activate.connect (() => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    SubmoduleCommands.run_init_update.begin (s, null, true, true, SubmoduleUpdateMode.RECORDED);
                }
            });
            group.add_action (init_act);

            var upd_act = new GLib.SimpleAction ("submodule_update_all", null);
            upd_act.activate.connect (() => {
                var w = win_ref.get_window ();
                var sv = srv_ref != null ? (srv_ref.get_obj () as AppServices) : null;
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    var req = new SubmoduleUpdateRequest () {
                        init = false,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    update_with_guard.begin (w, sv, s, req);
                }
            });
            group.add_action (upd_act);

            var rem_upd_act = new GLib.SimpleAction ("submodule_update_remote", null);
            rem_upd_act.activate.connect (() => {
                var w = win_ref.get_window ();
                var sv = srv_ref != null ? (srv_ref.get_obj () as AppServices) : null;
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    var req = new SubmoduleUpdateRequest () {
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.REMOTE_CHECKOUT
                    };
                    update_with_guard.begin (w, sv, s, req);
                }
            });
            group.add_action (rem_upd_act);

            var sync_act = new GLib.SimpleAction ("submodule_sync", null);
            sync_act.activate.connect (() => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null && s.operations != null) {
                    s.operations.submodule_sync.begin (null, false);
                }
            });
            group.add_action (sync_act);

            var manage_act = new GLib.SimpleAction ("manage_submodules", null);
            manage_act.activate.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    var settings_win = View.open_from (w, "repo_settings", true);
                    var rsv = settings_win != null ? (View.for_window (settings_win) as RepoSettingsView) : null;
                    if (rsv != null) {
                        rsv.select_tab ("submodules");
                    }
                }
            });
            group.add_action (manage_act);
        }

        /**
         * Runs the detached-work guard before moving a submodule's HEAD or clearing its worktree.
         * Offers "Create Branch for These Commits…", "Update Anyway", and "Cancel".
         * Returns true if safe to proceed, or false if the user cancelled or branched instead.
         */
        public static async bool confirm_guard_plan (
            Gtk.Window? parent,
            AppServices? services,
            SubmoduleGuardPlan plan
        ) {
            if (!plan.has_risk) {
                return true;
            }
            if (parent == null) {
                return false;
            }
            SubmoduleGuardActionKind kind = plan.kind;
            string proceed_label = (kind == SubmoduleGuardActionKind.DEINIT)
                ? _("Deinitialise Anyway")
                : (kind == SubmoduleGuardActionKind.REMOVE ? _("Remove Anyway") : _("Update Anyway"));
            string[] buttons = { _("Cancel"), _("Create Branch for These Commits…"), proceed_label };
            int choice = yield Confirm.choose (parent, plan.title (), plan.summary_body (), buttons, 0, 0);
            if (choice == 1) {
                string? target_wt = plan.first_at_risk_worktree;
                if (target_wt == null && plan.risks.size > 0) {
                    var dr = plan.first_detached_risk;
                    if (dr != null && dr.work_tree_path != null) {
                        target_wt = dr.work_tree_path;
                    }
                }
                if (target_wt != null && services != null) {
                    yield open_add_branch_in_submodule (parent, services, target_wt);
                }
                return false;
            }
            return choice == 2;
        }

        public static async bool confirm_guard (
            Gtk.Window? parent,
            AppServices? services,
            RepositorySession session,
            SubmoduleGuardActionKind kind,
            string[]? paths = null
        ) {
            var copy_paths = new Gee.ArrayList<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != "") {
                        copy_paths.add (p);
                    }
                }
            }
            string[]? arg = copy_paths.size > 0 ? copy_paths.to_array () : null;
            var plan = yield SubmoduleCommands.plan_guard (session, kind, arg);
            return yield confirm_guard_plan (parent, services, plan);
        }

        private static async void open_add_branch_in_submodule (
            Gtk.Window parent,
            AppServices services,
            string sub_worktree
        ) {
            var view = View.for_window (parent);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            if (nav == null) {
                return;
            }
            try {
                var sub_session = yield services.open_repository (GLib.File.new_for_path (sub_worktree));
                var ctx = new ViewContext (services, sub_session, false);
                ctx.start_label = "HEAD";
                if (sub_session.head != null && sub_session.head.oid != null) {
                    ctx.start_commit = sub_session.head.oid;
                }
                var dlg = nav.build_window_for ("add_branch_dialog", parent.get_application (), ctx);
                dlg.set_transient_for (parent);
                dlg.set_modal (true);
                dlg.present ();
            } catch (GLib.Error e) {
            }
        }

        public static async bool update_with_guard (
            Gtk.Window? parent,
            AppServices? services,
            RepositorySession session,
            SubmoduleUpdateRequest req
        ) {
            return yield update_with_guard_kind (parent, services, session, req, null);
        }

        public static async bool update_with_guard_kind (
            Gtk.Window? parent,
            AppServices? services,
            RepositorySession session,
            SubmoduleUpdateRequest req,
            SubmoduleGuardActionKind? guard_kind_override
        ) {
            var copy_paths = new Gee.ArrayList<string> ();
            if (req.paths != null) {
                foreach (string p in req.paths) {
                    if (p != "") {
                        copy_paths.add (p);
                    }
                }
            }
            string[]? arg = copy_paths.size > 0 ? copy_paths.to_array () : null;
            SubmoduleGuardActionKind kind = guard_kind_override ?? ((req.mode != SubmoduleUpdateMode.RECORDED)
                ? SubmoduleGuardActionKind.UPDATE_REMOTE
                : SubmoduleGuardActionKind.UPDATE);
            bool ok = yield confirm_guard (parent, services, session, kind, arg);
            if (!ok) {
                return false;
            }
            var outcome = yield SubmoduleCommands.run_init_update (
                session, arg, req.init, req.recursive, req.mode
            );
            return outcome.ok;
        }

        public static async bool deinit_with_guard (
            Gtk.Window? parent,
            AppServices? services,
            RepositorySession session,
            string path
        ) {
            var plan = yield SubmoduleCommands.plan_guard (session, SubmoduleGuardActionKind.DEINIT, { path });
            bool had_risk = plan.has_risk;
            if (had_risk) {
                bool ok = yield confirm_guard (parent, services, session, SubmoduleGuardActionKind.DEINIT, { path });
                if (!ok) {
                    return false;
                }
            } else {
                bool ok = yield Confirm.ask (
                    parent,
                    _("Deinitialise '%s'?").printf (path),
                    _("This clears the working tree of '%s' and unregisters it locally while keeping .git/modules/ intact.").printf (path),
                    _("Deinitialise"),
                    _("Cancel")
                );
                if (!ok) {
                    return false;
                }
            }
            if (session.operations == null) {
                return false;
            }
            var outcome = yield session.operations.submodule_deinit (path, had_risk);
            return outcome.ok;
        }

        /**
         * Two-step remove:
         *   1. Confirms & removes the submodule from `.gitmodules` and working tree (keeping `.git/modules/<name>`).
         *   2. If `.git/modules/<name>` exists, shows its size and asks whether to move it to Trash or keep it.
         */
        public static async bool remove_two_step (
            Gtk.Window? parent,
            AppServices? services,
            RepositorySession session,
            string path
        ) {
            var info = yield SubmoduleCommands.inspect_remove (session, path);
            bool had_risk = info.risk != null && info.risk.has_risk;
            if (had_risk) {
                bool ok = yield confirm_guard (parent, services, session, SubmoduleGuardActionKind.REMOVE, { path });
                if (!ok) {
                    return false;
                }
            } else {
                bool ok = yield Confirm.ask (
                    parent,
                    _("Remove Submodule '%s'?").printf (path),
                    _("Removes '%s' from the working tree and .gitmodules (you can commit the removal afterwards). The cached clone under .git/modules/ is kept unless you delete it in the next step.").printf (path),
                    _("Remove Submodule"),
                    _("Cancel")
                );
                if (!ok) {
                    return false;
                }
            }

            if (session.operations == null) {
                return false;
            }
            var outcome = yield session.operations.submodule_remove (path, had_risk, false);
            if (!outcome.ok) {
                return false;
            }

            if (info.modules_dir_exists) {
                string sz_txt = ByteSizeFormat.format (info.modules_dir_bytes);
                var sb = new GLib.StringBuilder ();
                sb.append (_("Submodule '%s' was removed from the working tree.\n\nIts internal git database remains at:\n%s (%s)\n\nKeeping it preserves local branches and object cache so switching back is fast. Deleting moves it to the Trash.").printf (
                    path,
                    info.modules_dir_path ?? ".git/modules/%s".printf (info.name),
                    sz_txt
                ));
                if (info.unpushed_branches.size > 0 || (info.risk != null && info.risk.has_detached_commits)) {
                    sb.append ("\n\n");
                    sb.append (_("Unpushed work stored inside this folder:"));
                    foreach (string br in info.unpushed_branches) {
                        sb.append_printf ("\n• %s", br);
                    }
                    if (info.risk != null && info.risk.has_detached_commits) {
                        int dc = info.risk.detached_commit_count > 0 ? (int) info.risk.detached_commit_count : info.risk.detached_commits.size;
                        sb.append ("\n• ");
                        sb.append (ngettext (
                            "%d detached-only commit",
                            "%d detached-only commits",
                            dc
                        ).printf (dc));
                    }
                }
                var w_ask = parent != null ? new WeakWindowRef (parent) : null;
                bool delete_cache = yield Confirm.ask (
                    parent,
                    _("Also Delete Cached .git/modules Directory?"),
                    sb.str,
                    _("Delete .git/modules Cache"),
                    _("Keep Cache")
                );
                if (delete_cache) {
                    var del_res = yield SubmoduleCommands.delete_modules_dir (session, info, false);
                    if (!del_res.deleted && del_res.needs_permanent_confirm) {
                        Gtk.Window? w_perm = w_ask != null ? w_ask.get_window () : null;
                        if (w_perm != null) {
                            bool perm_ok = yield Confirm.ask (
                                w_perm,
                                _("Can't Move to Trash — Delete Permanently?"),
                                _("Could not move '%s' to Trash (%s).\n\nDelete it permanently? This cannot be undone.").printf (
                                    info.modules_dir_path ?? info.name,
                                    del_res.error_message ?? _("Trash unsupported")
                                ),
                                _("Delete Permanently"),
                                _("Cancel")
                            );
                            if (perm_ok) {
                                yield SubmoduleCommands.delete_modules_dir (session, info, true);
                            }
                        }
                    }
                }
            }
            return true;
        }
    }
}
