using NoGit.Fixtures;

namespace NoGit.UI {

    /** Compare Editor: two-pane diff with ribbons, overview stripes and find bar. */
    public class CompareEditorView : View {

        protected override void configure () {
            configure_compare_editor (builder);
        }

        internal static void configure_compare_editor (Gtk.Builder builder) {
            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var markers = SampleData.propulsion_overview_markers ();
            var ribbons = SampleData.propulsion_ribbons ();

            Widgets.populate_diff_side (
                builder.get_object ("compare_left_view") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("compare_right_view") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "compare_stripe_left", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });
            Widgets.bind_drawing_area (builder, "compare_stripe_right", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });
            Widgets.bind_drawing_area (builder, "compare_ribbon_center", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

            var find_toggle = builder.get_object ("compare_find_toggle") as Gtk.ToggleButton;
            var find_bar = builder.get_object ("compare_find_bar") as Gtk.Widget;
            if (find_toggle != null && find_bar != null) {
                var toggle_ref = new WeakObjectRef (find_toggle);
                var bar_ref = new WeakObjectRef (find_bar);
                find_toggle.toggled.connect (() => {
                    var t = toggle_ref.get_obj () as Gtk.ToggleButton;
                    var b = bar_ref.get_obj () as Gtk.Widget;
                    if (t != null && b != null) {
                        b.set_visible (t.get_active ());
                    }
                });
            }
        }
    }
}
