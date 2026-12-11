using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Clone Wizard view (`dialogs_workflow.ui#dialog_clone_wizard`, screen `clone_wizard`) bound
     * to {@link CloneViewModel}. Supports URL cloning, target directory validation & Browse,
     * branch/depth/submodule/fetch-all/credential-helper options, progress page with cancellation,
     * and opening the newly cloned repository in the user's configured main window style.
     */
    public class CloneDialogView : View {
        public CloneViewModel? view_model { get; private set; }

        protected override void configure () {
            AppServices? svc = (context != null) ? context.services : null;
            if (svc != null) {
                view_model = new CloneViewModel (svc);
            }
            bind_widgets (builder, window, view_model, navigator);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind_widgets (
            Gtk.Builder builder,
            Gtk.Window window,
            CloneViewModel? vm,
            ScreenNavigator? navigator
        ) {
            Escape.close_on_escape (window);

            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "clone_cancel_btn", window);
                ViewHelpers.wire_close_button (builder, "clone_next_btn", window);
                return;
            }

            var stack = builder.get_object ("clone_wizard_stack") as Gtk.Stack;
            var url_entry = builder.get_object ("clone_url_entry") as Gtk.Entry;
            var target_entry = builder.get_object ("clone_target_entry") as Gtk.Entry;
            var browse_btn = builder.get_object ("clone_browse_btn") as Gtk.Button;
            var branch_entry = builder.get_object ("clone_branch_entry") as Gtk.Entry;
            var depth_spin = builder.get_object ("clone_depth_spin") as Gtk.SpinButton;
            var sub_chk = builder.get_object ("clone_submodules_check") as Gtk.CheckButton;
            var all_chk = builder.get_object ("clone_fetch_all_check") as Gtk.CheckButton;
            var cred_chk = builder.get_object ("clone_cred_helper_check") as Gtk.CheckButton;
            var err_box = builder.get_object ("clone_error_box") as Gtk.Widget;
            var err_lbl = builder.get_object ("clone_error_label") as Gtk.Label;
            var val_lbl = builder.get_object ("clone_validation_label") as Gtk.Label;
            var phase_lbl = builder.get_object ("clone_progress_phase_label") as Gtk.Label;
            var detail_lbl = builder.get_object ("clone_progress_detail_label") as Gtk.Label;
            var prog_bar = builder.get_object ("clone_progress_bar") as Gtk.ProgressBar;
            var cancel_btn = builder.get_object ("clone_cancel_btn") as Gtk.Button;
            var clone_btn = builder.get_object ("clone_next_btn") as Gtk.Button;

            if (url_entry != null) {
                vm.bind_property ("url", url_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (target_entry != null) {
                vm.bind_property ("target-dir", target_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (branch_entry != null) {
                vm.bind_property ("branch", branch_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (depth_spin != null) {
                var vm_ref = new WeakObjectRef (vm);
                depth_spin.set_value (vm.depth);
                depth_spin.value_changed.connect ((sp) => {
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (target != null) {
                        target.depth = sp.get_value_as_int ();
                    }
                });
            }
            if (sub_chk != null) {
                vm.bind_property ("include-submodules", sub_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (all_chk != null) {
                vm.bind_property ("fetch-all-heads-and-tags", all_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (cred_chk != null) {
                vm.bind_property ("configure-credential-helper", cred_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (phase_lbl != null) {
                vm.bind_property ("progress-phase", phase_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (detail_lbl != null) {
                vm.bind_property ("progress-detail", detail_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            if (browse_btn != null) {
                var win_ref = new WeakWindowRef (window);
                var vm_ref = new WeakObjectRef (vm);
                browse_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (w != null && target != null) {
                        browse_target_dir.begin (w, target);
                    }
                });
            }

            if (err_box != null && err_lbl != null) {
                var box_ref = new WeakObjectRef (err_box);
                var lbl_ref = new WeakObjectRef (err_lbl);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["error-message"].connect (() => {
                    sync_error_banner (
                        box_ref.get_obj () as Gtk.Widget,
                        lbl_ref.get_obj () as Gtk.Label,
                        vm_ref.get_obj () as CloneViewModel
                    );
                });
                sync_error_banner (err_box, err_lbl, vm);
            }

            if (val_lbl != null) {
                var lbl_ref = new WeakObjectRef (val_lbl);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["url-error"].connect (() => {
                    sync_validation (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as CloneViewModel);
                });
                vm.notify["target-error"].connect (() => {
                    sync_validation (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as CloneViewModel);
                });
                sync_validation (val_lbl, vm);
            }

            if (stack != null) {
                var st_ref = new WeakObjectRef (stack);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["cloning"].connect (() => {
                    var st = st_ref.get_obj () as Gtk.Stack;
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (st != null && target != null) {
                        st.set_visible_child_name (target.cloning ? "progress" : "form");
                    }
                });
            }

            if (prog_bar != null) {
                var bar_ref = new WeakObjectRef (prog_bar);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["progress-fraction"].connect (() => {
                    var bar = bar_ref.get_obj () as Gtk.ProgressBar;
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (bar == null || target == null) {
                        return;
                    }
                    if (target.progress_fraction >= 0.0) {
                        bar.set_fraction (target.progress_fraction.clamp (0.0, 1.0));
                    } else {
                        bar.pulse ();
                    }
                });
            }

            if (cancel_btn != null) {
                var win_ref = new WeakWindowRef (window);
                var vm_ref = new WeakObjectRef (vm);
                cancel_btn.clicked.connect (() => {
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (target != null && target.cloning) {
                        target.cancel_clone ();
                        return;
                    }
                    var w = win_ref.get_window ();
                    if (w != null) {
                        w.close ();
                    }
                });
            }

            if (clone_btn != null) {
                vm.bind_property ("can-clone", clone_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("clone-button-label", clone_btn, "label", GLib.BindingFlags.SYNC_CREATE);
                var vm_ref = new WeakObjectRef (vm);
                clone_btn.clicked.connect (() => {
                    var target = vm_ref.get_obj () as CloneViewModel;
                    if (target != null) {
                        target.start_clone.begin ();
                    }
                });
                window.set_default_widget (clone_btn);
            }

            var win_ref2 = new WeakWindowRef (window);
            var vm_ref2 = new WeakObjectRef (vm);
            var nav_ref = (navigator != null) ? new WeakObjectRef (navigator) : null;
            vm.clone_succeeded.connect ((info) => {
                var w = win_ref2.get_window ();
                var target = vm_ref2.get_obj () as CloneViewModel;
                var nav = (nav_ref != null) ? (nav_ref.get_obj () as ScreenNavigator) : View.default_navigator;
                if (w != null && target != null) {
                    open_cloned_repository.begin (w, target, info, nav);
                }
            });
        }

        private static async void browse_target_dir (Gtk.Window win, CloneViewModel vm) {
            var dialog = new Gtk.FileDialog ();
            dialog.set_title (_("Choose Clone Destination Folder"));
            try {
                var folder = yield dialog.select_folder (win, null);
                string? path = (folder != null) ? folder.get_path () : null;
                if (path != null && path != "") {
                    string name = CloneViewModel.repo_name_from_url (vm.url);
                    string chosen = (name != "") ? GLib.Path.build_filename (path, name) : path;
                    vm.set_target_dir_from_browse (chosen);
                }
            } catch (GLib.Error e) {
                // dismissed
            }
        }

        private static async void open_cloned_repository (
            Gtk.Window win,
            CloneViewModel vm,
            RepoInfo info,
            ScreenNavigator? nav
        ) {
            GLib.File dir = info.work_tree ?? info.git_dir;
            var app = win.get_application ();
            var transient = win.get_transient_for ();
            string screen = vm.services.settings.main_window_style.screen_id ();
            var win_ref = new WeakWindowRef (win);
            var trans_ref = (transient != null) ? new WeakWindowRef (transient) : null;
            var tr = (trans_ref != null) ? trans_ref.get_window () : null;
            var tr_view = (tr != null) ? View.for_window (tr) : null;
            bool tr_empty_main = (tr_view is MainWindowView
                && (tr_view.context == null || tr_view.context.session == null));
            if (nav != null) {
                try {
                    if (tr_empty_main) {
                        win.set_modal (false);
                        win.set_transient_for (null);
                        yield nav.switch_repository (tr, dir, app);
                        tr.present ();
                        View.notify_opened_window (win_ref.get_window (), tr);
                    } else {
                        var main_win = yield nav.open_repository_window (screen, dir, app);
                        main_win.present ();
                        View.notify_opened_window (win_ref.get_window (), main_win);
                    }
                } catch (GLib.Error e) {
                    GLib.warning ("Could not open cloned repository '%s': %s", dir.get_path () ?? "", e.message);
                }
            }
            var w = win_ref.get_window ();
            if (w != null) {
                w.close ();
            }
            // Opened from the setup wizard: that window is done once a repository is cloned.
            if (tr_view is WelcomeWizardView) {
                tr.close ();
            }
        }

        private static void sync_error_banner (Gtk.Widget? box, Gtk.Label? lbl, CloneViewModel? vm) {
            if (box == null || lbl == null || vm == null) {
                return;
            }
            string msg = vm.error_message ?? "";
            lbl.set_label (msg);
            box.set_visible (msg != "");
        }

        private static void sync_validation (Gtk.Label? lbl, CloneViewModel? vm) {
            if (lbl == null || vm == null) {
                return;
            }
            string msg = vm.url_error ?? vm.target_error ?? "";
            lbl.set_label (msg);
            lbl.set_visible (msg != "");
        }
    }
}
