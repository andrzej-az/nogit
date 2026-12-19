namespace NoGit.UI {

    /** Binds the Branches panel fragment (a branch tree with a filter) either with visibility checkboxes or group sections. */
    internal class BranchesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            if (ctx.branches_vm == null) {
                return;
            }
            var list = ctx.builder.get_object ("%s_branches_list".printf (ctx.prefix)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_branches_filter".printf (ctx.prefix)) as Gtk.SearchEntry;
            if (pref.graph_visibility_checkboxes) {
                PanelRows.bind_local_branches (list, ctx.branches_vm, true, filter);
            } else {
                PanelRows.bind_branches_with_groups (list, ctx.branches_vm, filter);
            }
        }
    }
}
