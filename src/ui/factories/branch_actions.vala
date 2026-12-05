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
            var details = ErrorMapper.parse_would_overwrite_details (error_text);
            bool include_untracked = details.untracked.size > 0;
            string list = format_bullet_paths (details.all);
            string untracked_note = include_untracked
                ? "Untracked files %s will be stashed too.\n\n".printf (format_inline_paths (details.untracked))
                : "";
            bool stash_ok = yield Confirm.ask (
                win,
                "Local Changes Would Be Overwritten",
                "Your local changes would be overwritten by switching:%s\n\n%sStash your changes and switch? (The stash remains saved for you to pop later.)".printf (
                    list, untracked_note
                ),
                "Stash and Switch",
                "Cancel"
            );
            if (!stash_ok) {
                return false;
            }
            const string STASH_MSG = "Before switching";
            Oid? stash_before = top_stash_oid (session);
            int stash_count_before = (session.stashes != null) ? session.stashes.size : 0;
            var st_out = yield ops.stash_push (STASH_MSG, include_untracked, false, true);
            if (!st_out.ok && !(st_out.error is GitError.NOTHING_TO_COMMIT)) {
                string full_st = st_out.error != null
                    ? (st_out.error.message ?? "Saving stash failed")
                    : "Saving stash failed";
                OperationFeedback.show_custom_error (
                    win,
                    ops,
                    st_out,
                    "Saving stash Failed",
                    ErrorMapper.summary_of (full_st),
                    full_st
                );
                return false;
            }
            Oid? stash_after = top_stash_oid (session);
            int stash_count_after = (session.stashes != null) ? session.stashes.size : 0;
            bool stash_saved = (stash_count_after > stash_count_before)
                || (stash_after != null && (stash_before == null || !Oid.equal (stash_before, stash_after)));

            OpOutcome retry_out = (target != null)
                ? yield ops.switch_to (target, false, true)
                : yield ops.create_branch (create_name ?? "", create_start ?? "HEAD", true, false, true);
            if (!retry_out.ok) {
                string full_err = retry_out.error != null
                    ? (retry_out.error.message ?? "Operation failed")
                    : "Operation failed";
                string summary = ErrorMapper.summary_of (full_err);
                string alert_title = stash_saved
                    ? "Switch Failed After Stash"
                    : (target != null ? "Switching branch Failed" : "Creating branch Failed");
                string alert_summary = stash_saved
                    ? "Your changes were stashed as '%s' (stash@{0}); the switch failed: %s".printf (STASH_MSG, summary)
                    : summary;
                OperationFeedback.show_custom_error (
                    win,
                    ops,
                    retry_out,
                    alert_title,
                    alert_summary,
                    full_err
                );
                return false;
            }
            return true;
        }

        private static Oid? top_stash_oid (RepositorySession session) {
            if (session.stashes == null || session.stashes.size == 0) {
                return null;
            }
            return session.stashes.get (0).oid;
        }

        private static string format_bullet_paths (Gee.List<string> paths) {
            if (paths.size == 0) {
                return "";
            }
            var sb = new GLib.StringBuilder ("\n");
            int shown = 0;
            foreach (string p in paths) {
                if (shown >= 10) {
                    sb.append_printf ("\n… and %d more", paths.size - shown);
                    break;
                }
                sb.append_printf ("\n• %s", p);
                shown++;
            }
            return sb.str;
        }

        private static string format_inline_paths (Gee.List<string> paths) {
            var sb = new GLib.StringBuilder ();
            int shown = 0;
            foreach (string p in paths) {
                if (shown >= 5) {
                    sb.append_printf (", … (+%d more)", paths.size - shown);
                    break;
                }
                if (shown > 0) {
                    sb.append (", ");
                }
                sb.append (p);
                shown++;
            }
            return sb.str;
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
            var outcome = yield ops.switch_to (target, true);
            if (!outcome.ok && outcome.error is GitError.WOULD_OVERWRITE) {
                yield offer_stash_and_switch (win, session, outcome.error.message ?? "", target);
            }
        }

        private static async void run_switch_local (Gtk.Window win, RepositorySession session, string name) {
            if (session.head != null && !session.head.detached && session.head.branch == name) {
                return;
            }
            yield run_switch_target (win, session, new SwitchTarget.local (name));
        }

        private static async void run_switch_remote (
            Gtk.Window win,
            RepositorySession session,
            BranchesPanelViewModel branches,
            string remote_short_name
        ) {
            Ref? remote_ref = null;
            Ref? existing_local = null;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.REMOTE_BRANCH
                        && (rf.short_name == remote_short_name || rf.full_name == remote_short_name)) {
                        remote_ref = rf;
                    }
                }
            }
            string default_local = (remote_ref != null)
                ? BranchesPanelViewModel.default_local_name_for_remote (remote_ref)
                : remote_short_name;
            if (session.refs != null) {
                foreach (var rf in session.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == default_local) {
                        existing_local = rf;
                        break;
                    }
                }
            }
            string? local_override = null;
            if (branches.has_local_branch (default_local)) {
                bool tracks_this_remote = existing_local != null
                    && existing_local.upstream != null
                    && (existing_local.upstream.upstream_ref == ("refs/remotes/" + remote_short_name)
                        || (remote_ref != null && existing_local.upstream.upstream_ref == remote_ref.full_name));
                if (tracks_this_remote) {
                    int choice = yield Confirm.choose (
                        win,
                        "Branch '%s' Already Exists".printf (default_local),
                        "Local branch '%s' already tracks %s.".printf (default_local, remote_short_name),
                        { "Cancel", "Create With Another Name…", "Switch to '%s'".printf (default_local) },
                        2,
                        0
                    );
                    if (choice == 2) {
                        yield run_switch_local (win, session, default_local);
                        return;
                    }
                    if (choice != 1) {
                        return;
                    }
                }
                var ivm = InputDialogViewModel.for_local_branch_name (session, remote_short_name, default_local);
                bool ok = yield InputDialogView.ask (win, ivm);
                if (!ok) {
                    return;
                }
                local_override = ivm.value.strip ();
            }
            yield run_switch_target (win, session, new SwitchTarget.remote (remote_short_name, local_override));
        }

        private static async void run_checkout_detached (Gtk.Window win, RepositorySession session, Oid commit) {
            bool ok = yield Confirm.ask (
                win,
                "Check Out Detached HEAD?",
                "Checking out %s will leave you in detached HEAD state.\n\nNew commits made here will not belong to any branch until you create one.".printf (
                    commit.short_hex ()
                ),
                "Check Out",
                "Cancel"
            );
            if (!ok) {
                return;
            }
            yield run_switch_target (win, session, new SwitchTarget.detached (commit));
        }

        private static async void run_rename_branch (Gtk.Window win, RepositorySession session, string old_name) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            var ivm = InputDialogViewModel.for_rename_branch (session, old_name);
            bool ok = yield InputDialogView.ask (win, ivm);
            if (!ok) {
                return;
            }
            yield ops.rename_branch (old_name, ivm.value);
        }

        private static async void run_delete_branch (Gtk.Window win, RepositorySession session, string name) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            if (session.head != null && !session.head.detached && session.head.branch == name) {
                yield Confirm.inform (
                    win, "Cannot Delete Branch", "Branch '%s' is currently checked out.".printf (name)
                );
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                "Delete Branch '%s'?".printf (name),
                "Delete local branch '%s'?".printf (name),
                "Delete",
                "Cancel"
            );
            if (!ok) {
                return;
            }
            var outcome = yield ops.delete_branch (name, false, true);
            if (!outcome.ok && outcome.error is GitError.NOT_FULLY_MERGED) {
                bool force_ok = yield Confirm.ask (
                    win,
                    "Force Delete Unmerged Branch?",
                    "Branch '%s' is not fully merged.\n\nDeleting it may leave commits reachable only from the reflog. Force delete '%s'?".printf (
                        name, name
                    ),
                    "Force Delete",
                    "Cancel"
                );
                if (force_ok) {
                    yield ops.delete_branch (name, true);
                }
            }
        }
    }
}
