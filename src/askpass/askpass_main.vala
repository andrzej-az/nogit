namespace NoGit.Askpass {

    private static string json_escape (string s) {
        var sb = new GLib.StringBuilder ();
        for (int i = 0; i < s.length; i++) {
            uint8 c = (uint8) s[i];
            switch (c) {
                case '"': sb.append ("\\\""); break;
                case '\\': sb.append ("\\\\"); break;
                case '\b': sb.append ("\\b"); break;
                case '\f': sb.append ("\\f"); break;
                case '\n': sb.append ("\\n"); break;
                case '\r': sb.append ("\\r"); break;
                case '\t': sb.append ("\\t"); break;
                default:
                    if (c < 0x20) {
                        sb.append_printf ("\\u%04x", c);
                    } else {
                        sb.append_c ((char) c);
                    }
                    break;
            }
        }
        return sb.str;
    }

    private static GLib.HashTable<string, string>? parse_flat_json (string raw) {
        string s = raw.strip ();
        if (!s.has_prefix ("{") || !s.has_suffix ("}")) {
            return null;
        }
        var map = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
        int i = 1;
        int n = s.length - 1;
        while (i < n) {
            while (i < n && (((char) s[i]).isspace () || s[i] == ',')) {
                i++;
            }
            if (i >= n) {
                break;
            }
            if (s[i] != '"') {
                return null;
            }
            string? key = read_json_string (s, ref i, n);
            if (key == null) {
                return null;
            }
            while (i < n && ((char) s[i]).isspace ()) {
                i++;
            }
            if (i >= n || s[i] != ':') {
                return null;
            }
            i++;
            while (i < n && ((char) s[i]).isspace ()) {
                i++;
            }
            if (i >= n) {
                return null;
            }
            if (s[i] == '"') {
                string? val = read_json_string (s, ref i, n);
                if (val == null) {
                    return null;
                }
                map.insert (key, val);
            } else {
                int start = i;
                while (i < n && s[i] != ',' && !((char) s[i]).isspace ()) {
                    i++;
                }
                string tok = s.substring (start, i - start);
                map.insert (key, tok);
            }
        }
        return map;
    }

    private static string? read_json_string (string s, ref int i, int n) {
        if (i >= n || s[i] != '"') {
            return null;
        }
        i++;
        var sb = new GLib.StringBuilder ();
        while (i < n) {
            char c = s[i++];
            if (c == '"') {
                return sb.str;
            }
            if (c == '\\') {
                if (i >= n) {
                    return null;
                }
                char esc = s[i++];
                switch (esc) {
                    case '"': sb.append_c ('"'); break;
                    case '\\': sb.append_c ('\\'); break;
                    case '/': sb.append_c ('/'); break;
                    case 'b': sb.append_c ('\b'); break;
                    case 'f': sb.append_c ('\f'); break;
                    case 'n': sb.append_c ('\n'); break;
                    case 'r': sb.append_c ('\r'); break;
                    case 't': sb.append_c ('\t'); break;
                    case 'u':
                        if (i + 4 > n) {
                            return null;
                        }
                        string hex = s.substring (i, 4);
                        i += 4;
                        uint64 code = 0;
                        if (!uint64.try_parse (hex, out code, null, 16)) {
                            return null;
                        }
                        sb.append_unichar ((unichar) code);
                        break;
                    default:
                        sb.append_c (esc);
                        break;
                }
            } else {
                sb.append_c (c);
            }
        }
        return null;
    }

    private static GLib.HashTable<string, string>? send_socket_request (string socket_path, string json_line) {
        try {
            var client = new GLib.SocketClient ();
            var addr = new GLib.UnixSocketAddress (socket_path);
            var conn = client.connect (addr, null);
            var out_stream = conn.get_output_stream ();
            var in_stream = new GLib.DataInputStream (conn.get_input_stream ());
            string payload = json_line + "\n";
            size_t written;
            out_stream.write_all (payload.data, out written, null);
            out_stream.flush (null);
            size_t len;
            string? resp = in_stream.read_line_utf8 (out len, null);
            conn.close (null);
            if (resp == null) {
                return null;
            }
            return parse_flat_json (resp);
        } catch (GLib.Error e) {
            return null;
        }
    }

    private static int run_askpass (string prompt) {
        unowned string? socket_path = GLib.Environment.get_variable ("NOGIT_ASKPASS_SOCKET");
        unowned string? token = GLib.Environment.get_variable ("NOGIT_ASKPASS_TOKEN");
        if (socket_path == null || socket_path == "" || token == null || token == "") {
            return 1;
        }
        string req = "{\"op\":\"askpass\",\"token\":\"%s\",\"prompt\":\"%s\"}".printf (
            json_escape (token),
            json_escape (prompt)
        );
        var resp = send_socket_request (socket_path, req);
        if (resp == null) {
            return 1;
        }
        if (resp.lookup ("ok") != "true") {
            return 1;
        }
        string? answer = resp.lookup ("answer");
        if (answer == null) {
            return 1;
        }
        GLib.stdout.puts (answer);
        GLib.stdout.putc ('\n');
        GLib.stdout.flush ();
        return 0;
    }

#if HAVE_LIBSECRET
    private static Secret.Schema build_schema () {
        var attrs = new GLib.HashTable<string, Secret.SchemaAttributeType> (GLib.str_hash, GLib.str_equal);
        attrs.insert ("protocol", Secret.SchemaAttributeType.STRING);
        attrs.insert ("host", Secret.SchemaAttributeType.STRING);
        attrs.insert ("path", Secret.SchemaAttributeType.STRING);
        attrs.insert ("username", Secret.SchemaAttributeType.STRING);
        return new Secret.Schema.newv ("dev.nogit.NoGit.Credential", Secret.SchemaFlags.NONE, attrs);
    }
#endif

#if WINDOWS
    /* MinGW has no gio-unix streams; git sends plain `key=value` lines, so C stdio suffices. */
    private static string? read_stdin_line () throws GLib.Error {
        return GLib.stdin.read_line ();
    }
#else
    private static GLib.DataInputStream? stdin_reader = null;

    private static string? read_stdin_line () throws GLib.Error {
        if (stdin_reader == null) {
            stdin_reader = new GLib.DataInputStream (new GLib.UnixInputStream (0, false));
        }
        size_t len;
        return stdin_reader.read_line_utf8 (out len, null);
    }
#endif

    private static GLib.HashTable<string, string> read_credential_stdin () {
        var map = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
        while (true) {
            try {
                string? line = read_stdin_line ();
                if (line == null) {
                    break;
                }
                string clean = line.chomp ();
                if (clean == "") {
                    break;
                }
                int eq = clean.index_of_char ('=');
                if (eq > 0) {
                    string k = clean.substring (0, eq);
                    string v = clean.substring (eq + 1);
                    map.insert (k, v);
                }
            } catch (GLib.Error e) {
                break;
            }
        }
        if (map.lookup ("url") != null && (map.lookup ("protocol") == null || map.lookup ("host") == null)) {
            try {
                var uri = GLib.Uri.parse (map.lookup ("url"), GLib.UriFlags.NONE);
                if (map.lookup ("protocol") == null && uri.get_scheme () != null) {
                    map.insert ("protocol", uri.get_scheme ());
                }
                if (map.lookup ("host") == null && uri.get_host () != null) {
                    int port = uri.get_port ();
                    string h = port > 0 ? "%s:%d".printf (uri.get_host (), port) : uri.get_host ();
                    map.insert ("host", h);
                }
                if (map.lookup ("path") == null && uri.get_path () != null) {
                    string p = uri.get_path ();
                    if (p.has_prefix ("/")) {
                        p = p.substring (1);
                    }
                    if (p != "") {
                        map.insert ("path", p);
                    }
                }
                if (map.lookup ("username") == null && uri.get_user () != null && uri.get_user () != "") {
                    map.insert ("username", uri.get_user ());
                }
            } catch (GLib.Error e) {
                // ignore malformed URL
            }
        }
        return map;
    }

#if HAVE_LIBSECRET
    private static bool should_remember_for_job (string protocol, string host, string username) {
        unowned string? socket_path = GLib.Environment.get_variable ("NOGIT_ASKPASS_SOCKET");
        unowned string? token = GLib.Environment.get_variable ("NOGIT_ASKPASS_TOKEN");
        if (socket_path == null || socket_path == "" || token == null || token == "") {
            // Outside an interactive NoGit job (terminal git): behave like a normal helper and store.
            return true;
        }
        string req = "{\"op\":\"should_remember\",\"token\":\"%s\",\"protocol\":\"%s\",\"host\":\"%s\",\"username\":\"%s\"}".printf (
            json_escape (token),
            json_escape (protocol),
            json_escape (host),
            json_escape (username)
        );
        var resp = send_socket_request (socket_path, req);
        if (resp == null || resp.lookup ("ok") != "true") {
            return false;
        }
        return resp.lookup ("remember") == "true";
    }
#endif

    private static int run_credential (string action, bool read_only = false) {
#if HAVE_LIBSECRET
        var input = read_credential_stdin ();
        string protocol = input.lookup ("protocol") ?? "";
        string host = input.lookup ("host") ?? "";
        if (protocol == "" || host == "") {
            return 0;
        }
        string? path = input.lookup ("path");
        string? username = input.lookup ("username");
        string? password = input.lookup ("password");
        var schema = build_schema ();

        if (action == "get") {
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            if (path != null && path != "") {
                attrs.insert ("path", path);
            }
            if (username != null && username != "") {
                attrs.insert ("username", username);
            }
            Secret.SearchFlags flags = read_only
                ? Secret.SearchFlags.LOAD_SECRETS
                : (Secret.SearchFlags.UNLOCK | Secret.SearchFlags.LOAD_SECRETS);
            try {
                var items = Secret.password_searchv_sync (
                    schema,
                    attrs,
                    flags,
                    null
                );
                if (items != null && items.length () > 0) {
                    var item = items.data;
                    if (read_only && (item is Secret.Item) && ((Secret.Item) item).get_locked ()) {
                        return 0;
                    }
                    var item_attrs = item.get_attributes ();
                    string? stored_user = item_attrs.lookup ("username");
                    Secret.Value? sec = item.retrieve_secret_sync (null);
                    string? stored_pw = (sec != null) ? sec.get_text () : null;
                    if (stored_pw != null) {
                        if ((username == null || username == "") && stored_user != null && stored_user != "") {
                            GLib.stdout.printf ("username=%s\n", stored_user);
                        }
                        GLib.stdout.printf ("password=%s\n", stored_pw);
                        GLib.stdout.flush ();
                    }
                }
            } catch (GLib.Error e) {
                // No Secret Service or locked: exit 0 without output so git falls back cleanly.
            }
            return 0;
        }

        if (read_only) {
            return 0;
        }

        if (action == "store") {
            if (password == null || password == "") {
                return 0;
            }
            if (!should_remember_for_job (protocol, host, username ?? "")) {
                return 0;
            }
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            attrs.insert ("path", path ?? "");
            attrs.insert ("username", username ?? "");
            string label = "NoGit: %s://%s".printf (protocol, host);
            try {
                Secret.password_storev_sync (
                    schema,
                    attrs,
                    Secret.COLLECTION_DEFAULT,
                    label,
                    password,
                    null
                );
            } catch (GLib.Error e) {
                // Ignore Secret Service errors in headless environments
            }
            return 0;
        }

        if (action == "erase") {
            var attrs = new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
            attrs.insert ("protocol", protocol);
            attrs.insert ("host", host);
            if (path != null && path != "") {
                attrs.insert ("path", path);
            }
            if (username != null && username != "") {
                attrs.insert ("username", username);
            }
            try {
                Secret.password_clearv_sync (schema, attrs, null);
            } catch (GLib.Error e) {
                // Ignore
            }
            return 0;
        }

        return 1;
#else
        // Built without a secret store (Windows): answer nothing, so git falls through to the
        // next helper, normally Git Credential Manager.
        read_credential_stdin ();
        return 0;
#endif
    }

    private static GLib.GenericArray<string> extract_git_todo_oids (string raw) {
        var oids = new GLib.GenericArray<string> ();
        foreach (string line in raw.split ("\n")) {
            string s = line.strip ();
            if (s == "" || s.has_prefix ("#")) {
                continue;
            }
            int sp = 0;
            while (sp < s.length && !((char) s[sp]).isspace ()) {
                sp++;
            }
            string verb = s.substring (0, sp);
            if (verb != "pick" && verb != "p"
                && verb != "reword" && verb != "r"
                && verb != "edit" && verb != "e"
                && verb != "squash" && verb != "s"
                && verb != "fixup" && verb != "f"
                && verb != "drop" && verb != "d") {
                continue;
            }
            while (sp < s.length && ((char) s[sp]).isspace ()) {
                sp++;
            }
            int end = sp;
            while (end < s.length && !((char) s[end]).isspace ()) {
                end++;
            }
            if (end > sp) {
                oids.add (s.substring (sp, end - sp).ascii_down ());
            }
        }
        return oids;
    }

    private static int run_sequence_editor (string plan_dir, string git_todo_path) {
        string exp_path = GLib.Path.build_filename (plan_dir, "expected");
        string todo_path = GLib.Path.build_filename (plan_dir, "todo");
        try {
            string exp_raw;
            GLib.FileUtils.get_contents (exp_path, out exp_raw);
            string git_raw;
            GLib.FileUtils.get_contents (git_todo_path, out git_raw);
            string new_todo;
            GLib.FileUtils.get_contents (todo_path, out new_todo);

            var expected = new GLib.GenericArray<string> ();
            foreach (string line in exp_raw.split ("\n")) {
                string t = line.strip ().ascii_down ();
                if (t != "") {
                    expected.add (t);
                }
            }
            var actual = extract_git_todo_oids (git_raw);
            if (expected.length == 0 || expected.length != actual.length) {
                GLib.stderr.printf (
                    "sequence-editor mismatch: expected %d commits, got %d.\n",
                    expected.length, actual.length
                );
                return 1;
            }
            for (int i = 0; i < expected.length; i++) {
                string e = expected[i];
                string a = actual[i];
                if (a.length < 4 || (!e.has_prefix (a) && !a.has_prefix (e))) {
                    GLib.stderr.printf (
                        "sequence-editor mismatch at index %d (%s vs %s).\n", i, e, a
                    );
                    return 1;
                }
            }
            GLib.FileUtils.set_contents (git_todo_path, new_todo);
            return 0;
        } catch (GLib.Error e) {
            GLib.stderr.printf ("sequence-editor failed: %s\n", e.message);
            return 1;
        }
    }

    public static int main (string[] args) {
        if (args.length >= 4 && args[1] == "sequence-editor") {
            return run_sequence_editor (args[2], args[3]);
        }
        if (args.length >= 3 && args[1] == "credential") {
            bool read_only = (GLib.Environment.get_variable ("NOGIT_CREDENTIAL_READ_ONLY") == "1");
            string? action = null;
            for (int i = 2; i < args.length; i++) {
                if (args[i] == "--read-only") {
                    read_only = true;
                } else if (action == null) {
                    action = args[i];
                }
            }
            if (action != null) {
                return run_credential (action, read_only);
            }
            return 1;
        }
        if (args.length >= 2) {
            return run_askpass (args[1]);
        }
        return 1;
    }
}
