using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Turns a window's graph DrawingArea into a virtualised list over a GraphPanelViewModel:
     * the canvas stays the size of the visible area and paints only visible rows; a vertical
     * scrollbar drives the scroll offset. Mouse: wheel scrolls, click selects. Keyboard (canvas
     * focused): Up/Down, Page Up/Down, Home/End.
     *
     * The controller is owned by the canvas (object data) and holds the canvas and view model
     * weakly, so closing the window frees everything.
     */
    public class GraphCanvas : GLib.Object {
        private const string DATA_KEY = "nogit-graph-canvas";

        public Gtk.Adjustment adjustment { get; private set; }
        private GLib.WeakRef canvas_ref;
        private GLib.WeakRef vm_ref;

        private GraphCanvas (Gtk.DrawingArea canvas, GraphPanelViewModel vm) {
            canvas_ref = GLib.WeakRef (canvas);
            vm_ref = GLib.WeakRef (vm);
            adjustment = new Gtk.Adjustment (0, 0, 1, Renderers.GRAPH_ROW_HEIGHT, 1, 1);
        }

        public static GraphCanvas? of (Gtk.DrawingArea canvas) {
            return canvas.get_data<GraphCanvas> (DATA_KEY);
        }

        public static GraphCanvas attach (Gtk.DrawingArea canvas, GraphPanelViewModel vm) {
            var gc = new GraphCanvas (canvas, vm);
            canvas.set_data<GraphCanvas> (DATA_KEY, gc);

            // The canvas fills the visible area; the old scrolled window no longer scrolls it.
            var sw = canvas.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            canvas.set_content_height (1);
            canvas.set_vexpand (true);
            canvas.set_hexpand (true);
            canvas.set_focusable (true);
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            Docking.detach_widget (canvas);
            row.append (canvas);
            row.append (new Gtk.Scrollbar (Gtk.Orientation.VERTICAL, gc.adjustment));
            if (sw != null) {
                sw.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.NEVER);
                sw.set_child (row);
            }

            canvas.set_draw_func ((da, cr, w, h) => {
                var v = gc.vm_ref.get () as GraphPanelViewModel;
                if (v != null) {
                    Renderers.draw_graph_rows (cr, w, h, v, gc.adjustment.get_value ());
                }
            });
            canvas.resize.connect ((w, h) => { gc.update_range (); });
            // Method handler: a lambda here would capture gc from its own adjustment (a cycle).
            gc.adjustment.value_changed.connect (gc.on_value_changed);

            var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            scroll.scroll.connect ((dx, dy) => {
                gc.adjustment.set_value (gc.adjustment.get_value () + dy * Renderers.GRAPH_ROW_HEIGHT * 3);
                return true;
            });
            canvas.add_controller (scroll);

            var click = new Gtk.GestureClick ();
            click.pressed.connect ((n, x, y) => {
                var v = gc.vm_ref.get () as GraphPanelViewModel;
                var c = gc.canvas_ref.get () as Gtk.DrawingArea;
                if (v == null || c == null) {
                    return;
                }
                c.grab_focus ();
                int row_idx = (int) ((y + gc.adjustment.get_value ()) / Renderers.GRAPH_ROW_HEIGHT);
                if (row_idx >= 0 && row_idx < v.row_count) {
                    v.selected_index = row_idx;
                }
            });
            canvas.add_controller (click);

            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((keyval, code, state) => gc.on_key (keyval));
            canvas.add_controller (keys);

            var ctx_menu = new GLib.Menu ();
            canvas.set_data<GLib.Menu> ("nogit-graph-menu", ctx_menu);
            var ctx_menu_ref = new WeakObjectRef (ctx_menu);
            ContextMenu.attach_with_hook (canvas, ctx_menu, (_x, y) => {
                var v = gc.vm_ref.get () as GraphPanelViewModel;
                var m = ctx_menu_ref.get_obj () as GLib.Menu;
                if (v == null || m == null) {
                    return;
                }
                m.remove_all ();
                int row_idx = (int) ((y + gc.adjustment.get_value ()) / Renderers.GRAPH_ROW_HEIGHT);
                if (row_idx < 0 || row_idx >= v.row_count) {
                    return;
                }
                v.selected_index = row_idx;
                var cm = v.selected_commit;
                if (cm == null) {
                    return;
                }
                var sec1 = new GLib.Menu ();
                var chk = new GLib.MenuItem ("Check Out…", null);
                chk.set_action_and_target_value ("repo.checkout_commit", new GLib.Variant.string (cm.oid.hex));
                sec1.append_item (chk);
                var cbr = new GLib.MenuItem ("Create Branch Here…", null);
                cbr.set_action_and_target_value (
                    "repo.create_branch_at", new GLib.Variant.string ("%s|%s".printf (cm.oid.hex, cm.oid.short_hex ()))
                );
                sec1.append_item (cbr);
                var ctg = new GLib.MenuItem ("Create Tag Here…", null);
                ctg.set_action_and_target_value ("repo.create_tag_at", new GLib.Variant.string (cm.oid.hex));
                sec1.append_item (ctg);

                var sec2 = new GLib.Menu ();
                var cid = new GLib.MenuItem ("Copy Commit ID", null);
                cid.set_action_and_target_value ("repo.copy_ref_name", new GLib.Variant.string (cm.oid.hex));
                sec2.append_item (cid);

                m.append_section (null, sec1);
                m.append_section (null, sec2);
            });

            vm.rows_changed.connect (gc.on_rows_changed);
            vm.notify["selected-index"].connect (gc.on_selection_changed);
            gc.update_range ();
            return gc;
        }

        /** Wires a filter entry and a "HEAD" button (both optional) to the view model. */
        public static void bind_toolbar (Gtk.SearchEntry? filter, Gtk.Button? head_button, GraphPanelViewModel vm) {
            var vm_weak = new WeakObjectRef (vm);
            if (filter != null) {
                filter.search_changed.connect ((e) => {
                    var v = vm_weak.get_obj () as GraphPanelViewModel;
                    if (v != null) {
                        v.filter_text = e.get_text ();
                    }
                });
            }
            if (head_button != null) {
                head_button.clicked.connect (() => {
                    var v = vm_weak.get_obj () as GraphPanelViewModel;
                    if (v != null && v.head_row () >= 0) {
                        v.selected_index = v.head_row ();
                    }
                });
            }
        }

        // ---- internals ---------------------------------------------------------------------------

        private void on_value_changed () {
            redraw ();
        }

        private void on_rows_changed () {
            update_range ();
        }

        private void on_selection_changed () {
            var v = vm_ref.get () as GraphPanelViewModel;
            if (v != null && v.selected_index >= 0) {
                scroll_to_row (v.selected_index);
            }
            redraw ();
        }

        private void update_range () {
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (v == null || c == null) {
                return;
            }
            double page = double.max (1.0, (double) c.get_height ());
            double upper = double.max (page, v.row_count * Renderers.GRAPH_ROW_HEIGHT);
            adjustment.configure (
                double.min (adjustment.get_value (), upper - page),
                0, upper, Renderers.GRAPH_ROW_HEIGHT, page * 0.9, page
            );
            redraw ();
        }

        private void scroll_to_row (int row_idx) {
            double top = row_idx * Renderers.GRAPH_ROW_HEIGHT;
            double bottom = top + Renderers.GRAPH_ROW_HEIGHT;
            double value = adjustment.get_value ();
            double page = adjustment.get_page_size ();
            if (top < value) {
                adjustment.set_value (top);
            } else if (bottom > value + page) {
                adjustment.set_value (bottom - page);
            }
        }

        private bool on_key (uint keyval) {
            var v = vm_ref.get () as GraphPanelViewModel;
            if (v == null || v.row_count == 0) {
                return false;
            }
            int page_rows = int.max (1, (int) (adjustment.get_page_size () / Renderers.GRAPH_ROW_HEIGHT) - 1);
            int sel = v.selected_index;
            switch (keyval) {
                case Gdk.Key.Up: sel = sel - 1; break;
                case Gdk.Key.Down: sel = sel + 1; break;
                case Gdk.Key.Page_Up: sel = sel - page_rows; break;
                case Gdk.Key.Page_Down: sel = sel + page_rows; break;
                case Gdk.Key.Home: sel = 0; break;
                case Gdk.Key.End: sel = v.row_count - 1; break;
                default: return false;
            }
            v.selected_index = int.max (0, int.min (v.row_count - 1, sel));
            return true;
        }

        private void redraw () {
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (c != null) {
                c.queue_draw ();
            }
        }
    }
}
