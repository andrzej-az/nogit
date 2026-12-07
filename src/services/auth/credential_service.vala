using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public class StoredCredential : GLib.Object {
        public string protocol { get; construct; }
        public string host { get; construct; }
        public string path { get; construct; }
        public string username { get; construct; }
        public string password { get; construct; }

        public StoredCredential (string protocol, string host, string path, string username, string password) {
            Object (protocol: protocol, host: host, path: path, username: username, password: password);
        }
    }

    /**
     * Bridges {@link AskpassServer} to the UI prompt dialog and manages libsecret storage
     * under schema `dev.nogit.NoGit.Credential`.
     */
    public class CredentialService : GLib.Object {
        public AskpassServer askpass { get; private set; }
        private AskpassPromptHandler? ui_handler = null;

        public CredentialService (string? custom_runtime_dir = null) {
            askpass = new AskpassServer (custom_runtime_dir);
        }

        public void set_prompt_handler (AskpassPromptHandler? handler) {
            ui_handler = handler;
        }

        public bool has_prompt_handler () {
            return ui_handler != null;
        }

        public static Secret.Schema credential_schema () {
            var attrs = new GLib.HashTable<string, Secret.SchemaAttributeType> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", Secret.SchemaAttributeType.STRING);
            attrs.insert ("host", Secret.SchemaAttributeType.STRING);
            attrs.insert ("path", Secret.SchemaAttributeType.STRING);
            attrs.insert ("username", Secret.SchemaAttributeType.STRING);
            return new Secret.Schema.newv ("dev.nogit.NoGit.Credential", Secret.SchemaFlags.NONE, attrs);
        }

        public async bool is_secret_service_available () {
            try {
                var conn = yield GLib.Bus.get (GLib.BusType.SESSION, null);
                var res = yield conn.call (
                    "org.freedesktop.DBus",
                    "/org/freedesktop/DBus",
                    "org.freedesktop.DBus",
                    "NameHasOwner",
                    new GLib.Variant ("(s)", "org.freedesktop.secrets"),
                    new GLib.VariantType ("(b)"),
                    GLib.DBusCallFlags.NONE,
                    1000,
                    null
                );
                bool owned_flag = false;
                res.get ("(b)", out owned_flag);
                return owned_flag;
            } catch (GLib.Error e) {
                return false;
            }
        }

        public async bool store (
            string protocol,
            string host,
            string path,
            string username,
            string password,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            attrs.insert ("path", path);
            attrs.insert ("username", username);
            string label = "NoGit: %s://%s".printf (protocol, host);
            return yield Secret.password_storev (
                credential_schema (),
                (owned) attrs,
                Secret.COLLECTION_DEFAULT,
                label,
                password,
                c
            );
        }

        public async StoredCredential? lookup (
            string protocol,
            string host,
            string? path = null,
            string? username = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            if (path != null && path != "") {
                attrs.insert ("path", path);
            }
            if (username != null && username != "") {
                attrs.insert ("username", username);
            }
            var items = yield Secret.password_searchv (
                credential_schema (),
                (owned) attrs,
                Secret.SearchFlags.UNLOCK | Secret.SearchFlags.LOAD_SECRETS,
                c
            );
            if (items == null || items.length () == 0) {
                return null;
            }
            var item = items.data;
            var item_attrs = item.get_attributes ();
            Secret.Value? sec = yield item.retrieve_secret (c);
            string? pw = (sec != null) ? sec.get_text () : null;
            if (pw == null) {
                return null;
            }
            return new StoredCredential (
                item_attrs.lookup ("protocol") ?? protocol,
                item_attrs.lookup ("host") ?? host,
                item_attrs.lookup ("path") ?? "",
                item_attrs.lookup ("username") ?? "",
                pw
            );
        }

        public async bool erase (
            string protocol,
            string host,
            string? path = null,
            string? username = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            if (path != null && path != "") {
                attrs.insert ("path", path);
            }
            if (username != null && username != "") {
                attrs.insert ("username", username);
            }
            return yield Secret.password_clearv (credential_schema (), (owned) attrs, c);
        }

        public NetworkEnv prepare_network_env (
            bool interactive,
            string? repo_key,
            GLib.Cancellable? cancellable,
            out string? issued_token
        ) {
            issued_token = null;
            string? bin = CredentialPrompt.resolve_askpass_binary ();
            if (!interactive) {
                return new NetworkEnv () {
                    interactive = false,
                    askpass_path = bin,
                    append_credential_helper = (bin != null && bin != "")
                };
            }
            if (bin == null) {
                return new NetworkEnv () { interactive = true };
            }
            try {
                askpass.ensure_started ();
            } catch (GLib.Error e) {
                GLib.warning ("AskpassServer failed to start: %s", e.message);
                return new NetworkEnv () {
                    interactive = false,
                    askpass_path = bin,
                    append_credential_helper = true
                };
            }
            string tok = askpass.issue_token (repo_key, ui_handler, cancellable);
            issued_token = tok;
            return new NetworkEnv () {
                interactive = true,
                socket_path = askpass.socket_path,
                token = tok,
                askpass_path = bin,
                append_credential_helper = true
            };
        }

        public async void configure_local_credential_helper (
            GitOperations ops,
            RepoInfo repo,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? bin = CredentialPrompt.resolve_askpass_binary ();
            if (bin == null || bin == "") {
                return;
            }
            string quoted = "'" + bin.replace ("'", "'\\''") + "'";
            yield ops.set_config (repo, "credential.helper", "!%s credential".printf (quoted), c);
        }

        public void shutdown () {
            askpass.stop ();
        }
    }
}
