namespace NoGit.UI {

    /**
     * Binds the Branches panel fragment: category rows (Local Branches, remotes, Tags, Stashes,
     * Worktrees) with a filter, plus "show in graph" boxes and the HEAD and Recyclable Commits
     * rows in windows that have a graph.
     */
    internal class BranchesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            if (ctx.branches_vm == null) {
                return;
            }
            var list = ctx.builder.get_object ("%s_branches_list".printf (ctx.prefix)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_branches_filter".printf (ctx.prefix)) as Gtk.SearchEntry;
            PanelRows.bind_branch_tree (list, ctx.branches_vm, pref.graph_visibility_checkboxes, filter);
        }
    }
}
