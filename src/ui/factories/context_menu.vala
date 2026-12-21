namespace NoGit.UI {

    /**
     * Reusable right-click {@link Gtk.PopoverMenu} attachment for list boxes and canvases.
     * Unparents the popover on widget destruction to satisfy GTK 4 child-cleanup rules.
     */
    public class ContextMenu : GLib.Object {
        private const string POPOVER_KEY = "nogit-context-popover";

        public delegate void PrePopupHook (double x, double y);
        public delegate void ListViewPopupHook (uint position);

        internal class HookBox : GLib.Object {
            public PrePopupHook hook;

            public HookBox (owned PrePopupHook hook) {
                this.hook = (owned) hook;
            }
        }

        internal class ListViewHookBox : GLib.Object {
            public ListViewPopupHook hook;

            public ListViewHookBox (owned ListViewPopupHook hook) {
                this.hook = (owned) hook;
            }
        }

        /**
         * Returns the model position of the {@link Gtk.ListView} item under `(x, y)` (when row widgets
         * store `"nogit-list-item"` -> `Gtk.ListItem`), or `Gtk.INVALID_LIST_POSITION`.
         */
        public static uint listview_position_at (Gtk.ListView list, double x, double y) {
            Gtk.Widget? hit = list.pick (x, y, Gtk.PickFlags.DEFAULT);
            while (hit != null && hit != list) {
                var li = hit.get_data<Gtk.ListItem> ("nogit-list-item");
                if (li != null) {
                    return li.get_position ();
                }
                hit = hit.get_parent ();
            }
            return Gtk.INVALID_LIST_POSITION;
        }

        public static void attach_to_listview (
            Gtk.ListView list,
            GLib.MenuModel menu,
            owned ListViewPopupHook? on_popup = null
        ) {
            var list_ref = new WeakObjectRef (list);
            ListViewHookBox? box = (on_popup != null) ? new ListViewHookBox ((owned) on_popup) : null;
            attach_with_hook (list, menu, (x, y) => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                if (lv == null) {
                    return;
                }
                uint pos = listview_position_at (lv, x, y);
                if (pos == Gtk.INVALID_LIST_POSITION) {
                    return;
                }
                var sel = lv.get_model ();
                if (sel != null && !sel.is_selected (pos)) {
                    sel.select_item (pos, true);
                }
                if (box != null) {
                    box.hook (pos);
                }
            });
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
                // Open beside the pointer, top-aligned, like a desktop context menu. Below the
                // pointer (GTK's default) the compositor may only flip or shrink the popup, so a
                // long menu that fits neither below nor above gets shrunk and scrolls. Beside it,
                // the compositor may slide the popup up or down, keeping every item visible.
                pop.set_position (Gtk.PositionType.RIGHT);
                pop.set_valign (Gtk.Align.START);
                // Headless compositors without input devices lack a default Gdk.Seat; avoid gdk_seat_ungrab(NULL).
                pop.set_autohide (parent.get_display ().get_default_seat () != null);
                pop.set_parent (parent);
                parent.set_data<Gtk.PopoverMenu> (POPOVER_KEY, pop);
                var p_ref = new WeakObjectRef (parent);
                parent.notify["root"].connect (() => {
                    var w = p_ref.get_obj () as Gtk.Widget;
                    if (w != null && w.get_root () == null) {
                        var p = w.get_data<Gtk.PopoverMenu> (POPOVER_KEY);
                        if (p != null) {
                            p.unparent ();
                            w.set_data<Gtk.PopoverMenu?> (POPOVER_KEY, null);
                        }
                    }
                });
                parent.unrealize.connect (() => {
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
            // Callers refill the menu model just before this call, and GtkMenuSectionBox adds the
            // section separators in a G_PRIORITY_DEFAULT idle after a model change. Popping up now
            // sizes the popover without them; they then appear inside that height and the menu
            // scrolls by one separator. Pop up from a lower-priority idle, once they are in place.
            var pop_ref = new WeakObjectRef (pop);
            GLib.Idle.add (() => {
                var p = pop_ref.get_obj () as Gtk.PopoverMenu;
                var w = (p != null) ? p.get_parent () : null;
                if (w != null && w.get_root () != null) {
                    p.popup ();
                }
                return GLib.Source.REMOVE;
            });
        }
    }
}
