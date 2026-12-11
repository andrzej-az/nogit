namespace NoGit.UI {

    /** Binds the Branches panel fragment either with visibility checkboxes or group sections. */
    internal class BranchesPanel : GLib.Object {

        public static void bind (PanelContext ctx, PanelRef pref) {
            if (ctx.branches_vm == null) {
                return;
            }
            var list = ctx.builder.get_object ("%s_branches_list".printf (ctx.prefix)) as Gtk.ListView;
            if (pref.graph_visibility_checkboxes) {
                PanelRows.bind_local_branches (list, ctx.branches_vm, true);
            } else {
                PanelRows.bind_branches_with_groups (list, ctx.branches_vm);
            }
        }
    }
}
