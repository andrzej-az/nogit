using NoGit.Fixtures;

namespace NoGit.UI {

    /** Add Branch dialog. */
    public class AddBranchDialogView : View {

        protected override void configure () {
            configure_add_branch_dialog (builder, window);
        }

        internal static void configure_add_branch_dialog (Gtk.Builder builder, Gtk.Window window) {
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            var suggest_menu = builder.get_object ("add_branch_suggest_menu") as GLib.Menu;

            if (suggest_menu != null) {
                suggest_menu.remove_all ();
                foreach (string suggestion in SampleData.branch_suggestions ()) {
                    var item = new GLib.MenuItem (suggestion, null);
                    item.set_action_and_target_value ("dialog.suggest_branch", new GLib.Variant.string (suggestion));
                    suggest_menu.append_item (item);
                }
            }

            if (entry != null) {
                var win_ref = new WeakWindowRef (window);
                var entry_ref = new WeakObjectRef (entry);
                var create_ref = (create_btn != null) ? new WeakObjectRef (create_btn) : null;
                var checkout_ref = (checkout_btn != null) ? new WeakObjectRef (checkout_btn) : null;

                entry.changed.connect (() => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e == null) {
                        return;
                    }
                    bool valid = e.get_text ().strip ().length > 0;
                    var cb = (create_ref != null) ? (create_ref.get_obj () as Gtk.Button) : null;
                    if (cb != null) {
                        cb.set_sensitive (valid);
                    }
                    var chb = (checkout_ref != null) ? (checkout_ref.get_obj () as Gtk.Button) : null;
                    if (chb != null) {
                        chb.set_sensitive (valid);
                    }
                });
                entry.activate.connect (() => {
                    var e = entry_ref.get_obj () as Gtk.Entry;
                    if (e != null && e.get_text ().strip ().length > 0) {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            w.close ();
                        }
                    }
                });

                bool init_valid = entry.get_text ().strip ().length > 0;
                if (create_btn != null) {
                    create_btn.set_sensitive (init_valid);
                }
                if (checkout_btn != null) {
                    checkout_btn.set_sensitive (init_valid);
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
            ViewHelpers.wire_close_button (builder, "add_branch_create_btn", window);
            ViewHelpers.wire_close_button (builder, "add_branch_checkout_btn", window);
        }
    }
}
