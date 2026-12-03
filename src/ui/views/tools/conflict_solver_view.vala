using NoGit.Fixtures;

namespace NoGit.UI {

    /** Conflict Solver: ours | working tree | theirs, with the Merge Below layout toggle. */
    public class ConflictSolverView : View {

        protected override void configure () {
            configure_conflict_solver (builder);
        }

        private class ConflictViewHandler : GLib.Object {
            private GLib.WeakRef _ours_col;
            private GLib.WeakRef _working_col;
            private GLib.WeakRef _theirs_col;
            private GLib.WeakRef _size_group;
            private GLib.WeakRef _btn_lm;
            private GLib.WeakRef _btn_all;
            private GLib.WeakRef _btn_mr;
            private GLib.WeakRef _btn_mb;
            private GLib.WeakRef _workspace_hbox;
            private GLib.WeakRef _vpaned;
            private GLib.WeakRef _bottom_slot;
            private GLib.WeakRef _rib_l_box;
            private GLib.WeakRef _rib_r_box;

            public ConflictViewHandler (
                Gtk.Widget ours_col,
                Gtk.Widget working_col,
                Gtk.Widget theirs_col,
                Gtk.SizeGroup? size_group,
                Gtk.ToggleButton btn_lm,
                Gtk.ToggleButton btn_all,
                Gtk.ToggleButton btn_mr,
                Gtk.ToggleButton btn_mb,
                Gtk.Box workspace_hbox,
                Gtk.Paned vpaned,
                Gtk.Box bottom_slot,
                Gtk.Widget? rib_l_box,
                Gtk.Widget? rib_r_box
            ) {
                _ours_col = GLib.WeakRef (ours_col);
                _working_col = GLib.WeakRef (working_col);
                _theirs_col = GLib.WeakRef (theirs_col);
                _size_group = GLib.WeakRef (size_group);
                _btn_lm = GLib.WeakRef (btn_lm);
                _btn_all = GLib.WeakRef (btn_all);
                _btn_mr = GLib.WeakRef (btn_mr);
                _btn_mb = GLib.WeakRef (btn_mb);
                _workspace_hbox = GLib.WeakRef (workspace_hbox);
                _vpaned = GLib.WeakRef (vpaned);
                _bottom_slot = GLib.WeakRef (bottom_slot);
                _rib_l_box = GLib.WeakRef (rib_l_box);
                _rib_r_box = GLib.WeakRef (rib_r_box);
            }

            public void on_toggled (Gtk.ToggleButton toggle) {
                if (!toggle.get_active ()) {
                    return;
                }
                var ours_col = _ours_col.get () as Gtk.Widget;
                var working_col = _working_col.get () as Gtk.Widget;
                var theirs_col = _theirs_col.get () as Gtk.Widget;
                var size_group = _size_group.get () as Gtk.SizeGroup;
                var btn_lm = _btn_lm.get () as Gtk.ToggleButton;
                var btn_all = _btn_all.get () as Gtk.ToggleButton;
                var btn_mr = _btn_mr.get () as Gtk.ToggleButton;
                var btn_mb = _btn_mb.get () as Gtk.ToggleButton;
                var workspace_hbox = _workspace_hbox.get () as Gtk.Box;
                var vpaned = _vpaned.get () as Gtk.Paned;
                var bottom_slot = _bottom_slot.get () as Gtk.Box;
                var rib_l_box = _rib_l_box.get () as Gtk.Widget;
                var rib_r_box = _rib_r_box.get () as Gtk.Widget;

                if (ours_col == null || working_col == null || theirs_col == null ||
                    btn_lm == null || btn_all == null || btn_mr == null || btn_mb == null ||
                    workspace_hbox == null || vpaned == null || bottom_slot == null) {
                    return;
                }

                if (btn_mb.get_active ()) {
                    if (working_col.get_parent () != bottom_slot) {
                        if (size_group != null) {
                            size_group.remove_widget (working_col);
                        }
                        if (working_col.get_parent () == workspace_hbox) {
                            workspace_hbox.remove (working_col);
                        }
                        bottom_slot.append (working_col);
                        bottom_slot.set_visible (true);
                        int total_h = vpaned.get_height ();
                        vpaned.set_position ((total_h > 100) ? total_h / 2 : 315);
                    }
                    ours_col.set_visible (true);
                    theirs_col.set_visible (true);
                    working_col.set_visible (true);
                    if (rib_l_box != null) {
                        rib_l_box.set_visible (false);
                    }
                    if (rib_r_box != null) {
                        rib_r_box.set_visible (false);
                    }
                    return;
                }

                if (working_col.get_parent () != workspace_hbox) {
                    if (working_col.get_parent () == bottom_slot) {
                        bottom_slot.remove (working_col);
                    }
                    bottom_slot.set_visible (false);
                    var anchor = (rib_l_box != null) ? rib_l_box : ours_col;
                    workspace_hbox.insert_child_after (working_col, anchor);
                    if (size_group != null) {
                        size_group.add_widget (working_col);
                    }
                }

                bool show_left = btn_all.get_active () || btn_lm.get_active ();
                bool show_right = btn_all.get_active () || btn_mr.get_active ();
                ours_col.set_visible (show_left);
                working_col.set_visible (true);
                theirs_col.set_visible (show_right);
                if (rib_l_box != null) {
                    rib_l_box.set_visible (show_left);
                }
                if (rib_r_box != null) {
                    rib_r_box.set_visible (show_right);
                }
            }
        }

        internal static void configure_conflict_solver (Gtk.Builder builder) {
            var conflict = SampleData.conflict_panes ();
            Widgets.populate_diff_side (
                builder.get_object ("conflict_ours_view") as Gtk.TextView,
                conflict.ours.lines
            );
            Widgets.populate_diff_side (
                builder.get_object ("conflict_working_view") as Gtk.TextView,
                conflict.working.lines
            );
            Widgets.populate_diff_side (
                builder.get_object ("conflict_theirs_view") as Gtk.TextView,
                conflict.theirs.lines
            );

            var left_ribbons = SampleData.conflict_left_ribbons ();
            var right_ribbons = SampleData.conflict_right_ribbons ();
            var markers = SampleData.conflict_overview_markers ();

            var rib_l = Widgets.bind_drawing_area (builder, "conflict_ribbon_left", (a, cr, w, h) => {
                Renderers.draw_conflict_ribbons (a, cr, w, h, left_ribbons);
            });
            var rib_r = Widgets.bind_drawing_area (builder, "conflict_ribbon_right", (a, cr, w, h) => {
                Renderers.draw_conflict_ribbons (a, cr, w, h, right_ribbons);
            });
            Widgets.bind_drawing_area (builder, "conflict_overview_stripe", (a, cr, w, h) => {
                Renderers.draw_overview_stripe (a, cr, w, h, markers);
            });

            var ours_col = builder.get_object ("conflict_ours_col") as Gtk.Widget;
            var working_col = builder.get_object ("conflict_working_col") as Gtk.Widget;
            var theirs_col = builder.get_object ("conflict_theirs_col") as Gtk.Widget;
            var size_group = builder.get_object ("conflict_pane_width_group") as Gtk.SizeGroup;
            var btn_lm = builder.get_object ("conflict_view_left_merge") as Gtk.ToggleButton;
            var btn_all = builder.get_object ("conflict_view_all") as Gtk.ToggleButton;
            var btn_mr = builder.get_object ("conflict_view_merge_right") as Gtk.ToggleButton;
            var btn_mb = builder.get_object ("conflict_view_merge_below") as Gtk.ToggleButton;

            if (ours_col == null || working_col == null || theirs_col == null ||
                btn_lm == null || btn_all == null || btn_mr == null || btn_mb == null) {
                return;
            }

            var workspace_hbox = ours_col.get_parent () as Gtk.Box;
            var main_vbox = (workspace_hbox != null) ? (workspace_hbox.get_parent () as Gtk.Box) : null;
            if (workspace_hbox == null || main_vbox == null) {
                return;
            }

            var rib_l_box = (rib_l != null) ? rib_l.get_parent () : null;
            var rib_r_box = (rib_r != null) ? rib_r.get_parent () : null;

            var vpaned = new Gtk.Paned (Gtk.Orientation.VERTICAL);
            vpaned.set_vexpand (true);
            vpaned.set_hexpand (true);
            vpaned.set_resize_start_child (true);
            vpaned.set_shrink_start_child (false);
            vpaned.set_resize_end_child (true);
            vpaned.set_shrink_end_child (false);

            var bottom_slot = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            bottom_slot.set_vexpand (true);
            bottom_slot.set_hexpand (true);
            bottom_slot.set_visible (false);

            var prev_sibling = workspace_hbox.get_prev_sibling ();
            main_vbox.remove (workspace_hbox);
            vpaned.set_start_child (workspace_hbox);
            vpaned.set_end_child (bottom_slot);
            main_vbox.insert_child_after (vpaned, prev_sibling);

            var handler = new ConflictViewHandler (
                ours_col,
                working_col,
                theirs_col,
                size_group,
                btn_lm,
                btn_all,
                btn_mr,
                btn_mb,
                workspace_hbox,
                vpaned,
                bottom_slot,
                rib_l_box,
                rib_r_box
            );
            Gtk.ToggleButton[] toggles = { btn_lm, btn_all, btn_mr, btn_mb };
            foreach (var toggle in toggles) {
                var t_ref = new WeakObjectRef (toggle);
                toggle.toggled.connect (() => {
                    var t = t_ref.get_obj () as Gtk.ToggleButton;
                    if (t != null) {
                        handler.on_toggled (t);
                    }
                });
            }
        }
    }
}
