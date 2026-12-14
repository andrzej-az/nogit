using NoGit.ViewModels;

namespace NoGit.UI {

    /** Binds the Working Tree Directories filter sidebar list to WorkingTreeViewModel. */
    internal class DirectoriesPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            if (ctx.working_tree_vm == null) {
                return;
            }
            StatusLists.bind_directories (
                ctx.builder.get_object ("%s_dirs_list".printf (ctx.prefix)) as Gtk.ListBox,
                ctx.working_tree_vm
            );
        }
    }
}
