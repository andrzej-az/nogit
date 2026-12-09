using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Add Submodule dialog (`dialog_add_submodule` in `dialogs_workflow.ui`) bound to
     * {@link AddSubmoduleViewModel}.
     */
    public class AddSubmoduleDialogView : View {
        public AddSubmoduleViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                view_model = new AddSubmoduleViewModel (context.session);
            }
            configure_add_submodule_dialog (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /* Static on purpose: closures must not capture `this` (see View). */
        internal static void configure_add_submodule_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            AddSubmoduleViewModel? vm = null
        ) {
            var url_entry = builder.get_object ("add_sub_url_entry") as Gtk.Entry;
            var path_entry = builder.get_object ("add_sub_path_entry") as Gtk.Entry;
            var branch_entry = builder.get_object ("add_sub_branch_entry") as Gtk.Entry;
            var err_lbl = builder.get_object ("add_sub_error_label") as Gtk.Label;
            var add_btn = builder.get_object ("add_sub_add_btn") as Gtk.Button;

            ViewHelpers.wire_close_button (builder, "add_sub_cancel_btn", window);
            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "add_sub_add_btn", window);
                return;
            }

            var vm_ref = new WeakObjectRef (vm);
            var win_ref = new WeakWindowRef (window);
            bool syncing = false;

            if (url_entry != null) {
                url_entry.changed.connect ((e) => {
                    var v = vm_ref.get_obj () as AddSubmoduleViewModel;
                    if (v != null && !syncing) {
                        syncing = true;
                        v.url = e.get_text ();
                        if (path_entry != null && !v.path_edited_by_user && path_entry.get_text () != v.sub_path) {
                            path_entry.set_text (v.sub_path);
                        }
                        syncing = false;
                    }
                });
            }
            if (path_entry != null) {
                path_entry.changed.connect ((e) => {
                    var v = vm_ref.get_obj () as AddSubmoduleViewModel;
                    if (v != null && !syncing) {
                        syncing = true;
                        v.sub_path = e.get_text ();
                        syncing = false;
                    }
                });
            }
            if (branch_entry != null) {
                branch_entry.changed.connect ((e) => {
                    var v = vm_ref.get_obj () as AddSubmoduleViewModel;
                    if (v != null && !syncing) {
                        v.branch = e.get_text ();
                    }
                });
            }

            if (err_lbl != null) {
                var err_ref = new WeakObjectRef (err_lbl);
                vm.notify["validation-error"].connect (() => {
                    sync_error (vm_ref.get_obj () as AddSubmoduleViewModel, err_ref.get_obj () as Gtk.Label);
                });
                vm.notify["submit-error"].connect (() => {
                    sync_error (vm_ref.get_obj () as AddSubmoduleViewModel, err_ref.get_obj () as Gtk.Label);
                });
                sync_error (vm, err_lbl);
            }

            if (add_btn != null) {
                vm.bind_property ("can-add", add_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                window.set_default_widget (add_btn);
                add_btn.clicked.connect (() => {
                    run_add.begin (vm_ref, win_ref);
                });
            }
        }

        private static void sync_error (AddSubmoduleViewModel? vm, Gtk.Label? lbl) {
            if (vm == null || lbl == null) {
                return;
            }
            string? msg = vm.submit_error ?? vm.validation_error;
            if (msg != null && msg != "") {
                lbl.set_label (msg);
                lbl.set_visible (true);
            } else {
                lbl.set_visible (false);
            }
        }

        private static async void run_add (WeakObjectRef vm_ref, WeakWindowRef win_ref) {
            var v = vm_ref.get_obj () as AddSubmoduleViewModel;
            if (v == null) {
                return;
            }
            bool ok = yield v.add_async ();
            var w = win_ref.get_window ();
            if (ok && w != null) {
                w.close ();
            }
        }
    }
}
