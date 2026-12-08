using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Binds the shared side panels (repositories, branches) of repository windows to their view
     * models. Static, and closures hold widgets and view models weakly (see View).
     */
    public class PanelRows : GLib.Object {

        // ---- repositories panel ------------------------------------------------------------------

        public static void bind_repositories (Gtk.ListBox? list, RepositoriesPanelViewModel vm,
                                              Gtk.Window window, string screen_id, bool show_branch = true) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.bind_model (vm.repositories, show_branch ? (Gtk.ListBoxCreateWidgetFunc) create_repo_row
                                                          : (Gtk.ListBoxCreateWidgetFunc) create_repo_row_plain);
            Widgets.select_row (list, 0);
            var vm_ref = new WeakObjectRef (vm);
            list.row_activated.connect ((row) => {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null) {
                    v.activate ((uint) row.get_index ());
                }
            });
            var list_ref = new WeakObjectRef (list);
            vm.repositories.items_changed.connect (() => {
                Widgets.select_row (list_ref.get_obj () as Gtk.ListBox, 0);
            });
            connect_open_repository (vm, window, screen_id);
        }

        /* Another repository of the panel opens in a new window of the same kind. */
        private static void connect_open_repository (RepositoriesPanelViewModel vm, Gtk.Window window, string screen_id) {
            var win_ref = new WeakWindowRef (window);
            var vm_ref = new WeakObjectRef (vm);
            vm.open_requested.connect ((path) => {
                var w = win_ref.get_window ();
                if (w != null) {
                    open_repository_window.begin (w, vm_ref, path, screen_id);
                }
            });
        }

        private static async void open_repository_window (Gtk.Window from, WeakObjectRef vm_ref,
                                                          string path, string screen_id) {
            var view = View.for_window (from);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            if (nav == null) {
                return;
            }
            try {
                var win = yield nav.open_repository_window (screen_id, GLib.File.new_for_path (path), from.get_application ());
                win.present ();
            } catch (GLib.Error e) {
                var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                if (v != null) {
                    v.report_error (e.message);
                }
            }
        }

        private static Gtk.Widget create_repo_row_plain (GLib.Object obj) {
            var repo = (RepoListRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
            img.set_pixel_size (14);
            box.append (img);
            box.append (Widgets.make_label (repo.name));
            row.set_child (box);
            return row;
        }

        private static Gtk.Widget create_repo_row (GLib.Object obj) {
            var repo = (RepoListRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
            img.set_pixel_size (14);
            box.append (img);
            box.append (Widgets.make_label (repo.name));
            var branch = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.END);
            repo.bind_property ("branch", branch, "label", GLib.BindingFlags.SYNC_CREATE, in_parentheses);
            box.append (branch);
            row.set_child (box);
            return row;
        }

        // ---- branches panel ----------------------------------------------------------------------

        /**
         * Local branches with lane swatches; `with_checkboxes` adds the "show in graph" check
         * boxes of the Log window. The checked-out branch is selected.
         */
        public static void bind_local_branches (Gtk.ListBox? list, BranchesPanelViewModel vm, bool with_checkboxes) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_activate_on_single_click (false);
            list.bind_model (vm.local_branches, with_checkboxes ? (Gtk.ListBoxCreateWidgetFunc) create_checked_branch_row
                                                                : (Gtk.ListBoxCreateWidgetFunc) create_branch_row);
            select_head (list, vm);
            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            vm.local_branches.items_changed.connect (() => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (l != null && v != null) {
                    select_head (l, v);
                }
            });
            wire_branch_interactions (list, vm.local_branches, vm);
        }

        /**
         * Local branches (no check boxes) followed by collapsed group rows ("origin (5)",
         * "Tags (5)"), as in the Working Tree window.
         */
        public static void bind_branches_with_groups (Gtk.ListBox? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_activate_on_single_click (false);
            var parts = new GLib.ListStore (typeof (GLib.ListModel));
            parts.append (vm.local_branches);
            parts.append (vm.group_summaries);
            var flat = new Gtk.FlattenListModel (parts);
            list.bind_model (flat, create_branch_or_group_row);
            select_head (list, vm);
            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            vm.local_branches.items_changed.connect (() => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (l != null && v != null) {
                    select_head (l, v);
                }
            });
            wire_branch_interactions (list, flat, vm);
        }

        private static Gtk.Widget create_branch_or_group_row (GLib.Object obj) {
            var group = obj as BranchGroupRow;
            if (group == null) {
                return make_branch_row ((BranchRow) obj, false);
            }
            var row = new Gtk.ListBoxRow ();
            row.set_child (Widgets.make_label (group.label, "sg-muted", 0.0f, true, Pango.EllipsizeMode.END));
            return row;
        }

        private static void select_head (Gtk.ListBox list, BranchesPanelViewModel vm) {
            Widgets.select_row (list, vm.head_position >= 0 ? vm.head_position : 0);
        }

        private static Gtk.Widget create_checked_branch_row (GLib.Object obj) {
            return make_branch_row ((BranchRow) obj, true);
        }

        private static Gtk.Widget create_branch_row (GLib.Object obj) {
            return make_branch_row ((BranchRow) obj, false);
        }

        public static Gtk.ListBoxRow make_branch_row (BranchRow branch, bool with_checkbox) {
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            if (with_checkbox) {
                var chk = new Gtk.CheckButton ();
                branch.bind_property ("visible-in-graph", chk, "active",
                                      GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                box.append (chk);
            }
            string color = Renderers.GRAPH_LANE_COLORS[branch.color_index % Renderers.GRAPH_LANE_COLORS.length];
            box.append (Widgets.make_lane_swatch (color, branch.is_head));

            var lbl = Widgets.make_label (branch.display_name, null, 0.0f, true, Pango.EllipsizeMode.MIDDLE);
            lbl.set_max_width_chars (20);
            box.append (lbl);

            if (branch.ahead_behind != "") {
                box.append (Widgets.make_pill (branch.ahead_behind, "sg-badge-ahead"));
            } else if (branch.tracking_text != "") {
                box.append (Widgets.make_label (branch.tracking_text, "sg-muted", 1.0f));
            }
            row.set_child (box);
            return row;
        }

        /** Local branches, remote branches and tags in one list, each with its commit id. */
        public static void bind_all_refs (Gtk.ListBox? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_activate_on_single_click (false);
            var parts = new GLib.ListStore (typeof (GLib.ListModel));
            parts.append (vm.local_branches);
            parts.append (vm.remote_branches);
            parts.append (vm.tag_grouping_enabled ? (GLib.ListModel) vm.grouped_tag_rows : (GLib.ListModel) vm.tags);
            var parts_ref = new WeakObjectRef (parts);
            var vm_ref = new WeakObjectRef (vm);
            vm.notify["tag-grouping-enabled"].connect (() => {
                var p = parts_ref.get_obj () as GLib.ListStore;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (p != null && v != null && p.get_n_items () == 3) {
                    GLib.ListModel target = v.tag_grouping_enabled
                        ? (GLib.ListModel) v.grouped_tag_rows
                        : (GLib.ListModel) v.tags;
                    GLib.Object[] repl = { target };
                    p.splice (2, 1, repl);
                }
            });
            var flat = new Gtk.FlattenListModel (parts);
            list.bind_model (flat, (item) => {
                if (item is TagGroupRow) {
                    var tg = item as TagGroupRow;
                    var row = new Gtk.ListBoxRow ();
                    row.set_selectable (false);
                    var lbl = new Gtk.Label (tg.label);
                    lbl.set_xalign (0);
                    lbl.add_css_class ("sg-secondary");
                    row.set_child (lbl);
                    return row;
                }
                return create_ref_row (item);
            });
            wire_branch_interactions (list, flat, vm);
        }

        private static void wire_branch_interactions (
            Gtk.ListBox list,
            GLib.ListModel model,
            BranchesPanelViewModel? branches_vm = null
        ) {
            var list_ref = new WeakObjectRef (list);
            var model_ref = new WeakObjectRef (model);
            var bvm_ref = (branches_vm != null) ? new WeakObjectRef (branches_vm) : null;
            list.row_activated.connect ((row) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var m = model_ref.get_obj () as GLib.ListModel;
                if (l == null || m == null || row == null) {
                    return;
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= m.get_n_items ()) {
                    return;
                }
                var br = m.get_item ((uint) idx) as BranchRow;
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
            ContextMenu.attach_with_hook (list, menu, (_x, y) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var m = model_ref.get_obj () as GLib.ListModel;
                var pop_menu = menu_ref.get_obj () as GLib.Menu;
                if (l == null || m == null || pop_menu == null) {
                    return;
                }
                pop_menu.remove_all ();
                var row = l.get_row_at_y ((int) y);
                if (row == null) {
                    return;
                }
                if (!row.is_selected ()) {
                    l.select_row (row);
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= m.get_n_items ()) {
                    return;
                }
                var item = m.get_item ((uint) idx);
                var grp = item as BranchGroupRow;
                if (grp != null) {
                    if (grp.remote_name != null && grp.remote_name != "") {
                        var sec = new GLib.Menu ();
                        sec.append_item (make_menu_item ("Fetch", "repo.fetch_remote", grp.remote_name));
                        sec.append_item (make_menu_item ("Fetch with Prune", "repo.fetch_remote_prune", grp.remote_name));
                        pop_menu.append_section (null, sec);
                    }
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
            });
        }

        private static GLib.MenuItem make_menu_item (string label, string action, string target) {
            var item = new GLib.MenuItem (label, null);
            item.set_action_and_target_value (action, new GLib.Variant.string (target));
            return item;
        }

        private static void populate_branch_menu (GLib.Menu menu, BranchRow br, string? head_branch = null) {
            string at_target = "%s|%s".printf (br.git_ref.peeled.hex, br.name);
            string head_label = (head_branch != null && head_branch != "") ? head_branch : "HEAD";
            var sec1 = new GLib.Menu ();
            var sec2 = new GLib.Menu ();
            var sec3 = new GLib.Menu ();

            switch (br.git_ref.kind) {
                case NoGit.Core.RefKind.LOCAL_BRANCH:
                    sec1.append_item (make_menu_item ("Switch", br.is_head ? "repo.switch_current_branch" : "repo.switch_branch", br.name));
                    if (br.is_head) {
                        sec1.append_item (make_menu_item ("Interactive Rebase…", "repo.interactive_rebase", ""));
                    } else {
                        sec1.append_item (make_menu_item ("Merge into %s…".printf (head_label), "repo.merge_branch", br.name));
                        if (head_branch != null && head_branch != "") {
                            sec1.append_item (make_menu_item ("Rebase %s onto this…".printf (head_branch), "repo.rebase_onto", br.name));
                            sec1.append_item (make_menu_item ("Interactive Rebase Onto This…", "repo.interactive_rebase_branch", br.name));
                        }
                    }
                    sec1.append_item (make_menu_item ("Create Branch Here…", "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item ("Create Tag Here…", "repo.create_tag_at", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item ("Show Reflog…", "repo.show_reflog", br.full_name));
                    sec2.append_item (make_menu_item ("Rename…", "repo.rename_branch", br.name));
                    sec2.append_item (make_menu_item ("Delete…", br.is_head ? "repo.delete_current_branch" : "repo.delete_branch", br.name));
                    sec3.append_item (make_menu_item ("Copy Name", "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                case NoGit.Core.RefKind.REMOTE_BRANCH:
                    sec1.append_item (make_menu_item ("Switch / Create Local Branch…", "repo.switch_remote", br.name));
                    if (br.git_ref.symref_target == null || br.git_ref.symref_target == "") {
                        sec1.append_item (make_menu_item ("Merge into %s…".printf (head_label), "repo.merge_branch", br.name));
                        if (head_branch != null && head_branch != "") {
                            sec1.append_item (make_menu_item ("Rebase %s onto this…".printf (head_branch), "repo.rebase_onto", br.name));
                        }
                    }
                    sec1.append_item (make_menu_item ("Create Branch Here…", "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item ("Create Tag Here…", "repo.create_tag_at", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item ("Show Reflog…", "repo.show_reflog", br.full_name));
                    if (br.git_ref.symref_target != null && br.git_ref.symref_target != "") {
                        sec2.append_item (make_menu_item ("Delete…", "repo.delete_remote_head_branch", br.name));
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
                        var del_item = new GLib.MenuItem ("Delete…", null);
                        del_item.set_action_and_target_value (
                            "repo.delete_remote_branch",
                            new GLib.Variant ("(ss)", r_rem, r_br)
                        );
                        sec2.append_item (del_item);
                    }
                    sec3.append_item (make_menu_item ("Copy Name", "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                case NoGit.Core.RefKind.TAG:
                    sec1.append_item (make_menu_item ("Check Out…", "repo.checkout_commit", br.git_ref.peeled.hex));
                    sec1.append_item (make_menu_item ("Create Branch Here…", "repo.create_branch_at", at_target));
                    sec1.append_item (make_menu_item ("Push Tag", "repo.push_tag", br.name));
                    sec2.append_item (make_menu_item ("Delete Tag…", "repo.delete_tag", br.name));
                    sec2.append_item (make_menu_item ("Delete on Remote…", "repo.delete_remote_tag", br.name));
                    sec3.append_item (make_menu_item ("Copy Name", "repo.copy_ref_name", br.name));
                    menu.append_section (null, sec1);
                    menu.append_section (null, sec2);
                    menu.append_section (null, sec3);
                    break;
                default:
                    break;
            }
        }

        private static Gtk.Widget create_ref_row (GLib.Object obj) {
            var branch = (BranchRow) obj;
            string css;
            switch (branch.git_ref.kind) {
                case NoGit.Core.RefKind.LOCAL_BRANCH: css = "sg-pill-local"; break;
                case NoGit.Core.RefKind.TAG: css = "sg-pill-tag"; break;
                default: css = "sg-pill-remote"; break;
            }
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.append (Widgets.make_label (branch.name, null, 0.0f, true, Pango.EllipsizeMode.END));
            box.append (Widgets.make_pill (branch.git_ref.peeled.short_hex (), css));
            row.set_child (box);
            return row;
        }

        public static void bind_stashes (Gtk.ListBox? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_activate_on_single_click (false);
            list.bind_model (vm.stashes, create_stash_row);
            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            list.row_activated.connect ((row) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (l == null || v == null || row == null) {
                    return;
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= v.stashes.get_n_items ()) {
                    return;
                }
                var sr = v.stashes.get_item ((uint) idx) as StashRow;
                if (sr != null) {
                    ((Gtk.Widget) l).activate_action_variant (
                        "repo.show_stash_changes", new GLib.Variant.string (stash_target (sr.entry))
                    );
                }
            });

            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-stash-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_with_hook (list, menu, (_x, y) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                var pop_menu = menu_ref.get_obj () as GLib.Menu;
                if (l == null || v == null || pop_menu == null) {
                    return;
                }
                pop_menu.remove_all ();
                var row = l.get_row_at_y ((int) y);
                if (row == null) {
                    return;
                }
                if (!row.is_selected ()) {
                    l.select_row (row);
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= v.stashes.get_n_items ()) {
                    return;
                }
                var sr = v.stashes.get_item ((uint) idx) as StashRow;
                if (sr == null) {
                    return;
                }
                string target = stash_target (sr.entry);
                var sec1 = new GLib.Menu ();
                sec1.append_item (make_menu_item ("Apply", "repo.apply_stash_index", target));
                sec1.append_item (make_menu_item ("Pop", "repo.pop_stash_index", target));
                sec1.append_item (make_menu_item ("Drop…", "repo.drop_stash_index", target));
                pop_menu.append_section (null, sec1);

                var sec2 = new GLib.Menu ();
                sec2.append_item (make_menu_item ("Show Changes", "repo.show_stash_changes", target));
                pop_menu.append_section (null, sec2);
            });
        }

        private static string stash_target (NoGit.Core.StashEntry entry) {
            return "%d|%s".printf (entry.index, entry.oid.hex);
        }

        private static Gtk.Widget create_stash_row (GLib.Object obj) {
            var stash = (StashRow) obj;
            var row = new Gtk.ListBoxRow ();
            row.set_child (Widgets.make_label ("%s: %s".printf (stash.label, stash.message), null, 0.0f, false,
                                               Pango.EllipsizeMode.END));
            return row;
        }

        public static void bind_reflog (Gtk.ListBox? list, ReflogListViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.bind_model (vm.rows, create_reflog_row);

            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-reflog-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_with_hook (list, menu, (_x, y) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as ReflogListViewModel;
                var pop = menu_ref.get_obj () as GLib.Menu;
                if (l == null || v == null || pop == null) {
                    return;
                }
                pop.remove_all ();
                var row = l.get_row_at_y ((int) y);
                if (row == null) {
                    return;
                }
                if (!row.is_selected ()) {
                    l.select_row (row);
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= v.rows.get_n_items ()) {
                    return;
                }
                var rr = v.rows.get_item ((uint) idx) as ReflogRow;
                if (rr == null) {
                    return;
                }
                append_safe_commit_menu (pop, rr.entry.new_oid.hex, rr.selector, v.reflog_ref);
            });
        }

        public static void bind_recyclable_tips (Gtk.ListBox? list, ReflogListViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.bind_model (vm.recyclable_tips, create_recyclable_tip_row);

            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-recyclable-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_with_hook (list, menu, (_x, y) => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as ReflogListViewModel;
                var pop = menu_ref.get_obj () as GLib.Menu;
                if (l == null || v == null || pop == null) {
                    return;
                }
                pop.remove_all ();
                var row = l.get_row_at_y ((int) y);
                if (row == null) {
                    return;
                }
                if (!row.is_selected ()) {
                    l.select_row (row);
                }
                int idx = row.get_index ();
                if (idx < 0 || (uint) idx >= v.recyclable_tips.get_n_items ()) {
                    return;
                }
                var tip = v.recyclable_tips.get_item ((uint) idx) as NoGit.Core.RecyclableTip;
                if (tip == null) {
                    return;
                }
                append_safe_commit_menu (
                    pop,
                    tip.commit.oid.hex,
                    tip.reflog_selector ?? tip.commit.oid.short_hex (8),
                    v.reflog_ref
                );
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

        private static Gtk.Widget create_recyclable_tip_row (GLib.Object obj) {
            var tip = (NoGit.Core.RecyclableTip) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.append (Widgets.make_pill (tip.commit.oid.short_hex (8), "sg-pill-remote"));
            if (tip.commits_below > 0) {
                box.append (Widgets.make_pill ("+%d".printf (tip.commits_below), "sg-badge-ahead"));
            }
            box.append (Widgets.make_label (tip.commit.subject, null, 0.0f, true, Pango.EllipsizeMode.END));
            row.set_child (box);
            return row;
        }

        private static Gtk.Widget create_reflog_row (GLib.Object obj) {
            var entry = (ReflogRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.append (Widgets.make_pill (entry.selector, "sg-pill-remote"));
            box.append (Widgets.make_label (entry.message, null, 0.0f, true, Pango.EllipsizeMode.END));
            row.set_child (box);
            return row;
        }

        private static bool in_parentheses (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_string (text != null && text != "" ? "(%s)".printf (text) : "");
            return true;
        }
    }
}
