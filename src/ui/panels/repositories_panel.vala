namespace NoGit.UI {

    /** Binds the Repositories panel fragment to RepositoriesPanelViewModel and DockWorkspace. */
    internal class RepositoriesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            if (ctx.repositories_vm == null || ctx.window == null) {
                return;
            }
            var list = ctx.builder.get_object ("%s_repos_list".printf (ctx.prefix)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_repos_filter".printf (ctx.prefix)) as Gtk.SearchEntry;
            var top_drop_revealer = ctx.builder.get_object ("%s_repos_top_drop_revealer".printf (ctx.prefix)) as Gtk.Revealer;
            var top_drop = ctx.builder.get_object ("%s_repos_top_drop".printf (ctx.prefix)) as Gtk.Widget;
            PanelRows.bind_repositories (
                list,
                ctx.repositories_vm,
                ctx.window,
                ctx.screen_id,
                pref.show_repo_branch,
                filter,
                top_drop_revealer,
                top_drop
            );
            if (ctx.workspace != null) {
                PanelRows.bind_repos_workspace (list, ctx.repositories_vm, ctx.workspace);
            }
            var group_wt = ctx.builder.get_object ("%s_repos_group_wt".printf (ctx.prefix)) as Gtk.ToggleButton;
            if (group_wt != null) {
                ctx.repositories_vm.bind_property ("group-by-worktree", group_wt, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
        }
    }
}
