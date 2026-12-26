namespace NoGit.UI {

    /**
     * Turns a toolbar {@link Gtk.MenuButton} into a split button that still looks like one button:
     * a click on its "▾" area opens the menu, a click anywhere else runs `action`. The "▾" area is
     * the strip from the arrow widget's left edge to the button's right edge, over its full height.
     * Hovering it highlights the arrow (CSS class `sg-split-hot`) and switches the tooltip.
     * Keyboard activation opens the menu, which also lists the primary command.
     *
     * convert () does this for a toolbar button built as icon over a "Label ▾" label: it splits
     * that label into "Label" and a separate " ▾", so the markup stays the same as plain dropdowns.
     */
    public class SplitMenuButton : GLib.Object {
        private const string ATTACHED_KEY = "nogit-split-attached";
        private const string HOT_CLASS = "sg-split-hot";
        private const string ARROW_KEY = "nogit-split-arrow";
        private const string ARROW_TEXT = "▾";

        /**
         * Splits `btn`'s "Label ▾" label into "Label" and a " ▾" arrow and attaches the split
         * behaviour (see attach ()). Does nothing when the button has no such label or is
         * already split.
         */
        public static void convert (Gtk.MenuButton btn, string action, string menu_tooltip) {
            if (btn.get_data<bool> (ATTACHED_KEY)) {
                return;
            }
            var lbl = find_arrow_label (btn);
            var parent = lbl != null ? lbl.get_parent () as Gtk.Box : null;
            if (lbl == null || parent == null) {
                return;
            }
            string full = lbl.get_label ();
            string text = full.substring (0, full.length - ARROW_TEXT.length).chomp ();
            lbl.set_label (text);
            var prev = lbl.get_prev_sibling ();
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            row.set_halign (Gtk.Align.CENTER);
            parent.remove (lbl);
            row.append (lbl);
            var arrow = new Gtk.Label (" " + ARROW_TEXT);
            arrow.add_css_class ("sg-split-arrow");
            row.append (arrow);
            parent.insert_child_after (row, prev);
            attach (btn, arrow, action, text, menu_tooltip);
        }

        /** The arrow of a split button, or null when `btn` is not one. */
        public static Gtk.Widget? arrow_of (Gtk.MenuButton btn) {
            return btn.get_data<Gtk.Widget> (ARROW_KEY);
        }

        private static Gtk.Label? find_arrow_label (Gtk.Widget w) {
            var lbl = w as Gtk.Label;
            if (lbl != null && lbl.get_label ().has_suffix (ARROW_TEXT) && lbl.get_label () != ARROW_TEXT) {
                return lbl;
            }
            for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
                var found = find_arrow_label (c);
                if (found != null) {
                    return found;
                }
            }
            return null;
        }
        /* Extra pixels left of the arrow that still count as the arrow (the glyph is narrow). */
        private const double ARROW_SLACK = 3.0;

        public static void attach (Gtk.MenuButton btn, Gtk.Widget arrow, string action,
                                   string main_tooltip, string menu_tooltip) {
            if (btn.get_data<bool> (ATTACHED_KEY)) {
                return;
            }
            btn.set_data<bool> (ATTACHED_KEY, true);
            btn.set_data<Gtk.Widget> (ARROW_KEY, arrow);
            btn.set_tooltip_text (main_tooltip);
            var btn_ref = new WeakObjectRef (btn);
            var arrow_ref = new WeakObjectRef (arrow);

            // Capture phase: a claimed press never reaches the menu button's own toggle.
            var click = new Gtk.GestureClick ();
            bool primary_press = false;
            click.set_button (Gdk.BUTTON_PRIMARY);
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            click.pressed.connect ((g, n, x, y) => {
                var b = btn_ref.get_obj () as Gtk.MenuButton;
                var a = arrow_ref.get_obj () as Gtk.Widget;
                primary_press = b != null && a != null && !in_arrow (b, a, x);
                g.set_state (primary_press ? Gtk.EventSequenceState.CLAIMED : Gtk.EventSequenceState.DENIED);
            });
            click.released.connect ((g, n, x, y) => {
                var b = btn_ref.get_obj () as Gtk.MenuButton;
                if (primary_press && b != null && b.contains (x, y)) {
                    b.activate_action_variant (action, null);
                }
                primary_press = false;
            });
            btn.add_controller (click);

            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((x, y) => {
                var b = btn_ref.get_obj () as Gtk.MenuButton;
                var a = arrow_ref.get_obj () as Gtk.Widget;
                if (b != null && a != null) {
                    set_hot (b, a, in_arrow (b, a, x), main_tooltip, menu_tooltip);
                }
            });
            motion.leave.connect (() => {
                var b = btn_ref.get_obj () as Gtk.MenuButton;
                var a = arrow_ref.get_obj () as Gtk.Widget;
                if (b != null && a != null) {
                    set_hot (b, a, false, main_tooltip, menu_tooltip);
                }
            });
            btn.add_controller (motion);
        }

        /** Whether `x` (button coordinates) falls in the arrow's strip. */
        public static bool in_arrow (Gtk.Widget btn, Gtk.Widget arrow, double x) {
            Graphene.Point origin = Graphene.Point () { x = 0.0f, y = 0.0f };
            Graphene.Point at = Graphene.Point () { x = 0.0f, y = 0.0f };
            if (!arrow.get_visible () || !arrow.compute_point (btn, origin, out at)) {
                return false;
            }
            return x >= at.x - ARROW_SLACK;
        }

        private static void set_hot (Gtk.Widget btn, Gtk.Widget arrow, bool hot,
                                     string main_tooltip, string menu_tooltip) {
            if (hot == arrow.has_css_class (HOT_CLASS)) {
                return;
            }
            if (hot) {
                arrow.add_css_class (HOT_CLASS);
            } else {
                arrow.remove_css_class (HOT_CLASS);
            }
            btn.set_tooltip_text (hot ? menu_tooltip : main_tooltip);
        }
    }
}
