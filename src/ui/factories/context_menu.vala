namespace NoGit.UI {

    /**
     * Reusable right-click {@link Gtk.PopoverMenu} attachment for list boxes and canvases.
     * Unparents the popover on widget destruction to satisfy GTK 4 child-cleanup rules.
     */
    public class ContextMenu : GLib.Object {
        private const string POPOVER_KEY = "nogit-context-popover";

        public delegate void PrePopupHook (double x, double y);

        internal class HookBox : GLib.Object {
            public PrePopupHook hook;

            public HookBox (owned PrePopupHook hook) {
                this.hook = (owned) hook;
            }
        }

        public static void attach_to_listbox (Gtk.ListBox list, GLib.MenuModel menu) {
            var list_ref = new WeakObjectRef (list);
            attach_with_hook (list, menu, (x, y) => {
                var lb = list_ref.get_obj () as Gtk.ListBox;
                if (lb == null) {
                    return;
                }
                var row = lb.get_row_at_y ((int) y);
                if (row != null && !row.is_selected ()) {
                    if (lb.get_selection_mode () == Gtk.SelectionMode.MULTIPLE) {
                        lb.unselect_all ();
                    }
                    lb.select_row (row);
                }
            });
        }

        public static void attach_with_hook (
            Gtk.Widget widget,
            GLib.MenuModel menu,
            owned PrePopupHook? pre_popup = null
        ) {
            var gesture = new Gtk.GestureClick ();
            gesture.set_button (3);
            var w_ref = new WeakObjectRef (widget);
            var m_ref = new WeakObjectRef (menu);
            HookBox? box = (pre_popup != null) ? new HookBox ((owned) pre_popup) : null;

            gesture.pressed.connect ((n_press, x, y) => {
                var w = w_ref.get_obj () as Gtk.Widget;
                var m = m_ref.get_obj () as GLib.MenuModel;
                if (w == null || m == null) {
                    return;
                }
                if (box != null) {
                    box.hook (x, y);
                }
                if (m.get_n_items () == 0) {
                    return;
                }
                popup_at (w, m, x, y);
            });
            widget.add_controller (gesture);
        }

        public static void popup_at (Gtk.Widget parent, GLib.MenuModel menu, double x, double y) {
            var pop = parent.get_data<Gtk.PopoverMenu> (POPOVER_KEY);
            if (pop == null) {
                pop = new Gtk.PopoverMenu.from_model (menu);
                pop.set_has_arrow (false);
                pop.set_parent (parent);
                parent.set_data<Gtk.PopoverMenu> (POPOVER_KEY, pop);
                var p_ref = new WeakObjectRef (parent);
                parent.destroy.connect (() => {
                    var w = p_ref.get_obj () as Gtk.Widget;
                    if (w != null) {
                        var p = w.get_data<Gtk.PopoverMenu> (POPOVER_KEY);
                        if (p != null) {
                            p.unparent ();
                            w.set_data<Gtk.PopoverMenu?> (POPOVER_KEY, null);
                        }
                    }
                });
            } else {
                pop.set_menu_model (menu);
            }
            pop.set_pointing_to (Gdk.Rectangle () {
                x = (int) x,
                y = (int) y,
                width = 1,
                height = 1
            });
            pop.popup ();
        }
    }
}
