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
            var stack_ref = (mode_stack != null) ? new WeakObjectRef (mode_stack) : null;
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
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w != null && s != null && g != null) {
                        var commits = g.selected_commits_oldest_first ();
                        if (commits.size > 0) {
                            run_revert_flow.begin (w, s, commits);
                        }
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

            if (repo_group.lookup_action ("continue_operation") == null) {
                var act = new GLib.SimpleAction ("continue_operation", null);
                var act_ref = new WeakObjectRef (act);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null && s.operation.can_continue) {
                        HistoryCommands.execute_continue_operation.begin (s);
                    }
                });
                repo_group.add_action (act);
                sync_op_action (act_ref, sess_ref, ops, (s) => s.operation.can_continue);
            }

            if (repo_group.lookup_action ("skip_operation") == null) {
                var act = new GLib.SimpleAction ("skip_operation", null);
                var act_ref = new WeakObjectRef (act);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && s.operation.can_skip) {
                        run_skip_operation.begin (w, s);
                    }
                });
                repo_group.add_action (act);
                sync_op_action (act_ref, sess_ref, ops, (s) => s.operation.can_skip);
            }

            if (repo_group.lookup_action ("conflict_solver") == null) {
                var act = new GLib.SimpleAction ("conflict_solver", null);
                var act_ref = new WeakObjectRef (act);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        FileTarget? tgt = s.operation.conflicted_paths.size > 0
                            ? new FileTarget (s.operation.conflicted_paths.get (0))
                            : null;
                        ToolActions.open (w, "conflict_solver", tgt);
                    }
                });
                repo_group.add_action (act);
                sync_op_action (act_ref, sess_ref, ops, (s) => s.operation.conflict_count > 0);
            }

            if (repo_group.lookup_action ("resolve_conflict") == null) {
                var act = new GLib.SimpleAction ("resolve_conflict", new GLib.VariantType ("(ss)"));
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s == null || param == null) {
                        return;
                    }
                    string path;
                    string mode;
                    param.get ("(ss)", out path, out mode);
                    if (mode == "restore") {
                        if (w != null) {
                            run_restore_conflict.begin (w, s, path);
                        }
                        return;
                    }
                    if (w != null) {
                        run_resolve_conflict_confirmed.begin (w, s, path, mode);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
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
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w == null || s == null || param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ());
                    if (oid == null) {
                        return;
                    }
                    var list = new Gee.ArrayList<Commit> ();
                    if (g != null) {
                        int row = g.row_of_oid (oid.hex);
                        if (row >= 0 && g.commit_at (row) != null) {
                            list.add (g.commit_at (row));
                        }
                    }
                    if (list.size == 0) {
                        run_cherry_pick_by_oid.begin (w, s, oid);
                    } else {
                        run_cherry_pick_flow.begin (w, s, list);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("cherry_pick_selection") == null) {
                var act = new GLib.SimpleAction ("cherry_pick_selection", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w != null && s != null && g != null) {
                        var commits = g.selected_commits_oldest_first ();
                        if (commits.size > 0) {
                            run_cherry_pick_flow.begin (w, s, commits);
                        }
                    }
                });
                repo_group.add_action (act);
                if (graph != null) {
                    ActionState.bind_enabled (act, graph, "can-cherry-pick-selection", ops);
                } else {
                    act.set_enabled (false);
                }
            }

            if (repo_group.lookup_action ("merge") == null) {
                var act = new GLib.SimpleAction ("merge", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        var v = View.for_window (w);
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_MERGE)
                            : null;
                        View.open_from_context (w, "merge_rebase_cherrypick", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("rebase") == null) {
                var act = new GLib.SimpleAction ("rebase", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        var v = View.for_window (w);
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_REBASE)
                            : null;
                        View.open_from_context (w, "merge_rebase_cherrypick", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("cherry_pick") == null) {
                var act = new GLib.SimpleAction ("cherry_pick", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w != null) {
                        var v = View.for_window (w);
                        var commits = (g != null) ? g.selected_commits_oldest_first () : null;
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_CHERRYPICK, commits)
                            : null;
                        View.open_from_context (w, "merge_rebase_cherrypick", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("merge_branch") == null) {
                var act = new GLib.SimpleAction ("merge_branch", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_direct_merge_branch.begin (w, s, param.get_string ());
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("rebase_onto") == null) {
                var act = new GLib.SimpleAction ("rebase_onto", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null && param != null) {
                        run_direct_rebase_onto.begin (w, s, param.get_string ());
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("interactive_rebase") == null) {
                var act = new GLib.SimpleAction ("interactive_rebase", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        var v = View.for_window (w);
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_interactive_rebase (null)
                            : null;
                        View.open_from_context (w, "interactive_rebase", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("interactive_rebase_commit") == null) {
                var act = new GLib.SimpleAction ("interactive_rebase_commit", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        var v = View.for_window (w);
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_interactive_rebase (param.get_string ())
                            : null;
                        View.open_from_context (w, "interactive_rebase", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }

            if (repo_group.lookup_action ("interactive_rebase_branch") == null) {
                var act = new GLib.SimpleAction ("interactive_rebase_branch", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        var v = View.for_window (w);
                        ViewContext? ctx = (v != null && v.context != null)
                            ? v.context.for_interactive_rebase (param.get_string ())
                            : null;
                        View.open_from_context (w, "interactive_rebase", true, true, ctx);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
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

            if (repo_group.lookup_action ("git_flow") == null) {
                var act = new GLib.SimpleAction ("git_flow", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "git_flow", true);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_feature") == null) {
                var act = new GLib.SimpleAction ("gf_feature", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_gf_start.begin (w, s, GitFlowKind.FEATURE);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_release") == null) {
                var act = new GLib.SimpleAction ("gf_release", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_gf_start.begin (w, s, GitFlowKind.RELEASE);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_hotfix") == null) {
                var act = new GLib.SimpleAction ("gf_hotfix", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_gf_start.begin (w, s, GitFlowKind.HOTFIX);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_finish") == null) {
                var act = new GLib.SimpleAction ("gf_finish", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_gf_finish.begin (w, s);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_resume_finish") == null) {
                var act = new GLib.SimpleAction ("gf_resume_finish", null);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (w != null && s != null) {
                        run_gf_resume_finish.begin (w, s);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("gf_cancel_finish") == null) {
                var act = new GLib.SimpleAction ("gf_cancel_finish", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        GitFlowCommands.cancel_finish.begin (s);
                    }
                });
                repo_group.add_action (act);
            }
            if (repo_group.lookup_action ("restore_nogit_autostash") == null) {
                var act = new GLib.SimpleAction ("restore_nogit_autostash", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        HistoryCommands.execute_restore_autostash.begin (s);
                    }
                });
                repo_group.add_action (act);
                ActionState.bind_not_busy (act, ops);
            }
            if (repo_group.lookup_action ("dismiss_nogit_autostash") == null) {
                var act = new GLib.SimpleAction ("dismiss_nogit_autostash", null);
                act.activate.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    if (s != null) {
                        HistoryCommands.execute_dismiss_autostash.begin (s);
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

            if (repo_group.lookup_action ("show_reflog") == null) {
                var act = new GLib.SimpleAction ("show_reflog", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        string rname = param.get_string ().strip ();
                        if (rname == "") rname = "HEAD";
                        ToolActions.open (w, "reflog", new FileTarget (rname, null, null, false, false, 0, 0, rname));
                    }
                });
                repo_group.add_action (act);
            }

            if (repo_group.lookup_action ("show_commit") == null) {
                var act = new GLib.SimpleAction ("show_commit", GLib.VariantType.STRING);
                act.activate.connect ((param) => {
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var stk = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
                    var w = win_ref.get_window ();
                    if (param == null) {
                        return;
                    }
                    Oid? oid = Oid.parse (param.get_string ().strip ());
                    if (oid == null) {
                        return;
                    }
                    if (stk != null) {
                        stk.set_visible_child_name ("history");
                    }
                    if (g != null) {
                        if (!g.select_oid (oid)) {
                            go_to_commit_flow.begin (w, g, oid, true);
                        }
                    }
                });
                repo_group.add_action (act);
            }

            if (repo_group.lookup_action ("goto_commit") == null) {
                var act = new GLib.SimpleAction ("goto_commit", null);
                act.activate.connect (() => {
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var w = win_ref.get_window ();
                    if (g != null && w != null) {
                        prompt_goto_commit.begin (w, g, stack_ref);
                    }
                });
                repo_group.add_action (act);
            }
        }

        private static async void prompt_goto_commit (
            Gtk.Window w,
            GraphPanelViewModel g,
            WeakObjectRef? stack_ref
        ) {
            var vm = new InputDialogViewModel (
                _("Go to Commit"),
                _("Commit ID (full SHA):"),
                "",
                _("Go")
            );
            if (!(yield InputDialogView.ask (w, vm))) {
                return;
            }
            string input = vm.value.strip ();
            if (input == "") {
                return;
            }
            Oid? oid = Oid.parse (input);
            if (oid == null) {
                yield Confirm.inform (w, _("Go to Commit"), _("Enter a valid full commit ID."));
                return;
            }
            var stk = (stack_ref != null) ? (stack_ref.get_obj () as Gtk.Stack) : null;
            if (stk != null) {
                stk.set_visible_child_name ("history");
            }
            yield go_to_commit_flow (w, g, oid, false);
        }

        private static async void go_to_commit_flow (
            Gtk.Window? w,
            GraphPanelViewModel g,
            Oid oid,
            bool fallback_recyclable
        ) {
            var outcome = yield g.go_to_commit_async (oid);
            if (outcome == GoToCommitOutcome.NOT_IN_HISTORY) {
                if (fallback_recyclable && !g.show_recyclable) {
                    g.show_recyclable = true;
                } else if (w != null) {
                    yield Confirm.inform (
                        w,
                        _("Commit not found"),
                        /* TRANSLATORS: %s is a truncated commit SHA. */
                        _("Commit %s is not in this history.").printf (oid.short_hex (8))
                    );
                }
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
                    yield Confirm.inform (w_blk, _("Operation in Progress"), plan.blocked_body ?? "");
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
                    plan.confirm_title ?? _("Hard Reset?"),
                    plan.confirm_body ?? "",
                    _("Hard Reset"),
                    _("Cancel")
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
                    yield Confirm.inform (w_err, plan.refuse_title ?? _("Cannot Undo Commit"), plan.refuse_body ?? "");
                }
                return;
            }
            yield HistoryCommands.execute_undo_commit (session, plan, settings);
        }

        private delegate bool SessionPredicate (RepositorySession s);

        private static void sync_op_action (
            WeakObjectRef act_ref,
            WeakObjectRef sess_ref,
            RepositoryOperations? ops,
            owned SessionPredicate pred
        ) {
            var box = new PredBox ((owned) pred);
            var s_init = sess_ref.get_obj () as RepositorySession;
            var a_init = act_ref.get_obj () as GLib.SimpleAction;
            if (a_init != null && s_init != null) {
                bool busy_now = (ops != null && ops.busy);
                a_init.set_enabled (!busy_now && box.pred (s_init));
                s_init.operation_changed.connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    var a = act_ref.get_obj () as GLib.SimpleAction;
                    if (s != null && a != null) {
                        bool b = (s.operations != null && s.operations.busy);
                        a.set_enabled (!b && box.pred (s));
                    }
                });
            }
            if (ops != null) {
                ops.notify["busy"].connect (() => {
                    var s = sess_ref.get_obj () as RepositorySession;
                    var a = act_ref.get_obj () as GLib.SimpleAction;
                    if (s != null && a != null) {
                        bool b = (s.operations != null && s.operations.busy);
                        a.set_enabled (!b && box.pred (s));
                    }
                });
            }
        }

        private class PredBox : GLib.Object {
            public SessionPredicate pred;
            public PredBox (owned SessionPredicate p) { pred = (owned) p; }
        }

        private static async void run_abort_operation (
            Gtk.Window win,
            RepositorySession session,
            RepositoryStatusViewModel? status_vm
        ) {
            if (session.operations == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            var plan = yield HistoryCommands.plan_abort_operation_for_session (session, status_vm);
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            bool ok = yield Confirm.ask (
                w,
                plan.confirm_title,
                plan.confirm_body,
                plan.confirm_label,
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            var paused_gf = GitFlowCommands.read_paused_finish (session);
            yield HistoryCommands.execute_abort_operation (session);
            var w2 = win_ref.get_window ();
            if (paused_gf != null && w2 != null) {
                bool cancel_gf = yield Confirm.ask (
                    w2,
                    _("Cancel Git-Flow Finish?"),
                    _("The merge has been aborted. Also cancel the paused git-flow finish for '%s'?").printf (paused_gf.branch),
                    _("Cancel Git-Flow Finish"),
                    _("Keep Paused State")
                );
                if (cancel_gf) {
                    yield GitFlowCommands.cancel_finish (session);
                }
            }
        }

        private static async void run_gf_start (
            Gtk.Window win,
            RepositorySession session,
            GitFlowKind kind
        ) {
            var win_ref = new WeakWindowRef (win);
            var cfg = GitFlowConfig.load (session);
            if (!cfg.is_initialized) {
                View.open_from (win, "git_flow", true);
                return;
            }
            string kind_word = (kind == GitFlowKind.FEATURE)
                ? "Feature"
                : (kind == GitFlowKind.RELEASE ? "Release" : "Hotfix");
            string base_br = (kind == GitFlowKind.HOTFIX) ? cfg.master_branch : cfg.develop_branch;
            string prefix = cfg.prefix_for (kind);

            var vm = new InputDialogViewModel (
                "Start %s".printf (kind_word),
                "%s Name:".printf (kind_word),
                "",
                "Create %s".printf (kind_word),
                (raw) => GitFlowCommands.validate_start_name (session, cfg, kind, raw)
            ) {
                banner_subtitle = _("Creates '%s<name>' from '%s' and checks it out.").printf (prefix, base_br),
                entry_placeholder = kind == GitFlowKind.FEATURE ? "new-login" : "1.2.0"
            };
            bool ok = yield InputDialogView.ask (win, vm);
            var w = win_ref.get_window ();
            if (!ok || w == null) {
                vm.dispose_vm ();
                return;
            }
            string short_name = vm.value.strip ();
            vm.dispose_vm ();
            yield GitFlowCommands.start_branch (session, cfg, kind, short_name);
        }

        private static async void run_gf_finish (Gtk.Window win, RepositorySession session) {
            var win_ref = new WeakWindowRef (win);
            var cfg = GitFlowConfig.load (session);
            if (!cfg.is_initialized) {
                View.open_from (win, "git_flow", true);
                return;
            }
            string? cur = (session.head != null && !session.head.detached) ? session.head.branch : null;
            if (cur == null || cur == "") {
                yield Confirm.inform (win, _("Cannot Finish Branch"), _("No local branch is checked out."));
                return;
            }
            string short_name;
            GitFlowKind kind = GitFlowCommands.classify_branch (cfg, cur, out short_name);
            if (kind == GitFlowKind.NONE) {
                yield Confirm.inform (
                    win,
                    _("Not a Git-Flow Branch"),
                    _("Current branch '%s' does not match any Git-Flow prefix (%s, %s, %s).").printf (
                        cur, cfg.prefix_feature, cfg.prefix_release, cfg.prefix_hotfix
                    )
                );
                return;
            }

            string steps_desc = (kind == GitFlowKind.FEATURE)
                ? "1. Merge '%s' into '%s' (--no-ff)\n2. Delete branch '%s' (unless Keep is checked)".printf (
                    cur, cfg.develop_branch, cur
                )
                : "1. Merge '%s' into '%s'\n2. Tag '%s%s'\n3. Back-merge into '%s'\n4. Delete branch '%s'".printf (
                    cur, cfg.master_branch, cfg.prefix_versiontag, short_name, cfg.develop_branch, cur
                );
            string kind_word = kind == GitFlowKind.FEATURE
                ? "Feature"
                : (kind == GitFlowKind.RELEASE ? "Release" : "Hotfix");
            var vm = new InputDialogViewModel (
                "Finish %s — %s".printf (kind_word, short_name),
                "Branch:",
                cur,
                "Finish %s".printf (kind_word)
            ) {
                banner_subtitle = steps_desc,
                show_entry = false,
                show_message = (kind != GitFlowKind.FEATURE),
                message_label = _("Tag Message:"),
                message = "%s %s%s".printf (kind_word, cfg.prefix_versiontag, short_name),
                show_check1 = true,
                check1_label = _("Keep branch after finish"),
                show_check2 = true,
                check2_label = _("Push changes afterwards")
            };
            bool ok = yield InputDialogView.ask (win, vm);
            var w = win_ref.get_window ();
            if (!ok || w == null) {
                vm.dispose_vm ();
                return;
            }
            var state = GitFlowCommands.build_finish_state (
                cfg, kind, cur, short_name, vm.message, vm.check1_active, vm.check2_active
            );
            vm.dispose_vm ();
            var res = yield GitFlowCommands.finish_branch (session, state);
            var w2 = win_ref.get_window ();
            if (res.status == GitFlowFinishStatus.FAILED && w2 != null) {
                yield Confirm.inform (w2, _("Git-Flow Finish Failed"), res.message);
            }
        }

        private static async void run_gf_resume_finish (Gtk.Window win, RepositorySession session) {
            var win_ref = new WeakWindowRef (win);
            var res = yield GitFlowCommands.resume_finish (session);
            var w = win_ref.get_window ();
            if (res.status == GitFlowFinishStatus.FAILED && w != null) {
                yield Confirm.inform (w, _("Git-Flow Finish Failed"), res.message);
            }
        }

        private static async void run_skip_operation (Gtk.Window win, RepositorySession session) {
            if (session.operations == null) {
                return;
            }
            var plan = HistoryCommands.plan_skip_operation (session.operation);
            bool ok = yield Confirm.ask (
                win,
                plan.confirm_title,
                plan.confirm_body,
                plan.confirm_label,
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            yield HistoryCommands.execute_skip_operation (session);
        }

        private static async void run_restore_conflict (Gtk.Window win, RepositorySession session, string path) {
            if (session.operations == null) {
                return;
            }
            bool ok = yield Confirm.ask (
                win,
                _("Restart Merge of %s?").printf (GLib.Path.get_basename (path)),
                _("Discard any manual edits in '%s' and recreate conflict markers from the conflicted index stages?").printf (path),
                _("Restart Merge"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            yield HistoryCommands.execute_restore_conflict (session, path);
        }

        private static async void run_resolve_conflict_confirmed (
            Gtk.Window win,
            RepositorySession session,
            string path,
            string mode
        ) {
            if (session.operations == null) {
                return;
            }
            string base_name = GLib.Path.get_basename (path);
            ConflictResolution? res = null;
            string title = "";
            string body = "";
            string confirm_lbl = "";
            switch (mode) {
                case "use_current":
                    res = ConflictResolution.use_current ();
                    title = _("Use Current Version of %s?").printf (base_name);
                    body = "Overwrite '%s' with the Current version and stage it as resolved? Any manual edits will be discarded.".printf (path);
                    confirm_lbl = "Use Current";
                    break;
                case "use_incoming":
                    res = ConflictResolution.use_incoming ();
                    title = _("Use Incoming Version of %s?").printf (base_name);
                    body = "Overwrite '%s' with the Incoming version and stage it as resolved? Any manual edits will be discarded.".printf (path);
                    confirm_lbl = "Use Incoming";
                    break;
                case "delete":
                    res = ConflictResolution.delete_file ();
                    title = _("Delete Conflicted File %s?").printf (base_name);
                    body = "Remove '%s' from the working tree and index as the conflict resolution?".printf (path);
                    confirm_lbl = "Delete File";
                    break;
                default:
                    return;
            }
            bool ok = yield Confirm.ask (win, title, body, confirm_lbl, _("Cancel"));
            if (!ok) {
                return;
            }
            yield HistoryCommands.execute_resolve_conflict (session, path, res);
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

        private static async void run_cherry_pick_by_oid (Gtk.Window win, RepositorySession session, Oid oid) {
            var win_ref = new WeakWindowRef (win);
            var cm = yield HistoryCommands.load_commit_by_oid (session, oid);
            var w = win_ref.get_window ();
            if (w != null && cm != null) {
                var list = new Gee.ArrayList<Commit> ();
                list.add (cm);
                yield run_cherry_pick_flow (w, session, list);
            }
        }

        private static async void run_direct_merge_branch (Gtk.Window win, RepositorySession session, string source) {
            var win_ref = new WeakWindowRef (win);
            var plan = HistoryCommands.plan_merge (session, source);
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Merge"), plan.refuse_body ?? "");
                return;
            }
            bool ok = yield Confirm.ask (
                w,
                _("Merge Branch?"),
                _("Merge '%s' into '%s'?").printf (plan.source, plan.target_branch),
                _("Merge"),
                _("Cancel")
            );
            w = win_ref.get_window ();
            if (!ok || w == null) {
                return;
            }
            var req = new MergeRequest () {
                target = plan.source,
                mode = plan.default_mode,
                autostash = plan.autostash_configured
            };
            yield run_merge_flow (w, session, req);
        }

        private static async void run_direct_rebase_onto (Gtk.Window win, RepositorySession session, string source) {
            var win_ref = new WeakWindowRef (win);
            var plan = HistoryCommands.plan_rebase (session, source);
            var w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Rebase"), plan.refuse_body ?? "");
                return;
            }
            bool ok = yield Confirm.ask (
                w,
                _("Rebase Branch?"),
                _("Rebase '%s' onto '%s'?").printf (plan.current_branch, plan.source),
                _("Rebase"),
                _("Cancel")
            );
            w = win_ref.get_window ();
            if (!ok || w == null) {
                return;
            }
            var req = new RebaseRequest () {
                upstream = plan.source,
                autostash = plan.autostash_configured
            };
            yield run_rebase_flow (w, session, req);
        }

        public static async bool run_merge_flow (
            Gtk.Window win,
            RepositorySession session,
            MergeRequest req,
            Gtk.Window? commit_owner = null
        ) {
            var win_ref = new WeakWindowRef (win);
            var owner_ref = new WeakWindowRef (commit_owner ?? win);
            var plan = HistoryCommands.plan_merge (session, req.target);
            var w = win_ref.get_window ();
            if (w == null) {
                return false;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Merge"), plan.refuse_body ?? "");
                return false;
            }
            if (plan.dirty_count > 0 && !req.autostash) {
                bool stash_ok = yield Confirm.ask (
                    w,
                    _("Uncommitted Changes Present"),
                    _("You have %d uncommitted %s. Temporarily stash them before merging and restore afterwards?").printf (
                        plan.dirty_count, plan.dirty_count == 1 ? "change" : "changes"
                    ),
                    _("Stash and Merge"),
                    _("Cancel")
                );
                if (!stash_ok) {
                    return false;
                }
                req.autostash = true;
            }
            var outcome = yield HistoryCommands.execute_merge (session, req);
            var owner = owner_ref.get_window ();
            if (outcome != null && outcome.ok && req.mode == MergeMode.SQUASH && owner != null) {
                if (outcome.sequence_result == null || outcome.sequence_result.status == SequenceStatus.OK) {
                    View.open_from (owner, "commit_dialog", true);
                }
            }
            return outcome != null && outcome.ok;
        }

        public static async bool run_rebase_flow (
            Gtk.Window win,
            RepositorySession session,
            RebaseRequest req
        ) {
            var win_ref = new WeakWindowRef (win);
            var plan = HistoryCommands.plan_rebase (session, req.upstream);
            var w = win_ref.get_window ();
            if (w == null) {
                return false;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Rebase"), plan.refuse_body ?? "");
                return false;
            }
            if (plan.dirty_count > 0 && !req.autostash) {
                if (req.interactive_dir != null && req.interactive_dir != "") {
                    yield Confirm.inform (
                        w,
                        _("Working Tree Has Uncommitted Changes"),
                        _("Commit or stash your %d uncommitted %s before starting an interactive rebase.").printf (
                            plan.dirty_count, plan.dirty_count == 1 ? "change" : "changes"
                        )
                    );
                    return false;
                }
                bool stash_ok = yield Confirm.ask (
                    w,
                    _("Uncommitted Changes Present"),
                    _("You have %d uncommitted %s. Temporarily stash them before rebasing and restore afterwards?").printf (
                        plan.dirty_count, plan.dirty_count == 1 ? "change" : "changes"
                    ),
                    _("Stash and Rebase"),
                    _("Cancel")
                );
                if (!stash_ok) {
                    return false;
                }
                req.autostash = true;
            }
            var outcome = yield HistoryCommands.execute_rebase (session, req);
            return outcome != null && outcome.ok;
        }

        public static async bool run_cherry_pick_flow (
            Gtk.Window win,
            RepositorySession session,
            Gee.List<Commit> commits
        ) {
            var win_ref = new WeakWindowRef (win);
            var plan = yield HistoryCommands.plan_cherry_pick (session, commits);
            var w = win_ref.get_window ();
            if (w == null) {
                return false;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Cherry-Pick"), plan.refuse_body ?? "");
                return false;
            }
            int mainline = 0;
            if (plan.needs_mainline) {
                var buttons = new Gee.ArrayList<string> ();
                buttons.add ("Cancel");
                int max_p = int.min (plan.parent_subjects.size, 2);
                for (int i = 0; i < max_p; i++) {
                    buttons.add ("Parent %d".printf (i + 1));
                }
                var body = new GLib.StringBuilder ("Pick changes relative to which parent?\n");
                foreach (string ps in plan.parent_subjects) {
                    body.append_c ('\n');
                    body.append (ps);
                }
                int choice = yield Confirm.choose (
                    w,
                    _("Cherry-Pick Merge Commit"),
                    body.str,
                    buttons.to_array (),
                    1,
                    0
                );
                if (choice <= 0) {
                    return false;
                }
                mainline = choice;
                w = win_ref.get_window ();
                if (w == null) {
                    return false;
                }
            }
            bool do_autostash = false;
            if (plan.dirty_count > 0) {
                bool stash_ok = yield Confirm.ask (
                    w,
                    _("Uncommitted Changes Present"),
                    _("You have %d uncommitted %s. Temporarily stash them before cherry-picking and restore when finished?").printf (
                        plan.dirty_count, plan.dirty_count == 1 ? "change" : "changes"
                    ),
                    _("Stash and Cherry-Pick"),
                    _("Cancel")
                );
                if (!stash_ok) {
                    return false;
                }
                do_autostash = true;
            }
            var req = new CherryPickRequest () {
                mainline_parent = mainline,
                autostash = do_autostash
            };
            req.commits.add_all (plan.commits);
            var outcome = yield HistoryCommands.execute_cherry_pick (session, req);
            return outcome != null && outcome.ok;
        }

        public static async bool run_revert_flow (
            Gtk.Window win,
            RepositorySession session,
            Gee.List<Commit> commits
        ) {
            var win_ref = new WeakWindowRef (win);
            var plan = HistoryCommands.plan_revert (session, commits);
            var w = win_ref.get_window ();
            if (w == null) {
                return false;
            }
            if (!plan.allowed) {
                yield Confirm.inform (w, plan.refuse_title ?? _("Cannot Revert"), plan.refuse_body ?? "");
                return false;
            }
            bool do_autostash = false;
            if (plan.dirty_count > 0) {
                bool stash_ok = yield Confirm.ask (
                    w,
                    _("Uncommitted Changes Present"),
                    _("You have %d uncommitted %s. Temporarily stash them before reverting and restore when finished?").printf (
                        plan.dirty_count, plan.dirty_count == 1 ? "change" : "changes"
                    ),
                    _("Stash and Revert"),
                    _("Cancel")
                );
                if (!stash_ok) {
                    return false;
                }
                do_autostash = true;
            }
            var req = new RevertRequest () { autostash = do_autostash };
            req.commits.add_all (plan.commits);
            var outcome = yield HistoryCommands.execute_revert_many (session, req);
            return outcome != null && outcome.ok;
        }
    }
}
