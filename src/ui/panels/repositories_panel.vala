namespace NoGit.UI {

    /** Binds the Repositories panel fragment to RepositoriesPanelViewModel and DockWorkspace. */
    internal class RepositoriesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            if (ctx.repositories_vm == null || ctx.window == null) {
                return;
            }
            var list = ctx.builder.get_object ("%s_repos_list".printf (ctx.prefix)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_repos_filter".printf (ctx.prefix)) as Gtk.SearchEntry;
            PanelRows.bind_repositories (
                list,
                ctx.repositories_vm,
                ctx.window,
                ctx.screen_id,
                pref.branch_visibility,
                filter
            );
            if (ctx.workspace != null) {
                PanelRows.bind_repos_workspace (list, ctx.repositories_vm, ctx.workspace);
            }
        }
    }
}
