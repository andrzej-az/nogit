using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Rebuilds a toolbar Gtk.Box in the order of a normalized layout, re-parenting
     * existing `.ui` widgets so builder-id lookups and bindings remain intact.
     */
    public class ToolbarBuilder : GLib.Object {
        public Gtk.Box box { get; construct; }
        public Gtk.Builder builder { get; construct; }
        public Gee.HashMap<string, string> slots { get; construct; }

        private Gee.HashMap<string, Gtk.Widget> originals = new Gee.HashMap<string, Gtk.Widget> ();
        private Gee.HashMap<string, Gtk.Widget> created = new Gee.HashMap<string, Gtk.Widget> ();

        public ToolbarBuilder (
            Gtk.Builder builder,
            Gtk.Box box,
            Gee.HashMap<string, string> slots
        ) {
            Object (builder: builder, box: box, slots: slots);
            foreach (var entry in slots.entries) {
                var w = builder.get_object (entry.value) as Gtk.Widget;
                if (w != null) {
                    originals.set (entry.key, w);
                } else {
                    warning ("ToolbarBuilder: missing widget '%s' for catalog id '%s'", entry.value, entry.key);
                }
            }
        }

        public static Gee.HashMap<string, string> classic_slots () {
            var map = new Gee.HashMap<string, string> ();
            map.set ("pull", "chrome_pull_btn");
            map.set ("sync", "chrome_sync_btn");
            map.set ("push", "chrome_push_btn");
            map.set ("stage", "chrome_btn_stage");
            map.set ("index_editor", "chrome_btn_index_editor");
            map.set ("unstage", "chrome_btn_unstage");
            map.set ("discard", "chrome_btn_discard");
            map.set ("stash", "chrome_stash_btn");
            map.set ("apply", "chrome_apply_btn");
            map.set ("log", "chrome_log_btn");
            map.set ("blame", "chrome_btn_blame");
            map.set ("investigate", "chrome_btn_investigate");
            map.set ("git_flow", "chrome_gitflow_btn");
            map.set ("merge", "chrome_btn_merge");
            map.set ("rebase", "chrome_btn_rebase");
            map.set ("discover", "chrome_btn_discover");
            return map;
        }

        public static Gee.HashMap<string, string> history_slots () {
            var map = new Gee.HashMap<string, string> ();
            map.set ("pull", "std_history_pull_btn");
            map.set ("push", "std_history_push_btn");
            map.set ("branch", "std_btn_add_branch");
            map.set ("tag", "std_history_btn_tag");
            map.set ("merge", "std_btn_merge");
            map.set ("rebase", "std_btn_rebase");
            map.set ("cherry_pick", "std_btn_cherry_pick");
            map.set ("revert", "std_history_revert_btn");
            map.set ("discover", "std_history_btn_discover");
            return map;
        }

        public static Gee.HashMap<string, string> local_slots () {
            var map = new Gee.HashMap<string, string> ();
            map.set ("pull", "std_local_pull_btn");
            map.set ("push", "std_local_push_btn");
            map.set ("start", "std_local_btn_start");
            map.set ("stage", "std_local_btn_stage");
            map.set ("index_editor", "std_local_btn_index_editor");
            map.set ("unstage", "std_local_btn_unstage");
            map.set ("discard", "std_local_btn_discard");
            map.set ("delete", "std_local_btn_delete");
            map.set ("stash", "std_local_btn_stash");
            map.set ("discover", "std_local_btn_discover");
            return map;
        }

        /** Rebuilds `box` in `layout` order. `show_text` applies to every button. */
        public void apply (string[] layout, bool show_text) {
            var child = box.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                box.remove (child);
                child = next;
            }

            foreach (unowned string id in layout) {
                if (ToolbarLayout.is_separator_id (id)) {
                    var sep = new Gtk.Separator (Gtk.Orientation.VERTICAL);
                    box.append (sep);
                    continue;
                }
                if (ToolbarLayout.is_spacer_id (id)) {
                    var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                    spacer.set_hexpand (true);
                    box.append (spacer);
                    continue;
                }

                var item = ToolbarCatalog.find (id);
                if (item == null) {
                    continue;
                }

                Gtk.Widget? widget = originals.get (id);
                if (widget == null) {
                    widget = created.get (id);
                }
                if (widget == null) {
                    widget = create_widget (item);
                    if (widget != null) {
                        created.set (id, widget);
                    }
                }
                if (widget == null) {
                    continue;
                }

                var lbl = find_text_label (widget);
                if (lbl != null) {
                    lbl.set_visible (show_text);
                }
                widget.set_tooltip_text (_(item.label));
                box.append (widget);
            }
        }

        private Gtk.Widget? create_widget (ToolbarCatalogItem item) {
            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            var img = new Gtk.Image.from_icon_name (item.icon_name);
            img.set_pixel_size (16);
            var lbl = new Gtk.Label (_(item.label));
            inner.append (img);
            inner.append (lbl);

            if (item.kind == ToolbarItemKind.SPLIT) {
                var split = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                split.add_css_class ("linked");
                var main_btn = new Gtk.Button ();
                main_btn.set_child (inner);
                if (item.action != null) {
                    main_btn.set_action_name (item.action);
                }
                split.append (main_btn);
                var arrow = new Gtk.MenuButton ();
                if (item.menu_id != null) {
                    MainMenus.ensure_loaded (builder);
                    var model = builder.get_object (item.menu_id) as GLib.MenuModel;
                    if (model != null) {
                        arrow.set_menu_model (model);
                    }
                }
                split.append (arrow);
                split.set_tooltip_text (_(item.label));
                return split;
            }

            if (item.kind == ToolbarItemKind.MENU) {
                var btn = new Gtk.MenuButton ();
                btn.set_child (inner);
                if (item.menu_id != null) {
                    MainMenus.ensure_loaded (builder);
                    var model = builder.get_object (item.menu_id) as GLib.MenuModel;
                    if (model != null) {
                        btn.set_menu_model (model);
                    }
                }
                btn.set_tooltip_text (_(item.label));
                return btn;
            }

            var btn = new Gtk.Button ();
            btn.set_child (inner);
            if (item.action != null) {
                btn.set_action_name (item.action);
            }
            btn.set_tooltip_text (_(item.label));
            return btn;
        }

        private static Gtk.Label? find_text_label (Gtk.Widget w) {
            var lbl = w as Gtk.Label;
            if (lbl != null && !lbl.has_css_class ("sg-badge-ahead")) {
                return lbl;
            }
            for (var ch = w.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
                var found = find_text_label (ch);
                if (found != null) {
                    return found;
                }
            }
            return null;
        }
    }
}
