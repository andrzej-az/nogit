using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Unstaged and staged file lists of a WorkingTreeViewModel (Working Tree window, Standard
     * window Local Files mode). Static; closures hold widgets and view models weakly.
     */
    public class StatusLists : GLib.Object {

        private class SyncState : GLib.Object {
            public bool syncing = false;
        }

        /*
         * Both lists use multiple selection and share one WorkingTreeViewModel selection; selecting
         * in one list clears the other. Double-clicking toggles staged/unstaged, and right-clicking
         * opens the supplied context menu.
         */
        public static void bind (
            Gtk.ListBox? unstaged,
            Gtk.ListBox? staged,
            Gtk.SearchEntry? filter,
            WorkingTreeViewModel vm,
            ChangesPanelViewModel changes,
            GLib.MenuModel? context_menu = null
        ) {
            var vm_ref = new WeakObjectRef (vm);
            var c_ref = new WeakObjectRef (changes);
            var u_ref = new WeakObjectRef (unstaged);
            var s_ref = new WeakObjectRef (staged);
            var sync = new SyncState ();

            if (unstaged != null) {
                bind_status_list (unstaged, staged, vm.unstaged, vm_ref, sync, context_menu);
            }
            if (staged != null) {
                bind_status_list (staged, unstaged, vm.staged, vm_ref, sync, context_menu);
            }

            var u_mirror = unstaged != null ? unstaged.get_data<ChunkedListMirror> ("nogit-status-mirror") : null;
            var s_mirror = staged != null ? staged.get_data<ChunkedListMirror> ("nogit-status-mirror") : null;
            GLib.ListStore? u_ui = u_mirror != null ? u_mirror.ui_model : vm.unstaged;
            GLib.ListStore? s_ui = s_mirror != null ? s_mirror.ui_model : vm.staged;
            var u_ui_ref = new WeakObjectRef (u_ui);
            var s_ui_ref = new WeakObjectRef (s_ui);

            vm.selection_changed.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var c = c_ref.get_obj () as ChangesPanelViewModel;
                if (v == null) {
                    return;
                }
                if (!sync.syncing) {
                    sync.syncing = true;
                    var uui = u_ui_ref.get_obj () as GLib.ListStore;
                    var sui = s_ui_ref.get_obj () as GLib.ListStore;
                    if (uui != null) {
                        follow_selection (u_ref.get_obj () as Gtk.ListBox, uui, v.selection);
                    }
                    if (sui != null) {
                        follow_selection (s_ref.get_obj () as Gtk.ListBox, sui, v.selection);
                    }
                    sync.syncing = false;
                }
                if (c != null) {
                    c.show_working_file (v.selected);
                }
            });

            sync.syncing = true;
            if (u_ui != null) {
                follow_selection (unstaged, u_ui, vm.selection);
            }
            if (s_ui != null) {
                follow_selection (staged, s_ui, vm.selection);
            }
            sync.syncing = false;
            changes.show_working_file (vm.selected);

            if (filter != null) {
                filter.search_changed.connect ((e) => {
                    var v = vm_ref.get_obj () as WorkingTreeViewModel;
                    if (v != null) {
                        v.filter_text = e.get_text ();
                    }
                });
            }
        }

        private static void bind_status_list (
            Gtk.ListBox list,
            Gtk.ListBox? other_list,
            GLib.ListStore model,
            WeakObjectRef vm_ref,
            SyncState sync,
            GLib.MenuModel? context_menu
        ) {
            Widgets.disable_horizontal_scroll (list);
            list.set_selection_mode (Gtk.SelectionMode.MULTIPLE);
            list.set_activate_on_single_click (false);
            var list_ref = new WeakObjectRef (list);
            ChunkedListMirror? mirror = null;
            mirror = new ChunkedListMirror (
                model, list, typeof (WorkingFileRow),
                ChunkedListMirror.DEFAULT_CHUNK_ROWS, 0,
                (start, end) => {
                    var v = vm_ref.get_obj () as WorkingTreeViewModel;
                    var lb = list_ref.get_obj () as Gtk.ListBox;
                    if (v != null && lb != null && v.selection.size > 0) {
                        var ui_m = lb.get_data<ChunkedListMirror> ("nogit-status-mirror");
                        if (ui_m != null) {
                            select_matching_in_range (lb, ui_m.ui_model, start, end, v.selection);
                        }
                    }
                },
                (active) => {
                    sync.syncing = active;
                }
            );
            list.set_data<ChunkedListMirror> ("nogit-status-mirror", mirror);
            list.bind_model (mirror.ui_model, create_status_row);

            var m_ref = new WeakObjectRef (mirror.ui_model);
            var other_ref = (other_list != null) ? new WeakObjectRef (other_list) : null;

            list.selected_rows_changed.connect (() => {
                if (sync.syncing) {
                    return;
                }
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v != null && v.replacing_rows) {
                    return;   // rows being replaced by a refresh, not a user selection
                }
                var m = m_ref.get_obj () as GLib.ListStore;
                var lb = list_ref.get_obj () as Gtk.ListBox;
                if (v == null || m == null || lb == null) {
                    return;
                }
                var selected_widgets = lb.get_selected_rows ();
                if (selected_widgets.length () == 0) {
                    // Only clear VM if the other list also has no selection.
                    var other = other_ref != null ? other_ref.get_obj () as Gtk.ListBox : null;
                    if (other == null || other.get_selected_rows ().length () == 0) {
                        sync.syncing = true;
                        v.select_rows (new Gee.ArrayList<WorkingFileRow> (), null);
                        sync.syncing = false;
                    }
                    return;
                }
                sync.syncing = true;
                var other = other_ref != null ? other_ref.get_obj () as Gtk.ListBox : null;
                if (other != null) {
                    other.unselect_all ();
                }
                var items = new Gee.ArrayList<WorkingFileRow> ();
                foreach (unowned Gtk.ListBoxRow row in selected_widgets) {
                    int idx = row.get_index ();
                    if (idx >= 0 && (uint) idx < m.get_n_items ()) {
                        var item = m.get_item ((uint) idx) as WorkingFileRow;
                        if (item != null) {
                            items.add (item);
                        }
                    }
                }
                WorkingFileRow? focus = null;
                if (items.size > 0) {
                    if (v.selected != null && items.contains (v.selected)) {
                        focus = v.selected;
                    } else {
                        focus = items.get (0);
                    }
                }
                v.select_rows (items, focus);
                sync.syncing = false;
            });

            list.row_activated.connect ((row) => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var m = m_ref.get_obj () as GLib.ListStore;
                if (v == null || m == null || row == null) {
                    return;
                }
                int idx = row.get_index ();
                if (idx >= 0 && (uint) idx < m.get_n_items ()) {
                    var item = m.get_item ((uint) idx) as WorkingFileRow;
                    if (item != null) {
                        v.toggle_row.begin (item);
                    }
                }
            });

            if (context_menu != null) {
                ContextMenu.attach_to_listbox (list, context_menu);
            }
        }

        private static void follow_selection (
            Gtk.ListBox? list,
            GLib.ListStore model,
            Gee.Set<string> selection_keys
        ) {
            if (list == null) {
                return;
            }
            list.unselect_all ();
            select_matching_in_range (list, model, 0, model.get_n_items (), selection_keys);
        }

        private static void select_matching_in_range (
            Gtk.ListBox list,
            GLib.ListStore model,
            uint start,
            uint end,
            Gee.Set<string> selection_keys
        ) {
            if (selection_keys.size == 0) {
                return;
            }
            uint limit = uint.min (end, model.get_n_items ());
            for (uint i = start; i < limit; i++) {
                var item = model.get_item (i) as WorkingFileRow;
                if (item != null && selection_keys.contains (item.row_key)) {
                    var row = list.get_row_at_index ((int) i);
                    if (row != null) {
                        list.select_row (row);
                    }
                }
            }
        }

        private static Gtk.Widget create_status_row (GLib.Object obj) {
            var f = (WorkingFileRow) obj;
            return Widgets.make_file_row (new NoGit.Fixtures.FileEntry (f.name, f.state_text, f.relative_dir, f.path),
                                          74, 22, -1, true, false, false, f.position % 2 == 1);
        }

        /** Directories with changes; selecting one shows only its files (the root shows all). */
        public static void bind_directories (Gtk.ListBox? list, WorkingTreeViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.bind_model (vm.directories, create_directory_row);
            Widgets.select_row (list, 0);
            var vm_ref = new WeakObjectRef (vm);
            var l_ref = new WeakObjectRef (list);
            list.row_selected.connect ((row) => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v == null || row == null) {
                    return;
                }
                var item = v.directories.get_item ((uint) row.get_index ()) as DirectoryRow;
                if (item != null && item.path != v.directory) {
                    v.directory = item.path;
                }
            });
            // The rows are replaced when directories come or go: select the current one again.
            vm.directories.items_changed.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var l = l_ref.get_obj () as Gtk.ListBox;
                if (v == null || l == null) {
                    return;
                }
                int pos = 0;
                for (uint i = 0; i < v.directories.get_n_items (); i++) {
                    if (((DirectoryRow) v.directories.get_item (i)).path == v.directory) {
                        pos = (int) i;
                    }
                }
                Widgets.select_row (l, pos);
            });
        }

        private static Gtk.Widget create_directory_row (GLib.Object obj) {
            var d = (DirectoryRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var img = new Gtk.Image.from_icon_name ("sg-folder-symbolic");
            img.set_pixel_size (14);
            box.append (img);
            box.append (Widgets.make_label (d.label, null, 0.0f, true, Pango.EllipsizeMode.MIDDLE));
            row.set_child (box);
            return row;
        }
    }
}
