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
            var session = ctx.view_context.session;
            if (ctx.window != null && session != null) {
                CommitPanels.attach_files_menu (files_list, ctx.files_vm, ctx.window, session,
                                                ctx.view_context.services, ctx.view_context.services.settings);
            }

            var mod_btn = ctx.builder.get_object ("%s_files_filter_modified".printf (p)) as Gtk.ToggleButton;
            if (mod_btn != null) {
                ctx.files_vm.bind_property (
                    "show-modified", mod_btn, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            var add_btn = ctx.builder.get_object ("%s_files_filter_added".printf (p)) as Gtk.ToggleButton;
            if (add_btn != null) {
                ctx.files_vm.bind_property (
                    "show-added", add_btn, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            var rem_btn = ctx.builder.get_object ("%s_files_filter_removed".printf (p)) as Gtk.ToggleButton;
            if (rem_btn != null) {
                ctx.files_vm.bind_property (
                    "show-removed", rem_btn, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
            var unt_btn = ctx.builder.get_object ("%s_files_filter_untracked".printf (p)) as Gtk.ToggleButton;
            if (unt_btn != null) {
                ctx.files_vm.bind_property (
                    "show-untracked", unt_btn, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                );
            }
        }
    }
}
