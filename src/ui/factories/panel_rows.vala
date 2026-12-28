using NoGit.Core;
using NoGit.Git;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds the shared side panels (repositories, branches) of repository windows to their view
     * models. Static, and closures hold widgets and view models weakly (see View).
     */
    public class PanelRows : GLib.Object {

        // ---- repositories panel ------------------------------------------------------------------

        private const string REPO_DND_PREFIX = "nogit-repo-tree:";
        /* A branch row dragged onto the Worktrees panel (copy, so the Repositories panel's moves ignore it). */
        private const string BRANCH_DND_PREFIX = "nogit-branch:";

        /** The branch name a drop carries, or null when it is not a dragged branch row. */
        public static string? branch_from_drop (GLib.Value? val) {
            if (val == null || !val.holds (typeof (string))) {
                return null;
            }
            string? s = val.get_string ();
            if (s == null || !s.has_prefix (BRANCH_DND_PREFIX) || s.length == BRANCH_DND_PREFIX.length) {
                return null;
            }
            return s.substring (BRANCH_DND_PREFIX.length);
        }

        public static void bind_repositories (Gtk.ListView? list, RepositoriesPanelViewModel vm,
                                              Gtk.Window window, string screen_id, bool show_branch = true,
                                              Gtk.SearchEntry? filter_entry = null,
                                              Gtk.Revealer? top_drop_revealer = null,
                                              Gtk.Widget? top_drop = null) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.add_css_class ("sg-repo-tree");
            list.set_single_click_activate (false);

            var tree = new Gtk.TreeListModel (vm.root_items, false, false, (item) => {
                var r = item as RepoTreeRow;
                if (r == null || r.is_placeholder) {
                    return null;
                }
                return r.children;
            });
            list.set_data<Gtk.TreeListModel> ("nogit-repo-tree-model", tree);

            var sel = new Gtk.SingleSelection (tree);
            sel.autoselect = false;
            sel.can_unselect = true;

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var tree_ref = new WeakObjectRef (tree);

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = new Gtk.TreeExpander ();
                var slot = new RepoTreeRowSlot (show_branch, vm_ref, win_ref);
                exp.set_child (slot.box);
                exp.set_data<Gtk.ListItem> ("nogit-list-item", item);
                exp.set_data<RepoTreeRowSlot> ("nogit-repo-slot", slot);
                attach_repo_row_drop_target (exp, slot, vm_ref);
                item.set_child (exp);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = item.get_child () as Gtk.TreeExpander;
                var slot = exp != null ? exp.get_data<RepoTreeRowSlot> ("nogit-repo-slot") : null;
                var trow = item.get_item () as Gtk.TreeListRow;
                if (exp == null || slot == null || trow == null) {
                    return;
                }
                var data = trow.get_item () as RepoTreeRow;
                if (data == null) {
                    return;
                }
                exp.set_list_row (trow);
                slot.bind_row (data, trow, exp, vm_ref);
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = item.get_child () as Gtk.TreeExpander;
                if (exp != null) {
                    var slot = exp.get_data<RepoTreeRowSlot> ("nogit-repo-slot");
                    if (slot != null) {
                        slot.unbind ();
                    }
                    exp.set_list_row (null);
                }
            });

            list.set_factory (factory);
            list.set_model (sel);

            sync_repo_tree_expansion (tree);
            select_current_repo_row (tree, sel);

            // Bring the window's repository into view once the list is on screen: on map, and
            // after a rebuild if its row was not in the tree yet. Only once per binding, so the
            // user's own scrolling is left alone afterwards.
            var list_ref = new WeakObjectRef (list);
            list.map.connect (() => {
                schedule_initial_repo_scroll (list_ref, tree_ref, sel);
            });
            if (list.get_mapped ()) {
                schedule_initial_repo_scroll (list_ref, tree_ref, sel);
            }

            vm.tree_rebuilt.connect (() => {
                var t = tree_ref.get_obj () as Gtk.TreeListModel;
                if (t != null) {
                    sync_repo_tree_expansion (t);
                    select_current_repo_row (t, sel);
                    schedule_initial_repo_scroll (list_ref, tree_ref, sel);
                }
            });
            // Rows replaced without a full rebuild (submodules arriving later) start collapsed in
            // GTK: re-apply the view model's expansion to them.
            vm.expansion_sync_needed.connect (() => {
                var t = tree_ref.get_obj () as Gtk.TreeListModel;
                if (t != null) {
                    sync_repo_tree_expansion (t);
                }
            });

            if (filter_entry != null) {
                var filter_ref = new WeakObjectRef (filter_entry);
                filter_entry.search_changed.connect (() => {
                    var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                    var fe = filter_ref.get_obj () as Gtk.SearchEntry;
                    if (v != null && fe != null) {
                        v.filter_text = fe.get_text ();
                    }
                });
            }

            vm.notify["filter-text"].connect (() => {
                var t = tree_ref.get_obj () as Gtk.TreeListModel;
                if (t == null) {
                    return;
                }
                var tr = new WeakObjectRef (t);
                GLib.Idle.add (() => {
                    var tm = tr.get_obj () as Gtk.TreeListModel;
                    if (tm != null) {
                        sync_repo_tree_expansion (tm);
                    }
                    return GLib.Source.REMOVE;
                });
            });

            // Ctrl held on the click or Return that activates a row opens a new window.
            bool ctrl_pending = false;
            var click = new Gtk.GestureClick ();
            click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            click.pressed.connect ((n, x, y) => {
                ctrl_pending = (click.get_current_event_state () & Gdk.ModifierType.CONTROL_MASK) != 0;
            });
            list.add_controller (click);
            var keys = new Gtk.EventControllerKey ();
            keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
            keys.key_pressed.connect ((kv, kc, state) => {
                if (kv == Gdk.Key.Return || kv == Gdk.Key.KP_Enter) {
                    ctrl_pending = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
                }
                return false;
            });
            list.add_controller (keys);

            list.activate.connect ((pos) => {
                var t = tree_ref.get_obj () as Gtk.TreeListModel;
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (t == null || v == null || pos >= t.get_n_items ()) {
                    return;
                }
                bool new_window = ctrl_pending;
                ctrl_pending = false;
                var trow = t.get_item (pos) as Gtk.TreeListRow;
                if (trow == null) {
                    return;
                }
                var r = trow.get_item () as RepoTreeRow;
                if (r == null || r.is_placeholder) {
                    return;
                }
                if (r.kind == RepoTreeRowKind.GROUP) {
                    trow.set_expanded (!trow.get_expanded ());
                } else {
                    v.activate_row (r, new_window ? RepoOpenMode.NEW_WINDOW : RepoOpenMode.SAME_WINDOW);
                }
            });

            install_repo_panel_actions (list, vm, window);
            attach_repo_panel_context_menu (list, tree, vm);
            attach_repo_panel_drop_targets (list, vm, top_drop_revealer, top_drop);
            connect_open_repository (vm, window, screen_id);
            connect_window_focus_refresh (vm, window);
        }

        public static void bind_repos_workspace (Gtk.ListView? list, RepositoriesPanelViewModel vm,
                                                 DockWorkspace? workspace) {
            if (list == null || workspace == null) {
                return;
            }
            if (workspace.state.expanded_repos.size > 0) {
                vm.apply_saved_expanded_keys (workspace.state.expanded_repos);
                var tree = list.get_data<Gtk.TreeListModel> ("nogit-repo-tree-model");
                if (tree != null) {
                    sync_repo_tree_expansion (tree);
                }
            }
            var vm_ref = new WeakObjectRef (vm);
            var ws_ref = new WeakObjectRef (workspace);
            vm.expansion_state_changed.connect (() => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var ws = ws_ref.get_obj () as DockWorkspace;
                if (v == null || ws == null) {
                    return;
                }
                ws.state.expanded_repos.clear ();
                foreach (string k in v.expanded_keys) {
                    ws.state.expanded_repos.add (k);
                }
                ws.schedule_save ();
            });
        }

        private static void sync_repo_tree_expansion (Gtk.TreeListModel tree) {
            if (tree.get_data<bool> ("nogit-syncing-exp")) {
                return;
            }
            tree.set_data<bool> ("nogit-syncing-exp", true);
            uint i = 0;
            while (i < tree.get_n_items ()) {
                var trow = tree.get_item (i) as Gtk.TreeListRow;
                if (trow != null) {
                    var row = trow.get_item () as RepoTreeRow;
                    if (row != null && !row.is_placeholder && row.expanded != trow.get_expanded ()) {
                        trow.set_expanded (row.expanded);
                    }
                }
                i++;
            }
            tree.set_data<bool> ("nogit-syncing-exp", false);
        }

        /* Selects the window's repository row; returns its position, or INVALID_LIST_POSITION. */
        private static uint select_current_repo_row (Gtk.TreeListModel tree, Gtk.SingleSelection sel) {
            for (uint i = 0; i < tree.get_n_items (); i++) {
                var trow = tree.get_item (i) as Gtk.TreeListRow;
                var row = trow != null ? (trow.get_item () as RepoTreeRow) : null;
                if (row != null && row.kind != RepoTreeRowKind.GROUP && row.shows_current) {
                    sel.set_selected (i);
                    return i;
                }
            }
            return Gtk.INVALID_LIST_POSITION;
        }

        /*
         * Scrolls the list to the current repository's row on idle (after saved expansion and the
         * first layout), once per list. Does nothing while the list is unmapped or the row absent.
         */
        private static void schedule_initial_repo_scroll (WeakObjectRef list_ref, WeakObjectRef tree_ref,
                                                          Gtk.SingleSelection sel) {
            var l = list_ref.get_obj () as Gtk.ListView;
            if (l == null || l.get_data<bool> ("nogit-repo-initial-scrolled")) {
                return;
            }
            GLib.Idle.add (() => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                var t = tree_ref.get_obj () as Gtk.TreeListModel;
                if (lv == null || t == null || !lv.get_mapped ()
                    || lv.get_data<bool> ("nogit-repo-initial-scrolled")) {
                    return GLib.Source.REMOVE;
                }
                sync_repo_tree_expansion (t);
                uint pos = select_current_repo_row (t, sel);
                if (pos == Gtk.INVALID_LIST_POSITION) {
                    return GLib.Source.REMOVE;
                }
                lv.set_data<bool> ("nogit-repo-initial-scrolled", true);
                lv.scroll_to (pos, Gtk.ListScrollFlags.NONE, null);
                return GLib.Source.REMOVE;
            });
        }

        private static void connect_window_focus_refresh (RepositoriesPanelViewModel vm, Gtk.Window window) {
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            int64 last_refresh_us = 0;
            ulong focus_id = window.notify["is-active"].connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (w == null || v == null || !w.is_active) {
                    return;
                }
                int64 now = GLib.get_monotonic_time ();
                if (now - last_refresh_us < 1000000) {
                    return;
                }
                last_refresh_us = now;
                v.refresh_summaries ();
            });
            WindowAttachments.of (window).track_handler (window, focus_id);
        }

        private static void install_repo_panel_actions (Gtk.ListView list, RepositoriesPanelViewModel vm,
                                                        Gtk.Window window) {
            var group = new GLib.SimpleActionGroup ();
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);

            var open_row = new GLib.SimpleAction ("open_row", GLib.VariantType.STRING);
            open_row.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null && p != null) {
                    v.activate_row (v.find_row (p.get_string ()), RepoOpenMode.SAME_WINDOW);
                }
            });
            group.add_action (open_row);

            var open_row_new = new GLib.SimpleAction ("open_row_new_window", GLib.VariantType.STRING);
            open_row_new.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null && p != null) {
                    v.activate_row (v.find_row (p.get_string ()), RepoOpenMode.NEW_WINDOW);
                }
            });
            group.add_action (open_row_new);

            var new_group = new GLib.SimpleAction ("new_group", GLib.VariantType.STRING);
            new_group.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null) {
                    return;
                }
                string? parent_id = (p != null && p.get_string () != "") ? p.get_string () : null;
                prompt_new_group.begin (w, vm_ref, parent_id);
            });
            group.add_action (new_group);

            var rename_group = new GLib.SimpleAction ("rename_group", GLib.VariantType.STRING);
            rename_group.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null) {
                    return;
                }
                prompt_rename_group.begin (w, vm_ref, p.get_string ());
            });
            group.add_action (rename_group);

            var delete_group = new GLib.SimpleAction ("delete_group", GLib.VariantType.STRING);
            delete_group.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null) {
                    return;
                }
                string gid = p.get_string ();
                Confirm.ask.begin (
                    w,
                    _("Delete Group?"),
                    _("Repositories inside this group will move to its parent group or top level."),
                    _("Delete Group"),
                    _("Cancel"),
                    (co, cr) => {
                        if (Confirm.ask.end (cr)) {
                            var cur = vm_ref.get_obj () as RepositoriesPanelViewModel;
                            if (cur != null) {
                                cur.remove_group (gid);
                            }
                        }
                    }
                );
            });
            group.add_action (delete_group);

            var remove_repo = new GLib.SimpleAction ("remove_repo", GLib.VariantType.STRING);
            remove_repo.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null && p != null) {
                    v.remove_repository (p.get_string ());
                }
            });
            group.add_action (remove_repo);

            var move_to = new GLib.SimpleAction ("move_to", new GLib.VariantType ("(ss)"));
            move_to.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v == null || p == null) {
                    return;
                }
                string node_key = p.get_child_value (0).get_string ();
                string target_gid = p.get_child_value (1).get_string ();
                v.move_row (v.find_row (node_key), target_gid != "" ? target_gid : null);
            });
            group.add_action (move_to);

            var refresh_act = new GLib.SimpleAction ("refresh_summaries", null);
            refresh_act.activate.connect (() => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null) {
                    v.refresh_summaries ();
                }
            });
            group.add_action (refresh_act);

            var init_sub = new GLib.SimpleAction ("restore_submodule", GLib.VariantType.STRING);
            init_sub.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null || v.session.operations == null) {
                    return;
                }
                var row = v.find_row (p.get_string ());
                if (row != null && row.submodule_path != null) {
                    var req = new SubmoduleUpdateRequest () {
                        paths = { row.submodule_path },
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    SubmoduleActions.update_with_guard.begin (w, v.services, v.session, req);
                }
            });
            group.add_action (init_sub);

            var rem_upd_sub = new GLib.SimpleAction ("update_submodule_remote", GLib.VariantType.STRING);
            rem_upd_sub.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null) {
                    return;
                }
                var row = v.find_row (p.get_string ());
                if (row != null && row.submodule_path != null) {
                    var req = new SubmoduleUpdateRequest () {
                        paths = { row.submodule_path },
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.REMOTE_CHECKOUT
                    };
                    SubmoduleActions.update_with_guard.begin (w, v.services, v.session, req);
                }
            });
            group.add_action (rem_upd_sub);

            var deinit_sub = new GLib.SimpleAction ("deinit_submodule", GLib.VariantType.STRING);
            deinit_sub.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null) {
                    return;
                }
                var row = v.find_row (p.get_string ());
                if (row != null && row.submodule_path != null) {
                    SubmoduleActions.deinit_with_guard.begin (w, v.services, v.session, row.submodule_path);
                }
            });
            group.add_action (deinit_sub);

            var remove_sub = new GLib.SimpleAction ("remove_submodule", GLib.VariantType.STRING);
            remove_sub.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null) {
                    return;
                }
                var row = v.find_row (p.get_string ());
                if (row != null && row.submodule_path != null) {
                    SubmoduleActions.remove_two_step.begin (w, v.services, v.session, row.submodule_path);
                }
            });
            group.add_action (remove_sub);

            var init_all = new GLib.SimpleAction ("init_all_submodules", null);
            init_all.activate.connect (() => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v != null && v.session.operations != null) {
                    var req = new SubmoduleUpdateRequest () {
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    SubmoduleActions.update_with_guard.begin (w, v.services, v.session, req);
                }
            });
            group.add_action (init_all);

            var absorb_sub = new GLib.SimpleAction ("absorb_submodule", GLib.VariantType.STRING);
            absorb_sub.activate.connect ((p) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                var w = win_ref.get_window ();
                if (v == null || p == null || v.session.operations == null) {
                    return;
                }
                var row = v.find_row (p.get_string ());
                if (row == null || row.submodule_path == null) {
                    return;
                }
                string sm_path = row.submodule_path;
                Confirm.ask.begin (
                    w,
                    _("Absorb Embedded .git Directory?"),
                    _("Run `git submodule absorbgitdirs -- %s` to move its embedded .git folder into the parent repository's .git/modules/?").printf (sm_path),
                    _("Absorb .git"),
                    _("Cancel"),
                    (co, cr) => {
                        if (Confirm.ask.end (cr)) {
                            var cur = vm_ref.get_obj () as RepositoriesPanelViewModel;
                            if (cur != null && cur.session.operations != null) {
                                cur.session.operations.submodule_absorbgitdirs.begin (sm_path);
                            }
                        }
                    }
                );
            });
            group.add_action (absorb_sub);

            var open_folder = new GLib.SimpleAction ("open_folder", GLib.VariantType.STRING);
            open_folder.activate.connect ((p) => {
                var w = win_ref.get_window ();
                if (w != null && p != null && p.get_string () != "") {
                    var launcher = new Gtk.FileLauncher (GLib.File.new_for_path (p.get_string ()));
                    launcher.open_containing_folder.begin (w, null, (o, r) => {
                        try {
                            launcher.open_containing_folder.end (r);
                        } catch (GLib.Error e) {
                        }
                    });
                }
            });
            group.add_action (open_folder);

            var copy_text = new GLib.SimpleAction ("copy_text", GLib.VariantType.STRING);
            copy_text.activate.connect ((p) => {
                if (p != null) {
                    var disp = Gdk.Display.get_default ();
                    if (disp != null) {
                        disp.get_clipboard ().set_text (p.get_string ());
                    }
                }
            });
            group.add_action (copy_text);

            list.insert_action_group ("repopanel", group);
        }

        private static async void prompt_new_group (Gtk.Window? window, WeakObjectRef vm_ref, string? parent_id) {
            var ivm = new InputDialogViewModel (
                _("New Repository Group"),
                _("Group name:"),
                "",
                _("Create")
            );
            bool ok = yield InputDialogView.ask (window, ivm);
            var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (ok && v != null && ivm.value.strip () != "") {
                v.create_group (ivm.value.strip (), parent_id);
            }
        }

        private static async void prompt_rename_group (Gtk.Window? window, WeakObjectRef vm_ref, string group_id) {
            var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (v == null) {
                return;
            }
            var grp = v.services.registry.find_group (group_id);
            string initial = grp != null ? grp.name : "";
            var ivm = new InputDialogViewModel (
                _("Rename Group"),
                _("Group name:"),
                initial,
                _("Rename")
            );
            bool ok = yield InputDialogView.ask (window, ivm);
            var cur = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (ok && cur != null && ivm.value.strip () != "") {
                cur.rename_group (group_id, ivm.value.strip ());
            }
        }

        private static void attach_repo_panel_context_menu (Gtk.ListView list, Gtk.TreeListModel tree,
                                                            RepositoriesPanelViewModel vm) {
            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-repos-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            var tree_ref = new WeakObjectRef (tree);
            var vm_ref = new WeakObjectRef (vm);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var m = tree_ref.get_obj () as Gtk.TreeListModel;
                var pop = menu_ref.get_obj () as GLib.Menu;
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (m == null || pop == null || v == null) {
                    return;
                }
                pop.remove_all ();
                if (pos >= m.get_n_items ()) {
                    return;
                }
                var trow = m.get_item (pos) as Gtk.TreeListRow;
                var row = trow != null ? (trow.get_item () as RepoTreeRow) : null;
                if (row == null || row.is_placeholder) {
                    return;
                }
                populate_repo_context_menu (pop, v, row);
            });
        }

        public static void populate_repo_context_menu (GLib.Menu pop, RepositoriesPanelViewModel v, RepoTreeRow row) {
            pop.remove_all ();
            var sec1 = new GLib.Menu ();
            var sec2 = new GLib.Menu ();
            switch (row.kind) {
                case RepoTreeRowKind.GROUP:
                    if (row.group_id != null) {
                        sec1.append_item (make_menu_item (_("New Subgroup…"), "repopanel.new_group", row.group_id));
                        sec1.append_item (make_menu_item (_("Rename Group…"), "repopanel.rename_group", row.group_id));
                        append_move_to_submenu (sec1, v, row);
                        sec2.append_item (make_menu_item (_("Delete Group…"), "repopanel.delete_group", row.group_id));
                    }
                    break;
                case RepoTreeRowKind.WORKTREE:
                    if (row.is_own_worktree && row.worktree != null) {
                        // The window's own repository: the Worktrees panel's menu and actions.
                        WorktreesPanel.populate_menu (pop, row.worktree);
                        return;
                    }
                    if (!row.missing && !row.is_current) {
                        sec1.append_item (make_menu_item (_("Open"), "repopanel.open_row", row.node_key));
                        sec1.append_item (make_menu_item (_("Open in New Window"), "repopanel.open_row_new_window", row.node_key));
                    }
                    if (row.path != "" && !row.missing) {
                        sec2.append_item (make_menu_item (_("Open Containing Folder"), "repopanel.open_folder", row.path));
                    }
                    break;
                case RepoTreeRowKind.NEW_WORKTREE:
                    sec1.append_item (new GLib.MenuItem (_("New Worktree…"), "repo.new_worktree"));
                    break;
                case RepoTreeRowKind.REPOSITORY:
                    bool here = v.shows_here (row);
                    if (!here && !row.missing) {
                        sec1.append_item (make_menu_item (_("Open"), "repopanel.open_row", row.node_key));
                    }
                    if (!row.missing && !here) {
                        sec1.append_item (make_menu_item (_("Open in New Window"), "repopanel.open_row_new_window", row.node_key));
                    }
                    if (row.is_current) {
                        sec1.append_item (new GLib.MenuItem (_("New Worktree…"), "repo.new_worktree"));
                    }
                    if (here) {
                        sec1.append_item (new GLib.MenuItem (_("Add Submodule…"), "repo.submodule_add"));
                        if (v.session.submodules != null && v.session.submodules.size > 0) {
                            sec1.append_item (new GLib.MenuItem (_("Initialise / Update Submodules"), "repopanel.init_all_submodules"));
                            sec1.append_item (new GLib.MenuItem (_("Update Submodules to Remote Branch"), "repo.submodule_update_remote"));
                            sec1.append_item (new GLib.MenuItem (_("Sync Submodule URLs"), "repo.submodule_sync"));
                            sec1.append_item (new GLib.MenuItem (_("Manage Submodules…"), "repo.manage_submodules"));
                        }
                    }
                    var ref_item = new GLib.MenuItem (_("Refresh Summaries"), "repopanel.refresh_summaries");
                    sec1.append_item (ref_item);
                    sec1.append_item (make_menu_item (_("New Group…"), "repopanel.new_group", ""));
                    append_move_to_submenu (sec1, v, row);
                    if (row.path != "") {
                        sec2.append_item (make_menu_item (_("Open Containing Folder"), "repopanel.open_folder", row.path));
                    }
                    if (!row.is_current) {
                        sec2.append_item (make_menu_item (_("Remove from List"), "repopanel.remove_repo", row.path));
                    }
                    break;
                case RepoTreeRowKind.SUBMODULE:
                    if (!row.uninitialised && !row.missing) {
                        sec1.append_item (make_menu_item (_("Open Submodule"), "repopanel.open_row", row.node_key));
                        sec1.append_item (make_menu_item (_("Open Submodule in New Window"), "repopanel.open_row_new_window", row.node_key));
                    }
                    if (row.submodule_path != null) {
                        if (row.uninitialised || row.missing || row.out_of_sync) {
                            string lbl = (row.uninitialised || row.missing) ? _("Initialise / Restore") : _("Update to Recorded Commit");
                            sec1.append_item (make_menu_item (lbl, "repopanel.restore_submodule", row.node_key));
                        }
                        if (!row.uninitialised && !row.missing) {
                            sec1.append_item (make_menu_item (_("Update to Remote Branch"), "repopanel.update_submodule_remote", row.node_key));
                            sec1.append_item (make_menu_item (_("Deinitialise…"), "repopanel.deinit_submodule", row.node_key));
                        }
                        sec1.append_item (make_menu_item (_("Remove Submodule…"), "repopanel.remove_submodule", row.node_key));
                    }
                    if (row.has_embedded_git_dir) {
                        sec1.append_item (make_menu_item (_("Absorb Embedded .git…"), "repopanel.absorb_submodule", row.node_key));
                    }
                    if (row.path != "") {
                        sec2.append_item (make_menu_item (_("Open Containing Folder"), "repopanel.open_folder", row.path));
                    }
                    if (row.submodule_path != null) {
                        sec2.append_item (make_menu_item (_("Copy Path"), "repopanel.copy_text", row.submodule_path));
                    }
                    break;
            }
            if (sec1.get_n_items () > 0) {
                pop.append_section (null, sec1);
            }
            if (sec2.get_n_items () > 0) {
                pop.append_section (null, sec2);
            }
        }

        private static string menu_label_escape (string label) {
            return label.replace ("_", "__");
        }

        private static GLib.MenuItem make_move_to_menu_item (string label, string node_key, string target_group_id) {
            var item = new GLib.MenuItem (menu_label_escape (label), null);
            item.set_action_and_target_value (
                "repopanel.move_to",
                new GLib.Variant.tuple ({
                    new GLib.Variant.string (node_key),
                    new GLib.Variant.string (target_group_id)
                })
            );
            return item;
        }

        private static void append_move_to_submenu (GLib.Menu sec, RepositoriesPanelViewModel vm, RepoTreeRow row) {
            var move_sub = new GLib.Menu ();
            if (vm.parent_group_id_of (row) != null) {
                move_sub.append_item (make_move_to_menu_item (_("Top Level"), row.node_key, ""));
            }
            foreach (var target in vm.move_targets_for (row)) {
                move_sub.append_item (make_move_to_menu_item (target.label, row.node_key, target.id));
            }
            if (move_sub.get_n_items () > 0) {
                sec.append_submenu (_("Move to"), move_sub);
            }
        }

        private static bool matches_repo_drag_payload (GLib.Value val, RepositoriesPanelViewModel vm, out string node_key) {
            node_key = "";
            if (!val.holds (typeof (string))) {
                return false;
            }
            string? raw = val.get_string ();
            if (raw == null || !raw.has_prefix (REPO_DND_PREFIX)) {
                return false;
            }
            string key = raw.substring (REPO_DND_PREFIX.length);
            if (vm.active_drag_node_key == null || key == "" || key != vm.active_drag_node_key) {
                return false;
            }
            node_key = key;
            return true;
        }

        private static void schedule_deferred_repo_move (WeakObjectRef vm_ref, string node_key, string? target_group_id) {
            GLib.Idle.add (() => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null) {
                    v.move_row (v.find_row (node_key), target_group_id);
                }
                return GLib.Source.REMOVE;
            });
        }

        private static void attach_repo_row_drop_target (Gtk.TreeExpander exp, RepoTreeRowSlot slot, WeakObjectRef vm_ref) {
            var drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            var exp_ref = new WeakObjectRef (exp);
            var slot_ref = new WeakObjectRef (slot);

            drop.enter.connect ((t, x, y) => {
                return eval_repo_row_hover (exp_ref, slot_ref, vm_ref);
            });
            drop.motion.connect ((t, x, y) => {
                return eval_repo_row_hover (exp_ref, slot_ref, vm_ref);
            });
            drop.leave.connect ((t) => {
                var e = exp_ref.get_obj () as Gtk.TreeExpander;
                if (e != null) {
                    e.remove_css_class ("sg-repo-drop-target");
                }
            });
            drop.drop.connect ((t, val, x, y) => {
                var e = exp_ref.get_obj () as Gtk.TreeExpander;
                var s = slot_ref.get_obj () as RepoTreeRowSlot;
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (e != null) {
                    e.remove_css_class ("sg-repo-drop-target");
                }
                if (s == null || v == null) {
                    return false;
                }
                string key;
                if (!matches_repo_drag_payload (val, v, out key)) {
                    return false;
                }
                var dragged = v.find_row (key);
                var target_row = s.current_bound_row ();
                bool valid = false;
                string? target_gid = v.resolve_drop_group_id (target_row, out valid);
                if (dragged == null || !valid || !v.can_move_row (dragged, target_gid)) {
                    return false;
                }
                v.active_drag_node_key = null;
                schedule_deferred_repo_move (vm_ref, key, target_gid);
                return true;
            });
            exp.add_controller (drop);
        }

        private static Gdk.DragAction eval_repo_row_hover (WeakObjectRef exp_ref, WeakObjectRef slot_ref, WeakObjectRef vm_ref) {
            var e = exp_ref.get_obj () as Gtk.TreeExpander;
            var s = slot_ref.get_obj () as RepoTreeRowSlot;
            var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (e == null || s == null || v == null) {
                return (Gdk.DragAction) 0;
            }
            var dragged = v.active_drag_row ();
            var target_row = s.current_bound_row ();
            bool valid = false;
            string? target_gid = v.resolve_drop_group_id (target_row, out valid);
            if (dragged != null && valid && v.can_move_row (dragged, target_gid)) {
                e.add_css_class ("sg-repo-drop-target");
                return Gdk.DragAction.MOVE;
            }
            e.remove_css_class ("sg-repo-drop-target");
            return (Gdk.DragAction) 0;
        }

        private static void attach_repo_panel_drop_targets (Gtk.ListView list, RepositoriesPanelViewModel vm,
                                                            Gtk.Revealer? top_drop_revealer, Gtk.Widget? top_drop) {
            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);

            var list_drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            list_drop.enter.connect ((t, x, y) => {
                return eval_repo_empty_hover (list_ref, vm_ref, x, y);
            });
            list_drop.motion.connect ((t, x, y) => {
                return eval_repo_empty_hover (list_ref, vm_ref, x, y);
            });
            list_drop.leave.connect ((t) => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                if (lv != null) {
                    lv.remove_css_class ("sg-repo-empty-drop-target");
                }
            });
            list_drop.drop.connect ((t, val, x, y) => {
                var lv = list_ref.get_obj () as Gtk.ListView;
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (lv != null) {
                    lv.remove_css_class ("sg-repo-empty-drop-target");
                }
                if (lv == null || v == null) {
                    return false;
                }
                if (ContextMenu.listview_position_at (lv, x, y) != Gtk.INVALID_LIST_POSITION) {
                    return false;
                }
                string key;
                if (!matches_repo_drag_payload (val, v, out key)) {
                    return false;
                }
                var dragged = v.find_row (key);
                if (dragged == null || !v.can_move_row (dragged, null)) {
                    return false;
                }
                v.active_drag_node_key = null;
                schedule_deferred_repo_move (vm_ref, key, null);
                return true;
            });
            list.add_controller (list_drop);

            if (top_drop_revealer != null) {
                var rev_ref = new WeakObjectRef (top_drop_revealer);
                vm.notify["active-drag-node-key"].connect (() => {
                    var rev = rev_ref.get_obj () as Gtk.Revealer;
                    var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                    if (rev == null || v == null) {
                        return;
                    }
                    bool show = v.parent_group_id_of (v.active_drag_row ()) != null;
                    rev.set_reveal_child (show);
                    rev.set_can_target (show);
                });
            }

            if (top_drop != null) {
                var top_ref = new WeakObjectRef (top_drop);
                var top_target = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
                top_target.enter.connect ((t, x, y) => {
                    return eval_repo_top_hover (top_ref, vm_ref);
                });
                top_target.motion.connect ((t, x, y) => {
                    return eval_repo_top_hover (top_ref, vm_ref);
                });
                top_target.leave.connect ((t) => {
                    var w = top_ref.get_obj () as Gtk.Widget;
                    if (w != null) {
                        w.remove_css_class ("sg-repo-drop-target");
                    }
                });
                top_target.drop.connect ((t, val, x, y) => {
                    var w = top_ref.get_obj () as Gtk.Widget;
                    var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                    if (w != null) {
                        w.remove_css_class ("sg-repo-drop-target");
                    }
                    if (v == null) {
                        return false;
                    }
                    string key;
                    if (!matches_repo_drag_payload (val, v, out key)) {
                        return false;
                    }
                    var dragged = v.find_row (key);
                    if (dragged == null || !v.can_move_row (dragged, null)) {
                        return false;
                    }
                    v.active_drag_node_key = null;
                    schedule_deferred_repo_move (vm_ref, key, null);
                    return true;
                });
                top_drop.add_controller (top_target);
            }
        }

        private static Gdk.DragAction eval_repo_empty_hover (WeakObjectRef list_ref, WeakObjectRef vm_ref, double x, double y) {
            var lv = list_ref.get_obj () as Gtk.ListView;
            var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (lv == null || v == null) {
                return (Gdk.DragAction) 0;
            }
            var dragged = v.active_drag_row ();
            if (dragged != null &&
                ContextMenu.listview_position_at (lv, x, y) == Gtk.INVALID_LIST_POSITION &&
                v.can_move_row (dragged, null)) {
                lv.add_css_class ("sg-repo-empty-drop-target");
                return Gdk.DragAction.MOVE;
            }
            lv.remove_css_class ("sg-repo-empty-drop-target");
            return (Gdk.DragAction) 0;
        }

        private static Gdk.DragAction eval_repo_top_hover (WeakObjectRef top_ref, WeakObjectRef vm_ref) {
            var w = top_ref.get_obj () as Gtk.Widget;
            var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
            if (w == null || v == null) {
                return (Gdk.DragAction) 0;
            }
            var dragged = v.active_drag_row ();
            if (dragged != null && v.can_move_row (dragged, null)) {
                w.add_css_class ("sg-repo-drop-target");
                return Gdk.DragAction.MOVE;
            }
            w.remove_css_class ("sg-repo-drop-target");
            return (Gdk.DragAction) 0;
        }

        private class RepoTreeRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.Image icon { get; private set; }
            /* A worktree row's color dot, in place of the icon. */
            public Gtk.Box wt_dot { get; private set; }
            public Gtk.Box badge_box { get; private set; }
            public Gtk.Label name_lbl { get; private set; }
            public Gtk.Label dirty_lbl { get; private set; }
            public Gtk.Label sub_lbl { get; private set; }
            public Gtk.Label sync_lbl { get; private set; }
            public Gtk.Button action_btn { get; private set; }

            private bool show_branch;
            private string wt_dot_class = "";
            private WeakObjectRef vm_ref;
            private WeakWindowRef win_ref;

            private ulong row_notify_id = 0;
            private ulong children_changed_id = 0;
            private ulong exp_notify_id = 0;
            private ulong action_click_id = 0;
            private unowned RepoTreeRow? bound_row = null;
            private unowned Gtk.TreeListRow? bound_trow = null;
            private WeakObjectRef? row_weak = null;
            private WeakObjectRef? trow_weak = null;
            private WeakObjectRef? exp_weak = null;

            public RepoTreeRowSlot (bool show_branch, WeakObjectRef vm_ref, WeakWindowRef win_ref) {
                this.show_branch = show_branch;
                this.vm_ref = vm_ref;
                this.win_ref = win_ref;

                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                icon = new Gtk.Image ();
                icon.set_pixel_size (14);
                box.append (icon);

                wt_dot = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                wt_dot.add_css_class ("sg-wt-dot");
                wt_dot.valign = Gtk.Align.CENTER;
                wt_dot.halign = Gtk.Align.CENTER;
                wt_dot.set_visible (false);
                box.append (wt_dot);

                name_lbl = Widgets.make_label ("", null, 0.0f, false, Pango.EllipsizeMode.END);
                box.append (name_lbl);

                // Uncommitted changes: a dot as well as the bold name, so the cue doesn't rely on weight.
                dirty_lbl = new Gtk.Label ("●");
                dirty_lbl.add_css_class ("sg-repo-dirty-dot");
                dirty_lbl.set_tooltip_text (_("Uncommitted changes"));
                dirty_lbl.set_visible (false);
                box.append (dirty_lbl);

                sub_lbl = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.END);
                box.append (sub_lbl);

                badge_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                badge_box.valign = Gtk.Align.CENTER;
                badge_box.set_visible (false);
                box.append (badge_box);

                sync_lbl = new Gtk.Label ("↕");
                sync_lbl.add_css_class ("sg-sync-arrow");
                sync_lbl.set_visible (false);
                box.append (sync_lbl);

                action_btn = new Gtk.Button ();
                action_btn.add_css_class ("sg-compact-btn");
                action_btn.set_tooltip_text (_("Submodule action"));
                action_btn.set_visible (false);
                box.append (action_btn);

                var drag = new Gtk.DragSource ();
                drag.set_actions (Gdk.DragAction.MOVE);
                var self_ref = new WeakObjectRef (this);
                drag.prepare.connect ((src, x, y) => {
                    var s = self_ref.get_obj () as RepoTreeRowSlot;
                    var r = s != null ? s.current_bound_row () : null;
                    if (r == null || r.is_placeholder || !RepositoriesPanelViewModel.is_movable_kind (r.kind)) {
                        return null;
                    }
                    var val = GLib.Value (typeof (string));
                    val.set_string (REPO_DND_PREFIX + r.node_key);
                    return new Gdk.ContentProvider.for_value (val);
                });
                drag.drag_begin.connect ((src, d) => {
                    var s = self_ref.get_obj () as RepoTreeRowSlot;
                    var r = s != null ? s.current_bound_row () : null;
                    var v = s != null ? (s.vm_ref.get_obj () as RepositoriesPanelViewModel) : null;
                    if (s != null && r != null && v != null) {
                        v.active_drag_node_key = r.node_key;
                        src.set_icon (new Gtk.WidgetPaintable (s.box), 16, 12);
                    }
                });
                drag.drag_end.connect ((src, d, del) => {
                    var s = self_ref.get_obj () as RepoTreeRowSlot;
                    var v = s != null ? (s.vm_ref.get_obj () as RepositoriesPanelViewModel) : null;
                    if (v != null) {
                        v.active_drag_node_key = null;
                    }
                });
                drag.drag_cancel.connect ((src, d, reason) => {
                    var s = self_ref.get_obj () as RepoTreeRowSlot;
                    var v = s != null ? (s.vm_ref.get_obj () as RepositoriesPanelViewModel) : null;
                    if (v != null) {
                        v.active_drag_node_key = null;
                    }
                    return false;
                });
                box.add_controller (drag);
            }

            public RepoTreeRow? current_bound_row () {
                return row_weak != null ? (row_weak.get_obj () as RepoTreeRow) : null;
            }

            public void bind_row (RepoTreeRow row, Gtk.TreeListRow trow, Gtk.TreeExpander exp, WeakObjectRef vm_ref) {
                unbind ();
                bound_row = row;
                bound_trow = trow;
                row_weak = new WeakObjectRef (row);
                trow_weak = new WeakObjectRef (trow);
                exp_weak = new WeakObjectRef (exp);

                if (row.is_placeholder) {
                    exp.set_hide_expander (true);
                    exp.set_indent_for_icon (true);
                    icon.set_visible (false);
                    wt_dot.set_visible (false);
                    badge_box.set_visible (false);
                    name_lbl.remove_css_class ("sg-repo-wt-missing");
                    name_lbl.remove_css_class ("sg-repo-new-wt");
                    name_lbl.remove_css_class ("sg-repo-dirty");
                    name_lbl.add_css_class ("sg-repo-sublabel");
                    set_current_flag (false);
                    name_lbl.set_label (row.name);
                    sub_lbl.set_visible (false);
                    sync_lbl.set_visible (false);
                    action_btn.set_visible (false);
                    box.set_tooltip_text (null);
                    return;
                }

                name_lbl.remove_css_class ("sg-repo-sublabel");
                // Every row reserves the expander's space, so a repository without submodules keeps the
                // icon column of one with them. The `.sg-repo-tree` CSS gives GTK's indent and the
                // expander the same size (themes differ), which keeps this true at every depth.
                exp.set_indent_for_icon (true);
                exp.set_hide_expander (row.children.get_n_items () == 0);

                update_visuals (row, vm_ref);

                row_notify_id = row.notify.connect ((pspec) => {
                    var r = row_weak != null ? (row_weak.get_obj () as RepoTreeRow) : null;
                    if (r != null) {
                        update_visuals (r, vm_ref);
                    }
                });
                children_changed_id = row.children.items_changed.connect (() => {
                    var r = row_weak != null ? (row_weak.get_obj () as RepoTreeRow) : null;
                    var e = exp_weak != null ? (exp_weak.get_obj () as Gtk.TreeExpander) : null;
                    if (r != null && e != null) {
                        e.set_hide_expander (r.children.get_n_items () == 0);
                    }
                });
                exp_notify_id = trow.notify["expanded"].connect (() => {
                    var t = trow_weak != null ? (trow_weak.get_obj () as Gtk.TreeListRow) : null;
                    var r = row_weak != null ? (row_weak.get_obj () as RepoTreeRow) : null;
                    var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                    // GTK also notifies "expanded" (as false) when it drops a row: on every rebuild,
                    // and for children when their parent collapses. A dropped row has no item; that
                    // is not the user collapsing it, so the saved state must not change.
                    if (t != null && r != null && v != null && t.get_item () != null) {
                        v.set_row_expanded (r, t.get_expanded ());
                    }
                });
            }

            private void update_visuals (RepoTreeRow row, WeakObjectRef vm_ref) {
                bool is_wt = row.kind == RepoTreeRowKind.WORKTREE;
                icon.set_visible (!is_wt);
                wt_dot.set_visible (is_wt);
                if (row.kind == RepoTreeRowKind.GROUP) {
                    icon.set_from_icon_name ("folder-symbolic");
                } else if (row.kind == RepoTreeRowKind.SUBMODULE) {
                    icon.set_from_icon_name ("sg-submodule-symbolic");
                } else if (row.kind == RepoTreeRowKind.NEW_WORKTREE) {
                    icon.set_from_icon_name ("list-add-symbolic");
                } else {
                    icon.set_from_icon_name ("sg-repo-symbolic");
                }
                if (wt_dot_class != "") {
                    wt_dot.remove_css_class (wt_dot_class);
                    wt_dot_class = "";
                }
                if (is_wt && row.worktree != null) {
                    wt_dot_class = row.missing ? "sg-wt-missing" : "sg-wt-" + row.worktree.color;
                    wt_dot.add_css_class (wt_dot_class);
                }
                update_badges (row);

                name_lbl.set_label (row.name);
                set_css_flag (name_lbl, "sg-repo-dirty", row.bold);
                set_css_flag (name_lbl, "sg-repo-wt-missing", is_wt && row.missing);
                set_css_flag (name_lbl, "sg-repo-new-wt", row.kind == RepoTreeRowKind.NEW_WORKTREE);
                set_css_flag (icon, "sg-repo-new-wt", row.kind == RepoTreeRowKind.NEW_WORKTREE);
                set_current_flag (row.shows_current);
                dirty_lbl.set_visible (row.bold);
                AccessibilityHelper.set_accessible_description (box, row.accessible_description);
                set_css_flag (name_lbl, "sg-repo-stale", row.stale);

                string? sub_text = null;
                if (row.kind == RepoTreeRowKind.SUBMODULE || is_wt) {
                    if (row.label != "") {
                        sub_text = "(%s)".printf (row.label);
                    }
                } else if (row.kind == RepoTreeRowKind.REPOSITORY) {
                    if (row.missing) {
                        sub_text = "(%s)".printf (_("missing"));
                    } else if (row.worktree_count > 1) {
                        sub_text = "(%s)".printf (GLib.ngettext ("%d worktree", "%d worktrees", row.worktree_count).printf (row.worktree_count));
                    } else if (show_branch && row.label != "") {
                        sub_text = "(%s)".printf (row.label);
                    }
                }
                if (sub_text != null && sub_text != "") {
                    sub_lbl.set_label (sub_text);
                    sub_lbl.set_visible (true);
                    bool italic = row.uninitialised || row.missing || (row.is_submodule && (":" in row.label));
                    set_css_flag (sub_lbl, "sg-repo-sublabel", italic);
                    set_css_flag (sub_lbl, "sg-muted", !italic);
                } else {
                    sub_lbl.set_visible (false);
                }

                sync_lbl.set_visible (row.out_of_sync);
                sync_lbl.set_tooltip_text (row.out_of_sync && row.out_of_sync_tooltip != "" ? row.out_of_sync_tooltip : null);

                if (action_click_id != 0) {
                    action_btn.disconnect (action_click_id);
                    action_click_id = 0;
                }
                if (row.is_submodule && row.can_restore && row.submodule_path != null) {
                    string sm_path = row.submodule_path;
                    action_btn.set_label (_("Restore"));
                    action_btn.set_tooltip_text (_("Restore submodule (`git submodule update -- %s`)").printf (sm_path));
                    action_btn.set_visible (true);
                    action_click_id = action_btn.clicked.connect (() => {
                        var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                        if (v != null && v.session.operations != null) {
                            v.session.operations.submodule_update.begin (sm_path, true, false);
                        }
                    });
                } else if (row.is_submodule && row.has_embedded_git_dir && row.submodule_path != null) {
                    string sm_path = row.submodule_path;
                    action_btn.set_label (_("Absorb .git…"));
                    action_btn.set_tooltip_text (_("Move embedded .git directory into parent .git/modules/ (`git submodule absorbgitdirs`)"));
                    action_btn.set_visible (true);
                    action_click_id = action_btn.clicked.connect (() => {
                        var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                        var w = win_ref.get_window ();
                        if (v != null && v.session.operations != null) {
                            Confirm.ask.begin (
                                w,
                                _("Absorb Embedded .git Directory?"),
                                _("Run `git submodule absorbgitdirs -- %s` to move its embedded .git folder into the parent repository's .git/modules/?").printf (sm_path),
                                _("Absorb .git"),
                                _("Cancel"),
                                (co, cr) => {
                                    if (Confirm.ask.end (cr)) {
                                        v.session.operations.submodule_absorbgitdirs.begin (sm_path);
                                    }
                                }
                            );
                        }
                    });
                } else {
                    action_btn.set_tooltip_text (_("Submodule action"));
                    action_btn.set_visible (false);
                }

                if (row.out_of_sync && row.out_of_sync_tooltip != "") {
                    box.set_tooltip_text (row.out_of_sync_tooltip);
                } else if (row.kind != RepoTreeRowKind.GROUP && row.path != "") {
                    box.set_tooltip_text (row.path);
                } else {
                    box.set_tooltip_text (null);
                }
            }

            private void update_badges (RepoTreeRow row) {
                Gtk.Widget? child;
                while ((child = badge_box.get_first_child ()) != null) {
                    badge_box.remove (child);
                }
                if (row.kind != RepoTreeRowKind.WORKTREE) {
                    badge_box.set_visible (false);
                    return;
                }
                foreach (var b in row.worktree_badges) {
                    var lbl = new Gtk.Label (b.text);
                    lbl.add_css_class ("sg-wt-badge");
                    lbl.add_css_class ("sg-wt-badge-" + b.kind);
                    badge_box.append (lbl);
                }
                badge_box.set_visible (row.worktree_badges.size > 0);
            }

            /**
             * Marks the window's own repository. The class goes on the slot box (accent icon) and on
             * the list's row widget, so the tint and the edge bar span the whole row rather than
             * starting after the tree indent. List rows are recycled: unbind clears it again.
             */
            private void set_current_flag (bool on) {
                set_css_flag (box, "sg-repo-current-row", on);
                var e = exp_weak != null ? (exp_weak.get_obj () as Gtk.TreeExpander) : null;
                var list_row = e != null ? e.get_parent () : null;
                if (list_row != null) {
                    set_css_flag (list_row, "sg-repo-current", on);
                }
            }

            private static void set_css_flag (Gtk.Widget w, string cls, bool on) {
                if (on) {
                    w.add_css_class (cls);
                } else {
                    w.remove_css_class (cls);
                }
            }

            public void unbind () {
                if (row_notify_id != 0 && row_weak != null) {
                    var r = row_weak.get_obj () as RepoTreeRow;
                    if (r != null) {
                        r.disconnect (row_notify_id);
                    }
                    row_notify_id = 0;
                }
                if (children_changed_id != 0 && row_weak != null) {
                    var r = row_weak.get_obj () as RepoTreeRow;
                    if (r != null) {
                        r.children.disconnect (children_changed_id);
                    }
                    children_changed_id = 0;
                }
                if (exp_notify_id != 0 && trow_weak != null) {
                    var t = trow_weak.get_obj () as Gtk.TreeListRow;
                    if (t != null) {
                        t.disconnect (exp_notify_id);
                    }
                    exp_notify_id = 0;
                }
                if (action_click_id != 0) {
                    action_btn.disconnect (action_click_id);
                    action_click_id = 0;
                }
                if (exp_weak != null) {
                    var e = exp_weak.get_obj () as Gtk.TreeExpander;
                    if (e != null) {
                        e.remove_css_class ("sg-repo-drop-target");
                    }
                }
                set_current_flag (false);
                bound_row = null;
                bound_trow = null;
                row_weak = null;
                trow_weak = null;
                exp_weak = null;
            }
        }

        /*
         * Activating another repository switches this window to it; Ctrl or "Open in
         * New Window" opens a new window of the same kind. The screen id is the window's own.
         */
        private static void connect_open_repository (RepositoriesPanelViewModel vm, Gtk.Window window, string screen_id) {
            var win_ref = new WeakWindowRef (window);
            vm.switch_requested.connect ((path) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    RepositorySwitch.request.begin (w, GLib.File.new_for_path (path), false);
                }
            });
            vm.open_in_new_window_requested.connect ((path) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    RepositorySwitch.request.begin (w, GLib.File.new_for_path (path), true);
                }
            });
            vm.new_worktree_requested.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    w.activate_action_variant ("repo.new_worktree", null);
                }
            });
        }

        // ---- branches panel ----------------------------------------------------------------------

        /**
         * Local branches with lane swatches; `with_checkboxes` adds the "show in graph" check
         * boxes of the Log window. The checked-out branch is selected.
         */
        private class BranchRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.CheckButton? chk { get; private set; default = null; }
            public Gtk.Image folder_icon { get; private set; }
            public Gtk.DrawingArea swatch { get; private set; }
            public Gtk.Label name_lbl { get; private set; }
            /* A category's "(87)". */
            public Gtk.Label count_lbl { get; private set; }
            /* Muted text after the name: a remote's URL, HEAD's commit id, a stash's message. */
            public Gtk.Label sub_lbl { get; private set; }
            public Gtk.Box badge_wrap { get; private set; }
            public Gtk.Label badge_lbl { get; private set; }
            /* A branch open in a worktree: its color dot and folder ("here" for this one). */
            public Gtk.Box wt_box { get; private set; }
            private Gtk.Box wt_dot;
            private Gtk.Label wt_lbl;
            private string wt_dot_class = "";
            private BranchRow? wt_row = null;
            private ulong wt_sig = 0;
            /* The bound branch, for dragging it onto the Worktrees panel. */
            private BranchRow? drag_row = null;
            public string swatch_color { get; set; default = "#888888"; }
            public bool swatch_head { get; set; default = false; }
            public GLib.Binding? vis_binding { get; set; default = null; }
            private GLib.Binding? mixed_binding = null;
            private BranchFolderRow? folder = null;
            private BranchGroupRow? group = null;
            private WeakObjectRef? tree_ref = null;
            private string? badge_css = null;

            public BranchRowSlot (bool with_checkbox) {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                if (with_checkbox) {
                    chk = new Gtk.CheckButton ();
                    chk.set_valign (Gtk.Align.CENTER);
                    box.append (chk);
                    // A click on a folder's or category's box shows or hides all of it. The binding sets
                    // `active` to the row's state too, and then it already matches: nothing to do.
                    chk.toggled.connect (() => {
                        var t = tree_ref != null ? (tree_ref.get_obj () as BranchTreeViewModel) : null;
                        if (t == null) {
                            return;
                        }
                        var f = folder;
                        if (f != null && chk.active != f.all_visible) {
                            t.set_folder_visible_in_graph (f, chk.active);
                            return;
                        }
                        var g = group;
                        if (g != null && chk.active != g.all_visible) {
                            t.set_group_visible_in_graph (g, chk.active);
                        }
                    });
                }
                folder_icon = new Gtk.Image.from_icon_name ("folder-symbolic");
                folder_icon.set_pixel_size (14);
                folder_icon.set_valign (Gtk.Align.CENTER);
                folder_icon.add_css_class ("sg-muted");
                AccessibilityHelper.mark_presentation (folder_icon);
                box.append (folder_icon);
                swatch = new Gtk.DrawingArea ();
                AccessibilityHelper.mark_presentation (swatch);
                swatch.set_content_width (12);
                swatch.set_content_height (12);
                swatch.set_valign (Gtk.Align.CENTER);
                swatch.set_draw_func ((area, cr, w, h) => {
                    Renderers.draw_lane_swatch (cr, w, h, swatch_color, swatch_head);
                });
                box.append (swatch);

                name_lbl = Widgets.make_label ("", null, 0.0f, false, Pango.EllipsizeMode.MIDDLE);
                name_lbl.set_max_width_chars (20);
                box.append (name_lbl);
                count_lbl = new Gtk.Label ("");
                count_lbl.set_valign (Gtk.Align.CENTER);
                box.append (count_lbl);
                sub_lbl = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.END);
                sub_lbl.add_css_class ("sg-branch-group-subtitle");
                box.append (sub_lbl);

                badge_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                badge_wrap.set_valign (Gtk.Align.CENTER);
                badge_lbl = new Gtk.Label ("");
                badge_lbl.set_valign (Gtk.Align.CENTER);
                badge_lbl.set_halign (Gtk.Align.START);
                badge_wrap.append (badge_lbl);
                box.append (badge_wrap);

                wt_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
                wt_box.set_valign (Gtk.Align.CENTER);
                wt_box.add_css_class ("sg-branch-wt");
                wt_dot = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                wt_dot.add_css_class ("sg-wt-dot");
                wt_dot.set_valign (Gtk.Align.CENTER);
                wt_lbl = Widgets.make_label ("", "sg-muted", 0.0f, false, Pango.EllipsizeMode.MIDDLE);
                // Narrow: the branch name matters more than the folder (its full name is in the tooltip).
                wt_lbl.set_max_width_chars (10);
                wt_box.append (wt_dot);
                wt_box.append (wt_lbl);
                wt_box.set_visible (false);
                box.append (wt_box);

                // Drag onto the Worktrees panel: New Worktree for this branch.
                var drag = new Gtk.DragSource ();
                drag.set_actions (Gdk.DragAction.COPY);
                var self_ref = new WeakObjectRef (this);
                drag.prepare.connect ((src, x, y) => {
                    var s = self_ref.get_obj () as BranchRowSlot;
                    var r = s != null ? s.drag_row : null;
                    if (r == null || !r.can_open_in_new_worktree) {
                        return null;
                    }
                    var val = GLib.Value (typeof (string));
                    val.set_string (BRANCH_DND_PREFIX + r.name);
                    return new Gdk.ContentProvider.for_value (val);
                });
                drag.drag_begin.connect ((src, d) => {
                    var s = self_ref.get_obj () as BranchRowSlot;
                    if (s != null) {
                        src.set_icon (new Gtk.WidgetPaintable (s.box), 16, 12);
                    }
                });
                box.add_controller (drag);
            }

            /* Shows where `br` is checked out (another worktree's folder, or "here"). */
            private void update_worktree_mark (BranchRow br) {
                string text = br.worktree_label;
                if (wt_dot_class != "") {
                    wt_dot.remove_css_class (wt_dot_class);
                    wt_dot_class = "";
                }
                if (text == "" || br.worktree_color == "") {
                    wt_box.set_visible (false);
                    return;
                }
                wt_dot_class = "sg-wt-" + br.worktree_color;
                wt_dot.add_css_class (wt_dot_class);
                wt_lbl.set_label (text);
                wt_box.set_tooltip_text (br.worktree_here
                    ? _("Checked out in this worktree")
                    : _("Checked out in %s").printf (br.checked_out_in));
                wt_box.set_visible (true);
            }

            private void on_worktree_notify (GLib.Object o, GLib.ParamSpec pspec) {
                if (wt_row != null && (pspec.name == "worktree-color" || pspec.name == "checked-out-in"
                                       || pspec.name == "worktree-here")) {
                    update_worktree_mark (wt_row);
                }
            }

            /* Back to a plain row: no group styling, no extra labels, the box shown. */
            private void reset_row () {
                name_lbl.remove_css_class ("sg-muted");
                name_lbl.remove_css_class ("sg-branch-group");
                name_lbl.set_hexpand (true);
                count_lbl.set_visible (false);
                sub_lbl.set_visible (false);
                if (chk != null) {
                    chk.set_visible (true);
                    chk.set_inconsistent (false);
                }
            }

            public void bind_branch (BranchRow br, bool in_tree = false) {
                unbind ();
                reset_row ();
                folder_icon.set_visible (false);
                // Lane colours belong to local branches; remote branches and tags line up without one.
                bool local = br.git_ref.kind == NoGit.Core.RefKind.LOCAL_BRANCH;
                swatch.set_visible (local);
                if (local) {
                    swatch_color = Renderers.GRAPH_LANE_COLORS[br.color_index % Renderers.GRAPH_LANE_COLORS.length];
                    swatch_head = br.is_head;
                    swatch.queue_draw ();
                }
                name_lbl.set_label (in_tree ? br.tree_display_name : br.display_name);
                box.set_tooltip_text (in_tree && br.leaf_name != br.name ? br.name : null);
                drag_row = br;
                if (chk != null) {
                    vis_binding = br.bind_property (
                        "visible-in-graph", chk, "active",
                        GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                    );
                }
                if (br.ahead_behind != "") {
                    set_badge (br.ahead_behind, "sg-badge-ahead");
                } else if (br.tracking_text != "") {
                    set_badge (br.tracking_text, "sg-muted");
                } else {
                    badge_wrap.set_visible (false);
                }
                if (local) {
                    wt_row = br;
                    wt_sig = br.notify.connect (on_worktree_notify);
                    update_worktree_mark (br);
                }
            }

            public void bind_folder (BranchFolderRow f, WeakObjectRef tree) {
                unbind ();
                reset_row ();
                folder = f;
                tree_ref = tree;
                folder_icon.set_visible (true);
                swatch.set_visible (false);
                name_lbl.set_label (f.label);
                box.set_tooltip_text (null);
                set_badge (f.branch_count.to_string (), "sg-muted");
                if (chk != null) {
                    vis_binding = f.bind_property ("all-visible", chk, "active", GLib.BindingFlags.SYNC_CREATE);
                    mixed_binding = f.bind_property ("mixed-visible", chk, "inconsistent", GLib.BindingFlags.SYNC_CREATE);
                }
            }

            public void bind_group (BranchGroupRow grp, WeakObjectRef tree) {
                unbind ();
                reset_row ();
                group = grp;
                tree_ref = tree;
                folder_icon.set_visible (false);
                swatch.set_visible (false);
                badge_wrap.set_visible (false);
                name_lbl.add_css_class ("sg-branch-group");
                name_lbl.set_hexpand (false);
                name_lbl.set_label (grp.name);
                if (grp.kind == BranchGroupKind.HEAD) {
                    // "HEAD (1fcc5ccc)": the id in brackets, muted.
                    count_lbl.set_visible (false);
                    sub_lbl.set_label (grp.subtitle != null && grp.subtitle != "" ? "(%s)".printf (grp.subtitle) : "");
                    sub_lbl.set_visible (grp.subtitle != null && grp.subtitle != "");
                } else {
                    // "origin (942) - git@host:repo": the dash goes with the count, the URL stands alone.
                    bool has_sub = grp.subtitle != null && grp.subtitle != "";
                    string count_text = grp.count >= 0 ? "(%d)".printf (grp.count) : "";
                    count_lbl.set_label (has_sub ? (count_text + " -").strip () : count_text);
                    count_lbl.set_visible (count_text != "" || has_sub);
                    sub_lbl.set_label (has_sub ? grp.subtitle : "");
                    sub_lbl.set_visible (has_sub);
                }
                box.set_tooltip_text (grp.subtitle != null && grp.subtitle != "" ? grp.subtitle : null);
                if (chk != null) {
                    chk.set_visible (grp.has_graph_toggle);
                    if (grp.has_graph_toggle) {
                        vis_binding = grp.bind_property ("all-visible", chk, "active", GLib.BindingFlags.SYNC_CREATE);
                        mixed_binding = grp.bind_property ("mixed-visible", chk, "inconsistent", GLib.BindingFlags.SYNC_CREATE);
                    }
                }
            }

            public void bind_stash (StashRow st) {
                unbind ();
                reset_row ();
                folder_icon.set_visible (false);
                swatch.set_visible (false);
                badge_wrap.set_visible (false);
                name_lbl.set_hexpand (false);
                name_lbl.set_label (st.label);
                sub_lbl.set_label (st.message);
                sub_lbl.set_visible (st.message != "");
                box.set_tooltip_text (st.message != "" ? st.message : null);
                if (chk != null) {
                    vis_binding = st.bind_property (
                        "visible-in-graph", chk, "active",
                        GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                    );
                }
            }

            public void unbind () {
                if (wt_row != null && wt_sig != 0) {
                    wt_row.disconnect (wt_sig);
                }
                wt_row = null;
                wt_sig = 0;
                drag_row = null;
                wt_box.set_visible (false);
                if (vis_binding != null) {
                    vis_binding.unbind ();
                    vis_binding = null;
                }
                if (mixed_binding != null) {
                    mixed_binding.unbind ();
                    mixed_binding = null;
                }
                folder = null;
                group = null;
                tree_ref = null;
            }

            private void set_badge (string text, string css) {
                badge_lbl.set_label (text);
                if (badge_css != null && badge_css != css) {
                    badge_lbl.remove_css_class (badge_css);
                }
                if (badge_css != css) {
                    badge_lbl.add_css_class (css);
                    badge_css = css;
                }
                badge_wrap.set_visible (true);
            }
        }

        /**
         * Local branches as a tree ("bugfix/login" in a "bugfix" folder) with lane swatches;
         * `with_checkboxes` adds the "show in graph" check boxes of the Log window, where a
         * folder's box covers all of its branches. `filter_entry` narrows the tree to the
         * branches whose name contains its text. The checked-out branch is selected.
         */
        public static void bind_local_branches (Gtk.ListView? list, BranchesPanelViewModel vm, bool with_checkboxes,
                                                Gtk.SearchEntry? filter_entry = null) {
            bind_tree (list, vm, false, with_checkboxes, filter_entry);
        }

        /**
         * The Branches panel: category rows (Local Branches, one per remote, Tags, Stashes,
         * Worktrees), each a tree. `with_checkboxes` (windows with a graph) adds the "show in
         * graph" boxes and the HEAD and Recyclable Commits rows.
         */
        public static void bind_branch_tree (Gtk.ListView? list, BranchesPanelViewModel vm, bool with_checkboxes,
                                             Gtk.SearchEntry? filter_entry = null) {
            bind_tree (list, vm, true, with_checkboxes, filter_entry);
        }

        /** The tree a list bound by bind_local_branches or bind_branch_tree shows. */
        public static BranchTreeViewModel? branch_tree_of (Gtk.ListView list) {
            return list.get_data<BranchTreeViewModel> ("nogit-branch-tree");
        }

        private static void bind_tree (Gtk.ListView? list, BranchesPanelViewModel vm, bool categories,
                                       bool with_checkboxes, Gtk.SearchEntry? filter_entry) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.add_css_class ("sg-branch-tree");
            list.set_single_click_activate (false);
            var tvm = new BranchTreeViewModel (vm, categories, categories && with_checkboxes);
            list.set_data<BranchTreeViewModel> ("nogit-branch-tree", tvm);
            var tree = new Gtk.TreeListModel (tvm.root, false, false, (item) => {
                var folder = item as BranchFolderRow;
                if (folder != null) {
                    return folder.children;
                }
                // An empty category gets no expander.
                var grp = item as BranchGroupRow;
                return (grp != null && grp.children != null && grp.children.get_n_items () > 0) ? grp.children : null;
            });
            var sel = new Gtk.SingleSelection (tree);
            sel.autoselect = false;
            sel.can_unselect = true;
            var tvm_ref = new WeakObjectRef (tvm);
            var tree_ref = new WeakObjectRef (tree);
            var sel_ref = new WeakObjectRef (sel);

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = new Gtk.TreeExpander ();
                var slot = new BranchRowSlot (with_checkboxes);
                exp.set_child (slot.box);
                exp.set_data<Gtk.ListItem> ("nogit-list-item", item);
                exp.set_data<BranchRowSlot> ("nogit-branch-slot", slot);
                slot.box.set_data<BranchRowSlot> ("nogit-branch-slot", slot);
                item.set_child (exp);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = item.get_child () as Gtk.TreeExpander;
                var slot = exp != null ? exp.get_data<BranchRowSlot> ("nogit-branch-slot") : null;
                var trow = item.get_item () as Gtk.TreeListRow;
                if (exp == null || slot == null || trow == null) {
                    return;
                }
                exp.set_list_row (trow);
                var data = trow.get_item ();
                var t = tvm_ref.get_obj () as BranchTreeViewModel;
                if (data is BranchFolderRow) {
                    exp.set_hide_expander (false);
                    exp.set_indent_for_icon (true);
                    slot.bind_folder ((BranchFolderRow) data, tvm_ref);
                } else if (data is BranchGroupRow) {
                    exp.set_hide_expander (!trow.is_expandable ());
                    exp.set_indent_for_icon (true);
                    slot.bind_group ((BranchGroupRow) data, tvm_ref);
                } else if (data is StashRow) {
                    exp.set_hide_expander (true);
                    exp.set_indent_for_icon (true);
                    slot.bind_stash ((StashRow) data);
                } else if (data is BranchRow) {
                    exp.set_hide_expander (true);
                    // Line root branches up with the names of folders next to them.
                    exp.set_indent_for_icon (trow.get_depth () > 0 || (t != null && t.has_expandable_roots));
                    slot.bind_branch ((BranchRow) data, true);
                }
                if (BranchTreeViewModel.key_of (data) != null) {
                    ulong id = trow.notify["expanded"].connect ((o, p) => {
                        on_branch_row_expanded ((Gtk.TreeListRow) o, tvm_ref, tree_ref);
                    });
                    exp.set_data<ulong> ("nogit-expanded-handler", id);
                }
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = item.get_child () as Gtk.TreeExpander;
                if (exp == null) {
                    return;
                }
                var slot = exp.get_data<BranchRowSlot> ("nogit-branch-slot");
                if (slot != null) {
                    slot.unbind ();
                }
                ulong id = exp.get_data<ulong> ("nogit-expanded-handler");
                var trow = exp.get_list_row ();
                if (id != 0 && trow != null) {
                    trow.disconnect (id);
                }
                exp.set_data<ulong> ("nogit-expanded-handler", 0);
                exp.set_list_row (null);
            });

            list.set_factory (factory);
            list.set_model (sel);
            sync_branch_tree (tree, tvm);
            select_branch_tree_row (sel, tvm);
            tvm.rebuilt.connect (() => {
                var t = tvm_ref.get_obj () as BranchTreeViewModel;
                var tm = tree_ref.get_obj () as Gtk.TreeListModel;
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                if (t != null && tm != null && s != null) {
                    sync_branch_tree (tm, t);
                    select_branch_tree_row (s, t);
                }
            });

            if (filter_entry != null) {
                var entry_ref = new WeakObjectRef (filter_entry);
                var list_ref = new WeakObjectRef (list);
                filter_entry.search_changed.connect (() => {
                    var t = tvm_ref.get_obj () as BranchTreeViewModel;
                    var e = entry_ref.get_obj () as Gtk.SearchEntry;
                    if (t != null && e != null) {
                        t.filter_text = e.get_text ();
                    }
                });
                // Escape clears the filter; Return moves to the list, where Return switches to the branch.
                filter_entry.stop_search.connect (() => {
                    var e = entry_ref.get_obj () as Gtk.SearchEntry;
                    if (e != null) {
                        e.set_text ("");
                    }
                });
                filter_entry.activate.connect (() => {
                    var l = list_ref.get_obj () as Gtk.ListView;
                    var s = sel_ref.get_obj () as Gtk.SingleSelection;
                    if (l != null && s != null && s.get_selected () != Gtk.INVALID_LIST_POSITION) {
                        l.scroll_to (s.get_selected (), Gtk.ListScrollFlags.FOCUS, null);
                    }
                });
            }
            wire_branch_interactions (list, sel, vm, with_checkboxes);
        }

        private static void on_branch_row_expanded (Gtk.TreeListRow trow, WeakObjectRef tvm_ref, WeakObjectRef tree_ref) {
            var t = tvm_ref.get_obj () as BranchTreeViewModel;
            var tm = tree_ref.get_obj () as Gtk.TreeListModel;
            string? key = BranchTreeViewModel.key_of (trow.get_item ());
            if (t == null || tm == null || key == null || tm.get_data<bool> ("nogit-syncing-exp")) {
                return;
            }
            t.set_expanded (key, trow.get_expanded ());
            // GTK opens a row's sub-folders closed: re-open the ones that were open, once GTK is done.
            if (trow.get_expanded () && !tm.get_data<bool> ("nogit-sync-queued")) {
                tm.set_data<bool> ("nogit-sync-queued", true);
                GLib.Idle.add (() => {
                    var t2 = tvm_ref.get_obj () as BranchTreeViewModel;
                    var tm2 = tree_ref.get_obj () as Gtk.TreeListModel;
                    if (tm2 != null) {
                        tm2.set_data<bool> ("nogit-sync-queued", false);
                        if (t2 != null) {
                            sync_branch_tree (tm2, t2);
                        }
                    }
                    return GLib.Source.REMOVE;
                });
            }
        }

        /** Expands and collapses the tree's rows the way the tree view model remembers them. */
        private static void sync_branch_tree (Gtk.TreeListModel tree, BranchTreeViewModel tvm) {
            if (tree.get_data<bool> ("nogit-syncing-exp")) {
                return;
            }
            tree.set_data<bool> ("nogit-syncing-exp", true);
            uint i = 0;
            while (i < tree.get_n_items ()) {
                var trow = tree.get_item (i) as Gtk.TreeListRow;
                if (trow != null && trow.is_expandable ()) {
                    string? key = BranchTreeViewModel.key_of (trow.get_item ());
                    if (key != null) {
                        bool want = tvm.is_expanded (key);
                        if (trow.get_expanded () != want) {
                            trow.set_expanded (want);
                        }
                    }
                }
                i++;
            }
            tree.set_data<bool> ("nogit-syncing-exp", false);
        }

        /* The checked-out branch, or while filtering the first match; nothing when it is in a closed folder. */
        private static void select_branch_tree_row (Gtk.SingleSelection sel, BranchTreeViewModel tvm) {
            var model = sel.get_model ();
            bool first_match = tvm.filter_active;
            for (uint i = 0; i < model.get_n_items (); i++) {
                var br = unwrap_row_item (model, i) as BranchRow;
                if (br != null && (first_match || br.is_head)) {
                    sel.set_selected (i);
                    return;
                }
            }
            sel.set_selected (Gtk.INVALID_LIST_POSITION);
        }

        private static GLib.Object? unwrap_row_item (GLib.ListModel model, uint pos) {
            if (pos == Gtk.INVALID_LIST_POSITION || pos >= model.get_n_items ()) {
                return null;
            }
            var raw = model.get_item (pos);
            var trow = raw as Gtk.TreeListRow;
            return trow != null ? trow.get_item () : raw;
        }

        /* `graph_toggles`: the list has "show in graph" boxes, so it gets Space and "Show Only This in Graph". */
        private static void wire_branch_interactions (
            Gtk.ListView list,
            GLib.ListModel model,
            BranchesPanelViewModel? branches_vm = null,
            bool graph_toggles = false
        ) {
            var list_ref = new WeakObjectRef (list);
            var model_ref = new WeakObjectRef (model);
            var bvm_ref = (branches_vm != null) ? new WeakObjectRef (branches_vm) : null;
            list.activate.connect ((pos) => {
                var l = list_ref.get_obj () as Gtk.ListView;
                var m = model_ref.get_obj () as GLib.ListModel;
                if (l == null || m == null) {
                    return;
                }
                var item = unwrap_row_item (m, pos);
                var trow = (pos < m.get_n_items ()) ? (m.get_item (pos) as Gtk.TreeListRow) : null;
                if (trow != null && trow.is_expandable ()) {
                    trow.set_expanded (!trow.get_expanded ());
                    return;
                }
                var st = item as StashRow;
                if (st != null) {
                    ((Gtk.Widget) l).activate_action_variant (
                        "repo.show_stash_changes", new GLib.Variant.string (stash_target (st.entry))
                    );
                    return;
                }
                var br = item as BranchRow;
                if (br == null) {
                    return;
                }
                switch (br.git_ref.kind) {
                    case NoGit.Core.RefKind.LOCAL_BRANCH:
                        if (!br.is_head) {
                            ((Gtk.Widget) l).activate_action_variant ("repo.switch_branch", new GLib.Variant.string (br.name));
                        }
                        break;
                    case NoGit.Core.RefKind.REMOTE_BRANCH:
                        ((Gtk.Widget) l).activate_action_variant ("repo.switch_remote", new GLib.Variant.string (br.name));
                        break;
                    case NoGit.Core.RefKind.TAG:
                        ((Gtk.Widget) l).activate_action_variant ("repo.checkout_commit", new GLib.Variant.string (br.git_ref.peeled.hex));
                        break;
                    default:
                        break;
                }
            });

            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-branch-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var m = model_ref.get_obj () as GLib.ListModel;
                var pop_menu = menu_ref.get_obj () as GLib.Menu;
                if (m == null || pop_menu == null) {
                    return;
                }
                pop_menu.remove_all ();
                var item = unwrap_row_item (m, pos);
                var grp = item as BranchGroupRow;
                if (grp != null) {
                    populate_group_menu (pop_menu, grp);
                    return;
                }
                var st = item as StashRow;
                if (st != null) {
                    populate_stash_menu (pop_menu, st, graph_toggles);
                    return;
                }
                var br = item as BranchRow;
                if (br == null) {
                    return;
                }
                string? head_branch = null;
                var bvm = (bvm_ref != null) ? (bvm_ref.get_obj () as BranchesPanelViewModel) : null;
                if (bvm != null && bvm.session != null && bvm.session.head != null
                    && !bvm.session.head.detached && !bvm.session.head.unborn) {
                    head_branch = bvm.session.head.branch;
                }
                populate_branch_menu (pop_menu, br, head_branch);
                if (graph_toggles && GraphRefFilter.category_of (br.git_ref) != null) {
                    var only = new GLib.Menu ();
                    only.append_item (make_menu_item (_("Show Only This in Graph"), "branches.show_only", br.full_name));
                    pop_menu.append_section (null, only);
                }
            });

            if (branches_vm != null && graph_toggles) {
                install_graph_toggles (list, model, branches_vm);
            }
        }

        /*
         * "branches.show_only" (target: a full ref name or "stash:<commit id>") narrows the graph to
         * one ref; Space flips the selected row's "show in graph" box.
         */
        private static void install_graph_toggles (Gtk.ListView list, GLib.ListModel model, BranchesPanelViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var list_ref = new WeakObjectRef (list);
            var model_ref = new WeakObjectRef (model);
            var group = new GLib.SimpleActionGroup ();
            var show_only = new GLib.SimpleAction ("show_only", GLib.VariantType.STRING);
            show_only.activate.connect ((a, param) => {
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (v == null || param == null) {
                    return;
                }
                string key = param.get_string ();
                var refs = new Gee.ArrayList<NoGit.Core.Ref> ();
                var stashes = new Gee.ArrayList<NoGit.Core.StashEntry> ();
                if (key.has_prefix ("stash:")) {
                    for (uint i = 0; i < v.stashes.get_n_items (); i++) {
                        var sr = (StashRow) v.stashes.get_item (i);
                        if (GraphRefFilter.stash_key (sr.entry) == key) {
                            stashes.add (sr.entry);
                        }
                    }
                } else if (v.session.refs != null) {
                    foreach (var r in v.session.refs) {
                        if (r.full_name == key) {
                            refs.add (r);
                        }
                    }
                }
                if (refs.size > 0 || stashes.size > 0) {
                    v.graph_filter.show_only (refs, stashes);
                }
            });
            group.add_action (show_only);
            list.insert_action_group ("branches", group);

            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((ctl, keyval, keycode, state) => {
                if (keyval != Gdk.Key.space || (state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.SUPER_MASK)) != 0) {
                    return false;
                }
                var l = list_ref.get_obj () as Gtk.ListView;
                var sel = model_ref.get_obj () as Gtk.SingleSelection;
                if (l == null || sel == null) {
                    return false;
                }
                var tvm = branch_tree_of (l);
                return toggle_graph_visibility (unwrap_row_item (sel, sel.get_selected ()), tvm);
            });
            list.add_controller (keys);
        }

        /* Flips one row's "show in graph" box; false when the row has none. */
        private static bool toggle_graph_visibility (GLib.Object? item, BranchTreeViewModel? tvm) {
            var br = item as BranchRow;
            if (br != null) {
                br.visible_in_graph = !br.visible_in_graph;
                return true;
            }
            var st = item as StashRow;
            if (st != null) {
                st.visible_in_graph = !st.visible_in_graph;
                return true;
            }
            if (tvm == null) {
                return false;
            }
            var folder = item as BranchFolderRow;
            if (folder != null) {
                tvm.set_folder_visible_in_graph (folder, !folder.all_visible);
                return true;
            }
            var grp = item as BranchGroupRow;
            if (grp != null && grp.has_graph_toggle) {
                tvm.set_group_visible_in_graph (grp, !grp.all_visible);
                return true;
            }
            return false;
        }

        private static GLib.MenuItem make_plain_menu_item (string label, string action) {
            var item = new GLib.MenuItem (label, null);
            item.set_detailed_action (action);
            return item;
        }

        private static void populate_group_menu (GLib.Menu menu, BranchGroupRow grp) {
            var sec = new GLib.Menu ();
            switch (grp.kind) {
                case BranchGroupKind.HEAD:
                    if (grp.subtitle != null && grp.subtitle != "") {
                        sec.append_item (make_menu_item (_("Copy Commit ID"), "repo.copy_ref_name", grp.subtitle));
                    }
                    break;
                case BranchGroupKind.LOCAL:
                    sec.append_item (make_plain_menu_item (_("Add Branch…"), "repo.add_branch"));
                    break;
                case BranchGroupKind.REMOTE:
                    if (grp.remote_name != null && grp.remote_name != "") {
                        sec.append_item (make_menu_item (_("Fetch"), "repo.fetch_remote", grp.remote_name));
                        sec.append_item (make_menu_item (_("Fetch with Prune"), "repo.fetch_remote_prune", grp.remote_name));
                    }
                    if (grp.subtitle != null && grp.subtitle != "") {
                        sec.append_item (make_menu_item (_("Copy URL"), "repo.copy_ref_name", grp.subtitle));
                    }
                    break;
                case BranchGroupKind.TAGS:
                    sec.append_item (make_plain_menu_item (_("Add Tag…"), "repo.add_tag"));
                    break;
                case BranchGroupKind.STASHES:
                    sec.append_item (make_plain_menu_item (_("Stash Changes…"), "repo.save_stash"));
                    break;
                default:
                    break;
            }
            if (sec.get_n_items () > 0) {
                menu.append_section (null, sec);
            }
        }

        private static void populate_stash_menu (GLib.Menu menu, StashRow st, bool with_graph) {
            string target = stash_target (st.entry);
            var sec1 = new GLib.Menu ();
            sec1.append_item (make_menu_item (_("Apply"), "repo.apply_stash_index", target));
            sec1.append_item (make_menu_item (_("Pop"), "repo.pop_stash_index", target));
            sec1.append_item (make_menu_item (_("Drop…"), "repo.drop_stash_index", target));
            menu.append_section (null, sec1);
            var sec2 = new GLib.Menu ();
            sec2.append_item (make_menu_item (_("Show Changes"), "repo.show_stash_changes", target));
            if (with_graph) {
                sec2.append_item (make_menu_item (_("Show Only This in Graph"), "branches.show_only",
                                                  GraphRefFilter.stash_key (st.entry)));
            }
            menu.append_section (null, sec2);
        }

        private static GLib.MenuItem make_menu_item (string label, string action, string target) {
            var item = new GLib.MenuItem (label, null);
            item.set_action_and_target_value (action, new GLib.Variant.string (target));
            return item;
        }

        public static void populate_branch_menu (GLib.Menu menu, BranchRow br, string? head_branch = null) {
            string at_target = "%s|%s".printf (br.git_ref.peeled.hex, br.name);
            string head_label = (head_branch != null && head_branch != "") ? head_branch : "HEAD";
            var sec1 = new GLib.Menu ();
            var sec2 = new GLib.Menu ();
            var sec3 = new GLib.Menu ();

            switch (br.git_ref.kind) {
                case NoGit.Core.RefKind.LOCAL_BRANCH:
                    sec1.append_item (make_menu_item (_("Switch"), br.is_head ? "repo.switch_current_branch" : "repo.switch_branch", br.name));
                    if (br.can_open_in_new_worktree) {
                        // Not open in any worktree, so it can get one of its own.
                        sec1.append_item (make_menu_item (_("Check Out in New Worktree…"), "repo.new_worktree_for_branch", br.name));
                    }
                    if (br.is_head) {
                        sec1.append_item (make_menu_item (_("Interactive Rebase…"), "repo.interactive_rebase", ""));
                    } else {
                        sec1.append_item (make_menu_item (_("Merge into %s…").printf (head_label), "repo.merge_branch", br.name));
                        if (head_branch != null && head_branch != "") {
                            sec1.append_item (make_menu_item (_("Rebase %s onto this…").printf (head_branch), "repo.rebase_onto", br.name));
                            sec1.append_item (make_menu_item (_("Interactive Rebase Onto This…"), "repo.interactive_rebase_branch", br.name));
                        }
                    }
                    sec1.append_item (make_menu_item (_("Create Branch Here…"), "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item (_("Create Tag Here…"), "repo.create_tag_at", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item (_("Show Reflog…"), "repo.show_reflog", br.full_name));
                    sec2.append_item (make_menu_item (_("Rename…"), "repo.rename_branch", br.name));
                    sec2.append_item (make_menu_item (_("Delete…"), br.is_head ? "repo.delete_current_branch" : "repo.delete_branch", br.name));
                    sec3.append_item (make_menu_item (_("Copy Name"), "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                case NoGit.Core.RefKind.REMOTE_BRANCH:
                    sec1.append_item (make_menu_item (_("Switch / Create Local Branch…"), "repo.switch_remote", br.name));
                    if (br.can_open_in_new_worktree) {
                        sec1.append_item (make_menu_item (_("Check Out in New Worktree…"), "repo.new_worktree_for_branch", br.name));
                        sec1.append_item (make_menu_item (_("Merge into %s…").printf (head_label), "repo.merge_branch", br.name));
                        if (head_branch != null && head_branch != "") {
                            sec1.append_item (make_menu_item (_("Rebase %s onto this…").printf (head_branch), "repo.rebase_onto", br.name));
                        }
                    }
                    sec1.append_item (make_menu_item (_("Create Branch Here…"), "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item (_("Create Tag Here…"), "repo.create_tag_at", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item (_("Show Reflog…"), "repo.show_reflog", br.full_name));
                    if (br.git_ref.symref_target != null && br.git_ref.symref_target != "") {
                        sec2.append_item (make_menu_item (_("Delete…"), "repo.delete_remote_head_branch", br.name));
                    } else {
                        string r_rem = br.git_ref.remote_name ?? "";
                        string r_br = br.name;
                        if (r_rem != "" && r_br.has_prefix (r_rem + "/")) {
                            r_br = r_br.substring (r_rem.length + 1);
                        } else if (r_rem == "") {
                            int slash = r_br.index_of_char ('/');
                            if (slash > 0 && slash < r_br.length - 1) {
                                r_rem = r_br.substring (0, slash);
                                r_br = r_br.substring (slash + 1);
                            }
                        }
                        var del_item = new GLib.MenuItem (_("Delete…"), null);
                        del_item.set_action_and_target_value (
                            "repo.delete_remote_branch",
                            new GLib.Variant ("(ss)", r_rem, r_br)
                        );
                        sec2.append_item (del_item);
                    }
                    sec3.append_item (make_menu_item (_("Copy Name"), "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                case NoGit.Core.RefKind.TAG:
                    sec1.append_item (make_menu_item (_("Check Out…"), "repo.checkout_commit", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item (_("Create Branch Here…"), "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item (_("Push Tag"), "repo.push_tag", br.name));
                    sec2.append_item (make_menu_item (_("Rename Tag…"), "repo.rename_tag", br.name));
                    sec2.append_item (make_menu_item (_("Delete Tag…"), "repo.delete_tag", br.name));
                    sec2.append_item (make_menu_item (_("Delete on Remote…"), "repo.delete_remote_tag", br.name));
                    sec3.append_item (make_menu_item (_("Copy Name"), "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                default:
                    break;
            }
        }

        private static string stash_target (NoGit.Core.StashEntry entry) {
            return "%d|%s".printf (entry.index, entry.oid.hex);
        }

        public static void bind_reflog (Gtk.ListView? list, ReflogListViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
            var sel = new Gtk.SingleSelection (vm.rows);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                var pill = Widgets.make_pill ("", "sg-pill-remote");
                box.append (pill);
                box.append (Widgets.make_label ("", null, 0.0f, true, Pango.EllipsizeMode.END));
                box.set_data<Gtk.ListItem> ("nogit-list-item", item);
                item.set_child (box);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var box = item.get_child () as Gtk.Box;
                var entry = item.get_item () as ReflogRow;
                if (box == null || entry == null) {
                    return;
                }
                var pill = box.get_first_child () as Gtk.Box;
                var pill_lbl = pill != null ? pill.get_first_child () as Gtk.Label : null;
                var msg_lbl = pill != null ? pill.get_next_sibling () as Gtk.Label : null;
                if (pill_lbl != null) {
                    pill_lbl.set_label (entry.selector);
                }
                if (msg_lbl != null) {
                    msg_lbl.set_label (entry.message);
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var vm_ref = new WeakObjectRef (vm);
            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-reflog-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var v = vm_ref.get_obj () as ReflogListViewModel;
                var pop = menu_ref.get_obj () as GLib.Menu;
                if (v == null || pop == null) {
                    return;
                }
                pop.remove_all ();
                if (pos >= v.rows.get_n_items ()) {
                    return;
                }
                var rr = v.rows.get_item (pos) as ReflogRow;
                if (rr == null) {
                    return;
                }
                append_safe_commit_menu (pop, rr.entry.new_oid.hex, rr.selector, v.reflog_ref);
            });
        }

        private static void append_safe_commit_menu (
            GLib.Menu pop,
            string oid_hex,
            string label,
            string reflog_target
        ) {
            var sec1 = new GLib.Menu ();
            sec1.append_item (make_menu_item ("Restore as Branch…", "repo.create_branch_at", "%s|%s".printf (oid_hex, label)));
            sec1.append_item (make_menu_item ("Check Out Detached", "repo.checkout_commit", oid_hex));
            sec1.append_item (make_menu_item ("Cherry-Pick", "repo.cherry_pick_commit", oid_hex));
            pop.append_section (null, sec1);

            var sec2 = new GLib.Menu ();
            sec2.append_item (make_menu_item ("Show Changes", "repo.show_commit", oid_hex));
            sec2.append_item (make_menu_item ("Copy Commit ID", "repo.copy_ref_name", oid_hex));
            sec2.append_item (make_menu_item ("Show Full Reflog…", "repo.show_reflog", reflog_target));
            pop.append_section (null, sec2);
        }

    }
}
