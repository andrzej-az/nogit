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
            Gtk.ListView? unstaged,
            Gtk.ListView? staged,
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

            var u_m_ref = new WeakObjectRef (vm.unstaged);
            var s_m_ref = new WeakObjectRef (vm.staged);

            vm.selection_changed.connect (() => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var c = c_ref.get_obj () as ChangesPanelViewModel;
                if (v == null) {
                    return;
                }
                if (!sync.syncing) {
                    sync.syncing = true;
                    var um = u_m_ref.get_obj () as GLib.ListModel;
                    var sm = s_m_ref.get_obj () as GLib.ListModel;
                    if (um != null) {
                        follow_selection (u_ref.get_obj () as Gtk.ListView, um, v.selection, v.selected);
                    }
                    if (sm != null) {
                        follow_selection (s_ref.get_obj () as Gtk.ListView, sm, v.selection, v.selected);
                    }
                    sync.syncing = false;
                }
                if (c != null) {
                    c.show_working_file (v.selected);
                }
            });

            sync.syncing = true;
            follow_selection (unstaged, vm.unstaged, vm.selection, vm.selected);
            follow_selection (staged, vm.staged, vm.selection, vm.selected);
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
            Gtk.ListView list,
            Gtk.ListView? other_list,
            GLib.ListModel model,
            WeakObjectRef vm_ref,
            SyncState sync,
            GLib.MenuModel? context_menu
        ) {
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);

            var sel = new Gtk.MultiSelection (model);
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new Widgets.FileRowSlot (74, 22, -1, true, false, false);
                Widgets.attach_file_row_slot (item, slot);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = Widgets.file_row_slot_of (item);
                var row = item.get_item () as WorkingFileRow;
                if (slot != null && row != null) {
                    slot.bind_values (
                        row.name,
                        row.state_text,
                        row.relative_dir,
                        row.is_submodule ? "sg-submodule-symbolic" : null,
                        row.position % 2 == 1,
                        row.is_out_of_sync
                    );
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var m_ref = new WeakObjectRef (model);
            var sel_ref = new WeakObjectRef (sel);
            var other_ref = (other_list != null) ? new WeakObjectRef (other_list) : null;

            sel.selection_changed.connect ((position, n_items) => {
                if (sync.syncing) {
                    return;
                }
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (v != null && v.replacing_rows) {
                    return;   // rows being replaced by a refresh, not a user selection
                }
                var m = m_ref.get_obj () as GLib.ListModel;
                var s = sel_ref.get_obj () as Gtk.MultiSelection;
                if (v == null || m == null || s == null) {
                    return;
                }
                var bs = s.get_selection ();
                if (bs.is_empty ()) {
                    var other = other_ref != null ? other_ref.get_obj () as Gtk.ListView : null;
                    var o_sel = other != null ? other.get_model () : null;
                    if (o_sel == null || o_sel.get_selection ().is_empty ()) {
                        sync.syncing = true;
                        v.select_rows (new Gee.ArrayList<WorkingFileRow> (), null);
                        sync.syncing = false;
                    }
                    return;
                }
                sync.syncing = true;
                var other = other_ref != null ? other_ref.get_obj () as Gtk.ListView : null;
                var o_sel = other != null ? other.get_model () : null;
                if (o_sel != null) {
                    o_sel.unselect_all ();
                }
                var items = new Gee.ArrayList<WorkingFileRow> ();
                var iter = Gtk.BitsetIter ();
                uint pos = 0;
                uint n = m.get_n_items ();
                if (iter.init_first (bs, out pos)) {
                    do {
                        if (pos < n) {
                            var item = m.get_item (pos) as WorkingFileRow;
                            if (item != null) {
                                items.add (item);
                            }
                        }
                    } while (iter.next (out pos));
                }
                WorkingFileRow? focus = null;
                if (items.size > 0) {
                    focus = (v.selected != null && items.contains (v.selected)) ? v.selected : items.get (0);
                }
                v.select_rows (items, focus);
                sync.syncing = false;
            });

            // Lists over 500 rows stream in after a replace: re-apply the view model's selection
            // to each range as it arrives, so the highlight matches what Stage / Unstage /
            // Discard will act on (WorkingTreeViewModel.selected_rows).
            model.items_changed.connect ((position, removed, added) => {
                if (added == 0) {
                    return;
                }
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var s = sel_ref.get_obj () as Gtk.MultiSelection;
                var store = m_ref.get_obj () as StatusRowStore;
                if (v == null || s == null || store == null || v.selection.size == 0) {
                    return;
                }
                var chosen = new Gtk.Bitset.empty ();
                foreach (uint idx in store.matching_positions (v.selection, position, position + added)) {
                    chosen.add (idx);
                }
                if (chosen.is_empty ()) {
                    return;
                }
                var mask = new Gtk.Bitset.empty ();
                mask.add_range (position, added);
                bool was_syncing = sync.syncing;
                sync.syncing = true;
                s.set_selection (chosen, mask);
                sync.syncing = was_syncing;
            });

            var list_ref = new WeakObjectRef (list);
            var dbl_click = new Gtk.GestureClick ();
            dbl_click.set_button (Gdk.BUTTON_PRIMARY);
            dbl_click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            var gesture_ref = new WeakObjectRef (dbl_click);
            dbl_click.pressed.connect ((n_press, x, y) => {
                if (n_press != 2) {
                    return;
                }
                var m = m_ref.get_obj () as GLib.ListModel;
                var lv = list_ref.get_obj () as Gtk.ListView;
                if (m == null || lv == null) {
                    return;
                }
                uint pos = ContextMenu.listview_position_at (lv, x, y);
                if (pos == Gtk.INVALID_LIST_POSITION || pos >= m.get_n_items ()) {
                    return;
                }
                var g = gesture_ref.get_obj () as Gtk.GestureClick;
                if (g != null) {
                    g.set_state (Gtk.EventSequenceState.CLAIMED);
                }
                var row = m.get_item (pos) as WorkingFileRow;
                if (row == null || row.is_submodule) {
                    return;
                }
                var win = lv.get_root () as Gtk.Window;
                if (win != null) {
                    ToolActions.open (win, "compare", new FileTarget.from_working_row (row));
                }
            });
            list.add_controller (dbl_click);

            list.activate.connect ((pos) => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                var m = m_ref.get_obj () as GLib.ListModel;
                if (v == null || m == null || pos >= m.get_n_items ()) {
                    return;
                }
                var item = m.get_item (pos) as WorkingFileRow;
                if (item != null) {
                    v.toggle_row.begin (item);
                }
            });

            if (context_menu != null) {
                ContextMenu.attach_to_listview (list, context_menu);
            }
        }

        private static void follow_selection (
            Gtk.ListView? list,
            GLib.ListModel model,
            Gee.Set<string> selection_keys,
            WorkingFileRow? single_focus
        ) {
            if (list == null) {
                return;
            }
            var sel = list.get_model ();
            if (sel == null) {
                return;
            }
            uint n = model.get_n_items ();
            if (selection_keys.size == 0 || n == 0) {
                sel.unselect_all ();
                return;
            }
            if (selection_keys.size == 1 && single_focus != null
                && single_focus.position < n && model.get_item (single_focus.position) == single_focus) {
                sel.select_item (single_focus.position, true);
                return;
            }
            var chosen = new Gtk.Bitset.empty ();
            var mask = new Gtk.Bitset.empty ();
            mask.add_range (0, n);
            var store = model as StatusRowStore;
            if (store != null) {
                foreach (uint idx in store.matching_positions (selection_keys)) {
                    chosen.add (idx);
                }
            } else {
                for (uint i = 0; i < n; i++) {
                    var item = model.get_item (i) as WorkingFileRow;
                    if (item != null && selection_keys.contains (item.row_key)) {
                        chosen.add (i);
                    }
                }
            }
            sel.set_selection (chosen, mask);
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
