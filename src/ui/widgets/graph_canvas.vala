using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Turns a window's graph DrawingArea into a virtualised list over a GraphPanelViewModel:
     * the canvas stays the size of the visible area and paints only visible rows; a vertical
     * scrollbar drives the scroll offset. Mouse: wheel scrolls, click selects, double-click on a
     * branch or tag pill switches to it (as activating it in the Branches panel does). Keyboard
     * (canvas focused): Up/Down, Page Up/Down, Home/End.
     *
     * The controller is owned by the canvas (object data) and holds the canvas and view model
     * weakly, so closing the window frees everything.
     */
    public class GraphCanvas : GLib.Object {
        private const string DATA_KEY = "nogit-graph-canvas";

        public Gtk.Adjustment adjustment { get; private set; }
        private GLib.WeakRef canvas_ref;
        private GLib.WeakRef vm_ref;
        /* Where the last paint put the ref pills; stale once the rows, scroll or size change. */
        private Gee.ArrayList<GraphPillHit> pill_hits = new Gee.ArrayList<GraphPillHit> ();
        private bool pill_hits_valid = false;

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
                    var hits = new Gee.ArrayList<GraphPillHit> ();
                    Renderers.draw_graph_rows (cr, w, h, v, gc.adjustment.get_value (), hits);
                    gc.pill_hits = hits;
                    gc.pill_hits_valid = true;
                }
            });
            canvas.resize.connect ((w, h) => {
                gc.pill_hits_valid = false;
                gc.update_range ();
            });
            // Method handler: a lambda here would capture gc from its own adjustment (a cycle).
            gc.adjustment.value_changed.connect (gc.on_value_changed);

            var scroll = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL);
            scroll.scroll.connect ((dx, dy) => {
                double max_val = double.max (0.0, gc.adjustment.get_upper () - gc.adjustment.get_page_size ());
                double next = gc.adjustment.get_value () + dy * Renderers.GRAPH_ROW_HEIGHT * 3;
                gc.adjustment.set_value (next);
                if (dy > 0 && next >= max_val) {
                    var v = gc.vm_ref.get () as GraphPanelViewModel;
                    if (v != null && v.filter_active && v.stream_paused) {
                        v.set_visible_end (v.row_count + 1);
                    }
                }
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
                    var mods = click.get_current_event_state ();
                    if ((mods & Gdk.ModifierType.CONTROL_MASK) != 0) {
                        v.toggle_select (row_idx);
                    } else if ((mods & Gdk.ModifierType.SHIFT_MASK) != 0) {
                        v.select_range (row_idx);
                    } else {
                        v.select_single (row_idx);
                        if (n == 2) {
                            gc.activate_pill_at (x, y);
                        }
                    }
                }
            });
            canvas.add_controller (click);

            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((x, y) => { gc.update_cursor (x, y); });
            motion.leave.connect (() => {
                var c = gc.canvas_ref.get () as Gtk.DrawingArea;
                if (c != null) {
                    c.set_cursor (null);
                }
            });
            canvas.add_controller (motion);

            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((keyval, code, state) => gc.on_key (keyval, state));
            canvas.add_controller (keys);

            canvas.accessible_role = Gtk.AccessibleRole.LIST;
            AccessibilityHelper.set_accessible_label (canvas, _("Commit Graph"));

            var ctx_menu = new GLib.Menu ();
            canvas.set_data<GLib.Menu> ("nogit-graph-menu", ctx_menu);
            var ctx_menu_ref = new WeakObjectRef (ctx_menu);
            ContextMenu.attach_with_hook (canvas, ctx_menu, (x, y) => {
                var v = gc.vm_ref.get () as GraphPanelViewModel;
                var m = ctx_menu_ref.get_obj () as GLib.Menu;
                if (v == null || m == null) {
                    return;
                }
                int row_idx = (int) ((y + gc.adjustment.get_value ()) / Renderers.GRAPH_ROW_HEIGHT);
                int pill_row = -1, pill_idx = -1;
                string? tag = gc.pill_at (x, y, out pill_row, out pill_idx) && pill_row == row_idx
                    ? v.pill_tag_name (pill_row, pill_idx) : null;
                populate_menu_for_row (v, m, row_idx, tag);
            });

            vm.rows_changed.connect (gc.on_rows_changed);
            vm.pills_changed.connect (gc.on_pills_changed);
            // Pills of branches open in a worktree say which one.
            canvas.set_has_tooltip (true);
            canvas.query_tooltip.connect ((x, y, keyboard, tooltip) => {
                if (keyboard) {
                    return false;
                }
                string? tip = gc.tooltip_at (x, y);
                if (tip == null) {
                    return false;
                }
                tooltip.set_text (tip);
                return true;
            });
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
                attach_search_progress_bar (filter, vm);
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

        private static void attach_search_progress_bar (Gtk.SearchEntry filter, GraphPanelViewModel vm) {
            var toolbar = filter.get_parent ();
            var panel_box = (toolbar != null) ? (toolbar.get_parent () as Gtk.Box) : null;
            if (panel_box == null) {
                return;
            }
            var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            bar.add_css_class ("sg-banner-info");
            bar.set_margin_start (6);
            bar.set_margin_end (6);
            bar.set_margin_top (2);
            bar.set_margin_bottom (2);
            bar.set_visible (false);

            var lbl = new Gtk.Label ("");
            lbl.set_xalign (0);
            lbl.set_hexpand (true);
            lbl.add_css_class ("sg-secondary");
            lbl.set_ellipsize (Pango.EllipsizeMode.END);
            bar.append (lbl);

            var search_all_btn = new Gtk.Button.with_label (_("Search All"));
            search_all_btn.add_css_class ("sg-compact-btn");
            search_all_btn.set_tooltip_text (_("Scan all remaining history for matches"));
            bar.append (search_all_btn);

            var cancel_btn = new Gtk.Button.with_label (_("Cancel"));
            cancel_btn.add_css_class ("sg-compact-btn");
            cancel_btn.set_tooltip_text (_("Cancel history search"));
            bar.append (cancel_btn);

            panel_box.insert_child_after (bar, toolbar);

            vm.bind_property ("search-banner-visible", bar, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("search-status-text", lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-search-all", search_all_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-cancel-search", cancel_btn, "visible", GLib.BindingFlags.SYNC_CREATE);
            var vm_ref = new WeakObjectRef (vm);
            search_all_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as GraphPanelViewModel;
                if (v != null) {
                    v.search_all_filtered ();
                }
            });
            cancel_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as GraphPanelViewModel;
                if (v != null) {
                    v.cancel_search ();
                }
            });
        }

        // ---- internals ---------------------------------------------------------------------------

        private void on_value_changed () {
            pill_hits_valid = false;
            notify_visible_end ();
            update_accessible_state ();
            redraw ();
        }

        private void notify_visible_end () {
            var v = vm_ref.get () as GraphPanelViewModel;
            if (v == null) {
                return;
            }
            double page = adjustment.get_page_size ();
            if (page <= Renderers.GRAPH_ROW_HEIGHT) {
                return;
            }
            int end_row = (int) ((adjustment.get_value () + page) / Renderers.GRAPH_ROW_HEIGHT) + 1;
            v.set_visible_end (end_row);
        }

        private void on_rows_changed () {
            pill_hits_valid = false;
            update_range ();
            update_accessible_state ();
        }

        private void on_pills_changed () {
            pill_hits_valid = false;
            redraw ();
        }

        /** The tooltip at canvas point (x, y): where the branch of the pill there is checked out. */
        public string? tooltip_at (double x, double y) {
            var v = vm_ref.get () as GraphPanelViewModel;
            int row = -1, index = -1;
            if (v == null || !pill_at (x, y, out row, out index)) {
                return null;
            }
            return v.pill_tooltip (row, index);
        }

        private void on_selection_changed () {
            var v = vm_ref.get () as GraphPanelViewModel;
            if (v != null && v.selected_index >= 0) {
                scroll_to_row (v.selected_index);
            }
            update_accessible_state ();
            redraw ();
        }

        private void update_accessible_state () {
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (v == null || c == null) {
                return;
            }
            string desc;
            if (v.row_count == 0) {
                desc = _("Empty commit graph");
            } else if (v.selected_index >= 0 && v.selected_commit != null) {
                var cm = v.selected_commit;
                /* TRANSLATORS: Accessible description for selected commit row: index, total rows, subject, short OID. */
                desc = _("Row %d of %d: %s (%s)").printf (
                    v.selected_index + 1, v.row_count, cm.subject, cm.oid.short_hex ());
            } else if (v.selected_index >= 0 && v.is_working_tree_at (v.selected_index)) {
                desc = _("Row %d of %d: Working Tree Changes").printf (v.selected_index + 1, v.row_count);
            } else {
                desc = ngettext ("%d row, no commit selected", "%d rows, no commit selected", (ulong) v.row_count).printf (v.row_count);
            }
            AccessibilityHelper.set_accessible_label_and_description (c, _("Commit Graph"), desc);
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
            notify_visible_end ();
            update_accessible_state ();
            redraw ();
        }

        private void scroll_to_row (int row_idx) {
            double top = row_idx * Renderers.GRAPH_ROW_HEIGHT;
            double bottom = top + Renderers.GRAPH_ROW_HEIGHT;
            double value = adjustment.get_value ();
            double page = adjustment.get_page_size ();
            // Skip before widget allocation (initial Adjustment page_size is 1px) so row 0 stays visible on open.
            if (page <= Renderers.GRAPH_ROW_HEIGHT) {
                return;
            }
            if (top < value) {
                adjustment.set_value (top);
            } else if (bottom > value + page) {
                adjustment.set_value (bottom - page);
            }
        }

        public bool open_context_menu_for_selected () {
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (v == null || c == null || v.row_count == 0) {
                return false;
            }
            int row_idx = v.selected_index;
            if (row_idx < 0 || row_idx >= v.row_count) {
                row_idx = 0;
            }
            var menu = c.get_data<GLib.Menu> ("nogit-graph-menu");
            if (menu == null || !populate_menu_for_row (v, menu, row_idx) || menu.get_n_items () == 0) {
                return false;
            }
            double y = (row_idx * Renderers.GRAPH_ROW_HEIGHT) - adjustment.get_value ()
                + (Renderers.GRAPH_ROW_HEIGHT * 0.5);
            y = double.max (4.0, double.min ((double) c.get_height () - 4.0, y));
            ContextMenu.popup_at (c, menu, 40.0, y);
            return true;
        }

        private bool on_key (uint keyval, Gdk.ModifierType state = 0) {
            var v = vm_ref.get () as GraphPanelViewModel;
            if (v == null || v.row_count == 0) {
                return false;
            }
            if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter || keyval == Gdk.Key.Menu
                || (keyval == Gdk.Key.F10 && (state & Gdk.ModifierType.SHIFT_MASK) != 0)) {
                return open_context_menu_for_selected ();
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
            int clamped = int.max (0, int.min (v.row_count - 1, sel));
            if ((keyval == Gdk.Key.Down || keyval == Gdk.Key.Page_Down || keyval == Gdk.Key.End)
                && v.filter_active && v.stream_paused && clamped >= v.row_count - 1) {
                v.set_visible_end (v.row_count + 1);
            }
            v.selected_index = clamped;
            return true;
        }

        /**
         * Fills `m` with the commit menu of `row_idx` (see {@link CommitMenuModel}), led by
         * Push/Rename/Delete Tag when `tag_name` is the tag pill that was clicked; false if it is empty.
         */
        public static bool populate_menu_for_row (GraphPanelViewModel v, GLib.Menu m, int row_idx, string? tag_name = null) {
            return fill_commit_menu (m, CommitMenuModel.build (v, row_idx, tag_name));
        }

        /** Replaces the items of `m` with `sections`; false if there are none. Shared with the journal. */
        public static bool fill_commit_menu (GLib.Menu m, Gee.List<Gee.List<CommitMenuEntry>> sections) {
            m.remove_all ();
            foreach (var entries in sections) {
                var sec = new GLib.Menu ();
                foreach (var e in entries) {
                    var item = new GLib.MenuItem (e.label, null);
                    if (e.enabled) {
                        // An item with no action is drawn insensitive.
                        if (e.target != null) {
                            item.set_action_and_target_value (e.action, new GLib.Variant.string (e.target));
                        } else {
                            item.set_detailed_action (e.action);
                        }
                    }
                    sec.append_item (item);
                }
                m.append_section (null, sec);
            }
            return sections.size > 0;
        }

        /**
         * The ref pill under canvas point (x, y), as graph row and pill index. Uses the pill
         * positions of the last paint, or lays the rows out off-screen when they are stale.
         */
        public bool pill_at (double x, double y, out int row, out int index) {
            row = -1;
            index = -1;
            ensure_pill_hits ();
            double content_y = y + adjustment.get_value ();
            int r = (int) (content_y / Renderers.GRAPH_ROW_HEIGHT);
            // Pills are 16 px tall, centred in the row.
            double off = content_y - r * Renderers.GRAPH_ROW_HEIGHT - Renderers.GRAPH_ROW_HEIGHT * 0.5;
            if (off < -9.0 || off > 9.0) {
                return false;
            }
            foreach (var hit in pill_hits) {
                if (hit.row == r && x >= hit.x0 && x <= hit.x1) {
                    row = hit.row;
                    index = hit.index;
                    return true;
                }
            }
            return false;
        }

        /** Switches to the branch or tag under (x, y); false if there is none or it is current. */
        public bool activate_pill_at (double x, double y) {
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            int row = -1, index = -1;
            string action = "", target = "";
            if (v == null || c == null || !pill_at (x, y, out row, out index)
                || !v.pill_switch_action (row, index, out action, out target)) {
                return false;
            }
            return c.activate_action_variant (action, new GLib.Variant.string (target));
        }

        private void update_cursor (double x, double y) {
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (v == null || c == null) {
                return;
            }
            int row = -1, index = -1;
            string action = "", target = "";
            bool over = pill_at (x, y, out row, out index) && v.pill_switch_action (row, index, out action, out target);
            c.set_cursor_from_name (over ? "pointer" : null);
        }

        private void ensure_pill_hits () {
            if (pill_hits_valid) {
                return;
            }
            pill_hits = new Gee.ArrayList<GraphPillHit> ();
            var v = vm_ref.get () as GraphPanelViewModel;
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (v == null || c == null) {
                return;
            }
            int w = c.get_width ();
            int h = c.get_height ();
            if (w > 0 && h > 0) {
                var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
                var cr = new Cairo.Context (surface);
                Renderers.draw_graph_rows (cr, w, h, v, adjustment.get_value (), pill_hits);
            }
            pill_hits_valid = true;
        }

        private void redraw () {
            var c = canvas_ref.get () as Gtk.DrawingArea;
            if (c != null) {
                c.queue_draw ();
            }
        }
    }
}
