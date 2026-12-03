using NoGit.Fixtures;

namespace NoGit.UI {

    /** Index Editor: HEAD | Index | Working Tree. */
    public class IndexEditorView : View {

        protected override void configure () {
            configure_index_editor (builder);
        }

        internal static void configure_index_editor (Gtk.Builder builder) {
            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var staged_lines = new Gee.ArrayList<DiffLine> ();
            var wt_lines = new Gee.ArrayList<DiffLine> ();

            for (int i = 0; i < diff_right.size; i++) {
                var item = diff_right.get (i);
                if (item.kind == "added") {
                    staged_lines.add (new DiffLine (item.line_no, "empty", ""));
                    wt_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                } else if (item.kind == "modified") {
                    staged_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                    wt_lines.add (new DiffLine (item.line_no, "normal", item.text));
                } else {
                    if (i < diff_left.size) {
                        var l = diff_left.get (i);
                        staged_lines.add (new DiffLine (l.line_no, l.kind, l.text));
                    } else {
                        staged_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                    }
                    wt_lines.add (new DiffLine (item.line_no, item.kind, item.text));
                }
            }

            var left_ribbons = SampleData.index_left_ribbons ();
            var right_ribbons = SampleData.index_right_ribbons ();

            Widgets.populate_diff_side (
                builder.get_object ("index_head_view") as Gtk.TextView,
                diff_left,
                staged_lines,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("index_staged_view") as Gtk.TextView,
                staged_lines,
                diff_left,
                true
            );
            Widgets.populate_diff_side (
                builder.get_object ("index_wt_view") as Gtk.TextView,
                wt_lines,
                staged_lines,
                true
            );
            Widgets.bind_drawing_area (builder, "index_ribbon_left", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, left_ribbons);
            });
            Widgets.bind_drawing_area (builder, "index_ribbon_right", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, right_ribbons);
            });
        }
    }
}
