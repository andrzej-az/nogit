using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Repository selection: groups with counts, favourites and the repository list, bound to a
     * RepoSelectionViewModel over the registry. Opening a repository builds its main window
     * (Standard / Log / Working Tree, as chosen in the welcome wizard) and closes this one.
     */
    public class RepoSelectionView : View {
        public RepoSelectionViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new RepoSelectionViewModel (context.services);
            bind_widgets (builder, window, view_model, context.services);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /* Static: closures must not capture the view (see View). */
        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window,
                                          RepoSelectionViewModel vm, AppServices services) {
            window.insert_action_group ("repo-selection", vm.actions);

            var groups_list = builder.get_object ("repo_selection_groups_list") as Gtk.ListBox;
            if (groups_list != null) {
                groups_list.bind_model (vm.groups, create_group_row);
                Widgets.select_row (groups_list, (int) vm.selected_group);
                connect_group_selection (groups_list, vm);
            }

            var repos_list = builder.get_object ("repo_selection_list") as Gtk.ListBox;
            if (repos_list != null) {
                repos_list.bind_model (vm.repositories, create_repo_row);
                connect_repo_selection (repos_list, vm);
                select_current (repos_list, vm);
            }

            var search = builder.get_object ("repo_selection_search") as Gtk.SearchEntry;
            if (search != null) {
                connect_search (search, vm);
            }

            var open_btn = builder.get_object ("repo_sel_open_btn") as Gtk.Button;
            if (open_btn != null) {
                connect_open_folder (open_btn, window, vm);
            }
            var clone_btn = builder.get_object ("repo_sel_clone_btn") as Gtk.Button;
            if (clone_btn != null) {
                vm.bind_property ("can-clone", clone_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                var win_ref = new WeakWindowRef (window);
                clone_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "clone_wizard", true);
                    }
                });
            }
            var init_btn = builder.get_object ("repo_sel_init_btn") as Gtk.Button;
            if (init_btn != null) {
                vm.bind_property ("can-init", init_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                connect_init_folder (init_btn, window, vm);
            }

            connect_open_requested (vm, window);
        }

        private static void connect_group_selection (Gtk.ListBox list, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            list.row_selected.connect ((row) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (v != null && row != null) {
                    v.selected_group = (uint) row.get_index ();
                }
            });
        }

        private static void connect_repo_selection (Gtk.ListBox list, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            list.row_selected.connect ((row) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (v != null && row != null) {
                    v.selected = v.repositories.get_item ((uint) row.get_index ()) as RepoRow;
                }
            });
            list.row_activated.connect ((row) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (v != null) {
                    v.selected = v.repositories.get_item ((uint) row.get_index ()) as RepoRow;
                    v.open_selected ();
                }
            });
            var list_ref = new WeakObjectRef (list);
            vm.repositories.items_changed.connect (() => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (l != null && v != null) {
                    select_current (l, v);
                }
            });
        }

        private static void select_current (Gtk.ListBox list, RepoSelectionViewModel vm) {
            uint pos = 0;
            if (vm.selected != null && vm.repositories.find (vm.selected, out pos)) {
                Widgets.select_row (list, (int) pos);
            }
        }

        private static void connect_search (Gtk.SearchEntry search, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            search.search_changed.connect ((entry) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (v != null) {
                    v.filter_text = entry.get_text ();
                }
            });
        }

        /* "Open…": pick a folder, add it to the registry and open it. */
        private static void connect_open_folder (Gtk.Button btn, Gtk.Window window, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            btn.clicked.connect (() => {
                var dialog = new Gtk.FileDialog ();
                dialog.set_title ("Open Repository");
                dialog.select_folder.begin (win_ref.get_window (), null, (o, res) => {
                    try {
                        var folder = dialog.select_folder.end (res);
                        var v = vm_ref.get_obj () as RepoSelectionViewModel;
                        if (folder != null && v != null) {
                            add_and_open.begin (v, folder.get_path ());
                        }
                    } catch (GLib.Error e) {
                        // dismissed
                    }
                });
            });
        }

        private static void connect_init_folder (Gtk.Button btn, Gtk.Window window, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (w != null && v != null) {
                    prompt_init (w, v);
                }
            });
        }

        public static void prompt_init (Gtk.Window window, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            var dialog = new Gtk.FileDialog ();
            dialog.set_title ("Initialize Git Repository");
            dialog.select_folder.begin (window, null, (o, res) => {
                try {
                    var folder = dialog.select_folder.end (res);
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSelectionViewModel;
                    string? path = (folder != null) ? folder.get_path () : null;
                    if (w != null && v != null && path != null) {
                        run_init_folder.begin (w, v, path);
                    }
                } catch (GLib.Error e) {
                    // dismissed
                }
            });
        }

        /** Opens Clone Wizard from `app.repo_clone`. */
        public static void open_clone_from_app (Gtk.Window? active_window, AppServices services) {
            if (active_window != null && View.for_window (active_window) != null) {
                View.open_from (active_window, "clone_wizard", true);
                return;
            }
            if (View.default_navigator != null) {
                try {
                    var app = (active_window != null) ? active_window.get_application () : null;
                    var win = View.default_navigator.build_window_for ("clone_wizard", app, null);
                    if (active_window != null) {
                        win.set_transient_for (active_window);
                        win.set_modal (true);
                    }
                    win.present ();
                } catch (GLib.Error e) {
                    GLib.warning ("Failed to open clone wizard: %s", e.message);
                }
            }
        }

        /** Opens folder chooser for Init from `app.repo_init`. */
        public static void open_init_from_app (Gtk.Window? active_window, AppServices services) {
            var sel_view = (active_window != null) ? (View.for_window (active_window) as RepoSelectionView) : null;
            if (sel_view != null && sel_view.view_model != null) {
                prompt_init (active_window, sel_view.view_model);
                return;
            }
            if (active_window == null) {
                return;
            }
            var win_ref = new WeakWindowRef (active_window);
            var svc_ref = new WeakObjectRef (services);
            var dialog = new Gtk.FileDialog ();
            dialog.set_title ("Initialize Git Repository");
            dialog.select_folder.begin (active_window, null, (o, res) => {
                try {
                    var folder = dialog.select_folder.end (res);
                    var w = win_ref.get_window ();
                    var s = svc_ref.get_obj () as AppServices;
                    string? path = (folder != null) ? folder.get_path () : null;
                    if (w != null && s != null && path != null) {
                        run_init_from_services.begin (w, s, path);
                    }
                } catch (GLib.Error e) {
                    // dismissed
                }
            });
        }

        private static async void run_init_from_services (Gtk.Window window, AppServices services, string path) {
            var vm = new RepoSelectionViewModel (services);
            var win_ref = new WeakWindowRef (window);
            bool ok = yield run_init_folder (window, vm, path, null, false);
            var w = win_ref.get_window ();
            if (ok && w != null) {
                yield open_main_window (w, vm, path, services.settings.main_window_style.screen_id ());
            }
            vm.dispose_vm ();
        }

        /**
         * Checks whether {@link path} is already inside a Git repository (requiring confirmation
         * for nested init), initializes it via {@link RepoSelectionViewModel.init_repository}, and
         * requests opening it when {@link open_when_done} is true.
         */
        public static async bool run_init_folder (
            Gtk.Window window,
            RepoSelectionViewModel vm,
            string path,
            string? initial_branch = null,
            bool open_when_done = true
        ) {
            var win_ref = new WeakWindowRef (window);
            string? enclosing = yield vm.check_inside_repository (path);
            bool allow_nested = false;
            if (enclosing != null) {
                var w = win_ref.get_window ();
                if (w == null) {
                    return false;
                }
                if (RepoSelectionViewModel.is_same_path (enclosing, path)) {
                    bool open_existing = yield Confirm.ask (
                        w,
                        "Folder Is Already a Repository",
                        "\"%s\" is already a Git repository.\n\nOpen the existing repository instead?".printf (path),
                        "Open Repository",
                        "Cancel"
                    );
                    if (!open_existing) {
                        return false;
                    }
                    if (open_when_done) {
                        yield add_and_open (vm, path);
                    } else {
                        yield vm.add_existing (path);
                    }
                    return true;
                }
                bool confirmed = yield Confirm.ask (
                    w,
                    "Folder Already Inside a Repository",
                    "\"%s\" is already inside Git repository \"%s\".\n\nInitialize a nested repository anyway?".printf (
                        path, enclosing
                    ),
                    "Initialize Anyway",
                    "Cancel"
                );
                if (!confirmed) {
                    return false;
                }
                allow_nested = true;
            }
            try {
                var row = yield vm.init_repository (path, initial_branch, allow_nested);
                if (open_when_done && row != null) {
                    vm.selected = row;
                    vm.open_selected ();
                }
                return true;
            } catch (GLib.Error e) {
                var w = win_ref.get_window ();
                if (w != null) {
                    yield Confirm.inform (w, "Could Not Initialize Repository", e.message);
                }
                return false;
            }
        }

        private static async void add_and_open (RepoSelectionViewModel vm, string path) {
            var row = yield vm.add_existing (path);
            if (row != null) {
                vm.selected = row;
                vm.open_selected ();
            }
        }

        private static void connect_open_requested (RepoSelectionViewModel vm, Gtk.Window window) {
            var win_ref = new WeakWindowRef (window);
            var vm_weak = new WeakObjectRef (vm);
            var settings = vm.services.settings;
            vm.open_requested.connect ((path) => {
                var w = win_ref.get_window ();
                var v = vm_weak.get_obj () as RepoSelectionViewModel;
                if (w != null && v != null) {
                    open_main_window.begin (w, v, path, settings.main_window_style.screen_id ());
                }
            });
        }

        private static async void open_main_window (Gtk.Window from, RepoSelectionViewModel vm,
                                                    string path, string screen_id) {
            var view = View.for_window (from);
            ScreenNavigator? nav = (view != null && view.navigator != null) ? view.navigator : View.default_navigator;
            if (nav == null) {
                return;
            }
            var from_ref = new WeakWindowRef (from);
            try {
                var win = yield nav.open_repository_window (screen_id, GLib.File.new_for_path (path), from.get_application ());
                win.present ();
                var f = from_ref.get_window ();
                if (f != null) {
                    f.close ();
                }
            } catch (GLib.Error e) {
                vm.report_error (e.message);
            }
        }

        // ---- rows ------------------------------------------------------------------------------

        private static Gtk.Widget create_group_row (GLib.Object obj) {
            var group = (RepoGroupRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            switch (group.kind) {
                case RepoGroupKind.FAVORITES:
                    box.append (Widgets.make_label ("*", "sg-secondary"));
                    break;
                default:
                    var img = new Gtk.Image.from_icon_name (
                        group.kind == RepoGroupKind.ALL ? "sg-repo-symbolic" : "sg-folder-symbolic"
                    );
                    img.set_pixel_size (14);
                    box.append (img);
                    break;
            }
            box.append (Widgets.make_label (group.name, null, 0.0f, true, Pango.EllipsizeMode.END));
            var count = Widgets.make_label ("", "sg-muted");
            group.bind_property ("count", count, "label", GLib.BindingFlags.SYNC_CREATE, uint_to_text);
            box.append (count);
            row.set_child (box);
            return row;
        }

        private static Gtk.Widget create_repo_row (GLib.Object obj) {
            var repo = (RepoRow) obj;
            var row = new Gtk.ListBoxRow ();
            if (repo.position % 2 == 1) {
                row.add_css_class ("sg-row-alt");
            }
            var hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            var star = Widgets.make_label (" ", null, 0.5f, false, null, false, 14);
            star.set_valign (Gtk.Align.CENTER);
            repo.bind_property ("favorite", star, "label", GLib.BindingFlags.SYNC_CREATE, star_text);
            hbox.append (star);

            var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
            img.set_pixel_size (16);
            img.set_valign (Gtk.Align.CENTER);
            hbox.append (img);

            var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            col.set_hexpand (true);
            var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            top.append (Widgets.make_label (repo.name, null, 0.0f, false, Pango.EllipsizeMode.END));
            if (repo.group_name != "") {
                top.append (Widgets.make_pill (repo.group_name, "sg-pill-remote"));
            }
            var branch_pill = Widgets.make_pill (repo.branch, "sg-pill-local");
            var branch_lbl = (Gtk.Label) branch_pill.get_first_child ();
            repo.bind_property ("branch", branch_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            repo.bind_property ("branch", branch_pill, "visible", GLib.BindingFlags.SYNC_CREATE, non_empty);
            top.append (branch_pill);
            var badge = Widgets.make_pill (repo.ahead_behind, "sg-badge-ahead");
            var badge_lbl = (Gtk.Label) badge.get_first_child ();
            repo.bind_property ("ahead-behind", badge_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            repo.bind_property ("ahead-behind", badge, "visible", GLib.BindingFlags.SYNC_CREATE, non_empty);
            top.append (badge);
            col.append (top);

            var detail = Widgets.make_label ("", "sg-muted", 0.0f, false, Pango.EllipsizeMode.END);
            repo.bind_property ("summary", detail, "label", GLib.BindingFlags.SYNC_CREATE, (b, src, ref dst) => {
                var r = (RepoRow) b.source;
                string summary = src.get_string ();
                dst.set_string (summary != "" ? "%s · %s".printf (r.display_path, summary) : r.display_path);
                return true;
            });
            col.append (detail);
            hbox.append (col);
            row.set_child (hbox);
            return row;
        }

        private static bool uint_to_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            dst.set_string (src.get_uint ().to_string ());
            return true;
        }

        private static bool star_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            dst.set_string (src.get_boolean () ? "*" : " ");
            return true;
        }

        private static bool non_empty (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_boolean (text != null && text != "");
            return true;
        }
    }
}
