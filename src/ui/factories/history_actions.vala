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
            ActionContext act_ctx,
            GLib.SimpleActionGroup repo_group,
            GLib.SimpleActionGroup? view_group = null
        ) {
            var status_vm = act_ctx.status_vm;
            var graph = act_ctx.graph;
            var win_ref = new WeakWindowRef (act_ctx.window);
            var sess_ref = new WeakObjectRef (act_ctx.session);
            var set_ref = (act_ctx.settings != null) ? new WeakObjectRef (act_ctx.settings) : null;
            var st_ref = (status_vm != null) ? new WeakObjectRef (status_vm) : null;
            var g_ref = (graph != null) ? new WeakObjectRef (graph) : null;
            var stack_ref = (act_ctx.mode_stack != null) ? new WeakObjectRef (act_ctx.mode_stack) : null;
            var cb_ref = (act_ctx.commit_box != null) ? new WeakObjectRef (act_ctx.commit_box) : null;
            var ops = act_ctx.session.operations;

            ActionRegistry.add (repo_group, "commit", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "commit_dialog", true);
                }
            }, ops);

            if (status_vm != null) {
                ActionRegistry.add_bound (repo_group, "reset_commit", GLib.VariantType.STRING, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    ResetMode mode = ResetMode.MIXED;
                    Oid? target = null;
                    if (w != null && s != null && parse_reset_target (param, out mode, out target)) {
                        run_reset.begin (w, s, g, rvm, target, mode);
                    }
                }, status_vm, "can-reset", ops);
            } else {
                ActionRegistry.add (repo_group, "reset_commit", GLib.VariantType.STRING, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    ResetMode mode = ResetMode.MIXED;
                    Oid? target = null;
                    if (w != null && s != null && parse_reset_target (param, out mode, out target)) {
                        run_reset.begin (w, s, g, rvm, target, mode);
                    }
                }, ops);
            }

            // Reset… / Reset Advanced… from the commit menu: choose the mode, then run as reset_commit.
            foreach (unowned string reset_act in new string[] { "reset_dialog", "reset_advanced" }) {
                bool advanced = (reset_act == "reset_advanced");
                ActionRegistry.add (repo_group, reset_act, GLib.VariantType.STRING, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    Oid? target = (param != null) ? Oid.parse (param.get_string ()) : null;
                    if (w != null && s != null && target != null) {
                        run_reset_choice.begin (w, s, g, rvm, target, advanced);
                    }
                }, ops);
            }

            ActionRegistry.add (repo_group, "revert_commit", GLib.VariantType.STRING, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s == null || s.operations == null || param == null) {
                    return;
                }
                Oid? oid = Oid.parse (param.get_string ());
                if (oid != null) {
                    s.operations.revert.begin (oid);
                }
            }, ops);

            if (graph != null) {
                ActionRegistry.add_bound (repo_group, "revert", null, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w != null && s != null && g != null) {
                        var commits = g.selected_commits_oldest_first ();
                        if (commits.size > 0) {
                            run_revert_flow.begin (w, s, commits);
                        }
                    }
                }, graph, "can-revert-selection", ops);
            } else {
                ActionRegistry.add_disabled (repo_group, "revert", null);
            }

            if (status_vm != null) {
                ActionRegistry.add_bound (repo_group, "undo_commit", null, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var st = (set_ref != null) ? (set_ref.get_obj () as SettingsService) : null;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    var cb = (cb_ref != null) ? (cb_ref.get_obj () as CommitBoxViewModel) : null;
                    if (w != null && s != null && (rvm == null || rvm.can_undo_commit)) {
                        run_undo_commit.begin (w, s, st, cb);
                    }
                }, status_vm, "can-undo-commit", ops);
            } else {
                ActionRegistry.add_disabled (repo_group, "undo_commit", null);
            }

            if (status_vm != null) {
                ActionRegistry.add_bound (repo_group, "abort_operation", null, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var rvm = (st_ref != null) ? (st_ref.get_obj () as RepositoryStatusViewModel) : null;
                    if (w != null && s != null && (rvm == null || rvm.in_abortable_state)) {
                        run_abort_operation.begin (w, s, rvm);
                    }
                }, status_vm, "in-abortable-state", ops);
            } else {
                ActionRegistry.add_disabled (repo_group, "abort_operation", null);
            }

            var act_cont = ActionRegistry.add_get (repo_group, "continue_operation", null, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null && s.operation.can_continue && s.operations != null) {
                    s.operations.continue_operation.begin ();
                }
            });
            if (act_cont != null) {
                sync_op_action (new WeakObjectRef (act_cont), sess_ref, ops, (s) => s.operation.can_continue);
            }

            var act_skip = ActionRegistry.add_get (repo_group, "skip_operation", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && s.operation.can_skip) {
                    run_skip_operation.begin (w, s);
                }
            });
            if (act_skip != null) {
                sync_op_action (new WeakObjectRef (act_skip), sess_ref, ops, (s) => s.operation.can_skip);
            }

            var act_cs = ActionRegistry.add_get (repo_group, "conflict_solver", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    FileTarget? tgt = s.operation.conflicted_paths.size > 0
                        ? new FileTarget (s.operation.conflicted_paths.get (0))
                        : null;
                    ToolActions.open (w, "conflict_solver", tgt);
                }
            });
            if (act_cs != null) {
                sync_op_action (new WeakObjectRef (act_cs), sess_ref, ops, (s) => s.operation.conflict_count > 0);
            }

            ActionRegistry.add (repo_group, "resolve_conflict", new GLib.VariantType ("(ss)"), (param) => {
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
            }, ops);

            ActionRegistry.add (repo_group, "copy_commit_message", GLib.VariantType.STRING, (param) => {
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

            ActionRegistry.add (repo_group, "cherry_pick_commit", GLib.VariantType.STRING, (param) => {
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
            }, ops);

            if (graph != null) {
                ActionRegistry.add_bound (repo_group, "cherry_pick_selection", null, (param) => {
                    var w = win_ref.get_window ();
                    var s = sess_ref.get_obj () as RepositorySession;
                    var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                    if (w != null && s != null && g != null) {
                        var commits = g.selected_commits_oldest_first ();
                        if (commits.size > 0) {
                            run_cherry_pick_flow.begin (w, s, commits);
                        }
                    }
                }, graph, "can-cherry-pick-selection", ops);
            } else {
                ActionRegistry.add_disabled (repo_group, "cherry_pick_selection", null);
            }

            ActionRegistry.add (repo_group, "merge", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    var v = View.for_window (w);
                    ViewContext? ctx = (v != null && v.context != null)
                        ? v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_MERGE)
                        : null;
                    View.open_from_context (w, "merge_rebase_cherrypick", true, true, ctx);
                }
            }, ops);

            ActionRegistry.add (repo_group, "rebase", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    var v = View.for_window (w);
                    ViewContext? ctx = (v != null && v.context != null)
                        ? v.context.for_mrc (MergeRebaseCherryPickViewModel.MODE_REBASE)
                        : null;
                    View.open_from_context (w, "merge_rebase_cherrypick", true, true, ctx);
                }
            }, ops);

            ActionRegistry.add (repo_group, "cherry_pick", null, (param) => {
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
            }, ops);

            ActionRegistry.add (repo_group, "merge_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_direct_merge_branch.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (repo_group, "rebase_onto", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_direct_rebase_onto.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (repo_group, "interactive_rebase", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    var v = View.for_window (w);
                    ViewContext? ctx = (v != null && v.context != null)
                        ? v.context.for_interactive_rebase (null)
                        : null;
                    View.open_from_context (w, "interactive_rebase", true, true, ctx);
                }
            }, ops);

            ActionRegistry.add (repo_group, "interactive_rebase_commit", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    var v = View.for_window (w);
                    ViewContext? ctx = (v != null && v.context != null)
                        ? v.context.for_interactive_rebase (param.get_string ())
                        : null;
                    View.open_from_context (w, "interactive_rebase", true, true, ctx);
                }
            }, ops);

            ActionRegistry.add (repo_group, "interactive_rebase_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    var v = View.for_window (w);
                    ViewContext? ctx = (v != null && v.context != null)
                        ? v.context.for_interactive_rebase (param.get_string ())
                        : null;
                    View.open_from_context (w, "interactive_rebase", true, true, ctx);
                }
            }, ops);

            ActionRegistry.add (repo_group, "repo_settings", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "repo_settings", true);
                }
            });

            ActionRegistry.add (repo_group, "git_flow", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "git_flow", true);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_feature", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    run_gf_start.begin (w, s, GitFlowKind.FEATURE);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_release", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    run_gf_start.begin (w, s, GitFlowKind.RELEASE);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_hotfix", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    run_gf_start.begin (w, s, GitFlowKind.HOTFIX);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_finish", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    run_gf_finish.begin (w, s);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_resume_finish", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null) {
                    run_gf_resume_finish.begin (w, s);
                }
            }, ops);

            ActionRegistry.add (repo_group, "gf_cancel_finish", null, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    GitFlowCommands.cancel_finish.begin (s);
                }
            });

            ActionRegistry.add (repo_group, "restore_nogit_autostash", null, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    HistoryCommands.execute_restore_autostash.begin (s);
                }
            }, ops);

            ActionRegistry.add (repo_group, "dismiss_nogit_autostash", null, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    HistoryCommands.execute_dismiss_autostash.begin (s);
                }
            });

            if (view_group != null && graph != null && !ActionRegistry.has (view_group, "show_recyclable")) {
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

            ActionRegistry.add (repo_group, "show_reflog", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    string rname = param.get_string ().strip ();
                    if (rname == "") rname = "HEAD";
                    ToolActions.open (w, "reflog", new FileTarget (rname, null, null, false, false, 0, 0, rname));
                }
            });

            ActionRegistry.add (repo_group, "show_commit", GLib.VariantType.STRING, (param) => {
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

            ActionRegistry.add (repo_group, "goto_commit", null, (param) => {
                var g = (g_ref != null) ? (g_ref.get_obj () as GraphPanelViewModel) : null;
                var w = win_ref.get_window ();
                if (g != null && w != null) {
                    prompt_goto_commit.begin (w, g, stack_ref);
                }
            });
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
            if (session.operations != null) {
                yield session.operations.reset_with_summary (target, mode, plan.summary_override);
            }
        }

        /** Asks for the reset mode (Soft/Mixed/Hard, or Keep/Merge when `advanced`), then resets. */
        private static async void run_reset_choice (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel? graph,
            RepositoryStatusViewModel? status_vm,
            Oid target,
            bool advanced
        ) {
            string what = (session.head != null && !session.head.detached && session.head.branch != null)
                ? "'%s'".printf (session.head.branch)
                : "HEAD";
            /* TRANSLATORS: first %s is a quoted branch name or "HEAD", second a short commit id. */
            string title = _("Reset %s to %s?").printf (what, target.short_hex ());
            ResetMode mode;
            if (advanced) {
                int choice = yield Confirm.choose (
                    win, title,
                    _("Keep: like Hard, but stops if a file you changed differs between HEAD and %s. Your other changes stay.

Merge: resets the index. Unstaged changes stay; stops if one would be lost.").printf (
                        target.short_hex ()
                    ),
                    { _("Cancel"), _("Keep"), _("Merge") },
                    1, 0
                );
                if (choice == 0) {
                    return;
                }
                mode = (choice == 1) ? ResetMode.KEEP : ResetMode.MERGE;
            } else {
                int choice = yield Confirm.choose (
                    win, title,
                    _("Soft: keep all changes, staged.

Mixed: keep all changes in the working tree, unstaged.

Hard: discard all uncommitted changes."),
                    { _("Cancel"), _("Soft"), _("Mixed"), _("Hard…") },
                    2, 0
                );
                if (choice == 0) {
                    return;
                }
                mode = (choice == 1) ? ResetMode.SOFT : (choice == 2 ? ResetMode.MIXED : ResetMode.HARD);
            }
            yield run_reset (win, session, graph, status_vm, target, mode);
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
            if (session.operations != null) {
                yield session.operations.abort_operation ();
            }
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
            if (session.operations != null) {
                yield session.operations.skip_operation ();
            }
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
            if (session.operations != null) {
                yield session.operations.restore_conflict (path);
            }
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
            if (session.operations != null) {
                yield session.operations.resolve_conflict (path, res);
            }
        }

        internal static async void run_copy_message (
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

        internal static async void run_direct_merge_branch (Gtk.Window win, RepositorySession session, string source) {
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

            Oid? src_oid = Oid.parse (plan.source);
            string src_label = (src_oid != null) ? src_oid.short_hex () : plan.source;
            // -1 = unknown (unborn HEAD, git error): then only the merge-commit choices are offered.
            int incoming = yield count_range_or_unknown (session, "HEAD..%s".printf (plan.source));
            int behind = yield count_range_or_unknown (session, "%s..HEAD".printf (plan.source));
            w = win_ref.get_window ();
            if (w == null) {
                return;
            }
            if (incoming == 0) {
                yield Confirm.inform (
                    w, _("Already Up to Date"),
                    _("'%s' is already merged into '%s'.").printf (src_label, plan.target_branch)
                );
                return;
            }
            bool can_ff = (behind == 0);

            const int BTN_CANCEL = 0;
            int btn_ff = -1;
            var labels = new Gee.ArrayList<string> ();
            labels.add (_("Cancel"));
            if (can_ff) {
                btn_ff = labels.size;
                labels.add (_("Fast-Forward"));
            }
            int btn_commit = labels.size;
            labels.add (_("Create Merge-Commit"));
            int btn_tree = labels.size;
            labels.add (_("Merge to Working Tree"));

            string body = can_ff
                ? _("'%s' has no commits of its own, so it can be fast-forwarded to '%s' without a merge commit. Alternatively, Git can create a merge commit anyway, or you can merge just into the working tree and create the merge or normal (squash) commit later.").printf (
                    plan.target_branch, src_label
                )
                : _("If there is no conflict, Git can automatically create a merge commit. Alternatively, you can merge just into the working tree and create the merge or normal (squash) commit later.");
            int default_btn = (can_ff && plan.default_mode != MergeMode.NO_FF) ? btn_ff : btn_commit;

            int choice = yield Confirm.choose (
                w,
                /* TRANSLATORS: first %s is a branch, tag or short commit id, second the current branch. */
                _("How to merge '%s' into '%s'?").printf (src_label, plan.target_branch),
                body,
                labels.to_array (),
                default_btn,
                BTN_CANCEL
            );
            w = win_ref.get_window ();
            if (choice == BTN_CANCEL || choice < 0 || w == null) {
                return;
            }
            MergeMode mode;
            if (choice == btn_ff) {
                mode = MergeMode.FF_ONLY;
            } else if (choice == btn_tree) {
                mode = MergeMode.NO_COMMIT;
            } else {
                mode = MergeMode.NO_FF;
            }
            var req = new MergeRequest () {
                target = plan.source,
                mode = mode,
                autostash = plan.autostash_configured
            };
            yield run_merge_flow (w, session, req);
        }

        private static async int count_range_or_unknown (RepositorySession session, string range) {
            if (session.head == null || session.head.unborn) {
                return -1;
            }
            try {
                return yield session.backend.count_range (session.info, range);
            } catch (GLib.Error e) {
                return -1;
            }
        }

        internal static async void run_direct_rebase_onto (Gtk.Window win, RepositorySession session, string source) {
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
            OpOutcome? outcome = (session.operations != null) ? yield session.operations.merge (req) : null;
            var owner = owner_ref.get_window ();
            bool to_tree = (req.mode == MergeMode.SQUASH || req.mode == MergeMode.NO_COMMIT);
            if (outcome != null && outcome.ok && to_tree && owner != null) {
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
            OpOutcome? outcome = (session.operations != null) ? yield session.operations.rebase (req) : null;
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
            OpOutcome? outcome = (session.operations != null) ? yield session.operations.cherry_pick (req) : null;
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
            OpOutcome? outcome = (session.operations != null) ? yield session.operations.revert_many (req) : null;
            return outcome != null && outcome.ok;
        }
    }
}
