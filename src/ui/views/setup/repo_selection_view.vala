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
        public Gtk.Box? error_banner { get; private set; default = null; }
        public PresentedError? active_error { get; private set; default = null; }
        /** The main window this window was opened from; opening a repository switches it (Stage 11.6). */
        private WeakWindowRef? origin_ref = null;
        /** Set by Ctrl+double-click or "Open in New Window" just before a repository is opened. */
        public bool open_new_window_next { get; set; default = false; }
        private WeakObjectRef? open_hint_ref = null;
        private WeakObjectRef? opening_box_ref = null;
        private WeakObjectRef? opening_label_ref = null;
        private WeakObjectRef? opening_spinner_ref = null;
        private GLib.Cancellable? opening_cancellable = null;

        /** Makes `origin` the window that a chosen repository is shown in. */
        public void set_origin (Gtk.Window origin) {
            origin_ref = new WeakWindowRef (origin);
            refresh_open_hint ();
        }

        /** Shows "Opening <name>…" with a spinner and Cancel; `cancellable` is what Cancel triggers. */
        /* Shown while a start-up open is slow; `name` is the repository's folder name. */
        public void show_opening (string name, GLib.Cancellable cancellable) {
            opening_cancellable = cancellable;
            var label = opening_label_ref != null ? opening_label_ref.get_obj () as Gtk.Label : null;
            var box = opening_box_ref != null ? opening_box_ref.get_obj () as Gtk.Box : null;
            var spinner = opening_spinner_ref != null ? opening_spinner_ref.get_obj () as Gtk.Spinner : null;
            if (label != null) {
                /* TRANSLATORS: %s is the repository folder name. */
                label.set_label (_("Opening %s…").printf (name));
            }
            if (spinner != null) {
                spinner.start ();
            }
            if (box != null) {
                box.set_visible (true);
            }
        }

        /** Hides the opening state (after success, or after Cancel). */
        public void hide_opening () {
            opening_cancellable = null;
            var box = opening_box_ref != null ? opening_box_ref.get_obj () as Gtk.Box : null;
            var spinner = opening_spinner_ref != null ? opening_spinner_ref.get_obj () as Gtk.Spinner : null;
            if (spinner != null) {
                spinner.stop ();
            }
            if (box != null) {
                box.set_visible (false);
            }
        }

        private void cancel_opening () {
            var c = opening_cancellable;
            if (c != null) {
                c.cancel ();
            }
            hide_opening ();
        }

        /* The hint says what a double-click does here: this window (from a main window) or a new one. */
        private void refresh_open_hint () {
            var label = open_hint_ref != null ? open_hint_ref.get_obj () as Gtk.Label : null;
            if (label == null) {
                return;
            }
            var origin = (origin_ref != null) ? origin_ref.get_window () : null;
            if (origin != null) {
                label.set_label (_("Double-click to open in this window · Ctrl+double-click for a new window"));
                return;
            }
            var style = (view_model != null) ? view_model.services.settings.main_window_style : MainWindowStyle.STANDARD;
            string style_name;
            switch (style) {
                case MainWindowStyle.LOG: style_name = _("Log"); break;
                case MainWindowStyle.WORKING_TREE: style_name = _("Working Tree"); break;
                default: style_name = _("Standard"); break;
            }
            label.set_label (_("Double-click to open in the %s window").printf (style_name));
        }

        private class ErrorBannerBox : GLib.Object {
            public Gtk.Box box { get; private set; }
            private Gtk.Label title_lbl;
            private Gtk.Label msg_lbl;
            private Gtk.Button init_btn;
            private Gtk.Button choose_btn;
            private Gtk.Button prefs_btn;
            private Gtk.Button copy_btn;
            private Gtk.Button dismiss_btn;
            private string? failed_path = null;
            private string copy_payload = "";

            public ErrorBannerBox (Gtk.Window win, RepoSelectionViewModel vm, Gtk.Button? open_btn) {
                box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
                box.set_name ("repo_selection_error_banner");
                box.add_css_class ("sg-banner-warning");
                box.set_margin_bottom (8);
                box.set_visible (false);

                var icon = new Gtk.Image.from_icon_name ("dialog-warning-symbolic");
                icon.set_pixel_size (18);
                icon.set_valign (Gtk.Align.START);
                box.append (icon);

                var text_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
                text_col.set_hexpand (true);
                title_lbl = Widgets.make_label ("", "heading", 0.0f);
                msg_lbl = Widgets.make_label ("", "sg-secondary", 0.0f);
                msg_lbl.set_wrap (true);
                text_col.append (title_lbl);
                text_col.append (msg_lbl);
                box.append (text_col);

                var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                btn_box.set_valign (Gtk.Align.CENTER);

                init_btn = new Gtk.Button.with_label (_("Initialize…"));
                init_btn.set_name ("repo_sel_err_init_btn");
                init_btn.add_css_class ("sg-compact-btn");
                init_btn.add_css_class ("sg-primary-btn");
                btn_box.append (init_btn);

                choose_btn = new Gtk.Button.with_label (_("Choose Another…"));
                choose_btn.set_name ("repo_sel_err_choose_btn");
                choose_btn.add_css_class ("sg-compact-btn");
                btn_box.append (choose_btn);

                prefs_btn = new Gtk.Button.with_label (_("Open Preferences…"));
                prefs_btn.set_name ("repo_sel_err_prefs_btn");
                prefs_btn.add_css_class ("sg-compact-btn");
                prefs_btn.add_css_class ("sg-primary-btn");
                btn_box.append (prefs_btn);

                copy_btn = new Gtk.Button.with_label (_("Copy Details"));
                copy_btn.set_name ("repo_sel_err_copy_btn");
                copy_btn.add_css_class ("sg-compact-btn");
                btn_box.append (copy_btn);

                dismiss_btn = new Gtk.Button.with_label (_("Dismiss"));
                dismiss_btn.add_css_class ("sg-compact-btn");
                btn_box.append (dismiss_btn);

                box.append (btn_box);

                var win_ref = new WeakWindowRef (win);
                var vm_ref = new WeakObjectRef (vm);
                var ob_ref = open_btn != null ? new WeakObjectRef (open_btn) : null;
                var self_ref = new WeakObjectRef (this);

                init_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSelectionViewModel;
                    var self = self_ref.get_obj () as ErrorBannerBox;
                    if (w != null && v != null && self != null && self.failed_path != null) {
                        self.box.set_visible (false);
                        run_init_folder.begin (w, v, self.failed_path);
                    }
                });
                choose_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var v = vm_ref.get_obj () as RepoSelectionViewModel;
                    var ob = ob_ref != null ? ob_ref.get_obj () as Gtk.Button : null;
                    if (ob != null) {
                        ob.activate ();
                    } else if (w != null && v != null) {
                        prompt_open_folder (w, v);
                    }
                });
                prefs_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "prefs_window", false);
                    }
                });
                copy_btn.clicked.connect (() => {
                    var self = self_ref.get_obj () as ErrorBannerBox;
                    if (self != null) {
                        ErrorPresenter.copy_to_clipboard (self.copy_payload);
                    }
                });
                dismiss_btn.clicked.connect (() => {
                    var self = self_ref.get_obj () as ErrorBannerBox;
                    if (self != null) {
                        self.box.set_visible (false);
                    }
                });
            }

            public PresentedError show_error (string? path, GLib.Error err, string? git_version) {
                var pres = ErrorPresenter.describe (err, ErrorContext.REPO_OPEN, git_version);
                failed_path = path;
                copy_payload = pres.copy_text;
                title_lbl.set_label (pres.title);
                msg_lbl.set_label (pres.message);
                init_btn.set_visible (pres.action_kind == PresentedActionKind.INITIALIZE_REPO && path != null);
                choose_btn.set_visible (
                    pres.action_kind == PresentedActionKind.INITIALIZE_REPO
                    || pres.action_kind == PresentedActionKind.CHOOSE_ANOTHER
                );
                prefs_btn.set_visible (pres.action_kind == PresentedActionKind.OPEN_PREFERENCES);
                box.set_visible (true);
                return pres;
            }

            public void clear () {
                box.set_visible (false);
            }
        }

        protected override void configure () {
            view_model = new RepoSelectionViewModel (context.services);
            bind_widgets (this, builder, window, view_model, context.services);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /* Static: closures must not capture the view (see View). */
        private static void bind_widgets (RepoSelectionView view, Gtk.Builder builder, Gtk.Window window,
                                          RepoSelectionViewModel vm, AppServices services) {
            window.insert_action_group ("repo-selection", vm.actions);

            var add_grp_act = new GLib.SimpleAction ("add_group", null);
            var win_ref_g = new WeakWindowRef (window);
            var vm_ref_g = new WeakObjectRef (vm);
            add_grp_act.activate.connect (() => {
                var w = win_ref_g.get_window ();
                var v = vm_ref_g.get_obj () as RepoSelectionViewModel;
                if (w != null && v != null) {
                    prompt_add_group.begin (w, v);
                }
            });
            view.view_actions.add_action (add_grp_act);

            var groups_list = builder.get_object ("repo_selection_groups_list") as Gtk.ListBox;
            if (groups_list != null) {
                groups_list.bind_model (vm.groups, create_group_row);
                Widgets.select_row (groups_list, (int) vm.selected_group);
                connect_group_selection (groups_list, vm);
            }

            var repos_list = builder.get_object ("repo_selection_list") as Gtk.ListBox;
            if (repos_list != null) {
                repos_list.bind_model (vm.repositories, create_repo_row);
                connect_repo_selection (view, repos_list, vm);
                connect_repo_context_menu (view, repos_list, vm, window);
                select_current (repos_list, vm);
            }

            view.open_hint_ref = new WeakObjectRef (builder.get_object ("repo_sel_open_hint_label"));
            view.opening_box_ref = new WeakObjectRef (builder.get_object ("repo_sel_opening_box"));
            view.opening_label_ref = new WeakObjectRef (builder.get_object ("repo_sel_opening_label"));
            view.opening_spinner_ref = new WeakObjectRef (builder.get_object ("repo_sel_opening_spinner"));
            view.refresh_open_hint ();
            var cancel_open_btn = builder.get_object ("repo_sel_cancel_opening_btn") as Gtk.Button;
            if (cancel_open_btn != null) {
                var view_ref_cancel = new WeakObjectRef (view);
                cancel_open_btn.clicked.connect (() => {
                    var rv = view_ref_cancel.get_obj () as RepoSelectionView;
                    if (rv != null) {
                        rv.cancel_opening ();
                    }
                });
            }

            var search = builder.get_object ("repo_selection_search") as Gtk.SearchEntry;
            if (search != null) {
                connect_search (search, vm);
            }

            var open_btn = builder.get_object ("repo_sel_open_btn") as Gtk.Button;
            if (open_btn != null) {
                connect_open_folder (open_btn, window, vm);
            }
            var footer = builder.get_object ("repo_sel_footer_counts_label") as Gtk.Label;
            if (footer != null) {
                connect_footer_counts (footer, vm);
            }

            // Writes the setting straight through GSettings: no Apply step in this window.
            var show_chk = builder.get_object ("repo_sel_show_on_startup_check") as Gtk.CheckButton;
            if (show_chk != null) {
                vm.services.settings.bind_property ("show-repo-selection-on-startup", show_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            ErrorBannerBox? banner_box = null;
            if (open_btn != null) {
                var toolbar = open_btn.get_parent ();
                var root_box = (toolbar != null) ? (toolbar.get_parent () as Gtk.Box) : null;
                if (root_box != null) {
                    banner_box = new ErrorBannerBox (window, vm, open_btn);
                    view.error_banner = banner_box.box;
                    root_box.insert_child_after (banner_box.box, toolbar);
                }
            } else if (repos_list != null) {
                Gtk.Widget? child = repos_list;
                Gtk.Widget? anc = repos_list.get_parent ();
                while (anc != null && !(anc is Gtk.Box)) {
                    child = anc;
                    anc = anc.get_parent ();
                }
                var parent_box = anc as Gtk.Box;
                if (parent_box != null && child != null) {
                    banner_box = new ErrorBannerBox (window, vm, open_btn);
                    view.error_banner = banner_box.box;
                    parent_box.insert_child_after (banner_box.box, child.get_prev_sibling ());
                }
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

            connect_error_signals (view, vm, banner_box);
            connect_open_requested (vm, window);
        }

        private static void connect_error_signals (
            RepoSelectionView view,
            RepoSelectionViewModel vm,
            ErrorBannerBox? banner_box
        ) {
            var v_ref = new WeakObjectRef (view);
            var vm_ref = new WeakObjectRef (vm);
            var b_ref = banner_box != null ? new WeakObjectRef (banner_box) : null;
            vm.notify["environment-error"].connect (() => {
                var rsv = v_ref.get_obj () as RepoSelectionView;
                var m = vm_ref.get_obj () as RepoSelectionViewModel;
                var b = b_ref != null ? b_ref.get_obj () as ErrorBannerBox : null;
                if (rsv == null || m == null) {
                    return;
                }
                if (m.environment_error != null) {
                    var pres = (b != null)
                        ? b.show_error (null, m.environment_error, m.services.cached_git_version)
                        : ErrorPresenter.describe (m.environment_error, ErrorContext.REPO_OPEN, m.services.cached_git_version);
                    rsv.active_error = pres;
                } else {
                    rsv.active_error = null;
                    if (b != null) {
                        b.clear ();
                    }
                }
            });
            vm.open_failed.connect ((path, err) => {
                var rsv = v_ref.get_obj () as RepoSelectionView;
                var m = vm_ref.get_obj () as RepoSelectionViewModel;
                var b = b_ref != null ? b_ref.get_obj () as ErrorBannerBox : null;
                if (rsv == null || m == null) {
                    return;
                }
                rsv.active_error = (b != null)
                    ? b.show_error (path, err, m.services.cached_git_version)
                    : ErrorPresenter.describe (err, ErrorContext.REPO_OPEN, m.services.cached_git_version);
            });
            if (vm.environment_error != null) {
                view.active_error = (banner_box != null)
                    ? banner_box.show_error (null, vm.environment_error, vm.services.cached_git_version)
                    : ErrorPresenter.describe (vm.environment_error, ErrorContext.REPO_OPEN, vm.services.cached_git_version);
            }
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

        /*
         * Ctrl held on the click or Return that activates a row opens a new window (Stage 11.3).
         * The flag is read from the controllers in the capture phase, before the list sees the event.
         */
        private static void connect_repo_selection (RepoSelectionView view, Gtk.ListBox list, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var view_ref = new WeakObjectRef (view);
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

            list.row_selected.connect ((row) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (v != null && row != null) {
                    v.selected = v.repositories.get_item ((uint) row.get_index ()) as RepoRow;
                }
            });
            list.row_activated.connect ((row) => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                var rv = view_ref.get_obj () as RepoSelectionView;
                if (v != null) {
                    v.selected = v.repositories.get_item ((uint) row.get_index ()) as RepoRow;
                    if (rv != null) {
                        rv.open_new_window_next = ctrl_pending;
                    }
                    ctrl_pending = false;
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

        /* Footer counts follow the list: repositories, favourites and groups. */
        private static void connect_footer_counts (Gtk.Label label, RepoSelectionViewModel vm) {
            var label_ref = new WeakObjectRef (label);
            var vm_ref = new WeakObjectRef (vm);
            update_footer_counts (label, vm);
            vm.repositories.items_changed.connect (() => {
                var l = label_ref.get_obj () as Gtk.Label;
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (l != null && v != null) {
                    update_footer_counts (l, v);
                }
            });
        }

        private static void update_footer_counts (Gtk.Label label, RepoSelectionViewModel vm) {
            uint repos = vm.repositories.get_n_items ();
            uint favorites = 0;
            for (uint i = 0; i < repos; i++) {
                var row = vm.repositories.get_item (i) as RepoRow;
                if (row != null && row.favorite) {
                    favorites++;
                }
            }
            uint groups = vm.groups.get_n_items ();
            label.set_label ("%s · %s · %s".printf (
                ngettext ("%u repository", "%u repositories", repos).printf (repos),
                ngettext ("%u favorite (*)", "%u favorites (*)", favorites).printf (favorites),
                ngettext ("%u group", "%u groups", groups).printf (groups)
            ));
        }

        /** Repository → Open… and Ctrl+O from this window: pick a folder, add it and open it. */
        public static void prompt_open_folder (Gtk.Window window, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (_("Open Repository"));
            dialog.select_folder.begin (window, null, (o, res) => {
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
        }

        private static void connect_open_folder (Gtk.Button btn, Gtk.Window window, RepoSelectionViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                if (w != null && v != null) {
                    prompt_open_folder (w, v);
                }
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
            dialog.set_title (_("Initialize Git Repository"));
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
            dialog.set_title (_("Initialize Git Repository"));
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
                        _("Folder Is Already a Repository"),
                        _("\"%s\" is already a Git repository.\n\nOpen the existing repository instead?").printf (path),
                        _("Open Repository"),
                        _("Cancel")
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
                    _("Folder Already Inside a Repository"),
                    _("\"%s\" is already inside Git repository \"%s\".\n\nInitialize a nested repository anyway?").printf (
                        path, enclosing
                    ),
                    _("Initialize Anyway"),
                    _("Cancel")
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
                    ErrorPresenter.present_dialog (w, e, ErrorContext.USER_WRITE, vm.services.cached_git_version, "Initialize Repository");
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

        /* Right-click on a row: Open, or Open in New Window (the row is selected first by the helper). */
        private static void connect_repo_context_menu (RepoSelectionView view, Gtk.ListBox list,
                                                       RepoSelectionViewModel vm, Gtk.Window window) {
            var group = new GLib.SimpleActionGroup ();
            var vm_ref = new WeakObjectRef (vm);
            var view_ref = new WeakObjectRef (view);
            var open_act = new GLib.SimpleAction ("open", null);
            open_act.activate.connect (() => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                var rv = view_ref.get_obj () as RepoSelectionView;
                if (v != null && rv != null) {
                    rv.open_new_window_next = false;
                    v.open_selected ();
                }
            });
            group.add_action (open_act);
            var open_new_act = new GLib.SimpleAction ("open_new", null);
            open_new_act.activate.connect (() => {
                var v = vm_ref.get_obj () as RepoSelectionViewModel;
                var rv = view_ref.get_obj () as RepoSelectionView;
                if (v != null && rv != null) {
                    rv.open_new_window_next = true;
                    v.open_selected ();
                }
            });
            group.add_action (open_new_act);
            window.insert_action_group ("rsel", group);

            var menu = new GLib.Menu ();
            menu.append (_("Open"), "rsel.open");
            menu.append (_("Open in New Window"), "rsel.open_new");
            ContextMenu.attach_to_listbox (list, menu);
        }

        private static void connect_open_requested (RepoSelectionViewModel vm, Gtk.Window window) {
            var win_ref = new WeakWindowRef (window);
            var vm_weak = new WeakObjectRef (vm);
            var settings = vm.services.settings;
            vm.open_requested.connect ((path) => {
                var w = win_ref.get_window ();
                var v = vm_weak.get_obj () as RepoSelectionViewModel;
                if (w == null || v == null) {
                    return;
                }
                var view = View.for_window (w) as RepoSelectionView;
                bool new_window = (view != null) && view.open_new_window_next;
                if (view != null) {
                    view.open_new_window_next = false;
                }
                var origin = (view != null && view.origin_ref != null) ? view.origin_ref.get_window () : null;
                if (origin != null && !new_window) {
                    // Opened from a main window: that window shows the repository. This window closes
                    // only once the switch has happened, so a blocked or cancelled switch leaves it open.
                    var self_ref = new WeakWindowRef (w);
                    RepositorySwitch.request.begin (origin, GLib.File.new_for_path (path), false, (o, res) => {
                        bool switched = RepositorySwitch.request.end (res);
                        var self = self_ref.get_window ();
                        if (switched && self != null) {
                            self.close ();
                        }
                    });
                    return;
                }
                open_main_window.begin (w, v, path, settings.main_window_style.screen_id ());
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
                vm.open_failed (path, e);
            }
        }

        // ---- rows ------------------------------------------------------------------------------

        private static async void prompt_add_group (Gtk.Window window, RepoSelectionViewModel vm) {
            string? pid = vm.selected_group_id ();
            var ivm = new InputDialogViewModel (
                _("New Group"),
                pid != null ? _("Create a subgroup inside the selected group:") : _("Group name:"),
                "",
                _("Create"),
                (val) => val.strip () != "" ? null : _("Enter a group name.")
            );
            bool ok = yield InputDialogView.ask (window, ivm);
            if (ok && ivm.value.strip () != "") {
                vm.create_group (ivm.value.strip (), pid);
            }
        }

        private static Gtk.Widget create_group_row (GLib.Object obj) {
            var group = (RepoGroupRow) obj;
            var row = new Gtk.ListBoxRow ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            if (group.depth > 0) {
                box.set_margin_start (group.depth * 14);
            }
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
            if (repo.depth > 0) {
                hbox.set_margin_start (repo.depth * 24);
            }
            var star = Widgets.make_label (" ", null, 0.5f, false, null, false, 14);
            star.set_valign (Gtk.Align.CENTER);
            repo.bind_property ("favorite", star, "label", GLib.BindingFlags.SYNC_CREATE, star_text);
            hbox.append (star);

            var img = new Gtk.Image.from_icon_name (
                repo.is_submodule ? "sg-submodule-symbolic" : "sg-repo-symbolic"
            );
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
            var warn = new Gtk.Image.from_icon_name ("dialog-warning-symbolic");
            warn.set_pixel_size (14);
            warn.set_valign (Gtk.Align.CENTER);
            warn.add_css_class ("sg-warning-icon");
            repo.bind_property ("has-error", warn, "visible", GLib.BindingFlags.SYNC_CREATE);
            repo.bind_property ("error-tooltip", warn, "tooltip-text", GLib.BindingFlags.SYNC_CREATE);
            top.append (warn);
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
