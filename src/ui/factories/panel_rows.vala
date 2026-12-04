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
            var parts = new GLib.ListStore (typeof (GLib.ListModel));
            parts.append (vm.local_branches);
            parts.append (vm.group_summaries);
            list.bind_model (new Gtk.FlattenListModel (parts), create_branch_or_group_row);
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
            var parts = new GLib.ListStore (typeof (GLib.ListModel));
            parts.append (vm.local_branches);
            parts.append (vm.remote_branches);
            parts.append (vm.tags);
            list.bind_model (new Gtk.FlattenListModel (parts), create_ref_row);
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
            list.bind_model (vm.stashes, create_stash_row);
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
