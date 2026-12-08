using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Journal canvas: draws the journal view model's rows (outgoing, incoming, shared history).
     * Owned by the drawing area (object data); holds it and the view model weakly.
     */
    public class JournalCanvas : GLib.Object {
        private const string DATA_KEY = "nogit-journal-canvas";
        private const int ROW_HEIGHT = 26;

        private GLib.WeakRef da_ref;
        private GLib.WeakRef vm_ref;
        private Gee.ArrayList<NoGit.Fixtures.JournalCommit> commits = new Gee.ArrayList<NoGit.Fixtures.JournalCommit> ();

        public static void attach (Gtk.DrawingArea da, JournalPanelViewModel vm) {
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
            jc.on_rows_changed ();
        }

        private void on_rows_changed () {
            var vm = vm_ref.get () as JournalPanelViewModel;
            var da = da_ref.get () as Gtk.DrawingArea;
            if (vm == null || da == null) {
                return;
            }
            commits = new Gee.ArrayList<NoGit.Fixtures.JournalCommit> ();
            for (uint i = 0; i < vm.rows.get_n_items (); i++) {
                var row = (JournalRow) vm.rows.get_item (i);
                string[] labels;
                string[] kinds;
                vm.pills_for (row, out labels, out kinds);
                var pills = new NoGit.Fixtures.RefPill[labels.length];
                for (int k = 0; k < labels.length; k++) {
                    pills[k] = new NoGit.Fixtures.RefPill (labels[k], kinds[k]);
                }
                var c = row.commit;
                commits.add (new NoGit.Fixtures.JournalCommit (
                    c.oid.short_hex (), row.state, row.is_head, row.state == "incoming",
                    c.author.name, Format.initials (c.author.name),
                    Format.relative_date (c.author.when), c.subject, pills));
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
