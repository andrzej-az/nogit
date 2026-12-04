using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Index Editor: HEAD | Index | Working Tree of one file, aligned. Stage 4.8: read side, bound
     * to an IndexEditorViewModel (editing the index and hunk staging are Stage 5).
     */
    public class IndexEditorView : View {
        public IndexEditorViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new IndexEditorViewModel (context.session, context.services.settings, context.target);
            bind (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind (Gtk.Builder builder, Gtk.Window window, IndexEditorViewModel vm) {
            var head = builder.get_object ("index_head_view") as Gtk.TextView;
            var staged = builder.get_object ("index_staged_view") as Gtk.TextView;
            var wt = builder.get_object ("index_wt_view") as Gtk.TextView;
            if (head == null || staged == null || wt == null) {
                return;
            }
            // Aligned rows: one vertical scroll position for the three panes.
            var head_sw = head.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            foreach (var tv in new Gtk.TextView[] { staged, wt }) {
                var sw = tv.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
                if (head_sw != null && sw != null) {
                    sw.set_vadjustment (head_sw.get_vadjustment ());
                }
            }
            var ribbon_l = builder.get_object ("index_ribbon_left") as Gtk.DrawingArea;
            var ribbon_r = builder.get_object ("index_ribbon_right") as Gtk.DrawingArea;
            var vm_ref = new WeakObjectRef (vm);
            var head_ref = new WeakObjectRef (head);
            var staged_ref = new WeakObjectRef (staged);
            var wt_ref = new WeakObjectRef (wt);
            if (ribbon_l != null) {
                ribbon_l.set_draw_func ((da, cr, w, h) => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    draw_ribbons (cr, w, h, v != null ? v.staged_blocks : null,
                                  head_ref.get_obj () as Gtk.TextView, staged_ref.get_obj () as Gtk.TextView, da);
                });
            }
            if (ribbon_r != null) {
                ribbon_r.set_draw_func ((da, cr, w, h) => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    draw_ribbons (cr, w, h, v != null ? v.unstaged_blocks : null,
                                  staged_ref.get_obj () as Gtk.TextView, wt_ref.get_obj () as Gtk.TextView, da);
                });
            }
            var rl_ref = new WeakObjectRef (ribbon_l);
            var rr_ref = new WeakObjectRef (ribbon_r);
            if (head_sw != null) {
                head_sw.get_vadjustment ().value_changed.connect (() => {
                    redraw (rl_ref, rr_ref);
                });
            }
            var badge_s = builder.get_object ("index_staged_badge_label") as Gtk.Widget;
            var badge_w = builder.get_object ("index_wt_badge_label") as Gtk.Widget;
            var bs_ref = new WeakObjectRef (badge_s);
            var bw_ref = new WeakObjectRef (badge_w);
            vm.rows_changed.connect (() => {
                var v = vm_ref.get_obj () as IndexEditorViewModel;
                if (v != null) {
                    render (v, head_ref.get_obj () as Gtk.TextView, staged_ref.get_obj () as Gtk.TextView,
                            wt_ref.get_obj () as Gtk.TextView, bs_ref.get_obj () as Gtk.Widget, bw_ref.get_obj () as Gtk.Widget);
                    redraw (rl_ref, rr_ref);
                }
            });
            render (vm, head, staged, wt, badge_s, badge_w);

            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            CompareEditorView.bind_text (builder, "index_title_label", vm, "window-title");
            CompareEditorView.bind_text (builder, "index_summary_label", vm, "summary-text");
            CompareEditorView.bind_text (builder, "index_head_commit_label", vm, "head-id");
            CompareEditorView.set_text (builder, "index_staged_title_label", "Index (Staged)");
            CompareEditorView.set_text (builder, "index_wt_title_label", "Working Tree");
            CompareEditorView.set_text (builder, "index_status_right_label", vm.target != null ? vm.target.path : "");
            CompareEditorView.hide (builder, "index_status_pos_label");
            // Read side only: editing and hunk staging come with Stage 5.
            foreach (unowned string id in new string[] { "index_save_btn", "index_stage_hunk_btn",
                                                         "index_unstage_hunk_btn", "index_revert_hunk_btn" }) {
                var w = builder.get_object (id) as Gtk.Widget;
                if (w != null) {
                    w.set_sensitive (false);
                }
            }
        }

        private static void redraw (WeakObjectRef a, WeakObjectRef b) {
            var wa = a.get_obj () as Gtk.Widget;
            var wb = b.get_obj () as Gtk.Widget;
            if (wa != null) {
                wa.queue_draw ();
            }
            if (wb != null) {
                wb.queue_draw ();
            }
        }

        private static void render (IndexEditorViewModel vm, Gtk.TextView? head, Gtk.TextView? staged,
                                    Gtk.TextView? wt, Gtk.Widget? badge_staged, Gtk.Widget? badge_wt) {
            if (head == null || staged == null || wt == null) {
                return;
            }
            if (badge_staged != null) {
                badge_staged.set_visible (vm.staged_blocks.size > 0);
            }
            if (badge_wt != null) {
                badge_wt.set_visible (vm.unstaged_blocks.size > 0);
            }
            if (vm.notice != null) {
                head.get_buffer ().set_text (vm.notice, -1);
                staged.get_buffer ().set_text ("", -1);
                wt.get_buffer ().set_text ("", -1);
                return;
            }
            var head_lines = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
            var index_lines = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
            var index_vs_wt = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
            var wt_lines = new Gee.ArrayList<NoGit.Fixtures.DiffLine> ();
            foreach (var r in vm.rows) {
                head_lines.add (line (r.head_no, r.head_text, r.staged_kind));
                index_lines.add (line (r.index_no, r.index_text, r.staged_kind));
                index_vs_wt.add (line (r.index_no, r.index_text, r.unstaged_kind));
                wt_lines.add (line (r.wt_no, r.wt_text, r.unstaged_kind));
            }
            Widgets.populate_diff_side (head, head_lines, index_lines, false);
            Widgets.populate_diff_side (staged, index_lines, head_lines, true);
            Widgets.populate_diff_side (wt, wt_lines, index_vs_wt, true);
        }

        private static NoGit.Fixtures.DiffLine line (int number, string? text, DiffRowKind kind) {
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

        private static void draw_ribbons (Cairo.Context cr, int w, int h, Gee.List<DiffBlock>? blocks,
                                          Gtk.TextView? left, Gtk.TextView? right, Gtk.Widget target) {
            int n = blocks != null ? blocks.size : 0;
            var lt = new double[n];
            var lb = new double[n];
            var rt = new double[n];
            var rb = new double[n];
            var kinds = new string[n];
            for (int i = 0; i < n; i++) {
                var b = blocks.get (i);
                DiffPanes.line_span (left, target, b.first_row, b.last_row, out lt[i], out lb[i]);
                DiffPanes.line_span (right, target, b.first_row, b.last_row, out rt[i], out rb[i]);
                kinds[i] = b.kind == DiffRowKind.ADDED ? "added" : (b.kind == DiffRowKind.REMOVED ? "removed" : "modified");
            }
            Renderers.draw_ribbon_spans (cr, w, h, lt, lb, rt, rb, kinds);
        }
    }
}
