using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum CredentialDialogLayout {
        CREDENTIALS,
        SSH_PASSPHRASE,
        HOST_KEY_CONFIRM
    }

    /**
     * ViewModel for `dialog_credential_helper`, supporting three layouts:
     * username/password/token, SSH key passphrase, and SSH host-key confirmation.
     */
    public class CredentialViewModel : ViewModel {
        public CredentialPromptKind prompt_kind { get; private set; default = CredentialPromptKind.PASSWORD; }
        public CredentialDialogLayout layout { get; private set; default = CredentialDialogLayout.CREDENTIALS; }

        public string banner_text { get; private set; default = ""; }
        public string url { get; set; default = ""; }
        public string username { get; set; default = ""; }
        public string password { get; set; default = ""; }
        public bool remember { get; set; default = true; }
        public uint provider_index { get; set; default = 0; }

        public bool show_url { get; private set; default = true; }
        public bool show_provider { get; private set; default = true; }
        public bool show_username { get; private set; default = true; }
        public bool username_editable { get; private set; default = true; }
        public bool show_password { get; private set; default = true; }
        public bool show_remember { get; private set; default = true; }
        public bool show_host_key { get; private set; default = false; }

        public string url_label { get; private set; default = ""; }
        public string password_label { get; private set; default = ""; }
        public string password_placeholder { get; private set; default = ""; }
        public string fingerprint_text { get; private set; default = ""; }
        public bool host_key_changed { get; private set; default = false; }

        public string cancel_label { get; private set; default = ""; }
        public string submit_label { get; private set; default = ""; }
        public bool can_submit { get; private set; default = true; }

        public CredentialViewModel () {
            banner_text = _("Git requested credentials for remote repository access.");
            url_label = _("Repository URL:");
            password_label = _("Password / Token:");
            password_placeholder = _("Enter password or personal access token");
            cancel_label = _("Cancel");
            submit_label = _("Authenticate");
            notify["provider-index"].connect (update_secret_labels);
            notify["username"].connect (update_can_submit);
            notify["password"].connect (update_can_submit);
            load_sample ();
        }

        public CredentialViewModel.for_prompt (CredentialPromptInfo info, JobAuthContext? ctx = null) {
            banner_text = _("Git requested credentials for remote repository access.");
            url_label = _("Repository URL:");
            password_label = _("Password / Token:");
            password_placeholder = _("Enter password or personal access token");
            cancel_label = _("Cancel");
            submit_label = _("Authenticate");
            notify["provider-index"].connect (update_secret_labels);
            notify["username"].connect (update_can_submit);
            notify["password"].connect (update_can_submit);
            apply_prompt (info, ctx);
        }

        private void load_sample () {
            prompt_kind = CredentialPromptKind.PASSWORD;
            layout = CredentialDialogLayout.CREDENTIALS;
            url = "https://git.orbital.example/odyssey/features-odyssey.git";
            username = "stuart.corrans";
            password = "";
            remember = true;
            provider_index = 0;
            show_url = true;
            show_provider = true;
            show_username = true;
            username_editable = true;
            show_password = true;
            show_remember = true;
            show_host_key = false;
            url_label = _("Repository URL:");
            cancel_label = _("Cancel");
            submit_label = _("Authenticate");
            update_secret_labels ();
            update_can_submit ();
        }

        public void apply_prompt (CredentialPromptInfo info, JobAuthContext? ctx = null) {
            prompt_kind = info.kind;
            remember = (ctx != null && ctx.has_answered_prompt) ? ctx.remember : true;
            password = "";

            if (info.kind == CredentialPromptKind.SSH_PASSPHRASE) {
                layout = CredentialDialogLayout.SSH_PASSPHRASE;
                banner_text = _("Enter the passphrase to unlock your SSH private key.");
                url = info.key_path ?? "";
                url_label = _("SSH Key:");
                show_url = (url != "");
                show_provider = false;
                show_username = false;
                username_editable = false;
                show_password = true;
                show_remember = false;
                show_host_key = false;
                password_label = _("Passphrase:");
                password_placeholder = _("Enter SSH key passphrase");
                cancel_label = _("Cancel");
                submit_label = _("Unlock");
                update_can_submit ();
                return;
            }

            if (info.kind == CredentialPromptKind.HOST_KEY_CONFIRM) {
                layout = CredentialDialogLayout.HOST_KEY_CONFIRM;
                host_key_changed = info.host_key_changed;
                banner_text = info.host_key_changed
                    ? _("WARNING: Remote host identification has changed! Verify ~/.ssh/known_hosts before continuing.")
                    : _("The authenticity of host '%s' can't be established.").printf (info.host != "" ? info.host : _("remote"));
                var fp_sb = new GLib.StringBuilder ();
                if (info.host != "") {
                    fp_sb.append (_("Host: %s\n").printf (info.host));
                }
                if (info.key_type != null && info.key_type != "") {
                    fp_sb.append (_("Key type: %s\n").printf (info.key_type));
                }
                if (info.fingerprint != null && info.fingerprint != "") {
                    fp_sb.append (_("Fingerprint: %s").printf (info.fingerprint));
                } else {
                    fp_sb.append (info.raw_prompt.strip ());
                }
                fingerprint_text = fp_sb.str.strip ();
                url = info.url;
                show_url = false;
                show_provider = false;
                show_username = false;
                username_editable = false;
                show_password = false;
                show_remember = false;
                show_host_key = true;
                cancel_label = _("Reject");
                submit_label = _("Accept");
                can_submit = true;
                return;
            }

            if (info.kind == CredentialPromptKind.GENERIC) {
                layout = CredentialDialogLayout.CREDENTIALS;
                banner_text = info.raw_prompt.strip ();
                url = info.url;
                url_label = _("Repository URL:");
                show_url = (url != "");
                show_provider = false;
                show_username = false;
                username_editable = false;
                show_password = true;
                show_remember = false;
                show_host_key = false;
                password_label = _("Response:");
                password_placeholder = _("Enter response");
                cancel_label = _("Cancel");
                submit_label = _("Authenticate");
                update_can_submit ();
                return;
            }

            // USERNAME or PASSWORD
            layout = CredentialDialogLayout.CREDENTIALS;
            banner_text = _("Git CLI requested credentials for remote repository access.");
            url = info.url;
            url_label = _("Repository URL:");
            show_url = true;
            show_provider = true;
            show_username = true;
            show_password = true;
            show_remember = true;
            show_host_key = false;

            if (info.kind == CredentialPromptKind.PASSWORD && info.username != null && info.username != "") {
                username = info.username;
                username_editable = false;
            } else {
                username = (ctx != null && ctx.last_username != null) ? ctx.last_username : (info.username ?? "");
                username_editable = true;
            }

            provider_index = detect_provider_index (info.host);
            cancel_label = _("Cancel");
            submit_label = _("Authenticate");
            update_secret_labels ();
            update_can_submit ();
        }

        public CredentialAnswer build_answer () {
            if (layout == CredentialDialogLayout.HOST_KEY_CONFIRM) {
                return new CredentialAnswer ("yes", false);
            }
            bool rem = show_remember && remember;
            if (prompt_kind == CredentialPromptKind.USERNAME) {
                string? extra_pw = (password != "") ? password : null;
                return new CredentialAnswer (username, rem, extra_pw);
            }
            return new CredentialAnswer (password, rem);
        }

        private void update_secret_labels () {
            if (layout != CredentialDialogLayout.CREDENTIALS || prompt_kind == CredentialPromptKind.GENERIC) {
                return;
            }
            if (provider_index >= 1) {
                password_label = _("Personal Access Token:");
                password_placeholder = _("Enter personal access token");
            } else {
                password_label = _("Password / Token:");
                password_placeholder = _("Enter password or personal access token");
            }
        }

        private void update_can_submit () {
            if (layout == CredentialDialogLayout.HOST_KEY_CONFIRM) {
                can_submit = true;
            } else if (prompt_kind == CredentialPromptKind.USERNAME) {
                can_submit = username.strip () != "";
            } else {
                can_submit = true;
            }
        }

        private static uint detect_provider_index (string host) {
            string low = host.ascii_down ();
            if ("github" in low) return 1;
            if ("gitlab" in low) return 2;
            if ("azure" in low || "visualstudio" in low) return 3;
            if ("bitbucket" in low) return 4;
            return 0;
        }
    }
}
