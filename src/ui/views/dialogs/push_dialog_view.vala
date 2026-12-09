using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Push Dialog (`dialogs_workflow.ui#dialog_push`, screen `push_dialog`) bound to
     * {@link PushDialogViewModel} for choosing remote, branch, upstream, tags, and
     * `--force-with-lease`.
     */
    public class PushDialogView : View {
        public PushDialogViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                view_model = new PushDialogViewModel (context.session);
            }
            bind_widgets (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window, PushDialogViewModel? vm) {
            ViewHelpers.wire_close_button (builder, "push_cancel_btn", window);
            Escape.close_on_escape (window);

            if (vm == null) {
                ViewHelpers.wire_close_button (builder, "push_ok_btn", window);
                return;
            }

            var summary_lbl = builder.get_object ("push_summary_label") as Gtk.Label;
            var remote_dd = builder.get_object ("push_remote_dropdown") as Gtk.DropDown;
            var local_dd = builder.get_object ("push_local_branch_dropdown") as Gtk.DropDown;
            var remote_entry = builder.get_object ("push_remote_branch_entry") as Gtk.Entry;
            var suggest_btn = builder.get_object ("push_remote_branch_suggest_btn") as Gtk.MenuButton;
            var tags_dd = builder.get_object ("push_tags_dropdown") as Gtk.DropDown;
            var upstream_chk = builder.get_object ("push_set_upstream_check") as Gtk.CheckButton;
            var lease_chk = builder.get_object ("push_force_lease_check") as Gtk.CheckButton;
            var lease_box = builder.get_object ("push_lease_warning_box") as Gtk.Widget;
            var lease_lbl = builder.get_object ("push_lease_warning_label") as Gtk.Label;
            var val_lbl = builder.get_object ("push_validation_label") as Gtk.Label;
            var ok_btn = builder.get_object ("push_ok_btn") as Gtk.Button;

            if (summary_lbl != null) {
                vm.bind_property ("commit-count-text", summary_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (lease_box != null) {
                vm.bind_property ("show-lease-warning", lease_box, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (lease_lbl != null) {
                vm.bind_property ("lease-warning-text", lease_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (upstream_chk != null) {
                vm.bind_property ("set-upstream", upstream_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (lease_chk != null) {
                vm.bind_property ("force-with-lease", lease_chk, "active",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (tags_dd != null) {
                tags_dd.set_selected ((uint) vm.tag_mode_index);
                var vm_ref = new WeakObjectRef (vm);
                tags_dd.notify["selected"].connect ((src, _ps) => {
                    var target = vm_ref.get_obj () as PushDialogViewModel;
                    var dd = src as Gtk.DropDown;
                    if (target != null && dd != null) {
                        target.tag_mode_index = (int) dd.get_selected ();
                    }
                });
            }
            if (remote_entry != null) {
                vm.bind_property ("remote-branch", remote_entry, "text",
                    GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }
            if (val_lbl != null) {
                var lbl_ref = new WeakObjectRef (val_lbl);
                var vm_ref = new WeakObjectRef (vm);
                vm.notify["validation-message"].connect (() => {
                    sync_validation (lbl_ref.get_obj () as Gtk.Label, vm_ref.get_obj () as PushDialogViewModel);
                });
                sync_validation (val_lbl, vm);
            }

            if (remote_dd != null) {
                bind_dropdown (remote_dd, vm, true);
            }
            if (local_dd != null) {
                bind_dropdown (local_dd, vm, false);
            }

            if (suggest_btn != null) {
                var suggest_menu = new GLib.Menu ();
                suggest_btn.set_menu_model (suggest_menu);
                var group = new GLib.SimpleActionGroup ();
                var pick_act = new GLib.SimpleAction ("pick_remote_branch", GLib.VariantType.STRING);
                var vm_pick_ref = new WeakObjectRef (vm);
                pick_act.activate.connect ((param) => {
                    var target = vm_pick_ref.get_obj () as PushDialogViewModel;
                    if (target != null && param != null) {
                        target.remote_branch = param.get_string ();
                    }
                });
                group.add_action (pick_act);
                window.insert_action_group ("pushdlg", group);

                var menu_ref = new WeakObjectRef (suggest_menu);
                var btn_ref = new WeakObjectRef (suggest_btn);
                var vm_ref = new WeakObjectRef (vm);
                vm.lists_changed.connect (() => {
                    populate_suggestions (
                        menu_ref.get_obj () as GLib.Menu,
                        btn_ref.get_obj () as Gtk.MenuButton,
                        vm_ref.get_obj () as PushDialogViewModel
                    );
                });
                populate_suggestions (suggest_menu, suggest_btn, vm);
            }

            if (ok_btn != null) {
                vm.bind_property ("can-push", ok_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                var win_ref = new WeakWindowRef (window);
                var vm_ref = new WeakObjectRef (vm);
                ok_btn.clicked.connect (() => {
                    submit_push.begin (win_ref.get_window (), vm_ref.get_obj () as PushDialogViewModel);
                });
                window.set_default_widget (ok_btn);
            }
        }

        private static void sync_validation (Gtk.Label? lbl, PushDialogViewModel? vm) {
            if (lbl == null || vm == null) {
                return;
            }
            string msg = vm.validation_message ?? "";
            lbl.set_label (msg);
            lbl.set_visible (msg != "");
        }

        private static void bind_dropdown (Gtk.DropDown dd, PushDialogViewModel vm, bool is_remote) {
            var dd_ref = new WeakObjectRef (dd);
            var vm_ref = new WeakObjectRef (vm);
            dd.notify["selected"].connect ((src, _ps) => {
                var d = src as Gtk.DropDown;
                var target = vm_ref.get_obj () as PushDialogViewModel;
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
                        target.local_branch = val;
                    }
                }
            });
            vm.lists_changed.connect (() => {
                sync_dropdown (dd_ref.get_obj () as Gtk.DropDown, vm_ref.get_obj () as PushDialogViewModel, is_remote);
            });
            sync_dropdown (dd, vm, is_remote);
        }

        private static void sync_dropdown (Gtk.DropDown? dd, PushDialogViewModel? vm, bool is_remote) {
            if (dd == null || vm == null) {
                return;
            }
            var items = is_remote ? vm.remotes : vm.local_branches;
            string wanted = is_remote ? vm.selected_remote : vm.local_branch;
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

        private static void populate_suggestions (
            GLib.Menu? menu,
            Gtk.MenuButton? btn,
            PushDialogViewModel? vm
        ) {
            if (menu == null || vm == null) {
                return;
            }
            menu.remove_all ();
            foreach (string b in vm.remote_branch_suggestions) {
                var item = new GLib.MenuItem (b, null);
                item.set_action_and_target_value ("pushdlg.pick_remote_branch", new GLib.Variant.string (b));
                menu.append_item (item);
            }
            if (btn != null) {
                btn.set_sensitive (vm.remote_branch_suggestions.size > 0);
            }
        }

        private static async void submit_push (Gtk.Window? win, PushDialogViewModel? vm) {
            if (win == null || vm == null || !vm.can_push) {
                return;
            }
            string? captured_lease_oid = null;
            if (vm.force_with_lease) {
                var drops = yield vm.inspect_force_push_drops ();
                captured_lease_oid = (drops != null) ? (drops.lease_oid ?? "") : "";
                string remote = vm.selected_remote.strip ();
                string dst = vm.remote_branch.strip ();
                string body = (drops != null)
                    ? drops.format_confirmation (remote, dst)
                    : "Force-push to %s/%s?".printf (remote, dst);
                bool ok = yield Confirm.ask (
                    win,
                    _("Confirm Force Push?"),
                    body,
                    _("Force Push"),
                    _("Cancel")
                );
                if (!ok) {
                    return;
                }
            }
            if (!(yield RemoteActions.confirm_unpushed_submodules (win, vm.session))) {
                return;
            }
            // Start async push and close the dialog cleanly (progress shows in status bar).
            vm.push_with_lease_oid.begin (captured_lease_oid);
            win.close ();
        }
    }
}
