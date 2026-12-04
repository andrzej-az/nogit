using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Unstaged and staged file lists of a WorkingTreeViewModel (Working Tree window, Standard
     * window Local Files mode). Static; closures hold widgets and view models weakly.
     */
    public class StatusLists : GLib.Object {

                /*
         * Both lists share one selection (the view model's `selected`); selecting a row in one
         * list clears the other. The selected file's diff goes to the changes panel.
         */
        public static void bind (Gtk.ListBox? unstaged, Gtk.ListBox? staged, Gtk.SearchEntry? filter,
                                 WorkingTreeViewModel vm, ChangesPanelViewModel changes) {
            var vm_ref = new WeakObjectRef (vm);
            var c_ref = new WeakObjectRef (changes);
            var u_ref = new WeakObjectRef (unstaged);
            var s_ref = new WeakObjectRef (staged);
            if (unstaged != null) {
                bind_status_list (unstaged, vm.unstaged, vm_ref);
            }
            if (staged != null) {
                bind_status_list (staged, vm.staged, vm_ref);
            }
            vm.notify["selected"].connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var c = c_ref.get_obj () as ChangesPanelViewModel;
                if (v == null) {
                    return;
                }
                follow_selection (u_ref.get_obj () as Gtk.ListBox, v.unstaged, v.selected);
                follow_selection (s_ref.get_obj () as Gtk.ListBox, v.staged, v.selected);
                if (c != null) {
                    c.show_working_file (v.selected);
                }
            });
            follow_selection (unstaged, vm.unstaged, vm.selected);
            follow_selection (staged, vm.staged, vm.selected);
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

        private static void bind_status_list (Gtk.ListBox list, GLib.ListStore model, WeakObjectRef vm_ref) {
            Widgets.disable_horizontal_scroll (list);
            list.bind_model (model, create_status_row);
            var m_ref = new WeakObjectRef (model);
            list.row_selected.connect ((row) => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var m = m_ref.get_obj () as GLib.ListStore;
                if (v == null || m == null || row == null) {
                    return;
                }
                var item = m.get_item ((uint) row.get_index ()) as WorkingFileRow;
                if (item != null && item != v.selected) {
                    v.selected = item;
                }
            });
        }

        /* Selects `selected` in `list` when it belongs to `model`, else clears the list's selection. */
        private static void follow_selection (Gtk.ListBox? list, GLib.ListStore model, WorkingFileRow? selected) {
            if (list == null) {
                return;
            }
            uint pos = 0;
            if (selected != null && model.find (selected, out pos)) {
                var current = list.get_selected_row ();
                if (current == null || current.get_index () != (int) pos) {
                    Widgets.select_row (list, (int) pos);
                }
            } else if (list.get_selected_row () != null) {
                list.unselect_all ();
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
