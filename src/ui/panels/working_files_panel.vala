using NoGit.ViewModels;

namespace NoGit.UI {

    /** Binds the unified Working Files (unstaged + staged) panel fragment to WorkingTreeViewModel. */
    internal class WorkingFilesPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_files_toolbar".printf (p),
                "%s_files_title_label".printf (p),
                null,
                true
            );

            if (ctx.working_tree_vm == null) {
                return;
            }

            var files_list = ctx.builder.get_object ("%s_files_list".printf (p)) as Gtk.ListView;
            var staged_list = ctx.builder.get_object ("%s_staged_list".printf (p)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_file_filter_entry".printf (p)) as Gtk.SearchEntry;
            var menu = ctx.builder.get_object ("%s_files_context_menu".printf (p)) as GLib.MenuModel;
            if (menu == null) {
                menu = ctx.builder.get_object ("standard_files_context_menu") as GLib.MenuModel;
            }

            if (ctx.changes_vm != null) {
                StatusLists.bind (files_list, staged_list, filter, ctx.working_tree_vm, ctx.changes_vm, menu);
            }

            var count = ctx.builder.get_object ("%s_files_count_label".printf (p)) as Gtk.Label;
            if (count != null) {
                var count_ref = new WeakObjectRef (count);
                var wt_ref = new WeakObjectRef (ctx.working_tree_vm);
                GLib.ListModel[] models = { ctx.working_tree_vm.unstaged, ctx.working_tree_vm.staged };
                foreach (var m in models) {
                    m.items_changed.connect (() => {
                        update_count (count_ref.get_obj () as Gtk.Label, wt_ref.get_obj () as WorkingTreeViewModel);
                    });
                }
                update_count (count, ctx.working_tree_vm);
            }

            // Files beyond the list limit (ignored files are not listed or counted yet).
            var hidden = ctx.builder.get_object ("%s_files_hidden_label".printf (p)) as Gtk.Label;
            if (hidden != null) {
                ctx.working_tree_vm.bind_property ("hidden-text", hidden, "label", GLib.BindingFlags.SYNC_CREATE);
                ctx.working_tree_vm.bind_property (
                    "hidden-text",
                    hidden,
                    "visible",
                    GLib.BindingFlags.SYNC_CREATE,
                    non_empty_string
                );
            }
        }

        private static void update_count (Gtk.Label? label, WorkingTreeViewModel? wt) {
            if (label != null && wt != null) {
                uint unstaged = wt.unstaged.get_n_items () + wt.unstaged_hidden;
                uint staged = wt.staged.get_n_items () + wt.staged_hidden;
                /* TRANSLATORS: counts of unstaged and staged files in the Working Files panel header. */
                label.set_label (_("%u Working Tree · %u Staged").printf (unstaged, staged));
            }
        }

        private static bool non_empty_string (GLib.Binding binding, GLib.Value from, ref GLib.Value to) {
            string? s = from.get_string ();
            to.set_boolean (s != null && s != "");
            return true;
        }
    }
}
