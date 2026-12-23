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
        /*
         * Whether this build can save credentials itself (libsecret). Without it (Windows) NoGit
         * neither stores credentials nor adds its own credential.helper, and leaves both to the
         * user's git configuration, normally Git Credential Manager.
         */
#if HAVE_LIBSECRET
        public const bool HAS_SECRET_STORE = true;
#else
        public const bool HAS_SECRET_STORE = false;
#endif

        public AskpassServer askpass { get; private set; }
        private AskpassPromptHandler? ui_handler = null;
        private Gee.ArrayList<StoredCredential>? test_saved_override = null;

        public CredentialService (string? custom_runtime_dir = null) {
            askpass = new AskpassServer (custom_runtime_dir);
        }

        /** Overrides `list_saved ()` for deterministic offline UI/viewmodel tests. */
        public void set_test_saved_credentials (Gee.ArrayList<StoredCredential>? items) {
            test_saved_override = items;
        }

        public void set_prompt_handler (AskpassPromptHandler? handler) {
            ui_handler = handler;
        }

#if HAVE_LIBSECRET
        public static Secret.Schema credential_schema () {
            var attrs = new GLib.HashTable<string, Secret.SchemaAttributeType> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", Secret.SchemaAttributeType.STRING);
            attrs.insert ("host", Secret.SchemaAttributeType.STRING);
            attrs.insert ("path", Secret.SchemaAttributeType.STRING);
            attrs.insert ("username", Secret.SchemaAttributeType.STRING);
            return new Secret.Schema.newv ("dev.nogit.NoGit.Credential", Secret.SchemaFlags.NONE, attrs);
        }
#endif

        public async bool is_secret_service_available () {
#if !HAVE_LIBSECRET
            return false;
#else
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
#endif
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
#if !HAVE_LIBSECRET
            return false;
#else
            string label = "NoGit: %s://%s".printf (protocol, host);
            return yield Secret.password_storev (
                credential_schema (),
                (owned) attrs,
                Secret.COLLECTION_DEFAULT,
                label,
                password,
                c
            );
#endif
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
#if !HAVE_LIBSECRET
            return null;
#else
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
#endif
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
#if HAVE_LIBSECRET
            return yield Secret.password_clearv (credential_schema (), (owned) attrs, c);
#else
            return false;
#endif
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
                    append_credential_helper = HAS_SECRET_STORE && (bin != null && bin != "")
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
                    append_credential_helper = HAS_SECRET_STORE
                };
            }
            string tok = askpass.issue_token (repo_key, ui_handler, cancellable);
            issued_token = tok;
            return new NetworkEnv () {
                interactive = true,
                socket_path = askpass.socket_path,
                token = tok,
                askpass_path = bin,
                append_credential_helper = HAS_SECRET_STORE
            };
        }

        public async void configure_local_credential_helper (
            GitOperations ops,
            RepoInfo repo,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? bin = CredentialPrompt.resolve_askpass_binary ();
            if (!HAS_SECRET_STORE || bin == null || bin == "") {
                return;
            }
            string quoted = PathUtil.git_shell_quote_path (bin);
            yield ops.set_config (repo, "credential.helper", "!%s credential".printf (quoted), c);
        }

        public async Gee.ArrayList<StoredCredential> list_saved (GLib.Cancellable? c = null) throws GLib.Error {
            var list = new Gee.ArrayList<StoredCredential> ();
            if (test_saved_override != null) {
                list.add_all (test_saved_override);
                return list;
            }
#if HAVE_LIBSECRET
            if (!(yield is_secret_service_available ())) {
                return list;
            }
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            var items = yield Secret.password_searchv (
                credential_schema (),
                (owned) attrs,
                Secret.SearchFlags.ALL | Secret.SearchFlags.UNLOCK,
                c
            );
            foreach (unowned Secret.Retrievable item in items) {
                var ia = item.get_attributes ();
                list.add (new StoredCredential (
                    ia.lookup ("protocol") ?? "https",
                    ia.lookup ("host") ?? "",
                    ia.lookup ("path") ?? "",
                    ia.lookup ("username") ?? "",
                    ""
                ));
            }
#endif
            return list;
        }

        public static async string check_ssh_agent_status (GLib.Cancellable? c = null) {
            string? sock = GLib.Environment.get_variable ("SSH_AUTH_SOCK");
            if (sock == null || sock.strip () == "") {
                return "SSH_AUTH_SOCK is not set (no SSH agent running)";
            }
            if (!GLib.FileUtils.test (sock, GLib.FileTest.EXISTS)) {
                return "SSH_AUTH_SOCK '%s' does not exist".printf (sock);
            }
            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                var proc = launcher.spawnv ({ "ssh-add", "-l" });
                string? stdout_s = null;
                string? stderr_s = null;
                yield proc.communicate_utf8_async (null, c, out stdout_s, out stderr_s);
                int code = proc.get_exit_status ();
                if (proc.get_if_exited () && code == 0) {
                    int keys = 0;
                    foreach (string line in (stdout_s ?? "").split ("\n")) {
                        if (line.strip () != "") {
                            keys++;
                        }
                    }
                    return "Reachable (%d SSH key%s loaded)".printf (keys, keys == 1 ? "" : "s");
                }
                if (proc.get_if_exited () && code == 1) {
                    return "Reachable (0 keys loaded)";
                }
                return "Error: %s".printf ((stderr_s ?? "unreachable").strip ());
            } catch (GLib.Error e) {
                return "Unable to query ssh-add: %s".printf (e.message);
            }
        }

        public void shutdown () {
            askpass.stop ();
        }
    }
}
