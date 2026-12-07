using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs history, reset, revert, abort, undo-last-commit, recyclable-commits, and
     * commit-message copy actions on main and scoped-log windows.
     */
    public class HistoryActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            GLib.SimpleActionGroup repo_group,
            GLib.SimpleActionGroup? view_group,
            RepositorySession session,
            SettingsService? settings,
            RepositoryStatusViewModel? status_vm,
            GraphPanelViewModel? graph = null,
            Gtk.Stack? mode_stack = null,
            CommitBoxViewModel? commit_box = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var sess_ref = new WeakObjectRef (session);
            var set_ref = (settings != null) ? new WeakObjectRef (settings) : null;
            var st_ref = (status_vm != null) ? new WeakObjectRef (status_vm) : null;
            var g_ref = (graph != null) ? new WeakObjectRef (graph) : null;
            var cb_ref = (commit_box != null) ? new WeakObjectRef (commit_box) : null;
            var ops = session.operations;

            if (repo_group.lookup_action ("commit") == null) {
                var act = new GLib.SimpleAction ("commit", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "commit_dialog", true);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("reset_commit") == null) {
                var act = new GLib.SimpleAction ("reset_commit", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    ResetMode mode = ResetMode.MIXED;
                    Oid? target = null;
                    if (w != null && s != null && parse_reset_target (param, out mode, out target)) {
                        run_reset.begin (w, s, g, rvm, target, mode);
                    }
                });
                repo_group.add_action (act);
                if (status_vm != null) {
                    ActionState.bind_enabled (act, status_vm, "can-reset", ops);
                } else {
                    ActionState.bind_not_busy (act, ops);
                }
            }

            if (repo_group.lookup_action ("revert_commit") == null) {
                var act = new GLib.SimpleAction ("revert_commit", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s == null || s.operations == null || param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ());
                    if (oid != null) {
                        s.operations.revert.begin (oid);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("revert") == null) {
                var act = new GLib.SimpleAction ("revert", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (s != null && g != null && g.selected_commit != null) {
                        HistoryCommands.revert_commit.begin (s, g.selected_commit.oid);
                    }
                });
                repo_group.add_action (act);
                if (graph != null) {
                    ActionState.bind_enabled (act, graph, "can-revert-selection", ops);
                } else {
                    act.set_enabled (false);
                }
            }

            if (repo_group.lookup_action ("undo_commit") == null) {
                var act = new GLib.SimpleAction ("undo_commit", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var st = (set_ref != null) ? (set_ref.get_obj () as SettingsService) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    var cb = (cb_ref != null) ? (cb_ref.get_obj () as CommitBoxViewModel) : null;
                    if (w != null && s != null && (rvm == null || rvm.can_undo_commit)) {
                        run_undo_commit.begin (w, s, st, cb);
                    }
                });
                repo_group.add_action (act);
                if (status_vm != null) {
                    ActionState.bind_enabled (act, status_vm, "can-undo-commit", ops);
                } else {
                    act.set_enabled (false);
                }
            }

            if (repo_group.lookup_action ("abort_operation") == null) {
                var act = new GLib.SimpleAction ("abort_operation", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    if (w != null && s != null && (rvm == null || rvm.in_abortable_state)) {
                        run_abort_operation.begin (w, s, rvm);
                    }
                });
                repo_group.add_action (act);
                if (status_vm != null) {
                    ActionState.bind_enabled (act, status_vm, "in-abortable-state", ops);
                } else {
                    act.set_enabled (false);
                }
            }

            if (repo_group.lookup_action ("copy_commit_message") == null) {
                var act = new GLib.SimpleAction ("copy_commit_message", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w == null || s == null || param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ());
                    if (oid != null) {
                        run_copy_message.begin (w, s, g, oid);
                    }
                });
                repo_group.add_action (act);
            }

            if (repo_group.lookup_action ("cherry_pick_commit") == null) {
                var act = new GLib.SimpleAction ("cherry_pick_commit", GLib.VariantType.STRING);
                act.set_enabled (false);   // Arrives in Stage 7
                repo_group.add_action (act);
            }

            if (repo_group.lookup_action ("repo_settings") == null) {
                var act = new GLib.SimpleAction ("repo_settings", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "repo_settings", true);
                    }
                });
                repo_group.add_action (act);
            }

            if (view_group != null && graph != null && view_group.lookup_action ("show_recyclable") == null) {
                var act = new GLib.SimpleAction.stateful (
                    "show_recyclable", null, new GLib.Variant.boolean (graph.show_recyclable)
                );
                var act_ref = new WeakObjectRef (act);
                act.activate.connect (() => {
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (g != null) {
                        g.show_recyclable = !g.show_recyclable;
                    }
                });
                graph.notify["show-recyclable"].connect (() => {
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var a = act_ref.get_obj () as GLib.SimpleAction;
                    if (g != null && a != null) {
                        a.set_state (new GLib.Variant.boolean (g.show_recyclable));
                    }
                });
                view_group.add_action (act);
            }
        }

        public static void bind_abort_button (Gtk.Button? btn, RepositoryStatusViewModel? status_vm) {
            if (btn == null || status_vm == null) {
                return;
            }
            status_vm.bind_property ("in-abortable-state", btn, "visible", GLib.BindingFlags.SYNC_CREATE);
            status_vm.bind_property ("abort-label", btn, "label", GLib.BindingFlags.SYNC_CREATE);
        }

        private static bool parse_reset_target (GLib.Variant? param, out ResetMode mode, out Oid? target) {
            mode = ResetMode.MIXED;
            target = null;
            return param != null && HistoryCommands.parse_reset_target (param.get_string (), out mode, out target);
        }

        private static async void run_reset (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel? graph,
            RepositoryStatusViewModel? status_vm,
            Oid target,
            ResetMode mode
        ) {
            if (session.operations == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            string? subj = null;
            if (graph != null) {
                int row = graph.row_of_oid (target.hex);
                if (row >= 0) {
                    var cm = graph.commit_at (row);
                    subj = cm != null ? cm.subject : null;
                }
            }
            var plan = yield HistoryCommands.plan_reset (session, target, mode, status_vm, subj);
            if (plan.blocked) {
                var w_blk = win_ref.get_window ();
                if (w_blk != null) {
                    yield Confirm.inform (w_blk, "Operation in Progress", plan.blocked_body ?? "");
                }
                return;
            }
            if (plan.needs_confirm) {
                var w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                bool ok = yield Confirm.ask (
                    w,
                    plan.confirm_title ?? "Hard Reset?",
                    plan.confirm_body ?? "",
                    "Hard Reset",
                    "Cancel"
                );
                if (!ok) {
                    return;
                }
            }
            yield HistoryCommands.execute_reset (session, target, mode, plan.summary_override);
        }

        private static async void run_undo_commit (
            Gtk.Window win,
            RepositorySession session,
            SettingsService? settings,
            CommitBoxViewModel? commit_box
        ) {
            if (session.operations == null || session.head == null || session.head.unborn || session.head.oid == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            if (commit_box != null) {
                commit_box.flush_draft ();
            }
            string existing_draft = (settings != null) ? settings.get_commit_draft (session.repo_key).chomp () : "";
            if (existing_draft == "" && commit_box != null && !commit_box.amend) {
                existing_draft = commit_box.message.chomp ();
            }
            var plan = yield HistoryCommands.prepare_undo_commit (session, existing_draft);
            if (!plan.allowed) {
                var w_err = win_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (w_err, plan.refuse_title ?? "Cannot Undo Commit", plan.refuse_body ?? "");
                }
                return;
            }
            yield HistoryCommands.execute_undo_commit (session, plan, settings);
        }

        private static async void run_abort_operation (
            Gtk.Window win,
            RepositorySession session,
            RepositoryStatusViewModel? status_vm
        ) {
            if (session.operations == null) {
                return;
            }
            var plan = HistoryCommands.plan_abort_operation (status_vm);
            bool ok = yield Confirm.ask (
                win,
                plan.confirm_title,
                plan.confirm_body,
                plan.confirm_label,
                "Cancel"
            );
            if (!ok) {
                return;
            }
            yield HistoryCommands.execute_abort_operation (session);
        }

        private static async void run_copy_message (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel? graph,
            Oid oid
        ) {
            var win_ref = new WeakWindowRef (win);
            string? fallback = null;
            if (graph != null) {
                int row = graph.row_of_oid (oid.hex);
                if (row >= 0) {
                    var cm = graph.commit_at (row);
                    fallback = cm != null ? cm.subject : null;
                }
            }
            string? text = yield HistoryCommands.load_commit_message (session, oid, fallback);
            var w = win_ref.get_window ();
            if (w != null && text != null && text != "") {
                w.get_clipboard ().set_text (text);
            }
        }
    }
}
