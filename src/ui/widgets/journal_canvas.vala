using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Journal canvas: draws the journal view model's rows (outgoing, incoming, shared history).
     * Mouse: click selects a row; right-click selects it and opens the commit menu (see
     * {@link CommitMenuModel.build_for_journal}). The selection is the canvas's own and clears when
     * the rows reload. Owned by the drawing area (object data); holds it and the view model weakly.
     */
    public class JournalCanvas : GLib.Object {
        private const string DATA_KEY = "nogit-journal-canvas";
        private const int ROW_HEIGHT = (int) Renderers.GRAPH_ROW_HEIGHT;

        private GLib.WeakRef da_ref;
        private GLib.WeakRef vm_ref;
        private Gee.ArrayList<JournalGraphRow> commits = new Gee.ArrayList<JournalGraphRow> ();
        private int selected = -1;

        /** `rewrite_supported`: the window has a graph, which the history-rewriting actions need. */
        public static void attach (Gtk.DrawingArea da, JournalPanelViewModel vm, bool rewrite_supported) {
            var jc = new JournalCanvas ();
            jc.da_ref = GLib.WeakRef (da);
            jc.vm_ref = GLib.WeakRef (vm);
            da.set_data<JournalCanvas> (DATA_KEY, jc);
            da.accessible_role = Gtk.AccessibleRole.LIST;
            da.set_draw_func ((a, cr, w, h) => { Renderers.draw_journal_graph (a, cr, w, h, jc.commits); });
            // Weak: the view model may outlive the canvas.
            var jc_ref = new WeakObjectRef (jc);
            vm.rows.items_changed.connect (() => {
                var j = jc_ref.get_obj () as JournalCanvas;
                if (j != null) {
                    j.on_rows_changed ();
                }
            });
            vm.pills_changed.connect (() => {
                var j = jc_ref.get_obj () as JournalCanvas;
                if (j != null) {
                    j.rebuild_rows ();
                }
            });
            jc.on_rows_changed ();

            var click = new Gtk.GestureClick ();
            click.set_button (1);
            click.pressed.connect ((n, x, y) => {
                var j = jc_ref.get_obj () as JournalCanvas;
                if (j != null) {
                    j.select_row (j.row_at (y));
                }
            });
            da.add_controller (click);

            var menu = new GLib.Menu ();
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_with_hook (da, menu, (_x, y) => {
                var j = jc_ref.get_obj () as JournalCanvas;
                var v = j != null ? j.vm_ref.get () as JournalPanelViewModel : null;
                var m = menu_ref.get_obj () as GLib.Menu;
                if (j == null || v == null || m == null) {
                    return;
                }
                int row = j.row_at (y);
                j.select_row (row);
                // An empty menu (no row under the pointer) is not shown.
                GraphCanvas.fill_commit_menu (m, CommitMenuModel.build_for_journal (v, row, rewrite_supported));
            });
            // The gesture holds the menu weakly; the drawing area keeps it alive.
            da.set_data<GLib.Menu> ("nogit-journal-menu", menu);
        }

        /** The row at canvas y, or -1 below the last row. */
        private int row_at (double y) {
            int row = (int) (y / ROW_HEIGHT);
            return (y >= 0 && row < commits.size) ? row : -1;
        }

        private void select_row (int row) {
            if (row == selected) {
                return;
            }
            selected = row;
            rebuild_rows ();
        }

        private void on_rows_changed () {
            selected = -1;
            rebuild_rows ();
        }

        private void rebuild_rows () {
            var vm = vm_ref.get () as JournalPanelViewModel;
            var da = da_ref.get () as Gtk.DrawingArea;
            if (vm == null || da == null) {
                return;
            }
            commits = new Gee.ArrayList<JournalGraphRow> ();
            for (uint i = 0; i < vm.rows.get_n_items (); i++) {
                var row = (JournalRow) vm.rows.get_item (i);
                string[] labels;
                string[] kinds;
                string[] colors;
                vm.pills_with_colors_for (row, out labels, out kinds, out colors);
                var pills = new RefPillSpec[labels.length];
                for (int k = 0; k < labels.length; k++) {
                    pills[k] = new RefPillSpec (labels[k], kinds[k], colors[k]);
                }
                var c = row.commit;
                commits.add (new JournalGraphRow (
                    row.state, row.is_head,
                    Format.initials (c.author.name),
                    Format.relative_date (c.author.when), c.subject, pills, (int) i == selected));
            }
            da.set_content_height (int.max (180, commits.size * ROW_HEIGHT));
            AccessibilityHelper.set_accessible_label_and_description (
                da,
                _("Journal Graph"),
                commits.size == 0
                    ? _("No journal commits")
                    : ngettext ("%d journal commit", "%d journal commits", (ulong) commits.size).printf (commits.size)
            );
            da.queue_draw ();
        }
    }
}
