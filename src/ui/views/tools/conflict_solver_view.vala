using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    internal delegate Gee.List<RibbonSpec> RibbonCompute (int height);

    /** A conflict ribbon's last computed geometry; see ConflictSolverView.attach_ribbon. */
    internal class RibbonCache : GLib.Object {
        public Gee.List<RibbonSpec> specs = new Gee.ArrayList<RibbonSpec> ();
        public uint tick_id = 0;
        public RibbonCompute compute;
        /** Region whose marker is under the pointer (-1: none). */
        public int hover = -1;

        public RibbonCache (owned RibbonCompute compute) {
            this.compute = (owned) compute;
        }
    }

    /**
     * Conflict Solver (`tool_conflict_solver.ui`):
     * live 3-way conflict resolution (Current | Merged | Incoming) with ribbons, overview stripe,
     * inline Base Changes toggle, file switcher, file-level conflict status page, chunked large-file
     * rendering, and safe WorktreeWriter save + auto-stage.
     */
    public class ConflictSolverView : View {
        public ConflictSolverViewModel? view_model { get; private set; }
        public Gtk.Stack? content_stack { get; private set; }
        public Gtk.Button? file_curr_btn { get; private set; }
        public Gtk.Button? file_inc_btn { get; private set; }
        public Gtk.Button? file_del_btn { get; private set; }
        public Gtk.Button? file_restart_btn { get; private set; }
        public Gtk.Widget? sub_page { get; private set; }
        public Gtk.Box? all_resolved_bar { get; private set; }

        protected override bool owns_title {
            get { return context != null && context.session != null; }
        }

        public override bool is_loading {
            get { return view_model != null && view_model.loading; }
        }

        protected override void configure () {
            if (context == null || context.session == null) {
                return;
            }
            view_model = new ConflictSolverViewModel (
                context.session, context.services.settings, context.target
            );
            configure_live (builder, window, this, view_model, view_actions);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
            content_stack = null;
            file_curr_btn = null;
            file_inc_btn = null;
            file_del_btn = null;
            file_restart_btn = null;
            sub_page = null;
            all_resolved_bar = null;
        }

        public async void request_switch_target (FileTarget? target) {
            if (view_model == null || target == null || target.path == "") {
                return;
            }
            if (view_model.current_path == target.path) {
                return;
            }
            if (view_model.is_dirty ()) {
                bool discard = yield Confirm.ask (
                    window,
                    _("Unsaved Changes"),
                    _("Discard unsaved edits to %s before switching to %s?").printf (
                        view_model.dirty_target_name (), GLib.Path.get_basename (target.path)
                    ),
                    _("Discard"),
                    _("Cancel")
                );
                if (!discard || view_model == null) {
                    return;
                }
            }
            yield view_model.select_file (target.path);
        }

        // ---- Shared Merge Below / Layout Handler -----------------------------------------------

        private class ConflictViewHandler : GLib.Object {
            private GLib.WeakRef _ours_col;
            private GLib.WeakRef _working_col;
            private GLib.WeakRef _working_hdr;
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
                Gtk.Widget? working_hdr,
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
                _working_hdr = GLib.WeakRef (working_hdr);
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
                var working_hdr = _working_hdr.get () as Gtk.Widget;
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
                        if (size_group != null && working_hdr != null) {
                            size_group.remove_widget (working_hdr);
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
                    if (size_group != null && working_hdr != null) {
                        size_group.add_widget (working_hdr);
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

        private static Gtk.Paned? setup_layout_panes (
            Gtk.Builder builder,
            Gtk.DrawingArea? rib_l,
            Gtk.DrawingArea? rib_r
        ) {
            var ours_col = builder.get_object ("conflict_ours_col") as Gtk.Widget;
            var working_col = builder.get_object ("conflict_working_col") as Gtk.Widget;
            var working_hdr = builder.get_object ("conflict_working_hdr") as Gtk.Widget;
            var theirs_col = builder.get_object ("conflict_theirs_col") as Gtk.Widget;
            var size_group = builder.get_object ("conflict_pane_width_group") as Gtk.SizeGroup;
            var btn_lm = builder.get_object ("conflict_view_left_merge") as Gtk.ToggleButton;
            var btn_all = builder.get_object ("conflict_view_all") as Gtk.ToggleButton;
            var btn_mr = builder.get_object ("conflict_view_merge_right") as Gtk.ToggleButton;
            var btn_mb = builder.get_object ("conflict_view_merge_below") as Gtk.ToggleButton;

            if (ours_col == null || working_col == null || theirs_col == null ||
                btn_lm == null || btn_all == null || btn_mr == null || btn_mb == null) {
                return null;
            }

            var workspace_hbox = ours_col.get_parent () as Gtk.Box;
            var main_vbox = (workspace_hbox != null) ? (workspace_hbox.get_parent () as Gtk.Box) : null;
            if (workspace_hbox == null || main_vbox == null) {
                return null;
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
                ours_col, working_col, working_hdr, theirs_col, size_group,
                btn_lm, btn_all, btn_mr, btn_mb,
                workspace_hbox, vpaned, bottom_slot, rib_l_box, rib_r_box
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
            return vpaned;
        }

        // ---- Live Session Mode -----------------------------------------------------------------

        private class RegionMark : GLib.Object {
            public int region_index;
            public Gtk.TextMark start;
            public Gtk.TextMark end;
            public bool empty_in_buffer;
        }

        private class PaneFillState : GLib.Object {
            public uint idle_id = 0;
            public int seq = 0;
            public bool track_marks = false;
            public Gee.ArrayList<RegionMark?> marks = new Gee.ArrayList<RegionMark?> ();
            /*
             * Working pane only: the region last pressed in any pane (-1: none). Take Left / Right
             * and the right-click menu act on it until the merged pane's cursor moves.
             */
            public int target_region = -1;

            public void cancel (Gtk.TextBuffer? buf = null) {
                if (idle_id != 0) {
                    GLib.Source.remove (idle_id);
                    idle_id = 0;
                }
                if (buf != null && marks.size > 0) {
                    foreach (var rm in marks) {
                        if (rm != null) {
                            if (!rm.start.get_deleted ()) buf.delete_mark (rm.start);
                            if (!rm.end.get_deleted ()) buf.delete_mark (rm.end);
                        }
                    }
                }
                marks.clear ();
                seq++;
            }
        }

        private static void configure_live (
            Gtk.Builder builder,
            Gtk.Window window,
            ConflictSolverView view,
            ConflictSolverViewModel vm,
            GLib.SimpleActionGroup view_actions
        ) {
            Escape.close_on_escape (window);
            EditorHelpers.bind_dirty_close (window, vm);

            var ours_tv = builder.get_object ("conflict_ours_view") as Gtk.TextView;
            var working_tv = builder.get_object ("conflict_working_view") as Gtk.TextView;
            var theirs_tv = builder.get_object ("conflict_theirs_view") as Gtk.TextView;
            var rib_l = builder.get_object ("conflict_ribbon_left") as Gtk.DrawingArea;
            var rib_r = builder.get_object ("conflict_ribbon_right") as Gtk.DrawingArea;
            var stripe = builder.get_object ("conflict_overview_stripe") as Gtk.DrawingArea;

            var vpaned = setup_layout_panes (builder, rib_l, rib_r);

            // Wrap vpaned inside GtkStack ("editor" vs "file_level") + resolved banner above
            var stack = new Gtk.Stack ();
            stack.set_hexpand (true);
            stack.set_vexpand (true);
            view.content_stack = stack;

            var resolved_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            resolved_bar.add_css_class ("sg-banner-info");
            resolved_bar.set_margin_start (8);
            resolved_bar.set_margin_end (8);
            resolved_bar.set_margin_top (6);
            resolved_bar.set_margin_bottom (6);
            var resolved_lbl = new Gtk.Label ("");
            resolved_lbl.set_hexpand (true);
            resolved_lbl.set_xalign (0);
            var resolved_cont_btn = new Gtk.Button.with_label (_("Continue"));
            resolved_cont_btn.add_css_class ("sg-primary-btn");
            resolved_cont_btn.add_css_class ("sg-compact-btn");
            resolved_bar.append (resolved_lbl);
            resolved_bar.append (resolved_cont_btn);
            resolved_bar.set_visible (false);
            view.all_resolved_bar = resolved_bar;

            var win_ref = new WeakWindowRef (window);
            var file_page = build_file_level_page (view, vm);
            var sm_page = build_submodule_page (view, vm, win_ref);
            view.sub_page = sm_page;
            if (vpaned != null) {
                var main_vbox = vpaned.get_parent () as Gtk.Box;
                if (main_vbox != null) {
                    var prev = vpaned.get_prev_sibling ();
                    main_vbox.remove (vpaned);
                    stack.add_named (vpaned, "editor");
                    stack.add_named (file_page, "file_level");
                    stack.add_named (sm_page, "submodule");
                    stack.set_visible_child_name ("editor");
                    if (prev != null) {
                        main_vbox.insert_child_after (resolved_bar, prev);
                        main_vbox.insert_child_after (stack, resolved_bar);
                    } else {
                        main_vbox.prepend (stack);
                        main_vbox.prepend (resolved_bar);
                    }
                }
            }

            // Add file switcher to HeaderBar
            Gtk.DropDown? file_dd = null;
            Gtk.Button? prev_file_btn = null;
            Gtk.Button? next_file_btn = null;
            var hb = window.get_titlebar () as Gtk.HeaderBar;
            if (hb != null) {
                var sw_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                prev_file_btn = new Gtk.Button.from_icon_name ("go-previous-symbolic");
                prev_file_btn.set_tooltip_text (_("Previous conflicted file"));
                prev_file_btn.add_css_class ("sg-compact-btn");
                file_dd = new Gtk.DropDown (null, null);
                next_file_btn = new Gtk.Button.from_icon_name ("go-next-symbolic");
                next_file_btn.set_tooltip_text (_("Next conflicted file"));
                next_file_btn.add_css_class ("sg-compact-btn");
                sw_box.append (prev_file_btn);
                sw_box.append (file_dd);
                sw_box.append (next_file_btn);
                hb.pack_end (sw_box);
            }

            // Labels & Properties
            vm.bind_property ("window-title", window, "title", GLib.BindingFlags.SYNC_CREATE);
            bind_label (builder, "conflict_badge_label", vm, "conflict-badge-text");
            bind_label (builder, "conflict_ours_title_label", vm, "ours-title");
            bind_label (builder, "conflict_theirs_title_label", vm, "theirs-title");
            bind_label (builder, "conflict_status_state_label", vm, "status-text");
            bind_label (builder, "conflict_status_summary_label", vm, "summary-text");
            vm.bind_property ("all-resolved-prompt", resolved_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("all-conflicts-resolved", resolved_bar, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("can-continue-operation", resolved_cont_btn, "visible", GLib.BindingFlags.SYNC_CREATE);

            var save_btn = builder.get_object ("conflict_save_btn") as Gtk.Button;
            if (save_btn != null) {
                vm.bind_property ("can-save", save_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
            }
            var base_btn = builder.get_object ("conflict_base_changes_btn") as Gtk.ToggleButton;
            if (base_btn != null) {
                vm.bind_property ("base-available", base_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("base-tooltip", base_btn, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("show-base-changes", base_btn, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            // Ensure editable tags exist on all three panes
            ensure_conflict_tags (ours_tv);
            ensure_conflict_tags (working_tv);
            ensure_conflict_tags (theirs_tv);

            var vm_ref = new WeakObjectRef (vm);
            var ours_ref = new WeakObjectRef (ours_tv);
            var working_ref = new WeakObjectRef (working_tv);
            var theirs_ref = new WeakObjectRef (theirs_tv);
            var ours_fill = new PaneFillState ();
            var working_fill = new PaneFillState ();
            working_fill.track_marks = true;
            var theirs_fill = new PaneFillState ();

            // A press in a pane makes the region under the pointer the target of Take Left / Right
            // and of the right-click menu, which offers the same choices.
            attach_pane_target (ours_tv, 0, vm_ref, working_fill);
            attach_pane_target (working_tv, 1, vm_ref, working_fill);
            attach_pane_target (theirs_tv, 2, vm_ref, working_fill);
            var take_menu = build_take_menu ();
            foreach (var tv in new Gtk.TextView?[] { ours_tv, working_tv, theirs_tv }) {
                if (tv != null) {
                    tv.set_extra_menu (take_menu);
                }
            }
            if (working_tv != null) {
                working_tv.get_buffer ().notify["cursor-position"].connect (() => {
                    working_fill.target_region = -1;
                });
            }

            // Read-only Base Changes strip inside conflict_working_col (separate from editable buffer)
            Gtk.Box? base_panel = null;
            Gtk.TextView? base_tv = null;
            var working_col = builder.get_object ("conflict_working_col") as Gtk.Box;
            var working_hdr = builder.get_object ("conflict_working_hdr") as Gtk.Widget;
            if (working_col != null) {
                base_panel = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
                base_panel.set_visible (false);
                var base_hdr = new Gtk.Label (_("Base Changes (Common Ancestor · Read-Only)"));
                base_hdr.set_xalign (0.0f);
                // Request little width so the strip never widens the merged column beyond the
                // other two (their widths follow the headers; see conflict_pane_width_group).
                base_hdr.set_ellipsize (Pango.EllipsizeMode.END);
                base_hdr.set_max_width_chars (1);
                base_hdr.add_css_class ("sg-muted");
                base_hdr.set_margin_start (8);
                base_hdr.set_margin_top (4);
                var base_sw = new Gtk.ScrolledWindow ();
                base_sw.set_min_content_height (88);
                base_sw.set_max_content_height (140);
                base_sw.set_hexpand (true);
                base_tv = new Gtk.TextView ();
                base_tv.set_editable (false);
                base_tv.set_cursor_visible (false);
                base_tv.set_monospace (true);
                base_tv.set_left_margin (8);
                base_tv.set_right_margin (8);
                base_tv.set_top_margin (4);
                base_tv.set_bottom_margin (4);
                base_tv.add_css_class ("sg-code-view");
                ensure_conflict_tags (base_tv);
                base_sw.set_child (base_tv);
                base_panel.append (base_hdr);
                base_panel.append (base_sw);
                if (working_hdr != null) {
                    working_col.insert_child_after (base_panel, working_hdr);
                } else {
                    working_col.prepend (base_panel);
                }
            }
            var base_panel_ref = new WeakObjectRef (base_panel);
            var base_tv_ref = new WeakObjectRef (base_tv);

            // EditableBufferModel wiring on working_tv
            if (working_tv != null) {
                var w_buf = working_tv.get_buffer ();
                var wb_ref = new WeakObjectRef (w_buf);
                vm.set_buffer_text_provider (() => {
                    var b = wb_ref.get_obj () as Gtk.TextBuffer;
                    if (b == null) {
                        return null;
                    }
                    Gtk.TextIter s, e;
                    b.get_bounds (out s, out e);
                    return b.get_text (s, e, false);
                });
                vm.buffer_saved.connect ((text) => {
                    var b = wb_ref.get_obj () as Gtk.TextBuffer;
                    if (b != null) {
                        b.set_data<bool> ("nogit-ed-sync", true);
                        b.set_modified (false);
                        b.set_data<bool> ("nogit-ed-sync", false);
                    }
                });
                w_buf.modified_changed.connect ((b) => {
                    if (b.get_data<bool> ("nogit-ed-sync")) {
                        return;
                    }
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) {
                        v.set_buffer_dirty (b.get_modified ());
                    }
                });
                w_buf.changed.connect ((b) => {
                    if (b.get_data<bool> ("nogit-ed-sync")) {
                        return;
                    }
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) {
                        v.set_buffer_dirty (true);
                        if (v.document != null && !v.file_level_only) {
                            Gtk.TextIter c_it;
                            b.get_iter_at_offset (out c_it, b.cursor_position);
                            int found_r = find_region_at_iter (working_fill, b, c_it);
                            if (found_r >= 0) {
                                var rm = working_fill.marks.get (found_r);
                                Gtk.TextIter s_it, e_it;
                                b.get_iter_at_mark (out s_it, rm.start);
                                b.get_iter_at_mark (out e_it, rm.end);
                                rm.empty_in_buffer = (s_it.equal (e_it));
                                var lines = new Gee.ArrayList<string> ();
                                if (!rm.empty_in_buffer) {
                                    string slice = b.get_text (s_it, e_it, false);
                                    foreach (string ln in slice.split ("\n")) {
                                        lines.add (ln);
                                    }
                                }
                                v.mark_region_edited_from_buffer (found_r, lines);
                                bool now_resolved = v.document.regions.get (found_r).is_resolved;
                                b.remove_tag_by_name ("conflict_unresolved", s_it, e_it);
                                b.remove_tag_by_name ("conflict_resolved", s_it, e_it);
                                b.apply_tag_by_name (
                                    now_resolved ? "conflict_resolved" : "conflict_unresolved", s_it, e_it
                                );
                            }
                        }
                    }
                });
                // Cursor position readout (`line:col`)
                var pos_lbl = builder.get_object ("conflict_status_pos_label") as Gtk.Label;
                if (pos_lbl != null) {
                    var pl_ref = new WeakObjectRef (pos_lbl);
                    w_buf.notify["cursor-position"].connect (() => {
                        var b = wb_ref.get_obj () as Gtk.TextBuffer;
                        var l = pl_ref.get_obj () as Gtk.Label;
                        if (b != null && l != null) {
                            Gtk.TextIter iter;
                            b.get_iter_at_offset (out iter, b.cursor_position);
                            l.set_text ("%d:%d".printf (iter.get_line () + 1, iter.get_line_offset () + 1));
                        }
                    });
                }
            }

            // References for callbacks
            var rib_l_ref = new WeakObjectRef (rib_l);
            var rib_r_ref = new WeakObjectRef (rib_r);
            var stripe_ref = new WeakObjectRef (stripe);
            var stack_ref = new WeakObjectRef (stack);

            // Clean up active chunk timers on window close
            window.set_data<PaneFillState> ("nogit-working-fill", working_fill);
            ((Gtk.Widget) window).destroy.connect ((w) => {
                ours_fill.cancel ();
                working_fill.cancel ();
                theirs_fill.cancel ();
                w.set_data<PaneFillState?> ("nogit-working-fill", null);
            });

            // Sync scrolled windows -> redraw ribbons & overview stripe
            foreach (var tv in new Gtk.TextView?[] { ours_tv, working_tv, theirs_tv }) {
                if (tv == null) {
                    continue;
                }
                var sw = tv.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
                if (sw != null) {
                    sw.get_vadjustment ().changed.connect (() => {
                        refresh_ribbon (rib_l_ref.get_obj () as Gtk.DrawingArea);
                        refresh_ribbon (rib_r_ref.get_obj () as Gtk.DrawingArea);
                    });
                    sw.get_vadjustment ().value_changed.connect (() => {
                        var rl = rib_l_ref.get_obj () as Gtk.DrawingArea;
                        var rr = rib_r_ref.get_obj () as Gtk.DrawingArea;
                        var st = stripe_ref.get_obj () as Gtk.DrawingArea;
                        refresh_ribbon (rl);
                        refresh_ribbon (rr);
                        if (st != null) st.queue_draw ();
                    });
                }
            }

            // Ribbons: the geometry comes from the text views' line layout, so it is computed in
            // a tick (before layout) and the draw funcs only paint it; see attach_ribbon.
            if (rib_l != null) {
                attach_ribbon (rib_l, (h) => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var o = ours_ref.get_obj () as Gtk.TextView;
                    var wt = working_ref.get_obj () as Gtk.TextView;
                    if (v == null || o == null || wt == null || v.document == null) {
                        return new Gee.ArrayList<RibbonSpec> ();
                    }
                    var wspans = live_working_spans (wt.get_buffer (), v.document, working_fill);
                    return compute_visible_ribbons (o, v.ours_spans, wt, wspans, v, true, h);
                });
                attach_ribbon_markers (rib_l, vm_ref, true);
            }
            if (rib_r != null) {
                attach_ribbon (rib_r, (h) => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var wt = working_ref.get_obj () as Gtk.TextView;
                    var th = theirs_ref.get_obj () as Gtk.TextView;
                    if (v == null || wt == null || th == null || v.document == null) {
                        return new Gee.ArrayList<RibbonSpec> ();
                    }
                    var wspans = live_working_spans (wt.get_buffer (), v.document, working_fill);
                    return compute_visible_ribbons (wt, wspans, th, v.theirs_spans, v, false, h);
                });
                attach_ribbon_markers (rib_r, vm_ref, false);
            }
            if (stripe != null) {
                stripe.set_draw_func ((da, cr, w, h) => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var wt = working_ref.get_obj () as Gtk.TextView;
                    var markers = new Gee.ArrayList<RibbonSpec> ();
                    double ts = 0.0, te = 1.0;
                    if (v != null && v.document != null) {
                        int total = (wt != null)
                            ? int.max (1, wt.get_buffer ().get_line_count ())
                            : int.max (1, v.working_lines.size);
                        var spans = (wt != null)
                            ? live_working_spans (wt.get_buffer (), v.document, working_fill)
                            : v.document.get_working_spans ();
                        for (int i = 0; i < spans.size; i++) {
                            var sp = spans.get (i);
                            double y = ((double) sp.start_line / (double) total).clamp (0.0, 1.0);
                            double bh = ((double) int.max (1, sp.end_line - sp.start_line) / (double) total).clamp (0.005, 1.0);
                            bool res = v.document.regions.get (sp.region_index).is_resolved;
                            markers.add (new RibbonSpec.marker (y, bh, res ? "added" : "conflict"));
                        }
                        if (wt != null) {
                            var sw = wt.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
                            if (sw != null) {
                                var adj = sw.get_vadjustment ();
                                double upper = double.max (1.0, adj.get_upper ());
                                ts = (adj.get_value () / upper).clamp (0.0, 1.0);
                                te = ((adj.get_value () + adj.get_page_size ()) / upper).clamp (ts, 1.0);
                            }
                        }
                    }
                    Renderers.draw_overview_stripe (da, cr, w, h, markers, ts, te);
                });
            }

            // Synchronize document_loaded -> populate all 3 panes & switch stack
            var view_ref = new WeakObjectRef (view);
            vm.document_loaded.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                var stk = stack_ref.get_obj () as Gtk.Stack;
                var vv = view_ref.get_obj () as ConflictSolverView;
                if (v == null) {
                    return;
                }
                if (stk != null) {
                    stk.set_visible_child_name (
                        v.is_submodule_conflict ? "submodule" : (v.file_level_only ? "file_level" : "editor")
                    );
                }
                if ((v.file_level_only || v.is_submodule_conflict) && vv != null) {
                    if (v.is_submodule_conflict) {
                        update_submodule_page (vv, v);
                    } else {
                        update_file_level_page (vv, v);
                    }
                    ours_fill.cancel ();
                    working_fill.cancel ();
                    theirs_fill.cancel ();
                    var bp = base_panel_ref.get_obj () as Gtk.Box;
                    if (bp != null) bp.set_visible (false);
                } else {
                    populate_pane_chunked (ours_ref.get_obj () as Gtk.TextView, v.ours_lines,
                        differing_spans (v.ours_spans, v.document, true), v.document, false, ours_fill);
                    populate_pane_chunked (theirs_ref.get_obj () as Gtk.TextView, v.theirs_lines,
                        differing_spans (v.theirs_spans, v.document, false), v.document, false, theirs_fill);
                    render_working_pane (working_ref.get_obj () as Gtk.TextView, v, working_fill, true);
                    sync_base_changes_panel (
                        base_panel_ref.get_obj () as Gtk.Box,
                        base_tv_ref.get_obj () as Gtk.TextView,
                        v
                    );
                }
                var rl = rib_l_ref.get_obj () as Gtk.DrawingArea;
                var rr = rib_r_ref.get_obj () as Gtk.DrawingArea;
                var st = stripe_ref.get_obj () as Gtk.DrawingArea;
                refresh_ribbon (rl);
                refresh_ribbon (rr);
                if (st != null) st.queue_draw ();
            });

            vm.region_replaced.connect ((r_idx) => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && !v.file_level_only) {
                    replace_region_in_buffer (working_ref.get_obj () as Gtk.TextView, v, working_fill, r_idx);
                    var rl = rib_l_ref.get_obj () as Gtk.DrawingArea;
                    var rr = rib_r_ref.get_obj () as Gtk.DrawingArea;
                    var st = stripe_ref.get_obj () as Gtk.DrawingArea;
                    refresh_ribbon (rl);
                    refresh_ribbon (rr);
                    if (st != null) st.queue_draw ();
                }
            });

            vm.region_edited.connect (() => {
                var rl = rib_l_ref.get_obj () as Gtk.DrawingArea;
                var rr = rib_r_ref.get_obj () as Gtk.DrawingArea;
                var st = stripe_ref.get_obj () as Gtk.DrawingArea;
                refresh_ribbon (rl);
                refresh_ribbon (rr);
                if (st != null) st.queue_draw ();
            });

            vm.regions_updated.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && !v.file_level_only) {
                    for (int i = 0; i < (v.document != null ? v.document.region_count : 0); i++) {
                        replace_region_in_buffer (working_ref.get_obj () as Gtk.TextView, v, working_fill, i);
                    }
                    var rl = rib_l_ref.get_obj () as Gtk.DrawingArea;
                    var rr = rib_r_ref.get_obj () as Gtk.DrawingArea;
                    var st = stripe_ref.get_obj () as Gtk.DrawingArea;
                    refresh_ribbon (rl);
                    refresh_ribbon (rr);
                    if (st != null) st.queue_draw ();
                }
            });

            vm.base_regions_updated.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && !v.file_level_only) {
                    sync_base_changes_panel (
                        base_panel_ref.get_obj () as Gtk.Box,
                        base_tv_ref.get_obj () as Gtk.TextView,
                        v
                    );
                }
            });

            vm.notify["show-base-changes"].connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && !v.file_level_only) {
                    sync_base_changes_panel (
                        base_panel_ref.get_obj () as Gtk.Box,
                        base_tv_ref.get_obj () as Gtk.TextView,
                        v
                    );
                }
            });

            // File switcher dropdown + prev/next buttons
            if (file_dd != null) {
                var dd_ref = new WeakObjectRef (file_dd);
                var syncing_dd = new bool[1];
                syncing_dd[0] = false;
                sync_file_dropdown (file_dd, vm, syncing_dd);
                vm.file_list_changed.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var d = dd_ref.get_obj () as Gtk.DropDown;
                    if (v != null && d != null) {
                        sync_file_dropdown (d, v, syncing_dd);
                    }
                });
                file_dd.notify["selected"].connect (() => {
                    if (syncing_dd[0]) {
                        return;
                    }
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var d = dd_ref.get_obj () as Gtk.DropDown;
                    var w = win_ref.get_window ();
                    if (v != null && d != null && w != null) {
                        uint idx = d.get_selected ();
                        if (idx < v.conflicted_files.size) {
                            switch_file_with_confirm.begin (w, v, v.conflicted_files.get ((int) idx));
                        }
                    }
                });
            }
            if (prev_file_btn != null) {
                vm.bind_property ("can-prev-file", prev_file_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                prev_file_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var w = win_ref.get_window ();
                    if (v != null && w != null && v.current_file_index > 0) {
                        switch_file_with_confirm.begin (w, v, v.conflicted_files.get (v.current_file_index - 1));
                    }
                });
            }
            if (next_file_btn != null) {
                vm.bind_property ("can-next-file", next_file_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                next_file_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var w = win_ref.get_window ();
                    if (v != null && w != null && v.current_file_index + 1 < v.conflicted_files.size) {
                        switch_file_with_confirm.begin (w, v, v.conflicted_files.get (v.current_file_index + 1));
                    }
                });
            }

            // Disk conflict & save error prompts
            vm.disk_conflict_detected.connect ((path) => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                var w = win_ref.get_window ();
                if (v != null && w != null) {
                    prompt_disk_conflict.begin (w, v, path);
                }
            });
            vm.save_failed.connect ((title, body) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    Confirm.inform.begin (w, title, body);
                }
            });

            resolved_cont_btn.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                var w = win_ref.get_window ();
                if (v != null) {
                    v.continue_operation.begin ((o, r) => {
                        v.continue_operation.end (r);
                        var w2 = win_ref.get_window ();
                        if (w2 != null && v.session.operation.kind == RepoState.CLEAN) {
                            w2.close ();
                        }
                    });
                }
                if (w != null) {}
            });

            // Toolbar button & view.* action wiring
            var wf_ref = new WeakObjectRef (working_fill);
            wire_toolbar_and_actions (builder, window, vm, view_actions, working_ref, vm_ref, win_ref, wf_ref);
        }

        private static void wire_toolbar_and_actions (
            Gtk.Builder builder,
            Gtk.Window window,
            ConflictSolverViewModel vm,
            GLib.SimpleActionGroup actions,
            WeakObjectRef working_ref,
            WeakObjectRef vm_ref,
            WeakWindowRef win_ref,
            WeakObjectRef wf_ref
        ) {
            var save_btn = builder.get_object ("conflict_save_btn") as Gtk.Button;
            if (save_btn != null) {
                save_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) v.save.begin (false);
                });
            }
            var tl_btn = builder.get_object ("conflict_take_left_btn") as Gtk.Button;
            if (tl_btn != null) {
                tl_btn.clicked.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.CURRENT));
            }
            var tr_btn = builder.get_object ("conflict_take_right_btn") as Gtk.Button;
            if (tr_btn != null) {
                tr_btn.clicked.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.INCOMING));
            }
            var tlr_btn = builder.get_object ("conflict_take_left_right_btn") as Gtk.Button;
            if (tlr_btn != null) {
                tlr_btn.clicked.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.CURRENT_THEN_INCOMING));
            }
            var trl_btn = builder.get_object ("conflict_take_right_left_btn") as Gtk.Button;
            if (trl_btn != null) {
                trl_btn.clicked.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.INCOMING_THEN_CURRENT));
            }
            var prev_c_btn = builder.get_object ("conflict_prev_conflict_btn") as Gtk.Button;
            if (prev_c_btn != null) {
                prev_c_btn.clicked.connect (() => jump_region (vm_ref, working_ref, wf_ref, true, true));
            }
            var next_c_btn = builder.get_object ("conflict_next_conflict_btn") as Gtk.Button;
            if (next_c_btn != null) {
                next_c_btn.clicked.connect (() => jump_region (vm_ref, working_ref, wf_ref, true, false));
            }
            var prev_ch_btn = builder.get_object ("conflict_prev_change_btn") as Gtk.Button;
            if (prev_ch_btn != null) {
                prev_ch_btn.clicked.connect (() => jump_region (vm_ref, working_ref, wf_ref, false, true));
            }
            var next_ch_btn = builder.get_object ("conflict_next_change_btn") as Gtk.Button;
            if (next_ch_btn != null) {
                next_ch_btn.clicked.connect (() => jump_region (vm_ref, working_ref, wf_ref, false, false));
            }

            if (actions.lookup_action ("save") == null) {
                var a = new GLib.SimpleAction ("save", null);
                vm.bind_property ("can-save", a, "enabled", GLib.BindingFlags.SYNC_CREATE);
                a.activate.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) v.save.begin (false);
                });
                actions.add_action (a);
            }
            if (actions.lookup_action ("save_close") == null) {
                var a = new GLib.SimpleAction ("save_close", null);
                vm.bind_property ("can-save", a, "enabled", GLib.BindingFlags.SYNC_CREATE);
                a.activate.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) {
                        v.save.begin (false, (o, r) => {
                            bool ok = v.save.end (r);
                            var w = win_ref.get_window ();
                            if (ok && w != null) w.close ();
                        });
                    }
                });
                actions.add_action (a);
            }
            if (actions.lookup_action ("reload") == null) {
                var a = new GLib.SimpleAction ("reload", null);
                a.activate.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) v.reload.begin ();
                });
                actions.add_action (a);
            }
            if (actions.lookup_action ("undo") == null) {
                var a = new GLib.SimpleAction ("undo", null);
                a.activate.connect (() => {
                    var t = working_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var wf = wf_ref.get_obj () as PaneFillState;
                    if (t != null && t.get_buffer ().get_can_undo ()) {
                        var b = t.get_buffer ();
                        b.undo ();
                        sync_regions_from_buffer (b, wf, v);
                        return;
                    }
                    if (v != null) v.undo_region ();
                });
                actions.add_action (a);
            }
            if (actions.lookup_action ("redo") == null) {
                var a = new GLib.SimpleAction ("redo", null);
                a.activate.connect (() => {
                    var t = working_ref.get_obj () as Gtk.TextView;
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    var wf = wf_ref.get_obj () as PaneFillState;
                    if (t != null && t.get_buffer ().get_can_redo ()) {
                        var b = t.get_buffer ();
                        b.redo ();
                        sync_regions_from_buffer (b, wf, v);
                        return;
                    }
                    if (v != null) v.redo_region ();
                });
                actions.add_action (a);
            }
            if (actions.lookup_action ("prev_conflict") == null) {
                var a = new GLib.SimpleAction ("prev_conflict", null);
                a.activate.connect (() => jump_region (vm_ref, working_ref, wf_ref, true, true));
                actions.add_action (a);
            }
            if (actions.lookup_action ("next_conflict") == null) {
                var a = new GLib.SimpleAction ("next_conflict", null);
                a.activate.connect (() => jump_region (vm_ref, working_ref, wf_ref, true, false));
                actions.add_action (a);
            }
            if (actions.lookup_action ("prev_change") == null) {
                var a = new GLib.SimpleAction ("prev_change", null);
                a.activate.connect (() => jump_region (vm_ref, working_ref, wf_ref, false, true));
                actions.add_action (a);
            }
            if (actions.lookup_action ("next_change") == null) {
                var a = new GLib.SimpleAction ("next_change", null);
                a.activate.connect (() => jump_region (vm_ref, working_ref, wf_ref, false, false));
                actions.add_action (a);
            }
            if (actions.lookup_action ("take_left") == null) {
                var a = new GLib.SimpleAction ("take_left", null);
                a.activate.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.CURRENT));
                actions.add_action (a);
            }
            if (actions.lookup_action ("take_right") == null) {
                var a = new GLib.SimpleAction ("take_right", null);
                a.activate.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.INCOMING));
                actions.add_action (a);
            }
            if (actions.lookup_action ("take_left_right") == null) {
                var a = new GLib.SimpleAction ("take_left_right", null);
                a.activate.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.CURRENT_THEN_INCOMING));
                actions.add_action (a);
            }
            if (actions.lookup_action ("take_right_left") == null) {
                var a = new GLib.SimpleAction ("take_right_left", null);
                a.activate.connect (() => take_cursor_region (vm_ref, working_ref, wf_ref, ConflictChoice.INCOMING_THEN_CURRENT));
                actions.add_action (a);
            }
            var base_btn = builder.get_object ("conflict_base_changes_btn") as Gtk.ToggleButton;
            if (actions.lookup_action ("base_changes") == null && base_btn != null) {
                var b_ref = new WeakObjectRef (base_btn);
                var a = new GLib.SimpleAction ("base_changes", null);
                a.activate.connect (() => {
                    var b = b_ref.get_obj () as Gtk.ToggleButton;
                    if (b != null && b.get_sensitive ()) b.set_active (!b.get_active ());
                });
                actions.add_action (a);
            }
            string[] view_act_names = {
                "view_left_merge", "view_all", "view_merge_right", "view_merge_below"
            };
            string[] view_btn_ids = {
                "conflict_view_left_merge", "conflict_view_all",
                "conflict_view_merge_right", "conflict_view_merge_below"
            };
            for (int i = 0; i < view_act_names.length; i++) {
                if (actions.lookup_action (view_act_names[i]) == null) {
                    var tb = builder.get_object (view_btn_ids[i]) as Gtk.ToggleButton;
                    if (tb != null) {
                        var t_ref = new WeakObjectRef (tb);
                        var a = new GLib.SimpleAction (view_act_names[i], null);
                        a.activate.connect (() => {
                            var t = t_ref.get_obj () as Gtk.ToggleButton;
                            if (t != null) t.set_active (true);
                        });
                        actions.add_action (a);
                    }
                }
            }
            var wrap_list = new Gee.ArrayList<Gtk.TextView> ();
            foreach (var id in new string[] { "conflict_ours_view", "conflict_working_view", "conflict_theirs_view" }) {
                var tv_w = builder.get_object (id) as Gtk.TextView;
                if (tv_w != null) {
                    wrap_list.add (tv_w);
                }
            }
            EditorHelpers.bind_word_wrap (null, actions, wrap_list.to_array ());
            if (actions.lookup_action ("ignore_ws") == null) {
                var a = new GLib.SimpleAction ("ignore_ws", null);
                a.activate.connect (() => {
                    var v = vm_ref.get_obj () as ConflictSolverViewModel;
                    if (v != null) v.ignore_whitespace = !v.ignore_whitespace;
                });
                actions.add_action (a);
            }
        }

        private static Gtk.Box build_file_level_page (ConflictSolverView view, ConflictSolverViewModel vm) {
            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
            page.set_valign (Gtk.Align.CENTER);
            page.set_halign (Gtk.Align.CENTER);
            page.set_margin_start (32);
            page.set_margin_end (32);

            var title = new Gtk.Label (_("File-Level Conflict"));
            title.add_css_class ("title-2");
            var reason_lbl = new Gtk.Label ("");
            reason_lbl.set_wrap (true);
            reason_lbl.add_css_class ("sg-muted");
            var ours_lbl = new Gtk.Label ("");
            var base_lbl = new Gtk.Label ("");
            var theirs_lbl = new Gtk.Label ("");
            page.set_data<Gtk.Label> ("reason_lbl", reason_lbl);
            page.set_data<Gtk.Label> ("ours_lbl", ours_lbl);
            page.set_data<Gtk.Label> ("base_lbl", base_lbl);
            page.set_data<Gtk.Label> ("theirs_lbl", theirs_lbl);

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            btn_row.set_halign (Gtk.Align.CENTER);
            var b_curr = new Gtk.Button.with_label (_("Use Current"));
            b_curr.add_css_class ("sg-primary-btn");
            var b_inc = new Gtk.Button.with_label (_("Use Incoming"));
            var b_del = new Gtk.Button.with_label (_("Delete File"));
            b_del.add_css_class ("sg-danger-btn");
            var b_rst = new Gtk.Button.with_label (_("Restart Merge"));
            btn_row.append (b_curr);
            btn_row.append (b_inc);
            btn_row.append (b_del);
            btn_row.append (b_rst);

            view.file_curr_btn = b_curr;
            view.file_inc_btn = b_inc;
            view.file_del_btn = b_del;
            view.file_restart_btn = b_rst;
            page.set_data<Gtk.Widget> ("file_page_marker", title);

            var vm_ref = new WeakObjectRef (vm);
            b_curr.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && v.classification != null) {
                    v.resolve_file_level.begin (v.classification.current_resolution);
                }
            });
            b_inc.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null && v.classification != null) {
                    v.resolve_file_level.begin (v.classification.incoming_resolution);
                }
            });
            b_del.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null) {
                    v.resolve_file_level.begin (ConflictResolutionKind.DELETE);
                }
            });
            b_rst.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null) {
                    v.restart_merge.begin ();
                }
            });

            page.append (title);
            page.append (reason_lbl);
            page.append (ours_lbl);
            page.append (base_lbl);
            page.append (theirs_lbl);
            page.append (btn_row);
            return page;
        }

        private static void update_file_level_page (ConflictSolverView view, ConflictSolverViewModel vm) {
            if (view.content_stack == null) {
                return;
            }
            var page = view.content_stack.get_child_by_name ("file_level") as Gtk.Box;
            if (page == null) {
                return;
            }
            var reason_lbl = page.get_data<Gtk.Label> ("reason_lbl");
            var ours_lbl = page.get_data<Gtk.Label> ("ours_lbl");
            var base_lbl = page.get_data<Gtk.Label> ("base_lbl");
            var theirs_lbl = page.get_data<Gtk.Label> ("theirs_lbl");
            if (reason_lbl != null && vm.classification != null) reason_lbl.set_text (vm.classification.reason);
            if (ours_lbl != null) ours_lbl.set_text (vm.ours_desc);
            if (base_lbl != null) base_lbl.set_text (vm.base_desc);
            if (theirs_lbl != null) theirs_lbl.set_text (vm.theirs_desc);
            if (vm.classification != null) {
                if (view.file_curr_btn != null) view.file_curr_btn.set_label (vm.classification.current_button_label);
                if (view.file_inc_btn != null) {
                    bool show_inc = (vm.classification.incoming_button_label != "");
                    view.file_inc_btn.set_visible (show_inc);
                    if (show_inc) {
                        view.file_inc_btn.set_label (vm.classification.incoming_button_label);
                    }
                }
                if (view.file_del_btn != null) view.file_del_btn.set_visible (vm.classification.show_delete_button);
            }
        }

        private static Gtk.Box build_submodule_commit_card (string heading, out Gtk.Label oid_lbl,
                                                            out Gtk.Label subj_lbl, out Gtk.Label meta_lbl) {
            var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            card.add_css_class ("sg-card");
            card.set_hexpand (true);
            card.set_margin_start (4);
            card.set_margin_end (4);

            var hdr = new Gtk.Label (heading);
            hdr.set_xalign (0);
            hdr.add_css_class ("sg-h3");

            oid_lbl = new Gtk.Label ("");
            oid_lbl.set_xalign (0);
            oid_lbl.set_selectable (true);
            oid_lbl.add_css_class ("sg-monospace");

            subj_lbl = new Gtk.Label ("");
            subj_lbl.set_xalign (0);
            subj_lbl.set_wrap (true);
            subj_lbl.set_wrap_mode (Pango.WrapMode.WORD_CHAR);

            meta_lbl = new Gtk.Label ("");
            meta_lbl.set_xalign (0);
            meta_lbl.add_css_class ("sg-muted");
            meta_lbl.set_wrap (true);

            card.append (hdr);
            card.append (oid_lbl);
            card.append (subj_lbl);
            card.append (meta_lbl);
            return card;
        }

        private static async void resolve_submodule_with_guard (
            WeakObjectRef view_ref,
            WeakWindowRef win_ref,
            ConflictSolverViewModel vm,
            Oid target_oid
        ) {
            var win = win_ref.get_window ();
            var vv = view_ref.get_obj () as ConflictSolverView;
            AppServices? srv = (vv != null && vv.context != null) ? vv.context.services : null;
            if (vm.submodule_checkout && win != null) {
                bool ok = yield SubmoduleActions.confirm_guard (
                    win,
                    srv,
                    vm.session,
                    SubmoduleGuardActionKind.UPDATE,
                    { vm.current_path }
                );
                if (!ok) {
                    return;
                }
            }
            yield vm.resolve_submodule_commit (target_oid, vm.submodule_checkout);
        }

        private static Gtk.Widget build_submodule_page (
            ConflictSolverView view,
            ConflictSolverViewModel vm,
            WeakWindowRef win_ref
        ) {
            var sc = new Gtk.ScrolledWindow ();
            sc.set_hexpand (true);
            sc.set_vexpand (true);
            sc.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);

            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 14);
            page.set_valign (Gtk.Align.CENTER);
            page.set_halign (Gtk.Align.CENTER);
            page.set_margin_start (32);
            page.set_margin_end (32);
            page.set_margin_top (24);
            page.set_margin_bottom (24);
            page.set_size_request (740, -1);

            var title = new Gtk.Label (_("Submodule Pointer Conflict"));
            title.add_css_class ("sg-h2");
            title.set_xalign (0);

            var path_lbl = new Gtk.Label ("");
            path_lbl.set_xalign (0);
            path_lbl.add_css_class ("sg-monospace");

            var hint_lbl = new Gtk.Label ("");
            hint_lbl.set_xalign (0);
            hint_lbl.set_wrap (true);
            hint_lbl.add_css_class ("sg-muted");

            var cards_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            cards_row.set_homogeneous (true);
            Gtk.Label base_oid_lbl, base_subj_lbl, base_meta_lbl;
            Gtk.Label curr_oid_lbl, curr_subj_lbl, curr_meta_lbl;
            Gtk.Label inc_oid_lbl, inc_subj_lbl, inc_meta_lbl;
            cards_row.append (build_submodule_commit_card (_("Base"), out base_oid_lbl, out base_subj_lbl, out base_meta_lbl));
            cards_row.append (build_submodule_commit_card (_("Current"), out curr_oid_lbl, out curr_subj_lbl, out curr_meta_lbl));
            cards_row.append (build_submodule_commit_card (_("Incoming"), out inc_oid_lbl, out inc_subj_lbl, out inc_meta_lbl));

            var checkout_cb = new Gtk.CheckButton.with_label (_("Check out this commit in the submodule"));
            vm.bind_property ("submodule-checkout", checkout_cb, "active",
                              GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);

            var btn_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            btn_row.set_halign (Gtk.Align.CENTER);
            var b_curr = new Gtk.Button.with_label (_("Use Current"));
            b_curr.add_css_class ("sg-primary-btn");
            var b_inc = new Gtk.Button.with_label (_("Use Incoming"));
            var b_base = new Gtk.Button.with_label (_("Use Base"));
            var b_choose = new Gtk.MenuButton ();
            b_choose.set_label (_("Choose Commit…"));
            var b_del = new Gtk.Button.with_label (_("Remove Submodule Entry"));
            b_del.add_css_class ("sg-danger-btn");
            b_del.set_visible (false);

            var picker_pop = new Gtk.Popover ();
            var pop_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            pop_box.set_size_request (440, 280);
            pop_box.set_margin_start (8);
            pop_box.set_margin_end (8);
            pop_box.set_margin_top (8);
            pop_box.set_margin_bottom (8);
            var filter_entry = new Gtk.SearchEntry ();
            filter_entry.set_placeholder_text (_("Filter recent commits by commit ID, subject, or author…"));
            var pop_sw = new Gtk.ScrolledWindow ();
            pop_sw.set_vexpand (true);
            var pop_list = new Gtk.ListBox ();
            pop_list.set_selection_mode (Gtk.SelectionMode.NONE);
            pop_sw.set_child (pop_list);
            pop_box.append (filter_entry);
            pop_box.append (pop_sw);
            picker_pop.set_child (pop_box);
            b_choose.set_popover (picker_pop);

            btn_row.append (b_curr);
            btn_row.append (b_inc);
            btn_row.append (b_base);
            btn_row.append (b_choose);
            btn_row.append (b_del);

            page.set_data<Gtk.Label> ("sm_path_lbl", path_lbl);
            page.set_data<Gtk.Label> ("sm_hint_lbl", hint_lbl);
            page.set_data<Gtk.Label> ("sm_base_oid", base_oid_lbl);
            page.set_data<Gtk.Label> ("sm_base_subj", base_subj_lbl);
            page.set_data<Gtk.Label> ("sm_base_meta", base_meta_lbl);
            page.set_data<Gtk.Label> ("sm_curr_oid", curr_oid_lbl);
            page.set_data<Gtk.Label> ("sm_curr_subj", curr_subj_lbl);
            page.set_data<Gtk.Label> ("sm_curr_meta", curr_meta_lbl);
            page.set_data<Gtk.Label> ("sm_inc_oid", inc_oid_lbl);
            page.set_data<Gtk.Label> ("sm_inc_subj", inc_subj_lbl);
            page.set_data<Gtk.Label> ("sm_inc_meta", inc_meta_lbl);
            page.set_data<Gtk.Button> ("sm_btn_curr", b_curr);
            page.set_data<Gtk.Button> ("sm_btn_inc", b_inc);
            page.set_data<Gtk.Button> ("sm_btn_base", b_base);
            page.set_data<Gtk.MenuButton> ("sm_btn_choose", b_choose);
            page.set_data<Gtk.Button> ("sm_btn_del", b_del);
            page.set_data<Gtk.ListBox> ("sm_pop_list", pop_list);
            page.set_data<Gtk.SearchEntry> ("sm_filter_entry", filter_entry);
            page.set_data<Gtk.Popover> ("sm_picker_pop", picker_pop);

            var vm_ref = new WeakObjectRef (vm);
            var vv_ref = new WeakObjectRef (view);
            b_curr.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v == null || v.submodule_state == null || v.submodule_state.ours_oid == null) return;
                resolve_submodule_with_guard.begin (vv_ref, win_ref, v, (Oid) v.submodule_state.ours_oid);
            });
            b_inc.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v == null || v.submodule_state == null || v.submodule_state.theirs_oid == null) return;
                resolve_submodule_with_guard.begin (vv_ref, win_ref, v, (Oid) v.submodule_state.theirs_oid);
            });
            b_base.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v == null || v.submodule_state == null || v.submodule_state.base_oid == null) return;
                resolve_submodule_with_guard.begin (vv_ref, win_ref, v, (Oid) v.submodule_state.base_oid);
            });
            b_del.clicked.connect (() => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                if (v != null) {
                    v.resolve_file_level.begin (ConflictResolutionKind.DELETE);
                }
            });

            var pop_list_ref = new WeakObjectRef (pop_list);
            var filter_ref = new WeakObjectRef (filter_entry);
            filter_entry.search_changed.connect (() => {
                var lb = pop_list_ref.get_obj () as Gtk.ListBox;
                var fe = filter_ref.get_obj () as Gtk.SearchEntry;
                if (lb == null || fe == null) return;
                string q = fe.get_text ().strip ().ascii_down ();
                var child = lb.get_first_child ();
                while (child != null) {
                    string? hay = child.get_data<string> ("nogit-filter-hay");
                    child.set_visible (q == "" || (hay != null && q in hay));
                    child = child.get_next_sibling ();
                }
            });

            var pop_ref = new WeakObjectRef (picker_pop);
            pop_list.row_activated.connect ((row) => {
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                var pop = pop_ref.get_obj () as Gtk.Popover;
                if (pop != null) pop.popdown ();
                if (v == null) return;
                string? hex = row.get_data<string> ("nogit-commit-oid");
                if (hex == null || hex == "") return;
                Oid? parsed = Oid.parse (hex);
                if (parsed != null) {
                    resolve_submodule_with_guard.begin (vv_ref, win_ref, v, (Oid) parsed);
                }
            });

            page.append (title);
            page.append (path_lbl);
            page.append (hint_lbl);
            page.append (cards_row);
            page.append (checkout_cb);
            page.append (btn_row);
            sc.set_child (page);
            sc.set_data<Gtk.Box> ("sm_page_box", page);
            return sc;
        }

        private static void set_submodule_card (
            Gtk.Label oid_lbl,
            Gtk.Label subj_lbl,
            Gtk.Label meta_lbl,
            Oid? oid,
            Commit? commit,
            string absent_text
        ) {
            if (oid == null) {
                oid_lbl.set_text ("—");
                subj_lbl.set_text (absent_text);
                meta_lbl.set_text ("");
                return;
            }
            oid_lbl.set_text (((Oid) oid).short_hex ());
            if (commit != null) {
                subj_lbl.set_text (commit.subject);
                string dt = commit.author.when.format ("%Y-%m-%d %H:%M") ?? "";
                meta_lbl.set_text ("%s · %s".printf (commit.author.name, dt));
            } else {
                subj_lbl.set_text (_("Commit metadata unavailable locally"));
                meta_lbl.set_text (_("Fetch the submodule to inspect commit details."));
            }
        }

        private static void update_submodule_page (ConflictSolverView view, ConflictSolverViewModel vm) {
            if (view.sub_page == null) {
                return;
            }
            var page = view.sub_page.get_data<Gtk.Box> ("sm_page_box");
            if (page == null) {
                return;
            }
            var st = vm.submodule_state;
            if (st == null) {
                return;
            }
            page.get_data<Gtk.Label> ("sm_path_lbl")?.set_text (st.sub_path);
            page.get_data<Gtk.Label> ("sm_hint_lbl")?.set_text (st.contains_hint);

            set_submodule_card (
                page.get_data<Gtk.Label> ("sm_base_oid"),
                page.get_data<Gtk.Label> ("sm_base_subj"),
                page.get_data<Gtk.Label> ("sm_base_meta"),
                st.base_oid, st.base_commit, _("No common base")
            );
            set_submodule_card (
                page.get_data<Gtk.Label> ("sm_curr_oid"),
                page.get_data<Gtk.Label> ("sm_curr_subj"),
                page.get_data<Gtk.Label> ("sm_curr_meta"),
                st.ours_oid, st.ours_commit, _("Absent in Current")
            );
            set_submodule_card (
                page.get_data<Gtk.Label> ("sm_inc_oid"),
                page.get_data<Gtk.Label> ("sm_inc_subj"),
                page.get_data<Gtk.Label> ("sm_inc_meta"),
                st.theirs_oid, st.theirs_commit, _("Absent in Incoming")
            );

            var b_curr = page.get_data<Gtk.Button> ("sm_btn_curr");
            var b_inc = page.get_data<Gtk.Button> ("sm_btn_inc");
            var b_base = page.get_data<Gtk.Button> ("sm_btn_base");
            var b_choose = page.get_data<Gtk.MenuButton> ("sm_btn_choose");
            var b_del = page.get_data<Gtk.Button> ("sm_btn_del");
            if (b_curr != null) {
                b_curr.set_visible (st.has_ours);
                b_curr.set_sensitive (st.has_ours);
            }
            if (b_inc != null) {
                b_inc.set_visible (st.has_theirs);
                b_inc.set_sensitive (st.has_theirs);
            }
            if (b_base != null) {
                b_base.set_visible (st.has_base);
                b_base.set_sensitive (st.has_base);
            }
            if (b_del != null) {
                b_del.set_visible (!st.has_ours || !st.has_theirs);
            }
            if (b_choose != null) {
                b_choose.set_sensitive (st.recent_commits.size > 0);
            }

            var pop_list = page.get_data<Gtk.ListBox> ("sm_pop_list");
            var filter_entry = page.get_data<Gtk.SearchEntry> ("sm_filter_entry");
            if (filter_entry != null) {
                filter_entry.set_text ("");
            }
            if (pop_list != null) {
                while (pop_list.get_first_child () != null) {
                    pop_list.remove (pop_list.get_first_child ());
                }
                foreach (var cm in st.recent_commits) {
                    var row = new Gtk.ListBoxRow ();
                    row.set_data<string> ("nogit-commit-oid", cm.oid.hex);
                    row.set_data<string> ("nogit-filter-hay", "%s %s %s".printf (
                        cm.oid.hex, cm.subject, cm.author.name
                    ).ascii_down ());

                    var rb = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    rb.set_margin_start (6);
                    rb.set_margin_end (6);
                    rb.set_margin_top (4);
                    rb.set_margin_bottom (4);

                    var ol = new Gtk.Label (cm.oid.short_hex ());
                    ol.add_css_class ("sg-monospace");
                    var sl = new Gtk.Label (cm.subject);
                    sl.set_xalign (0);
                    sl.set_hexpand (true);
                    sl.set_ellipsize (Pango.EllipsizeMode.END);
                    var al = new Gtk.Label (cm.author.name);
                    al.add_css_class ("sg-muted");

                    rb.append (ol);
                    rb.append (sl);
                    rb.append (al);
                    row.set_child (rb);
                    pop_list.append (row);
                }
            }
        }

        private static void sync_file_dropdown (
            Gtk.DropDown dd,
            ConflictSolverViewModel vm,
            bool[] syncing
        ) {
            syncing[0] = true;
            var model = new Gtk.StringList (null);
            foreach (string item in vm.file_switcher_items) {
                model.append (item);
            }
            dd.set_model (model);
            dd.set_selected ((uint) vm.current_file_index);
            syncing[0] = false;
        }

        private static async void switch_file_with_confirm (
            Gtk.Window win,
            ConflictSolverViewModel vm,
            string target_path
        ) {
            if (target_path == vm.current_path) {
                return;
            }
            if (vm.is_dirty ()) {
                bool ok = yield Confirm.ask (
                    win,
                    _("Unsaved Changes"),
                    _("Discard unsaved edits to %s?").printf (vm.dirty_target_name ()),
                    _("Discard"),
                    _("Cancel")
                );
                if (!ok) {
                    return;
                }
            }
            yield vm.select_file (target_path);
        }

        private static async void prompt_disk_conflict (
            Gtk.Window win,
            ConflictSolverViewModel vm,
            string path
        ) {
            string name = GLib.Path.get_basename (path);
            int choice = yield Confirm.choose (
                win,
                _("File Changed on Disk"),
                _("%s changed on disk since it was loaded: Reload or Overwrite?").printf (name),
                { "Cancel", "Reload", "Overwrite" },
                1,
                0
            );
            if (choice == 1) {
                yield vm.reload ();
            } else if (choice == 2) {
                yield vm.save (true);
            }
        }

        private static int find_region_at_iter (
            PaneFillState fill,
            Gtk.TextBuffer buf,
            Gtk.TextIter iter
        ) {
            foreach (var rm in fill.marks) {
                if (rm == null || rm.start.get_deleted () || rm.end.get_deleted ()) {
                    continue;
                }
                Gtk.TextIter s_it, e_it;
                buf.get_iter_at_mark (out s_it, rm.start);
                buf.get_iter_at_mark (out e_it, rm.end);
                if (rm.empty_in_buffer) {
                    if (iter.equal (s_it)) {
                        return rm.region_index;
                    }
                } else if (iter.compare (s_it) >= 0 && iter.compare (e_it) <= 0) {
                    return rm.region_index;
                }
            }
            return -1;
        }

        private static Gee.List<ConflictLineSpan> live_working_spans (
            Gtk.TextBuffer buf,
            ConflictDocument doc,
            PaneFillState fill
        ) {
            var doc_spans = doc.get_working_spans ();
            if (fill.marks.size == 0) {
                return doc_spans;
            }
            var out_spans = new Gee.ArrayList<ConflictLineSpan> ();
            for (int i = 0; i < doc.region_count; i++) {
                var rm = (i < fill.marks.size) ? fill.marks.get (i) : null;
                if (rm != null && !rm.start.get_deleted () && !rm.end.get_deleted ()) {
                    Gtk.TextIter s_it, e_it;
                    buf.get_iter_at_mark (out s_it, rm.start);
                    buf.get_iter_at_mark (out e_it, rm.end);
                    int s_line = s_it.get_line ();
                    int e_line = rm.empty_in_buffer ? s_line : (e_it.get_line () + 1);
                    out_spans.add (new ConflictLineSpan (i, s_line, e_line));
                } else if (i < doc_spans.size) {
                    out_spans.add (doc_spans.get (i));
                }
            }
            return out_spans;
        }

        private static void take_cursor_region (
            WeakObjectRef vm_ref,
            WeakObjectRef working_ref,
            WeakObjectRef wf_ref,
            ConflictChoice choice
        ) {
            var v = vm_ref.get_obj () as ConflictSolverViewModel;
            var wt = working_ref.get_obj () as Gtk.TextView;
            var working_fill = wf_ref.get_obj () as PaneFillState;
            if (v == null || v.document == null || v.file_level_only) {
                return;
            }
            int idx = -1;
            if (working_fill != null && working_fill.target_region >= 0
                && working_fill.target_region < v.document.region_count) {
                idx = working_fill.target_region;
            } else if (wt != null && working_fill != null) {
                var buf = wt.get_buffer ();
                Gtk.TextIter c_it;
                buf.get_iter_at_offset (out c_it, buf.cursor_position);
                idx = find_region_at_iter (working_fill, buf, c_it);
                if (idx < 0 && v.document.region_count > 0) {
                    var spans = live_working_spans (buf, v.document, working_fill);
                    int cur_line = c_it.get_line ();
                    foreach (var sp in spans) {
                        if (sp.start_line >= cur_line) {
                            idx = sp.region_index;
                            break;
                        }
                    }
                    if (idx < 0 && spans.size > 0) {
                        idx = spans.get (0).region_index;
                    }
                }
            } else {
                idx = v.region_for_line (wt != null ? cursor_line_in (wt) : 0);
            }
            if (idx >= 0) {
                v.take_region (idx, choice);
            }
        }

        private static void jump_region (
            WeakObjectRef vm_ref,
            WeakObjectRef working_ref,
            WeakObjectRef wf_ref,
            bool unresolved_only,
            bool backward
        ) {
            var v = vm_ref.get_obj () as ConflictSolverViewModel;
            var wt = working_ref.get_obj () as Gtk.TextView;
            var working_fill = wf_ref.get_obj () as PaneFillState;
            if (v == null || wt == null || v.document == null) {
                return;
            }
            var spans = (working_fill != null)
                ? live_working_spans (wt.get_buffer (), v.document, working_fill)
                : v.document.get_working_spans ();
            if (spans.size == 0) {
                return;
            }
            int cur = cursor_line_in (wt);
            int target_line = -1;
            if (!backward) {
                foreach (var sp in spans) {
                    bool match = !unresolved_only || !v.document.regions.get (sp.region_index).is_resolved;
                    if (match && sp.start_line > cur) {
                        target_line = sp.start_line;
                        break;
                    }
                }
                if (target_line < 0) {
                    foreach (var sp in spans) {
                        if (!unresolved_only || !v.document.regions.get (sp.region_index).is_resolved) {
                            target_line = sp.start_line;
                            break;
                        }
                    }
                }
            } else {
                for (int i = spans.size - 1; i >= 0; i--) {
                    var sp = spans.get (i);
                    bool match = !unresolved_only || !v.document.regions.get (sp.region_index).is_resolved;
                    if (match && sp.start_line < cur) {
                        target_line = sp.start_line;
                        break;
                    }
                }
                if (target_line < 0) {
                    for (int i = spans.size - 1; i >= 0; i--) {
                        var sp = spans.get (i);
                        if (!unresolved_only || !v.document.regions.get (sp.region_index).is_resolved) {
                            target_line = sp.start_line;
                            break;
                        }
                    }
                }
            }
            if (target_line >= 0) {
                Gtk.TextIter iter;
                wt.get_buffer ().get_iter_at_line (out iter, target_line);
                wt.get_buffer ().place_cursor (iter);
                wt.scroll_to_iter (iter, 0.15, true, 0.0, 0.25);
            }
        }

        private static int cursor_line_in (Gtk.TextView tv) {
            var buf = tv.get_buffer ();
            Gtk.TextIter iter;
            buf.get_iter_at_offset (out iter, buf.cursor_position);
            return iter.get_line ();
        }

        // ---- Chunked buffer filling (>2000 lines) & tagging ------------------------------------

        private static void ensure_conflict_tags (Gtk.TextView? tv) {
            if (tv == null) {
                return;
            }
            var table = tv.get_buffer ().get_tag_table ();
            if (table.lookup ("conflict_unresolved") == null) {
                var t = new Gtk.TextTag ("conflict_unresolved");
                t.paragraph_background = "#3f1f1d";
                table.add (t);
            }
            if (table.lookup ("conflict_resolved") == null) {
                var t = new Gtk.TextTag ("conflict_resolved");
                t.paragraph_background = "#1e3223";
                table.add (t);
            }
            if (table.lookup ("conflict_base") == null) {
                var t = new Gtk.TextTag ("conflict_base");
                t.paragraph_background = "#262834";
                t.style = Pango.Style.ITALIC;
                table.add (t);
            }
        }

        private static void render_working_pane (
            Gtk.TextView? tv,
            ConflictSolverViewModel vm,
            PaneFillState state,
            bool initial_load
        ) {
            if (tv == null || vm.document == null) {
                return;
            }
            populate_pane_chunked (
                tv, vm.working_lines, vm.document.get_working_spans (), vm.document, initial_load, state
            );
        }

        private static void sync_base_changes_panel (
            Gtk.Box? base_panel,
            Gtk.TextView? base_tv,
            ConflictSolverViewModel vm
        ) {
            if (base_panel == null || base_tv == null) {
                return;
            }
            bool visible = (vm.document != null && vm.show_base_changes && vm.base_available);
            base_panel.set_visible (visible);
            if (!visible || vm.document == null) {
                return;
            }
            var sb = new GLib.StringBuilder ();
            var base_spans = new Gee.ArrayList<ConflictLineSpan> ();
            int line = 0;
            int conflict_no = 0;
            for (int r_idx = 0; r_idx < vm.document.regions.size; r_idx++) {
                var reg = vm.document.regions.get (r_idx);
                if (!reg.auto_merged) {
                    conflict_no++;
                }
                if (!reg.auto_merged && reg.aligned_base_lines != null && reg.aligned_base_lines.size > 0) {
                    if (line > 0) {
                        sb.append_c ('\n');
                    }
                    int bs = line;
                    sb.append_printf ("--- Base (Region %d) ---\n", conflict_no);
                    line++;
                    foreach (string bl in reg.aligned_base_lines) {
                        sb.append (bl);
                        sb.append_c ('\n');
                        line++;
                    }
                    sb.append ("------------");
                    line++;
                    base_spans.add (new ConflictLineSpan (r_idx, bs, line));
                }
            }
            var buf = base_tv.get_buffer ();
            buf.set_text (sb.str, -1);
            foreach (var bsp in base_spans) {
                Gtk.TextIter s_it, e_it;
                buf.get_iter_at_line (out s_it, bsp.start_line);
                buf.get_iter_at_line (out e_it, bsp.end_line);
                buf.apply_tag_by_name ("conflict_base", s_it, e_it);
            }
        }

        private static void replace_region_in_buffer (
            Gtk.TextView? tv,
            ConflictSolverViewModel vm,
            PaneFillState fill,
            int region_index
        ) {
            if (tv == null || vm.document == null || region_index < 0 || region_index >= vm.document.regions.size) {
                return;
            }
            if (region_index >= fill.marks.size) {
                return;
            }
            var rm = fill.marks.get (region_index);
            if (rm == null || rm.start.get_deleted () || rm.end.get_deleted ()) {
                return;
            }
            var buf = tv.get_buffer ();
            var reg = vm.document.regions.get (region_index);
            var new_lines = reg.effective_lines (vm.document.marker_size);
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < new_lines.size; i++) {
                if (i > 0) {
                    sb.append_c ('\n');
                }
                sb.append (new_lines.get (i));
            }

            buf.set_data<bool> ("nogit-ed-sync", true);
            buf.begin_user_action ();
            Gtk.TextIter s_it, e_it;
            buf.get_iter_at_mark (out s_it, rm.start);
            buf.get_iter_at_mark (out e_it, rm.end);
            buf.remove_tag_by_name ("conflict_unresolved", s_it, e_it);
            buf.remove_tag_by_name ("conflict_resolved", s_it, e_it);

            if (!rm.empty_in_buffer) {
                buf.delete (ref s_it, ref e_it);
                if (new_lines.size == 0) {
                    if (!s_it.is_end () && s_it.get_char () == '\n') {
                        Gtk.TextIter next_it = s_it;
                        next_it.forward_char ();
                        buf.delete (ref s_it, ref next_it);
                    } else if (!s_it.is_start ()) {
                        Gtk.TextIter prev_it = s_it;
                        prev_it.backward_char ();
                        if (prev_it.get_char () == '\n') {
                            buf.delete (ref prev_it, ref s_it);
                            s_it = prev_it;
                        }
                    }
                    rm.empty_in_buffer = true;
                    buf.move_mark (rm.start, s_it);
                    buf.move_mark (rm.end, s_it);
                } else {
                    buf.insert (ref s_it, sb.str, -1);
                    Gtk.TextIter new_s;
                    buf.get_iter_at_mark (out new_s, rm.start);
                    buf.move_mark (rm.end, s_it);
                    rm.empty_in_buffer = false;
                    buf.apply_tag_by_name (
                        reg.is_resolved ? "conflict_resolved" : "conflict_unresolved", new_s, s_it
                    );
                }
            } else if (new_lines.size > 0) {
                if (!s_it.is_end ()) {
                    sb.append_c ('\n');
                    buf.insert (ref s_it, sb.str, -1);
                    Gtk.TextIter new_s;
                    buf.get_iter_at_mark (out new_s, rm.start);
                    Gtk.TextIter new_e = s_it;
                    new_e.backward_char ();
                    buf.move_mark (rm.end, new_e);
                    rm.empty_in_buffer = false;
                    buf.apply_tag_by_name (
                        reg.is_resolved ? "conflict_resolved" : "conflict_unresolved", new_s, new_e
                    );
                } else {
                    if (!s_it.is_start ()) {
                        buf.insert (ref s_it, "\n", -1);
                    }
                    buf.move_mark (rm.start, s_it);
                    buf.insert (ref s_it, sb.str, -1);
                    Gtk.TextIter new_s;
                    buf.get_iter_at_mark (out new_s, rm.start);
                    buf.move_mark (rm.end, s_it);
                    rm.empty_in_buffer = false;
                    buf.apply_tag_by_name (
                        reg.is_resolved ? "conflict_resolved" : "conflict_unresolved", new_s, s_it
                    );
                }
            }
            buf.end_user_action ();
            buf.set_data<bool> ("nogit-ed-sync", false);
        }

        private static void sync_regions_from_buffer (
            Gtk.TextBuffer buf,
            PaneFillState? fill,
            ConflictSolverViewModel? vm
        ) {
            if (fill == null || vm == null || vm.document == null || vm.file_level_only) {
                return;
            }
            var doc = vm.document;
            foreach (var rm in fill.marks) {
                if (rm == null || rm.start.get_deleted () || rm.end.get_deleted ()
                    || rm.region_index < 0 || rm.region_index >= doc.regions.size) {
                    continue;
                }
                Gtk.TextIter s_it, e_it;
                buf.get_iter_at_mark (out s_it, rm.start);
                buf.get_iter_at_mark (out e_it, rm.end);
                rm.empty_in_buffer = s_it.equal (e_it);
                var lines = new Gee.ArrayList<string> ();
                if (!rm.empty_in_buffer) {
                    string slice = buf.get_text (s_it, e_it, false);
                    foreach (string ln in slice.split ("\n")) {
                        lines.add (ln);
                    }
                }
                vm.mark_region_edited_from_buffer (rm.region_index, lines);
                bool resolved = doc.regions.get (rm.region_index).is_resolved;
                buf.remove_tag_by_name ("conflict_unresolved", s_it, e_it);
                buf.remove_tag_by_name ("conflict_resolved", s_it, e_it);
                if (!rm.empty_in_buffer) {
                    buf.apply_tag_by_name (resolved ? "conflict_resolved" : "conflict_unresolved", s_it, e_it);
                }
            }
            vm.set_buffer_dirty (buf.get_modified () || buf.get_can_undo ());
        }

        private const int CHUNK_THRESHOLD = 2000;
        private const int CHUNK_FIRST = 400;
        private const int CHUNK_STEP = 800;

        private static void create_marks_for_range (
            Gtk.TextBuffer buf,
            Gee.List<ConflictLineSpan> spans,
            PaneFillState state,
            int from_line,
            int to_line_excl
        ) {
            if (!state.track_marks) {
                return;
            }
            foreach (var sp in spans) {
                if (sp.start_line >= from_line && sp.start_line < to_line_excl) {
                    Gtk.TextIter s_it;
                    buf.get_iter_at_line (out s_it, sp.start_line);
                    var sm = new Gtk.TextMark (null, true);
                    buf.add_mark (sm, s_it);
                    var em = new Gtk.TextMark (null, false);
                    buf.add_mark (em, s_it);
                    var rm = new RegionMark ();
                    rm.region_index = sp.region_index;
                    rm.start = sm;
                    rm.end = em;
                    rm.empty_in_buffer = (sp.end_line <= sp.start_line);
                    while (state.marks.size <= sp.region_index) {
                        state.marks.add (null);
                    }
                    state.marks.set (sp.region_index, rm);
                }
                int target_end = (sp.end_line > sp.start_line) ? (sp.end_line - 1) : sp.start_line;
                if (target_end >= from_line && target_end < to_line_excl
                    && sp.region_index < state.marks.size && state.marks.get (sp.region_index) != null) {
                    var rm = state.marks.get (sp.region_index);
                    Gtk.TextIter e_it;
                    buf.get_iter_at_line (out e_it, target_end);
                    if (sp.end_line > sp.start_line && !e_it.ends_line ()) {
                        e_it.forward_to_line_end ();
                    }
                    buf.move_mark (rm.end, e_it);
                }
            }
        }

        private static void populate_pane_chunked (
            Gtk.TextView? tv,
            Gee.List<string> lines,
            Gee.List<ConflictLineSpan> spans,
            ConflictDocument? doc,
            bool clear_modified,
            PaneFillState state,
            Gee.List<ConflictLineSpan>? base_spans = null
        ) {
            if (tv == null) {
                return;
            }
            var buf = tv.get_buffer ();
            state.cancel (buf);
            int my_seq = state.seq;
            buf.set_data<bool> ("nogit-ed-sync", true);

            int total = lines.size;
            int first_n = (total <= CHUNK_THRESHOLD) ? total : CHUNK_FIRST;
            var first_sb = new GLib.StringBuilder ();
            for (int i = 0; i < first_n; i++) {
                if (i > 0) {
                    first_sb.append_c ('\n');
                }
                first_sb.append (lines.get (i));
            }
            if (total > first_n) {
                first_sb.append_c ('\n');
            }
            buf.begin_irreversible_action ();
            buf.set_text (first_sb.str, -1);
            buf.end_irreversible_action ();
            create_marks_for_range (buf, spans, state, 0, first_n);
            apply_tags_for_range (buf, spans, doc, 0, first_n, base_spans);

            if (total <= first_n) {
                if (clear_modified) {
                    buf.set_modified (false);
                }
                buf.set_data<bool> ("nogit-ed-sync", false);
                return;
            }

            // Stream remaining lines cleanly in idle slices
            var tv_ref = new WeakObjectRef (tv);
            var st_ref = new WeakObjectRef (state);
            var doc_ref = new WeakObjectRef (doc);
            var lines_copy = new Gee.ArrayList<string> ();
            lines_copy.add_all (lines);
            var spans_copy = new Gee.ArrayList<ConflictLineSpan> ();
            spans_copy.add_all (spans);
            int offset = first_n;

            state.idle_id = GLib.Idle.add (() => {
                var st = st_ref.get_obj () as PaneFillState;
                var t = tv_ref.get_obj () as Gtk.TextView;
                var d = doc_ref.get_obj () as ConflictDocument;
                if (st == null || t == null || st.seq != my_seq) {
                    return GLib.Source.REMOVE;
                }
                var b = t.get_buffer ();
                b.set_data<bool> ("nogit-ed-sync", true);
                int end = int.min (lines_copy.size, offset + CHUNK_STEP);
                var chunk = new GLib.StringBuilder ();
                for (int i = offset; i < end; i++) {
                    chunk.append (lines_copy.get (i));
                    if (i + 1 < lines_copy.size) {
                        chunk.append_c ('\n');
                    }
                }
                Gtk.TextIter e;
                b.get_end_iter (out e);
                b.begin_irreversible_action ();
                b.insert (ref e, chunk.str, -1);
                b.end_irreversible_action ();
                create_marks_for_range (b, spans_copy, st, offset, end);
                apply_tags_for_range (b, spans_copy, d, offset, end, base_spans);
                offset = end;
                if (offset >= lines_copy.size) {
                    st.idle_id = 0;
                    if (clear_modified) {
                        b.set_modified (false);
                    }
                    b.set_data<bool> ("nogit-ed-sync", false);
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
        }

        private static void apply_tags_for_range (
            Gtk.TextBuffer buf,
            Gee.List<ConflictLineSpan> spans,
            ConflictDocument? doc,
            int from_line,
            int to_line_excl,
            Gee.List<ConflictLineSpan>? base_spans
        ) {
            foreach (var sp in spans) {
                if (sp.end_line <= from_line || sp.start_line >= to_line_excl) {
                    continue;
                }
                int s_line = int.max (sp.start_line, from_line);
                int e_line = int.min (sp.end_line, to_line_excl);
                if (s_line >= e_line) {
                    continue;
                }
                bool resolved = (doc != null && sp.region_index < doc.regions.size
                    && doc.regions.get (sp.region_index).is_resolved);
                string tag_name = resolved ? "conflict_resolved" : "conflict_unresolved";
                Gtk.TextIter iter_s, iter_e;
                buf.get_iter_at_line (out iter_s, s_line);
                buf.get_iter_at_line (out iter_e, e_line);
                buf.apply_tag_by_name (tag_name, iter_s, iter_e);
            }
            if (base_spans != null) {
                foreach (var bsp in base_spans) {
                    if (bsp.end_line <= from_line || bsp.start_line >= to_line_excl) {
                        continue;
                    }
                    int s_line = int.max (bsp.start_line, from_line);
                    int e_line = int.min (bsp.end_line, to_line_excl);
                    if (s_line >= e_line) {
                        continue;
                    }
                    Gtk.TextIter iter_s, iter_e;
                    buf.get_iter_at_line (out iter_s, s_line);
                    buf.get_iter_at_line (out iter_e, e_line);
                    buf.apply_tag_by_name ("conflict_base", iter_s, iter_e);
                }
            }
        }

        private const string RIBBON_CACHE_KEY = "nogit-ribbon-cache";

        /**
         * Paints `da` from cached ribbon geometry that `compute` produces. Computing it reads the
         * text views' line positions, which can validate lines and resize the text views; done
         * from a draw func (mid-paint) that left the neighbouring column unallocated ("Trying to
         * snapshot … without a current allocation"), so refresh_ribbon runs it in a tick, before
         * the frame's layout.
         */
        private static void attach_ribbon (Gtk.DrawingArea da, owned RibbonCompute compute) {
            da.set_data<RibbonCache> (RIBBON_CACHE_KEY, new RibbonCache ((owned) compute));
            da.set_draw_func ((d, cr, w, h) => {
                var c = d.get_data<RibbonCache> (RIBBON_CACHE_KEY);
                Renderers.draw_conflict_ribbons (d, cr, w, h, c != null ? c.specs : new Gee.ArrayList<RibbonSpec> (),
                                                 c != null ? c.hover : -1);
            });
            da.resize.connect ((d, w, h) => { refresh_ribbon ((Gtk.DrawingArea) d); });
            refresh_ribbon (da);
        }

        /** Recomputes a ribbon's geometry at the start of the next frame and redraws it. */
        private static void refresh_ribbon (Gtk.DrawingArea? da) {
            var c = (da != null) ? da.get_data<RibbonCache> (RIBBON_CACHE_KEY) : null;
            if (c == null || c.tick_id != 0) {
                return;
            }
            c.tick_id = da.add_tick_callback ((w, clock) => {
                var cc = w.get_data<RibbonCache> (RIBBON_CACHE_KEY);
                if (cc != null) {
                    cc.tick_id = 0;
                    cc.specs = cc.compute (w.get_height ());
                    w.queue_draw ();
                }
                return GLib.Source.REMOVE;
            });
        }

        private static Gee.List<RibbonSpec> compute_visible_ribbons (
            Gtk.TextView left_tv,
            Gee.List<ConflictLineSpan> left_spans,
            Gtk.TextView right_tv,
            Gee.List<ConflictLineSpan> right_spans,
            ConflictSolverViewModel vm,
            bool current_side,
            int height
        ) {
            var doc = vm.document;
            var specs = new Gee.ArrayList<RibbonSpec> ();
            if (height <= 1 || left_spans.size == 0 || right_spans.size == 0) {
                return specs;
            }
            int first_vis, last_vis;
            visible_line_range (left_tv, out first_vis, out last_vis);
            int rf_vis, rl_vis;
            visible_line_range (right_tv, out rf_vis, out rl_vis);
            int n = int.min (left_spans.size, right_spans.size);
            int l_lines = left_tv.get_buffer ().get_line_count ();
            int r_lines = right_tv.get_buffer ().get_line_count ();

            for (int i = 0; i < n; i++) {
                var lsp = left_spans.get (i);
                var rsp = right_spans.get (i);
                bool left_in = (lsp.end_line >= first_vis - 2 && lsp.start_line <= last_vis + 2);
                bool right_in = (rsp.end_line >= rf_vis - 2 && rsp.start_line <= rl_vis + 2);
                if (!left_in && !right_in) {
                    continue;
                }
                if (side_matches_merged (doc, lsp.region_index, current_side)) {
                    continue;   // nothing differs between this side and the merged text
                }
                double ls, le, rs, re;
                line_span_fractions (left_tv, l_lines, lsp.start_line, lsp.end_line, height, out ls, out le);
                line_span_fractions (right_tv, r_lines, rsp.start_line, rsp.end_line, height, out rs, out re);
                bool res = (i < doc.regions.size && doc.regions.get (i).is_resolved);
                string kind = res ? "added" : "conflict";
                string? glyph = (current_side && !res) ? "!" : null;
                var spec = new RibbonSpec.diff (ls, le, rs, re, kind, glyph);
                spec.region_index = lsp.region_index;
                var choice = vm.side_take_choice (lsp.region_index, current_side);
                spec.badge = take_badge_for (vm, lsp.region_index, choice, current_side);
                // Next to the side's own pane, or next to the merged pane when it only deletes there.
                spec.badge_at_left = (spec.badge == "delete") ? !current_side : current_side;
                specs.add (spec);
            }
            return specs;
        }

        /*
         * A resolved region whose side (`current_side`: Current, else Incoming) is exactly its
         * merged text: no ribbon band and no highlight on that side.
         */
        private static bool side_matches_merged (ConflictDocument doc, int idx, bool current_side) {
            if (idx < 0 || idx >= doc.regions.size) {
                return false;
            }
            var reg = doc.regions.get (idx);
            if (!reg.is_resolved) {
                return false;
            }
            var side = current_side ? reg.segment.current_lines : reg.segment.incoming_lines;
            var merged = reg.effective_lines (doc.marker_size);
            if (side.size != merged.size) {
                return false;
            }
            for (int i = 0; i < side.size; i++) {
                if (side.get (i) != merged.get (i)) {
                    return false;
                }
            }
            return true;
        }

        /* Side pane spans to highlight: those that differ from the merged text. */
        private static Gee.List<ConflictLineSpan> differing_spans (Gee.List<ConflictLineSpan> spans,
                                                                   ConflictDocument? doc, bool current_side) {
            if (doc == null) {
                return spans;
            }
            var out_spans = new Gee.ArrayList<ConflictLineSpan> ();
            foreach (var sp in spans) {
                if (!side_matches_merged (doc, sp.region_index, current_side)) {
                    out_spans.add (sp);
                }
            }
            return out_spans;
        }

        /* Ribbon marker for applying a side of region `idx` with `choice` (UNRESOLVED: none). */
        private static string? take_badge_for (ConflictSolverViewModel vm, int idx, ConflictChoice choice,
                                               bool current_side) {
            switch (choice) {
                case ConflictChoice.UNRESOLVED:
                    return null;
                case ConflictChoice.CURRENT_THEN_INCOMING:
                case ConflictChoice.INCOMING_THEN_CURRENT:
                    return "append";
                default:
                    var seg = vm.document.regions.get (idx).segment;
                    var side = current_side ? seg.current_lines : seg.incoming_lines;
                    if (side.size == 0) {
                        return "delete";
                    }
                    return current_side ? "take_right" : "take_left";
            }
        }

        /*
         * Markers on the ribbon bands (left ribbon: Current, right ribbon: Incoming): a click
         * applies that side of the region to the merged result, like the rollback markers of
         * the diff panes. Hover highlights the marker and explains it in a tooltip.
         */
        private static void attach_ribbon_markers (Gtk.DrawingArea da, WeakObjectRef vm_ref, bool current_side) {
            var click = new Gtk.GestureClick ();
            click.set_button (Gdk.BUTTON_PRIMARY);
            click.pressed.connect ((g, n_press, x, y) => {
                var d = g.get_widget () as Gtk.DrawingArea;
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                int idx = (d != null) ? ribbon_marker_at (d, x, y) : -1;
                if (v == null || idx < 0) {
                    return;
                }
                g.set_state (Gtk.EventSequenceState.CLAIMED);
                set_ribbon_hover (d, -1);
                v.take_side (idx, current_side);
            });
            da.add_controller (click);
            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((m, x, y) => {
                var d = m.get_widget () as Gtk.DrawingArea;
                if (d != null) {
                    set_ribbon_hover (d, ribbon_marker_at (d, x, y));
                }
            });
            motion.leave.connect ((m) => {
                var d = m.get_widget () as Gtk.DrawingArea;
                if (d != null) {
                    set_ribbon_hover (d, -1);
                }
            });
            da.add_controller (motion);
            da.set_has_tooltip (true);
            da.query_tooltip.connect ((w, x, y, keyboard, tooltip) => {
                var spec = ribbon_marker_spec_at ((Gtk.DrawingArea) w, x, y);
                if (spec == null) {
                    return false;
                }
                string tip;
                if (spec.badge == "delete") {
                    tip = current_side
                        ? _("Take the Current side, which has no lines here: remove these lines from the merged result")
                        : _("Take the Incoming side, which has no lines here: remove these lines from the merged result");
                } else if (spec.badge == "append") {
                    tip = current_side
                        ? _("Add the Current lines after the Incoming lines in the merged result")
                        : _("Add the Incoming lines after the Current lines in the merged result");
                } else {
                    tip = current_side
                        ? _("Take the Current lines into the merged result")
                        : _("Take the Incoming lines into the merged result");
                }
                tooltip.set_text (tip + "\n" + _("Save to keep it, Ctrl+Z to undo"));
                return true;
            });
        }

        /* The marker spec at (x, y) in ribbon `da`, from its last computed geometry, or null. */
        private static RibbonSpec? ribbon_marker_spec_at (Gtk.DrawingArea da, double x, double y) {
            var c = da.get_data<RibbonCache> (RIBBON_CACHE_KEY);
            if (c == null) {
                return null;
            }
            double w = (double) da.get_width ();
            double h = (double) da.get_height ();
            foreach (var spec in c.specs) {
                if (spec.badge == null || spec.region_index < 0) {
                    continue;
                }
                double lt = ribbon_y (spec.left_start, h);
                double lb = double.max (lt + 2.0, ribbon_y (spec.left_end, h));
                double rt = ribbon_y (spec.right_start, h);
                double rb = double.max (rt + 2.0, ribbon_y (spec.right_end, h));
                double bx, by, bs;
                Renderers.ribbon_take_marker (w, h, lt, lb, rt, rb, spec.badge_at_left, out bx, out by, out bs);
                if (x >= bx - 2.0 && x <= bx + bs + 2.0 && y >= by - 2.0 && y <= by + bs + 2.0) {
                    return spec;
                }
            }
            return null;
        }

        /* Region whose marker is at (x, y) in ribbon `da`, or -1. */
        private static int ribbon_marker_at (Gtk.DrawingArea da, double x, double y) {
            var spec = ribbon_marker_spec_at (da, x, y);
            return spec != null ? spec.region_index : -1;
        }

        /* Same mapping as the renderer: fractions of the height, else pixels. */
        private static double ribbon_y (double val, double height) {
            return (val >= 0.0 && val <= 1.0) ? val * height : val;
        }

        private static void set_ribbon_hover (Gtk.DrawingArea da, int region) {
            var c = da.get_data<RibbonCache> (RIBBON_CACHE_KEY);
            if (c == null || c.hover == region) {
                return;
            }
            c.hover = region;
            da.set_cursor_from_name (region >= 0 ? "pointer" : null);
            da.queue_draw ();
        }

        /* Right-click menu of the three panes: the toolbar's Take actions. */
        private static GLib.MenuModel build_take_menu () {
            var section = new GLib.Menu ();
            section.append (_("Take Current (Left)"), "view.take_left");
            section.append (_("Take Incoming (Right)"), "view.take_right");
            section.append (_("Take Left, then Right"), "view.take_left_right");
            section.append (_("Take Right, then Left"), "view.take_right_left");
            var menu = new GLib.Menu ();
            menu.append_section (null, section);
            return menu;
        }

        /*
         * A press in a pane (any button, observed in the capture phase and never claimed) makes
         * the region under the pointer the target of the Take actions. `pane`: 0 Current,
         * 1 merged, 2 Incoming.
         */
        private static void attach_pane_target (Gtk.TextView? tv, int pane, WeakObjectRef vm_ref,
                                                PaneFillState working_fill) {
            if (tv == null) {
                return;
            }
            var click = new Gtk.GestureClick ();
            click.set_button (0);
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            var wf_ref = new WeakObjectRef (working_fill);
            click.pressed.connect ((g, n_press, x, y) => {
                var t = g.get_widget () as Gtk.TextView;
                var v = vm_ref.get_obj () as ConflictSolverViewModel;
                var wf = wf_ref.get_obj () as PaneFillState;
                if (t == null || v == null || wf == null || v.document == null || v.file_level_only) {
                    return;
                }
                int bx, by;
                t.window_to_buffer_coords (Gtk.TextWindowType.WIDGET, (int) x, (int) y, out bx, out by);
                Gtk.TextIter iter;
                int line_top;
                t.get_line_at_y (out iter, by, out line_top);
                Gee.List<ConflictLineSpan> spans;
                if (pane == 0) {
                    spans = v.ours_spans;
                } else if (pane == 2) {
                    spans = v.theirs_spans;
                } else {
                    spans = live_working_spans (t.get_buffer (), v.document, wf);
                }
                wf.target_region = region_on_line (spans, iter.get_line ());
            });
            tv.add_controller (click);
        }

        /* Region with a non-empty span covering `line`, or -1. */
        private static int region_on_line (Gee.List<ConflictLineSpan> spans, int line) {
            foreach (var sp in spans) {
                if (sp.end_line > sp.start_line && line >= sp.start_line && line < sp.end_line) {
                    return sp.region_index;
                }
            }
            return -1;
        }

        private static void visible_line_range (Gtk.TextView tv, out int first_line, out int last_line) {
            Gdk.Rectangle rect;
            tv.get_visible_rect (out rect);
            Gtk.TextIter s, e;
            tv.get_line_at_y (out s, rect.y, null);
            tv.get_line_at_y (out e, rect.y + rect.height, null);
            first_line = s.get_line ();
            last_line = e.get_line ();
        }

        private static void line_span_fractions (
            Gtk.TextView tv,
            int total_lines,
            int start_line,
            int end_line,
            int height,
            out double f_top,
            out double f_bot
        ) {
            var buf = tv.get_buffer ();
            int cl_s = start_line.clamp (0, int.max (0, total_lines - 1));
            int cl_e = end_line.clamp (cl_s, int.max (0, total_lines - 1));
            Gtk.TextIter iter_s, iter_e;
            buf.get_iter_at_line (out iter_s, cl_s);
            buf.get_iter_at_line (out iter_e, cl_e);
            int y1, h1, y2, h2;
            tv.get_line_yrange (iter_s, out y1, out h1);
            tv.get_line_yrange (iter_e, out y2, out h2);
            int wx1, wy1, wx2, wy2;
            tv.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, y1, out wx1, out wy1);
            tv.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, y2 + (end_line <= cl_e ? 0 : h2), out wx2, out wy2);
            double dh = (double) int.max (1, height);
            f_top = ((double) wy1 / dh).clamp (0.0, 1.0);
            f_bot = ((double) wy2 / dh).clamp (f_top, 1.0);
        }

        private static void bind_label (Gtk.Builder b, string id, GLib.Object src, string prop) {
            var lbl = b.get_object (id) as Gtk.Label;
            if (lbl != null) {
                src.bind_property (prop, lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
        }
    }
}
