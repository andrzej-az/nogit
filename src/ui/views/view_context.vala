using NoGit.Services;

namespace NoGit.UI {

    /**
     * What a view needs to build its view model: the app's services and, for repository
     * screens, the repository session. Set by the navigator before View.configure ().
     */
    public class ViewContext : GLib.Object {
        public AppServices services { get; construct; }
        public RepositorySession? session { get; construct; }
        /**
         * True when this context owns one reference on `session` (taken by the navigator);
         * the view releases it when its window closes.
         */
        public bool holds_session_ref { get; construct; }
        /** The file a tool window opens for (Compare, Blame, Index Editor, scoped log). */
        public NoGit.ViewModels.FileTarget? target { get; set; }
        /** Starting commit and label for dialogs launched at a specific commit (Add Branch / Add Tag). */
        public NoGit.Core.Oid? start_commit { get; set; default = null; }
        public string? start_label { get; set; default = null; }
        /** New Worktree dialog preset: check out this local or remote ("origin/x") branch. */
        public string? worktree_branch { get; set; default = null; }
        /** Remove Worktree dialog: the folder of the worktree to remove. */
        public string? remove_worktree_path { get; set; default = null; }
        /** Commit to inspect immediately in Log's commit panels (e.g. stash "Show changes"). */
        public NoGit.Core.Commit? inspect_commit { get; set; default = null; }
        /** Initial mode (0=Merge, 1=Rebase, 2=Cherry-Pick) and commits for Merge/Rebase/Cherry-Pick dialog. */
        public int mrc_initial_mode { get; set; default = 0; }
        public Gee.ArrayList<NoGit.Core.Commit>? mrc_initial_commits { get; set; default = null; }
        /** Base commit/branch ref for Interactive Rebase dialog (`base..HEAD`). */
        public string? rebase_base_ref { get; set; default = null; }

        public ViewContext (AppServices services,
                            RepositorySession? session = null,
                            bool holds_session_ref = false) {
            Object (
                services: services,
                session: session,
                holds_session_ref: holds_session_ref
            );
        }

        /** Context for a window opened from this one: same session, with its own reference. */
        public ViewContext for_child (NoGit.ViewModels.FileTarget? child_target = null) {
            bool retained = session != null && services.sessions.retain (session);
            var child = new ViewContext (services, session, retained);
            child.target = child_target;
            return child;
        }

        /** Context for a dialog starting at a specific commit OID and optional label. */
        public ViewContext for_branch_start (NoGit.Core.Oid? commit, string? label = null) {
            var child = for_child (null);
            child.start_commit = commit;
            child.start_label = label;
            return child;
        }

        /** Context for the New Worktree dialog, preset to `branch` or to a new branch at `commit`. */
        public ViewContext for_new_worktree (string? branch, NoGit.Core.Oid? commit) {
            var child = for_child (null);
            child.worktree_branch = branch;
            child.start_commit = commit;
            return child;
        }

        /** Context for the Remove Worktree dialog for the worktree at `path`. */
        public ViewContext for_remove_worktree (string path) {
            var child = for_child (null);
            child.remove_worktree_path = path;
            return child;
        }

        /** Context for opening Log focused on a specific commit (including stash commits). */
        public ViewContext for_inspect_commit (NoGit.Core.Commit commit) {
            var child = for_child (null);
            child.inspect_commit = commit;
            return child;
        }

        /** Context for opening Merge / Rebase / Cherry-Pick dialog. */
        public ViewContext for_mrc (int mode, Gee.List<NoGit.Core.Commit>? commits = null) {
            var child = for_child (null);
            child.mrc_initial_mode = mode;
            if (commits != null) {
                var copy = new Gee.ArrayList<NoGit.Core.Commit> ();
                copy.add_all (commits);
                child.mrc_initial_commits = copy;
            }
            return child;
        }

        /** Context for opening Interactive Rebase dialog starting at `base_ref`. */
        public ViewContext for_interactive_rebase (string? base_ref = null) {
            var child = for_child (null);
            child.rebase_base_ref = base_ref;
            return child;
        }

        public void release () {
            if (holds_session_ref && session != null) {
                services.sessions.release (session);
            }
        }
    }
}
