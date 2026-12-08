using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /** Add Branch dialog bound to {@link AddBranchViewModel}. */
    public class AddBranchDialogView : View {
        public AddBranchViewModel? view_model { get; private set; }

        protected override void configure () {
            if (context != null && context.session != null) {
                view_model = new AddBranchViewModel (
                    context.session, context.start_commit, context.start_label
                );
            }
            configure_add_branch_dialog (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        /* Static on purpose: closures must not capture `this` (see View). */
        internal static void configure_add_branch_dialog (
            Gtk.Builder builder,
            Gtk.Window window,
            AddBranchViewModel? vm = null
        ) {
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            var suggest_menu = builder.get_object ("add_branch_suggest_menu") as GLib.Menu;
            var banner_title = builder.get_object ("add_branch_banner_title") as Gtk.Label;
            var banner_sub = builder.get_object ("add_branch_banner_subtitle") as Gtk.Label;
            var err_lbl = builder.get_object ("add_branch_error_label") as Gtk.Label;

            var win_ref = new WeakWindowRef (window);
            var vm_ref = (vm != null) ? new WeakObjectRef (vm) : null;

            if (suggest_menu != null) {
                if (vm != null) {
                    populate_suggestions (suggest_menu, vm);
                    var menu_ref = new WeakObjectRef (suggest_menu);
                    vm.suggestions_changed.connect (() => {
                        var m = menu_ref.get_obj () as GLib.Menu;
                        var v = vm_ref.get_obj () as AddBranchViewModel;
                        if (m != null && v != null) {
                            populate_suggestions (m, v);
                        }
                    });
                } else {
                    suggest_menu.remove_all ();
                    foreach (string suggestion in SampleData.branch_suggestions ()) {
                        var item = new GLib.MenuItem (suggestion, null);
                        item.set_action_and_target_value ("dialog.suggest_branch", new GLib.Variant.string (suggestion));
                        suggest_menu.append_item (item);
                    }
                }
            }

            if (banner_title != null && vm != null) {
                vm.bind_property ("banner-title", banner_title, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (banner_sub != null && vm != null) {
                vm.bind_property ("banner-subtitle", banner_sub, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (err_lbl != null && vm != null) {
                vm.bind_property ("error-message", err_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("has-error", err_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }

            if (entry != null) {
                var entry_ref = new WeakObjectRef (entry);
                if (vm != null) {
                    vm.bind_property (
                        "branch-name", entry, "text",
                        GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
                    );
                    if (create_btn != null) {
                        vm.bind_property ("can-create-only", create_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                        create_btn.set_tooltip_text (
                            vm.is_unborn ? _("No commits yet — only 'Create and switch' is possible") : null
                        );
                        var create_ref = new WeakObjectRef (create_btn);
                        vm.notify["is-unborn"].connect (() => {
                            var cb = create_ref.get_obj () as Gtk.Button;
                            var v = vm_ref.get_obj () as AddBranchViewModel;
                            if (cb != null && v != null) {
                                cb.set_tooltip_text (
                                    v.is_unborn ? _("No commits yet — only 'Create and switch' is possible") : null
                                );
                            }
                        });
                        create_btn.clicked.connect (() => {
                            submit_branch.begin (vm_ref, win_ref, false);
                        });
                    }
                    if (checkout_btn != null) {
                        vm.bind_property ("can-create", checkout_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                        checkout_btn.clicked.connect (() => {
                            submit_branch.begin (vm_ref, win_ref, true);
                        });
                    }
                    entry.activate.connect (() => {
                        submit_branch.begin (vm_ref, win_ref, true);
                    });
                } else {
                    var create_ref = (create_btn != null) ? new WeakObjectRef (create_btn) : null;
                    var checkout_ref = (checkout_btn != null) ? new WeakObjectRef (checkout_btn) : null;
                    entry.changed.connect (() => {
                        var e = entry_ref.get_obj () as Gtk.Entry;
                        if (e == null) {
                            return;
                        }
                        bool valid = e.get_text ().strip ().length > 0;
                        var cb = (create_ref != null) ? (create_ref.get_obj () as Gtk.Button) : null;
                        if (cb != null) cb.set_sensitive (valid);
                        var chb = (checkout_ref != null) ? (checkout_ref.get_obj () as Gtk.Button) : null;
                        if (chb != null) chb.set_sensitive (valid);
                    });
                    entry.activate.connect (() => {
                        var e = entry_ref.get_obj () as Gtk.Entry;
                        if (e != null && e.get_text ().strip ().length > 0) {
                            var w = win_ref.get_window ();
                            if (w != null) w.close ();
                        }
                    });
                    bool init_valid = entry.get_text ().strip ().length > 0;
                    if (create_btn != null) create_btn.set_sensitive (init_valid);
                    if (checkout_btn != null) checkout_btn.set_sensitive (init_valid);
                    ViewHelpers.wire_close_button (builder, "add_branch_create_btn", window);
                    ViewHelpers.wire_close_button (builder, "add_branch_checkout_btn", window);
                }

                var group = new GLib.SimpleActionGroup ();
                var suggest_act = new GLib.SimpleAction ("suggest_branch", GLib.VariantType.STRING);
                suggest_act.activate.connect ((param) => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e != null && param != null) {
                        e.set_text (param.get_string ());
                        e.set_position (-1);
                        e.grab_focus ();
                    }
                });
                group.add_action (suggest_act);
                window.insert_action_group ("dialog", group);
            }

            ViewHelpers.wire_close_button (builder, "add_branch_cancel_btn", window);
        }

        private static void populate_suggestions (GLib.Menu menu, AddBranchViewModel vm) {
            menu.remove_all ();
            foreach (string suggestion in vm.suggestions) {
                var item = new GLib.MenuItem (suggestion, null);
                item.set_action_and_target_value ("dialog.suggest_branch", new GLib.Variant.string (suggestion));
                menu.append_item (item);
            }
        }

        private static async void submit_branch (
            WeakObjectRef? vm_ref,
            WeakWindowRef win_ref,
            bool checkout
        ) {
            var v = (vm_ref != null) ? (vm_ref.get_obj () as AddBranchViewModel) : null;
            if (v == null || !(checkout ? v.can_create : v.can_create_only)) {
                return;
            }
            var outcome = yield v.create (checkout, checkout);
            if (outcome != null && outcome.ok) {
                var w = win_ref.get_window ();
                if (w != null) {
                    w.close ();
                }
            } else if (checkout && outcome != null && outcome.error is NoGit.Core.GitError.WOULD_OVERWRITE) {
                var w = win_ref.get_window ();
                if (w != null) {
                    bool st_ok = yield BranchActions.offer_stash_and_create (
                        w, v.session, outcome.error.message ?? "", v.branch_name, v.start_point
                    );
                    if (st_ok) {
                        w.close ();
                    }
                }
            }
        }
    }
}
