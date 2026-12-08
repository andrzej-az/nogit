using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Index Editor: HEAD | Index | Working Tree of one file, aligned. Supports toggling the
     * middle pane into plain-text editing of the Index entry, saving with confirmation, and
     * partial hunk/line stage, unstage, and revert.
     */
    public class IndexEditorView : View {
        public IndexEditorViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new IndexEditorViewModel (context.session, context.services.settings, context.target);
            if (context.session.operations != null) {
                OperationFeedback.attach (window, context.session.operations);
            }
            bind (builder, window, view_model, view_actions, repo_actions);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind (
            Gtk.Builder builder,
            Gtk.Window window,
            IndexEditorViewModel vm,
            GLib.SimpleActionGroup view_actions,
            GLib.SimpleActionGroup repo_actions
        ) {
            var head = builder.get_object ("index_head_view") as Gtk.TextView;
            var staged = builder.get_object ("index_staged_view") as Gtk.TextView;
            var wt = builder.get_object ("index_wt_view") as Gtk.TextView;
            if (head == null || staged == null || wt == null) {
                return;
            }

            // Keep each ScrolledWindow's own vadjustment and mirror vertical scroll cleanly without
            // clamping head/wt to a shorter editing staged pane.
            var sw_list = new Gee.ArrayList<Gtk.ScrolledWindow> ();
            foreach (var tv in new Gtk.TextView[] { head, staged, wt }) {
                var sw = tv.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
                if (sw != null) {
                    sw_list.add (sw);
                }
            }
            var head_sw = sw_list.size > 0 ? sw_list.get (0) : null;
            var scroll_guard = new ScrollGuard ();
            var scroll_vm_ref = new WeakObjectRef (vm);
            var staged_sw = staged.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            var staged_vadj = staged_sw != null ? staged_sw.get_vadjustment () : null;
            for (int i = 0; i < sw_list.size; i++) {
                var src_adj = sw_list.get (i).get_vadjustment ();
                var src_ref = new WeakObjectRef (src_adj);
                var peers = new Gee.ArrayList<WeakObjectRef> ();
                for (int j = 0; j < sw_list.size; j++) {
                    if (j != i) {
                        peers.add (new WeakObjectRef (sw_list.get (j).get_vadjustment ()));
                    }
                }
                src_adj.value_changed.connect (() => {
                    var sa = src_ref.get_obj () as Gtk.Adjustment;
                    var v = scroll_vm_ref.get_obj () as IndexEditorViewModel;
                    if (sa == null) return;
                    bool ed = (v != null && v.editing);
                    foreach (var p_ref in peers) {
                        var da = p_ref.get_obj () as Gtk.Adjustment;
                        if (da != null) {
                            bool prop = ed && (sa == staged_vadj || da == staged_vadj);
                            DiffPanes.sync_adjustments_guarded (sa, da, prop, ref scroll_guard.busy);
                        }
                    }
                });
            }

            var ribbon_l = builder.get_object ("index_ribbon_left") as Gtk.DrawingArea;
            var ribbon_r = builder.get_object ("index_ribbon_right") as Gtk.DrawingArea;
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var head_ref = new WeakObjectRef (head);
            var staged_ref = new WeakObjectRef (staged);
            var wt_ref = new WeakObjectRef (wt);
            var rl_ref = new WeakObjectRef (ribbon_l);
            var rr_ref = new WeakObjectRef (ribbon_r);

            if (ribbon_l != null) {
                ribbon_l.set_draw_func ((da, cr, w, h) => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    var blocks = (v != null && !v.editing) ? v.staged_blocks : null;
                    draw_ribbons (cr, w, h, blocks,
                                  head_ref.get_obj () as Gtk.TextView, staged_ref.get_obj () as Gtk.TextView, da);
                });
                wire_ribbon_click (ribbon_l, vm_ref, head_ref, staged_ref, rl_ref, true);
            }
            if (ribbon_r != null) {
                ribbon_r.set_draw_func ((da, cr, w, h) => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    var blocks = (v != null && !v.editing) ? v.unstaged_blocks : null;
                    draw_ribbons (cr, w, h, blocks,
                                  staged_ref.get_obj () as Gtk.TextView, wt_ref.get_obj () as Gtk.TextView, da);
                });
                wire_ribbon_click (ribbon_r, vm_ref, staged_ref, wt_ref, rr_ref, false);
            }
            if (head_sw != null) {
                head_sw.get_vadjustment ().value_changed.connect (() => {
                    redraw (rl_ref, rr_ref);
                });
            }

            var badge_s = builder.get_object ("index_staged_badge_label") as Gtk.Widget;
            var badge_w = builder.get_object ("index_wt_badge_label") as Gtk.Widget;
            var bs_ref = new WeakObjectRef (badge_s);
            var bw_ref = new WeakObjectRef (badge_w);
            foreach (var tv in new Gtk.TextView[] { head, staged, wt }) {
                var tv_ref = new WeakObjectRef (tv);
                tv.get_buffer ().changed.connect (() => {
                    DiffPanes.validate_text_view (tv_ref.get_obj () as Gtk.TextView);
                });
            }
            DiffPanes.prevalidate_on_frame (window, new Gtk.TextView[] { head, staged, wt });
            var render_sched = new RenderScheduler (
                vm_ref, head_ref, staged_ref, wt_ref, bs_ref, bw_ref, rl_ref, rr_ref
            );
            ((Gtk.Widget) window).destroy.connect (() => {
                render_sched.cancel ();
            });

            vm.rows_changed.connect (() => {
                render_sched.queue (false);
            });
            vm.notify["editing"].connect (() => {
                var v = vm_ref.get_obj () as IndexEditorViewModel;
                if (v != null && !v.editing) {
                    render_sched.queue (true);
                } else {
                    redraw (rl_ref, rr_ref);
                }
            });
            vm.scroll_to_row.connect ((row) => {
                scroll_all_to_row (head_ref, staged_ref, wt_ref, row, vm_ref);
            });
            vm.refused.connect ((title, msg) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, msg);
                }
            });
            render (vm, head, staged, wt, badge_s, badge_w, false);

            EditorHelpers.bind_dirty_close (window, vm);
            EditorHelpers.bind_editable_pane (staged, vm, "editing", "editable-text");
            var edit_toggle = builder.get_object ("index_edit_toggle") as Gtk.ToggleButton;
            if (edit_toggle != null) {
                EditorHelpers.bind_edit_toggle (
                    edit_toggle, window, vm, "can-edit", "editing",
                    (v, done) => {
                        var ivm = (IndexEditorViewModel) v;
                        ivm.begin_edit.begin ((_o, r) => done (ivm.begin_edit.end (r)));
                    },
                    (v) => { ((IndexEditorViewModel) v).stop_editing (); }
                );
            }

            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            CompareEditorView.bind_text (builder, "index_title_label", vm, "window-title");
            CompareEditorView.bind_text (builder, "index_summary_label", vm, "summary-text");
            CompareEditorView.bind_text (builder, "index_head_commit_label", vm, "head-id");
            CompareEditorView.set_text (builder, "index_staged_title_label", _("Index (Staged)"));
            CompareEditorView.set_text (builder, "index_wt_title_label", _("Working Tree"));
            CompareEditorView.set_text (builder, "index_status_right_label", vm.target != null ? vm.target.path : "");
            CompareEditorView.hide (builder, "index_status_pos_label");

            var save_btn = builder.get_object ("index_save_btn") as Gtk.Button;
            if (save_btn != null) {
                vm.bind_property ("can-save", save_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                save_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (w != null && v != null) {
                        confirm_and_save.begin (w, v, false);
                    }
                });
            }

            var prev_btn = builder.get_object ("index_prev_change_btn") as Gtk.Button;
            var next_btn = builder.get_object ("index_next_change_btn") as Gtk.Button;
            if (prev_btn != null) {
                prev_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null) v.prev_change ();
                });
            }
            if (next_btn != null) {
                next_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null) v.next_change ();
                });
            }

            var stage_btn = builder.get_object ("index_stage_hunk_btn") as Gtk.Button;
            if (stage_btn != null) {
                vm.bind_property ("can-stage-hunk", stage_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                stage_btn.clicked.connect (() => trigger_hunk_op (win_ref, vm_ref, head_ref, staged_ref, wt_ref, 0));
            }
            var unstage_btn = builder.get_object ("index_unstage_hunk_btn") as Gtk.Button;
            if (unstage_btn != null) {
                vm.bind_property ("can-unstage-hunk", unstage_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                unstage_btn.clicked.connect (() => trigger_hunk_op (win_ref, vm_ref, head_ref, staged_ref, wt_ref, 1));
            }
            var revert_btn = builder.get_object ("index_revert_hunk_btn") as Gtk.Button;
            if (revert_btn != null) {
                vm.bind_property ("can-revert-hunk", revert_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                revert_btn.clicked.connect (() => trigger_hunk_op (win_ref, vm_ref, head_ref, staged_ref, wt_ref, 2));
            }

            var ignore_ws_btn = builder.get_object ("index_ignore_ws_btn") as Gtk.ToggleButton;
            if (ignore_ws_btn != null) {
                vm.bind_property ("ignore-whitespace", ignore_ws_btn, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            EditorHelpers.bind_word_wrap (
                builder.get_object ("index_wrap_btn") as Gtk.ToggleButton,
                view_actions,
                { head, staged, wt }
            );

            install_view_actions (view_actions, win_ref, vm_ref, head_ref, staged_ref, wt_ref, vm, ignore_ws_btn);
            install_repo_actions (repo_actions, vm_ref, vm);
        }

        private static void install_view_actions (
            GLib.SimpleActionGroup actions,
            WeakWindowRef win_ref,
            WeakObjectRef vm_ref,
            WeakObjectRef head_ref,
            WeakObjectRef staged_ref,
            WeakObjectRef wt_ref,
            IndexEditorViewModel vm,
            Gtk.ToggleButton? ignore_ws_btn
        ) {
            if (actions.lookup_action ("save") == null) {
                var act = new GLib.SimpleAction ("save", null);
                vm.bind_property ("can-save", act, "enabled", GLib.BindingFlags.SYNC_CREATE);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (w != null && v != null) confirm_and_save.begin (w, v, false);
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("save_close") == null) {
                var act = new GLib.SimpleAction ("save_close", null);
                vm.bind_property ("can-save", act, "enabled", GLib.BindingFlags.SYNC_CREATE);
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (w != null && v != null) confirm_and_save.begin (w, v, true);
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("reload") == null) {
                var act = new GLib.SimpleAction ("reload", null);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null && !v.dirty) v.reload.begin ();
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("ignore_ws") == null && ignore_ws_btn != null) {
                var btn_ref = new WeakObjectRef (ignore_ws_btn);
                var act = new GLib.SimpleAction ("ignore_ws", null);
                act.activate.connect (() => {
                    var b = btn_ref.get_obj () as Gtk.ToggleButton;
                    if (b != null) b.set_active (!b.get_active ());
                });
                actions.add_action (act);
            }
            add_hunk_view_action (actions, "stage_hunk", "can-stage-hunk", vm, win_ref, vm_ref, head_ref, staged_ref, wt_ref, 0);
            add_hunk_view_action (actions, "unstage_hunk", "can-unstage-hunk", vm, win_ref, vm_ref, head_ref, staged_ref, wt_ref, 1);
            add_hunk_view_action (actions, "revert_hunk", "can-revert-hunk", vm, win_ref, vm_ref, head_ref, staged_ref, wt_ref, 2);
            if (actions.lookup_action ("prev_change") == null) {
                var act = new GLib.SimpleAction ("prev_change", null);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null) v.prev_change ();
                });
                actions.add_action (act);
            }
            if (actions.lookup_action ("next_change") == null) {
                var act = new GLib.SimpleAction ("next_change", null);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null) v.next_change ();
                });
                actions.add_action (act);
            }
        }

        private static void add_hunk_view_action (
            GLib.SimpleActionGroup actions,
            string name,
            string flag,
            IndexEditorViewModel vm,
            WeakWindowRef win_ref,
            WeakObjectRef vm_ref,
            WeakObjectRef head_ref,
            WeakObjectRef staged_ref,
            WeakObjectRef wt_ref,
            int what
        ) {
            if (actions.lookup_action (name) != null) {
                return;
            }
            var act = new GLib.SimpleAction (name, null);
            vm.bind_property (flag, act, "enabled", GLib.BindingFlags.SYNC_CREATE);
            act.activate.connect (() => trigger_hunk_op (win_ref, vm_ref, head_ref, staged_ref, wt_ref, what));
            actions.add_action (act);
        }

        private static void install_repo_actions (
            GLib.SimpleActionGroup repo_actions,
            WeakObjectRef vm_ref,
            IndexEditorViewModel vm
        ) {
            var ops = vm.session.operations;
            if (ops == null) {
                return;
            }
            if (repo_actions.lookup_action ("stage_all") == null) {
                var act = new GLib.SimpleAction ("stage_all", null);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null && v.session.operations != null) v.session.operations.stage_all.begin ();
                });
                repo_actions.add_action (act);
            }
            if (repo_actions.lookup_action ("unstage_all") == null) {
                var act = new GLib.SimpleAction ("unstage_all", null);
                act.activate.connect (() => {
                    var v = vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null && v.session.operations != null) {
                        v.session.operations.unstage_all.begin ();
                    }
                });
                repo_actions.add_action (act);
            }
        }

        private static async void confirm_and_save (Gtk.Window win, IndexEditorViewModel vm, bool close_after) {
            string path = vm.dirty_target_name ();
            bool ok = yield Confirm.ask (
                win,
                _("Replace Staged Content?"),
                _("Replace the staged content of %s?").printf (path),
                _("Replace"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            var outcome = yield vm.save ();
            if (outcome != null && outcome.ok && close_after) {
                if (win.get_visible ()) {
                    win.close ();
                } else {
                    win.destroy ();
                }
            } else if (outcome != null && !outcome.ok && outcome.error is NoGit.Core.GitError.CONFLICT) {
                string msg = outcome.error.message ?? "The staged content changed since editing started.";
                bool do_reload = yield Confirm.ask (
                    win,
                    _("Staged Content Changed"),
                    _("%s\n\nReload the staged content and discard your edits?").printf (msg),
                    _("Reload"),
                    _("Keep Editing")
                );
                if (do_reload) {
                    yield vm.reload_edit_from_index ();
                }
            }
        }

        private static void trigger_hunk_op (
            WeakWindowRef win_ref,
            WeakObjectRef vm_ref,
            WeakObjectRef head_ref,
            WeakObjectRef staged_ref,
            WeakObjectRef wt_ref,
            int what
        ) {
            var v = vm_ref.get_obj () as IndexEditorViewModel;
            if (v == null || v.editing) {
                return;
            }
            int first = -1, last = -1;
            bool has_sel = false;
            if (what == 1) {
                has_sel = EditorHelpers.selected_rows_in (staged_ref.get_obj () as Gtk.TextView, out first, out last)
                    || EditorHelpers.selected_rows_in (head_ref.get_obj () as Gtk.TextView, out first, out last);
                if (!has_sel && v.current_staged_block >= 0 && v.current_staged_block < v.staged_blocks.size) {
                    var b = v.staged_blocks.get (v.current_staged_block);
                    first = b.first_row;
                    last = b.last_row;
                    has_sel = true;
                }
            } else {
                has_sel = EditorHelpers.selected_rows_in (wt_ref.get_obj () as Gtk.TextView, out first, out last)
                    || EditorHelpers.selected_rows_in (staged_ref.get_obj () as Gtk.TextView, out first, out last);
                if (!has_sel && v.current_unstaged_block >= 0 && v.current_unstaged_block < v.unstaged_blocks.size) {
                    var b = v.unstaged_blocks.get (v.current_unstaged_block);
                    first = b.first_row;
                    last = b.last_row;
                    has_sel = true;
                }
            }
            if (!has_sel) {
                return;
            }
            switch (what) {
                case 0: v.stage_rows.begin (first, last); break;
                case 1: v.unstage_rows.begin (first, last); break;
                default:
                    var w = win_ref.get_window ();
                    if (w != null) {
                        confirm_and_revert.begin (w, v, first, last);
                    }
                    break;
            }
        }

        private static async void confirm_and_revert (Gtk.Window win, IndexEditorViewModel vm, int first, int last) {
            int n = vm.count_changed_lines (first, last, false);
            if (n <= 0) {
                vm.refused ("Nothing to Discard", "No changed lines selected.");
                return;
            }
            string name = vm.target != null ? vm.target.name : "file";
            bool ok = yield Confirm.ask (
                win,
                _("Discard Changes?"),
                _("Discard %d changed %s in %s from the working tree?\n\nThis cannot be undone.").printf (
                    n, n == 1 ? "line" : "lines", name),
                _("Discard"),
                _("Cancel")
            );
            if (ok) {
                yield vm.revert_rows (first, last);
            }
        }

        private static void wire_ribbon_click (
            Gtk.DrawingArea ribbon,
            WeakObjectRef vm_ref,
            WeakObjectRef left_ref,
            WeakObjectRef right_ref,
            WeakObjectRef da_ref,
            bool staged_side
        ) {
            var click = new Gtk.GestureClick ();
            click.set_button (Gdk.BUTTON_PRIMARY);
            click.pressed.connect ((_n, _x, y) => {
                var v = vm_ref.get_obj () as IndexEditorViewModel;
                var l = left_ref.get_obj () as Gtk.TextView;
                var r = right_ref.get_obj () as Gtk.TextView;
                var da = da_ref.get_obj () as Gtk.Widget;
                if (v == null || v.editing || l == null || r == null || da == null) {
                    return;
                }
                if (staged_side && !v.can_unstage_hunk) return;
                if (!staged_side && !v.can_stage_hunk) return;
                var blocks = staged_side ? v.staged_blocks : v.unstaged_blocks;
                for (int i = 0; i < blocks.size; i++) {
                    var b = blocks.get (i);
                    double lt, lb, rt, rb;
                    DiffPanes.line_span (l, da, b.first_row, b.last_row, out lt, out lb);
                    DiffPanes.line_span (r, da, b.first_row, b.last_row, out rt, out rb);
                    double top = double.min (lt, rt);
                    double bot = double.max (double.max (lt + 2.0, lb), double.max (rt + 2.0, rb));
                    if (y >= top - 2.0 && y <= bot + 2.0) {
                        if (staged_side) v.unstage_block.begin (i); else v.stage_block.begin (i);
                        return;
                    }
                }
            });
            ribbon.add_controller (click);
        }

        private static void scroll_all_to_row (
            WeakObjectRef head_ref,
            WeakObjectRef staged_ref,
            WeakObjectRef wt_ref,
            int row,
            WeakObjectRef vm_ref
        ) {
            var v = vm_ref.get_obj () as IndexEditorViewModel;
            bool ed = (v != null && v.editing);
            var h = head_ref.get_obj () as Gtk.TextView;
            var s = ed ? null : (staged_ref.get_obj () as Gtk.TextView);
            var w = wt_ref.get_obj () as Gtk.TextView;
            if (h != null) {
                Gtk.TextIter it;
                h.get_buffer ().get_iter_at_line (out it, row);
                h.scroll_to_iter (it, 0.0, true, 0.0, 0.2);
                h.get_buffer ().place_cursor (it);
            }
            if (s != null) {
                Gtk.TextIter it;
                s.get_buffer ().get_iter_at_line (out it, row);
                s.get_buffer ().place_cursor (it);
            }
            if (w != null) {
                Gtk.TextIter it;
                w.get_buffer ().get_iter_at_line (out it, row);
                w.get_buffer ().place_cursor (it);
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

        private class ScrollGuard : GLib.Object {
            public bool busy = false;
        }

        private class RenderScheduler : GLib.Object {
            private WeakObjectRef vm_ref;
            private WeakObjectRef head_ref;
            private WeakObjectRef staged_ref;
            private WeakObjectRef wt_ref;
            private WeakObjectRef bs_ref;
            private WeakObjectRef bw_ref;
            private WeakObjectRef rl_ref;
            private WeakObjectRef rr_ref;
            private uint idle_id = 0;
            private bool staged_only = true;

            public RenderScheduler (
                WeakObjectRef vm_ref,
                WeakObjectRef head_ref,
                WeakObjectRef staged_ref,
                WeakObjectRef wt_ref,
                WeakObjectRef bs_ref,
                WeakObjectRef bw_ref,
                WeakObjectRef rl_ref,
                WeakObjectRef rr_ref
            ) {
                this.vm_ref = vm_ref;
                this.head_ref = head_ref;
                this.staged_ref = staged_ref;
                this.wt_ref = wt_ref;
                this.bs_ref = bs_ref;
                this.bw_ref = bw_ref;
                this.rl_ref = rl_ref;
                this.rr_ref = rr_ref;
            }

            public void queue (bool staged_only_update) {
                if (!staged_only_update) {
                    staged_only = false;
                }
                if (idle_id != 0) {
                    return;
                }
                var self_ref = new WeakObjectRef (this);
                idle_id = GLib.Idle.add_full (GLib.Priority.HIGH_IDLE + 15, () => {
                    var s = self_ref.get_obj () as RenderScheduler;
                    if (s == null) {
                        return GLib.Source.REMOVE;
                    }
                    s.idle_id = 0;
                    bool so = s.staged_only;
                    s.staged_only = true;
                    var v = s.vm_ref.get_obj () as IndexEditorViewModel;
                    if (v != null) {
                        render (
                            v,
                            s.head_ref.get_obj () as Gtk.TextView,
                            s.staged_ref.get_obj () as Gtk.TextView,
                            s.wt_ref.get_obj () as Gtk.TextView,
                            s.bs_ref.get_obj () as Gtk.Widget,
                            s.bw_ref.get_obj () as Gtk.Widget,
                            so
                        );
                        redraw (s.rl_ref, s.rr_ref);
                    }
                    return GLib.Source.REMOVE;
                });
            }

            public void cancel () {
                if (idle_id != 0) {
                    GLib.Source.remove (idle_id);
                    idle_id = 0;
                }
            }
        }

        private static void render (IndexEditorViewModel vm, Gtk.TextView? head, Gtk.TextView? staged,
                                    Gtk.TextView? wt, Gtk.Widget? badge_staged, Gtk.Widget? badge_wt,
                                    bool staged_only = false) {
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
                if (!staged_only) {
                    head.get_buffer ().set_text (vm.notice, -1);
                    DiffPanes.validate_text_view (head);
                    wt.get_buffer ().set_text ("", -1);
                    DiffPanes.validate_text_view (wt);
                }
                if (!vm.editing) {
                    staged.get_buffer ().set_text ("", -1);
                    DiffPanes.validate_text_view (staged);
                }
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
            if (!staged_only) {
                Widgets.populate_diff_side (head, head_lines, index_lines, false);
                DiffPanes.validate_text_view (head);
            }
            if (!vm.editing) {
                Widgets.populate_diff_side (staged, index_lines, head_lines, true);
                DiffPanes.validate_text_view (staged);
            }
            if (!staged_only) {
                Widgets.populate_diff_side (wt, wt_lines, index_vs_wt, true);
                DiffPanes.validate_text_view (wt);
            }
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
