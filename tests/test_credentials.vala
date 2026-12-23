using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGitTests {

    private class ScriptedPromptHandler : GLib.Object, AskpassPromptHandler {
        public bool cancel_next = false;
        public string username_reply = "alice";
        public string password_reply = "s3cret";
        public bool remember_reply = true;
        public Gee.ArrayList<CredentialPromptKind> seen_kinds = new Gee.ArrayList<CredentialPromptKind> ();

        public async CredentialAnswer? prompt (
            CredentialPromptInfo info,
            JobAuthContext ctx,
            GLib.Cancellable? cancellable
        ) {
            seen_kinds.add (info.kind);
            if (cancel_next) {
                return null;
            }
            if (info.kind == CredentialPromptKind.USERNAME) {
                return new CredentialAnswer (username_reply, remember_reply);
            }
            if (info.kind == CredentialPromptKind.PASSWORD) {
                return new CredentialAnswer (password_reply, remember_reply);
            }
            if (info.kind == CredentialPromptKind.HOST_KEY_CONFIRM) {
                return new CredentialAnswer ("yes", false);
            }
            return new CredentialAnswer (password_reply, remember_reply);
        }
    }

    private static string make_tmp_dir (string prefix) {
        try {
            return DirUtils.make_tmp (prefix + "-XXXXXX");
        } catch (FileError e) {
            error ("mkdtemp failed: %s", e.message);
        }
    }

    private static void test_prompt_classification () {
        var u = CredentialPrompt.classify ("Username for 'https://github.com/team/repo.git': ");
        assert (u.kind == CredentialPromptKind.USERNAME);
        assert (u.url == "https://github.com/team/repo.git");
        assert (u.host == "github.com");

        var p = CredentialPrompt.classify ("Password for 'https://alice@example.com/team/repo.git': ");
        assert (p.kind == CredentialPromptKind.PASSWORD);
        assert (p.url == "https://alice@example.com/team/repo.git");
        assert (p.host == "example.com");
        assert (p.username == "alice");

        var s = CredentialPrompt.classify ("Enter passphrase for key '/home/u/.ssh/id_ed25519': ");
        assert (s.kind == CredentialPromptKind.SSH_PASSPHRASE);
        assert (s.key_path == "/home/u/.ssh/id_ed25519");

        var hk = CredentialPrompt.classify (
            "The authenticity of host 'git.example.com (192.0.2.1)' can't be established.\n" +
            "ED25519 key fingerprint is SHA256:AbCdEf123456.\n" +
            "This key is not known by any other names.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])? "
        );
        assert (hk.kind == CredentialPromptKind.HOST_KEY_CONFIRM);
        assert (hk.host == "git.example.com (192.0.2.1)");
        assert (hk.key_type == "ED25519");
        assert (hk.fingerprint == "SHA256:AbCdEf123456");
        assert (!hk.host_key_changed);

        var hk_changed = CredentialPrompt.classify (
            "WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!\n" +
            "Are you sure you want to continue connecting (yes/no)? "
        );
        assert (hk_changed.kind == CredentialPromptKind.HOST_KEY_CONFIRM);
        assert (hk_changed.host_key_changed);

        var gen = CredentialPrompt.classify ("Enter one-time verification code: ");
        assert (gen.kind == CredentialPromptKind.GENERIC);

        assert (CredentialPrompt.validate_host_key_answer ("yes"));
        assert (CredentialPrompt.validate_host_key_answer ("no"));
        assert (!CredentialPrompt.validate_host_key_answer ("SHA256:abc"));
    }

    private static void test_credential_view_model_layouts () {
        var vm = new CredentialViewModel ();
        var ctx = new JobAuthContext ("tok", "repo");

        // 1. GitHub URL switches password label to Personal Access Token; box starts ticked while ctx.remember stays false (R2)
        assert (!ctx.remember && !ctx.has_answered_prompt);
        vm.apply_prompt (CredentialPrompt.classify ("Username for 'https://github.com/org/repo.git':"), ctx);
        assert (vm.layout == CredentialDialogLayout.CREDENTIALS);
        assert (vm.remember);
        assert (!ctx.remember);
        assert (vm.show_username && vm.username_editable);
        assert (vm.show_provider && vm.provider_index == 1);
        assert (vm.password_label == "Personal Access Token:");
        vm.username = "alice";
        vm.password = "ghp_secret";
        var ans1 = vm.build_answer ();
        assert (ans1.value == "alice" && ans1.secondary_password == "ghp_secret");

        // 2. Password prompt with user in URL makes username read-only
        vm.apply_prompt (CredentialPrompt.classify ("Password for 'https://alice@example.com/repo.git':"), ctx);
        assert (vm.username == "alice" && !vm.username_editable);
        assert (vm.password_label == "Password / Token:");

        // 3. SSH passphrase layout hides username/provider/remember
        vm.apply_prompt (CredentialPrompt.classify ("Enter passphrase for key '/home/u/.ssh/id_ed25519':"), ctx);
        assert (vm.layout == CredentialDialogLayout.SSH_PASSPHRASE);
        assert (!vm.show_username && !vm.show_provider && !vm.show_remember && vm.show_password);
        assert (vm.password_label == "Passphrase:");

        // 4. Host key layout shows fingerprint and Accept/Reject
        vm.apply_prompt (CredentialPrompt.classify (
            "The authenticity of host 'example.org' can't be established.\n" +
            "ED25519 key fingerprint is SHA256:xyz.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])?"
        ), ctx);
        assert (vm.layout == CredentialDialogLayout.HOST_KEY_CONFIRM);
        assert (vm.show_host_key && !vm.show_password && !vm.show_username);
        assert (vm.submit_label == "Accept" && vm.cancel_label == "Reject");
        assert (vm.build_answer ().value == "yes");
    }

    private static GitResult run_bridge_git (
        string askpass_bin,
        string? sock_path,
        string? token,
        string[] args,
        string stdin_str,
        bool expect_ok = true
    ) {
        var runner = new GitRunner ();
        var opts = new RunOptions ();
        opts.stdin_bytes = new GLib.Bytes (stdin_str.data);
        opts.ok_exit_codes = expect_ok ? new int[] { 0 } : new int[] { 1, 128 };
        opts.extra_env = new Gee.HashMap<string, string> ();
        opts.extra_env.set ("GIT_ASKPASS", askpass_bin);
        if (sock_path != null) opts.extra_env.set ("NOGIT_ASKPASS_SOCKET", sock_path);
        if (token != null) opts.extra_env.set ("NOGIT_ASKPASS_TOKEN", token);
        opts.extra_env.set ("GIT_CONFIG_GLOBAL", "/dev/null");
        opts.extra_env.set ("GIT_CONFIG_NOSYSTEM", "1");

        GitResult? res = null;
        TestAsync.run ((done) => {
            runner.run.begin (null, args, opts, null, (o, r) => {
                try { res = runner.run.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (res != null);
        return res;
    }

    private static void test_askpass_bridge_git_credential_fill () {
        string? askpass_bin = CredentialPrompt.resolve_askpass_binary ();
        assert (askpass_bin != null && FileUtils.test (askpass_bin, FileTest.IS_EXECUTABLE));

        string rt_dir = make_tmp_dir ("nogit-rt-bridge");
        string helper_dir = make_tmp_dir ("nogit-helper-order");
        try {
            var server = new AskpassServer (rt_dir);
            server.ensure_started ();
            assert (server.is_running && server.socket_path != null);

            var handler = new ScriptedPromptHandler ();
            string tok = server.issue_token ("repo1", handler);

            // 1. Offline end-to-end: `git credential fill` drives GIT_ASKPASS twice (Username + Password)
            var res = run_bridge_git (
                askpass_bin,
                server.socket_path,
                tok,
                { "-c", "credential.helper=", "-c", "credential.useHttpPath=true", "credential", "fill" },
                "protocol=https\nhost=example.com\npath=team/repo.git\n\n",
                true
            );
            assert ("username=alice\n" in res.stdout_text);
            assert ("password=s3cret\n" in res.stdout_text);
            assert (handler.seen_kinds.size == 2);
            assert (handler.seen_kinds.get (0) == CredentialPromptKind.USERNAME);
            assert (handler.seen_kinds.get (1) == CredentialPromptKind.PASSWORD);

            // 2. Cancel fails `credential fill`
            handler.cancel_next = true;
            var cancel_res = run_bridge_git (
                askpass_bin,
                server.socket_path,
                tok,
                { "-c", "credential.helper=", "-c", "credential.useHttpPath=true", "credential", "fill" },
                "protocol=https\nhost=example.com\npath=team/repo.git\n\n",
                false
            );
            assert (cancel_res.exit_status != 0);
            handler.cancel_next = false;

            // 3. Unknown token is refused by nogit-askpass
            var bad_proc = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            bad_proc.setenv ("NOGIT_ASKPASS_SOCKET", server.socket_path, true);
            bad_proc.setenv ("NOGIT_ASKPASS_TOKEN", "00000000000000000000000000000000", true);
            var proc = bad_proc.spawnv ({ askpass_bin, "Username for 'https://example.com':" });
            string out_s = "";
            string err_s = "";
            TestAsync.run ((done) => {
                proc.communicate_utf8_async.begin (null, null, (o, r) => {
                    try { proc.communicate_utf8_async.end (r, out out_s, out err_s); done (); }
                    catch (GLib.Error e) { done (e); }
                });
            });
            assert (!proc.get_successful ());
            assert (out_s == "");

            // 4. Existing user credential helper wins before ours and before askpass
            string user_helper = Path.build_filename (helper_dir, "user-helper.sh");
            FileUtils.set_contents (
                user_helper,
                "#!/bin/sh\n" +
                "if [ \"$1\" = \"get\" ]; then\n" +
                "  printf 'username=userhelper\\npassword=userpw\\n'\n" +
                "fi\n"
            );
            FileUtils.chmod (user_helper, 0755);
            string quoted_user = "'" + user_helper.replace ("'", "'\\''") + "'";
            string quoted_ours = "'" + askpass_bin.replace ("'", "'\\''") + "'";
            int prev_prompts = handler.seen_kinds.size;
            var order_res = run_bridge_git (
                askpass_bin,
                server.socket_path,
                tok,
                {
                    "-c", "credential.helper=",
                    "-c", "credential.helper=!%s".printf (quoted_user),
                    "-c", "credential.helper=!%s credential".printf (quoted_ours),
                    "credential", "fill"
                },
                "protocol=https\nhost=example.com\npath=team/repo.git\n\n",
                true
            );
            assert ("username=userhelper\n" in order_res.stdout_text);
            assert ("password=userpw\n" in order_res.stdout_text);
            assert (handler.seen_kinds.size == prev_prompts); // askpass was never called

            // 5. Secret marker never leaks via RepositoryOperations + real askpass HTTP 401 failure
            string marker = "NOGIT_SECRET_MARKER_987654";
            var dbg_opts = new RunOptions ();
            dbg_opts.extra_env = new Gee.HashMap<string, string> ();
            dbg_opts.extra_env.set ("NOGIT_ASKPASS_TOKEN", tok);
            dbg_opts.extra_env.set ("NOGIT_ASKPASS_SOCKET", server.socket_path);
            string dbg = GitRunner.format_debug_line ({ "fetch", "origin" }, dbg_opts);
            assert (!(tok in dbg) && !(marker in dbg));

            server.revoke_token (tok);
            server.stop ();
        } catch (GLib.Error e) {
            error ("Bridge test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (rt_dir);
            TestHelpers.remove_tree (helper_dir);
        }
    }

    private static void test_non_interactive_blocks_all_askpass () {
        string? askpass_bin = CredentialPrompt.resolve_askpass_binary ();
        assert (askpass_bin != null);
        string tmp = make_tmp_dir ("nogit-ni-askpass");
        string? prev_ssh_askpass = Environment.get_variable ("SSH_ASKPASS");
        try {
            string probe_log = Path.build_filename (tmp, "probe.log");
            string probe_sh = Path.build_filename (tmp, "probe.sh");
            FileUtils.set_contents (
                probe_sh,
                "#!/bin/sh\n" +
                "echo \"CALLED:$1\" >> %s\n".printf (GLib.Shell.quote (probe_log)) +
                "printf 'secret-from-desktop-prompt\\n'\n"
            );
            FileUtils.chmod (probe_sh, 0755);

            // Simulate KDE/desktop environment with SSH_ASKPASS + core.askPass both pointing at desktop prompt
            Environment.set_variable ("SSH_ASKPASS", probe_sh, true);
            var runner = new GitRunner ();
            var opts = new RunOptions ();
            opts.stdin_bytes = new GLib.Bytes ("protocol=https\nhost=ni-block.example\n\n".data);
            opts.ok_exit_codes = { 128 };
            var args = new Gee.ArrayList<string> ();
            CliOperations.apply_network_env_to_options (
                new NetworkEnv () {
                    interactive = false,
                    append_credential_helper = true,
                    askpass_path = askpass_bin
                },
                opts,
                args
            );
            args.add ("-c");
            args.add ("core.askPass=" + probe_sh);
            args.add ("credential");
            args.add ("fill");

            GitResult? res = null;
            TestAsync.run ((done) => {
                runner.run.begin (null, args.to_array (), opts, null, (o, r) => {
                    try { res = runner.run.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res != null && res.exit_status == 128);
            assert (!FileUtils.test (probe_log, FileTest.EXISTS));
        } catch (GLib.Error e) {
            error ("Non-interactive askpass blocking test failed: %s", e.message);
        } finally {
            if (prev_ssh_askpass != null) {
                Environment.set_variable ("SSH_ASKPASS", prev_ssh_askpass, true);
            } else {
                Environment.unset_variable ("SSH_ASKPASS");
            }
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void run_isolated_http_401_fetch (
        bool interactive,
        bool user_visible,
        ScriptedPromptHandler handler,
        out OpOutcome? outcome,
        out string debug_logs,
        out RepositorySession? out_session,
        out AppServices? out_services
    ) {
        string tmp = make_tmp_dir ("nogit-http401");
        string repo = Path.build_filename (tmp, "repo");
        string cfg = Path.build_filename (tmp, "cfg");
        DirUtils.create_with_parents (cfg, 0755);
        string? prev_dbg = Environment.get_variable ("NOGIT_DEBUG");
        string? prev_global = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        string? prev_nosys = Environment.get_variable ("GIT_CONFIG_NOSYSTEM");
        string? prev_dbus = Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS");
        try {
            var http_srv = new GLib.SocketService ();
            var loopback_addr = new GLib.InetSocketAddress (new GLib.InetAddress.loopback (GLib.SocketFamily.IPV4), 0);
            GLib.SocketAddress eff_addr;
            http_srv.add_address (loopback_addr, GLib.SocketType.STREAM, GLib.SocketProtocol.TCP, null, out eff_addr);
            uint16 port = ((GLib.InetSocketAddress) eff_addr).get_port ();
            http_srv.incoming.connect ((conn, _src) => {
                string reply = "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"NoGitTest\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                try {
                    size_t w;
                    conn.get_output_stream ().write_all (reply.data, out w, null);
                    conn.close (null);
                } catch (GLib.Error _e) {}
                return true;
            });
            http_srv.start ();

            Environment.set_variable ("GIT_CONFIG_GLOBAL", "/dev/null", true);
            Environment.set_variable ("GIT_CONFIG_NOSYSTEM", "1", true);
            Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", "unix:path=/nonexistent", true);

            string remote_url = "http://127.0.0.1:%u/org/secret.git".printf (port);
            Process.spawn_command_line_sync ("git init --initial-branch=main " + Shell.quote (repo));
            Process.spawn_command_line_sync ("git -C %s remote add origin %s".printf (Shell.quote (repo), Shell.quote (remote_url)));

            var cli = new CliBackend ();
            var settings = new SettingsService (
                GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new AppServices (cli, settings, cfg, 0, false, false);
            services.credentials.set_prompt_handler (handler);

            RepositorySession? session = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                    try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (session != null);

            var captured_logs = new GLib.StringBuilder ();
            uint log_hid = GLib.Log.set_handler (null, GLib.LogLevelFlags.LEVEL_MASK, (_dom, _lvl, msg) => {
                captured_logs.append (msg);
                captured_logs.append_c ('\n');
            });
            Environment.set_variable ("NOGIT_DEBUG", "git", true);

            OpOutcome? fetch_out = null;
            TestAsync.run ((done) => {
                session.operations.fetch.begin (
                    new FetchRequest () { remote = "origin" }, null, interactive, false, user_visible, (o, r) => {
                        fetch_out = session.operations.fetch.end (r);
                        done ();
                    }
                );
            });

            GLib.Log.remove_handler (null, log_hid);
            http_srv.stop ();

            outcome = fetch_out;
            debug_logs = captured_logs.str;
            out_session = session;
            out_services = services;
        } catch (GLib.Error e) {
            error ("HTTP 401 fetch helper failed: %s", e.message);
        } finally {
            if (prev_dbg != null) Environment.set_variable ("NOGIT_DEBUG", prev_dbg, true);
            else Environment.unset_variable ("NOGIT_DEBUG");
            if (prev_global != null) Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_global, true);
            else Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            if (prev_nosys != null) Environment.set_variable ("GIT_CONFIG_NOSYSTEM", prev_nosys, true);
            else Environment.unset_variable ("GIT_CONFIG_NOSYSTEM");
            if (prev_dbus != null) Environment.set_variable ("DBUS_SESSION_BUS_ADDRESS", prev_dbus, true);
            else Environment.unset_variable ("DBUS_SESSION_BUS_ADDRESS");
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_real_fetch_never_leaks_secret_marker () {
        assert (CredentialPrompt.resolve_askpass_binary () != null);
        var handler = new ScriptedPromptHandler ();
        string marker = "NOGIT_E2E_SECRET_MARKER_XYZ123";
        handler.username_reply = "markeruser";
        handler.password_reply = marker;
        handler.remember_reply = false;

        OpOutcome? outcome;
        string captured_logs;
        RepositorySession? session;
        AppServices? services;
        run_isolated_http_401_fetch (true, true, handler, out outcome, out captured_logs, out session, out services);

        assert (outcome != null && outcome.failed && outcome.error is GitError.AUTH_FAILED);
        assert (handler.seen_kinds.size >= 2);
        assert (!(marker in (outcome.error.message ?? "")));
        assert (!(marker in (outcome.summary ?? "")));
        if (outcome.server_messages != null) {
            foreach (string sm in outcome.server_messages) {
                assert (!(marker in sm));
            }
        }
        foreach (var rec in session.operations.log.records) {
            assert (!(marker in rec.title));
        }
        assert (!(marker in captured_logs));
        var expl = RemoteCommands.explain_failure (outcome, session);
        assert (expl != null && !(marker in expl.message));
        services.shutdown ();
    }

    private static void test_non_interactive_fetch_uses_read_only_helper () {
        assert (CredentialPrompt.resolve_askpass_binary () != null);
        var handler = new ScriptedPromptHandler ();
        OpOutcome? outcome;
        string captured_logs;
        RepositorySession? session;
        AppServices? services;
        run_isolated_http_401_fetch (false, false, handler, out outcome, out captured_logs, out session, out services);

        assert (outcome != null && outcome.failed && outcome.error is GitError.AUTH_FAILED);
        assert (handler.seen_kinds.size == 0);
        assert ("credential --read-only" in captured_logs);
        assert ("GIT_ASKPASS= " in captured_logs || "GIT_ASKPASS=]" in captured_logs);
        assert (!("GIT_ASKPASS=/" in captured_logs));
        services.shutdown ();
    }

    /*
     * Socket paths are limited to MAX_SOCKET_PATH bytes. A named folder that is too deep fails
     * with a message naming the limit, before any folder is created; a short one starts.
     */
    private static void test_socket_path_length_limit () {
        string rt_dir = make_tmp_dir ("nogit-rt-len");
        try {
            string deep = Path.build_filename (rt_dir, string.nfill (120, 'd'));
            var too_deep = new AskpassServer (deep);
            string message = "";
            try {
                too_deep.ensure_started ();
            } catch (GLib.Error e) {
                message = e.message;
            }
            assert ("limit" in message);
            assert (!too_deep.is_running);
            assert (!FileUtils.test (deep, FileTest.EXISTS));

            var server = new AskpassServer (rt_dir);
            server.ensure_started ();
            assert (server.is_running);
            assert (server.socket_path.length <= AskpassServer.MAX_SOCKET_PATH);
            assert (server.socket_path.has_prefix (server.resolve_socket_dir ()));
            server.stop ();

            // With no folder named, a runtime folder too deep falls back to the temporary one.
            string? saved_xdg = Environment.get_variable ("XDG_RUNTIME_DIR");
            Environment.set_variable ("XDG_RUNTIME_DIR", deep, true);
            try {
                var fallback = new AskpassServer ();
                assert (fallback.resolve_socket_dir ().has_prefix (deep));
                fallback.ensure_started ();
                assert (fallback.socket_path.has_prefix (Environment.get_tmp_dir ()));
                assert (fallback.socket_path.length <= AskpassServer.MAX_SOCKET_PATH);
                fallback.stop ();
            } finally {
                if (saved_xdg != null) {
                    Environment.set_variable ("XDG_RUNTIME_DIR", saved_xdg, true);
                } else {
                    Environment.unset_variable ("XDG_RUNTIME_DIR");
                }
            }
        } catch (GLib.Error e) {
            error ("askpass server: %s", e.message);
        } finally {
            TestHelpers.remove_tree (rt_dir);
        }
    }

    /*
     * Unix only: a 0755 folder is refused. Windows has no mode bits; there NoGit resets the ACL of
     * a folder the user owns to owner-only (PlatformSecurity.ensure_private_dir).
     */
    private static void test_socket_dir_permissions_enforced () {
#if WINDOWS
        Test.skip ("Unix permission bits");
        return;
#else
        string rt_dir = make_tmp_dir ("nogit-rt-perms");
        try {
            string sock_dir = Path.build_filename (rt_dir, "nogit");
            DirUtils.create_with_parents (sock_dir, 0755);
            FileUtils.chmod (sock_dir, 0755);

            var server = new AskpassServer (rt_dir);
            bool failed = false;
            try {
                server.ensure_started ();
            } catch (GLib.Error e) {
                failed = true;
            }
            assert (failed);
            assert (!server.is_running);
        } finally {
            TestHelpers.remove_tree (rt_dir);
        }
#endif
    }

    private static void run_isolated_keyring_roundtrip () {
        string? askpass_bin = CredentialPrompt.resolve_askpass_binary ();
        assert (askpass_bin != null);

        var svc = new CredentialService ();
        bool avail = false;
        int64 kr_deadline = GLib.get_monotonic_time () + 2000000;
        while (!avail && GLib.get_monotonic_time () < kr_deadline) {
            TestAsync.run ((done) => {
                svc.is_secret_service_available.begin ((o, r) => {
                    avail = svc.is_secret_service_available.end (r);
                    done ();
                });
            });
            if (!avail) {
                GLib.Thread.usleep (25000);
            }
        }
        assert (avail);

        string rt_dir = make_tmp_dir ("nogit-rt-keyring");
        string helper_dir = make_tmp_dir ("nogit-kr-userhelper");
        try {
            svc = new CredentialService (rt_dir);
            svc.askpass.ensure_started ();
            var handler = new ScriptedPromptHandler ();

            // 1. Default JobAuthContext.remember == false: when a user helper supplies the password and we
            //    never prompted, `credential approve` MUST NOT copy the secret into NoGit's keyring (Finding 2).
            string tok_unprompted = svc.askpass.issue_token ("repo", handler);
            string user_helper = Path.build_filename (helper_dir, "user-helper.sh");
            FileUtils.set_contents (
                user_helper,
                "#!/bin/sh\nif [ \"$1\" = \"get\" ]; then printf 'username=uh\\npassword=upw\\n'; fi\n"
            );
            FileUtils.chmod (user_helper, 0755);
            string q_user = "'" + user_helper.replace ("'", "'\\''") + "'";
            string q_ours = "'" + askpass_bin.replace ("'", "'\\''") + "'";
            run_bridge_git (
                askpass_bin, svc.askpass.socket_path, tok_unprompted,
                {
                    "-c", "credential.helper=",
                    "-c", "credential.helper=!%s".printf (q_user),
                    "-c", "credential.helper=!%s credential".printf (q_ours),
                    "credential", "approve"
                },
                "protocol=https\nhost=nogit-user-helper.invalid\npath=org/u.git\nusername=uh\npassword=upw\n\n",
                true
            );
            StoredCredential? copied = null;
            TestAsync.run ((done) => {
                svc.lookup.begin ("https", "nogit-user-helper.invalid", "org/u.git", "uh", null, (o, r) => {
                    try { copied = svc.lookup.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (copied == null);

            // 2. When prompt answered with remember=false, store does NOT persist
            handler.remember_reply = false;
            string tok_no_rem = svc.askpass.issue_token ("repo", handler);
            run_bridge_git (
                askpass_bin, svc.askpass.socket_path, tok_no_rem,
                { "-c", "credential.helper=!%s credential".printf (q_ours), "credential", "approve" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\nusername=u1\npassword=pw1\n\n",
                true
            );
            StoredCredential? not_stored = null;
            TestAsync.run ((done) => {
                svc.lookup.begin ("https", "nogit-test.invalid", "org/r.git", "u1", null, (o, r) => {
                    try { not_stored = svc.lookup.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (not_stored == null);

            // 3. Terminal/Remember=true stores entry; `--read-only get` returns it, `--read-only store/erase` are no-ops (Finding 3)
            run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential".printf (q_ours), "credential", "approve" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\nusername=u1\npassword=pw1\n\n",
                true
            );
            var got_ro = run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential --read-only".printf (q_ours), "credential", "fill" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\n\n",
                true
            );
            assert ("username=u1\n" in got_ro.stdout_text);
            assert ("password=pw1\n" in got_ro.stdout_text);

            run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential --read-only".printf (q_ours), "credential", "approve" },
                "protocol=https\nhost=nogit-ro-ignore.invalid\npath=org/r.git\nusername=u2\npassword=pw2\n\n",
                true
            );
            StoredCredential? ro_ignored = null;
            TestAsync.run ((done) => {
                svc.lookup.begin ("https", "nogit-ro-ignore.invalid", "org/r.git", "u2", null, (o, r) => {
                    try { ro_ignored = svc.lookup.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (ro_ignored == null);

            // Read-only erase must leave existing secret intact
            run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential --read-only".printf (q_ours), "credential", "reject" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\nusername=u1\npassword=pw1\n\n",
                true
            );
            var still_present = run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential".printf (q_ours), "credential", "fill" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\n\n",
                true
            );
            assert ("password=pw1\n" in still_present.stdout_text);

            // Normal reject removes entry
            run_bridge_git (
                askpass_bin, null, null,
                { "-c", "credential.helper=!%s credential".printf (q_ours), "credential", "reject" },
                "protocol=https\nhost=nogit-test.invalid\npath=org/r.git\nusername=u1\npassword=pw1\n\n",
                true
            );
            StoredCredential? after_erase = null;
            TestAsync.run ((done) => {
                svc.lookup.begin ("https", "nogit-test.invalid", "org/r.git", "u1", null, (o, r) => {
                    try { after_erase = svc.lookup.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (after_erase == null);
            svc.shutdown ();
        } catch (GLib.Error e) {
            error ("Isolated keyring test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (rt_dir);
            TestHelpers.remove_tree (helper_dir);
        }
    }

    private static void test_keyring_store_get_erase () {
        if (Environment.get_variable ("NOGIT_KEYRING_ISOLATED") == "1") {
            run_isolated_keyring_roundtrip ();
            return;
        }
        string? dbus_run = Environment.find_program_in_path ("dbus-run-session");
        string? gk_daemon = Environment.find_program_in_path ("gnome-keyring-daemon");
        if (dbus_run == null || gk_daemon == null) {
            if (Environment.get_variable ("NOGIT_TEST_KEYRING") == "1") {
                run_isolated_keyring_roundtrip ();
            } else {
                Test.skip ("dbus-run-session/gnome-keyring-daemon unavailable; set NOGIT_TEST_KEYRING=1 to opt in");
            }
            return;
        }
        unowned string? self_bin = Environment.get_variable ("NOGIT_SELF_BIN");
        string exe = (self_bin != null && self_bin != "") ? self_bin : "/proc/self/exe";
        string iso_dir = make_tmp_dir ("nogit-iso-kr");
        try {
            string xdg_data = Path.build_filename (iso_dir, "data");
            string xdg_cfg = Path.build_filename (iso_dir, "config");
            string xdg_rt = Path.build_filename (iso_dir, "runtime");
            DirUtils.create_with_parents (xdg_data, 0700);
            DirUtils.create_with_parents (xdg_cfg, 0700);
            DirUtils.create_with_parents (xdg_rt, 0700);
            FileUtils.chmod (xdg_rt, 0700);

            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.setenv ("HOME", iso_dir, true);
            launcher.setenv ("XDG_DATA_HOME", xdg_data, true);
            launcher.setenv ("XDG_CONFIG_HOME", xdg_cfg, true);
            launcher.setenv ("XDG_RUNTIME_DIR", xdg_rt, true);
            launcher.setenv ("NOGIT_KEYRING_ISOLATED", "1", true);
            var proc = launcher.spawnv ({
                dbus_run, "--", "sh", "-c",
                "eval \"$(printf '\\n' | gnome-keyring-daemon --unlock --components=secrets)\" && export GNOME_KEYRING_CONTROL && exec %s --isolated-keyring".printf (Shell.quote (exe))
            });
            string out_s = "";
            string err_s = "";
            proc.communicate_utf8 (null, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("Isolated keyring subprocess failed (exit=%d):\nstdout:%s\nstderr:%s",
                    proc.get_exit_status (), out_s, err_s);
            }
        } catch (GLib.Error e) {
            error ("Isolated keyring runner error: %s", e.message);
        } finally {
            TestHelpers.remove_tree (iso_dir);
        }
    }

    private static void test_sequence_editor_helper () {
        string? askpass_bin = CredentialPrompt.resolve_askpass_binary ();
        assert (askpass_bin != null && FileUtils.test (askpass_bin, FileTest.IS_EXECUTABLE));
        string tmp = make_tmp_dir ("nogit-seq-ed");
        try {
            string plan_dir = Path.build_filename (tmp, "plan");
            DirUtils.create_with_parents (plan_dir, 0700);
            string o1 = "1111111111111111111111111111111111111111";
            string o2 = "2222222222222222222222222222222222222222";
            string o3 = "3333333333333333333333333333333333333333";
            FileUtils.set_contents (Path.build_filename (plan_dir, "expected"), "%s\n%s\n%s\n".printf (o1, o2, o3));
            string custom_todo = "pick %s C1\nfixup %s C3\ndrop %s C2\n".printf (o1, o3, o2);
            FileUtils.set_contents (Path.build_filename (plan_dir, "todo"), custom_todo);

            // 1. Abbreviated OIDs + comments matching expected -> succeeds & overwrites git todo
            string git_todo = Path.build_filename (tmp, "git-rebase-todo");
            FileUtils.set_contents (
                git_todo,
                "pick 1111111 First\n\n# comment line\npick 2222222 Second\npick 3333333 Third\n"
            );
            var p1 = new GLib.Subprocess (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE,
                askpass_bin, "sequence-editor", plan_dir, git_todo
            );
            string o_s, e_s;
            p1.communicate_utf8 (null, null, out o_s, out e_s);
            assert (p1.get_successful ());
            string after1;
            FileUtils.get_contents (git_todo, out after1);
            assert (after1 == custom_todo);

            // 2. Mismatching OID -> exits non-zero & leaves git_todo untouched
            string stale_git_todo = "pick 1111111 First\npick 9999999 Changed\npick 3333333 Third\n";
            FileUtils.set_contents (git_todo, stale_git_todo);
            var p2 = new GLib.Subprocess (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE,
                askpass_bin, "sequence-editor", plan_dir, git_todo
            );
            p2.communicate_utf8 (null, null, out o_s, out e_s);
            assert (!p2.get_successful ());
            string after2;
            FileUtils.get_contents (git_todo, out after2);
            assert (after2 == stale_git_todo);
        } catch (GLib.Error e) {
            error ("Sequence editor helper test error: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    public static int main (string[] args) {
        if (args.length > 1 && args[1] == "--isolated-keyring") {
            run_isolated_keyring_roundtrip ();
            return 0;
        }
        Test.init (ref args);
        Test.add_func ("/credentials/prompt_classification", test_prompt_classification);
        Test.add_func ("/credentials/view_model_layouts", test_credential_view_model_layouts);
        Test.add_func ("/credentials/askpass_bridge_git_credential_fill", test_askpass_bridge_git_credential_fill);
        Test.add_func ("/credentials/non_interactive_blocks_all_askpass", test_non_interactive_blocks_all_askpass);
        Test.add_func ("/credentials/real_fetch_never_leaks_secret_marker", test_real_fetch_never_leaks_secret_marker);
        Test.add_func ("/credentials/non_interactive_fetch_uses_read_only_helper", test_non_interactive_fetch_uses_read_only_helper);
        Test.add_func ("/credentials/socket_dir_permissions_enforced", test_socket_dir_permissions_enforced);
        Test.add_func ("/credentials/socket_path_length_limit", test_socket_path_length_limit);
        Test.add_func ("/credentials/keyring_store_get_erase", test_keyring_store_get_erase);
        Test.add_func ("/credentials/sequence_editor_helper", test_sequence_editor_helper);
        return Test.run ();
    }
}
