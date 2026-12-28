namespace NoGit.UI {

    public enum DropZone {
        LEFT,
        RIGHT,
        TOP,
        BOTTOM,
        CENTER
    }

    [CCode (has_target = false)]
    public delegate DockNode LayoutRootFactory ();

    public delegate void VisibilityChangeCallback (string panel_id, bool visible);

    public abstract class DockNode : GLib.Object {
    }

    public class TabGroupNode : DockNode {
        public Gee.ArrayList<string> panel_ids { get; set; }
        public string active_id { get; set; }

        public TabGroupNode (Gee.ArrayList<string> panel_ids, string active_id) {
            if (panel_ids.is_empty) {
                error ("TabGroupNode.panel_ids cannot be empty");
            }
            this.panel_ids = new Gee.ArrayList<string> ();
            this.panel_ids.add_all (panel_ids);
            if (active_id in this.panel_ids) {
                this.active_id = active_id;
            } else {
                this.active_id = this.panel_ids.get (0);
            }
        }

        public TabGroupNode.from_array (string[] ids, string? active = null) {
            var list = new Gee.ArrayList<string> ();
            foreach (string id in ids) {
                list.add (id);
            }
            string resolved_active = (active != null && active in list) ? active : (list.is_empty ? "" : list.get (0));
            this (list, resolved_active);
        }
    }

    public class SplitNode : DockNode {
        public Gtk.Orientation orientation { get; set; }
        public double ratio { get; set; }
        public DockNode first { get; set; }
        public DockNode second { get; set; }

        public SplitNode (
            Gtk.Orientation orientation,
            double ratio,
            DockNode first,
            DockNode second
        ) {
            this.orientation = orientation;
            this.ratio = Docking.clamp_ratio (ratio);
            this.first = first;
            this.second = second;
        }
    }

    /**
     * Where a panel added to a profile goes in a layout saved before it existed: next to
     * `anchor`, splitting the anchor's tab group (`before`: the new panel first), or, with
     * `as_tab`, as a new last tab of the anchor's tab group (its active tab stays).
     */
    public class PanelPlacement : GLib.Object {
        public string anchor { get; construct; }
        public Gtk.Orientation orientation { get; construct; }
        public double ratio { get; construct; }
        public bool before { get; construct; }
        public bool as_tab { get; construct; default = false; }

        public PanelPlacement (string anchor, Gtk.Orientation orientation, double ratio, bool before) {
            Object (anchor: anchor, orientation: orientation, ratio: ratio, before: before);
        }

        /** Join `anchor`'s tab group as its last tab. */
        public PanelPlacement.tab (string anchor) {
            Object (anchor: anchor, orientation: Gtk.Orientation.HORIZONTAL, ratio: 0.5, before: false, as_tab: true);
        }
    }

    public class DockProfile : GLib.Object {
        private string[] _panel_order;
        public unowned string[] panel_order {
            get { return _panel_order; }
        }

        public string screen_id { get; private set; }
        public Gee.Map<string, string> panel_titles { get; private set; }
        public Gee.Map<string, DropZone> restore_sides { get; private set; }
        public Gee.Map<string, double?> restore_ratios { get; private set; }
        public LayoutRootFactory default_root_factory { get; private set; }
        public string layout_filename { get; private set; }
        public Gee.Set<string> panel_set { get; private set; }
        public string id_prefix { get; private set; }
        public Gee.Map<string, PanelRef> panel_kinds { get; private set; }
        /** Panels added after layouts were saved: how to place them in an older saved layout. */
        public Gee.Map<string, PanelPlacement> new_panel_placements { get; set; default = new Gee.HashMap<string, PanelPlacement> (); }

        public DockProfile (
            string screen_id,
            string[] panel_order,
            Gee.Map<string, string> panel_titles,
            Gee.Map<string, DropZone> restore_sides,
            Gee.Map<string, double?> restore_ratios,
            LayoutRootFactory default_root_factory,
            string layout_filename,
            string id_prefix = "",
            Gee.Map<string, PanelRef>? panel_kinds = null
        ) {
            this.screen_id = screen_id;
            this._panel_order = panel_order;
            this.panel_titles = panel_titles;
            this.restore_sides = restore_sides;
            this.restore_ratios = restore_ratios;
            this.default_root_factory = default_root_factory;
            this.layout_filename = layout_filename;
            this.id_prefix = id_prefix;
            this.panel_kinds = (panel_kinds != null)
                ? panel_kinds
                : new Gee.HashMap<string, PanelRef> ();

            var set_copy = new Gee.HashSet<string> ();
            foreach (string pid in panel_order) {
                set_copy.add (pid);
            }
            this.panel_set = set_copy;
        }
    }

    public class DockLayoutState : GLib.Object {
        public DockNode? root { get; set; }
        public Gee.ArrayList<string> hidden_ids { get; set; }
        public int version { get; set; default = 1; }
        public Gee.Map<string, Gee.ArrayList<string>> last_known_group { get; set; }
        public Gee.HashSet<string> expanded_repos { get; private set; }
        public DockProfile profile { get; private set; }

        public DockLayoutState (
            DockNode? root,
            Gee.ArrayList<string>? hidden_ids = null,
            int version = 1,
            DockProfile? profile = null
        ) {
            this.root = root;
            this.hidden_ids = new Gee.ArrayList<string> ();
            if (hidden_ids != null) {
                this.hidden_ids.add_all (hidden_ids);
            }
            this.version = version;
            this.last_known_group = new Gee.HashMap<string, Gee.ArrayList<string>> ();
            this.expanded_repos = new Gee.HashSet<string> ();
            this.profile = (profile != null) ? profile : Docking.LOG_PROFILE;
        }

        public Gee.ArrayList<TabGroupNode> iter_tab_groups () {
            var groups = new Gee.ArrayList<TabGroupNode> ();
            collect_groups (root, groups);
            return groups;
        }

        public TabGroupNode? find_tab_group (string panel_id) {
            foreach (var grp in iter_tab_groups ()) {
                if (panel_id in grp.panel_ids) {
                    return grp;
                }
            }
            return null;
        }

        public bool is_visible (string panel_id) {
            return find_tab_group (panel_id) != null;
        }

        public bool activate_tab (string panel_id) {
            var grp = find_tab_group (panel_id);
            if (grp == null || grp.active_id == panel_id) {
                return false;
            }
            grp.active_id = panel_id;
            return true;
        }

        public bool reorder_tab (string panel_id, int target_index) {
            var grp = find_tab_group (panel_id);
            if (grp == null) {
                return false;
            }
            return move_panel (panel_id, panel_id, DropZone.CENTER, target_index);
        }

        public bool move_panel (
            string panel_id,
            string target_panel_id,
            DropZone zone,
            int? insert_index = null
        ) {
            if (!(panel_id in profile.panel_set) || !(target_panel_id in profile.panel_set)) {
                return false;
            }
            var src_grp = find_tab_group (panel_id);
            var dst_grp = find_tab_group (target_panel_id);
            if (src_grp == null || dst_grp == null) {
                return false;
            }

            string resolved_target = target_panel_id;
            if (src_grp == dst_grp) {
                if (zone != DropZone.CENTER) {
                    if (src_grp.panel_ids.size == 1) {
                        return false;
                    }
                    if (panel_id == resolved_target) {
                        foreach (string pid in src_grp.panel_ids) {
                            if (pid != panel_id) {
                                resolved_target = pid;
                                break;
                            }
                        }
                    }
                } else {
                    var ids = new Gee.ArrayList<string> ();
                    foreach (string pid in src_grp.panel_ids) {
                        if (pid != panel_id) {
                            ids.add (pid);
                        }
                    }
                    if (insert_index == null) {
                        ids.add (panel_id);
                    } else {
                        int adj = int.max (0, int.min ((int) insert_index, ids.size));
                        ids.insert (adj, panel_id);
                    }
                    bool changed = (src_grp.active_id != panel_id) || !lists_equal (ids, src_grp.panel_ids);
                    src_grp.panel_ids = ids;
                    src_grp.active_id = panel_id;
                    return changed;
                }
            }

            var snapshot = clone_node (root);
            bool removed = false;
            var new_root = remove_panel_from_node (root, panel_id, out removed);
            if (!removed || new_root == null) {
                root = snapshot;
                return false;
            }

            bool inserted = false;
            var updated_root = insert_into_node (new_root, resolved_target, panel_id, zone, insert_index, out inserted);
            if (!inserted) {
                root = snapshot;
                return false;
            }

            root = updated_root;
            hidden_ids.remove (panel_id);
            if (src_grp != dst_grp) {
                last_known_group.unset (panel_id);
            }
            return true;
        }

        public bool hide_panel (string panel_id) {
            if (!(panel_id in profile.panel_set)) {
                return false;
            }
            var grp = find_tab_group (panel_id);
            if (grp == null) {
                return false;
            }

            var siblings = new Gee.ArrayList<string> ();
            foreach (string pid in grp.panel_ids) {
                if (pid != panel_id) {
                    siblings.add (pid);
                }
            }
            if (!siblings.is_empty) {
                last_known_group.set (panel_id, siblings);
            } else {
                last_known_group.unset (panel_id);
            }

            bool removed = false;
            var new_root = remove_panel_from_node (root, panel_id, out removed);
            if (!removed) {
                return false;
            }
            root = new_root;
            if (!(panel_id in hidden_ids)) {
                hidden_ids.add (panel_id);
            }
            return true;
        }

        public bool show_panel (string panel_id) {
            if (!(panel_id in profile.panel_set) || is_visible (panel_id)) {
                return false;
            }
            hidden_ids.remove (panel_id);

            if (root == null) {
                root = new TabGroupNode.from_array ({ panel_id }, panel_id);
                return true;
            }

            var prev_siblings = last_known_group.get (panel_id);
            if (prev_siblings != null) {
                foreach (string sibling in prev_siblings) {
                    if (is_visible (sibling)) {
                        bool inserted = false;
                        var new_root = insert_into_node (root, sibling, panel_id, DropZone.CENTER, null, out inserted);
                        if (inserted) {
                            root = new_root;
                            return true;
                        }
                    }
                }
            }

            DropZone side = profile.restore_sides.has_key (panel_id)
                ? profile.restore_sides.get (panel_id)
                : DropZone.RIGHT;
            double ratio = default_side_ratio (side);
            if (profile.restore_ratios.has_key (panel_id)) {
                double? custom_ratio = profile.restore_ratios.get (panel_id);
                if (custom_ratio != null) {
                    ratio = (double) custom_ratio;
                }
            }

            var new_leaf = new TabGroupNode.from_array ({ panel_id }, panel_id);
            switch (side) {
                case DropZone.LEFT:
                    root = new SplitNode (Gtk.Orientation.HORIZONTAL, ratio, new_leaf, root);
                    break;
                case DropZone.RIGHT:
                    root = new SplitNode (Gtk.Orientation.HORIZONTAL, ratio, root, new_leaf);
                    break;
                case DropZone.TOP:
                    root = new SplitNode (Gtk.Orientation.VERTICAL, ratio, new_leaf, root);
                    break;
                case DropZone.BOTTOM:
                case DropZone.CENTER:
                    root = new SplitNode (Gtk.Orientation.VERTICAL, ratio, root, new_leaf);
                    break;
            }
            return true;
        }

        public void reset () {
            root = profile.default_root_factory ();
            hidden_ids.clear ();
            last_known_group.clear ();
        }

        private static double default_side_ratio (DropZone side) {
            switch (side) {
                case DropZone.LEFT:
                    return 0.25;
                case DropZone.RIGHT:
                    return 0.75;
                case DropZone.TOP:
                    return 0.30;
                case DropZone.BOTTOM:
                case DropZone.CENTER:
                    return 0.70;
            }
            return 0.70;
        }

        private static bool lists_equal (Gee.List<string> a, Gee.List<string> b) {
            if (a.size != b.size) {
                return false;
            }
            for (int i = 0; i < a.size; i++) {
                if (a.get (i) != b.get (i)) {
                    return false;
                }
            }
            return true;
        }

        private static void collect_groups (DockNode? node, Gee.List<TabGroupNode> out_list) {
            if (node == null) {
                return;
            }
            var grp = node as TabGroupNode;
            if (grp != null) {
                out_list.add (grp);
                return;
            }
            var split = node as SplitNode;
            if (split != null) {
                collect_groups (split.first, out_list);
                collect_groups (split.second, out_list);
            }
        }

        private static DockNode? clone_node (DockNode? node) {
            if (node == null) {
                return null;
            }
            var grp = node as TabGroupNode;
            if (grp != null) {
                return new TabGroupNode (grp.panel_ids, grp.active_id);
            }
            var split = (SplitNode) node;
            var first = clone_node (split.first);
            var second = clone_node (split.second);
            assert (first != null && second != null);
            return new SplitNode (split.orientation, split.ratio, first, second);
        }

        private static DockNode? remove_panel_from_node (
            DockNode? node,
            string panel_id,
            out bool removed
        ) {
            removed = false;
            if (node == null) {
                return null;
            }
            var grp = node as TabGroupNode;
            if (grp != null) {
                if (!(panel_id in grp.panel_ids)) {
                    return grp;
                }
                var remaining = new Gee.ArrayList<string> ();
                foreach (string pid in grp.panel_ids) {
                    if (pid != panel_id) {
                        remaining.add (pid);
                    }
                }
                removed = true;
                if (remaining.is_empty) {
                    return null;
                }
                string active = (grp.active_id in remaining) ? grp.active_id : remaining.get (0);
                return new TabGroupNode (remaining, active);
            }

            var split = (SplitNode) node;
            bool removed_first = false;
            var new_first = remove_panel_from_node (split.first, panel_id, out removed_first);
            if (removed_first) {
                removed = true;
                if (new_first == null) {
                    return split.second;
                }
                split.first = new_first;
                return split;
            }

            bool removed_second = false;
            var new_second = remove_panel_from_node (split.second, panel_id, out removed_second);
            if (removed_second) {
                removed = true;
                if (new_second == null) {
                    return split.first;
                }
                split.second = new_second;
                return split;
            }

            return split;
        }

        private static DockNode insert_into_node (
            DockNode node,
            string target_panel_id,
            string panel_id,
            DropZone zone,
            int? insert_index,
            out bool inserted
        ) {
            inserted = false;
            var grp = node as TabGroupNode;
            if (grp != null) {
                if (!(target_panel_id in grp.panel_ids)) {
                    return grp;
                }
                inserted = true;
                if (zone == DropZone.CENTER) {
                    var ids = new Gee.ArrayList<string> ();
                    ids.add_all (grp.panel_ids);
                    if (insert_index == null) {
                        ids.add (panel_id);
                    } else {
                        int idx = int.max (0, int.min ((int) insert_index, ids.size));
                        ids.insert (idx, panel_id);
                    }
                    return new TabGroupNode (ids, panel_id);
                }

                var new_leaf = new TabGroupNode.from_array ({ panel_id }, panel_id);
                switch (zone) {
                    case DropZone.LEFT:
                        return new SplitNode (Gtk.Orientation.HORIZONTAL, 0.5, new_leaf, grp);
                    case DropZone.RIGHT:
                        return new SplitNode (Gtk.Orientation.HORIZONTAL, 0.5, grp, new_leaf);
                    case DropZone.TOP:
                        return new SplitNode (Gtk.Orientation.VERTICAL, 0.5, new_leaf, grp);
                    case DropZone.BOTTOM:
                    case DropZone.CENTER:
                        return new SplitNode (Gtk.Orientation.VERTICAL, 0.5, grp, new_leaf);
                }
            }

            var split = (SplitNode) node;
            bool ins_first = false;
            var new_first = insert_into_node (split.first, target_panel_id, panel_id, zone, insert_index, out ins_first);
            if (ins_first) {
                inserted = true;
                split.first = new_first;
                return split;
            }

            bool ins_second = false;
            var new_second = insert_into_node (split.second, target_panel_id, panel_id, zone, insert_index, out ins_second);
            if (ins_second) {
                inserted = true;
                split.second = new_second;
                return split;
            }

            return split;
        }
    }

    public class PanelSpec : GLib.Object {
        public string panel_id { get; private set; }
        public string title { get; private set; }
        public Gtk.Widget widget { get; private set; }

        public PanelSpec (string panel_id, string title, Gtk.Widget widget) {
            this.panel_id = panel_id;
            this.title = title;
            this.widget = widget;
        }
    }

    public class DockFrame : Gtk.Box {
        public weak DockWorkspace workspace { get; private set; }
        public TabGroupNode node { get; private set; }
        public Gtk.Box tab_bar { get; private set; }
        public Gtk.Stack stack { get; private set; }
        public Gtk.Box tab_bar_spacer { get; private set; }
        public Gee.Map<string, Gtk.Box> tab_widgets { get; private set; }

        public DockFrame (DockWorkspace workspace, TabGroupNode node) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.workspace = workspace;
            this.node = node;
            this.tab_widgets = new Gee.HashMap<string, Gtk.Box> ();

            add_css_class ("sg-dock-frame");
            set_hexpand (true);
            set_vexpand (true);

            tab_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            tab_bar.add_css_class ("sg-dock-tabbar");
            append (tab_bar);

            stack = new Gtk.Stack ();
            stack.set_hexpand (true);
            stack.set_vexpand (true);
            stack.set_transition_type (Gtk.StackTransitionType.NONE);
            append (stack);

            tab_bar_spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            tab_bar_spacer.set_hexpand (true);

            build_tabs_and_pages ();
            install_drop_targets ();
        }

        private void build_tabs_and_pages () {
            foreach (string pid in node.panel_ids) {
                var spec = workspace.panel_specs.get (pid);
                if (spec == null) {
                    continue;
                }
                var widget = spec.widget;
                Docking.detach_widget (widget);
                stack.add_named (widget, pid);

                var tab = create_tab_widget (spec, pid == node.active_id);
                tab_widgets.set (pid, tab);
                tab_bar.append (tab);
            }

            tab_bar.append (tab_bar_spacer);
            if (tab_widgets.has_key (node.active_id)) {
                stack.set_visible_child_name (node.active_id);
            }
        }

        private class TabEventHandler : GLib.Object {
            private GLib.WeakRef _frame_ref;
            private GLib.WeakRef _tab_ref;
            private GLib.WeakRef _close_btn_ref;
            private string _pid;

            public TabEventHandler (DockFrame frame, Gtk.Box tab, Gtk.Button close_btn, string pid) {
                _frame_ref = GLib.WeakRef (frame);
                _tab_ref = GLib.WeakRef (tab);
                _close_btn_ref = GLib.WeakRef (close_btn);
                _pid = pid;
            }

            private DockFrame? get_frame () {
                return _frame_ref.get () as DockFrame;
            }

            public void on_close_clicked () {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.hide_panel (_pid);
                }
            }

            public void on_tab_pressed (int n_press, double x, double y) {
                var frame = get_frame ();
                var tab = _tab_ref.get () as Gtk.Box;
                var close_btn = _close_btn_ref.get () as Gtk.Button;
                if (frame == null || tab == null) {
                    return;
                }
                if (close_btn != null) {
                    var picked = tab.pick (x, y, Gtk.PickFlags.DEFAULT);
                    if (picked != null && (picked == close_btn || picked.is_ancestor (close_btn))) {
                        return;
                    }
                }
                if (frame.workspace != null) {
                    frame.workspace.activate_tab (_pid);
                }
            }

            public Gdk.ContentProvider? on_drag_prepare (double x, double y) {
                var frame = get_frame ();
                return (frame != null && frame.workspace != null)
                    ? frame.workspace.prepare_drag (_pid)
                    : null;
            }

            public void on_drag_begin (Gdk.Drag d) {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.begin_drag (_pid);
                }
            }

            public void on_drag_end (Gdk.Drag d, bool del) {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.end_drag ();
                }
            }

            public bool on_drag_cancel (Gdk.Drag d, Gdk.DragCancelReason reason) {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.end_drag ();
                }
                return false;
            }

            public Gdk.DragAction on_drop_enter (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_tab_hover (_pid) : (Gdk.DragAction) 0;
            }

            public Gdk.DragAction on_drop_motion (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_tab_hover (_pid) : (Gdk.DragAction) 0;
            }

            public void on_drop_leave () {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.clear_drop_preview ();
                }
            }

            public bool on_drop (GLib.Value val, double x, double y) {
                var frame = get_frame ();
                if (frame == null) {
                    return false;
                }
                string? dropped = val.holds (typeof (string)) ? val.get_string () : null;
                return frame.on_tab_drop (dropped, _pid);
            }
        }

        private class FrameDropHandler : GLib.Object {
            private GLib.WeakRef _frame_ref;

            public FrameDropHandler (DockFrame frame) {
                _frame_ref = GLib.WeakRef (frame);
            }

            private DockFrame? get_frame () {
                return _frame_ref.get () as DockFrame;
            }

            public Gdk.DragAction on_bar_enter (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_bar_hover () : (Gdk.DragAction) 0;
            }

            public Gdk.DragAction on_bar_motion (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_bar_hover () : (Gdk.DragAction) 0;
            }

            public void on_bar_leave () {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.clear_drop_preview ();
                }
            }

            public bool on_bar_drop (GLib.Value val, double x, double y) {
                var frame = get_frame ();
                if (frame == null) {
                    return false;
                }
                string? dropped = val.holds (typeof (string)) ? val.get_string () : null;
                return frame.on_bar_drop (dropped);
            }

            public Gdk.DragAction on_body_enter (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_body_hover (x, y) : (Gdk.DragAction) 0;
            }

            public Gdk.DragAction on_body_motion (double x, double y) {
                var frame = get_frame ();
                return (frame != null) ? frame.on_body_hover (x, y) : (Gdk.DragAction) 0;
            }

            public void on_body_leave () {
                var frame = get_frame ();
                if (frame != null && frame.workspace != null) {
                    frame.workspace.clear_drop_preview ();
                }
            }

            public bool on_body_drop (GLib.Value val, double x, double y) {
                var frame = get_frame ();
                if (frame == null) {
                    return false;
                }
                string? dropped = val.holds (typeof (string)) ? val.get_string () : null;
                return frame.on_body_drop (dropped, x, y);
            }
        }

        private Gtk.Box create_tab_widget (PanelSpec spec, bool active) {
            string pid = spec.panel_id;
            var tab = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            tab.add_css_class ("sg-dock-tab");
            if (active) {
                tab.add_css_class ("active");
            }

            var lbl = new Gtk.Label (spec.title);
            lbl.set_xalign (0.0f);
            tab.append (lbl);

            var close_btn = new Gtk.Button ();
            close_btn.add_css_class ("sg-dock-tab-close");
            close_btn.set_has_frame (false);
            close_btn.set_focusable (false);
            /* TRANSLATORS: %s is the dock panel title. */
            close_btn.set_tooltip_text (_("Hide %s").printf (spec.title));
            var close_img = new Gtk.Image.from_icon_name ("window-close-symbolic");
            close_img.set_pixel_size (12);
            close_btn.set_child (close_img);
            tab.append (close_btn);

            var handler = new TabEventHandler (this, tab, close_btn, pid);
            tab.set_data<TabEventHandler> ("sg-tab-handler", handler);

            close_btn.clicked.connect (handler.on_close_clicked);

            var click = new Gtk.GestureClick ();
            click.pressed.connect (handler.on_tab_pressed);
            tab.add_controller (click);

            var drag = new Gtk.DragSource ();
            drag.set_actions (Gdk.DragAction.MOVE);
            drag.prepare.connect (handler.on_drag_prepare);
            drag.drag_begin.connect (handler.on_drag_begin);
            drag.drag_end.connect (handler.on_drag_end);
            drag.drag_cancel.connect (handler.on_drag_cancel);
            tab.add_controller (drag);

            var tab_drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            tab_drop.enter.connect (handler.on_drop_enter);
            tab_drop.motion.connect (handler.on_drop_motion);
            tab_drop.leave.connect (handler.on_drop_leave);
            tab_drop.drop.connect (handler.on_drop);
            tab.add_controller (tab_drop);

            return tab;
        }

        private void install_drop_targets () {
            var handler = new FrameDropHandler (this);
            set_data<FrameDropHandler> ("sg-frame-drop-handler", handler);

            var bar_drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            bar_drop.enter.connect (handler.on_bar_enter);
            bar_drop.motion.connect (handler.on_bar_motion);
            bar_drop.leave.connect (handler.on_bar_leave);
            bar_drop.drop.connect (handler.on_bar_drop);
            tab_bar_spacer.add_controller (bar_drop);

            var body_drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            body_drop.enter.connect (handler.on_body_enter);
            body_drop.motion.connect (handler.on_body_motion);
            body_drop.leave.connect (handler.on_body_leave);
            body_drop.drop.connect (handler.on_body_drop);
            stack.add_controller (body_drop);
        }

        public Gdk.DragAction on_tab_hover (string target_pid) {
            if (workspace == null) {
                return (Gdk.DragAction) 0;
            }
            string? drag_pid = workspace.active_drag_panel_id;
            if (drag_pid == null || drag_pid == target_pid) {
                workspace.clear_drop_preview ();
                return (Gdk.DragAction) 0;
            }
            workspace.show_drop_preview (tab_bar, DropZone.CENTER);
            return Gdk.DragAction.MOVE;
        }

        public bool on_tab_drop (string? value, string target_pid) {
            var ws = workspace;
            if (ws == null) {
                return false;
            }
            bool result = false;
            if (value != null && ws.panel_specs.has_key (value) && value != target_pid) {
                int idx = node.panel_ids.index_of (target_pid);
                if (idx >= 0) {
                    result = ws.move_panel (value, target_pid, DropZone.CENTER, idx);
                }
            }
            ws.end_drag ();
            return result;
        }

        public Gdk.DragAction on_bar_hover () {
            if (workspace == null) {
                return (Gdk.DragAction) 0;
            }
            string? drag_pid = workspace.active_drag_panel_id;
            if (drag_pid == null || ((drag_pid in node.panel_ids) && node.panel_ids.size == 1)) {
                workspace.clear_drop_preview ();
                return (Gdk.DragAction) 0;
            }
            workspace.show_drop_preview (tab_bar, DropZone.CENTER);
            return Gdk.DragAction.MOVE;
        }

        public bool on_bar_drop (string? value) {
            var ws = workspace;
            if (ws == null) {
                return false;
            }
            bool result = false;
            if (value != null && ws.panel_specs.has_key (value)) {
                result = ws.move_panel (value, node.active_id, DropZone.CENTER);
            }
            ws.end_drag ();
            return result;
        }

        public Gdk.DragAction on_body_hover (double x, double y) {
            if (workspace == null) {
                return (Gdk.DragAction) 0;
            }
            string? drag_pid = workspace.active_drag_panel_id;
            if (drag_pid == null) {
                return (Gdk.DragAction) 0;
            }
            if ((drag_pid in node.panel_ids) && node.panel_ids.size == 1) {
                workspace.clear_drop_preview ();
                return (Gdk.DragAction) 0;
            }
            DropZone zone = Docking.compute_drop_zone (
                (double) stack.get_width (),
                (double) stack.get_height (),
                x,
                y
            );
            if ((drag_pid in node.panel_ids) && zone == DropZone.CENTER) {
                workspace.clear_drop_preview ();
                return (Gdk.DragAction) 0;
            }
            workspace.show_drop_preview (stack, zone);
            return Gdk.DragAction.MOVE;
        }

        public bool on_body_drop (string? value, double x, double y) {
            var ws = workspace;
            if (ws == null) {
                return false;
            }
            DropZone zone = Docking.compute_drop_zone (
                (double) stack.get_width (),
                (double) stack.get_height (),
                x,
                y
            );
            bool result = handle_drop (value, node.active_id, zone);
            ws.end_drag ();
            return result;
        }

        public bool handle_drop (
            string? value,
            string target_panel_id,
            DropZone zone,
            int? insert_index = null
        ) {
            if (workspace == null || value == null || !workspace.panel_specs.has_key (value)) {
                return false;
            }
            if (value in node.panel_ids) {
                if (node.panel_ids.size == 1 || zone == DropZone.CENTER) {
                    return false;
                }
            }
            string target_pid = target_panel_id;
            if (target_pid == value && node.panel_ids.size > 1) {
                foreach (string pid in node.panel_ids) {
                    if (pid != value) {
                        target_pid = pid;
                        break;
                    }
                }
            }
            return workspace.move_panel (value, target_pid, zone, insert_index);
        }

        public void set_active_tab (string panel_id) {
            if (!tab_widgets.has_key (panel_id)) {
                return;
            }
            stack.set_visible_child_name (panel_id);
            foreach (var entry in tab_widgets.entries) {
                if (entry.key == panel_id) {
                    entry.value.add_css_class ("active");
                } else {
                    entry.value.remove_css_class ("active");
                }
            }
        }

        public void detach_all_panel_widgets () {
            if (workspace == null) {
                return;
            }
            foreach (string pid in node.panel_ids) {
                var spec = workspace.panel_specs.get (pid);
                if (spec != null && spec.widget.get_parent () == stack) {
                    stack.remove (spec.widget);
                }
            }
        }

        public void cleanup () {
            detach_all_panel_widgets ();
            tab_widgets.clear ();
            workspace = null;
        }
    }

    internal class PanedTracker : GLib.Object {
        public weak DockWorkspace workspace;
        public SplitNode node;
        public Gtk.Orientation orientation;
        public bool applying_ratio = false;
        public bool has_initial_span = false;
        public int last_span = 0;

        public PanedTracker (DockWorkspace workspace, SplitNode node, Gtk.Orientation orientation) {
            this.workspace = workspace;
            this.node = node;
            this.orientation = orientation;
        }

        private int get_span (Gtk.Paned paned) {
            return (orientation == Gtk.Orientation.HORIZONTAL)
                ? paned.get_width ()
                : paned.get_height ();
        }

        private void apply_ratio (Gtk.Paned paned, int span) {
            if (span <= 40 || workspace == null) {
                return;
            }
            workspace.begin_settling ();
            applying_ratio = true;
            int pos = (int) Math.round ((double) span * node.ratio);
            pos = int.max (24, int.min (span - 24, pos));
            paned.set_position (pos);
            has_initial_span = true;
            last_span = span;
            applying_ratio = false;
        }

        public void on_span_changed (GLib.Object obj, GLib.ParamSpec pspec) {
            var paned = obj as Gtk.Paned;
            if (paned == null) {
                return;
            }
            int span = get_span (paned);
            if (span <= 40) {
                return;
            }
            if (!has_initial_span || span != last_span) {
                apply_ratio (paned, span);
            }
        }

        public void on_pos_changed (GLib.Object obj, GLib.ParamSpec pspec) {
            var paned = obj as Gtk.Paned;
            if (paned == null || workspace == null) {
                return;
            }
            if (applying_ratio || !has_initial_span || workspace.is_settling) {
                return;
            }
            int span = get_span (paned);
            if (span <= 40 || span != last_span) {
                return;
            }
            // GTK holds the divider at a limit when a child's minimum size does not fit the
            // saved ratio (e.g. larger fonts). That is not the user's choice: keep the ratio.
            int pos = paned.get_position ();
            int wanted = (int) Math.round (node.ratio * span);
            if ((pos == paned.max_position && wanted > pos) || (pos == paned.min_position && wanted < pos)) {
                return;
            }
            node.ratio = Docking.clamp_ratio ((double) pos / (double) span);
            workspace.schedule_save ();
        }
    }

    public class DockWorkspace : Gtk.Box {
        public DockProfile profile { get; private set; }
        public Gee.Map<string, PanelSpec> panel_specs { get; private set; }
        public string layout_path { get; private set; }
        public DockLayoutState state { get; private set; }
        public Gee.ArrayList<DockFrame> frames { get; private set; }
        public Gtk.Box empty_state { get; private set; }
        public Gtk.Box container { get; private set; }
        public Gtk.Box preview_box { get; private set; }
        public string? active_drag_panel_id { get; set; default = null; }

        public bool is_settling {
            get { return _settling; }
        }

        public bool has_pending_save {
            get { return _save_timer_id != 0; }
        }

        private class WeakWorkspaceRef : GLib.Object {
            private GLib.WeakRef _ref;

            public WeakWorkspaceRef (DockWorkspace ws) {
                _ref = GLib.WeakRef (ws);
            }

            public DockWorkspace? get_workspace () {
                return _ref.get () as DockWorkspace;
            }
        }

        private class PanelActionHandler : GLib.Object {
            private GLib.WeakRef _ws_ref;
            private string _pid;

            public PanelActionHandler (DockWorkspace ws, string pid) {
                _ws_ref = GLib.WeakRef (ws);
                _pid = pid;
            }

            public void on_activate (GLib.SimpleAction action, GLib.Variant? param) {
                var cur = action.get_state ();
                bool next_val = (cur != null) ? !cur.get_boolean () : true;
                action.change_state (new GLib.Variant.boolean (next_val));
            }

            public void on_change_state (GLib.SimpleAction action, GLib.Variant? val) {
                if (val == null) {
                    return;
                }
                bool target = val.get_boolean ();
                action.set_state (new GLib.Variant.boolean (target));
                var ws = _ws_ref.get () as DockWorkspace;
                if (ws != null && !ws._syncing_actions) {
                    ws.set_panel_visible (_pid, target);
                }
            }
        }

        public signal void visibility_changed (string panel_id, bool visible);

        private VisibilityChangeCallback? _on_visibility_cb;
        private Gee.Map<string, DockFrame> _panel_frames;
        private Gee.Map<string, GLib.SimpleAction> _actions;
        private bool _syncing_actions = false;
        private bool _persist = true;
        private uint _save_timer_id = 0;
        private uint _settle_idle_id = 0;
        private bool _settling = false;
        private Gtk.Overlay _overlay;
        private Gtk.Fixed _preview_layer;
        private Gtk.Label? _empty_label = null;
        private Gtk.Button? _empty_reset_btn = null;

        public DockWorkspace (
            Gee.List<PanelSpec> panels,
            string? layout_path = null,
            DockProfile? profile = null,
            owned VisibilityChangeCallback? on_visibility_change = null
        ) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            set_hexpand (true);
            set_vexpand (true);

            this.profile = (profile != null) ? profile : Docking.LOG_PROFILE;
            this.panel_specs = new Gee.HashMap<string, PanelSpec> ();
            foreach (var spec in panels) {
                this.panel_specs.set (spec.panel_id, spec);
            }
            this.layout_path = Docking.resolve_layout_path (this.profile, layout_path);
            if (panels.size == 0) {
                this._persist = false;
                this.state = new DockLayoutState (null, null, 1, this.profile);
            } else {
                this.state = Docking.load_layout (this.layout_path, this.profile);
            }
            this._on_visibility_cb = (owned) on_visibility_change;

            this.frames = new Gee.ArrayList<DockFrame> ();
            this._panel_frames = new Gee.HashMap<string, DockFrame> ();
            this._actions = new Gee.HashMap<string, GLib.SimpleAction> ();

            _overlay = new Gtk.Overlay ();
            _overlay.set_hexpand (true);
            _overlay.set_vexpand (true);
            append (_overlay);

            container = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            container.set_hexpand (true);
            container.set_vexpand (true);
            _overlay.set_child (container);

            empty_state = build_empty_state ();

            _preview_layer = new Gtk.Fixed ();
            _preview_layer.set_hexpand (true);
            _preview_layer.set_vexpand (true);
            _preview_layer.set_can_target (false);

            preview_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            preview_box.add_css_class ("sg-dock-drop-preview");
            preview_box.set_can_target (false);
            preview_box.set_visible (false);
            _preview_layer.put (preview_box, 0.0, 0.0);
            _overlay.add_overlay (_preview_layer);
            _overlay.set_measure_overlay (_preview_layer, false);

            map.connect (on_map);
            destroy.connect (cleanup_on_teardown);

            rebuild ();
        }

        private void on_map () {
            begin_settling ();
        }

        private void emit_visibility_changed (string panel_id, bool visible) {
            visibility_changed (panel_id, visible);
            if (_on_visibility_cb != null) {
                _on_visibility_cb (panel_id, visible);
            }
        }

        private void cleanup_on_teardown () {
            if (_settle_idle_id != 0) {
                GLib.Source.remove (_settle_idle_id);
                _settle_idle_id = 0;
            }
            _settling = false;
            if (_save_timer_id != 0) {
                flush_save ();
            }
            _on_visibility_cb = null;
            foreach (var frame in frames) {
                frame.cleanup ();
            }
            frames.clear ();
            _panel_frames.clear ();
            _actions.clear ();
        }

        private static uint add_settle_idle (WeakWorkspaceRef ws_ref) {
            return GLib.Idle.add (() => {
                var ws = ws_ref.get_workspace ();
                if (ws != null) {
                    ws._settle_idle_id = 0;
                    ws._settling = false;
                }
                return GLib.Source.REMOVE;
            });
        }

        internal void begin_settling () {
            _settling = true;
            if (_settle_idle_id != 0) {
                GLib.Source.remove (_settle_idle_id);
                _settle_idle_id = 0;
            }
            _settle_idle_id = add_settle_idle (new WeakWorkspaceRef (this));
        }

        private static void connect_reset_button (Gtk.Button btn, WeakWorkspaceRef ws_ref) {
            btn.clicked.connect (() => {
                var ws = ws_ref.get_workspace ();
                if (ws != null) {
                    ws.reset_layout ();
                }
            });
        }

        private Gtk.Box build_empty_state () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            box.add_css_class ("sg-dock-empty-state");
            box.set_hexpand (true);
            box.set_vexpand (true);
            box.set_halign (Gtk.Align.CENTER);
            box.set_valign (Gtk.Align.CENTER);

            _empty_label = new Gtk.Label (_("All panels are hidden"));
            _empty_label.add_css_class ("sg-muted");
            box.append (_empty_label);

            _empty_reset_btn = new Gtk.Button.with_label (_("Restore Default Layout"));
            _empty_reset_btn.add_css_class ("sg-primary-btn");
            connect_reset_button (_empty_reset_btn, new WeakWorkspaceRef (this));
            box.append (_empty_reset_btn);
            return box;
        }

        /** Updates the empty-state message and whether the "Restore Default Layout" button shows. */
        public void set_empty_message (string message, bool show_restore = true) {
            if (_empty_label != null) {
                _empty_label.set_label (message);
            }
            if (_empty_reset_btn != null) {
                _empty_reset_btn.set_visible (show_restore);
            }
        }

        public Gdk.ContentProvider prepare_drag (string panel_id) {
            active_drag_panel_id = panel_id;
            var val = GLib.Value (typeof (string));
            val.set_string (panel_id);
            return new Gdk.ContentProvider.for_value (val);
        }

        public void begin_drag (string panel_id) {
            active_drag_panel_id = panel_id;
        }

        public void end_drag () {
            active_drag_panel_id = null;
            clear_drop_preview ();
        }

        public void show_drop_preview (Gtk.Widget target_widget, DropZone zone) {
            int w = target_widget.get_width ();
            int h = target_widget.get_height ();
            if (w <= 0 || h <= 0) {
                return;
            }
            Graphene.Point pt = Graphene.Point.zero ();
            Graphene.Point origin;
            if (!target_widget.compute_point (_preview_layer, pt, out origin)) {
                return;
            }
            double rx = origin.x;
            double ry = origin.y;
            double rw = (double) w;
            double rh = (double) h;

            switch (zone) {
                case DropZone.LEFT:
                    rw *= 0.5;
                    break;
                case DropZone.RIGHT:
                    rx += rw * 0.5;
                    rw *= 0.5;
                    break;
                case DropZone.TOP:
                    rh *= 0.5;
                    break;
                case DropZone.BOTTOM:
                    ry += rh * 0.5;
                    rh *= 0.5;
                    break;
                case DropZone.CENTER:
                    break;
            }

            _preview_layer.move (preview_box, double.max (0.0, rx), double.max (0.0, ry));
            preview_box.set_size_request (int.max (12, (int) rw), int.max (12, (int) rh));
            preview_box.set_visible (true);
        }

        public void clear_drop_preview () {
            preview_box.set_visible (false);
        }

        public void rebuild () {
            begin_settling ();
            foreach (var frame in frames) {
                frame.cleanup ();
            }
            frames.clear ();
            _panel_frames.clear ();

            var child = container.get_first_child ();
            while (child != null) {
                var nxt = child.get_next_sibling ();
                container.remove (child);
                child = nxt;
            }

            if (state.root == null) {
                empty_state.set_visible (true);
                container.append (empty_state);
            } else {
                empty_state.set_visible (false);
                container.append (build_node (state.root));
            }

            sync_action_states ();
        }

        private Gtk.Widget build_node (DockNode node) {
            var grp = node as TabGroupNode;
            if (grp != null) {
                var frame = new DockFrame (this, grp);
                frames.add (frame);
                foreach (string pid in grp.panel_ids) {
                    _panel_frames.set (pid, frame);
                }
                return frame;
            }

            var split = (SplitNode) node;
            var paned = new Gtk.Paned (split.orientation);
            paned.set_hexpand (true);
            paned.set_vexpand (true);
            paned.set_resize_start_child (true);
            paned.set_shrink_start_child (false);
            paned.set_resize_end_child (true);
            paned.set_shrink_end_child (false);
            paned.set_start_child (build_node (split.first));
            paned.set_end_child (build_node (split.second));

            var tracker = new PanedTracker (this, split, split.orientation);
            paned.set_data<PanedTracker> ("sg-paned-tracker", tracker);
            paned.notify["max-position"].connect (tracker.on_span_changed);
            paned.notify["position"].connect (tracker.on_pos_changed);
            return paned;
        }

        public DockFrame? find_frame_for_panel (string panel_id) {
            return _panel_frames.get (panel_id);
        }

        public bool activate_tab (string panel_id) {
            bool changed = state.activate_tab (panel_id);
            var frame = find_frame_for_panel (panel_id);
            if (frame != null) {
                frame.set_active_tab (panel_id);
            }
            if (changed) {
                schedule_save ();
            }
            return changed;
        }

        public bool move_panel (
            string panel_id,
            string target_panel_id,
            DropZone zone,
            int? insert_index = null
        ) {
            if (!state.move_panel (panel_id, target_panel_id, zone, insert_index)) {
                return false;
            }
            end_drag ();
            rebuild ();
            schedule_save ();
            return true;
        }

        public bool reorder_tab (string panel_id, int target_index) {
            if (!state.reorder_tab (panel_id, target_index)) {
                return false;
            }
            end_drag ();
            rebuild ();
            schedule_save ();
            return true;
        }

        public bool hide_panel (string panel_id) {
            if (!state.hide_panel (panel_id)) {
                return false;
            }
            rebuild ();
            schedule_save ();
            emit_visibility_changed (panel_id, false);
            return true;
        }

        public bool show_panel (string panel_id) {
            if (!state.show_panel (panel_id)) {
                return false;
            }
            rebuild ();
            schedule_save ();
            emit_visibility_changed (panel_id, true);
            return true;
        }

        public bool set_panel_visible (string panel_id, bool visible) {
            return visible ? show_panel (panel_id) : hide_panel (panel_id);
        }

        public void reset_layout () {
            state.reset ();
            rebuild ();
            schedule_save ();
            foreach (string pid in panel_specs.keys) {
                emit_visibility_changed (pid, true);
            }
        }

        private static uint add_save_timeout (uint delay_ms, WeakWorkspaceRef ws_ref) {
            return GLib.Timeout.add (delay_ms, () => {
                var ws = ws_ref.get_workspace ();
                if (ws != null) {
                    ws._save_timer_id = 0;
                    Docking.save_layout (ws.state, ws.layout_path);
                }
                return GLib.Source.REMOVE;
            });
        }

        public void schedule_save (int delay_ms = 250) {
            if (!_persist) {
                return;
            }
            if (_save_timer_id != 0) {
                GLib.Source.remove (_save_timer_id);
                _save_timer_id = 0;
            }
            _save_timer_id = add_save_timeout ((uint) delay_ms, new WeakWorkspaceRef (this));
        }

        public void flush_save () {
            if (_save_timer_id != 0) {
                GLib.Source.remove (_save_timer_id);
                _save_timer_id = 0;
            }
            if (!_persist) {
                return;
            }
            Docking.save_layout (state, layout_path);
        }

        public void cancel_pending_save () {
            if (_save_timer_id != 0) {
                GLib.Source.remove (_save_timer_id);
                _save_timer_id = 0;
            }
        }

        private static ulong connect_window_close_flush (Gtk.Window window, WeakWorkspaceRef ws_ref) {
            return window.close_request.connect (() => {
                var ws = ws_ref.get_workspace ();
                if (ws != null && ws._save_timer_id != 0) {
                    ws.flush_save ();
                }
                return false;
            });
        }

        public ulong connect_close_flush (Gtk.Window window) {
            ulong id = connect_window_close_flush (window, new WeakWorkspaceRef (this));
            WindowAttachments.of (window).track_handler (window, id);
            return id;
        }

        private void sync_action_states () {
            if (_actions.is_empty) {
                return;
            }
            _syncing_actions = true;
            foreach (var entry in _actions.entries) {
                entry.value.set_state (new GLib.Variant.boolean (state.is_visible (entry.key)));
            }
            _syncing_actions = false;
        }

        private GLib.SimpleAction register_panel_action (Gtk.ApplicationWindow window, string pid) {
            var action = new GLib.SimpleAction.stateful (
                "panel_%s".printf (pid),
                null,
                new GLib.Variant.boolean (state.is_visible (pid))
            );
            var handler = new PanelActionHandler (this, pid);
            action.set_data<PanelActionHandler> ("sg-panel-action-handler", handler);
            action.activate.connect (handler.on_activate);
            action.change_state.connect (handler.on_change_state);
            window.add_action (action);
            WindowAttachments.of (window).track_action (action.name);
            return action;
        }

        private static void connect_reset_action (GLib.SimpleAction reset_action, WeakWorkspaceRef ws_ref) {
            reset_action.activate.connect ((param) => {
                var ws = ws_ref.get_workspace ();
                if (ws != null) {
                    ws.reset_layout ();
                }
            });
        }

        public Gee.Map<string, GLib.SimpleAction> install_window_actions (Gtk.ApplicationWindow window) {
            var actions = new Gee.HashMap<string, GLib.SimpleAction> ();
            foreach (string pid in panel_specs.keys) {
                actions.set (pid, register_panel_action (window, pid));
            }

            var reset_action = new GLib.SimpleAction ("reset_layout", null);
            connect_reset_action (reset_action, new WeakWorkspaceRef (this));
            window.add_action (reset_action);
            WindowAttachments.of (window).track_action (reset_action.name);

            _actions = actions;
            sync_action_states ();
            return actions;
        }

        public void uninstall_window_actions (Gtk.ApplicationWindow window) {
            foreach (string pid in _actions.keys) {
                window.remove_action ("panel_%s".printf (pid));
            }
            if (!_actions.is_empty) {
                window.remove_action ("reset_layout");
            }
            _actions.clear ();
        }
    }

    public class Docking : GLib.Object {
        private static DockProfile? _log_profile = null;
        private static DockProfile? _working_tree_profile = null;
        private static DockProfile? _standard_history_profile = null;
        private static DockProfile? _standard_local_files_profile = null;
        private static DockProfile? _standard_agents_profile = null;
        private static Gee.Map<string, DockProfile>? _main_dock_profiles = null;

        public static DockProfile LOG_PROFILE {
            get {
                if (_log_profile == null) {
                    string[] order = {
                        "repositories",
                        "branches",
                        "worktrees",
                        "graph",
                        "commit",
                        "files",
                        "comments",
                        "changes"
                    };
                    var titles = new Gee.HashMap<string, string> ();
                    titles.set ("repositories", _("Repositories"));
                    titles.set ("branches", _("Branches"));
                    titles.set ("worktrees", _("Worktrees"));
                    titles.set ("graph", _("Graph"));
                    titles.set ("commit", _("Commit"));
                    titles.set ("files", _("Files"));
                    titles.set ("comments", _("Comments"));
                    titles.set ("changes", _("Changes"));

                    var sides = new Gee.HashMap<string, DropZone> ();
                    sides.set ("repositories", DropZone.LEFT);
                    sides.set ("branches", DropZone.LEFT);
                    sides.set ("worktrees", DropZone.LEFT);
                    sides.set ("graph", DropZone.LEFT);
                    sides.set ("commit", DropZone.RIGHT);
                    sides.set ("files", DropZone.RIGHT);
                    sides.set ("comments", DropZone.RIGHT);
                    sides.set ("changes", DropZone.BOTTOM);

                    var ratios = new Gee.HashMap<string, double?> ();
                    ratios.set ("graph", 0.50);

                    var kinds = new Gee.HashMap<string, PanelRef> ();
                    kinds.set ("repositories", new PanelRef.repositories (true));
                    kinds.set ("branches", new PanelRef.branches (true));
                    kinds.set ("worktrees", new PanelRef (PanelKind.WORKTREES));
                    kinds.set ("graph", new PanelRef (PanelKind.GRAPH));
                    kinds.set ("commit", new PanelRef (PanelKind.COMMIT_DETAILS));
                    kinds.set ("files", new PanelRef (PanelKind.COMMIT_FILES));
                    kinds.set ("comments", new PanelRef (PanelKind.COMMENTS));
                    kinds.set ("changes", new PanelRef.changes (false, true));

                    _log_profile = new DockProfile (
                        "log_window",
                        order,
                        titles,
                        sides,
                        ratios,
                        default_log_layout_root,
                        "log_layout.json",
                        "log",
                        kinds
                    );
                    _log_profile.new_panel_placements.set ("worktrees", new PanelPlacement.tab ("branches"));
                }
                return _log_profile;
            }
        }

        public static DockProfile WORKING_TREE_PROFILE {
            get {
                if (_working_tree_profile == null) {
                    string[] order = {
                        "repositories",
                        "branches",
                        "worktrees",
                        "files",
                        "commit",
                        "changes",
                        "journal"
                    };
                    var titles = new Gee.HashMap<string, string> ();
                    titles.set ("repositories", _("Repositories"));
                    titles.set ("branches", _("Branches"));
                    titles.set ("worktrees", _("Worktrees"));
                    titles.set ("files", _("Files"));
                    titles.set ("commit", _("Commit"));
                    titles.set ("changes", _("Changes"));
                    titles.set ("journal", _("Journal"));

                    var sides = new Gee.HashMap<string, DropZone> ();
                    sides.set ("repositories", DropZone.LEFT);
                    sides.set ("branches", DropZone.LEFT);
                    sides.set ("worktrees", DropZone.LEFT);
                    sides.set ("files", DropZone.RIGHT);
                    sides.set ("commit", DropZone.RIGHT);
                    sides.set ("changes", DropZone.BOTTOM);
                    sides.set ("journal", DropZone.BOTTOM);

                    var ratios = new Gee.HashMap<string, double?> ();

                    var kinds = new Gee.HashMap<string, PanelRef> ();
                    kinds.set ("repositories", new PanelRef.repositories (false));
                    kinds.set ("branches", new PanelRef.branches (false));
                    kinds.set ("worktrees", new PanelRef (PanelKind.WORKTREES));
                    kinds.set ("files", new PanelRef (PanelKind.WORKING_FILES));
                    kinds.set ("commit", new PanelRef (PanelKind.COMMIT_BOX));
                    kinds.set ("changes", new PanelRef.changes (true, false));
                    kinds.set ("journal", new PanelRef (PanelKind.JOURNAL));

                    _working_tree_profile = new DockProfile (
                        "working_tree_window",
                        order,
                        titles,
                        sides,
                        ratios,
                        default_working_tree_layout_root,
                        "working_tree_layout.json",
                        "wt",
                        kinds
                    );
                    _working_tree_profile.new_panel_placements.set ("worktrees", new PanelPlacement.tab ("branches"));
                }
                return _working_tree_profile;
            }
        }

        public static DockProfile STANDARD_HISTORY_PROFILE {
            get {
                if (_standard_history_profile == null) {
                    string[] order = { "branches", "worktrees", "sidebar", "graph", "commit", "files", "changes" };
                    var titles = new Gee.HashMap<string, string> ();
                    titles.set ("branches", _("Branches"));
                    titles.set ("worktrees", _("Worktrees"));
                    titles.set ("sidebar", _("History"));
                    titles.set ("graph", _("Graph"));
                    titles.set ("commit", _("Commit"));
                    titles.set ("files", _("Changed files"));
                    titles.set ("changes", _("Changes"));

                    var sides = new Gee.HashMap<string, DropZone> ();
                    sides.set ("branches", DropZone.LEFT);
                    sides.set ("worktrees", DropZone.LEFT);
                    sides.set ("sidebar", DropZone.LEFT);
                    sides.set ("graph", DropZone.LEFT);
                    sides.set ("commit", DropZone.RIGHT);
                    sides.set ("files", DropZone.RIGHT);
                    sides.set ("changes", DropZone.BOTTOM);

                    var ratios = new Gee.HashMap<string, double?> ();
                    ratios.set ("graph", 0.50);

                    var kinds = new Gee.HashMap<string, PanelRef> ();
                    foreach (string pid in order) {
                        if (pid == "branches") {
                            kinds.set (pid, new PanelRef.branches (true));
                        } else if (pid == "worktrees") {
                            kinds.set (pid, new PanelRef (PanelKind.WORKTREES));
                        } else if (pid == "sidebar") {
                            kinds.set (pid, new PanelRef (PanelKind.HISTORY_SIDEBAR));
                        } else if (pid == "graph") {
                            kinds.set (pid, new PanelRef (PanelKind.GRAPH));
                        } else if (pid == "commit") {
                            kinds.set (pid, new PanelRef (PanelKind.COMMIT_DETAILS));
                        } else if (pid == "files") {
                            kinds.set (pid, new PanelRef (PanelKind.COMMIT_FILES));
                        } else if (pid == "changes") {
                            kinds.set (pid, new PanelRef.changes (false, true, false));
                        }
                    }

                    _standard_history_profile = new DockProfile (
                        "standard_history",
                        order,
                        titles,
                        sides,
                        ratios,
                        default_standard_history_layout_root,
                        "standard_history_layout.json",
                        "std_history",
                        kinds
                    );
                    // Layouts saved before the Branches panel joined History: put it above the sidebar.
                    _standard_history_profile.new_panel_placements.set (
                        "branches", new PanelPlacement ("sidebar", Gtk.Orientation.VERTICAL, 0.65, true)
                    );
                    _standard_history_profile.new_panel_placements.set ("worktrees", new PanelPlacement.tab ("branches"));
                }
                return _standard_history_profile;
            }
        }

        public static DockProfile STANDARD_LOCAL_FILES_PROFILE {
            get {
                if (_standard_local_files_profile == null) {
                    string[] order = {
                        "directories",
                        "files",
                        "commit",
                        "recent_commits",
                        "changes"
                    };
                    var titles = new Gee.HashMap<string, string> ();
                    titles.set ("directories", _("Directories"));
                    titles.set ("files", _("Changed files"));
                    titles.set ("commit", _("Commit"));
                    titles.set ("recent_commits", _("Recent Commits"));
                    titles.set ("changes", _("Changes"));

                    var sides = new Gee.HashMap<string, DropZone> ();
                    sides.set ("directories", DropZone.LEFT);
                    sides.set ("files", DropZone.LEFT);
                    sides.set ("commit", DropZone.RIGHT);
                    sides.set ("recent_commits", DropZone.RIGHT);
                    sides.set ("changes", DropZone.BOTTOM);

                    var ratios = new Gee.HashMap<string, double?> ();
                    ratios.set ("files", 0.50);

                    var kinds = new Gee.HashMap<string, PanelRef> ();
                    foreach (string pid in order) {
                        if (pid == "directories") {
                            kinds.set (pid, new PanelRef (PanelKind.DIRECTORIES));
                        } else if (pid == "commit") {
                            kinds.set (pid, new PanelRef (PanelKind.COMMIT_BOX));
                        } else if (pid == "files") {
                            kinds.set (pid, new PanelRef (PanelKind.WORKING_FILES));
                        } else if (pid == "recent_commits") {
                            kinds.set (pid, new PanelRef (PanelKind.JOURNAL));
                        } else if (pid == "changes") {
                            kinds.set (pid, new PanelRef.changes (true, false));
                        }
                    }

                    _standard_local_files_profile = new DockProfile (
                        "standard_local_files",
                        order,
                        titles,
                        sides,
                        ratios,
                        default_standard_local_files_layout_root,
                        "standard_local_files_layout.json",
                        "std_local",
                        kinds
                    );
                }
                return _standard_local_files_profile;
            }
        }

        public static DockProfile STANDARD_AGENTS_PROFILE {
            get {
                if (_standard_agents_profile == null) {
                    string[] order = { "sessions", "conversation", "composer" };
                    var titles = new Gee.HashMap<string, string> ();
                    titles.set ("sessions", _("Sessions"));
                    titles.set ("conversation", _("Conversation"));
                    titles.set ("composer", _("Prompt Composer"));

                    var sides = new Gee.HashMap<string, DropZone> ();
                    sides.set ("sessions", DropZone.LEFT);
                    sides.set ("conversation", DropZone.RIGHT);
                    sides.set ("composer", DropZone.BOTTOM);

                    var ratios = new Gee.HashMap<string, double?> ();

                    var kinds = new Gee.HashMap<string, PanelRef> ();
                    foreach (string pid in order) {
                        if (pid == "sessions") {
                            kinds.set (pid, new PanelRef (PanelKind.AGENT_SESSIONS));
                        } else if (pid == "conversation") {
                            kinds.set (pid, new PanelRef (PanelKind.AGENT_CONVERSATION));
                        } else if (pid == "composer") {
                            kinds.set (pid, new PanelRef (PanelKind.AGENT_COMPOSER));
                        }
                    }

                    _standard_agents_profile = new DockProfile (
                        "standard_agents",
                        order,
                        titles,
                        sides,
                        ratios,
                        default_standard_agents_layout_root,
                        "standard_agents_layout.json",
                        "std_agents",
                        kinds
                    );
                }
                return _standard_agents_profile;
            }
        }

        public static Gee.Map<string, DockProfile> MAIN_DOCK_PROFILES {
            get {
                if (_main_dock_profiles == null) {
                    var map = new Gee.HashMap<string, DockProfile> ();
                    DockProfile[] profiles = {
                        LOG_PROFILE,
                        WORKING_TREE_PROFILE,
                        STANDARD_HISTORY_PROFILE,
                        STANDARD_LOCAL_FILES_PROFILE,
                        STANDARD_AGENTS_PROFILE
                    };
                    foreach (var p in profiles) {
                        map.set (p.screen_id, p);
                    }
                    _main_dock_profiles = map;
                }
                return _main_dock_profiles;
            }
        }

        public static DockNode default_log_layout_root () {
            return new SplitNode (
                Gtk.Orientation.VERTICAL,
                0.56,
                new SplitNode (
                    Gtk.Orientation.HORIZONTAL,
                    0.17,
                    new SplitNode (
                        Gtk.Orientation.VERTICAL,
                        0.34,
                        new TabGroupNode.from_array ({ "repositories" }, "repositories"),
                        new TabGroupNode.from_array ({ "branches", "worktrees" }, "branches")
                    ),
                    new SplitNode (
                        Gtk.Orientation.HORIZONTAL,
                        0.67,
                        new TabGroupNode.from_array ({ "graph" }, "graph"),
                        new SplitNode (
                            Gtk.Orientation.VERTICAL,
                            0.38,
                            new TabGroupNode.from_array ({ "commit" }, "commit"),
                            new TabGroupNode.from_array ({ "files", "comments" }, "files")
                        )
                    )
                ),
                new TabGroupNode.from_array ({ "changes" }, "changes")
            );
        }

        public static DockNode default_working_tree_layout_root () {
            return new SplitNode (
                Gtk.Orientation.HORIZONTAL,
                0.16,
                new SplitNode (
                    Gtk.Orientation.VERTICAL,
                    0.33,
                    new TabGroupNode.from_array ({ "repositories" }, "repositories"),
                    new TabGroupNode.from_array ({ "branches", "worktrees" }, "branches")
                ),
                new SplitNode (
                    Gtk.Orientation.VERTICAL,
                    0.65,
                    new SplitNode (
                        Gtk.Orientation.VERTICAL,
                        0.56,
                        new SplitNode (
                            Gtk.Orientation.HORIZONTAL,
                            0.62,
                            new TabGroupNode.from_array ({ "files" }, "files"),
                            new TabGroupNode.from_array ({ "commit" }, "commit")
                        ),
                        new TabGroupNode.from_array ({ "changes" }, "changes")
                    ),
                    new TabGroupNode.from_array ({ "journal" }, "journal")
                )
            );
        }

        public static DockNode default_standard_history_layout_root () {
            return new SplitNode (
                Gtk.Orientation.VERTICAL,
                0.56,
                new SplitNode (
                    Gtk.Orientation.HORIZONTAL,
                    0.15,
                    new SplitNode (
                        Gtk.Orientation.VERTICAL,
                        0.65,
                        new TabGroupNode.from_array ({ "branches", "worktrees" }, "branches"),
                        new TabGroupNode.from_array ({ "sidebar" }, "sidebar")
                    ),
                    new SplitNode (
                        Gtk.Orientation.HORIZONTAL,
                        0.67,
                        new TabGroupNode.from_array ({ "graph" }, "graph"),
                        new SplitNode (
                            Gtk.Orientation.VERTICAL,
                            0.42,
                            new TabGroupNode.from_array ({ "commit" }, "commit"),
                            new TabGroupNode.from_array ({ "files" }, "files")
                        )
                    )
                ),
                new TabGroupNode.from_array ({ "changes" }, "changes")
            );
        }

        public static DockNode default_standard_local_files_layout_root () {
            return new SplitNode (
                Gtk.Orientation.VERTICAL,
                0.56,
                new SplitNode (
                    Gtk.Orientation.HORIZONTAL,
                    0.15,
                    new TabGroupNode.from_array ({ "directories" }, "directories"),
                    new SplitNode (
                        Gtk.Orientation.HORIZONTAL,
                        0.64,
                        new TabGroupNode.from_array ({ "files" }, "files"),
                        new SplitNode (
                            Gtk.Orientation.VERTICAL,
                            0.56,
                            new TabGroupNode.from_array ({ "commit" }, "commit"),
                            new TabGroupNode.from_array ({ "recent_commits" }, "recent_commits")
                        )
                    )
                ),
                new TabGroupNode.from_array ({ "changes" }, "changes")
            );
        }

        public static DockNode default_standard_agents_layout_root () {
            return new SplitNode (
                Gtk.Orientation.HORIZONTAL,
                0.22,
                new TabGroupNode.from_array ({ "sessions" }, "sessions"),
                new SplitNode (
                    Gtk.Orientation.VERTICAL,
                    0.78,
                    new TabGroupNode.from_array ({ "conversation" }, "conversation"),
                    new TabGroupNode.from_array ({ "composer" }, "composer")
                )
            );
        }

        public static double clamp_ratio (double ratio) {
            if (!ratio.is_finite ()) {
                return 0.5;
            }
            return double.max (0.08, double.min (0.92, ratio));
        }

        public static DropZone compute_drop_zone (double width, double height, double x, double y) {
            if (width <= 0.0 || height <= 0.0) {
                return DropZone.CENTER;
            }
            double edge_x = width * 0.25;
            double edge_y = height * 0.25;
            double best_score = double.MAX;
            DropZone best_zone = DropZone.CENTER;
            bool found = false;

            if (x < edge_x) {
                double score = x / edge_x;
                if (!found || score < best_score) {
                    best_score = score;
                    best_zone = DropZone.LEFT;
                    found = true;
                }
            }
            if (x > width - edge_x) {
                double score = (width - x) / edge_x;
                if (!found || score < best_score) {
                    best_score = score;
                    best_zone = DropZone.RIGHT;
                    found = true;
                }
            }
            if (y < edge_y) {
                double score = y / edge_y;
                if (!found || score < best_score) {
                    best_score = score;
                    best_zone = DropZone.TOP;
                    found = true;
                }
            }
            if (y > height - edge_y) {
                double score = (height - y) / edge_y;
                if (!found || score < best_score) {
                    best_score = score;
                    best_zone = DropZone.BOTTOM;
                    found = true;
                }
            }
            return found ? best_zone : DropZone.CENTER;
        }

        public static DockLayoutState default_layout_state (DockProfile? profile = null) {
            DockProfile p = (profile != null) ? profile : LOG_PROFILE;
            return new DockLayoutState (p.default_root_factory (), null, 1, p);
        }

        public static string resolve_layout_path (DockProfile profile, string? explicit_path = null) {
            if (explicit_path != null && explicit_path.strip () != "") {
                return explicit_path;
            }
            string? layout_dir = Environment.get_variable ("NOGIT_LAYOUT_DIR");
            if (layout_dir != null && layout_dir.strip () != "") {
                return Path.build_filename (layout_dir.strip (), profile.layout_filename);
            }
            if (profile.screen_id == "log_window") {
                string? env_override = Environment.get_variable ("NOGIT_LOG_LAYOUT_PATH");
                if (env_override != null && env_override.strip () != "") {
                    return env_override.strip ();
                }
            }
            return Path.build_filename (
                Environment.get_user_config_dir (),
                "nogit",
                profile.layout_filename
            );
        }

        private static void build_node_json (Json.Builder builder, DockNode node) {
            var grp = node as TabGroupNode;
            if (grp != null) {
                builder.begin_object ();
                builder.set_member_name ("type");
                builder.add_string_value ("tabs");
                builder.set_member_name ("panel_ids");
                builder.begin_array ();
                foreach (string pid in grp.panel_ids) {
                    builder.add_string_value (pid);
                }
                builder.end_array ();
                builder.set_member_name ("active_id");
                builder.add_string_value (grp.active_id);
                builder.end_object ();
                return;
            }

            var split = (SplitNode) node;
            builder.begin_object ();
            builder.set_member_name ("type");
            builder.add_string_value ("split");
            builder.set_member_name ("orientation");
            builder.add_string_value (
                split.orientation == Gtk.Orientation.HORIZONTAL ? "horizontal" : "vertical"
            );
            builder.set_member_name ("ratio");
            double rounded = Math.round (split.ratio * 1000000.0) / 1000000.0;
            builder.add_double_value (rounded);
            builder.set_member_name ("first");
            build_node_json (builder, split.first);
            builder.set_member_name ("second");
            build_node_json (builder, split.second);
            builder.end_object ();
        }

        public static Json.Node layout_to_json (DockLayoutState state) {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("version");
            builder.add_int_value (1);
            builder.set_member_name ("root");
            if (state.root == null) {
                builder.add_null_value ();
            } else {
                build_node_json (builder, state.root);
            }
            builder.set_member_name ("hidden_ids");
            builder.begin_array ();
            foreach (string pid in state.hidden_ids) {
                builder.add_string_value (pid);
            }
            builder.end_array ();
            if (state.expanded_repos.size > 0) {
                builder.set_member_name ("expanded_repos");
                builder.begin_array ();
                foreach (string ek in state.expanded_repos) {
                    builder.add_string_value (ek);
                }
                builder.end_array ();
            }
            builder.end_object ();
            return builder.get_root ();
        }

        private static DockNode? parse_node_json (
            Json.Node? raw,
            Gee.Set<string> seen,
            Gee.Set<string> panel_set
        ) throws GLib.Error {
            if (raw == null || raw.get_node_type () != Json.NodeType.OBJECT) {
                throw new GLib.IOError.INVALID_DATA ("Layout node must be a JSON object");
            }
            var obj = raw.get_object ();
            if (!obj.has_member ("type")) {
                throw new GLib.IOError.INVALID_DATA ("Layout node missing type");
            }
            var type_node = obj.get_member ("type");
            if (type_node.get_node_type () != Json.NodeType.VALUE || type_node.get_value_type () != typeof (string)) {
                throw new GLib.IOError.INVALID_DATA ("Layout node type must be a string");
            }
            string kind = type_node.get_string ();

            if (kind == "tabs") {
                if (!obj.has_member ("panel_ids")) {
                    throw new GLib.IOError.INVALID_DATA ("Tab node missing panel_ids");
                }
                var ids_node = obj.get_member ("panel_ids");
                if (ids_node.get_node_type () != Json.NodeType.ARRAY) {
                    throw new GLib.IOError.INVALID_DATA ("Tab node requires panel_ids array");
                }
                var arr = ids_node.get_array ();
                var cleaned = new Gee.ArrayList<string> ();
                for (uint i = 0; i < arr.get_length (); i++) {
                    var elem = arr.get_element (i);
                    if (elem.get_node_type () == Json.NodeType.VALUE && elem.get_value_type () == typeof (string)) {
                        string pid = elem.get_string ();
                        if (pid != "" && (pid in panel_set) && !(pid in seen)) {
                            seen.add (pid);
                            cleaned.add (pid);
                        }
                    }
                }
                if (cleaned.is_empty) {
                    return null;
                }
                string active = cleaned.get (0);
                if (obj.has_member ("active_id")) {
                    var active_node = obj.get_member ("active_id");
                    if (active_node.get_node_type () == Json.NodeType.VALUE &&
                        active_node.get_value_type () == typeof (string)) {
                        string candidate = active_node.get_string ();
                        if (candidate in cleaned) {
                            active = candidate;
                        }
                    }
                }
                return new TabGroupNode (cleaned, active);
            }

            if (kind == "split") {
                if (!obj.has_member ("orientation")) {
                    throw new GLib.IOError.INVALID_DATA ("Split node missing orientation");
                }
                var orient_node = obj.get_member ("orientation");
                if (orient_node.get_node_type () != Json.NodeType.VALUE ||
                    orient_node.get_value_type () != typeof (string)) {
                    throw new GLib.IOError.INVALID_DATA ("Invalid split orientation");
                }
                string orient_str = orient_node.get_string ();
                Gtk.Orientation orient;
                if (orient_str == "horizontal") {
                    orient = Gtk.Orientation.HORIZONTAL;
                } else if (orient_str == "vertical") {
                    orient = Gtk.Orientation.VERTICAL;
                } else {
                    throw new GLib.IOError.INVALID_DATA ("Unknown split orientation: %s", orient_str);
                }

                double ratio_val = 0.5;
                if (obj.has_member ("ratio")) {
                    var ratio_node = obj.get_member ("ratio");
                    if (ratio_node.get_node_type () != Json.NodeType.VALUE) {
                        throw new GLib.IOError.INVALID_DATA ("Invalid split ratio");
                    }
                    GLib.Type rtype = ratio_node.get_value_type ();
                    if (rtype == typeof (double)) {
                        ratio_val = ratio_node.get_double ();
                    } else if (rtype == typeof (int64)) {
                        ratio_val = (double) ratio_node.get_int ();
                    } else {
                        throw new GLib.IOError.INVALID_DATA ("Split ratio must be numeric");
                    }
                    if (!ratio_val.is_finite ()) {
                        throw new GLib.IOError.INVALID_DATA ("Split ratio must be finite");
                    }
                }

                var first = parse_node_json (
                    obj.has_member ("first") ? obj.get_member ("first") : null,
                    seen,
                    panel_set
                );
                var second = parse_node_json (
                    obj.has_member ("second") ? obj.get_member ("second") : null,
                    seen,
                    panel_set
                );
                if (first == null && second == null) {
                    return null;
                }
                if (first == null) {
                    return second;
                }
                if (second == null) {
                    return first;
                }
                return new SplitNode (orient, clamp_ratio (ratio_val), first, second);
            }

            throw new GLib.IOError.INVALID_DATA ("Unknown node type: %s", kind);
        }

        public static DockLayoutState layout_from_json (Json.Node? root_node, DockProfile profile) {
            try {
                if (root_node == null || root_node.get_node_type () != Json.NodeType.OBJECT) {
                    throw new GLib.IOError.INVALID_DATA ("Layout root must be a JSON object");
                }
                var obj = root_node.get_object ();
                if (!obj.has_member ("version")) {
                    throw new GLib.IOError.INVALID_DATA ("Layout missing version");
                }
                var ver_node = obj.get_member ("version");
                if (ver_node.get_node_type () != Json.NodeType.VALUE ||
                    ver_node.get_value_type () != typeof (int64) ||
                    ver_node.get_int () != 1) {
                    throw new GLib.IOError.INVALID_DATA ("Invalid layout version");
                }

                var seen = new Gee.HashSet<string> ();
                if (!obj.has_member ("root")) {
                    throw new GLib.IOError.INVALID_DATA ("Layout missing root");
                }
                DockNode? parsed_root = null;
                var raw_root = obj.get_member ("root");
                if (raw_root != null && raw_root.get_node_type () != Json.NodeType.NULL) {
                    parsed_root = parse_node_json (raw_root, seen, profile.panel_set);
                }

                var hidden = new Gee.ArrayList<string> ();
                if (obj.has_member ("hidden_ids")) {
                    var hidden_node = obj.get_member ("hidden_ids");
                    if (hidden_node.get_node_type () != Json.NodeType.ARRAY) {
                        throw new GLib.IOError.INVALID_DATA ("hidden_ids must be an array");
                    }
                    var arr = hidden_node.get_array ();
                    for (uint i = 0; i < arr.get_length (); i++) {
                        var elem = arr.get_element (i);
                        if (elem.get_node_type () == Json.NodeType.VALUE &&
                            elem.get_value_type () == typeof (string)) {
                            string pid = elem.get_string ();
                            if (pid != "" && (pid in profile.panel_set) && !(pid in seen)) {
                                seen.add (pid);
                                hidden.add (pid);
                            }
                        }
                    }
                }

                foreach (string pid in profile.panel_order) {
                    if (!(pid in seen)) {
                        seen.add (pid);
                        // A panel newer than the saved layout goes next to its anchor, else it starts hidden.
                        var placement = profile.new_panel_placements.get (pid);
                        DockNode? placed = (placement != null && parsed_root != null)
                            ? place_new_panel (parsed_root, pid, placement) : null;
                        if (placed != null) {
                            parsed_root = placed;
                        } else {
                            hidden.add (pid);
                        }
                    }
                }

                var layout = new DockLayoutState (parsed_root, hidden, 1, profile);
                if (obj.has_member ("expanded_repos")) {
                    var exp_node = obj.get_member ("expanded_repos");
                    if (exp_node.get_node_type () == Json.NodeType.ARRAY) {
                        var arr = exp_node.get_array ();
                        for (uint i = 0; i < arr.get_length (); i++) {
                            var elem = arr.get_element (i);
                            if (elem.get_node_type () == Json.NodeType.VALUE
                                && elem.get_value_type () == typeof (string)) {
                                string ek = elem.get_string ();
                                if (ek != "") {
                                    layout.expanded_repos.add (ek);
                                }
                            }
                        }
                    }
                }
                return layout;
            } catch (GLib.Error e) {
                GLib.debug ("Invalid %s layout data (%s); falling back to default.", profile.screen_id, e.message);
                return default_layout_state (profile);
            }
        }

        /* `root` with `pid` next to (or a tab in) the tab group holding `p.anchor`; null when the anchor is absent. */
        private static DockNode? place_new_panel (DockNode root, string pid, PanelPlacement p) {
            var tab = root as TabGroupNode;
            if (tab != null) {
                if (!(p.anchor in tab.panel_ids)) {
                    return null;
                }
                if (p.as_tab) {
                    tab.panel_ids.add (pid);
                    return tab;
                }
                var fresh = new TabGroupNode.from_array ({ pid }, pid);
                return p.before ? new SplitNode (p.orientation, p.ratio, fresh, tab)
                                : new SplitNode (p.orientation, p.ratio, tab, fresh);
            }
            var split = root as SplitNode;
            if (split == null) {
                return null;
            }
            var first = place_new_panel (split.first, pid, p);
            if (first != null) {
                split.first = first;
                return split;
            }
            var second = place_new_panel (split.second, pid, p);
            if (second != null) {
                split.second = second;
                return split;
            }
            return null;
        }

        public static DockLayoutState load_layout (string? path, DockProfile profile) {
            string target = resolve_layout_path (profile, path);
            Json.Node? root_node = NoGit.Core.JsonStore.load_or_backup (target);
            if (root_node == null) {
                return default_layout_state (profile);
            }
            return layout_from_json (root_node, profile);
        }

        public static string? save_layout (DockLayoutState state, string? path = null) {
            string target = resolve_layout_path (state.profile, path);
            try {
                NoGit.Core.JsonStore.save_atomic (target, layout_to_json (state));
                return target;
            } catch (GLib.Error e) {
                GLib.debug ("Unable to save %s layout to %s: %s", state.profile.screen_id, target, e.message);
                return null;
            }
        }

        public static void detach_widget (Gtk.Widget widget) {
            var parent = widget.get_parent ();
            if (parent == null) {
                return;
            }
            var paned = parent as Gtk.Paned;
            if (paned != null) {
                if (paned.get_start_child () == widget) {
                    paned.set_start_child (null);
                } else if (paned.get_end_child () == widget) {
                    paned.set_end_child (null);
                }
                return;
            }
            var notebook = parent as Gtk.Notebook;
            if (notebook != null) {
                int page_num = notebook.page_num (widget);
                if (page_num >= 0) {
                    notebook.remove_page (page_num);
                }
                return;
            }
            var box = parent as Gtk.Box;
            if (box != null) {
                box.remove (widget);
                return;
            }
            var stack = parent as Gtk.Stack;
            if (stack != null) {
                stack.remove (widget);
                return;
            }
            var grid = parent as Gtk.Grid;
            if (grid != null) {
                grid.remove (widget);
                return;
            }
            var overlay = parent as Gtk.Overlay;
            if (overlay != null) {
                if (overlay.get_child () == widget) {
                    overlay.set_child (null);
                } else {
                    overlay.remove_overlay (widget);
                }
                return;
            }
            var frame = parent as Gtk.Frame;
            if (frame != null) {
                frame.set_child (null);
                return;
            }
            var scrolled = parent as Gtk.ScrolledWindow;
            if (scrolled != null) {
                scrolled.set_child (null);
                return;
            }
            // A ScrolledWindow wraps non-scrollable children in a Viewport; a raw unparent ()
            // would leave the viewport pointing at the widget and detach it again later.
            var viewport = parent as Gtk.Viewport;
            if (viewport != null) {
                viewport.set_child (null);
                return;
            }
            var win = parent as Gtk.Window;
            if (win != null) {
                win.set_child (null);
                return;
            }
            widget.unparent ();
        }
    }
}
