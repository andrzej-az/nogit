using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds a window's diff area (left and right text views, the ribbon strip between them and
     * the toolbar controls) to a ChangesPanelViewModel. Side by side: both panes share one
     * vertical scroll position (rows are aligned), and ribbons are placed from the panes' real
     * line positions so they follow scrolling. Unified: the left pane shows the unified diff and
     * the right pane and ribbons are hidden.
     *
     * Owned by the left text view (object data); holds widgets and the view model weakly.
     */
    public class DiffPanes : GLib.Object {
        private const string DATA_KEY = "nogit-diff-panes";

        private GLib.WeakRef left_ref;
        private GLib.WeakRef right_ref;
        private GLib.WeakRef ribbon_ref;
        private GLib.WeakRef vm_ref;

        private DiffPanes () {
        }

        public static DiffPanes? of (Gtk.TextView left) {
            return left.get_data<DiffPanes> (DATA_KEY);
        }

        public static DiffPanes attach (Gtk.TextView left, Gtk.TextView right, Gtk.DrawingArea? ribbon,
                                        ChangesPanelViewModel vm) {
            var dp = new DiffPanes ();
            dp.left_ref = GLib.WeakRef (left);
            dp.right_ref = GLib.WeakRef (right);
            dp.ribbon_ref = GLib.WeakRef (ribbon);
            dp.vm_ref = GLib.WeakRef (vm);
            left.set_data<DiffPanes> (DATA_KEY, dp);

            // Aligned rows: one vertical scroll position for both panes.
            var left_sw = left.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            var right_sw = right.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            if (left_sw != null && right_sw != null) {
                right_sw.set_vadjustment (left_sw.get_vadjustment ());
                left_sw.get_vadjustment ().value_changed.connect (dp.on_scrolled);
            }
            if (ribbon != null) {
                var dp_ref = new WeakObjectRef (dp);
                ribbon.set_draw_func ((da, cr, w, h) => {
                    var d = dp_ref.get_obj () as DiffPanes;
                    if (d != null) {
                        d.draw_ribbons (cr, w, h);
                    }
                });
                var click = new Gtk.GestureClick ();
                click.set_button (Gdk.BUTTON_PRIMARY);
                click.pressed.connect ((n_press, x, y) => {
                    var d = dp_ref.get_obj () as DiffPanes;
                    if (d != null) {
                        d.on_ribbon_clicked (y);
                    }
                });
                ribbon.add_controller (click);
            }
            vm.diff_changed.connect (dp.on_diff_changed);
            vm.notify["unified"].connect (dp.on_diff_changed);
            vm.scroll_to_row.connect (dp.on_scroll_to_row);
            dp.on_diff_changed ();
            return dp;
        }

        /** Title label, mode toggles, ignore-whitespace toggle and previous / next buttons (all optional). */
        public static void bind_toolbar (ChangesPanelViewModel vm, Gtk.Label? title,
                                         Gtk.ToggleButton? unified, Gtk.ToggleButton? side_by_side,
                                         Gtk.ToggleButton? ignore_ws, Gtk.Button? prev, Gtk.Button? next) {
            if (title != null) {
                vm.bind_property ("title", title, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (unified != null) {
                vm.bind_property ("unified", unified, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (side_by_side != null) {
                vm.bind_property ("unified", side_by_side, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                                  | GLib.BindingFlags.INVERT_BOOLEAN);
            }
            if (ignore_ws != null) {
                vm.bind_property ("ignore-whitespace", ignore_ws, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            var vm_weak = new WeakObjectRef (vm);
            if (prev != null) {
                prev.clicked.connect (() => {
                    var v = vm_weak.get_obj () as ChangesPanelViewModel;
                    if (v != null) {
                        v.prev_change ();
                    }
                });
            }
            if (next != null) {
                next.clicked.connect (() => {
                    var v = vm_weak.get_obj () as ChangesPanelViewModel;
                    if (v != null) {
                        v.next_change ();
                    }
                });
            }
        }

        /** Binds >> Stage, << Unstage, and x Discard (hunk/line) buttons for working-tree diffs. */
        public static void bind_patch_toolbar (
            Gtk.Window window,
            Gtk.TextView left,
            ChangesPanelViewModel vm,
            Gtk.Button? stage_btn,
            Gtk.Button? unstage_btn,
            Gtk.Button? revert_btn = null
        ) {
            var win_ref = new WeakWindowRef (window);
            var left_ref = new WeakObjectRef (left);
            var vm_ref = new WeakObjectRef (vm);

            vm.refused.connect ((title, message) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, message);
                }
            });

            // Same commands as `view.` actions (menus, shortcuts), enabled with the buttons.
            var view = View.for_window (window);
            if (view != null) {
                add_hunk_action (view.view_actions, "stage_hunk", "can-stage-hunk", vm, left_ref, vm_ref, win_ref, 0);
                add_hunk_action (view.view_actions, "unstage_hunk", "can-unstage-hunk", vm, left_ref, vm_ref, win_ref, 1);
                add_hunk_action (view.view_actions, "revert_hunk", "can-revert-hunk", vm, left_ref, vm_ref, win_ref, 2);
            }

            if (stage_btn != null) {
                vm.bind_property ("can-stage-hunk", stage_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                stage_btn.clicked.connect (() => {
                    var l = left_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as ChangesPanelViewModel;
                    var dp = l != null ? of (l) : null;
                    int first = -1, last = -1;
                    if (v != null && dp != null && dp.resolve_target_rows (out first, out last)) {
                        v.stage_rows.begin (first, last);
                    }
                });
            }

            if (unstage_btn != null) {
                vm.bind_property ("can-unstage-hunk", unstage_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                unstage_btn.clicked.connect (() => {
                    var l = left_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as ChangesPanelViewModel;
                    var dp = l != null ? of (l) : null;
                    int first = -1, last = -1;
                    if (v != null && dp != null && dp.resolve_target_rows (out first, out last)) {
                        v.unstage_rows.begin (first, last);
                    }
                });
            }

            if (revert_btn != null) {
                vm.bind_property ("can-revert-hunk", revert_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                revert_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var l = left_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as ChangesPanelViewModel;
                    var dp = l != null ? of (l) : null;
                    int first = -1, last = -1;
                    if (w != null && v != null && dp != null && dp.resolve_target_rows (out first, out last)) {
                        ask_and_revert.begin (w, v, first, last);
                    }
                });
            }
        }

        /* what: 0 stage, 1 unstage, 2 revert (asks first). */
        private static void add_hunk_action (GLib.SimpleActionGroup group, string name, string flag,
                                             ChangesPanelViewModel vm, WeakObjectRef left_ref,
                                             WeakObjectRef vm_ref, WeakWindowRef win_ref, int what) {
            if (group.lookup_action (name) != null) {
                return;   // one changes panel per window binds the hunk actions
            }
            var act = new GLib.SimpleAction (name, null);
            vm.bind_property (flag, act, "enabled", GLib.BindingFlags.SYNC_CREATE);
            act.activate.connect (() => {
                var l = left_ref.get_obj () as Gtk.TextView;
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                var w = win_ref.get_window ();
                var dp = l != null ? of (l) : null;
                int first = -1, last = -1;
                if (v == null || dp == null || !dp.resolve_target_rows (out first, out last)) {
                    return;
                }
                switch (what) {
                    case 0: v.stage_rows.begin (first, last); break;
                    case 1: v.unstage_rows.begin (first, last); break;
                    default:
                        if (w != null) {
                            ask_and_revert.begin (w, v, first, last);
                        }
                        break;
                }
            });
            group.add_action (act);
        }

        private static async void ask_and_revert (Gtk.Window win, ChangesPanelViewModel vm, int first, int last) {
            int n = vm.count_changed_lines (first, last);
            if (n <= 0) {
                vm.refused ("Nothing to Discard", "No changed lines selected.");
                return;
            }
            string name = vm.file_path != "" ? GLib.Path.get_basename (vm.file_path) : "file";
            string body = "Discard %d changed %s in %s from the working tree?\n\nThis cannot be undone.".printf (
                n, n == 1 ? "line" : "lines", name
            );
            bool ok = yield Confirm.ask (win, "Discard Changes?", body, "Discard", "Cancel");
            if (ok) {
                yield vm.revert_rows (first, last);
            }
        }

        /**
         * Row range currently selected in either diff pane (mapped from unified lines when in
         * Unified mode). Returns false if neither pane has an active selection.
         */
        public bool selected_rows (out int first_row, out int last_row) {
            first_row = -1;
            last_row = -1;
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (vm == null || left == null || right == null || vm.notice != null || vm.rows.size == 0) {
                return false;
            }
            if (vm.unified) {
                int u_first, u_last;
                if (!selection_line_range (left, out u_first, out u_last)) {
                    return false;
                }
                return vm.row_range_for_unified_lines (u_first, u_last, out first_row, out last_row);
            }
            int r0, r1;
            if (!selection_line_range (left, out r0, out r1)) {
                if (!selection_line_range (right, out r0, out r1)) {
                    return false;
                }
            }
            first_row = r0.clamp (0, vm.rows.size - 1);
            last_row = r1.clamp (0, vm.rows.size - 1);
            return first_row <= last_row;
        }

        private bool resolve_target_rows (out int first_row, out int last_row) {
            first_row = -1;
            last_row = -1;
            if (selected_rows (out first_row, out last_row)) {
                return true;
            }
            var vm = vm_ref.get () as ChangesPanelViewModel;
            if (vm == null) {
                return false;
            }
            if (vm.current_block >= 0 && vm.current_block < vm.blocks.size) {
                var b = vm.blocks.get (vm.current_block);
                first_row = b.first_row;
                last_row = b.last_row;
                return true;
            }
            int blk = block_under_cursor ();
            if (blk >= 0 && blk < vm.blocks.size) {
                var b = vm.blocks.get (blk);
                first_row = b.first_row;
                last_row = b.last_row;
                return true;
            }
            return false;
        }

        private int block_under_cursor () {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (vm == null || left == null || vm.rows.size == 0 || vm.blocks.size == 0) {
                return -1;
            }
            Gtk.TextView tv = (right != null && right.has_focus && !vm.unified) ? right : left;
            var buf = tv.get_buffer ();
            Gtk.TextIter iter;
            buf.get_iter_at_mark (out iter, buf.get_insert ());
            int cursor_line = iter.get_line ();
            int row = cursor_line;
            if (vm.unified) {
                int r0, r1;
                if (!vm.row_range_for_unified_lines (cursor_line, cursor_line, out r0, out r1)) {
                    return -1;
                }
                row = r0;
            }
            for (int i = 0; i < vm.blocks.size; i++) {
                var b = vm.blocks.get (i);
                if (row >= b.first_row && row <= b.last_row) {
                    return i;
                }
            }
            return -1;
        }

        private static bool selection_line_range (Gtk.TextView tv, out int first_line, out int last_line) {
            first_line = -1;
            last_line = -1;
            var buf = tv.get_buffer ();
            Gtk.TextIter s, e;
            if (!buf.get_selection_bounds (out s, out e)) {
                return false;
            }
            if (s.compare (e) > 0) {
                var tmp = s;
                s = e;
                e = tmp;
            }
            first_line = s.get_line ();
            last_line = e.get_line ();
            if (last_line > first_line && e.get_line_offset () == 0) {
                last_line--;
            }
            return true;
        }

        /**
         * Overview stripe beside a pane: one marker per change block (positioned by row over the
         * whole diff) and a thumb for the part of `view` currently visible.
         */
        public static void attach_overview (Gtk.DrawingArea stripe, Gtk.TextView view, ChangesPanelViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var view_ref = new WeakObjectRef (view);
            stripe.set_draw_func ((da, cr, w, h) => {
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                var tv = view_ref.get_obj () as Gtk.TextView;
                var markers = new Gee.ArrayList<NoGit.Fixtures.RibbonSpec> ();
                double t0 = 0.0;
                double t1 = 1.0;
                if (v != null && v.rows.size > 0) {
                    double n = v.rows.size;
                    foreach (var b in v.blocks) {
                        string kind = b.kind == DiffRowKind.ADDED ? "added" : (b.kind == DiffRowKind.REMOVED ? "removed" : "modified");
                        markers.add (new NoGit.Fixtures.RibbonSpec.marker (b.first_row / n, (b.last_row - b.first_row + 1) / n, kind));
                    }
                }
                var sw = tv != null ? tv.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow : null;
                if (sw != null) {
                    var adj = sw.get_vadjustment ();
                    double upper = adj.get_upper () - adj.get_lower ();
                    if (upper > 0) {
                        t0 = (adj.get_value () - adj.get_lower ()) / upper;
                        t1 = t0 + adj.get_page_size () / upper;
                    }
                }
                Renderers.draw_overview_stripe (da, cr, w, h, markers, t0, double.min (1.0, t1));
            });
            var stripe_ref = new WeakObjectRef (stripe);
            vm.diff_changed.connect (() => {
                var st = stripe_ref.get_obj () as Gtk.Widget;
                if (st != null) {
                    st.queue_draw ();
                }
            });
            var sw = view.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            if (sw != null) {
                sw.get_vadjustment ().changed.connect (() => {
                    var st = stripe_ref.get_obj () as Gtk.Widget;
                    if (st != null) {
                        st.queue_draw ();
                    }
                });
                sw.get_vadjustment ().value_changed.connect (() => {
                    var st = stripe_ref.get_obj () as Gtk.Widget;
                    if (st != null) {
                        st.queue_draw ();
                    }
                });
            }
        }

        // ---- content ---------------------------------------------------------------------------

        private void on_diff_changed () {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (vm == null || left == null || right == null) {
                return;
            }
            var right_sw = right.get_ancestor (typeof (Gtk.ScrolledWindow));
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            bool side = !vm.unified && vm.notice == null;
            if (right_sw != null) {
                right_sw.set_visible (side);
            }
            if (ribbon != null) {
                ribbon.set_visible (side);
            }

            if (vm.notice != null) {
                left.get_buffer ().set_text (vm.notice, -1);
                right.get_buffer ().set_text ("", -1);
            } else if (vm.unified) {
                Widgets.populate_unified_diff_view (left, vm.unified_text);
                right.get_buffer ().set_text ("", -1);
            } else {
                var left_lines = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
                var right_lines = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
                foreach (var row in vm.rows) {
                    left_lines.add (side_line (row.left_no, row.left_text, row.kind, true));
                    right_lines.add (side_line (row.right_no, row.right_text, row.kind, false));
                }
                Widgets.populate_diff_side (left, left_lines, right_lines, false);
                Widgets.populate_diff_side (right, right_lines, left_lines, true);
            }
            redraw_ribbons ();
        }

        /* Display line for one side, in the form Widgets.populate_diff_side understands. */
        private static NoGit.Fixtures.DiffLine side_line (int number, string? text, DiffRowKind kind, bool left) {
            if (text == null) {
                return new NoGit.Fixtures.DiffLine (0, "empty", "");
            }
            string style;
            switch (kind) {
                case DiffRowKind.MODIFIED: style = "modified"; break;
                case DiffRowKind.ADDED: style = "added"; break;
                case DiffRowKind.REMOVED: style = "removed"; break;
                default: style = "normal"; break;
            }
            return new NoGit.Fixtures.DiffLine (number, style, text);
        }

        private void on_scroll_to_row (int row) {
            var left = left_ref.get () as Gtk.TextView;
            if (left == null) {
                return;
            }
            Gtk.TextIter iter;
            left.get_buffer ().get_iter_at_line (out iter, row);
            left.scroll_to_iter (iter, 0.0, true, 0.0, 0.2);
            // Moving to a change makes it the target of Stage / Unstage / Discard: drop any old
            // text selection (it would take precedence) and put the cursor on the change.
            left.get_buffer ().place_cursor (iter);
            var right = right_ref.get () as Gtk.TextView;
            if (right != null) {
                Gtk.TextIter riter;
                right.get_buffer ().get_iter_at_line (out riter, row);
                right.get_buffer ().place_cursor (riter);
            }
        }

        private void on_scrolled () {
            redraw_ribbons ();
        }

        private void redraw_ribbons () {
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (ribbon != null) {
                ribbon.queue_draw ();
            }
        }

        private void on_ribbon_clicked (double y) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (vm == null || left == null || right == null || ribbon == null) {
                return;
            }
            if (!vm.can_stage_hunk && !vm.can_unstage_hunk) {
                return;
            }
            for (int i = 0; i < vm.blocks.size; i++) {
                var b = vm.blocks.get (i);
                double lt, lb, rt, rb;
                line_span (left, ribbon, b.first_row, b.last_row, out lt, out lb);
                line_span (right, ribbon, b.first_row, b.last_row, out rt, out rb);
                double top = double.min (lt, rt);
                double bot = double.max (double.max (lt + 2.0, lb), double.max (rt + 2.0, rb));
                if (y >= top - 2.0 && y <= bot + 2.0) {
                    if (vm.can_stage_hunk) {
                        vm.stage_block.begin (i);
                    } else if (vm.can_unstage_hunk) {
                        vm.unstage_block.begin (i);
                    }
                    return;
                }
            }
        }

        /* One ribbon per change block, measured from the panes' line positions. */
        private void draw_ribbons (Cairo.Context cr, int w, int h) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            int n = (vm != null) ? vm.blocks.size : 0;
            var lt = new double[n];
            var lb = new double[n];
            var rt = new double[n];
            var rb = new double[n];
            var kinds = new string[n];
            for (int i = 0; i < n; i++) {
                var b = vm.blocks.get (i);
                line_span (left, ribbon, b.first_row, b.last_row, out lt[i], out lb[i]);
                line_span (right, ribbon, b.first_row, b.last_row, out rt[i], out rb[i]);
                kinds[i] = b.kind == DiffRowKind.ADDED ? "added" : (b.kind == DiffRowKind.REMOVED ? "removed" : "modified");
            }
            Renderers.draw_ribbon_spans (cr, w, h, lt, lb, rt, rb, kinds);
        }

        /* Vertical span of rows first..last of `view`, in `target` coordinates. */
        internal static void line_span (Gtk.TextView? view, Gtk.Widget? target, int first, int last,
                                       out double top, out double bottom) {
            top = -1;
            bottom = -1;
            if (view == null || target == null) {
                return;
            }
            Gtk.TextIter a;
            Gtk.TextIter b;
            view.get_buffer ().get_iter_at_line (out a, first);
            view.get_buffer ().get_iter_at_line (out b, last);
            int ya, ha, yb, hb;
            view.get_line_yrange (a, out ya, out ha);
            view.get_line_yrange (b, out yb, out hb);
            int wx, wy_top, wy_bot;
            view.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, ya, out wx, out wy_top);
            view.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, yb + hb, out wx, out wy_bot);
            Graphene.Point p_top = Graphene.Point () { x = 0, y = 0 };
            Graphene.Point p_bot = Graphene.Point () { x = 0, y = 0 };
            bool ok_top = view.compute_point (target, Graphene.Point () { x = 0, y = wy_top }, out p_top);
            bool ok_bot = view.compute_point (target, Graphene.Point () { x = 0, y = wy_bot }, out p_bot);
            if (ok_top && ok_bot) {
                top = p_top.y;
                bottom = p_bot.y;
            }
        }
    }
}
