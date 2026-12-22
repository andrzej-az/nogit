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
         * in one list clears the other. Double-clicking opens Compare, and right-clicking opens the
         * file menu built by {@link FilesMenuModel} for the selection. The Changes panel shows the
         * selected file, and nothing while several files are selected.
         */
        public static void bind (
            Gtk.ListView? unstaged,
            Gtk.ListView? staged,
            Gtk.SearchEntry? filter,
            WorkingTreeViewModel vm,
            ChangesPanelViewModel changes,
            bool context_menu = true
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
                    c.show_working_file (shown_file (v));
                }
            });

            sync.syncing = true;
            follow_selection (unstaged, vm.unstaged, vm.selection, vm.selected);
            follow_selection (staged, vm.staged, vm.selection, vm.selected);
            sync.syncing = false;
            changes.show_working_file (shown_file (vm));

            if (filter != null) {
                filter.search_changed.connect ((e) => {
                    var v = vm_ref.get_obj () as WorkingTreeViewModel;
                    if (v != null) {
                        v.filter_text = e.get_text ();
                    }
                });
            }
        }

        /* The file the Changes panel shows: the selected one, none while several are selected. */
        private static WorkingFileRow? shown_file (WorkingTreeViewModel v) {
            return v.selection.size > 1 ? null : v.selected;
        }

        /**
         * Fills `m` with the file menu for the current selection of `vm` (see
         * {@link FilesMenuModel}), with the accelerators of its actions.
         */
        public static void populate_files_menu (GLib.Menu m, WorkingTreeViewModel vm) {
            fill_file_menu (m, FilesMenuModel.build (vm), DISABLED_ACTION);
        }

        /**
         * Fills `m` with `sections`; items that do not apply point at `disabled_action`, an
         * action that is never enabled. A `repo.` action that `local` (the list's `files`
         * group) also has runs there instead, on the list's own selection.
         */
        public static void fill_file_menu (GLib.Menu m, Gee.List<FileMenuSection> sections, string disabled_action,
                                           GLib.ActionGroup? local = null) {
            m.remove_all ();
            foreach (var section in sections) {
                var sec = new GLib.Menu ();
                if (section.label != null) {
                    // A greyed item, not a section heading: GTK clips the accelerator column of
                    // a popover whose sections have headings.
                    var heading = new GLib.MenuItem (section.label, disabled_action);
                    sec.append_item (heading);
                }
                foreach (var e in section.entries) {
                    if (e.children != null && e.children.size > 0) {
                        var sub = new GLib.Menu ();
                        foreach (var c in e.children) {
                            sub.append_item (menu_item_of (c, disabled_action, local));
                        }
                        sec.append_submenu (e.label, sub);
                    } else if (e.children != null) {
                        // A submenu that does not apply: a greyed item (a submenu cannot be greyed).
                        sec.append_item (new GLib.MenuItem (e.label, disabled_action));
                    } else {
                        sec.append_item (menu_item_of (e, disabled_action, local));
                    }
                }
                m.append_section (null, sec);
            }
        }

        /**
         * An action that is never enabled (installed by {@link WorkingTreeActions}): a menu
         * item without an action is drawn as if it were enabled, so items that do not apply to
         * the selection point at this one instead.
         */
        public const string DISABLED_ACTION = "repo.files_menu_disabled";

        private static GLib.MenuItem menu_item_of (FileMenuEntry e, string disabled_action, GLib.ActionGroup? local) {
            var item = new GLib.MenuItem (e.label, null);
            if (!e.enabled || e.action == null) {
                item.set_detailed_action (disabled_action);
            } else {
                string action = e.action;
                if (local != null && action.has_prefix ("repo.") && local.has_action (action.substring (5))) {
                    action = "files." + action.substring (5);
                }
                if (e.target != null) {
                    item.set_action_and_target_value (action, e.target);
                } else {
                    item.set_detailed_action (action);
                }
                string? accel = ShortcutRegistry.accel_for_action (e.action);
                if (accel != null && e.target == null) {
                    item.set_attribute_value ("accel", new GLib.Variant.string (accel));
                }
            }
            return item;
        }

        private static void attach_files_menu (Gtk.ListView list, WeakObjectRef vm_ref) {
            var menu = new GLib.Menu ();
            var list_ref = new WeakObjectRef (list);
            var menu_ref = new WeakObjectRef (menu);
            // The menu is rebuilt for each right-click; the list keeps it alive.
            list.set_data<GLib.Menu> ("nogit-files-menu", menu);
            ContextMenu.attach_with_hook (list, menu, (x, y) => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                var m = menu_ref.get_obj () as GLib.Menu;
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                if (lv == null || m == null) {
                    return;
                }
                m.remove_all ();
                uint pos = ContextMenu.listview_position_at (lv, x, y);
                if (v == null || pos == Gtk.INVALID_LIST_POSITION) {
                    return;
                }
                var sel = lv.get_model ();
                if (sel != null && !sel.is_selected (pos)) {
                    sel.select_item (pos, true);
                }
                populate_files_menu (m, v);
            });
        }

        private static void bind_status_list (
            Gtk.ListView list,
            Gtk.ListView? other_list,
            GLib.ListModel model,
            WeakObjectRef vm_ref,
            SyncState sync,
            bool context_menu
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
                if (win == null) {
                    return;
                }
                // A conflicted file is resolved, not compared: open it in the Conflict Solver.
                if (row.is_conflict) {
                    ToolActions.open (win, "conflict_solver", new FileTarget (row.path));
                } else {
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

            if (context_menu) {
                attach_files_menu (list, vm_ref);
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
