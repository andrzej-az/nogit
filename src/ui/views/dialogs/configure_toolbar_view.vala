using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Dialog for configuring a toolbar's items, order, spacers, and global label visibility.
     * Backed by {@link ConfigureToolbarViewModel}.
     */
    public class ConfigureToolbarView : View {
        private ConfigureToolbarViewModel? vm = null;

        public static void present (
            Gtk.Window parent,
            SettingsService settings,
            string toolbar_key,
            string[] defaults
        ) {
            var builder = new Gtk.Builder ();
            try {
                builder.add_from_resource (Theme.RESOURCE_PREFIX + "/ui/dialogs_configure_toolbar.ui");
            } catch (GLib.Error e) {
                warning ("Failed to load dialogs_configure_toolbar.ui: %s", e.message);
                return;
            }
            var win = builder.get_object ("dialog_configure_toolbar") as Gtk.Window;
            if (win == null) {
                return;
            }
            win.set_transient_for (parent);
            var view_vm = new ConfigureToolbarViewModel (
                toolbar_key,
                defaults,
                settings.get_toolbar_layout (toolbar_key),
                settings.toolbar_show_text
            );
            configure_dialog (builder, win, view_vm, settings);
            win.present ();
        }

        protected override void configure () {
            // Standalone gallery/preview path (ConfigureToolbarView.present passes the clicked toolbar key).
            var svc = (context != null && context.services != null) ? context.services.settings : null;
            string[] saved = (svc != null) ? svc.get_toolbar_layout ("classic") : ToolbarDefaults.CLASSIC;
            bool show_text = (svc != null) ? svc.toolbar_show_text : true;
            vm = new ConfigureToolbarViewModel ("classic", ToolbarDefaults.CLASSIC, saved, show_text);
            configure_dialog (builder, window, vm, svc);
        }

        private static void sync_button_sensitivity (
            Gtk.SingleSelection avail_sel,
            Gtk.SingleSelection sel_sel,
            ConfigureToolbarViewModel vm,
            Gtk.Button? add_btn,
            Gtk.Button? remove_btn,
            Gtk.Button? up_btn,
            Gtk.Button? down_btn
        ) {
            bool has_avail = avail_sel.get_selected () != Gtk.INVALID_LIST_POSITION;
            uint s_pos = sel_sel.get_selected ();
            bool has_sel = s_pos != Gtk.INVALID_LIST_POSITION;
            uint s_count = vm.selected.get_n_items ();
            if (add_btn != null) {
                add_btn.set_sensitive (has_avail);
            }
            if (remove_btn != null) {
                remove_btn.set_sensitive (has_sel);
            }
            if (up_btn != null) {
                up_btn.set_sensitive (has_sel && s_pos > 0);
            }
            if (down_btn != null) {
                down_btn.set_sensitive (has_sel && s_pos + 1 < s_count);
            }
        }

        private static void configure_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            ConfigureToolbarViewModel vm,
            SettingsService? settings
        ) {
            var avail_list = builder.get_object ("cfg_tb_available_list") as Gtk.ListView;
            var sel_list = builder.get_object ("cfg_tb_selected_list") as Gtk.ListView;
            var add_btn = builder.get_object ("cfg_tb_add_btn") as Gtk.Button;
            var remove_btn = builder.get_object ("cfg_tb_remove_btn") as Gtk.Button;
            var up_btn = builder.get_object ("cfg_tb_up_btn") as Gtk.Button;
            var down_btn = builder.get_object ("cfg_tb_down_btn") as Gtk.Button;
            var show_text_chk = builder.get_object ("cfg_tb_show_text_check") as Gtk.CheckButton;
            var reset_btn = builder.get_object ("cfg_tb_reset_btn") as Gtk.Button;
            var cancel_btn = builder.get_object ("cfg_tb_cancel_btn") as Gtk.Button;
            var ok_btn = builder.get_object ("cfg_tb_ok_btn") as Gtk.Button;

            if (avail_list == null || sel_list == null) {
                return;
            }

            var avail_sel = new Gtk.SingleSelection (vm.available);
            avail_sel.set_autoselect (false);
            avail_sel.set_can_unselect (true);
            avail_list.set_model (avail_sel);
            avail_list.set_factory (make_row_factory (true));

            var sel_sel = new Gtk.SingleSelection (vm.selected);
            sel_sel.set_autoselect (false);
            sel_sel.set_can_unselect (true);
            sel_list.set_model (sel_sel);
            sel_list.set_factory (make_row_factory (false));

            attach_selected_drop_target (sel_list, vm);

            if (show_text_chk != null) {
                show_text_chk.set_active (vm.show_text);
                var vm_ref = new WeakObjectRef (vm);
                show_text_chk.toggled.connect (() => {
                    var v = vm_ref.get_obj () as ConfigureToolbarViewModel;
                    if (v != null) {
                        v.show_text = show_text_chk.get_active ();
                    }
                });
                vm.notify["show-text"].connect (() => {
                    show_text_chk.set_active (vm.show_text);
                });
            }

            avail_sel.selection_changed.connect ((pos, n) => {
                sync_button_sensitivity (avail_sel, sel_sel, vm, add_btn, remove_btn, up_btn, down_btn);
            });
            sel_sel.selection_changed.connect ((pos, n) => {
                sync_button_sensitivity (avail_sel, sel_sel, vm, add_btn, remove_btn, up_btn, down_btn);
            });
            vm.changed.connect (() => {
                sync_button_sensitivity (avail_sel, sel_sel, vm, add_btn, remove_btn, up_btn, down_btn);
            });
            sync_button_sensitivity (avail_sel, sel_sel, vm, add_btn, remove_btn, up_btn, down_btn);

            if (add_btn != null) {
                add_btn.clicked.connect (() => {
                    uint pos = avail_sel.get_selected ();
                    if (pos == Gtk.INVALID_LIST_POSITION) {
                        if (vm.available.get_n_items () == 0) {
                            return;
                        }
                        pos = 0;
                    }
                    uint sel_pos = sel_sel.get_selected ();
                    int insert_at = (sel_pos != Gtk.INVALID_LIST_POSITION) ? (int) (sel_pos + 1) : -1;
                    vm.add_from_available (pos, insert_at);
                });
            }

            if (remove_btn != null) {
                remove_btn.clicked.connect (() => {
                    uint pos = sel_sel.get_selected ();
                    if (pos != Gtk.INVALID_LIST_POSITION) {
                        vm.remove_selected (pos);
                    }
                });
            }

            if (up_btn != null) {
                up_btn.clicked.connect (() => {
                    uint pos = sel_sel.get_selected ();
                    if (pos != Gtk.INVALID_LIST_POSITION && pos > 0) {
                        vm.move_selected (pos, pos - 1);
                        sel_sel.set_selected (pos - 1);
                    }
                });
            }

            if (down_btn != null) {
                down_btn.clicked.connect (() => {
                    uint pos = sel_sel.get_selected ();
                    if (pos != Gtk.INVALID_LIST_POSITION && pos + 1 < vm.selected.get_n_items ()) {
                        vm.move_selected (pos, pos + 1);
                        sel_sel.set_selected (pos + 1);
                    }
                });
            }

            if (reset_btn != null) {
                reset_btn.clicked.connect (() => {
                    vm.reset_to_default ();
                });
            }

            if (ok_btn != null) {
                var win_ref = new WeakWindowRef (window);
                var set_ref = (settings != null) ? new WeakObjectRef (settings) : null;
                ok_btn.clicked.connect (() => {
                    var s = (set_ref != null) ? (set_ref.get_obj () as SettingsService) : null;
                    if (s != null) {
                        s.set_toolbar_layout (vm.toolbar_key, ToolbarLayout.encode_saved (vm.layout ()));
                        s.toolbar_show_text = vm.show_text;
                    }
                    var w = win_ref.get_window ();
                    if (w != null) {
                        w.close ();
                    }
                });
            }

            if (cancel_btn != null) {
                ViewHelpers.wire_close_button (builder, "cfg_tb_cancel_btn", window);
            }
        }

        private static Gtk.SignalListItemFactory make_row_factory (bool is_available) {
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((obj) => {
                var li = obj as Gtk.ListItem;
                if (li == null) {
                    return;
                }
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                box.set_margin_top (4);
                box.set_margin_bottom (4);
                box.set_margin_start (6);
                box.set_margin_end (6);

                var img = new Gtk.Image ();
                img.set_pixel_size (16);
                var lbl = new Gtk.Label ("");
                lbl.set_xalign (0.0f);
                lbl.set_hexpand (true);
                box.append (img);
                box.append (lbl);

                var drag = new Gtk.DragSource ();
                drag.set_actions (Gdk.DragAction.MOVE);
                var li_ref = new WeakObjectRef (li);
                drag.prepare.connect ((src, x, y) => {
                    var item_ref = li_ref.get_obj () as Gtk.ListItem;
                    if (item_ref == null) {
                        return null;
                    }
                    var row = item_ref.get_item () as ToolbarListRow;
                    if (row == null) {
                        return null;
                    }
                    string payload = is_available
                        ? ("avail:" + row.id)
                        : ("sel:" + item_ref.get_position ().to_string ());
                    var val = GLib.Value (typeof (string));
                    val.set_string (payload);
                    return new Gdk.ContentProvider.for_value (val);
                });
                box.add_controller (drag);

                // Same convention as other list rows (see ContextMenu.listview_position_at).
                box.set_data<Gtk.ListItem> ("nogit-list-item", li);
                li.set_child (box);
            });

            factory.bind.connect ((obj) => {
                var li = obj as Gtk.ListItem;
                if (li == null) {
                    return;
                }
                var row = li.get_item () as ToolbarListRow;
                var box = li.get_child () as Gtk.Box;
                if (row == null || box == null) {
                    return;
                }
                var img = box.get_first_child () as Gtk.Image;
                var lbl = (img != null) ? (img.get_next_sibling () as Gtk.Label) : null;
                if (row.is_spacer) {
                    if (img != null) {
                        img.set_visible (false);
                    }
                    if (lbl != null) {
                        lbl.set_text (row.label);
                    }
                    box.set_tooltip_text (row.is_separator ? _("Separator") : _("Flexible spacer"));
                } else {
                    if (img != null) {
                        img.set_visible (true);
                        img.set_from_icon_name (row.icon_name);
                    }
                    if (lbl != null) {
                        lbl.set_text (_(row.label));
                    }
                    box.set_tooltip_text (null);
                }
            });

            return factory;
        }

        private static void attach_selected_drop_target (Gtk.ListView sel_list, ConfigureToolbarViewModel vm) {
            var drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            var list_ref = new WeakObjectRef (sel_list);
            var vm_ref = new WeakObjectRef (vm);

            drop.drop.connect ((target, val, x, y) => {
                var list = list_ref.get_obj () as Gtk.ListView;
                var v = vm_ref.get_obj () as ConfigureToolbarViewModel;
                if (list == null || v == null || !val.holds (typeof (string))) {
                    return false;
                }
                string payload = val.get_string ();
                int n = (int) v.selected.get_n_items ();
                // GtkListView only creates widgets for visible rows, so take the model position
                // from the row under the pointer instead of counting child widgets.
                int hit_pos = -1;
                double row_top = 0.0;
                double row_h = 0.0;
                var hit_row = row_widget_at (list, x, y);
                if (hit_row != null) {
                    var li = hit_row.get_data<Gtk.ListItem> ("nogit-list-item");
                    Graphene.Rect rect;
                    bool has_bounds = hit_row.compute_bounds (list, out rect);
                    if (li != null && has_bounds) {
                        hit_pos = (int) li.get_position ();
                        row_top = rect.get_y ();
                        row_h = rect.get_height ();
                    }
                }
                int insert_idx = ToolbarLayout.insert_index_for_hit (hit_pos, row_top, row_h, y, n);

                if (payload.has_prefix ("avail:")) {
                    string avail_id = payload.substring (6);
                    uint avail_n = v.available.get_n_items ();
                    for (uint i = 0; i < avail_n; i++) {
                        var row = v.available.get_item (i) as ToolbarListRow;
                        if (row != null && row.id == avail_id) {
                            v.add_from_available (i, insert_idx);
                            return true;
                        }
                    }
                    return false;
                }

                if (payload.has_prefix ("sel:")) {
                    int from = int.parse (payload.substring (4));
                    int to = ToolbarLayout.move_target_for_drop (from, insert_idx, n);
                    if (from >= 0 && from < n && to != from) {
                        v.move_selected ((uint) from, (uint) to);
                        return true;
                    }
                }
                return false;
            });

            sel_list.add_controller (drop);
        }

        /** Returns the row widget (the one carrying `"nogit-list-item"`) under `(x, y)`, or null. */
        private static Gtk.Widget? row_widget_at (Gtk.ListView list, double x, double y) {
            Gtk.Widget? hit = list.pick (x, y, Gtk.PickFlags.DEFAULT);
            while (hit != null && hit != list) {
                if (hit.get_data<Gtk.ListItem> ("nogit-list-item") != null) {
                    return hit;
                }
                hit = hit.get_parent ();
            }
            return null;
        }
    }
}
