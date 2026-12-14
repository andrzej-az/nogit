namespace NoGit.UI {

    /** Binds the unified Commit Details panel fragment to CommitDetailsViewModel. */
    internal class CommitDetailsPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            if (ctx.details_vm == null) {
                return;
            }
            var header = ctx.builder.get_object ("%s_commit_header".printf (ctx.prefix)) as Gtk.Box;
            CommitPanels.bind_details_header (ctx.details_vm, header);
        }
    }
}
