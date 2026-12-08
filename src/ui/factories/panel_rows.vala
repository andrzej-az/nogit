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
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            list.bind_model (vm.repositories, (obj) => {
                return create_repo_row_widget ((RepoListRow) obj, show_branch, vm_ref, win_ref);
            });
            Widgets.select_row (list, 0);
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

        private static Gtk.Widget create_repo_row_widget (
            RepoListRow repo,
            bool show_branch,
            WeakObjectRef vm_ref,
            WeakWindowRef win_ref
        ) {
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            if (repo.is_submodule) {
                box.set_margin_start (14);
            }
            var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
            img.set_pixel_size (14);
            box.append (img);
            box.append (Widgets.make_label (repo.name));
            if (show_branch) {
                var branch = Widgets.make_label ("", "sg-muted", 0.0f, true, Pango.EllipsizeMode.END);
                repo.bind_property ("branch", branch, "label", GLib.BindingFlags.SYNC_CREATE, in_parentheses);
                box.append (branch);
            }
            if (repo.is_submodule && repo.status_badge != "" && repo.status_badge != _("In sync")) {
                string badge_css = repo.can_restore ? "sg-badge-behind" : "sg-pill-local";
                box.append (Widgets.make_pill (repo.status_badge, badge_css));
            }
            if (repo.can_restore && repo.submodule_path != null) {
                string sm_path = repo.submodule_path;
                var restore_btn = new Gtk.Button.with_label (_("Restore"));
                restore_btn.add_css_class ("sg-compact-btn");
                restore_btn.set_tooltip_text (_("Restore submodule (`git submodule update -- %s`)").printf (sm_path));
                restore_btn.clicked.connect (() => {
                    var v = vm_ref.get_obj () as RepositoriesPanelViewModel;
                    if (v != null && v.session.operations != null) {
                        v.session.operations.submodule_update.begin (sm_path, true, false);
                    }
                });
                box.append (restore_btn);
            } else if (repo.has_embedded_git_dir && repo.submodule_path != null) {
                string sm_path = repo.submodule_path;
                var absorb_btn = new Gtk.Button.with_label (_("Absorb .git…"));
                absorb_btn.add_css_class ("sg-compact-btn");
                absorb_btn.set_tooltip_text (_("Move embedded .git directory into parent .git/modules/ (`git submodule absorbgitdirs`)"));
                absorb_btn.clicked.connect (() => {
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
                box.append (absorb_btn);
            }
            row.set_child (box);
            return row;
        }

        // ---- branches panel ----------------------------------------------------------------------

        /**
         * Local branches with lane swatches; `with_checkboxes` adds the "show in graph" check
         * boxes of the Log window. The checked-out branch is selected.
         */
        private class BranchRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.CheckButton? chk { get; private set; default = null; }
            public Gtk.DrawingArea swatch { get; private set; }
            public Gtk.Label name_lbl { get; private set; }
            public Gtk.Box badge_wrap { get; private set; }
            public Gtk.Label badge_lbl { get; private set; }
            public string swatch_color { get; set; default = "#888888"; }
            public bool swatch_head { get; set; default = false; }
            public GLib.Binding? vis_binding { get; set; default = null; }
            private string? badge_css = null;

            public BranchRowSlot (bool with_checkbox) {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                if (with_checkbox) {
                    chk = new Gtk.CheckButton ();
                    box.append (chk);
                }
                swatch = new Gtk.DrawingArea ();
                AccessibilityHelper.mark_presentation (swatch);
                swatch.set_content_width (12);
                swatch.set_content_height (12);
                swatch.set_valign (Gtk.Align.CENTER);
                swatch.set_draw_func ((area, cr, w, h) => {
                    Renderers.draw_lane_swatch (cr, w, h, swatch_color, swatch_head);
                });
                box.append (swatch);

                name_lbl = Widgets.make_label ("", null, 0.0f, true, Pango.EllipsizeMode.MIDDLE);
                name_lbl.set_max_width_chars (20);
                box.append (name_lbl);

                badge_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                badge_wrap.set_valign (Gtk.Align.CENTER);
                badge_lbl = new Gtk.Label ("");
                badge_lbl.set_valign (Gtk.Align.CENTER);
                badge_lbl.set_halign (Gtk.Align.START);
                badge_wrap.append (badge_lbl);
                box.append (badge_wrap);
            }

            public void bind_branch (BranchRow br) {
                unbind ();
                swatch.set_visible (true);
                swatch_color = Renderers.GRAPH_LANE_COLORS[br.color_index % Renderers.GRAPH_LANE_COLORS.length];
                swatch_head = br.is_head;
                swatch.queue_draw ();
                name_lbl.remove_css_class ("sg-muted");
                name_lbl.set_label (br.display_name);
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
            }

            public void bind_group (BranchGroupRow grp) {
                unbind ();
                swatch.set_visible (false);
                badge_wrap.set_visible (false);
                name_lbl.add_css_class ("sg-muted");
                name_lbl.set_label (grp.label);
                box.set_tooltip_text (null);
            }

            public void bind_worktree (WorktreeRow wt) {
                unbind ();
                swatch.set_visible (false);
                name_lbl.remove_css_class ("sg-muted");
                name_lbl.set_label (wt.display_name);
                box.set_tooltip_text (wt.path != "" ? wt.path : null);
                if (wt.badge_text != "") {
                    set_badge (wt.badge_text, wt.is_agent_session ? "sg-badge-ahead" : "sg-muted");
                } else {
                    badge_wrap.set_visible (false);
                }
            }

            public void unbind () {
                if (vis_binding != null) {
                    vis_binding.unbind ();
                    vis_binding = null;
                }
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

        private class RefRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.Label name_lbl { get; private set; }
            public Gtk.Box pill_wrap { get; private set; }
            public Gtk.Label pill_lbl { get; private set; }
            private string? pill_css = null;

            public RefRowSlot () {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                name_lbl = Widgets.make_label ("", null, 0.0f, true, Pango.EllipsizeMode.END);
                box.append (name_lbl);
                pill_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                pill_wrap.set_valign (Gtk.Align.CENTER);
                pill_lbl = new Gtk.Label ("");
                pill_lbl.set_valign (Gtk.Align.CENTER);
                pill_lbl.set_halign (Gtk.Align.START);
                pill_wrap.append (pill_lbl);
                box.append (pill_wrap);
            }

            public void bind_item (GLib.Object obj, Gtk.ListItem item) {
                var tg = obj as TagGroupRow;
                if (tg != null) {
                    item.set_selectable (false);
                    name_lbl.add_css_class ("sg-secondary");
                    name_lbl.set_label (tg.label);
                    pill_wrap.set_visible (false);
                    return;
                }
                var branch = (BranchRow) obj;
                item.set_selectable (true);
                name_lbl.remove_css_class ("sg-secondary");
                name_lbl.set_label (branch.name);
                string css;
                switch (branch.git_ref.kind) {
                    case NoGit.Core.RefKind.LOCAL_BRANCH: css = "sg-pill-local"; break;
                    case NoGit.Core.RefKind.TAG: css = "sg-pill-tag"; break;
                    default: css = "sg-pill-remote"; break;
                }
                if (pill_css != null && pill_css != css) {
                    pill_lbl.remove_css_class (pill_css);
                }
                if (pill_css != css) {
                    pill_lbl.add_css_class (css);
                    pill_css = css;
                }
                pill_lbl.set_label (branch.git_ref.peeled.short_hex ());
                pill_wrap.set_visible (true);
            }
        }

        private class RecyclableRowSlot : GLib.Object {
            public Gtk.Box box { get; private set; }
            public Gtk.Label oid_lbl { get; private set; }
            public Gtk.Box ahead_wrap { get; private set; }
            public Gtk.Label ahead_lbl { get; private set; }
            public Gtk.Label subject_lbl { get; private set; }

            public RecyclableRowSlot () {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                var oid_wrap = Widgets.make_pill ("", "sg-pill-remote");
                oid_lbl = (Gtk.Label) oid_wrap.get_first_child ();
                box.append (oid_wrap);
                ahead_wrap = Widgets.make_pill ("", "sg-badge-ahead");
                ahead_lbl = (Gtk.Label) ahead_wrap.get_first_child ();
                box.append (ahead_wrap);
                subject_lbl = Widgets.make_label ("", null, 0.0f, true, Pango.EllipsizeMode.END);
                box.append (subject_lbl);
            }

            public void bind_tip (NoGit.Core.RecyclableTip tip) {
                oid_lbl.set_label (tip.commit.oid.short_hex (8));
                if (tip.commits_below > 0) {
                    ahead_lbl.set_label ("+%d".printf (tip.commits_below));
                    ahead_wrap.set_visible (true);
                } else {
                    ahead_wrap.set_visible (false);
                }
                subject_lbl.set_label (tip.commit.subject);
            }
        }

        private static Gtk.SignalListItemFactory make_branch_factory (bool with_checkboxes) {
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new BranchRowSlot (with_checkboxes);
                slot.box.set_data<Gtk.ListItem> ("nogit-list-item", item);
                slot.box.set_data<BranchRowSlot> ("nogit-branch-slot", slot);
                item.set_child (slot.box);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var w = item.get_child ();
                var slot = w != null ? w.get_data<BranchRowSlot> ("nogit-branch-slot") : null;
                var br = item.get_item () as BranchRow;
                if (slot != null && br != null) {
                    slot.bind_branch (br);
                }
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var w = item.get_child ();
                var slot = w != null ? w.get_data<BranchRowSlot> ("nogit-branch-slot") : null;
                if (slot != null) {
                    slot.unbind ();
                }
            });
            return factory;
        }

        public static void bind_local_branches (Gtk.ListView? list, BranchesPanelViewModel vm, bool with_checkboxes) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
            var sel = new Gtk.SingleSelection (vm.local_branches);
            sel.autoselect = false;
            sel.can_unselect = true;
            list.set_factory (make_branch_factory (with_checkboxes));
            list.set_model (sel);
            select_head (sel, vm);
            var sel_ref = new WeakObjectRef (sel);
            var vm_ref = new WeakObjectRef (vm);
            vm.local_branches.items_changed.connect (() => {
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (s != null && v != null) {
                    select_head (s, v);
                }
            });
            wire_branch_interactions (list, sel, vm);
        }

        /**
         * Local branches (no check boxes) followed by collapsible group rows ("origin (5)",
         * "Tags (5)") backed by a lazy Gtk.TreeListModel.
         */
        public static void bind_branches_with_groups (Gtk.ListView? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
            var parts = new GLib.ListStore (typeof (GLib.ListModel));
            parts.append (vm.local_branches);
            parts.append (vm.group_summaries);
            var flat = new Gtk.FlattenListModel (parts);
            var tree = new Gtk.TreeListModel (flat, false, false, (item) => {
                var grp = item as BranchGroupRow;
                return grp != null ? grp.children : null;
            });
            var sel = new Gtk.SingleSelection (tree);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = new Gtk.TreeExpander ();
                var slot = new BranchRowSlot (false);
                exp.set_child (slot.box);
                exp.set_data<Gtk.ListItem> ("nogit-list-item", item);
                exp.set_data<BranchRowSlot> ("nogit-branch-slot", slot);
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
                var grp = data as BranchGroupRow;
                if (grp != null) {
                    exp.set_hide_expander (false);
                    exp.set_indent_for_icon (true);
                    slot.bind_group (grp);
                } else if (data is BranchRow) {
                    exp.set_hide_expander (true);
                    exp.set_indent_for_icon (trow.get_depth () > 0);
                    slot.bind_branch ((BranchRow) data);
                } else if (data is WorktreeRow) {
                    exp.set_hide_expander (true);
                    exp.set_indent_for_icon (true);
                    slot.bind_worktree ((WorktreeRow) data);
                }
            });
            factory.unbind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var exp = item.get_child () as Gtk.TreeExpander;
                if (exp != null) {
                    var slot = exp.get_data<BranchRowSlot> ("nogit-branch-slot");
                    if (slot != null) {
                        slot.unbind ();
                    }
                    exp.set_list_row (null);
                }
            });

            list.set_factory (factory);
            list.set_model (sel);
            select_head (sel, vm);
            var sel_ref = new WeakObjectRef (sel);
            var vm_ref = new WeakObjectRef (vm);
            vm.local_branches.items_changed.connect (() => {
                var s = sel_ref.get_obj () as Gtk.SingleSelection;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (s != null && v != null) {
                    select_head (s, v);
                }
            });
            wire_branch_interactions (list, sel, vm);
        }

        private static void select_head (Gtk.SingleSelection sel, BranchesPanelViewModel vm) {
            uint idx = (uint) (vm.head_position >= 0 ? vm.head_position : 0);
            if (idx < sel.get_n_items ()) {
                sel.set_selected (idx);
            }
        }

        /** Local branches, remote branches and tags in one list, each with its commit id. */
        public static void bind_all_refs (Gtk.ListView? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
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
            var sel = new Gtk.SingleSelection (flat);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new RefRowSlot ();
                slot.box.set_data<Gtk.ListItem> ("nogit-list-item", item);
                slot.box.set_data<RefRowSlot> ("nogit-ref-slot", slot);
                item.set_child (slot.box);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var w = item.get_child ();
                var slot = w != null ? w.get_data<RefRowSlot> ("nogit-ref-slot") : null;
                var data = item.get_item ();
                if (slot != null && data != null) {
                    slot.bind_item (data, item);
                }
            });
            list.set_factory (factory);
            list.set_model (sel);
            wire_branch_interactions (list, sel, vm);
        }

        private static GLib.Object? unwrap_row_item (GLib.ListModel model, uint pos) {
            if (pos == Gtk.INVALID_LIST_POSITION || pos >= model.get_n_items ()) {
                return null;
            }
            var raw = model.get_item (pos);
            var trow = raw as Gtk.TreeListRow;
            return trow != null ? trow.get_item () : raw;
        }

        private static void wire_branch_interactions (
            Gtk.ListView list,
            GLib.ListModel model,
            BranchesPanelViewModel? branches_vm = null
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
                var wt = item as WorktreeRow;
                if (wt != null) {
                    if (!wt.is_current && wt.path != "") {
                        ((Gtk.Widget) l).activate_action_variant ("repo.open_worktree", new GLib.Variant.string (wt.path));
                    }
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
                    if (grp.remote_name == "__worktrees__") {
                        var sec = new GLib.Menu ();
                        sec.append_item (make_menu_item (_("Prune Stale Worktrees"), "repo.prune_worktrees", ""));
                        pop_menu.append_section (null, sec);
                    } else if (grp.remote_name != null && grp.remote_name != "") {
                        var sec = new GLib.Menu ();
                        sec.append_item (make_menu_item (_("Fetch"), "repo.fetch_remote", grp.remote_name));
                        sec.append_item (make_menu_item (_("Fetch with Prune"), "repo.fetch_remote_prune", grp.remote_name));
                        pop_menu.append_section (null, sec);
                    }
                    return;
                }
                var wt = item as WorktreeRow;
                if (wt != null) {
                    populate_worktree_menu (pop_menu, wt);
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

        private static void populate_worktree_menu (GLib.Menu menu, WorktreeRow wt) {
            var sec1 = new GLib.Menu ();
            if (wt.path != "") {
                sec1.append_item (make_menu_item (_("Open Worktree"), "repo.open_worktree", wt.path));
                sec1.append_item (make_menu_item (_("Reveal in File Manager"), "repo.reveal_worktree", wt.path));
            }
            menu.append_section (null, sec1);
            var sec2 = new GLib.Menu ();
            if (!wt.is_main && wt.path != "") {
                sec2.append_item (make_menu_item (_("Remove Worktree…"), "repo.remove_worktree", wt.path));
            }
            sec2.append_item (make_menu_item (_("Prune Stale Worktrees"), "repo.prune_worktrees", ""));
            menu.append_section (null, sec2);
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
                    sec1.append_item (make_menu_item (_("Switch"), br.is_head ? "repo.switch_current_branch" : "repo.switch_branch", br.name));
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
                    if (br.git_ref.symref_target == null || br.git_ref.symref_target == "") {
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

        public static void bind_stashes (Gtk.ListView? list, BranchesPanelViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
            var sel = new Gtk.SingleSelection (vm.stashes);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var lbl = Widgets.make_label ("", null, 0.0f, false, Pango.EllipsizeMode.END);
                lbl.set_data<Gtk.ListItem> ("nogit-list-item", item);
                item.set_child (lbl);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var lbl = item.get_child () as Gtk.Label;
                var stash = item.get_item () as StashRow;
                if (lbl != null && stash != null) {
                    lbl.set_label ("%s: %s".printf (stash.label, stash.message));
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var list_ref = new WeakObjectRef (list);
            var vm_ref = new WeakObjectRef (vm);
            list.activate.connect ((pos) => {
                var l = list_ref.get_obj () as Gtk.ListView;
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                if (l == null || v == null || pos >= v.stashes.get_n_items ()) {
                    return;
                }
                var sr = v.stashes.get_item (pos) as StashRow;
                if (sr != null) {
                    ((Gtk.Widget) l).activate_action_variant (
                        "repo.show_stash_changes", new GLib.Variant.string (stash_target (sr.entry))
                    );
                }
            });

            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-stash-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var v = vm_ref.get_obj () as BranchesPanelViewModel;
                var pop_menu = menu_ref.get_obj () as GLib.Menu;
                if (v == null || pop_menu == null) {
                    return;
                }
                pop_menu.remove_all ();
                if (pos >= v.stashes.get_n_items ()) {
                    return;
                }
                var sr = v.stashes.get_item (pos) as StashRow;
                if (sr == null) {
                    return;
                }
                string target = stash_target (sr.entry);
                var sec1 = new GLib.Menu ();
                sec1.append_item (make_menu_item (_("Apply"), "repo.apply_stash_index", target));
                sec1.append_item (make_menu_item (_("Pop"), "repo.pop_stash_index", target));
                sec1.append_item (make_menu_item (_("Drop…"), "repo.drop_stash_index", target));
                pop_menu.append_section (null, sec1);

                var sec2 = new GLib.Menu ();
                sec2.append_item (make_menu_item (_("Show Changes"), "repo.show_stash_changes", target));
                pop_menu.append_section (null, sec2);
            });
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

        public static void bind_recyclable_tips (Gtk.ListView? list, ReflogListViewModel vm) {
            if (list == null) {
                return;
            }
            Widgets.disable_horizontal_scroll (list);
            list.set_single_click_activate (false);
            var sel = new Gtk.SingleSelection (vm.recyclable_tips);
            sel.autoselect = false;
            sel.can_unselect = true;

            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var slot = new RecyclableRowSlot ();
                slot.box.set_data<Gtk.ListItem> ("nogit-list-item", item);
                slot.box.set_data<RecyclableRowSlot> ("nogit-recyclable-slot", slot);
                item.set_child (slot.box);
            });
            factory.bind.connect ((f, obj) => {
                var item = (Gtk.ListItem) obj;
                var box = item.get_child ();
                var slot = box != null ? box.get_data<RecyclableRowSlot> ("nogit-recyclable-slot") : null;
                var tip = item.get_item () as NoGit.Core.RecyclableTip;
                if (slot != null && tip != null) {
                    slot.bind_tip (tip);
                }
            });
            list.set_factory (factory);
            list.set_model (sel);

            var vm_ref = new WeakObjectRef (vm);
            var menu = new GLib.Menu ();
            list.set_data<GLib.Menu> ("nogit-recyclable-menu", menu);
            var menu_ref = new WeakObjectRef (menu);
            ContextMenu.attach_to_listview (list, menu, (pos) => {
                var v = vm_ref.get_obj () as ReflogListViewModel;
                var pop = menu_ref.get_obj () as GLib.Menu;
                if (v == null || pop == null) {
                    return;
                }
                pop.remove_all ();
                if (pos >= v.recyclable_tips.get_n_items ()) {
                    return;
                }
                var tip = v.recyclable_tips.get_item (pos) as NoGit.Core.RecyclableTip;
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

        private static bool in_parentheses (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_string (text != null && text != "" ? "(%s)".printf (text) : "");
            return true;
        }
    }
}
