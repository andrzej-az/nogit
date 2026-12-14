using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs repository-level remote actions (`repo.fetch`, `repo.fetch_all`,
     * `repo.fetch_remote`, `repo.fetch_remote_prune`, `repo.push`, `repo.push_to`,
     * `repo.push_tag`, `repo.delete_remote_tag`, `repo.delete_remote_branch`) on main windows.
     */
    public class RemoteActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            GLib.SimpleActionGroup group,
            RepositorySession session,
            SettingsService? settings = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var sess_ref = new WeakObjectRef (session);

            if (group.lookup_action ("fetch") == null) {
                var act = new GLib.SimpleAction ("fetch", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        RemoteCommands.fetch.begin (s);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("fetch_all") == null) {
                var act = new GLib.SimpleAction ("fetch_all", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null && s.operations != null) {
                        s.operations.fetch.begin (new FetchRequest () {
                            prune = true,
                            recurse_submodules = RemoteCommands.should_recurse_submodules (s, false)
                        });
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("fetch_remote") == null) {
                var act = new GLib.SimpleAction ("fetch_remote", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null && param != null) {
                        RemoteCommands.fetch.begin (s, param.get_string (), false);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("fetch_remote_prune") == null) {
                var act = new GLib.SimpleAction ("fetch_remote_prune", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null && param != null) {
                        RemoteCommands.fetch.begin (s, param.get_string (), true);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("push") == null) {
                var act = new GLib.SimpleAction ("push", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        run_push_default.begin (w, s, null);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("push_to") == null) {
                var act = new GLib.SimpleAction ("push_to", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "push_dialog", true);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("push_tag") == null) {
                var act = new GLib.SimpleAction ("push_tag", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null && param != null) {
                        run_push_tag.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("delete_remote_tag") == null) {
                var act = new GLib.SimpleAction ("delete_remote_tag", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_delete_remote_tag.begin (w, s, param.get_string ());
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("delete_remote_branch") == null) {
                var act = new GLib.SimpleAction ("delete_remote_branch", new GLib.VariantType ("(ss)"));
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        string rem;
                        string br;
                        param.get ("(ss)", out rem, out br);
                        run_delete_remote_branch.begin (w, s, rem, br);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("delete_remote_head_branch") == null) {
                var act = new GLib.SimpleAction ("delete_remote_head_branch", GLib.VariantType.STRING);
                act.set_enabled (false);
                group.add_action (act);
            }

            if (group.lookup_action ("pull") == null) {
                var act = new GLib.SimpleAction ("pull", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        run_pull_default.begin (w, s, settings);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("pull_dialog") == null) {
                var act = new GLib.SimpleAction ("pull_dialog", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "pull_dialog", true);
                    }
                });
                group.add_action (act);
            }

            if (group.lookup_action ("sync") == null) {
                var act = new GLib.SimpleAction ("sync", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        run_sync.begin (w, s, settings);
                    }
                });
                group.add_action (act);
            }
        }

        public static async bool execute_pull_flow (
            Gtk.Window? win,
            RepositorySession session,
            SettingsService? settings,
            PullPlan plan
        ) {
            if (session.operations == null || plan.kind != PullPlanKind.READY) {
                return false;
            }
            bool use_autostash = plan.autostash;
            if (plan.needs_autostash_confirm) {
                if (win == null) {
                    return false;
                }
                bool ok = yield Confirm.ask (
                    win,
                    _("Uncommitted Changes"),
                    _("Stash changes, pull, then restore them?"),
                    _("Stash & Pull"),
                    _("Cancel")
                );
                if (!ok) {
                    return false;
                }
                use_autostash = true;
            }

            var before_recorded = SubmoduleCommands.snapshot_recorded_oids (session);
            var req = plan.to_request (use_autostash);
            var out_res = yield session.operations.pull (req, false, true);
            if (!out_res.ok && out_res.error is GitError.NOT_FAST_FORWARD) {
                if (win == null) {
                    return false;
                }
                int choice = yield Confirm.choose (
                    win,
                    _("Cannot Fast-Forward"),
                    _("Can't fast-forward: your branch and %s/%s have diverged.").printf (req.remote, req.branch),
                    { "Cancel", "Merge", "Rebase" },
                    1,
                    0
                );
                if (choice == 1) {
                    out_res = yield session.operations.pull (
                        plan.to_request (use_autostash, PullMode.MERGE), false, false
                    );
                } else if (choice == 2) {
                    out_res = yield session.operations.pull (
                        plan.to_request (use_autostash, PullMode.REBASE), false, false
                    );
                } else {
                    return false;
                }
            }
            if (out_res.status == OpStatus.CONFLICTS) {
                if (win != null && !(out_res.error is GitError.STASH_CONFLICT)) {
                    var win_ref = new WeakWindowRef (win);
                    bool open_solver = yield Confirm.ask (
                        win,
                        _("Pull Stopped With Conflicts"),
                        _("Pull stopped with conflicts. Open the Conflict Solver to resolve them, or resolve later / abort from the banner?"),
                        _("Open Conflict Solver"),
                        _("Later")
                    );
                    var w = win_ref.get_window ();
                    if (open_solver && w != null) {
                        ToolActions.open (w, "conflict_solver", null);
                    }
                }
                return false;
            }
            if (out_res.ok && req.recurse_submodules) {
                string[] changed_subs = SubmoduleCommands.changed_submodules_after_pull (session, before_recorded);
                if (changed_subs.length > 0) {
                    var v = win != null ? View.for_window (win) : null;
                    AppServices? srv = (v != null && v.context != null) ? v.context.services : null;
                    var upd_req = new SubmoduleUpdateRequest () {
                        paths = changed_subs,
                        init = false,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    yield SubmoduleActions.update_with_guard_kind (
                        win, srv, session, upd_req, SubmoduleGuardActionKind.SWITCH_OR_PULL
                    );
                }
            }
            return out_res.ok;
        }

        private static async void run_pull_default (
            Gtk.Window? win,
            RepositorySession session,
            SettingsService? settings
        ) {
            var plan = RemoteCommands.plan_pull (session, settings);
            if (plan.kind == PullPlanKind.DETACHED_HEAD) {
                if (win != null) {
                    yield Confirm.inform (win, _("Cannot Pull"), plan.message ?? _("Create a branch first."));
                }
                return;
            }
            if (plan.kind == PullPlanKind.NO_UPSTREAM) {
                if (win != null) {
                    if (RemoteCommands.configured_remotes (session).size > 0) {
                        View.open_from (win, "pull_dialog", true);
                    } else {
                        yield Confirm.inform (win, _("Cannot Pull"), _("No remotes configured."));
                    }
                }
                return;
            }
            yield execute_pull_flow (win, session, settings, plan);
        }

        private static async void run_sync (
            Gtk.Window? win,
            RepositorySession session,
            SettingsService? settings
        ) {
            var plan = RemoteCommands.plan_pull (session, settings);
            if (plan.kind != PullPlanKind.READY) {
                yield run_pull_default (win, session, settings);
                return;
            }
            bool pulled_clean = yield execute_pull_flow (win, session, settings, plan);
            if (!pulled_clean) {
                return;
            }
            yield run_push_default (win, session, null);
        }

        public static void trigger_push_after_commit (
            Gtk.Window? parent,
            RepositorySession session,
            Oid? commit_oid
        ) {
            string note = (commit_oid != null)
                ? "Commit %s was saved locally.".printf (commit_oid.short_hex ())
                : "Commit was saved locally.";
            run_push_default.begin (parent, session, note);
        }

        public static async bool confirm_unpushed_submodules (
            Gtk.Window? win,
            RepositorySession session
        ) {
            var warnings = yield RemoteCommands.check_unpushed_submodule_pointers (session);
            if (warnings.size == 0 || win == null) {
                return true;
            }
            string list = string.joinv ("\n• ", warnings.to_array ());
            return yield Confirm.ask (
                win,
                _("Unpushed Submodule Commits"),
                _("The parent repository records submodule commit(s) that are not on any remote branch:\n\n• %s\n\nPushing the parent now may break checkouts for others. Push anyway?").printf (list),
                _("Push Anyway"),
                _("Cancel")
            );
        }

        private static async void run_push_default (
            Gtk.Window? win,
            RepositorySession session,
            string? post_commit_note
        ) {
            var plan = RemoteCommands.plan_push (session);
            switch (plan.kind) {
                case PushPlanKind.DETACHED_HEAD:
                    if (win != null) {
                        string msg = post_commit_note != null
                            ? "%s\n\n%s".printf (post_commit_note, plan.message ?? _("Create a branch first."))
                            : (plan.message ?? _("Create a branch first."));
                        yield Confirm.inform (win, _("Cannot Push"), msg);
                    }
                    return;
                case PushPlanKind.NOTHING_TO_PUSH:
                    if (win != null) {
                        string msg = post_commit_note != null
                            ? "%s\n\n%s".printf (post_commit_note, plan.message ?? "Nothing to push.")
                            : (plan.message ?? "Nothing to push.");
                        yield Confirm.inform (win, _("Push"), msg);
                    }
                    return;
                case PushPlanKind.NEEDS_CHOICE:
                    if (win != null) {
                        var dlg = View.open_from (win, "push_dialog", true);
                        var pv = (dlg != null) ? (View.for_window (dlg) as PushDialogView) : null;
                        if (pv != null && pv.view_model != null && post_commit_note != null) {
                            pv.view_model.post_commit_note = post_commit_note;
                        }
                    }
                    return;
                case PushPlanKind.READY:
                    bool push_ok = yield confirm_unpushed_submodules (win, session);
                    if (!push_ok) {
                        return;
                    }
                    yield RemoteCommands.execute_push (
                        session, plan, PushTagMode.FOLLOW_TAGS, null, post_commit_note
                    );
                    return;
            }
        }

        private static string? pick_remote_for_tag (RepositorySession session) {
            var plan = RemoteCommands.plan_push (session);
            if (plan.remote != null && plan.remote != "") {
                return plan.remote;
            }
            var remotes = RemoteCommands.configured_remotes (session);
            if (remotes.size > 0) {
                return remotes.get (0);
            }
            return null;
        }

        private static async void run_push_tag (
            Gtk.Window? win,
            RepositorySession session,
            string tag_name
        ) {
            string? remote = pick_remote_for_tag (session);
            if (remote == null) {
                if (win != null) {
                    yield Confirm.inform (win, _("Push Tag"), _("No remotes configured."));
                }
                return;
            }
            yield RemoteCommands.push_tag (session, remote, tag_name);
        }

        private static async void run_delete_remote_tag (
            Gtk.Window win,
            RepositorySession session,
            string tag_name
        ) {
            string? remote = pick_remote_for_tag (session);
            if (remote == null) {
                yield Confirm.inform (win, _("Delete Remote Tag"), _("No remotes configured."));
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Delete Remote Tag '%s'?").printf (tag_name),
                _("Delete tag '%s' on remote '%s'?\n\nThis leaves the local tag intact.").printf (tag_name, remote),
                _("Delete"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            if (session.operations != null) {
                yield session.operations.push_delete (remote, "refs/tags/" + tag_name);
            }
        }

        private static async void run_delete_remote_branch (
            Gtk.Window win,
            RepositorySession session,
            string remote_in,
            string branch_in
        ) {
            string remote = remote_in;
            string branch = branch_in;
            var configured = RemoteCommands.configured_remotes (session);
            if (!(remote in configured) && remote != "" && branch != "") {
                RemoteCommands.split_remote_branch (session, "%s/%s".printf (remote, branch), out remote, out branch);
            }
            if (remote == "" || branch == "") {
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Delete Remote Branch '%s/%s'?").printf (remote, branch),
                _("Delete branch '%s' on remote '%s'?\n\nCommits only on that remote branch may become unreachable.").printf (
                    branch, remote
                ),
                _("Delete"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            if (session.operations != null) {
                yield session.operations.push_delete (remote, "refs/heads/" + branch);
            }
        }

        public static async void execute_error_action (
            Gtk.Window? parent,
            RepositorySession session,
            SettingsService? settings,
            RemoteErrorActionKind kind,
            OpOutcome outcome
        ) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            switch (kind) {
                case RemoteErrorActionKind.TRY_AGAIN:
                case RemoteErrorActionKind.RETRY:
                    if (ops.can_retry_remote_op) {
                        yield ops.retry_last_remote_op ();
                    }
                    break;
                case RemoteErrorActionKind.FETCH:
                    var freq = new FetchRequest () {
                        remote = outcome.remote_name,
                        prune = true
                    };
                    yield ops.fetch (freq);
                    break;
                case RemoteErrorActionKind.PULL_AND_PUSH:
                    yield run_sync (parent, session, settings);
                    break;
                case RemoteErrorActionKind.FORCE_PUSH:
                    yield run_force_push_from_error (parent, session, outcome);
                    break;
                case RemoteErrorActionKind.EDIT_REMOTE:
                    if (parent != null) {
                        var dlg = View.open_from (parent, "repo_settings", true);
                        var rsv = (dlg != null) ? (View.for_window (dlg) as RepoSettingsView) : null;
                        if (rsv != null) {
                            rsv.select_tab ("remotes");
                        }
                    }
                    break;
                case RemoteErrorActionKind.PUSH_SET_UPSTREAM:
                    yield run_push_default (parent, session, outcome.context_note);
                    break;
                default:
                    break;
            }
        }

        private static async void run_force_push_from_error (
            Gtk.Window? parent,
            RepositorySession session,
            OpOutcome outcome
        ) {
            if (parent == null) {
                return;
            }
            var plan = RemoteCommands.plan_push (session, outcome.remote_name, outcome.branch_name);
            if (plan.kind == PushPlanKind.NEEDS_CHOICE) {
                View.open_from (parent, "push_dialog", true);
                return;
            }
            if (plan.kind != PushPlanKind.READY || plan.remote == null || plan.remote_branch == null) {
                return;
            }
            var dropped = yield RemoteCommands.commits_dropped_by_force_push (
                session, plan.remote, plan.remote_branch
            );
            bool ok = yield Confirm.ask (
                parent,
                _("Force Push With Lease?"),
                dropped.format_confirmation (plan.remote, plan.remote_branch),
                _("Force Push"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            string lease_oid = dropped.lease_oid ?? "";
            yield RemoteCommands.execute_push (
                session,
                plan,
                PushTagMode.FOLLOW_TAGS,
                lease_oid,
                outcome.context_note
            );
        }
    }
}
