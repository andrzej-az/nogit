namespace NoGit.UI {

    /** Binds the unified Journal / Recent Commits panel fragment to JournalPanelViewModel. */
    internal class JournalPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_journal_toolbar".printf (p),
                "%s_journal_title_label".printf (p),
                null,
                true
            );

            var branch = ctx.builder.get_object ("%s_journal_branch_label".printf (p)) as Gtk.Label;
            var tracking = ctx.builder.get_object ("%s_journal_tracking_label".printf (p)) as Gtk.Label;
            var canvas = ctx.builder.get_object ("%s_journal_canvas".printf (p)) as Gtk.DrawingArea;

            if (ctx.journal_vm == null) {
                return;
            }
            if (branch != null) {
                ctx.journal_vm.bind_property ("branch-label", branch, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (tracking != null) {
                ctx.journal_vm.bind_property ("tracking-text", tracking, "label", GLib.BindingFlags.SYNC_CREATE);
                ctx.journal_vm.bind_property (
                    "tracking-text",
                    tracking,
                    "visible",
                    GLib.BindingFlags.SYNC_CREATE,
                    non_empty_string
                );
            }
            if (canvas != null) {
                // The rewriting actions need the window's graph, which the Standard window has but does not give this panel.
                JournalCanvas.attach (canvas, ctx.journal_vm, ctx.models != null && ctx.models.graph_vm != null);
            }
        }

        private static bool non_empty_string (GLib.Binding binding, GLib.Value from, ref GLib.Value to) {
            string? s = from.get_string ();
            to.set_boolean (s != null && s != "");
            return true;
        }
    }
}
