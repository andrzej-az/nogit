namespace NoGit.UI {

    /** Populates the review comments placeholder panel until hosting integration exists. */
    internal class CommentsPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            var comments = ctx.builder.get_object ("%s_comments_list".printf (ctx.prefix)) as Gtk.ListBox;
            if (comments == null) {
                return;
            }
            // Review comments need a hosting integration (not part of git); none yet.
            Widgets.clear_listbox (comments);
            var row = new Gtk.ListBoxRow ();
            row.set_child (Widgets.make_label (_("No review comments"), "sg-muted"));
            comments.append (row);
        }
    }
}
