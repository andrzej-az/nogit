using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * The worktree switcher (title-bar button and Ctrl+Alt+W popover): the worktrees in
     * {@link WorktreeListing} order, a filter, and the button's label.
     */
    public class WorktreeSwitcherViewModel : WorktreeListViewModel {
        /** "<branch> in <folder>", or only the branch when the repository has one worktree. */
        public string label { get; private set; default = ""; }
        /** The current worktree's palette color ("" until the list loads). */
        public string color { get; private set; default = ""; }

        public WorktreeSwitcherViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            session.worktrees.changed.connect (refresh_label);
            refresh_label ();
        }

        public override void dispose_vm () {
            session.worktrees.changed.disconnect (refresh_label);
            base.dispose_vm ();
        }

        protected override void on_head_changed () {
            refresh_label ();
        }

        protected override void rows_rebuilt () {
            refresh_label ();
        }

        /** False for the current worktree and for missing ones. */
        public bool can_switch (WorktreeRow row) {
            return row.can_switch;
        }

        private void refresh_label () {
            var cur = session.worktrees.current;
            string branch;
            if (cur != null) {
                branch = cur.branch_label;
            } else if (session.head != null) {
                branch = session.head.branch ?? (session.head.oid != null ? ((Oid) session.head.oid).short_hex () : "");
            } else {
                branch = "";
            }
            string folder = cur != null ? cur.display_name : repository_name;
            label = label_for (branch, folder, (int) session.worktrees.summaries.get_n_items ());
            color = cur != null ? cur.color : "";
        }

        public static string label_for (string branch, string folder, int worktree_count) {
            if (worktree_count <= 1 || folder == "") {
                return branch;
            }
            if (branch == "") {
                return folder;
            }
            /* TRANSLATORS: worktree switcher button: "<branch> in <folder>", e.g. "login in smartgit-login". */
            return _("%s in %s").printf (branch, folder);
        }
    }
}
