using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public class CredentialAnswer : GLib.Object {
        public string value { get; set; default = ""; }
        public string? secondary_password { get; set; default = null; }
        public bool remember { get; set; default = true; }

        public CredentialAnswer (string value, bool remember = true, string? secondary_password = null) {
            this.value = value;
            this.remember = remember;
            this.secondary_password = secondary_password;
        }
    }

    public class JobAuthContext : GLib.Object {
        public string token { get; construct; }
        public string? repo_key { get; construct; }
        /** Default false: only remember when the credential dialog is answered with Remember ticked. */
        public bool remember { get; set; default = false; }
        public bool has_answered_prompt { get; set; default = false; }
        public string? last_username { get; set; default = null; }
        public string? cached_password { get; set; default = null; }
        public int prompt_count { get; set; default = 0; }

        public JobAuthContext (string token, string? repo_key) {
            Object (token: token, repo_key: repo_key);
        }
    }

    public interface AskpassPromptHandler : GLib.Object {
        public abstract async CredentialAnswer? prompt (
            CredentialPromptInfo info,
            JobAuthContext ctx,
            GLib.Cancellable? cancellable
        );
    }

    /**
     * Local Unix-socket server answering `nogit-askpass` requests for interactive
     * network jobs. Starts lazily on first interactive job, issues 128-bit per-job
     * tokens, verifies 0700 directory ownership/mode, and revokes tokens on job end.
     */
    public class AskpassServer : GLib.Object {
        private class TokenEntry : GLib.Object {
            public JobAuthContext ctx;
            public AskpassPromptHandler? handler;
            public GLib.Cancellable? cancellable;

            public TokenEntry (JobAuthContext ctx, AskpassPromptHandler? handler, GLib.Cancellable? c) {
                this.ctx = ctx;
                this.handler = handler;
                this.cancellable = c;
            }
        }

        private static int next_instance_id = 0;

        public string? custom_runtime_dir { get; construct; }
        public string? socket_path { get; private set; default = null; }
        public bool is_running { get { return service != null; } }
        public int active_token_count { get { return tokens.size; } }
        public int total_tokens_issued { get; private set; default = 0; }
        public int total_tokens_revoked { get; private set; default = 0; }

        private GLib.SocketService? service = null;
        private Gee.HashMap<string, TokenEntry> tokens = new Gee.HashMap<string, TokenEntry> ();
        private int instance_seq;

        public AskpassServer (string? custom_runtime_dir = null) {
            Object (custom_runtime_dir: custom_runtime_dir);
        }

        construct {
            instance_seq = GLib.AtomicInt.add (ref next_instance_id, 1) + 1;
        }

        public string resolve_socket_dir () {
            string? base_dir = custom_runtime_dir;
            if (base_dir == null || base_dir == "") {
                unowned string? xdg = GLib.Environment.get_variable ("XDG_RUNTIME_DIR");
                base_dir = (xdg != null && xdg != "") ? xdg : GLib.Environment.get_tmp_dir ();
            }
            return GLib.Path.build_filename (base_dir, "nogit");
        }

        public void ensure_started () throws GLib.Error {
            if (service != null) {
                return;
            }
            string sock_dir = resolve_socket_dir ();
            ensure_secure_dir (sock_dir);

            string sock_file = (instance_seq == 1)
                ? "askpass-%d.sock".printf ((int) Posix.getpid ())
                : "askpass-%d-%d.sock".printf ((int) Posix.getpid (), instance_seq);
            string path = GLib.Path.build_filename (sock_dir, sock_file);
            GLib.FileUtils.unlink (path);

            var svc = new GLib.SocketService ();
            var addr = new GLib.UnixSocketAddress (path);
            GLib.SocketAddress effective;
            svc.add_address (addr, GLib.SocketType.STREAM, GLib.SocketProtocol.DEFAULT, null, out effective);
            GLib.FileUtils.chmod (path, 0600);
            svc.incoming.connect (on_incoming);
            svc.start ();
            service = svc;
            socket_path = path;
        }

        public void stop () {
            tokens.clear ();
            if (service != null) {
                service.stop ();
                service.close ();
                service = null;
            }
            if (socket_path != null) {
                GLib.FileUtils.unlink (socket_path);
                socket_path = null;
            }
        }

        public string issue_token (
            string? repo_key,
            AskpassPromptHandler? handler,
            GLib.Cancellable? cancellable = null
        ) {
            string tok = generate_token ();
            var ctx = new JobAuthContext (tok, repo_key);
            tokens.set (tok, new TokenEntry (ctx, handler, cancellable));
            total_tokens_issued++;
            return tok;
        }

        public void revoke_token (string? token) {
            if (token != null && tokens.unset (token)) {
                total_tokens_revoked++;
            }
        }

        private static void ensure_secure_dir (string sock_dir) throws GLib.Error {
            if (!GLib.FileUtils.test (sock_dir, GLib.FileTest.EXISTS)) {
                if (GLib.DirUtils.create_with_parents (sock_dir, 0700) != 0) {
                    throw new GitError.FAILED ("Unable to create askpass socket directory '%s'.", sock_dir);
                }
                GLib.FileUtils.chmod (sock_dir, 0700);
            }
            var dir_file = GLib.File.new_for_path (sock_dir);
            var info = dir_file.query_info (
                "standard::type,unix::mode,unix::uid",
                GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                null
            );
            if (info.get_file_type () != GLib.FileType.DIRECTORY) {
                throw new GitError.FAILED ("Askpass socket path '%s' is not a directory.", sock_dir);
            }
            uint32 uid = info.get_attribute_uint32 ("unix::uid");
            if (uid != (uint32) Posix.getuid ()) {
                throw new GitError.FAILED ("Askpass socket directory '%s' is owned by another user.", sock_dir);
            }
            uint32 mode = info.get_attribute_uint32 ("unix::mode") & 0777;
            if (mode != 0700) {
                throw new GitError.FAILED (
                    "Askpass socket directory '%s' has insecure permissions %04o (expected 0700).",
                    sock_dir, mode
                );
            }
        }

        private static string generate_token () {
            uint8[] bytes = new uint8[16];
            bool filled = false;
            try {
                var f = GLib.File.new_for_path ("/dev/urandom");
                var stream = f.read (null);
                size_t bytes_read = 0;
                filled = stream.read_all (bytes, out bytes_read, null) && bytes_read == 16;
                stream.close (null);
            } catch (GLib.Error e) {
                filled = false;
            }
            if (!filled) {
                for (int i = 0; i < 4; i++) {
                    uint32 r = GLib.Random.next_int ();
                    bytes[i * 4] = (uint8) (r & 0xff);
                    bytes[i * 4 + 1] = (uint8) ((r >> 8) & 0xff);
                    bytes[i * 4 + 2] = (uint8) ((r >> 16) & 0xff);
                    bytes[i * 4 + 3] = (uint8) ((r >> 24) & 0xff);
                }
            }
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < 16; i++) {
                sb.append_printf ("%02x", bytes[i]);
            }
            return sb.str;
        }

        private bool on_incoming (GLib.SocketConnection conn, GLib.Object? source_object) {
            handle_connection.begin (conn);
            return true;
        }

        private async void handle_connection (GLib.SocketConnection conn) {
            try {
                var dis = new GLib.DataInputStream (conn.get_input_stream ());
                size_t len;
                string? line = yield dis.read_line_utf8_async (GLib.Priority.DEFAULT, null, out len);
                if (line == null) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                var parser = new Json.Parser ();
                parser.load_from_data (line, -1);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                var obj = root.get_object ();
                string? token = obj.has_member ("token") ? obj.get_string_member ("token") : null;
                string? op = obj.has_member ("op") ? obj.get_string_member ("op") : null;
                if (token == null || !tokens.has_key (token)) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                var entry = tokens.get (token);
                if (op == "should_remember") {
                    yield write_remember_reply (conn, entry.ctx.remember);
                    return;
                }
                if (op != "askpass") {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                string prompt_str = obj.has_member ("prompt") ? (obj.get_string_member ("prompt") ?? "") : "";
                var info = CredentialPrompt.classify (prompt_str);
                entry.ctx.prompt_count++;

                if (info.kind == CredentialPromptKind.PASSWORD && entry.ctx.cached_password != null) {
                    string pw = entry.ctx.cached_password;
                    entry.ctx.cached_password = null;
                    yield write_json_reply (conn, true, pw, entry.ctx.remember);
                    return;
                }

                if (entry.handler == null) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }

                var ans = yield entry.handler.prompt (info, entry.ctx, entry.cancellable);
                if (ans == null) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                if (info.kind == CredentialPromptKind.HOST_KEY_CONFIRM
                    && !CredentialPrompt.validate_host_key_answer (ans.value)) {
                    yield write_json_reply (conn, false, null, false);
                    return;
                }
                entry.ctx.remember = ans.remember;
                entry.ctx.has_answered_prompt = true;
                if (info.kind == CredentialPromptKind.USERNAME) {
                    entry.ctx.last_username = ans.value;
                    if (ans.secondary_password != null && ans.secondary_password != "") {
                        entry.ctx.cached_password = ans.secondary_password;
                    }
                }
                yield write_json_reply (conn, true, ans.value, ans.remember);
            } catch (GLib.Error e) {
                try {
                    yield write_json_reply (conn, false, null, false);
                } catch (GLib.Error _e) {
                    // ignore
                }
            } finally {
                try {
                    yield conn.close_async (GLib.Priority.DEFAULT, null);
                } catch (GLib.Error _e) {
                    // ignore
                }
            }
        }

        private static async void write_json_reply (
            GLib.SocketConnection conn,
            bool ok,
            string? answer,
            bool remember
        ) throws GLib.Error {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("ok");
            builder.add_boolean_value (ok);
            if (ok && answer != null) {
                builder.set_member_name ("answer");
                builder.add_string_value (answer);
                builder.set_member_name ("remember");
                builder.add_boolean_value (remember);
            }
            builder.end_object ();
            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            string line = gen.to_data (null) + "\n";
            size_t written;
            yield conn.get_output_stream ().write_all_async (line.data, GLib.Priority.DEFAULT, null, out written);
        }

        private static async void write_remember_reply (
            GLib.SocketConnection conn,
            bool remember
        ) throws GLib.Error {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("ok");
            builder.add_boolean_value (true);
            builder.set_member_name ("remember");
            builder.add_boolean_value (remember);
            builder.end_object ();
            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            string line = gen.to_data (null) + "\n";
            size_t written;
            yield conn.get_output_stream ().write_all_async (line.data, GLib.Priority.DEFAULT, null, out written);
        }
    }
}
