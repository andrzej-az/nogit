namespace NoGit.UI {

    /** Binds the unified Commit Files panel fragment (compact list, count, filter) to FilesPanelViewModel. */
    internal class CommitFilesPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_files_toolbar".printf (p),
                "%s_files_title_label".printf (p),
                null,
                true
            );

            if (ctx.files_vm == null) {
                return;
            }
            var files_list = ctx.builder.get_object ("%s_files_list".printf (p)) as Gtk.ListView;
            var filter = ctx.builder.get_object ("%s_files_filter_entry".printf (p)) as Gtk.SearchEntry;
            var count = ctx.builder.get_object ("%s_files_count_label".printf (p)) as Gtk.Label;
            var hidden = ctx.builder.get_object ("%s_files_hidden_label".printf (p)) as Gtk.Label;
            CommitPanels.bind_files (ctx.files_vm, files_list, filter, count, hidden, false);
        }
    }
}
