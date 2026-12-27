using NoGit.Core;
using NoGit.Git;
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
        private GLib.WeakRef rich_box_ref;
        private GLib.WeakRef diff_row_ref;
        private GLib.WeakRef sub_card_ref;
        private GLib.WeakRef preview_pic_ref;
        private GLib.WeakRef large_lbl_ref;
        private GLib.WeakRef show_anyway_btn_ref;
        private GLib.WeakRef open_compare_btn_ref;
        private GLib.WeakRef cancel_btn_ref;
        private Gee.List<WeakObjectRef> stripe_refs = new Gee.ArrayList<WeakObjectRef> ();
        private bool syncing_scroll = false;

        private class FoldOverlayRec : GLib.Object {
            public DiffFoldBar bar;
            public GLib.WeakRef view_ref;
            public int gap_line;
            public bool below;

            public FoldOverlayRec (DiffFoldBar bar, Gtk.TextView view, int gap_line, bool below) {
                this.bar = bar;
                this.view_ref = GLib.WeakRef (view);
                this.gap_line = gap_line;
                this.below = below;
            }
        }

        private Gee.List<FoldOverlayRec> fold_bars = new Gee.ArrayList<FoldOverlayRec> ();
        private Gee.List<DiffFoldBar> left_bar_pool = new Gee.ArrayList<DiffFoldBar> ();
        private Gee.List<DiffFoldBar> right_bar_pool = new Gee.ArrayList<DiffFoldBar> ();
        private uint reposition_idle_id = 0;
        private int hover_badge = -1;

        /*
         * While the right pane is edited: one change block of the loaded diff, pinned to the
         * editor with marks that move as the user types. `start` keeps left gravity and `end`
         * right gravity, so text taken in (or restored by undo) stays inside the range.
         */
        private class EditAnchor : GLib.Object {
            public Gtk.TextMark start;
            public Gtk.TextMark end;
            /** Editor text of the block when it was anchored. */
            public string original;
            /** Text the block gets from the left side ("" for added lines: they are deleted). */
            public string left_text;
            public int first_row;
            public int last_row;
            public string kind;
        }

        private Gee.List<EditAnchor> edit_anchors = new Gee.ArrayList<EditAnchor> ();
        private uint anchor_idle_id = 0;
        private uint live_rebuild_id = 0;
        private const uint LIVE_REBUILD_MS = 150;

        private bool _right_editing = false;
        public bool right_editing {
            get { return _right_editing; }
            set {
                if (_right_editing == value) {
                    return;
                }
                _right_editing = value;
                hover_badge = -1;
                if (value) {
                    clear_all_folds ();
                    // After the editor is filled (buffer_loaded follows the editing switch).
                    schedule_rebuild_anchors ();
                } else {
                    if (live_rebuild_id != 0) {
                        GLib.Source.remove (live_rebuild_id);
                        live_rebuild_id = 0;
                    }
                    clear_edit_anchors ();
                    on_diff_changed ();
                }
                redraw_decorations ();
            }
        }

        private DiffPanes () {
        }

        public static DiffPanes? of (Gtk.TextView left) {
            return left.get_data<DiffPanes> (DATA_KEY);
        }

        public static DiffPanes attach (Gtk.TextView left, Gtk.TextView right, Gtk.DrawingArea? ribbon,
                                        ChangesPanelViewModel vm, bool register_view_actions = true) {
            var dp = new DiffPanes ();
            dp.left_ref = GLib.WeakRef (left);
            dp.right_ref = GLib.WeakRef (right);
            dp.ribbon_ref = GLib.WeakRef (ribbon);
            dp.vm_ref = GLib.WeakRef (vm);
            left.set_data<DiffPanes> (DATA_KEY, dp);
            var dp_weak = new WeakObjectRef (dp);
            left.set_data<WeakObjectRef> ("nogit-diff-panes-weak", dp_weak);
            right.set_data<WeakObjectRef> ("nogit-diff-panes-weak", dp_weak);
            prevalidate_on_frame (left, new Gtk.TextView[] { left, right });
            attach_rich_bar (dp, left, vm);

            // Keep each ScrolledWindow's own vadjustment and mirror vertical scroll without clamping
            // left to a shorter editing right pane (proportional while editing, 1:1 while aligned).
            var left_sw = left.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            var right_sw = right.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            if (left_sw != null && right_sw != null) {
                var left_vadj = left_sw.get_vadjustment ();
                var right_vadj = right_sw.get_vadjustment ();
                var lv_ref = new WeakObjectRef (left_vadj);
                var rv_ref = new WeakObjectRef (right_vadj);
                left_vadj.value_changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    var src = lv_ref.get_obj () as Gtk.Adjustment;
                    var dst = rv_ref.get_obj () as Gtk.Adjustment;
                    if (d != null && src != null && dst != null) {
                        d.sync_vadj (src, dst, d.right_editing);
                        d.on_scrolled ();
                    }
                });
                right_vadj.value_changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    var src = rv_ref.get_obj () as Gtk.Adjustment;
                    var dst = lv_ref.get_obj () as Gtk.Adjustment;
                    if (d != null && src != null && dst != null) {
                        d.sync_vadj (src, dst, d.right_editing);
                        d.on_scrolled ();
                    }
                });
                left_vadj.changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    if (d != null && d.fold_bars.size > 0) {
                        d.schedule_reposition_folds ();
                    }
                });
                var left_hadj = left_sw.get_hadjustment ();
                var right_hadj = right_sw.get_hadjustment ();
                left_hadj.value_changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    if (d != null && d.fold_bars.size > 0) {
                        d.reposition_fold_bars ();
                    }
                });
                left_hadj.changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    if (d != null && d.fold_bars.size > 0) {
                        d.schedule_reposition_folds ();
                    }
                });
                right_hadj.value_changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    if (d != null && d.fold_bars.size > 0) {
                        d.reposition_fold_bars ();
                    }
                });
                right_hadj.changed.connect (() => {
                    var d = dp_weak.get_obj () as DiffPanes;
                    if (d != null && d.fold_bars.size > 0) {
                        d.schedule_reposition_folds ();
                    }
                });
            }
            left.notify["wrap-mode"].connect (() => {
                var d = dp_weak.get_obj () as DiffPanes;
                if (d != null && d.fold_bars.size > 0) {
                    d.schedule_reposition_folds ();
                }
            });
            right.notify["wrap-mode"].connect (() => {
                var d = dp_weak.get_obj () as DiffPanes;
                if (d != null && d.fold_bars.size > 0) {
                    d.schedule_reposition_folds ();
                }
            });
            left.copy_clipboard.connect (on_copy_clipboard);
            right.copy_clipboard.connect (on_copy_clipboard);
            attach_pane_click (dp_weak, left, false);
            attach_pane_click (dp_weak, right, true);
            right.get_buffer ().changed.connect (() => {
                var d = dp_weak.get_obj () as DiffPanes;
                if (d != null && d.right_editing) {
                    d.redraw_ribbons ();
                    d.schedule_live_rebuild ();
                }
            });
            if (ribbon != null) {
                AccessibilityHelper.mark_presentation (ribbon, "Diff connector ribbon");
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
                        d.on_ribbon_clicked (x, y);
                    }
                });
                ribbon.add_controller (click);
                var motion = new Gtk.EventControllerMotion ();
                motion.motion.connect ((x, y) => {
                    var d = dp_ref.get_obj () as DiffPanes;
                    if (d != null) {
                        d.set_hover_badge (d.discard_badge_at (x, y));
                    }
                });
                motion.leave.connect (() => {
                    var d = dp_ref.get_obj () as DiffPanes;
                    if (d != null) {
                        d.set_hover_badge (-1);
                    }
                });
                ribbon.add_controller (motion);
                ribbon.set_has_tooltip (true);
                ribbon.query_tooltip.connect ((x, y, keyboard, tooltip) => {
                    var d = dp_ref.get_obj () as DiffPanes;
                    string? tip = d != null ? d.ribbon_tooltip (x, y) : null;
                    if (tip == null) {
                        return false;
                    }
                    tooltip.set_text (tip);
                    return true;
                });
            }
            var dp_sig_ref = new WeakObjectRef (dp);
            vm.diff_changed.connect (() => {
                var d = dp_sig_ref.get_obj () as DiffPanes;
                if (d != null) d.on_diff_changed ();
            });
            vm.folds_changed.connect (() => {
                var d = dp_sig_ref.get_obj () as DiffPanes;
                if (d != null) d.reapply_current_folds ();
            });
            vm.notify["unified"].connect (() => {
                var d = dp_sig_ref.get_obj () as DiffPanes;
                if (d != null) d.on_diff_changed ();
            });
            vm.scroll_to_row.connect ((r) => {
                var d = dp_sig_ref.get_obj () as DiffPanes;
                if (d != null) d.on_scroll_to_row (r);
            });
            dp.on_diff_changed ();
            if (register_view_actions) {
                var win = left.get_root () as Gtk.Window;
                var view = win != null ? View.for_window (win) : null;
                if (view != null) {
                    var win_ref = new WeakWindowRef (win);
                    var left_ref = new WeakObjectRef (left);
                    var vm_ref = new WeakObjectRef (vm);
                    add_hunk_action (view.view_actions, "stage_hunk", "can-stage-hunk", vm, left_ref, vm_ref, win_ref, 0);
                    add_hunk_action (view.view_actions, "unstage_hunk", "can-unstage-hunk", vm, left_ref, vm_ref, win_ref, 1);
                    add_hunk_action (view.view_actions, "revert_hunk", "can-revert-hunk", vm, left_ref, vm_ref, win_ref, 2);
                }
            }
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

            var menu = build_patch_menu ();
            left.set_extra_menu (menu);
            var dp_self = of (left);
            var right_tv = dp_self != null ? dp_self.right_ref.get () as Gtk.TextView : null;
            if (right_tv != null) {
                right_tv.set_extra_menu (menu);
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

            var sb_ref = stage_btn != null ? new WeakObjectRef (stage_btn) : null;
            var ub_ref = unstage_btn != null ? new WeakObjectRef (unstage_btn) : null;
            var rb_ref = revert_btn != null ? new WeakObjectRef (revert_btn) : null;
            vm.notify["is-submodule-change"].connect (() => {
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                if (v == null) {
                    return;
                }
                string? tip = v.is_submodule_change
                    ? _("Submodule pointers are staged, unstaged, or updated as a whole entry (line/hunk patching does not apply)")
                    : null;
                var sb = sb_ref != null ? (sb_ref.get_obj () as Gtk.Button) : null;
                var ub = ub_ref != null ? (ub_ref.get_obj () as Gtk.Button) : null;
                var rb = rb_ref != null ? (rb_ref.get_obj () as Gtk.Button) : null;
                if (sb != null) sb.set_tooltip_text (tip);
                if (ub != null) ub.set_tooltip_text (tip);
                if (rb != null) rb.set_tooltip_text (tip);
            });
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

        /**
         * Compare editor (working tree vs. HEAD): roll back / delete from the ribbon markers or
         * the right-click menu, with refusals shown in a dialog. There is nothing to stage there.
         */
        public static void bind_rollback_only (Gtk.Window window, Gtk.TextView left, Gtk.TextView right,
                                               ChangesPanelViewModel vm) {
            var win_ref = new WeakWindowRef (window);
            vm.refused.connect ((title, message) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, message);
                }
            });
            var section = new GLib.Menu ();
            section.append (_("Roll Back / Delete Change…"), "view.revert_hunk");
            var menu = new GLib.Menu ();
            menu.append_section (null, section);
            left.set_extra_menu (menu);
            right.set_extra_menu (menu);
        }

        /* Right-click menu of the diff panes: the same view actions as the toolbar buttons. */
        private static GLib.MenuModel build_patch_menu () {
            var section = new GLib.Menu ();
            section.append (_("Stage Change"), "view.stage_hunk");
            section.append (_("Unstage Change"), "view.unstage_hunk");
            section.append (_("Discard Change…"), "view.revert_hunk");
            var menu = new GLib.Menu ();
            menu.append_section (null, section);
            return menu;
        }

        /*
         * A click in a pane (any button, observed in the capture phase and never claimed) makes
         * the change under the pointer the target of Stage / Unstage / Discard, so the toolbar and
         * the right-click menu act on what was clicked rather than on an earlier "next change".
         */
        private static void attach_pane_click (WeakObjectRef dp_weak, Gtk.TextView tv, bool is_right) {
            var click = new Gtk.GestureClick ();
            click.set_button (0);
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            var tv_ref = new WeakObjectRef (tv);
            click.pressed.connect ((n_press, x, y) => {
                var d = dp_weak.get_obj () as DiffPanes;
                var t = tv_ref.get_obj () as Gtk.TextView;
                if (d != null && t != null) {
                    d.on_pane_pressed (t, is_right, x, y);
                }
            });
            tv.add_controller (click);
        }

        private void on_pane_pressed (Gtk.TextView tv, bool is_right, double x, double y) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            if (vm == null || vm.notice != null || vm.rows.size == 0 || (is_right && right_editing)) {
                return;
            }
            int bx, by;
            tv.window_to_buffer_coords (Gtk.TextWindowType.WIDGET, (int) x, (int) y, out bx, out by);
            Gtk.TextIter iter;
            int line_top;
            tv.get_line_at_y (out iter, by, out line_top);
            int row = iter.get_line ();
            if (vm.unified) {
                int r0, r1;
                if (!vm.row_range_for_unified_lines (row, row, out r0, out r1)) {
                    vm.select_block_at_row (-1);
                    return;
                }
                row = r0;
            }
            vm.select_block_at_row (row);
        }

        /* Index of the block whose discard badge is at (x, y) in the ribbon, or -1. */
        private int discard_badge_at (double x, double y) {
            if (right_editing) {
                return edit_badge_at (x, y);
            }
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (vm == null || !vm.can_revert_hunk || left == null || right == null || ribbon == null) {
                return -1;
            }
            double w = (double) ribbon.get_width ();
            for (int i = 0; i < vm.blocks.size; i++) {
                var b = vm.blocks.get (i);
                double lt, lb, rt, rb;
                line_span (left, ribbon, b.first_row, b.last_row, out lt, out lb);
                line_span (right, ribbon, b.first_row, b.last_row, out rt, out rb);
                if (lb < 0 && rb < 0) {
                    continue;
                }
                double bx, by, bs;
                Renderers.ribbon_discard_badge (w, lt, double.max (lt + 2.0, lb), rt, double.max (rt + 2.0, rb),
                                                b.kind == DiffRowKind.ADDED, out bx, out by, out bs);
                if (x >= bx - 2.0 && x <= bx + bs + 2.0 && y >= by - 2.0 && y <= by + bs + 2.0) {
                    return i;
                }
            }
            return -1;
        }

        private void set_hover_badge (int index) {
            if (hover_badge == index) {
                return;
            }
            hover_badge = index;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (ribbon != null) {
                ribbon.set_cursor_from_name (index >= 0 ? "pointer" : null);
                ribbon.queue_draw ();
            }
        }

        private string? ribbon_tooltip (double x, double y) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            if (vm == null) {
                return null;
            }
            if (right_editing) {
                int a = edit_badge_at (x, y);
                if (a < 0) {
                    return null;
                }
                return edit_anchors.get (a).left_text == ""
                    ? _("Remove these added lines in the editor (save to keep it, Ctrl+Z to undo)")
                    : _("Take the left side into the editor (save to keep it, Ctrl+Z to undo)");
            }
            int badge = discard_badge_at (x, y);
            if (badge >= 0) {
                return vm.blocks.get (badge).kind == DiffRowKind.ADDED
                    ? _("Delete these added lines from the working tree")
                    : _("Roll back this change to the index version");
            }
            // Unstaged diff: the markers are the ribbon's only action.
            if (vm.can_revert_hunk || block_at_ribbon_y (y) < 0) {
                return null;
            }
            if (vm.can_stage_hunk) {
                return _("Stage this change");
            }
            if (vm.can_unstage_hunk) {
                return _("Unstage this change");
            }
            return null;
        }

        private static async void ask_and_revert (Gtk.Window win, ChangesPanelViewModel vm, int first, int last) {
            int n = vm.count_changed_lines (first, last);
            if (n <= 0) {
                vm.refused ("Nothing to Discard", "No changed lines selected.");
                return;
            }
            string name = vm.file_path != "" ? GLib.Path.get_basename (vm.file_path) : "file";
            // Wording by what is affected: only added lines are deleted, only changed or removed
            // lines are rolled back to the index version, a mix is discarded.
            bool any_added = false, any_other = false;
            foreach (var b in vm.blocks) {
                if (b.last_row < first || b.first_row > last) {
                    continue;
                }
                if (b.kind == DiffRowKind.ADDED) {
                    any_added = true;
                } else {
                    any_other = true;
                }
            }
            string title, body, action;
            if (any_added && !any_other) {
                title = _("Delete Added Lines?");
                action = _("Delete");
                body = ngettext ("Delete %d added line from %s?", "Delete %d added lines from %s?", n)
                    .printf (n, name);
            } else if (any_other && !any_added) {
                title = _("Roll Back Changes?");
                action = _("Roll Back");
                body = vm.patch_source == PatchSource.HEAD_WORKTREE
                    ? ngettext ("Roll back %d changed line in %s to the HEAD version?",
                                "Roll back %d changed lines in %s to the HEAD version?", n).printf (n, name)
                    : ngettext ("Roll back %d changed line in %s to the index version?",
                                "Roll back %d changed lines in %s to the index version?", n).printf (n, name);
            } else {
                title = _("Discard Changes?");
                action = _("Discard");
                body = ngettext ("Discard %d changed line in %s from the working tree?",
                                 "Discard %d changed lines in %s from the working tree?", n)
                    .printf (n, name);
            }
            body += "\n\n" + _("This cannot be undone.");
            bool ok = yield Confirm.ask (win, title, body, action, _("Cancel"));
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
            AccessibilityHelper.mark_presentation (stripe, "Diff overview stripe");
            var vm_ref = new WeakObjectRef (vm);
            var view_ref = new WeakObjectRef (view);
            var owner_weak = view.get_data<WeakObjectRef> ("nogit-diff-panes-weak");
            var stripe_ref = new WeakObjectRef (stripe);
            if (owner_weak != null) {
                var owner = owner_weak.get_obj () as DiffPanes;
                if (owner != null) {
                    owner.stripe_refs.add (stripe_ref);
                }
            }
            stripe.set_draw_func ((da, cr, w, h) => {
                if (owner_weak != null) {
                    var owner = owner_weak.get_obj () as DiffPanes;
                    if (owner != null && owner.right_editing) {
                        return;
                    }
                }
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                var tv = view_ref.get_obj () as Gtk.TextView;
                var markers = new Gee.ArrayList<RibbonSpec> ();
                double t0 = 0.0;
                double t1 = 1.0;
                if (v != null && v.rows.size > 0) {
                    double n = v.rows.size;
                    // Laid out: place markers by the lines' real positions, which follows
                    // collapsed and revealed folds, wrapping and the unified layout alike.
                    double total_h = (tv != null && tv.get_mapped ()) ? content_height (tv) : 0.0;
                    foreach (var b in v.blocks) {
                        string kind = b.kind == DiffRowKind.ADDED ? "added" : (b.kind == DiffRowKind.REMOVED ? "removed" : "modified");
                        int first_line = b.first_row;
                        int last_line = b.last_row;
                        bool have_lines = true;
                        if (v.unified) {
                            have_lines = v.unified_line_range_for_rows (b.first_row, b.last_row,
                                                                        out first_line, out last_line);
                        }
                        double top = 0.0;
                        double bottom = 0.0;
                        if (total_h > 0.0 && have_lines && buffer_line_span (tv, first_line, last_line, out top, out bottom)) {
                            double span = double.max (1.0 / n, (bottom - top) / total_h);
                            markers.add (new RibbonSpec.marker (top / total_h, span, kind));
                        } else if (!v.unified && v.visible_folds.size > 0) {
                            double y0 = v.visible_fraction (b.first_row);
                            double y1 = v.visible_fraction (b.last_row + 1);
                            double span = double.max (1.0 / n, y1 - y0);
                            markers.add (new RibbonSpec.marker (y0, span, kind));
                        } else {
                            markers.add (new RibbonSpec.marker (b.first_row / n, (b.last_row - b.first_row + 1) / n, kind));
                        }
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
                if (!right_editing) {
                    right.get_buffer ().set_text ("", -1);
                }
            } else if (vm.unified) {
                Widgets.populate_unified_diff_view (left, vm.unified_text);
                if (!right_editing) {
                    right.get_buffer ().set_text ("", -1);
                }
            } else {
                var left_lines = new Gee.ArrayList<DiffTextLine> ();
                var right_lines = new Gee.ArrayList<DiffTextLine> ();
                foreach (var row in vm.rows) {
                    left_lines.add (side_line (row.left_no, row.left_text, row.kind, true));
                    right_lines.add (side_line (row.right_no, row.right_text, row.kind, false));
                }
                Widgets.populate_diff_side (left, left_lines, right_lines, false);
                validate_text_view (left);
                if (!right_editing) {
                    Widgets.populate_diff_side (right, right_lines, left_lines, true);
                    validate_text_view (right);
                }
            }
            refresh_folds (vm, left, right);
            // Stripes too: a Unified / Side-by-side switch re-renders without diff_changed.
            redraw_decorations ();
            sync_rich_bar (vm);
            if (right_editing) {
                schedule_rebuild_anchors ();
            }
        }

        /* Assumes plain-text diff buffers without child anchors or embedded images. */
        private static void on_copy_clipboard (Gtk.TextView tv) {
            var buf = tv.get_buffer ();
            Gtk.TextIter start, end;
            if (!buf.get_selection_bounds (out start, out end)) {
                return;
            }
            string text = buf.get_slice (start, end, true);
            tv.get_clipboard ().set_text (text);
            GLib.Signal.stop_emission_by_name (tv, "copy-clipboard");
        }

        private void clear_all_folds () {
            clear_fold_bars ();
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (left != null) {
                clear_fold_tags (left.get_buffer ());
            }
            if (right != null) {
                clear_fold_tags (right.get_buffer ());
            }
        }

        private void clear_fold_bars () {
            if (reposition_idle_id != 0) {
                GLib.Source.remove (reposition_idle_id);
                reposition_idle_id = 0;
            }
            var left = left_ref.get () as Gtk.TextView;
            foreach (var rec in fold_bars) {
                rec.bar.set_visible (false);
                var view = rec.view_ref.get () as Gtk.TextView;
                if (view != null && view == left) {
                    left_bar_pool.add (rec.bar);
                } else if (view != null) {
                    right_bar_pool.add (rec.bar);
                }
            }
            fold_bars.clear ();
        }

        private static void clear_fold_tags (Gtk.TextBuffer buf) {
            var table = buf.get_tag_table ();
            Gtk.TextIter s, e;
            buf.get_bounds (out s, out e);
            var hidden = table.lookup ("fold-hidden");
            if (hidden != null) {
                buf.remove_tag (hidden, s, e);
            }
            var above = table.lookup ("fold-gap-above");
            if (above != null) {
                buf.remove_tag (above, s, e);
            }
            var below = table.lookup ("fold-gap-below");
            if (below != null) {
                buf.remove_tag (below, s, e);
            }
        }

        private void refresh_folds (ChangesPanelViewModel vm, Gtk.TextView left, Gtk.TextView right) {
            clear_fold_bars ();
            clear_fold_tags (left.get_buffer ());
            if (!right_editing) {
                clear_fold_tags (right.get_buffer ());
            }
            if (right_editing || vm.notice != null || !vm.compact) {
                return;
            }
            // The view model keeps which lines the user revealed (by line number, shared by both
            // modes); these are the runs still collapsed.
            var active_folds = vm.unified ? vm.visible_unified_folds : vm.visible_folds;
            if (active_folds.size == 0) {
                return;
            }
            apply_folds_to_view (left, active_folds);
            if (!vm.unified) {
                apply_folds_to_view (right, active_folds);
            }
            schedule_reposition_folds ();
        }

        private void reapply_current_folds () {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (vm == null || left == null || right == null) {
                return;
            }
            refresh_folds (vm, left, right);
            redraw_decorations ();
        }

        private void on_fold_bar_reveal (DiffFoldBar bar, FoldReveal how) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            if (vm != null) {
                // Emits folds_changed, which re-applies the folds.
                vm.reveal_fold (vm.unified, bar.fold_index, how);
            }
        }

        private void apply_folds_to_view (Gtk.TextView view, Gee.List<DiffFold> folds) {
            var buf = view.get_buffer ();
            Widgets.ensure_fold_tags (buf);
            var table = buf.get_tag_table ();
            var hidden_tag = table.lookup ("fold-hidden");
            var gap_above = table.lookup ("fold-gap-above");
            var gap_below = table.lookup ("fold-gap-below");
            int line_count = buf.get_line_count ();
            var dp_weak = new WeakObjectRef (this);

            for (int fi = 0; fi < folds.size; fi++) {
                var f = folds.get (fi);
                int eff_first = f.first_row;
                int eff_last = f.last_row;
                if (eff_first > eff_last || eff_first >= line_count) {
                    continue;
                }
                eff_last = int.min (eff_last, line_count - 1);
                int hidden_count = eff_last - eff_first + 1;

                Gtk.TextIter s_iter, e_iter;
                buf.get_iter_at_line (out s_iter, eff_first);
                if (eff_last + 1 < line_count) {
                    buf.get_iter_at_line (out e_iter, eff_last + 1);
                } else {
                    buf.get_end_iter (out e_iter);
                }
                buf.apply_tag (hidden_tag, s_iter, e_iter);

                int gap_line = -1;
                bool below = false;
                if (eff_last + 1 < line_count) {
                    gap_line = eff_last + 1;
                    Gtk.TextIter g_start, g_end;
                    buf.get_iter_at_line (out g_start, gap_line);
                    g_end = g_start;
                    g_end.forward_to_line_end ();
                    buf.apply_tag (gap_above, g_start, g_end);
                } else if (eff_first > 0) {
                    gap_line = eff_first - 1;
                    below = true;
                    Gtk.TextIter g_start, g_end;
                    buf.get_iter_at_line (out g_start, gap_line);
                    g_end = g_start;
                    g_end.forward_to_line_end ();
                    buf.apply_tag (gap_below, g_start, g_end);
                }
                if (gap_line < 0) {
                    continue;
                }

                var left_view = left_ref.get () as Gtk.TextView;
                var pool = (view == left_view) ? left_bar_pool : right_bar_pool;
                DiffFoldBar bar;
                bool from_pool = pool.size > 0;
                if (from_pool) {
                    bar = pool.remove_at (pool.size - 1);
                    bar.update_count (hidden_count);
                    bar.fold_index = fi;
                    bar.set_visible (true);
                } else {
                    bar = new DiffFoldBar (hidden_count);
                    bar.fold_index = fi;
                    var bar_weak = new WeakObjectRef (bar);
                    bar.reveal_above.connect (() => {
                        var d = dp_weak.get_obj () as DiffPanes;
                        var b = bar_weak.get_obj () as DiffFoldBar;
                        if (d != null && b != null) {
                            d.on_fold_bar_reveal (b, FoldReveal.TOP);
                        }
                    });
                    bar.reveal_below.connect (() => {
                        var d = dp_weak.get_obj () as DiffPanes;
                        var b = bar_weak.get_obj () as DiffFoldBar;
                        if (d != null && b != null) {
                            d.on_fold_bar_reveal (b, FoldReveal.BOTTOM);
                        }
                    });
                    bar.expand_all.connect (() => {
                        var d = dp_weak.get_obj () as DiffPanes;
                        var b = bar_weak.get_obj () as DiffFoldBar;
                        if (d != null && b != null) {
                            d.on_fold_bar_reveal (b, FoldReveal.ALL);
                        }
                    });
                }

                Gtk.TextIter g_iter;
                buf.get_iter_at_line (out g_iter, gap_line);
                int y, h;
                view.get_line_yrange (g_iter, out y, out h);
                int bar_y = below ? (y + h - DiffFoldBar.HEIGHT) : y;
                int bar_x, bar_w;
                viewport_x_and_width (view, out bar_x, out bar_w);
                if (bar_w > 0) {
                    bar.set_size_request (bar_w, DiffFoldBar.HEIGHT);
                }
                if (from_pool) {
                    view.move_overlay (bar, bar_x, bar_y);
                } else {
                    view.add_overlay (bar, bar_x, bar_y);
                }
                fold_bars.add (new FoldOverlayRec (bar, view, gap_line, below));
            }
        }

        private static void viewport_x_and_width (Gtk.TextView view, out int x, out int width) {
            x = 0;
            width = view.get_width ();
            var sw = view.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            if (sw != null) {
                var hadj = sw.get_hadjustment ();
                x = (int) hadj.get_value ();
                int page = (int) hadj.get_page_size ();
                if (page > 0) {
                    width = page;
                }
            }
        }

        private void schedule_reposition_folds () {
            if (reposition_idle_id != 0) {
                return;
            }
            var dp_weak = new WeakObjectRef (this);
            reposition_idle_id = GLib.Idle.add (() => {
                var d = dp_weak.get_obj () as DiffPanes;
                if (d != null) {
                    d.reposition_idle_id = 0;
                    d.reposition_fold_bars ();
                }
                return false;
            });
        }

        private void reposition_fold_bars () {
            foreach (var rec in fold_bars) {
                var view = rec.view_ref.get () as Gtk.TextView;
                if (view == null || !rec.bar.is_ancestor (view)) {
                    continue;
                }
                Gtk.TextIter g_iter;
                view.get_buffer ().get_iter_at_line (out g_iter, rec.gap_line);
                int y, h;
                view.get_line_yrange (g_iter, out y, out h);
                int bar_y = rec.below ? (y + h - DiffFoldBar.HEIGHT) : y;
                int bar_x, bar_w;
                viewport_x_and_width (view, out bar_x, out bar_w);
                if (bar_w > 0) {
                    rec.bar.set_size_request (bar_w, DiffFoldBar.HEIGHT);
                }
                view.move_overlay (rec.bar, bar_x, bar_y);
            }
            redraw_decorations ();
        }

        private static void attach_rich_bar (DiffPanes dp, Gtk.TextView left, ChangesPanelViewModel vm) {
            var left_sw = left.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.Widget;
            var diff_row = left_sw != null ? left_sw.get_parent () : null;
            var pane_vbox = (diff_row != null) ? (diff_row.get_parent () as Gtk.Box) : null;
            if (pane_vbox == null || diff_row == null) {
                return;
            }
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            box.set_margin_start (8);
            box.set_margin_end (8);
            box.set_margin_top (6);
            box.set_margin_bottom (6);
            box.set_visible (false);

            var pic = new Gtk.Picture ();
            pic.set_can_shrink (true);
            pic.set_content_fit (Gtk.ContentFit.CONTAIN);
            pic.set_size_request (-1, 180);
            pic.set_visible (false);
            pic.update_property (Gtk.AccessibleProperty.LABEL, "Image preview");
            box.append (pic);

            var large_lbl = Widgets.make_label ("", "sg-secondary", 0.0f, true, Pango.EllipsizeMode.END);
            large_lbl.set_visible (false);
            box.append (large_lbl);

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var show_btn = new Gtk.Button.with_label (_("Show Anyway"));
            show_btn.set_tooltip_text (_("Load full diff off-thread for this file"));
            show_btn.set_visible (false);
            var vm_ref = new WeakObjectRef (vm);
            show_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                if (v != null) {
                    v.show_anyway ();
                }
            });
            btn_row.append (show_btn);

            var cmp_btn = new Gtk.Button.with_label (_("Open in Compare…"));
            cmp_btn.set_tooltip_text (_("Open this file in the Compare editor"));
            cmp_btn.set_visible (false);
            var left_ref_btn = new WeakObjectRef (left);
            cmp_btn.clicked.connect (() => {
                var w_tv = left_ref_btn.get_obj () as Gtk.Widget;
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                var win = w_tv != null ? (w_tv.get_root () as Gtk.Window) : null;
                if (win != null && v != null) {
                    var t = v.current_file_target ();
                    if (t != null) {
                        ToolActions.open (win, "compare", t);
                    }
                }
            });
            btn_row.append (cmp_btn);

            var cancel_btn = new Gtk.Button.with_label (_("Cancel"));
            cancel_btn.set_tooltip_text (_("Cancel loading this diff"));
            cancel_btn.set_visible (false);
            cancel_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                if (v != null) {
                    v.cancel_load ();
                }
            });
            btn_row.append (cancel_btn);
            box.append (btn_row);

            pane_vbox.insert_child_after (box, diff_row.get_prev_sibling ());
            dp.rich_box_ref = GLib.WeakRef (box);
            dp.diff_row_ref = GLib.WeakRef (diff_row);
            dp.preview_pic_ref = GLib.WeakRef (pic);
            dp.large_lbl_ref = GLib.WeakRef (large_lbl);
            dp.show_anyway_btn_ref = GLib.WeakRef (show_btn);
            dp.open_compare_btn_ref = GLib.WeakRef (cmp_btn);
            dp.cancel_btn_ref = GLib.WeakRef (cancel_btn);

            var sub_card = new SubmoduleChangeCard (left);
            sub_card.set_visible (false);
            box.append (sub_card);
            dp.sub_card_ref = GLib.WeakRef (sub_card);

            var dp_ref = new WeakObjectRef (dp);
            vm.notify["busy"].connect (() => {
                var d = dp_ref.get_obj () as DiffPanes;
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                if (d != null && v != null) {
                    d.sync_rich_bar (v);
                }
            });
            vm.notify["submodule-change"].connect (() => {
                var d = dp_ref.get_obj () as DiffPanes;
                var v = vm_ref.get_obj () as ChangesPanelViewModel;
                if (d != null && v != null) {
                    d.sync_rich_bar (v);
                }
            });
        }

        private void sync_rich_bar (ChangesPanelViewModel vm) {
            var box = rich_box_ref.get () as Gtk.Box;
            var diff_row = diff_row_ref.get () as Gtk.Widget;
            var sub_card = sub_card_ref.get () as SubmoduleChangeCard;
            var pic = preview_pic_ref.get () as Gtk.Picture;
            var large_lbl = large_lbl_ref.get () as Gtk.Label;
            var show_btn = show_anyway_btn_ref.get () as Gtk.Button;
            var cmp_btn = open_compare_btn_ref.get () as Gtk.Button;
            var cancel_btn = cancel_btn_ref.get () as Gtk.Button;
            if (box == null) {
                return;
            }
            bool has_sub = vm.submodule_change != null;
            if (diff_row != null) {
                diff_row.set_visible (!has_sub);
            }
            if (sub_card != null) {
                sub_card.bind_vm (vm.submodule_change);
                sub_card.set_visible (has_sub);
            }
            if (has_sub) {
                if (pic != null) pic.set_visible (false);
                if (large_lbl != null) large_lbl.set_visible (false);
                if (show_btn != null) show_btn.set_visible (false);
                if (cmp_btn != null) cmp_btn.set_visible (false);
                if (cancel_btn != null) cancel_btn.set_visible (false);
                box.set_visible (true);
                return;
            }
            bool has_img = false;
            if (pic != null) {
                if (vm.image_preview_bytes != null) {
                    try {
                        var tex = Gdk.Texture.from_bytes (vm.image_preview_bytes);
                        pic.set_paintable (tex);
                        has_img = true;
                    } catch (GLib.Error e) {
                        pic.set_paintable (null);
                    }
                } else {
                    pic.set_paintable (null);
                }
                pic.set_visible (has_img);
            }
            bool show_act = vm.large_file_can_show_anyway && !vm.busy;
            bool cmp_act = vm.large_file_can_open_compare && !vm.busy;
            bool cancel_act = vm.busy;
            bool has_notice = vm.large_file_notice != null && vm.large_file_notice != "";
            if (large_lbl != null) {
                large_lbl.set_label (vm.large_file_notice ?? "");
                large_lbl.set_visible (has_notice);
            }
            if (show_btn != null) show_btn.set_visible (show_act);
            if (cmp_btn != null) cmp_btn.set_visible (cmp_act);
            if (cancel_btn != null) cancel_btn.set_visible (cancel_act);
            box.set_visible (has_img || has_notice || show_act || cmp_act || cancel_act);
        }

        private class SubmoduleChangeCard : Gtk.Box {
            private GLib.WeakRef host_ref;
            private SubmoduleChangeViewModel? current_vm = null;
            private ulong updated_sig = 0;

            private Gtk.Label header_lbl;
            private Gtk.Label detail_lbl;
            private Gtk.Label hint_lbl;
            private Gtk.Button open_btn;
            private Gtk.Button init_btn;
            private Gtk.Button update_btn;
            private Gtk.Button fetch_btn;
            private Gtk.Button copy_btn;
            private Gtk.Box brings_section;
            private Gtk.Label brings_title;
            private Gtk.ListBox brings_list;
            private Gtk.Label brings_more;
            private Gtk.Box drops_section;
            private Gtk.Label drops_title;
            private Gtk.ListBox drops_list;
            private Gtk.Label drops_more;

            public SubmoduleChangeCard (Gtk.Widget host) {
                Object (orientation: Gtk.Orientation.VERTICAL, spacing: 10);
                host_ref = GLib.WeakRef (host);
                set_margin_start (8);
                set_margin_end (8);
                set_margin_top (8);
                set_margin_bottom (8);

                var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var icon = new Gtk.Image.from_icon_name ("sg-submodule-symbolic");
                icon.set_pixel_size (16);
                top.append (icon);
                header_lbl = Widgets.make_label ("", "heading", 0.0f, true, Pango.EllipsizeMode.END);
                top.append (header_lbl);
                append (top);

                detail_lbl = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.END);
                append (detail_lbl);

                hint_lbl = Widgets.make_label ("", "sg-secondary", 0.0f, true);
                hint_lbl.set_wrap (true);
                hint_lbl.set_visible (false);
                append (hint_lbl);

                var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                open_btn = new Gtk.Button.with_label (_("Open Submodule"));
                open_btn.set_tooltip_text (_("Open this submodule repository in a window"));
                open_btn.clicked.connect (on_open_clicked);
                btn_row.append (open_btn);

                init_btn = new Gtk.Button.with_label (_("Initialise"));
                init_btn.set_tooltip_text (_("Initialise and check out the recorded commit (`git submodule update --init`)"));
                init_btn.clicked.connect (on_init_clicked);
                btn_row.append (init_btn);

                update_btn = new Gtk.Button.with_label (_("Update to Recorded Commit"));
                update_btn.set_tooltip_text (_("Check out the commit recorded by the parent repository"));
                update_btn.clicked.connect (on_update_clicked);
                btn_row.append (update_btn);

                fetch_btn = new Gtk.Button.with_label (_("Fetch in Submodule"));
                fetch_btn.set_tooltip_text (_("Fetch remotes in the submodule so commit history is available locally"));
                fetch_btn.clicked.connect (on_fetch_clicked);
                btn_row.append (fetch_btn);

                copy_btn = new Gtk.Button.with_label (_("Copy Commit Range"));
                copy_btn.set_tooltip_text (_("Copy submodule commit ID or range to the clipboard"));
                copy_btn.clicked.connect (on_copy_clicked);
                btn_row.append (copy_btn);
                append (btn_row);

                brings_section = build_commit_section (out brings_title, out brings_list, out brings_more);
                append (brings_section);
                drops_section = build_commit_section (out drops_title, out drops_list, out drops_more);
                append (drops_section);
            }

            private static Gtk.Box build_commit_section (
                out Gtk.Label title_lbl,
                out Gtk.ListBox list,
                out Gtk.Label more_lbl
            ) {
                var sec = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
                sec.set_visible (false);
                title_lbl = Widgets.make_label ("", "sg-section-label", 0.0f, true);
                sec.append (title_lbl);

                var sw = new Gtk.ScrolledWindow ();
                sw.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
                sw.set_max_content_height (180);
                sw.set_propagate_natural_height (true);
                list = new Gtk.ListBox ();
                list.set_selection_mode (Gtk.SelectionMode.NONE);
                list.add_css_class ("boxed-list");
                sw.set_child (list);
                sec.append (sw);

                more_lbl = Widgets.make_label ("", "sg-muted", 0.0f, true);
                more_lbl.set_visible (false);
                sec.append (more_lbl);
                return sec;
            }

            public void bind_vm (SubmoduleChangeViewModel? vm) {
                if (current_vm == vm) {
                    refresh ();
                    return;
                }
                if (current_vm != null && updated_sig != 0) {
                    current_vm.disconnect (updated_sig);
                    updated_sig = 0;
                }
                current_vm = vm;
                if (current_vm != null) {
                    var self_ref = new WeakObjectRef (this);
                    updated_sig = current_vm.updated.connect (() => {
                        var s = self_ref.get_obj () as SubmoduleChangeCard;
                        if (s != null) {
                            s.refresh ();
                        }
                    });
                }
                refresh ();
            }

            private void refresh () {
                var vm = current_vm;
                if (vm == null) {
                    return;
                }
                header_lbl.set_label (vm.header_text);
                detail_lbl.set_label (vm.detail_text);
                detail_lbl.set_visible (vm.detail_text != "");
                if (vm.missing_hint != null && vm.missing_hint != "") {
                    hint_lbl.set_label (vm.missing_hint);
                    hint_lbl.set_visible (true);
                } else {
                    hint_lbl.set_visible (false);
                }

                open_btn.set_visible (vm.can_open);
                init_btn.set_visible (vm.can_initialise);
                update_btn.set_visible (vm.can_update_to_recorded);
                fetch_btn.set_visible (vm.can_fetch);
                copy_btn.set_visible (vm.range_spec != "");

                bind_commit_list (
                    brings_section,
                    brings_title,
                    brings_list,
                    brings_more,
                    vm.brings_in,
                    vm.brings_in_count,
                    vm.brings_in_capped,
                    _("Brings in")
                );
                bind_commit_list (
                    drops_section,
                    drops_title,
                    drops_list,
                    drops_more,
                    vm.drops,
                    vm.drops_count,
                    vm.drops_capped,
                    _("Drops")
                );
            }

            private static void bind_commit_list (
                Gtk.Box section,
                Gtk.Label title_lbl,
                Gtk.ListBox list,
                Gtk.Label more_lbl,
                GLib.ListStore store,
                int count,
                bool capped,
                string verb
            ) {
                if (count == 0) {
                    list.bind_model (null, null);
                    section.set_visible (false);
                    return;
                }
                title_lbl.set_label (capped ? "%s (100+)".printf (verb) : "%s (%d)".printf (verb, count));
                list.bind_model (store, (obj) => {
                    var cr = (SubmoduleCommitRow) obj;
                    var row = new Gtk.ListBoxRow ();
                    var h = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    h.set_margin_start (6);
                    h.set_margin_end (6);
                    h.set_margin_top (3);
                    h.set_margin_bottom (3);
                    var oid_lbl = Widgets.make_label (cr.short_id, "sg-mono");
                    oid_lbl.set_width_chars (8);
                    h.append (oid_lbl);
                    var subj_lbl = Widgets.make_label (cr.subject, null, 0.0f, true, Pango.EllipsizeMode.END);
                    h.append (subj_lbl);
                    var meta_lbl = Widgets.make_label (cr.author_date, "sg-muted", 1.0f, false, Pango.EllipsizeMode.END);
                    h.append (meta_lbl);
                    row.set_child (h);
                    return row;
                });
                more_lbl.set_visible (capped);
                if (capped) {
                    more_lbl.set_label (_("+ more commits beyond the first 100"));
                }
                section.set_visible (true);
            }

            private Gtk.Window? parent_window () {
                var h = host_ref.get () as Gtk.Widget;
                return h != null ? (h.get_root () as Gtk.Window) : null;
            }

            private void on_open_clicked () {
                if (current_vm == null || current_vm.submodule_worktree_path == null) {
                    return;
                }
                var win = parent_window ();
                var view = win != null ? View.for_window (win) : null;
                ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
                if (win == null || nav == null) {
                    return;
                }
                string sid = (view != null && view.screen_id != "") ? view.screen_id : "working_tree_window";
                nav.open_repository_window.begin (
                    sid,
                    GLib.File.new_for_path (current_vm.submodule_worktree_path),
                    win.get_application (),
                    (o, r) => {
                        try {
                            var w = nav.open_repository_window.end (r);
                            w.present ();
                        } catch (GLib.Error e) {
                        }
                    }
                );
            }

            private void on_init_clicked () {
                if (current_vm != null && current_vm.session.operations != null) {
                    current_vm.init_submodule.begin ();
                }
            }

            private void on_update_clicked () {
                if (current_vm == null || current_vm.session.operations == null) {
                    return;
                }
                var vm = current_vm;
                var win = parent_window ();
                update_guarded.begin (win, vm);
            }

            private static async void update_guarded (Gtk.Window? win, SubmoduleChangeViewModel vm) {
                var view = win != null ? View.for_window (win) : null;
                var srv = view != null && view.context != null ? view.context.services : null;
                var req = new SubmoduleUpdateRequest () {
                    paths = { vm.path },
                    init = false,
                    recursive = true,
                    mode = SubmoduleUpdateMode.RECORDED
                };
                yield SubmoduleActions.update_with_guard (win, srv, vm.session, req);
            }

            private void on_fetch_clicked () {
                if (current_vm == null || current_vm.submodule_worktree_path == null) {
                    return;
                }
                var sm_path = current_vm.submodule_worktree_path;
                var vm = current_vm;
                var services = (parent_window () != null && View.for_window (parent_window ()) != null)
                    ? View.for_window (parent_window ()).context.services
                    : null;
                if (services != null) {
                    fetch_submodule_async.begin (services, vm, sm_path);
                }
            }

            private static async void fetch_submodule_async (
                NoGit.Services.AppServices services,
                SubmoduleChangeViewModel vm,
                string sm_path
            ) {
                try {
                    var sub_session = yield services.open_repository (GLib.File.new_for_path (sm_path));
                    if (sub_session.operations != null) {
                        yield sub_session.operations.fetch (new NoGit.Git.FetchRequest ());
                    }
                    yield vm.session.refresh_now (NoGit.Services.RefreshScope.SUBMODULES);
                } catch (GLib.Error e) {
                }
            }

            private void on_copy_clicked () {
                if (current_vm == null || current_vm.range_spec == "") {
                    return;
                }
                var disp = Gdk.Display.get_default ();
                if (disp != null) {
                    disp.get_clipboard ().set_text (current_vm.range_spec);
                }
            }
        }

        private void sync_vadj (Gtk.Adjustment src, Gtk.Adjustment dst, bool proportional) {
            sync_adjustments_guarded (src, dst, proportional, ref syncing_scroll);
        }

        internal static void sync_adjustments_guarded (
            Gtk.Adjustment src,
            Gtk.Adjustment dst,
            bool proportional,
            ref bool syncing_guard
        ) {
            if (syncing_guard) {
                return;
            }
            syncing_guard = true;
            double src_lo = src.get_lower ();
            double dst_lo = dst.get_lower ();
            double src_span = double.max (0.0, src.get_upper () - src.get_page_size () - src_lo);
            double dst_span = double.max (0.0, dst.get_upper () - dst.get_page_size () - dst_lo);
            if (proportional) {
                if (src_span > 0.0 && dst_span > 0.0) {
                    double frac = ((src.get_value () - src_lo) / src_span).clamp (0.0, 1.0);
                    dst.set_value (dst_lo + frac * dst_span);
                }
            } else {
                dst.set_value ((src.get_value () - src_lo).clamp (0.0, dst_span) + dst_lo);
            }
            syncing_guard = false;
        }

        /* Pre-validates line layout outside snapshot so draw_func never triggers queue_resize mid-paint. */
        internal static void validate_text_view (Gtk.TextView? view) {
            if (view == null || !view.get_realized () || view.get_width () <= 0) {
                return;
            }
            Gtk.TextIter end;
            view.get_buffer ().get_end_iter (out end);
            Gdk.Rectangle rect;
            view.get_iter_location (end, out rect);
        }

        private class FrameTextPrevalidator : GLib.Object {
            public Gee.ArrayList<WeakObjectRef> view_refs = new Gee.ArrayList<WeakObjectRef> ();
            public WeakObjectRef? clock_ref = null;
            public ulong update_sig = 0;
            public ulong layout_sig = 0;

            private void validate_all () {
                foreach (var r in view_refs) {
                    validate_text_view (r.get_obj () as Gtk.TextView);
                }
            }

            public void attach_clock (Gtk.Widget host) {
                detach_clock ();
                var nat = host.get_native ();
                var surf = nat != null ? nat.get_surface () : null;
                var clock = surf != null ? surf.get_frame_clock () : null;
                if (clock == null) {
                    return;
                }
                clock_ref = new WeakObjectRef (clock);
                var self_ref = new WeakObjectRef (this);
                // Connect after host.map so we run strictly after GTK's own update CSS restyle,
                // allowing any resulting queue_resize to trigger PHASE_LAYOUT before PHASE_PAINT.
                update_sig = clock.update.connect_after (() => {
                    var p = self_ref.get_obj () as FrameTextPrevalidator;
                    if (p != null) {
                        p.validate_all ();
                    }
                });
                layout_sig = clock.layout.connect (() => {
                    var p = self_ref.get_obj () as FrameTextPrevalidator;
                    if (p != null) {
                        p.validate_all ();
                    }
                });
            }

            public void detach_clock () {
                if (clock_ref != null) {
                    var clk = clock_ref.get_obj () as Gdk.FrameClock;
                    if (clk != null) {
                        if (update_sig != 0) {
                            clk.disconnect (update_sig);
                        }
                        if (layout_sig != 0) {
                            clk.disconnect (layout_sig);
                        }
                    }
                }
                update_sig = 0;
                layout_sig = 0;
                clock_ref = null;
            }
        }

        /**
         * Re-validates TextView layouts right after GdkFrameClock::update (CSS style/state pass)
         * and before LAYOUT/PAINT so :backdrop style changes cannot queue a resize mid-snapshot.
         */
        internal static void prevalidate_on_frame (Gtk.Widget host, Gtk.TextView[] views) {
            var pv = new FrameTextPrevalidator ();
            foreach (var v in views) {
                pv.view_refs.add (new WeakObjectRef (v));
            }
            host.set_data<FrameTextPrevalidator> ("nogit-frame-text-preval", pv);
            var pv_ref = new WeakObjectRef (pv);
            var host_ref = new WeakObjectRef (host);
            host.map.connect_after (() => {
                var p = pv_ref.get_obj () as FrameTextPrevalidator;
                var h = host_ref.get_obj () as Gtk.Widget;
                if (p != null && h != null) {
                    p.attach_clock (h);
                }
            });
            host.unmap.connect (() => {
                var p = pv_ref.get_obj () as FrameTextPrevalidator;
                if (p != null) {
                    p.detach_clock ();
                }
            });
            host.unrealize.connect (() => {
                var p = pv_ref.get_obj () as FrameTextPrevalidator;
                if (p != null) {
                    p.detach_clock ();
                }
            });
            host.destroy.connect (() => {
                var p = pv_ref.get_obj () as FrameTextPrevalidator;
                if (p != null) {
                    p.detach_clock ();
                }
            });
            if (host.get_mapped ()) {
                pv.attach_clock (host);
            }
        }

        /* Display line for one side, in the form Widgets.populate_diff_side understands. */
        private static DiffTextLine side_line (int number, string? text, DiffRowKind kind, bool left) {
            if (text == null) {
                return new DiffTextLine (0, "empty", "");
            }
            string style;
            switch (kind) {
                case DiffRowKind.MODIFIED: style = "modified"; break;
                case DiffRowKind.ADDED: style = "added"; break;
                case DiffRowKind.REMOVED: style = "removed"; break;
                default: style = "normal"; break;
            }
            return new DiffTextLine (number, style, text);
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

        private void redraw_decorations () {
            redraw_ribbons ();
            foreach (var sr in stripe_refs) {
                var st = sr.get_obj () as Gtk.Widget;
                if (st != null) {
                    st.queue_draw ();
                }
            }
        }

        // ---- Taking the left side into the editor (right pane edited) ---------------------------

        private void schedule_rebuild_anchors () {
            if (anchor_idle_id != 0) {
                return;
            }
            var self_ref = new WeakObjectRef (this);
            anchor_idle_id = GLib.Idle.add (() => {
                var d = self_ref.get_obj () as DiffPanes;
                if (d != null) {
                    d.anchor_idle_id = 0;
                    d.rebuild_edit_anchors ();
                }
                return GLib.Source.REMOVE;
            });
        }

        private void clear_edit_anchors () {
            var right = right_ref.get () as Gtk.TextView;
            if (right != null) {
                var buf = right.get_buffer ();
                foreach (var a in edit_anchors) {
                    if (!a.start.get_deleted ()) {
                        buf.delete_mark (a.start);
                    }
                    if (!a.end.get_deleted ()) {
                        buf.delete_mark (a.end);
                    }
                }
            }
            edit_anchors.clear ();
        }

        /*
         * Diffs the left side against the editor's current text and pins every resulting change
         * block to the editor, so the ribbons, the take-left markers and the highlights follow
         * the typing. The editor lines of each block are highlighted (added or modified, with a
         * character diff for line-for-line edits) and the left pane's rows are tagged to match.
         * Runs when editing starts, after each diff reload and shortly after every edit.
         */
        private void rebuild_edit_anchors () {
            clear_edit_anchors ();
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            if (right != null && right_editing) {
                clear_live_tags (right.get_buffer (), false);
            }
            if (!right_editing || vm == null || left == null || right == null || vm.notice != null
                || vm.unified) {
                redraw_ribbons ();
                return;
            }
            var buf = right.get_buffer ();
            int n_rows = vm.rows.size;

            // The left side's lines, and the left-pane row each one is shown on.
            var base_lines = new Gee.ArrayList<string> ();
            var row_of_base = new Gee.ArrayList<int> ();
            for (int r = 0; r < n_rows; r++) {
                var lt = vm.rows.get (r).left_text;
                if (lt != null) {
                    base_lines.add (lt);
                    row_of_base.add (r);
                }
            }
            int n_base = base_lines.size;

            Gtk.TextIter bs, be;
            buf.get_bounds (out bs, out be);
            string actual = buf.get_text (bs, be, false);
            var ed_lines = new Gee.ArrayList<string> ();
            if (actual != "") {
                foreach (string ln in actual.split ("\n")) {
                    ed_lines.add (ln);
                }
                if (actual.has_suffix ("\n")) {
                    ed_lines.remove_at (ed_lines.size - 1);
                }
            }
            bool no_eol = actual != "" && !actual.has_suffix ("\n");   // last line has no newline
            int n_lines = ed_lines.size;

            Gee.ArrayList<LineDiffHunk>? hunks;
            if (vm.ignore_whitespace) {
                // As the loaded diff (git diff -w): lines that differ only in whitespace match.
                hunks = LineDiff.diff (without_whitespace (base_lines), without_whitespace (ed_lines));
            } else {
                hunks = LineDiff.diff (base_lines, ed_lines);
            }
            clear_live_tags (left.get_buffer (), true);
            if (hunks == null) {
                // Too different to diff interactively: no highlights or markers.
                redraw_ribbons ();
                return;
            }
            var rtags = Widgets.ensure_diff_tags (buf);
            var lbuf = left.get_buffer ();
            var ltags = Widgets.ensure_diff_tags (lbuf);

            foreach (var h in hunks) {
                string kind = h.a_start == h.a_end ? "added" : (h.b_start == h.b_end ? "removed" : "modified");

                // Left-pane rows: the block's own lines, or for pure insertions the blank filler
                // rows already shown there (none: an empty span on the next row).
                int first_row, last_row;
                if (h.a_end > h.a_start) {
                    first_row = row_of_base.get (h.a_start);
                    last_row = row_of_base.get (h.a_end - 1);
                } else {
                    int prev_row = h.a_start > 0 ? row_of_base.get (h.a_start - 1) : -1;
                    int next_row = h.a_start < n_base ? row_of_base.get (h.a_start) : n_rows;
                    if (next_row - prev_row > 1) {
                        first_row = prev_row + 1;
                        last_row = next_row - 1;
                    } else {
                        first_row = next_row;
                        last_row = next_row - 1;
                    }
                }

                var left_sb = new GLib.StringBuilder ();
                for (int i = h.a_start; i < h.a_end; i++) {
                    left_sb.append (base_lines.get (i));
                    left_sb.append_c ('\n');
                }
                int start = h.b_start;
                int end = h.b_end;
                string left_text = left_sb.str;
                if (no_eol && end >= n_lines && left_text.has_suffix ("\n")) {
                    // At the end of a file without a final newline.
                    left_text = left_text.substring (0, left_text.length - 1);
                    if (start == end && start >= n_lines && n_lines > 0) {
                        left_text = "\n" + left_text;
                    }
                }
                Gtk.TextIter s_it, e_it;
                buf.get_iter_at_line (out s_it, start);
                buf.get_iter_at_line (out e_it, end);
                if (end >= n_lines) {
                    buf.get_end_iter (out e_it);
                }
                if (start >= n_lines) {
                    buf.get_end_iter (out s_it);
                }
                var a = new EditAnchor ();
                a.start = buf.create_mark (null, s_it, true);
                a.end = buf.create_mark (null, e_it, false);
                a.original = buf.get_text (s_it, e_it, false);
                a.left_text = left_text;
                a.first_row = first_row;
                a.last_row = last_row;
                a.kind = kind;
                edit_anchors.add (a);

                // Highlights. A line-for-line edit also marks the changed characters.
                bool pairwise = kind == "modified" && (h.a_end - h.a_start) == (h.b_end - h.b_start)
                                && (h.b_end - h.b_start) <= 200;
                if (end > start) {
                    buf.apply_tag (rtags.get (kind == "added" ? "diff-added" : "diff-modified"), s_it, e_it);
                    if (pairwise) {
                        for (int i = 0; i < h.b_end - h.b_start; i++) {
                            Gtk.TextIter ls;
                            buf.get_iter_at_line (out ls, start + i);
                            Widgets.apply_inline_diff_tags (buf, rtags.get ("diff-modified-inline"),
                                                            ls.get_offset (), ed_lines.get (start + i),
                                                            base_lines.get (h.a_start + i));
                        }
                    }
                }
                for (int i = h.a_start; i < h.a_end; i++) {
                    Gtk.TextIter ls, le;
                    lbuf.get_iter_at_line (out ls, row_of_base.get (i));
                    le = ls;
                    if (!le.ends_line ()) {
                        le.forward_to_line_end ();
                    }
                    lbuf.apply_tag (ltags.get (kind == "removed" ? "diff-removed" : "diff-modified"), ls, le);
                    if (pairwise) {
                        string text = base_lines.get (i);
                        int prefix = le.get_line_offset () - text.char_count ();
                        Widgets.apply_inline_diff_tags (lbuf, ltags.get ("diff-modified-inline"),
                                                        ls.get_offset () + int.max (0, prefix), text,
                                                        ed_lines.get (h.b_start + (i - h.a_start)));
                    }
                }
            }
            redraw_ribbons ();
        }

        private static Gee.ArrayList<string> without_whitespace (Gee.List<string> lines) {
            var res = new Gee.ArrayList<string> ();
            foreach (var ln in lines) {
                var sb = new GLib.StringBuilder.sized (ln.length);
                int i = 0;
                unichar c;
                while (ln.get_next_char (ref i, out c)) {
                    if (!c.isspace ()) {
                        sb.append_unichar (c);
                    }
                }
                res.add (sb.str);
            }
            return res;
        }

        /* Removes the change highlights from a buffer (the editor, or with `all` the left pane). */
        private static void clear_live_tags (Gtk.TextBuffer buf, bool all) {
            Gtk.TextIter s, e;
            buf.get_bounds (out s, out e);
            var table = buf.get_tag_table ();
            string[] names = all
                ? new string[] { "diff-added", "diff-modified", "diff-modified-inline", "diff-removed" }
                : new string[] { "diff-added", "diff-modified", "diff-modified-inline" };
            foreach (unowned string name in names) {
                var tag = table.lookup (name);
                if (tag != null) {
                    buf.remove_tag (tag, s, e);
                }
            }
        }

        /* Re-diffs shortly after the editor changes, so a burst of typing costs one pass. */
        private void schedule_live_rebuild () {
            if (live_rebuild_id != 0) {
                GLib.Source.remove (live_rebuild_id);
            }
            var self_ref = new WeakObjectRef (this);
            live_rebuild_id = GLib.Timeout.add (LIVE_REBUILD_MS, () => {
                var d = self_ref.get_obj () as DiffPanes;
                if (d != null) {
                    d.live_rebuild_id = 0;
                    d.rebuild_edit_anchors ();
                }
                return GLib.Source.REMOVE;
            });
        }

        /** Re-diffs the editor now instead of after the typing pause (tests). */
        public void flush_live_diff () {
            if (live_rebuild_id != 0) {
                GLib.Source.remove (live_rebuild_id);
                live_rebuild_id = 0;
            }
            if (anchor_idle_id != 0) {
                GLib.Source.remove (anchor_idle_id);
                anchor_idle_id = 0;
            }
            rebuild_edit_anchors ();
        }

        /**
         * While editing: moves the editor's cursor to the next (or previous) change block and
         * scrolls it into view. Returns false when there is none in that direction.
         */
        public bool jump_edit_change (bool forward) {
            var right = right_ref.get () as Gtk.TextView;
            if (!right_editing || right == null) {
                return false;
            }
            if (live_rebuild_id != 0 || anchor_idle_id != 0) {
                flush_live_diff ();
            }
            var buf = right.get_buffer ();
            Gtk.TextIter cur;
            buf.get_iter_at_mark (out cur, buf.get_insert ());
            int cur_line = cur.get_line ();
            Gtk.TextMark? target = null;
            foreach (var a in edit_anchors) {
                if (a.start.get_deleted ()) {
                    continue;
                }
                Gtk.TextIter it;
                buf.get_iter_at_mark (out it, a.start);
                int line = it.get_line ();
                if (forward && line > cur_line) {
                    target = a.start;
                    break;
                }
                if (!forward && line < cur_line) {
                    target = a.start;
                }
            }
            if (target == null) {
                return false;
            }
            Gtk.TextIter t_it;
            buf.get_iter_at_mark (out t_it, target);
            buf.place_cursor (t_it);
            right.scroll_to_mark (buf.get_insert (), 0.0, true, 0.0, 0.2);
            return true;
        }

        /** Number of change blocks between the left side and the editor (tests). */
        public int edit_change_count () {
            return right_editing ? edit_anchors.size : 0;
        }

        /* An anchored block still shows its marker while its editor text is untouched. */
        private bool anchor_pending (EditAnchor a, Gtk.TextBuffer buf) {
            if (a.start.get_deleted () || a.end.get_deleted ()) {
                return false;
            }
            Gtk.TextIter s_it, e_it;
            buf.get_iter_at_mark (out s_it, a.start);
            buf.get_iter_at_mark (out e_it, a.end);
            return a.original != a.left_text && buf.get_text (s_it, e_it, false) == a.original;
        }

        /* Ribbon spans of anchor `i` (left: its diff rows; right: its editor range). */
        private bool edit_anchor_spans (int i, out double lt, out double lb, out double rt, out double rb) {
            lt = lb = rt = rb = -1;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (left == null || right == null || ribbon == null || i < 0 || i >= edit_anchors.size) {
                return false;
            }
            var a = edit_anchors.get (i);
            var buf = right.get_buffer ();
            if (!anchor_pending (a, buf)) {
                return false;
            }
            if (a.last_row >= a.first_row) {
                line_span (left, ribbon, a.first_row, a.last_row, out lt, out lb);
            } else {
                // No left rows (text inserted between two left lines): a point on the left,
                // at the top of the next row or below the last one.
                int n_left = left.get_buffer ().get_line_count ();
                double t, b;
                if (a.first_row < n_left) {
                    line_span (left, ribbon, a.first_row, a.first_row, out t, out b);
                    lt = lb = t;
                } else {
                    line_span (left, ribbon, n_left - 1, n_left - 1, out t, out b);
                    lt = lb = b;
                }
            }
            Gtk.TextIter s_it, e_it;
            buf.get_iter_at_mark (out s_it, a.start);
            buf.get_iter_at_mark (out e_it, a.end);
            int sy, sh, ey, eh;
            right.get_line_yrange (s_it, out sy, out sh);
            right.get_line_yrange (e_it, out ey, out eh);
            int top_buf = sy;
            int bot_buf;
            if (s_it.equal (e_it)) {
                bot_buf = sy;
            } else if (e_it.starts_line ()) {
                bot_buf = ey;
            } else {
                bot_buf = ey + eh;
            }
            int wx, wtop, wbot;
            right.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, top_buf, out wx, out wtop);
            right.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, bot_buf, out wx, out wbot);
            Graphene.Point p_top = Graphene.Point () { x = 0, y = 0 };
            Graphene.Point p_bot = Graphene.Point () { x = 0, y = 0 };
            if (!right.compute_point (ribbon, Graphene.Point () { x = 0, y = wtop }, out p_top)
                || !right.compute_point (ribbon, Graphene.Point () { x = 0, y = wbot }, out p_bot)) {
                return false;
            }
            rt = p_top.y;
            rb = p_bot.y;
            return lb >= 0 || lt >= 0;
        }

        private void draw_edit_ribbons (Cairo.Context cr, int w, int h) {
            int n = edit_anchors.size;
            var lt = new double[n];
            var lb = new double[n];
            var rt = new double[n];
            var rb = new double[n];
            var kinds = new string[n];
            for (int i = 0; i < n; i++) {
                if (!edit_anchor_spans (i, out lt[i], out lb[i], out rt[i], out rb[i])) {
                    lt[i] = lb[i] = rt[i] = rb[i] = -1;   // skipped by the renderer
                }
                kinds[i] = edit_anchors.get (i).left_text == "" ? "added" : edit_anchors.get (i).kind;
            }
            Renderers.draw_ribbon_spans (cr, w, h, lt, lb, rt, rb, kinds, true, hover_badge);
        }

        private int edit_badge_at (double x, double y) {
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (ribbon == null) {
                return -1;
            }
            double w = (double) ribbon.get_width ();
            for (int i = 0; i < edit_anchors.size; i++) {
                double lt, lb, rt, rb;
                if (!edit_anchor_spans (i, out lt, out lb, out rt, out rb)) {
                    continue;
                }
                double bx, by, bs;
                Renderers.ribbon_discard_badge (w, lt, double.max (lt + 2.0, lb), rt, double.max (rt + 2.0, rb),
                                                edit_anchors.get (i).left_text == "", out bx, out by, out bs);
                if (x >= bx - 2.0 && x <= bx + bs + 2.0 && y >= by - 2.0 && y <= by + bs + 2.0) {
                    return i;
                }
            }
            return -1;
        }

        /**
         * Replaces anchored block `i` in the editor with the left side's lines, as one undoable
         * step. Nothing is written: Save keeps it, Ctrl+Z takes it back. Returns false when the
         * block is no longer as it was anchored.
         */
        public bool take_left (int i) {
            var right = right_ref.get () as Gtk.TextView;
            if (!right_editing || right == null || i < 0 || i >= edit_anchors.size) {
                return false;
            }
            var a = edit_anchors.get (i);
            var buf = right.get_buffer ();
            if (!anchor_pending (a, buf)) {
                return false;
            }
            Gtk.TextIter s_it, e_it;
            buf.get_iter_at_mark (out s_it, a.start);
            buf.get_iter_at_mark (out e_it, a.end);
            buf.begin_user_action ();
            buf.delete (ref s_it, ref e_it);
            buf.insert (ref s_it, a.left_text, -1);
            buf.end_user_action ();
            set_hover_badge (-1);
            redraw_ribbons ();
            return true;
        }

        /** Number of anchored blocks that can still be taken from the left (tests). */
        public int pending_take_count () {
            var right = right_ref.get () as Gtk.TextView;
            if (!right_editing || right == null) {
                return 0;
            }
            int n = 0;
            foreach (var a in edit_anchors) {
                if (anchor_pending (a, right.get_buffer ())) {
                    n++;
                }
            }
            return n;
        }

        /** Index of the first anchored block that can still be taken, or -1 (tests). */
        public int first_pending_take () {
            var right = right_ref.get () as Gtk.TextView;
            if (!right_editing || right == null) {
                return -1;
            }
            for (int i = 0; i < edit_anchors.size; i++) {
                if (anchor_pending (edit_anchors.get (i), right.get_buffer ())) {
                    return i;
                }
            }
            return -1;
        }

        private void on_ribbon_clicked (double x, double y) {
            if (right_editing) {
                int a = edit_badge_at (x, y);
                if (a >= 0) {
                    take_left (a);
                }
                return;
            }
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (vm == null || ribbon == null) {
                return;
            }
            int badge = discard_badge_at (x, y);
            if (badge >= 0) {
                var win = ribbon.get_root () as Gtk.Window;
                var b = vm.blocks.get (badge);
                if (win != null) {
                    ask_and_revert.begin (win, vm, b.first_row, b.last_row);
                }
                return;
            }
            // Unstaged diff: only the roll back / delete markers act; staging is in the toolbar,
            // the right-click menu and Ctrl+H.
            if (vm.can_revert_hunk || (!vm.can_stage_hunk && !vm.can_unstage_hunk)) {
                return;
            }
            int i = block_at_ribbon_y (y);
            if (i < 0) {
                return;
            }
            if (vm.can_stage_hunk) {
                vm.stage_block.begin (i);
            } else if (vm.can_unstage_hunk) {
                vm.unstage_block.begin (i);
            }
        }

        /* Block whose ribbon band covers ribbon coordinate `y`, or -1. */
        private int block_at_ribbon_y (double y) {
            var vm = vm_ref.get () as ChangesPanelViewModel;
            var left = left_ref.get () as Gtk.TextView;
            var right = right_ref.get () as Gtk.TextView;
            var ribbon = ribbon_ref.get () as Gtk.Widget;
            if (vm == null || left == null || right == null || ribbon == null) {
                return -1;
            }
            for (int i = 0; i < vm.blocks.size; i++) {
                var b = vm.blocks.get (i);
                double lt, lb, rt, rb;
                line_span (left, ribbon, b.first_row, b.last_row, out lt, out lb);
                line_span (right, ribbon, b.first_row, b.last_row, out rt, out rb);
                double top = double.min (lt, rt);
                double bot = double.max (double.max (lt + 2.0, lb), double.max (rt + 2.0, rb));
                if (y >= top - 2.0 && y <= bot + 2.0) {
                    return i;
                }
            }
            return -1;
        }

        /* One ribbon per change block, measured from the panes' line positions. */
        private void draw_ribbons (Cairo.Context cr, int w, int h) {
            if (right_editing) {
                draw_edit_ribbons (cr, w, h);
                return;
            }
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
            bool badges = vm != null && vm.can_revert_hunk;
            Renderers.draw_ribbon_spans (cr, w, h, lt, lb, rt, rb, kinds, badges, badges ? hover_badge : -1);
        }

        /* Height of the whole buffer of `view` in buffer coordinates (0 when empty). */
        private static double content_height (Gtk.TextView view) {
            Gtk.TextIter end_it;
            view.get_buffer ().get_end_iter (out end_it);
            int y, h;
            view.get_line_yrange (end_it, out y, out h);
            return double.max (0.0, (double) (y + h));
        }

        /*
         * Buffer-coordinate span of lines first..last of `view`, without the fold-bar gaps that
         * sit above the first or below the last line. False when the lines are out of range.
         */
        private static bool buffer_line_span (Gtk.TextView view, int first, int last,
                                              out double top, out double bottom) {
            top = 0;
            bottom = 0;
            var buf = view.get_buffer ();
            int count = buf.get_line_count ();
            if (first < 0 || last < first || last >= count) {
                return false;
            }
            Gtk.TextIter a, b;
            buf.get_iter_at_line (out a, first);
            buf.get_iter_at_line (out b, last);
            int ya, ha, yb, hb;
            view.get_line_yrange (a, out ya, out ha);
            view.get_line_yrange (b, out yb, out hb);
            var table = buf.get_tag_table ();
            var gap_above = table.lookup ("fold-gap-above");
            if (gap_above != null && a.has_tag (gap_above)) {
                ya += DiffFoldBar.HEIGHT;
            }
            var gap_below = table.lookup ("fold-gap-below");
            if (gap_below != null && b.has_tag (gap_below)) {
                hb = int.max (0, hb - DiffFoldBar.HEIGHT);
            }
            top = ya;
            bottom = double.max (top, yb + hb);
            return true;
        }

        /* Vertical span of rows first..last of `view`, in `target` coordinates. */
        internal static void line_span (Gtk.TextView? view, Gtk.Widget? target, int first, int last,
                                       out double top, out double bottom) {
            top = -1;
            bottom = -1;
            if (view == null || target == null || !view.get_mapped () ||
                view.get_width () <= 0 || view.get_height () <= 0) {
                return;
            }
            Gtk.TextIter a;
            Gtk.TextIter b;
            var buf = view.get_buffer ();
            buf.get_iter_at_line (out a, first);
            buf.get_iter_at_line (out b, last);
            int ya, ha, yb, hb;
            view.get_line_yrange (a, out ya, out ha);
            view.get_line_yrange (b, out yb, out hb);
            var table = buf.get_tag_table ();
            var gap_above = table.lookup ("fold-gap-above");
            if (gap_above != null && a.has_tag (gap_above)) {
                ya += DiffFoldBar.HEIGHT;
            }
            var gap_below = table.lookup ("fold-gap-below");
            if (gap_below != null && b.has_tag (gap_below)) {
                hb = int.max (0, hb - DiffFoldBar.HEIGHT);
            }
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
