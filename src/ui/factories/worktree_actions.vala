using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Worktree actions (`repo.*worktree*`) of main windows: switch to a worktree here or in a
     * new window, reveal, move, lock, unlock, recolor, remove and prune. Targets are folder
     * paths, except `worktree_set_color` ("<path>|<color>").
     */
    public class WorktreeActions : GLib.Object {

        public static void install (ActionContext ctx, GLib.SimpleActionGroup group) {
            var win_ref = new WeakWindowRef (ctx.window);
            var sess_ref = new WeakObjectRef (ctx.session);
            var ops = ctx.session.operations;

            ActionRegistry.add (group, "new_worktree", null, (param) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    open_new_worktree (w, null, null);
                }
            });

            // A local branch, or a remote branch ("origin/x") that gets a local tracking branch.
            ActionRegistry.add (group, "new_worktree_for_branch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null && param.get_string () != "") {
                    open_new_worktree (w, param.get_string (), null);
                }
            });

            // A new branch starting at a commit (Graph: New Worktree from Here…).
            ActionRegistry.add (group, "new_worktree_at", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var oid = param != null ? Oid.parse (param.get_string ()) : null;
                if (w != null && oid != null) {
                    open_new_worktree (w, null, oid);
                }
            });

            ActionRegistry.add (group, "worktree_switch", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    RepositorySwitch.request.begin (w, GLib.File.new_for_path (param.get_string ()), false);
                }
            });

            // open_worktree is the older name of worktree_new_window.
            foreach (unowned string name in new string[] { "worktree_new_window", "open_worktree" }) {
                ActionRegistry.add (group, name, GLib.VariantType.STRING, (param) => {
                    var w = win_ref.get_window ();
                    if (w != null && param != null) {
                        RepositorySwitch.request.begin (w, GLib.File.new_for_path (param.get_string ()), true);
                    }
                });
            }

            ActionRegistry.add (group, "reveal_worktree", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                if (w != null && param != null) {
                    var launcher = new Gtk.FileLauncher (GLib.File.new_for_path (param.get_string ()));
                    launcher.open_containing_folder.begin (w, null);
                }
            });

            ActionRegistry.add (group, "remove_worktree", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_remove_worktree.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "prune_worktrees", null, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null) {
                    run_prune_worktrees.begin (w, s);
                }
            }, ops);

            ActionRegistry.add (group, "worktree_move", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_move.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "worktree_lock", GLib.VariantType.STRING, (param) => {
                var w = win_ref.get_window ();
                var s = sess_ref.get_obj () as RepositorySession;
                if (w != null && s != null && param != null) {
                    run_lock.begin (w, s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "worktree_unlock", GLib.VariantType.STRING, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s != null && param != null) {
                    run_unlock.begin (s, param.get_string ());
                }
            }, ops);

            ActionRegistry.add (group, "worktree_set_color", GLib.VariantType.STRING, (param) => {
                var s = sess_ref.get_obj () as RepositorySession;
                if (s == null || param == null) {
                    return;
                }
                string spec = param.get_string ();
                int sep = spec.last_index_of_char ('|');
                if (sep > 0) {
                    run_set_color.begin (s, spec.substring (0, sep), spec.substring (sep + 1));
                }
            }, ops);
        }

        /** Opens the New Worktree dialog over `parent`, preset to `branch` or to a new branch at `commit`. */
        public static void open_new_worktree (Gtk.Window parent, string? branch, Oid? commit) {
            var v = View.for_window (parent);
            if (v == null || v.context == null || v.context.session == null) {
                return;
            }
            View.open_from_context (parent, "new_worktree_dialog", true, true, v.context.for_new_worktree (branch, commit));
        }

        private static async void run_move (Gtk.Window win, RepositorySession session, string path) {
            var ivm = InputDialogViewModel.for_move_worktree (path);
            if (!(yield InputDialogView.ask (win, ivm)) || session.operations == null) {
                return;
            }
            yield session.operations.worktree_move (path, ivm.value.strip ());
            yield session.worktrees.refresh ();
        }

        private static async void run_lock (Gtk.Window win, RepositorySession session, string path) {
            var ivm = InputDialogViewModel.for_lock_worktree (GLib.Path.get_basename (path));
            if (!(yield InputDialogView.ask (win, ivm)) || session.operations == null) {
                return;
            }
            string reason = ivm.value.strip ();
            yield session.operations.worktree_lock (path, reason != "" ? reason : null);
            yield session.worktrees.refresh ();
        }

        private static async void run_unlock (RepositorySession session, string path) {
            if (session.operations == null) {
                return;
            }
            yield session.operations.worktree_unlock (path);
            yield session.worktrees.refresh ();
        }

        private static async void run_set_color (RepositorySession session, string path, string color) {
            var summary = session.worktrees.find_by_path (path);
            if (summary != null && WorktreeColors.is_valid (color)) {
                yield session.worktrees.set_color (summary, color);
                yield session.worktrees.refresh ();
            }
        }

        /**
         * Remove Worktree: an agent's worktree goes through its session's delete flow; any
         * other opens the Remove Worktree dialog.
         */
        private static async void run_remove_worktree (
            Gtk.Window win,
            RepositorySession session,
            string wt_path
        ) {
            var summary = session.worktrees.find_by_path (wt_path);
            if (summary != null && summary.is_agent && (yield delete_agent_session (win, session, summary))) {
                return;
            }
            open_remove_worktree (win, wt_path);
        }

        /** Opens the Remove Worktree dialog over `parent` for the worktree at `path`. */
        public static void open_remove_worktree (Gtk.Window parent, string path) {
            var v = View.for_window (parent);
            if (v == null || v.context == null || v.context.session == null) {
                return;
            }
            View.open_from_context (parent, "remove_worktree_dialog", true, true, v.context.for_remove_worktree (path));
        }

        /*
         * The agent session whose worktree this is, deleted the way the Agents tool does it
         * (transcript, branch and worktree together). False when no session has it.
         */
        private static async bool delete_agent_session (Gtk.Window win, RepositorySession session, WorktreeSummary wt) {
            var view = View.for_window (win);
            var services = (view != null && view.context != null) ? view.context.services : null;
            if (services == null || services.agents == null) {
                return false;
            }
            string want = GLib.File.new_for_path (wt.path).get_path () ?? wt.path;
            AgentSession? found = null;
            var store = services.agents.sessions_for (session.repo_key);
            for (uint i = 0; i < store.get_n_items (); i++) {
                var a = (AgentSession) store.get_item (i);
                if (a.worktree_path != null && (GLib.File.new_for_path (a.worktree_path).get_path () ?? "") == want) {
                    found = a;
                    break;
                }
            }
            if (found == null) {
                return false;
            }
            var tab = new AgentRepoTabViewModel (session, services.agents, services.settings);
            var svm = new AgentSessionViewModel (found, session, services.agents);
            yield AgentPaneBinder.delete_session_flow (win, tab, svm);
            svm.dispose_vm ();
            tab.dispose_vm ();
            yield session.worktrees.refresh ();
            return true;
        }

        /* Prune stale (n): lists the entries whose folder is gone, then forgets them. */
        private static async void run_prune_worktrees (Gtk.Window? win, RepositorySession session) {
            var ops = session.operations;
            if (ops == null) {
                return;
            }
            var stale = new Gee.ArrayList<string> ();
            for (uint i = 0; i < session.worktrees.summaries.get_n_items (); i++) {
                var it = (WorktreeSummary) session.worktrees.summaries.get_item (i);
                if (it.is_missing) {
                    stale.add ("• %s  (%s)".printf (it.display_name, it.path));
                }
            }
            if (stale.size > 0) {
                bool ok = yield Confirm.ask (
                    win,
                    ngettext ("Prune %d Stale Worktree?", "Prune %d Stale Worktrees?", (ulong) stale.size).printf (stale.size),
                    ngettext (
                        "This folder no longer exists. Git forgets the worktree entry; its branch stays.\n\n%s",
                        "These folders no longer exist. Git forgets the worktree entries; their branches stay.\n\n%s",
                        (ulong) stale.size
                    ).printf (string.joinv ("\n", stale.to_array ())),
                    _("Prune"),
                    _("Cancel")
                );
                if (!ok) {
                    return;
                }
            }
            yield ops.worktree_prune ();
            yield session.worktrees.refresh ();
        }
    }
}
