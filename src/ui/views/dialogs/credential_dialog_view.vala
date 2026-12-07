using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Credential Helper dialog view (`dialogs_workflow.ui#dialog_credential_helper`) bound to
     * {@link CredentialViewModel}, supporting credentials, SSH passphrases, and SSH host-key checks.
     */
    public class CredentialDialogView : View {
        public CredentialViewModel? view_model { get; private set; }
        public bool accepted { get; private set; default = false; }

        protected override void configure () {
            if (view_model == null) {
                view_model = new CredentialViewModel ();
            }
            bind_widgets (builder, window, view_model, this);
        }

        public static async CredentialAnswer? ask (
            Gtk.Window? parent,
            CredentialPromptInfo prompt,
            JobAuthContext ctx,
            GLib.Cancellable? cancellable = null
        ) {
            if (cancellable != null && cancellable.is_cancelled ()) {
                return null;
            }
            var spec = new ScreenSpec ("dialogs_workflow.ui", "dialog_credential_helper", "NoGit Credential Helper");
            var view = new CredentialDialogView ();
            view.view_model = new CredentialViewModel.for_prompt (prompt, ctx);
            try {
                view.load ("credential_helper", spec, parent != null ? parent.get_application () : null);
            } catch (GLib.Error e) {
                GLib.warning ("Failed to load credential dialog: %s", e.message);
                return null;
            }
            if (parent != null) {
                view.window.set_transient_for (parent);
                view.window.set_modal (true);
            }

            GLib.SourceFunc resume = ask.callback;
            bool done = false;
            var win = view.window;
            var view_ref = new WeakObjectRef (view);
            ulong close_sig = win.close_request.connect (() => {
                if (!done) {
                    done = true;
                    resume ();
                }
                return false;
            });
            ulong cancel_sig = 0;
            if (cancellable != null) {
                var win_ref = new WeakWindowRef (win);
                cancel_sig = cancellable.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        var w = win_ref.get_window ();
                        if (w != null) {
                            w.close ();
                        }
                        return GLib.Source.REMOVE;
                    });
                });
            }

            win.present ();
            if (!done) {
                yield;
            }

            if (close_sig != 0) {
                win.disconnect (close_sig);
            }
            if (cancel_sig != 0 && cancellable != null) {
                cancellable.disconnect (cancel_sig);
            }
            var v = view_ref.get_obj () as CredentialDialogView;
            bool ok = (v != null && v.accepted);
            CredentialAnswer? ans = (ok && v.view_model != null) ? v.view_model.build_answer () : null;
            win.destroy ();
            return ans;
        }

        private static void bind_widgets (
            Gtk.Builder builder,
            Gtk.Window window,
            CredentialViewModel vm,
            CredentialDialogView owner
        ) {
            var banner_lbl = builder.get_object ("cred_banner_label") as Gtk.Label;
            var url_lbl = builder.get_object ("cred_url_label") as Gtk.Label;
            var url_entry = builder.get_object ("cred_url_entry") as Gtk.Entry;
            var prov_lbl = builder.get_object ("cred_provider_label") as Gtk.Label;
            var prov_dd = builder.get_object ("cred_provider_dropdown") as Gtk.DropDown;
            var user_lbl = builder.get_object ("cred_username_label") as Gtk.Label;
            var user_entry = builder.get_object ("cred_username_entry") as Gtk.Entry;
            var pw_lbl = builder.get_object ("cred_password_label") as Gtk.Label;
            var pw_entry = builder.get_object ("cred_password_entry") as Gtk.Entry;
            var rem_chk = builder.get_object ("cred_remember_check") as Gtk.CheckButton;
            var host_box = builder.get_object ("cred_host_key_box") as Gtk.Widget;
            var fp_lbl = builder.get_object ("cred_fingerprint_label") as Gtk.Label;
            var cancel_btn = builder.get_object ("cred_cancel_btn") as Gtk.Button;
            var auth_btn = builder.get_object ("cred_auth_btn") as Gtk.Button;

            if (banner_lbl != null) {
                vm.bind_property ("banner-text", banner_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (url_lbl != null) {
                vm.bind_property ("url-label", url_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("show-url", url_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (url_entry != null) {
                vm.bind_property ("url", url_entry, "text", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("show-url", url_entry, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (prov_lbl != null) {
                vm.bind_property ("show-provider", prov_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (prov_dd != null) {
                vm.bind_property ("provider-index", prov_dd, "selected",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                vm.bind_property ("show-provider", prov_dd, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (user_lbl != null) {
                vm.bind_property ("show-username", user_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (user_entry != null) {
                vm.bind_property ("username", user_entry, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                vm.bind_property ("show-username", user_entry, "visible", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("username-editable", user_entry, "editable", GLib.BindingFlags.SYNC_CREATE);
            }
            if (pw_lbl != null) {
                vm.bind_property ("password-label", pw_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("show-password", pw_lbl, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (pw_entry != null) {
                vm.bind_property ("password", pw_entry, "text",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                vm.bind_property ("password-placeholder", pw_entry, "placeholder-text", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("show-password", pw_entry, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (rem_chk != null) {
                vm.bind_property ("remember", rem_chk, "active",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
                vm.bind_property ("show-remember", rem_chk, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (host_box != null) {
                vm.bind_property ("show-host-key", host_box, "visible", GLib.BindingFlags.SYNC_CREATE);
            }
            if (fp_lbl != null) {
                vm.bind_property ("fingerprint-text", fp_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (cancel_btn != null) {
                vm.bind_property ("cancel-label", cancel_btn, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            if (auth_btn != null) {
                vm.bind_property ("submit-label", auth_btn, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("can-submit", auth_btn, "sensitive", GLib.BindingFlags.SYNC_CREATE);
                var win_ref = new WeakWindowRef (window);
                var owner_ref = new WeakObjectRef (owner);
                auth_btn.clicked.connect (() => {
                    var o = owner_ref.get_obj () as CredentialDialogView;
                    if (o != null) {
                        o.accepted = true;
                    }
                    var w = win_ref.get_window ();
                    if (w != null) {
                        w.close ();
                    }
                });
                window.set_default_widget (auth_btn);
            }
            ViewHelpers.wire_close_button (builder, "cred_cancel_btn", window);
            Escape.close_on_escape (window);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }
    }
}
