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

        private class CommitCollectorSink : GLib.Object, CommitSink {
            public int count = 0;
            public void commits (Gee.List<Commit> batch) {
                count += batch.size;
            }
        }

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
                    if (s != null && s.operations != null && g != null && g.selected_commit != null) {
                        s.operations.revert.begin (g.selected_commit.oid);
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
            if (param == null) {
                return false;
            }
            string raw = param.get_string ();
            string[] parts = raw.split ("|", 2);
            if (parts.length != 2) {
                return false;
            }
            switch (parts[0]) {
                case "soft": mode = ResetMode.SOFT; break;
                case "mixed": mode = ResetMode.MIXED; break;
                case "hard": mode = ResetMode.HARD; break;
                default: return false;
            }
            target = Oid.parse (parts[1]);
            return target != null;
        }

        private static int count_discardable_changes (StatusSnapshot? status) {
            if (status == null) {
                return 0;
            }
            int count = 0;
            foreach (var e in status.entries) {
                if (e.conflict != ConflictKind.NONE
                    || (e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED)
                    || (e.worktree_status != FileStatus.UNMODIFIED && e.worktree_status != FileStatus.UNTRACKED)) {
                    count++;
                }
            }
            return count;
        }

        private static async int count_commits_leaving_branch (RepositorySession session, Oid target) {
            if (session.head == null || session.head.unborn || session.head.oid == null
                || Oid.equal (session.head.oid, target)) {
                return 0;
            }
            var q = new LogQuery ();
            q.revisions.add ("%s..HEAD".printf (target.hex));
            var sink = new CommitCollectorSink ();
            try {
                yield session.backend.log (session.info, q, sink);
            } catch (GLib.Error e) {
                return 0;
            }
            return sink.count;
        }

        private static async void run_reset (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel? graph,
            RepositoryStatusViewModel? status_vm,
            Oid target,
            ResetMode mode
        ) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            if (status_vm != null && status_vm.in_abortable_state) {
                string label = status_vm.abort_label != "" ? status_vm.abort_label : "abort the operation";
                yield Confirm.inform (
                    win,
                    "Operation in Progress",
                    "An operation is in progress — run \"%s\" first before resetting.".printf (label)
                );
                return;
            }
            int leaving = yield count_commits_leaving_branch (session, target);
            string branch_desc = (session.head != null && !session.head.detached && session.head.branch != null)
                ? "branch '%s'".printf (session.head.branch)
                : "HEAD";
            string? summary_override = null;
            if (mode == ResetMode.HARD) {
                int dirty = count_discardable_changes (session.status);
                var w = win_ref.get_window ();
                if (w == null) {
                    return;
                }
                string subj = "";
                if (graph != null) {
                    int row = graph.row_of_oid (target.hex);
                    if (row >= 0) {
                        subj = " (%s)".printf (graph.commit_at (row).subject);
                    }
                }
                string body = ("Hard reset %s to %s%s?\n\n" +
                    "• %d uncommitted %s will be discarded.\n" +
                    "• %d %s will leave %s (recoverable from Recyclable Commits until git gc).").printf (
                    branch_desc,
                    target.short_hex (),
                    subj,
                    dirty, dirty == 1 ? "change" : "changes",
                    leaving, leaving == 1 ? "commit" : "commits",
                    branch_desc
                );
                bool ok = yield Confirm.ask (
                    w,
                    "Hard Reset to %s?".printf (target.short_hex ()),
                    body,
                    "Hard Reset",
                    "Cancel"
                );
                if (!ok) {
                    return;
                }
            } else if (leaving > 0) {
                summary_override = "Reset to %s (%d %s left %s; see Recyclable Commits)".printf (
                    target.short_hex (),
                    leaving, leaving == 1 ? "commit" : "commits",
                    branch_desc
                );
            }
            yield ops.reset_with_summary (target, mode, summary_override);
        }

        private static async void run_undo_commit (
            Gtk.Window win,
            RepositorySession session,
            SettingsService? settings,
            CommitBoxViewModel? commit_box
        ) {
            var ops = session.operations;
            if (ops == null || session.head == null || session.head.unborn || session.head.oid == null) {
                return;
            }
            var win_ref = new WeakWindowRef (win);
            CommitDetails? det = null;
            try {
                det = yield session.backend.commit_details (session.info, session.head.oid);
            } catch (GLib.Error e) {
                var w_err = win_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (w_err, "Cannot Undo Commit", e.message);
                }
                return;
            }
            if (det.commit.parents.size == 0) {
                var w_err = win_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (w_err, "Cannot Undo Commit", "The root commit has no parent commit.");
                }
                return;
            }
            if (det.commit.parents.size > 1) {
                var w_err = win_ref.get_window ();
                if (w_err != null) {
                    yield Confirm.inform (
                        w_err,
                        "Cannot Undo Merge Commit",
                        "HEAD is a merge commit — undoing it would discard its second parent."
                    );
                }
                return;
            }
            Oid parent = det.commit.parents.get (0);
            string commit_msg = det.message.chomp ();
            if (commit_box != null) {
                commit_box.flush_draft ();
            }
            string existing_draft = (settings != null) ? settings.get_commit_draft (session.repo_key).chomp () : "";
            if (existing_draft == "" && commit_box != null && !commit_box.amend) {
                existing_draft = commit_box.message.chomp ();
            }
            bool had_existing_draft = (existing_draft != "" && commit_msg != "" && existing_draft != commit_msg);
            string combined_draft;
            if (had_existing_draft) {
                combined_draft = "%s\n\n%s".printf (commit_msg, existing_draft);
            } else if (commit_msg != "") {
                combined_draft = commit_msg;
            } else {
                combined_draft = existing_draft;
            }
            string? summary = null;
            if (had_existing_draft) {
                summary = "Undid %s — commit message prepended to draft in commit box".printf (
                    det.commit.oid.short_hex ()
                );
            } else if (commit_msg != "") {
                summary = "Undid %s — commit message placed in commit box".printf (
                    det.commit.oid.short_hex ()
                );
            }
            var outcome = yield ops.reset_with_summary (parent, ResetMode.SOFT, summary);
            if (outcome.ok && settings != null && combined_draft != "") {
                settings.set_commit_draft (session.repo_key, combined_draft);
            }
        }

        private static async void run_abort_operation (
            Gtk.Window win,
            RepositorySession session,
            RepositoryStatusViewModel? status_vm
        ) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            string label = (status_vm != null && status_vm.abort_label != "") ? status_vm.abort_label : "Abort Operation";
            bool ok = yield Confirm.ask (
                win,
                "%s?".printf (label),
                "Abort the in-progress operation and discard conflict changes, restoring the previous clean state.",
                label,
                "Cancel"
            );
            if (!ok) {
                return;
            }
            yield ops.abort_operation ();
        }

        private static async void run_copy_message (
            Gtk.Window win,
            RepositorySession session,
            GraphPanelViewModel? graph,
            Oid oid
        ) {
            var win_ref = new WeakWindowRef (win);
            string? text = null;
            try {
                var det = yield session.backend.commit_details (session.info, oid);
                text = det.message.chomp ();
            } catch (GLib.Error e) {
                if (graph != null) {
                    int row = graph.row_of_oid (oid.hex);
                    if (row >= 0) {
                        text = graph.commit_at (row).subject;
                    }
                }
            }
            var w = win_ref.get_window ();
            if (w != null && text != null && text != "") {
                w.get_clipboard ().set_text (text);
            }
        }
    }
}
