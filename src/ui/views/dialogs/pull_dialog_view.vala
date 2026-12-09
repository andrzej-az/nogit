using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Pull Dialog (`dialogs_workflow.ui#dialog_pull`, screen `pull_dialog`) bound to
     * {@link PullDialogViewModel} for remote/branch selection, merge/rebase/ff-only mode,
     * autostash, and incoming commit counts.
     */
    public class PullDialogView : View {
        public PullDialogViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                SettingsService? settings = (context.services != null) ? context.services.settings : null;
                view_model = new PullDialogViewModel (context.session, settings);
            }
            bind_widgets (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window, PullDialogViewModel? vm) {
            ViewHelpers.wire_close_button (builder, "pull_cancel_btn", window);
            Escape.close_on_escape (window);

            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "pull_ok_btn", window);
                return;
            }

            var summary_lbl = builder.get_object ("pull_summary_label") as Gtk.Label;
            var refresh_btn = builder.get_object ("pull_refresh_btn") as Gtk.Button;
            var remote_dd = builder.get_object ("pull_remote_dropdown") as Gtk.DropDown;
            var branch_dd = builder.get_object ("pull_branch_dropdown") as Gtk.DropDown;
            var mode_dd = builder.get_object ("pull_mode_dropdown") as Gtk.DropDown;
            var autostash_chk = builder.get_object ("pull_autostash_check") as Gtk.CheckButton;
            var sub_chk = builder.get_object ("pull_submodules_check") as Gtk.CheckButton;
            var val_lbl = builder.get_object ("pull_validation_label") as Gtk.Label;
            var ok_btn = builder.get_object ("pull_ok_btn") as Gtk.Button;

            if (summary_lbl != null) {
                vm.bind_property ("incoming-text", summary_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (refresh_btn != null) {
                var vm_ref = new WeakObjectRef (vm);
                refresh_btn.clicked.connect (() => {
                    var target = vm_ref.get_obj () as PullDialogViewModel;
                    if (target != null) {
                        target.quick_fetch.begin ();
                    }
                });
            }
            if (autostash_chk != null) {
                vm.bind_property ("autostash", autostash_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (sub_chk != null) {
                vm.bind_property ("include-submodules", sub_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (mode_dd != null) {
                mode_dd.set_selected ((uint) vm.mode_index);
                var vm_ref = new WeakObjectRef (vm);
                mode_dd.notify["selected"].connect ((src, _ps) => {
                    var target = vm_ref.get_obj () as PullDialogViewModel;
                    var dd = src as Gtk.DropDown;
                    if (target != null && dd != null) {
                        target.mode_index = (int) dd.get_selected ();
                    }
                });
            }
            if (val_lbl != null) {
                var lbl_ref = new WeakObjectRef (val_lbl);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["validation-message"].connect (() => {
                    sync_validation (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as PullDialogViewModel);
                });
                sync_validation (val_lbl, vm);
            }

            if (remote_dd != null) {
                bind_dropdown (remote_dd, vm, true);
            }
            if (branch_dd != null) {
                bind_dropdown (branch_dd, vm, false);
            }

            if (ok_btn != null) {
                vm.bind_property ("can-pull", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                var win_ref = new WeakWindowRef (window);
                var vm_ref = new WeakObjectRef (vm);
                ok_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var target = vm_ref.get_obj () as PullDialogViewModel;
                    if (w != null && target != null && target.can_pull) {
                        var plan = target.build_plan ();
                        Gtk.Window? parent = w.get_transient_for ();
                        w.close ();
                        RemoteActions.execute_pull_flow.begin (parent, target.session, target.settings, plan);
                    }
                });
                window.set_default_widget (ok_btn);
            }
        }

        private static void sync_validation (Gtk.Label? lbl, PullDialogViewModel? vm) {
            if (lbl == null || vm == null) {
                return;
            }
            string msg = vm.validation_message ?? "";
            lbl.set_label (msg);
            lbl.set_visible (msg != "");
        }

        private static void bind_dropdown (Gtk.DropDown dd, PullDialogViewModel vm, bool is_remote) {
            var dd_ref = new WeakObjectRef (dd);
            var vm_ref = new WeakObjectRef (vm);
            dd.notify["selected"].connect ((src, _ps) => {
                var d = src as Gtk.DropDown;
                var target = vm_ref.get_obj () as PullDialogViewModel;
                if (d == null || target == null || d.get_data<bool> ("nogit-dd-syncing")) {
                    return;
                }
                var sl = d.get_model () as Gtk.StringList;
                uint idx = d.get_selected ();
                if (sl != null && idx < sl.get_n_items ()) {
                    string val = sl.get_string (idx) ?? "";
                    if (is_remote) {
                        target.selected_remote = val;
                    } else {
                        target.selected_branch = val;
                    }
                }
            });
            vm.lists_changed.connect (() => {
                sync_dropdown (dd_ref.get_obj () as Gtk.DropDown, vm_ref.get_obj () as PullDialogViewModel, is_remote);
            });
            sync_dropdown (dd, vm, is_remote);
        }

        private static void sync_dropdown (Gtk.DropDown? dd, PullDialogViewModel? vm, bool is_remote) {
            if (dd == null || vm == null) {
                return;
            }
            var items = is_remote ? vm.remotes : vm.remote_branches;
            string wanted = is_remote ? vm.selected_remote : vm.selected_branch;
            var model = new Gtk.StringList (null);
            uint selected = 0;
            uint i = 0;
            foreach (string s in items) {
                model.append (s);
                if (s == wanted) {
                    selected = i;
                }
                i++;
            }
            dd.set_data<bool> ("nogit-dd-syncing", true);
            dd.set_model (model);
            if (items.size > 0) {
                dd.set_selected (selected);
            }
            dd.set_data<bool> ("nogit-dd-syncing", false);
        }
    }
}
