using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Compare Editor: two-pane diff with ribbons, overview stripes and find bar. Stage 4.8: read
     * side, bound to a CompareViewModel for the window's file (saving edits is Stage 5).
     */
    public class CompareEditorView : View {
        public CompareViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new CompareViewModel (context.session, context.services.settings, context.target);
            bind (builder, window, view_model);
            configure_compare_editor (builder);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind (Gtk.Builder builder, Gtk.Window window, CompareViewModel vm) {
            var changes = vm.changes;
            var left = builder.get_object ("compare_left_view") as Gtk.TextView;
            var right = builder.get_object ("compare_right_view") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("compare_ribbon_center") as Gtk.DrawingArea, changes);
                var stripe_l = builder.get_object ("compare_stripe_left") as Gtk.DrawingArea;
                var stripe_r = builder.get_object ("compare_stripe_right") as Gtk.DrawingArea;
                if (stripe_l != null) {
                    DiffPanes.attach_overview (stripe_l, left, changes);
                }
                if (stripe_r != null) {
                    DiffPanes.attach_overview (stripe_r, right, changes);
                }
            }
            DiffPanes.bind_toolbar (changes, null,
                                    builder.get_object ("compare_mode_unified") as Gtk.ToggleButton,
                                    builder.get_object ("compare_mode_side") as Gtk.ToggleButton,
                                    builder.get_object ("compare_ignore_ws_btn") as Gtk.ToggleButton,
                                    builder.get_object ("compare_prev_change_btn") as Gtk.Button,
                                    builder.get_object ("compare_next_change_btn") as Gtk.Button);

            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            bind_text (builder, "compare_title_label", vm, "window-title");
            bind_text (builder, "compare_left_title_label", vm, "left-title");
            bind_text (builder, "compare_right_title_label", vm, "right-title");
            bind_text (builder, "compare_left_path_label", vm, "path-text");
            bind_text (builder, "compare_right_path_label", vm, "path-text");
            bind_text (builder, "compare_stats_label", changes, "stats-text");
            bind_text (builder, "compare_status_changes_label", vm, "summary-text");
            bind_text (builder, "compare_status_right_label", vm, "status-text");
            set_text (builder, "compare_left_note_label", "Read-Only");
            set_text (builder, "compare_right_note_label", "Read-Only");
            // No editing yet: no cursor position, nothing to save.
            hide (builder, "compare_status_pos_label");
            var save = builder.get_object ("compare_save_btn") as Gtk.Widget;
            if (save != null) {
                save.set_sensitive (false);
            }
            foreach (unowned string id in new string[] { "compare_replace_btn", "compare_replace_all_btn", "compare_replace_entry" }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_sensitive (false);
                }
            }
        }

        internal static void bind_text (Gtk.Builder builder, string id, GLib.Object source, string property) {
            var label = builder.get_object (id) as Gtk.Label;
            if (label != null) {
                source.bind_property (property, label, "label", GLib.BindingFlags.SYNC_CREATE);
            }
        }

        internal static void set_text (Gtk.Builder builder, string id, string text) {
            var label = builder.get_object (id) as Gtk.Label;
            if (label != null) {
                label.set_label (text);
            }
        }

        internal static void hide (Gtk.Builder builder, string id) {
            var w = builder.get_object (id) as Gtk.Widget;
            if (w != null) {
                w.set_visible (false);
            }
        }

        internal static void configure_compare_editor (Gtk.Builder builder) {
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
