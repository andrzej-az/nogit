using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGitTests;

namespace NoGitTests {

    private delegate bool CondPred ();

    private static void wait_until (string label, owned CondPred pred, int64 timeout_ms = 5000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + timeout_ms * 1000;
        while (!pred ()) {
            if (GLib.get_monotonic_time () >= deadline) {
                error ("Timed out waiting for: %s", label);
            }
            ctx.iteration (false);
            GLib.Thread.usleep (2000);
        }
    }

    private class ShellTestProvider : GLib.Object, AgentProvider {
        private AgentProviderDescriptor _desc;
        private string[] argv;
        private AgentProvider? delegate_parser;

        public ShellTestProvider (string[] argv, AgentProvider? delegate_parser = null) {
            this.argv = argv;
            this.delegate_parser = delegate_parser;
            _desc = new AgentProviderDescriptor (
                AgentProviderId.CLAUDE_CODE, "ShellTest", "bash", false, "test", { "test" }
            );
        }

        public AgentProviderId id { get { return AgentProviderId.CLAUDE_CODE; } }
        public AgentProviderDescriptor descriptor { get { return _desc; } }

        public async AgentProviderDescriptor detect (string? custom_path = null, GLib.Cancellable? c = null) {
            return _desc;
        }

        public string[] build_command (AgentRunRequest req, string? resolved_binary) {
            return argv;
        }

        public void parse_output_line (string line, Gee.List<AgentEvent> out_events, ref string? provider_session_id) {
            if (delegate_parser != null) {
                delegate_parser.parse_output_line (line, out_events, ref provider_session_id);
            } else {
                out_events.add (new AgentEvent (AgentEventKind.PROGRESS, line));
            }
        }
    }

    private static string fixture_path (string name) {
        string? src_root = GLib.Environment.get_variable ("NOGIT_SRC_ROOT");
        if (src_root != null && src_root != "") {
            return GLib.Path.build_filename (src_root, "tests", "fixtures", "agents", name);
        }
        return GLib.Path.build_filename ("tests", "fixtures", "agents", name);
    }

    private static Gee.ArrayList<AgentEvent> parse_fixture (
        AgentProvider provider,
        string filename,
        out string? session_id
    ) {
        session_id = null;
        var list = new Gee.ArrayList<AgentEvent> ();
        string raw;
        try {
            GLib.FileUtils.get_contents (fixture_path (filename), out raw);
        } catch (GLib.Error e) {
            error ("Unable to load fixture %s: %s", filename, e.message);
        }
        foreach (string line in raw.split ("\n")) {
            string t = line.strip ();
            if (t != "") {
                provider.parse_output_line (t, list, ref session_id);
            }
        }
        return list;
    }

    private static void test_claude_codex_parsers_and_commands () {
        var claude = new ClaudeCodeProvider ();
        string? c_sid = null;
        var simple = parse_fixture (claude, "claude_simple.jsonl", out c_sid);
        assert (c_sid == "claude-sess-001");
        assert (simple.size == 5);
        assert (simple[0].kind == AgentEventKind.SESSION_STARTED);
        assert (simple[1].kind == AgentEventKind.TEXT_DELTA && simple[1].text == "Inspecting ");
        assert (simple[3].kind == AgentEventKind.TEXT_MESSAGE);
        assert (simple[4].kind == AgentEventKind.RESULT);
        assert (simple[4].cost_usd > 0.01);
        assert (simple[4].input_tokens == 1200);
        assert (simple[4].output_tokens == 310);

        string? tool_sid = null;
        var tools = parse_fixture (claude, "claude_tool_use.jsonl", out tool_sid);
        assert (tool_sid == "claude-sess-002");
        bool saw_bash = false;
        bool saw_tool_result = false;
        bool saw_raw = false;
        bool saw_plain = false;
        foreach (var ev in tools) {
            if (ev.kind == AgentEventKind.TOOL_USE && ev.tool_name == "Bash") {
                saw_bash = true;
            }
            if (ev.kind == AgentEventKind.TOOL_RESULT && ev.tool_call_id == "tu_bash_1") {
                saw_tool_result = true;
                assert (ev.tool_output != null && ev.tool_output.contains ("Fail: 0"));
            }
            if (ev.kind == AgentEventKind.PROGRESS && ev.text != null && ev.text.contains ("future_provider_event")) {
                saw_raw = true;
            }
            if (ev.kind == AgentEventKind.PROGRESS && ev.text != null && ev.text.contains ("not valid json")) {
                saw_plain = true;
            }
        }
        assert (saw_bash && saw_tool_result && saw_raw && saw_plain);

        var req = new AgentRunRequest ();
        req.model = "opus";
        req.effort = AgentEffort.HIGH;
        req.sandbox = AgentSandboxMode.FULL_ACCESS;
        req.resume_session_id = "sess-abc";
        req.prompt = "Fix bug";
        string[] cmd = claude.build_command (req, "/usr/bin/claude");
        string joined = string.joinv (" ", cmd);
        assert (joined.contains ("--output-format stream-json"));
        assert (joined.contains ("--input-format stream-json"));
        assert (joined.contains ("--permission-mode bypassPermissions"));
        assert (joined.contains ("--resume sess-abc"));

        var req_one = new AgentRunRequest ();
        req_one.max_turns = 1;
        req_one.prompt = "Explain";
        string[] cmd_one = claude.build_command (req_one, "/usr/bin/claude");
        string joined_one = string.joinv (" ", cmd_one);
        assert (joined_one.contains ("--permission-mode plan"));
        assert (joined_one.contains ("--max-turns 1"));
        assert (!joined_one.contains ("--input-format"));
        assert (!joined_one.contains ("Explain"));
        assert (claude.writes_initial_prompt_to_stdin (req_one));
        // Running/building a one-shot request must never disable stdin steering on the shared provider
        assert (claude.supports_stdin_steer ());

        var codex = new CodexProvider ();
        assert (codex.descriptor.experimental);
        assert (!codex.supports_stdin_steer ());
        assert (codex.writes_initial_prompt_to_stdin (req_one));
        string? x_sid = null;
        var x_events = parse_fixture (codex, "codex_simple.jsonl", out x_sid);
        assert (x_sid == "codex-thread-99");
        bool saw_cmd = false;
        bool saw_edit = false;
        bool saw_res = false;
        foreach (var ev in x_events) {
            if (ev.kind == AgentEventKind.TOOL_USE && ev.tool_name == "Bash") {
                saw_cmd = true;
            }
            if (ev.kind == AgentEventKind.TOOL_RESULT && ev.tool_name == "Edit") {
                saw_edit = true;
            }
            if (ev.kind == AgentEventKind.RESULT && ev.output_tokens == 210) {
                saw_res = true;
            }
        }
        assert (saw_cmd && saw_edit && saw_res);

        string? err_sid = null;
        var x_errs = parse_fixture (codex, "codex_error.jsonl", out err_sid);
        assert (err_sid == "codex-thread-err");
        int err_cnt = 0;
        foreach (var ev in x_errs) {
            if (ev.kind == AgentEventKind.ERROR) {
                err_cnt++;
            }
        }
        assert (err_cnt == 2);

        req.working_dir = GLib.File.new_for_path ("/tmp/wt");
        string[] x_cmd = codex.build_command (req, "codex");
        string x_joined = string.joinv (" ", x_cmd);
        assert (x_joined.contains ("exec resume sess-abc --json"));
        assert (x_joined.contains ("--sandbox danger-full-access"));
        assert (x_joined.contains ("model_reasoning_effort=high"));
        assert (x_cmd[x_cmd.length - 1] == "-");
        assert (!x_joined.contains ("Fix bug"));
    }

    private static void test_one_shot_large_stdin_and_invalid_utf8 () {
        var rb = new RepoBuilder ();
        try {
            // 1. Invalid UTF-8 bytes in stdout must not abort reading subsequent valid lines
            string bad_script = Path.build_filename (rb.new_dir ("bad-utf8"), "emit.sh");
            FileUtils.set_contents (bad_script,
                "#!/usr/bin/env bash\n" +
                "printf '{\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"before\"}]}}\\n'\n" +
                "printf 'bad-bytes: \\377\\376\\n'\n" +
                "printf '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"after\"}\\n'\n"
            );
            FileUtils.chmod (bad_script, 0755);
            var bad_prov = new ShellTestProvider ({ bad_script }, new ClaudeCodeProvider ());
            var bad_proc = new AgentProcess (bad_prov, new AgentRunRequest ());
            bool saw_before = false;
            bool saw_after = false;
            bool bad_done = false;
            bad_proc.event_received.connect ((ev) => {
                if (ev.kind == AgentEventKind.TEXT_MESSAGE && ev.text == "before") saw_before = true;
                if (ev.kind == AgentEventKind.RESULT && ev.text == "after") saw_after = true;
            });
            bad_proc.exited.connect ((s, t) => { bad_done = true; });
            bad_proc.start ();
            wait_until ("invalid utf8 stream completed", () => bad_done, 5000);
            assert (saw_before && saw_after);

            // 2. ~195 KiB one-shot prompt sent over stdin succeeds (avoids MAX_ARG_STRLEN ~128 KiB E2BIG)
            //    and leaves supports_stdin_steer() active on ClaudeCodeProvider
            string mock_claude = Path.build_filename (rb.new_dir ("mock-claude"), "claude-stdin");
            FileUtils.set_contents (mock_claude,
                "#!/usr/bin/env bash\n" +
                "bytes=$(wc -c)\n" +
                "printf '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"STDIN_BYTES:%s\"}\\n' \"$bytes\"\n"
            );
            FileUtils.chmod (mock_claude, 0755);

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            settings.set_provider_enabled ("claude", true);
            settings.ai_claude_path = mock_claude;
            var services = new AppServices (new CliBackend (), settings, rb.new_dir ("stdin-xdg"), 0, false, false);

            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < 4000; i++) {
                sb.append ("+ added diff line 0123456789abcdef0123456789abcdef01234\n");
            }
            string big_prompt = sb.str;
            assert (big_prompt.length > 190000);

            string? reply = null;
            services.agents.run_one_shot_async.begin (
                AgentProviderId.CLAUDE_CODE, big_prompt, File.new_for_path ("/tmp"), 30, null,
                (o, r) => {
                    try { reply = services.agents.run_one_shot_async.end (r); }
                    catch (GLib.Error e) { error (e.message); }
                }
            );
            wait_until ("195 KiB one-shot prompt via stdin", () => reply != null, 5000);
            int expected_bytes = big_prompt.length; // format_initial_input preserves trailing '\n'
            assert (reply == "STDIN_BYTES:%d".printf (expected_bytes));
            assert (services.agents.provider_for (AgentProviderId.CLAUDE_CODE).supports_stdin_steer ());

            // 3. Queueing Steer while a large initial prompt is still being written asynchronously
            //    must succeed (returns true) and deliver both payloads in order over stdin.
            string steer_script = Path.build_filename (rb.new_dir ("mock-steer"), "claude-steer");
            FileUtils.set_contents (steer_script,
                "#!/usr/bin/env bash\n" +
                "IFS= read -r l1 || true\n" +
                "IFS= read -r l2 || true\n" +
                "printf '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"LEN1:%d;HAS_STEER:%s\"}\\n' \"${#l1}\" \"$([[ \"$l2\" == *\"Queued follow-up\"* ]] && echo yes || echo no)\"\n"
            );
            FileUtils.chmod (steer_script, 0755);
            var req_steer = new AgentRunRequest ();
            req_steer.prompt = big_prompt;
            req_steer.max_turns = 0; // interactive streaming session
            var sproc = new AgentProcess (new ClaudeCodeProvider (), req_steer, steer_script);
            string? steer_res = null;
            bool sdone = false;
            sproc.event_received.connect ((ev) => {
                if (ev.kind == AgentEventKind.RESULT) {
                    steer_res = ev.text;
                }
            });
            sproc.exited.connect ((s, t) => { sdone = true; });
            sproc.start ();
            bool steer_ok = sproc.send_steer ("Queued follow-up");
            assert (steer_ok);
            wait_until ("queued steer delivered cleanly", () => sdone, 5000);
            assert (steer_res != null && steer_res.contains ("HAS_STEER:yes") && !steer_res.has_prefix ("LEN1:0;"));

            services.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_large_transcript_tail_and_offthread_load () {
        var rb = new RepoBuilder ();
        try {
            string dir = rb.new_dir ("large-transcript-repo");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "README.md", "# Test\n", "Initial");

            string data_dir = rb.new_dir ("large-transcript-xdg");
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, data_dir, 0, false, false);
            RepositorySession? repo = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { repo = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("large transcript repo ready", () => repo != null);

            var sess = services.agents.create_draft_session (repo, AgentProviderId.CLAUDE_CODE, "main");
            string sdir = services.agents.session_dir_for (repo.repo_key, sess.session_id);
            DirUtils.create_with_parents (sdir, 0755);
            string efile = Path.build_filename (sdir, "events.jsonl");

            // Write 12,000 events (~3 MiB) to simulate a large persisted transcript
            var fos = File.new_for_path (efile).replace (null, false, FileCreateFlags.NONE);
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < 12000; i++) {
                sb.append_printf (
                    "{\"kind\":\"progress\",\"text\":\"step-%05d payload 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\"}\n",
                    i
                );
                if (sb.len >= 65536) {
                    size_t w;
                    fos.write_all (sb.str.data, out w);
                    sb.truncate (0);
                }
            }
            if (sb.len > 0) {
                size_t w;
                fos.write_all (sb.str.data, out w);
            }
            fos.close ();

            int64 last_tick = GLib.get_monotonic_time ();
            int64 max_stall_us = 0;
            uint tick_id = GLib.Timeout.add (5, () => {
                int64 now = GLib.get_monotonic_time ();
                int64 gap = now - last_tick - 5000;
                if (gap > max_stall_us) {
                    max_stall_us = gap;
                }
                last_tick = now;
                return GLib.Source.CONTINUE;
            });

            int64 t_call0 = GLib.get_monotonic_time ();
            Gee.ArrayList<AgentEvent>? loaded = null;
            services.agents.load_events_async.begin (repo.repo_key, sess, AgentService.MAX_CACHED_TAIL_EVENTS, null, (o, r) => {
                try { loaded = services.agents.load_events_async.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            int64 sync_dispatch_us = GLib.get_monotonic_time () - t_call0;
            wait_until ("large transcript tail loaded off-thread", () => loaded != null, 5000);
            GLib.Source.remove (tick_id);

            assert (sync_dispatch_us < 10000);
            assert (max_stall_us < 100000);
            assert (loaded.size == AgentService.MAX_CACHED_TAIL_EVENTS);
            assert (loaded[loaded.size - 1].text != null && loaded[loaded.size - 1].text.has_prefix ("step-11999"));
            assert (services.agents.has_older_events (sess.session_id));

            Gee.ArrayList<AgentEvent>? older = null;
            services.agents.load_older_events_async.begin (repo.repo_key, sess, 500, null, (o, r) => {
                try { older = services.agents.load_older_events_async.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("older events loaded", () => older != null, 5000);
            assert (older.size == 500);
            assert (older[older.size - 1].text != null && older[older.size - 1].text.has_prefix ("step-06999"));

            // Unloaded session with large events.jsonl receiving resume/events must not block main thread
            services.shutdown ();
            var settings2 = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            settings2.set_provider_enabled ("claude", true);
            var services2 = new AppServices (new CliBackend (), settings2, data_dir, 0, false, false);
            services2.agents.use_fake_provider = true;
            RepositorySession? repo2 = null;
            services2.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { repo2 = services2.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("repo2 reopened", () => repo2 != null);
            var sess2 = services2.agents.sessions_for (repo2.repo_key).get_item (0) as AgentSession;
            assert (sess2 != null && !services2.agents.has_cached_events (sess2.session_id));

            int64 t_res0 = GLib.get_monotonic_time ();
            bool resumed = false;
            services2.agents.resume_session_async.begin (repo2, sess2, "Fast resume", null, (o, r) => {
                try { services2.agents.resume_session_async.end (r); resumed = true; }
                catch (GLib.Error e) { error (e.message); }
            });
            int64 resume_sync_us = GLib.get_monotonic_time () - t_res0;
            assert (resume_sync_us < 10000);
            wait_until ("resumed unloaded session completed", () => resumed && sess2.status == AgentSessionStatus.IDLE, 5000);
            Gee.ArrayList<AgentEvent>? merged = null;
            services2.agents.load_events_async.begin (repo2.repo_key, sess2, AgentService.MAX_CACHED_TAIL_EVENTS, null, (o, r) => {
                try { merged = services2.agents.load_events_async.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("merged events loaded", () => merged != null, 5000);
            bool saw_tail = false;
            bool saw_live = false;
            foreach (var ev in merged) {
                if (ev.text != null && ev.text.has_prefix ("step-11999")) saw_tail = true;
                if (ev.kind == AgentEventKind.USER_PROMPT && ev.text == "Fast resume") saw_live = true;
            }
            assert (saw_tail && saw_live);
            services2.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_process_env_scrub_huge_line_and_escalation () {
        // 1. Environment scrubbing check
        GLib.Environment.set_variable ("NOGIT_SECRET_TOKEN", "should-be-scrubbed", true);
        GLib.Environment.set_variable ("GIT_ASKPASS", "/tmp/askpass", true);
        GLib.Environment.set_variable ("SSH_ASKPASS", "/tmp/ssh-askpass", true);
        GLib.Environment.set_variable ("GIT_EDITOR", "vim", true);

        var env_prov = new ShellTestProvider ({ "/usr/bin/env" });
        var env_proc = new AgentProcess (env_prov, new AgentRunRequest ());
        var lines = new Gee.ArrayList<string> ();
        bool env_done = false;
        env_proc.event_received.connect ((ev) => {
            if (ev.text != null) {
                lines.add (ev.text);
            }
        });
        env_proc.exited.connect ((s, tail) => {
            env_done = true;
        });
        try {
            env_proc.start ();
        } catch (GLib.Error e) {
            error (e.message);
        }
        wait_until ("env process finished", () => env_done);
        bool saw_term_prompt_zero = false;
        foreach (string l in lines) {
            assert (!l.has_prefix ("NOGIT_SECRET_TOKEN="));
            assert (!l.has_prefix ("GIT_ASKPASS="));
            assert (!l.has_prefix ("SSH_ASKPASS="));
            assert (!l.has_prefix ("GIT_EDITOR="));
            if (l == "GIT_TERMINAL_PROMPT=0") {
                saw_term_prompt_zero = true;
            }
        }
        assert (saw_term_prompt_zero);

        // 2. >64 KiB single NDJSON line worker-thread parsing
        string huge = fixture_path ("claude_huge_line.jsonl");
        var huge_prov = new ShellTestProvider ({ "/bin/cat", huge }, new ClaudeCodeProvider ());
        var huge_proc = new AgentProcess (huge_prov, new AgentRunRequest ());
        string? huge_text = null;
        bool huge_done = false;
        huge_proc.event_received.connect ((ev) => {
            if (ev.kind == AgentEventKind.TEXT_MESSAGE && ev.text != null) {
                huge_text = ev.text;
            }
        });
        huge_proc.exited.connect ((s, t) => {
            huge_done = true;
        });
        try {
            huge_proc.start ();
        } catch (GLib.Error e) {
            error (e.message);
        }
        wait_until ("huge line process finished", () => huge_done, 5000);
        assert (huge_text != null && huge_text.length == 78000);

        // 3. SIGINT-ignoring child stop escalation (SIGINT -> SIGTERM -> SIGKILL)
        var trap_prov = new ShellTestProvider ({
            "/bin/bash", "-c", "trap '' INT; while true; do sleep 0.05; done"
        });
        var trap_proc = new AgentProcess (trap_prov, new AgentRunRequest ());
        trap_proc.stop_int_ms = 60;
        trap_proc.stop_term_ms = 120;
        bool trap_done = false;
        trap_proc.exited.connect ((s, t) => {
            trap_done = true;
        });
        try {
            trap_proc.start ();
        } catch (GLib.Error e) {
            error (e.message);
        }
        bool stop_finished = false;
        trap_proc.stop_async.begin ((o, r) => {
            trap_proc.stop_async.end (r);
            stop_finished = true;
        });
        wait_until ("sigint-ignoring child stopped via escalation", () => trap_done && stop_finished, 5000);
    }

    private static void test_high_rate_stream_main_loop_stall () {
        // 1,000 events emitted at full pipe speed; assert main-loop timer never stalls > 50 ms.
        var prov = new ShellTestProvider ({
            "/bin/bash", "-c",
            "for i in $(seq 1 1000); do printf '{\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"line-'\"$i\"'\"}]}}\\n'; done"
        }, new ClaudeCodeProvider ());
        var proc = new AgentProcess (prov, new AgentRunRequest ());
        int count = 0;
        bool done = false;
        proc.event_received.connect ((ev) => {
            if (ev.kind == AgentEventKind.TEXT_MESSAGE) {
                count++;
            }
        });
        proc.exited.connect ((s, t) => {
            done = true;
        });

        int64 last_tick = GLib.get_monotonic_time ();
        int64 max_stall_us = 0;
        uint tick_id = GLib.Timeout.add (5, () => {
            int64 now = GLib.get_monotonic_time ();
            int64 diff = now - last_tick;
            if (diff > max_stall_us) {
                max_stall_us = diff;
            }
            last_tick = now;
            return GLib.Source.CONTINUE;
        });

        try {
            proc.start ();
        } catch (GLib.Error e) {
            error (e.message);
        }
        wait_until ("1000 agent events delivered", () => done && count == 1000, 10000);
        GLib.Source.remove (tick_id);
        assert (count == 1000);
        // 10x sanity guard; tight 50 ms budget runs in tests/test_perf_budgets.vala (/perf/advanced_targets_and_agent_stream).
        assert (max_stall_us < 500000);
    }

    private static void test_agent_service_lifecycle_recovery_and_safe_delete () {
        var rb = new RepoBuilder ();
        try {
            string dir = rb.new_dir ("agent-service-repo");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "README.md", "# Test\n", "Initial");

            string data_dir = rb.new_dir ("agent-xdg-data");
            var settings = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new AppServices (
                new CliBackend (), settings, data_dir, 0, false, false
            );
            services.agents.use_fake_provider = true;

            RepositorySession? repo = null;
            services.open_repository.begin (GLib.File.new_for_path (dir), null, (o, r) => {
                try { repo = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("repo ready", () => repo != null);

            // Privacy gate: disabled provider is blocked unless user explicitly enables it
            var blocked_sess = services.agents.create_draft_session (repo, AgentProviderId.CLAUDE_CODE, "main");
            services.agents.use_fake_provider = false;
            bool blocked_err = false;
            services.agents.start_session_async.begin (repo, blocked_sess, "Hello", false, null, (o, r) => {
                try {
                    services.agents.start_session_async.end (r);
                } catch (GLib.Error e) {
                    blocked_err = true;
                }
            });
            wait_until ("disabled provider blocked", () => blocked_err);
            services.agents.use_fake_provider = true;
            settings.set_provider_enabled ("claude", true);

            // Start live fake session (worktree + agent/claude-<id> branch + script)
            var sess = services.agents.create_draft_session (repo, AgentProviderId.CLAUDE_CODE, "main");
            string? script_path = GLib.Path.build_filename (data_dir, "script.jsonl");
            GLib.FileUtils.set_contents (script_path,
                "{\"kind\":\"session_started\",\"text\":\"Fake\",\"provider_session_id\":\"fake-1\"}\n" +
                "{\"fake\":\"delay\",\"ms\":25}\n" +
                "{\"kind\":\"text_message\",\"text\":\"First reply\"}\n" +
                "{\"fake\":\"commit\",\"path\":\"feature.txt\",\"content\":\"hello\\n\",\"message\":\"agent: add feature\"}\n" +
                "{\"kind\":\"result\",\"text\":\"Completed\",\"cost_usd\":0.01,\"input_tokens\":50,\"output_tokens\":20}\n"
            );
            // Delete blocked helper test; use built-in fake start -> steer -> stop -> resume -> safety delete
            bool started_ok = false;
            int ev_count = 0;
            ulong sig = services.agents.session_event.connect ((s, ev) => {
                if (s.session_id == sess.session_id) {
                    ev_count++;
                }
            });
            services.agents.start_session_async.begin (repo, sess, "Implement feature", true, null, (o, r) => {
                try {
                    services.agents.start_session_async.end (r);
                    started_ok = true;
                } catch (GLib.Error e) {
                    error (e.message);
                }
            });
            wait_until ("fake agent started", () => started_ok);
            wait_until ("fake agent idle after initial turn", () => sess.status == AgentSessionStatus.IDLE && ev_count >= 5, 5000);
            assert (sess.worktree_path != null && GLib.FileUtils.test (sess.worktree_path, GLib.FileTest.IS_DIR));
            assert (sess.branch_name != null && sess.branch_name.has_prefix ("nogit/agent/claude-"));
            services.agents.disconnect (sig);

            // Resume makes a real commit in the agent worktree
            bool resumed_ok = false;
            services.agents.resume_session_async.begin (repo, sess, "Add note", null, (o, r) => {
                try {
                    services.agents.resume_session_async.end (r);
                    resumed_ok = true;
                } catch (GLib.Error e) {
                    error (e.message);
                }
            });
            wait_until ("resume turn started", () => resumed_ok);
            wait_until ("resume turn completed with commit", () => sess.status == AgentSessionStatus.IDLE && sess.ahead_count >= 1, 5000);

            // Create uncommitted modification inside agent worktree -> check_delete_safety lists both dirty + unmerged
            GLib.FileUtils.set_contents (GLib.Path.build_filename (sess.worktree_path, "dirty.tmp"), "dirty\n");
            AgentDeleteSafety? safety = null;
            services.agents.check_delete_safety_async.begin (repo, sess, null, (o, r) => {
                safety = services.agents.check_delete_safety_async.end (r);
            });
            wait_until ("safety checked", () => safety != null);
            assert (safety.has_worktree && safety.has_branch);
            assert (safety.needs_force);
            assert (safety.dirty_files.size == 1 && safety.unmerged_commits.size >= 1);

            // Non-force delete refuses to destroy dirty worktree
            bool non_force_failed = false;
            services.agents.delete_session_async.begin (repo, sess, true, true, false, null, (o, r) => {
                try {
                    services.agents.delete_session_async.end (r);
                } catch (GLib.Error e) {
                    non_force_failed = true;
                }
            });
            wait_until ("non-force delete rejected", () => non_force_failed);
            assert (GLib.FileUtils.test (sess.worktree_path, GLib.FileTest.IS_DIR));

            // Simulate "running" on disk across restart -> recovery flips to STOPPED and replays events
            sess.status = AgentSessionStatus.RUNNING;
            services.agents.save_session (repo.repo_key, sess);
            services.shutdown ();

            var settings2 = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            settings2.set_provider_enabled ("claude", true);
            var services2 = new AppServices (
                new CliBackend (), settings2, data_dir, 0, false, false
            );
            services2.agents.use_fake_provider = true;
            RepositorySession? repo2 = null;
            services2.open_repository.begin (GLib.File.new_for_path (dir), null, (o, r) => {
                try { repo2 = services2.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_until ("reopened repo ready", () => repo2 != null);
            var loaded_store = services2.agents.sessions_for (repo2.repo_key);
            AgentSession? recovered = null;
            for (uint i = 0; i < loaded_store.get_n_items (); i++) {
                var s = loaded_store.get_item (i) as AgentSession;
                if (s != null && s.session_id == sess.session_id) {
                    recovered = s;
                }
            }
            assert (recovered != null);
            assert (recovered.status == AgentSessionStatus.STOPPED);
            var replayed = services2.agents.events_for (repo2.repo_key, recovered);
            assert (replayed.size >= 5);

            // Force delete after explicit second confirmation cleans everything up
            bool deleted_ok = false;
            services2.agents.delete_session_async.begin (repo2, recovered, true, true, true, null, (o, r) => {
                try {
                    services2.agents.delete_session_async.end (r);
                    deleted_ok = true;
                } catch (GLib.Error e) {
                    error (e.message);
                }
            });
            wait_until ("force delete completed", () => deleted_ok, 5000);
            assert (!GLib.FileUtils.test (recovered.worktree_path, GLib.FileTest.EXISTS));

            // Delete Session, Keep Branch removes worktree cleanly so switching to the kept branch succeeds
            var keep_sess = services2.agents.create_draft_session (repo2, AgentProviderId.CLAUDE_CODE, "main");
            bool keep_started = false;
            services2.agents.start_session_async.begin (repo2, keep_sess, "Branch to keep", true, null, (o, r) => {
                try {
                    services2.agents.start_session_async.end (r);
                    keep_started = true;
                } catch (GLib.Error e) {
                    error (e.message);
                }
            });
            wait_until ("keep_sess started", () => keep_started);
            wait_until ("keep_sess idle", () => keep_sess.status == AgentSessionStatus.IDLE, 5000);
            string kept_branch = keep_sess.branch_name;
            string kept_wt = keep_sess.worktree_path;
            assert (kept_branch != null && kept_branch != "");
            rb.commit_file (kept_wt, "kept_feature.txt", "kept content\n", "Keep this commit");

            bool keep_del_ok = false;
            services2.agents.delete_session_async.begin (repo2, keep_sess, true, false, false, null, (o, r) => {
                try {
                    services2.agents.delete_session_async.end (r);
                    keep_del_ok = true;
                } catch (GLib.Error e) {
                    error (e.message);
                }
            });
            wait_until ("keep-branch delete finished", () => keep_del_ok, 5000);
            assert (!GLib.FileUtils.test (kept_wt, GLib.FileTest.EXISTS));
            assert (rb.git (dir, { "branch", "--list", kept_branch }).strip () != "");
            rb.git (dir, { "switch", kept_branch });
            assert (GLib.FileUtils.test (Path.build_filename (dir, "kept_feature.txt"), GLib.FileTest.IS_REGULAR));
            rb.git (dir, { "switch", "main" });

            services2.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_windows_launch () {
        // npm cmd-shim (modern %dp0% and older %~dp0 forms) becomes node + script.
        string modern = "@ECHO off\r\nGOTO start\r\n:start\r\nSETLOCAL\r\nCALL :find_dp0\r\n"
            + "endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\"  "
            + "\"%dp0%\\node_modules\\@anthropic-ai\\claude-code\\cli.js\" %*\r\n";
        assert (WindowsLaunch.npm_shim_script (modern, "C:\\npm")
                == "C:\\npm\\node_modules\\@anthropic-ai\\claude-code\\cli.js");
        string older = "@IF EXIST \"%~dp0\\node.exe\" (\r\n  \"%~dp0\\node.exe\"  \"%~dp0\\node_modules\\x\\bin\\x.mjs\" %*\r\n)";
        assert (WindowsLaunch.npm_shim_script (older, "C:\\npm\\") == "C:\\npm\\node_modules\\x\\bin\\x.mjs");
        assert (WindowsLaunch.npm_shim_script ("@echo off\r\nfoo.exe %*\r\n", "C:\\x") == null);
        assert (WindowsLaunch.npm_shim_script ("\"%dp0%\\..\\evil.js\"", "C:\\x") == null);

        try {
            string[] argv = { "C:\\npm\\claude.cmd", "-p", "--model", "opus" };
            string[] got = WindowsLaunch.prepare_windows_argv (argv, modern, "C:\\node\\node.exe");
            assert (got.length == 5);
            assert (got[0] == "C:\\node\\node.exe");
            assert (got[1] == "C:\\npm\\node_modules\\@anthropic-ai\\claude-code\\cli.js");
            assert (got[2] == "-p" && got[4] == "opus");

            // Not a batch file: unchanged.
            string[] exe = { "C:\\bin\\claude.exe", "a&b" };
            assert (WindowsLaunch.prepare_windows_argv (exe, null, null)[1] == "a&b");

            // An unknown batch file with harmless arguments runs as is (spaces get quoted).
            string[] plain = { "C:\\Program Files (x86)\\tool.CMD", "--cwd", "C:\\My Repos\\a&b", "" };
            assert (WindowsLaunch.prepare_windows_argv (plain, "@echo off", null).length == 4);
        } catch (GLib.Error e) {
            error ("prepare_windows_argv: %s", e.message);
        }

        // ... but not with an argument cmd.exe would interpret.
        string[] bad = { "C:\\tools\\agent.bat", "x&calc" };
        bool refused = false;
        try {
            WindowsLaunch.prepare_windows_argv (bad, "@echo off", null);
        } catch (GLib.Error e) {
            refused = true;
        }
        assert (refused);

        assert (WindowsLaunch.is_batch_file ("a.CMD") && WindowsLaunch.is_batch_file ("b.bat"));
        assert (!WindowsLaunch.is_batch_file ("c.exe"));
        assert (WindowsLaunch.cmd_unsafe ("100%") && WindowsLaunch.cmd_unsafe ("say \"hi\""));
        assert (WindowsLaunch.cmd_unsafe ("a|b") && !WindowsLaunch.cmd_unsafe ("a | b"));
        assert (!WindowsLaunch.cmd_unsafe ("--model") && !WindowsLaunch.cmd_unsafe (""));

        // Elsewhere argv passes through untouched, batch file or not.
        if (!PathUtil.WINDOWS_PATHS) {
            try {
                assert (WindowsLaunch.prepare_argv ({ "/usr/bin/x.cmd", "a&b" })[1] == "a&b");
            } catch (GLib.Error e) {
                error ("prepare_argv: %s", e.message);
            }
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/agents/parsers_and_commands", test_claude_codex_parsers_and_commands);
        Test.add_func ("/agents/process_env_huge_line_escalation", test_process_env_scrub_huge_line_and_escalation);
        Test.add_func ("/agents/high_rate_stream_main_loop_stall", test_high_rate_stream_main_loop_stall);
        Test.add_func ("/agents/one_shot_large_stdin_and_invalid_utf8", test_one_shot_large_stdin_and_invalid_utf8);
        Test.add_func ("/agents/large_transcript_tail_and_offthread_load", test_large_transcript_tail_and_offthread_load);
        Test.add_func ("/agents/service_lifecycle_recovery_safe_delete", test_agent_service_lifecycle_recovery_and_safe_delete);
        Test.add_func ("/agents/windows_launch", test_windows_launch);
        return Test.run ();
    }
}
