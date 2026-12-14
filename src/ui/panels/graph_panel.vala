namespace NoGit.UI {

    /** Binds the unified Commit Graph panel fragment (scope, filter, HEAD jump, canvas) to GraphPanelViewModel. */
    internal class GraphPanel : GLib.Object {

        public static void bind (PanelContext ctx) {
            string p = ctx.prefix;
            ViewHelpers.convert_to_subtoolbar (
                ctx.builder,
                "%s_graph_toolbar".printf (p),
                "%s_graph_title_label".printf (p),
                null,
                true
            );

            if (ctx.graph_vm == null) {
                return;
            }
            var canvas = ctx.builder.get_object ("%s_graph_canvas".printf (p)) as Gtk.DrawingArea;
            if (canvas != null) {
                GraphCanvas.attach (canvas, ctx.graph_vm);
            }
            GraphCanvas.bind_toolbar (
                ctx.builder.get_object ("%s_graph_filter_entry".printf (p)) as Gtk.SearchEntry,
                ctx.builder.get_object ("%s_graph_head_btn".printf (p)) as Gtk.Button,
                ctx.graph_vm
            );
        }
    }
}
