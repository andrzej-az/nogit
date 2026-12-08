using NoGit.Core;

namespace NoGit.Services {

    /**
     * In-process scripted provider for offline CI workflows, Steer/Stop/Resume tests,
     * and demo mode. Supports optional JSONL script paths (`extra_env["NOGIT_FAKE_SCRIPT"]`)
     * including `{"fake":"commit",...}` directives that create real commits in the worktree.
     */
    public class FakeAgentProvider : GLib.Object, AgentProvider {
        private AgentProviderDescriptor _descriptor;
        private AgentProvider inner_parser = new ClaudeCodeProvider ();

        public FakeAgentProvider () {
            _descriptor = new AgentProviderDescriptor (
                AgentProviderId.CLAUDE_CODE,
                "Fake Agent",
                "builtin-fake-agent",
                false,
                "fake-sonnet",
                { "fake-sonnet", "fake-opus" }
            );
            _descriptor.available = true;
            _descriptor.resolved_path = "builtin://fake";
            _descriptor.version = "fake 1.0";
        }

        public AgentProviderId id { get { return AgentProviderId.CLAUDE_CODE; } }
        public AgentProviderDescriptor descriptor { get { return _descriptor; } }

        public async AgentProviderDescriptor detect (
            string? custom_path = null,
            GLib.Cancellable? c = null
        ) {
            return _descriptor;
        }

        public string[] build_command (AgentRunRequest req, string? resolved_binary) {
            return { "builtin://fake", "--prompt", req.prompt };
        }

        public bool supports_stdin_steer () {
            return true;
        }

        public string? format_steer_input (string message) {
            return message;
        }

        public AgentProcess create_process (AgentRunRequest req, string? resolved_binary) {
            return new FakeAgentProcess (this, req, inner_parser);
        }

        public void parse_output_line (
            string line,
            Gee.List<AgentEvent> out_events,
            ref string? provider_session_id
        ) {
            var ev = AgentEvent.from_json_line (line);
            if (ev != null) {
                if (ev.provider_session_id != null && ev.provider_session_id != "") {
                    provider_session_id = ev.provider_session_id;
                }
                out_events.add (ev);
                return;
            }
            inner_parser.parse_output_line (line, out_events, ref provider_session_id);
        }
    }

    internal class FakeAgentProcess : AgentProcess {
        private AgentRunRequest req;
        private AgentProvider parser;
        private GLib.Cancellable? cancel = null;
        private bool stopped = false;

        public FakeAgentProcess (
            FakeAgentProvider owner,
            AgentRunRequest req,
            AgentProvider parser
        ) {
            base.for_subclass (owner, req, "builtin://fake");
            this.req = req;
            this.parser = parser;
        }

        public override void start () throws GLib.Error {
            if (running) {
                return;
            }
            set_running_from_subclass (true);
            stopped = false;
            cancel = new GLib.Cancellable ();
            run_script.begin ();
        }

        public override bool send_steer (string message) {
            if (!running) {
                return false;
            }
            GLib.Idle.add (() => {
                if (!running || stopped) {
                    return GLib.Source.REMOVE;
                }
                string sid = provider_session_id ?? "fake-session-1";
                emit_event_from_subclass (new AgentEvent (
                    AgentEventKind.TEXT_MESSAGE,
                    "Adjusted plan after steer: %s".printf (message),
                    null, null, null, null, false, sid
                ));
                return GLib.Source.REMOVE;
            });
            return true;
        }

        public override async void stop_async () {
            if (!running) {
                return;
            }
            stopped = true;
            if (cancel != null) {
                cancel.cancel ();
            }
            finish_from_subclass (130, "");
        }

        private async void run_script () {
            try {
                string[] lines = load_script_lines ();
                string? sid = req.resume_session_id ?? "fake-session-1";
                foreach (string raw_line in lines) {
                    if (stopped || (cancel != null && cancel.is_cancelled ())) {
                        return;
                    }
                    string trimmed = raw_line.strip ();
                    if (trimmed == "") {
                        continue;
                    }
                    int delay_ms = 12;
                    if (try_parse_delay (trimmed, out delay_ms)) {
                        yield sleep_ms (delay_ms);
                        continue;
                    }
                    string? commit_path = null;
                    string? commit_content = null;
                    string? commit_msg = null;
                    if (try_parse_commit (trimmed, out commit_path, out commit_content, out commit_msg)) {
                        yield perform_commit (commit_path, commit_content, commit_msg, sid);
                        continue;
                    }
                    yield sleep_ms (10);
                    if (stopped || (cancel != null && cancel.is_cancelled ())) {
                        return;
                    }
                    var parsed = new Gee.ArrayList<AgentEvent> ();
                    var direct = AgentEvent.from_json_line (trimmed);
                    if (direct != null) {
                        if (direct.provider_session_id != null) {
                            sid = direct.provider_session_id;
                        }
                        parsed.add (direct);
                    } else {
                        parser.parse_output_line (trimmed, parsed, ref sid);
                    }
                    foreach (var ev in parsed) {
                        emit_event_from_subclass (ev);
                    }
                }
                if (!stopped) {
                    finish_from_subclass (0, "");
                }
            } catch (GLib.Error e) {
                if (!stopped) {
                    emit_event_from_subclass (new AgentEvent (
                        AgentEventKind.ERROR, e.message, null, null, null, null, true, provider_session_id
                    ));
                    finish_from_subclass (1, e.message);
                }
            }
        }

        private async void sleep_ms (int ms) {
            if (ms <= 0) {
                return;
            }
            GLib.SourceFunc? cb = sleep_ms.callback;
            uint tid = 0;
            ulong cid = 0;
            bool resumed = false;
            if (cancel != null) {
                cid = cancel.connect (() => {
                    cid = 0;
                    if (!resumed) {
                        resumed = true;
                        if (tid != 0) {
                            GLib.Source.remove (tid);
                            tid = 0;
                        }
                        if (cb != null) {
                            var r = (owned) cb;
                            GLib.Idle.add (() => {
                                r ();
                                return GLib.Source.REMOVE;
                            });
                        }
                    }
                });
            }
            tid = GLib.Timeout.add ((uint) ms, () => {
                tid = 0;
                if (!resumed) {
                    resumed = true;
                    if (cb != null) {
                        var r = (owned) cb;
                        r ();
                    }
                }
                return GLib.Source.REMOVE;
            });
            yield;
            if (cancel != null && cid != 0) {
                cancel.disconnect (cid);
                cid = 0;
            }
            if (tid != 0) {
                GLib.Source.remove (tid);
            }
        }

        private async void perform_commit (
            string rel_path,
            string content,
            string message,
            string sid
        ) throws GLib.Error {
            if (req.working_dir == null) {
                return;
            }
            string? wd = req.working_dir.get_path ();
            if (wd == null || wd == "") {
                return;
            }
            emit_event_from_subclass (new AgentEvent (
                AgentEventKind.TOOL_USE, null, "Edit", "fake-edit", rel_path, null, false, sid
            ));
            yield AsyncUtil.run_in_thread<bool> (() => {
                string full = GLib.Path.build_filename (wd, rel_path);
                GLib.DirUtils.create_with_parents (GLib.Path.get_dirname (full), 0755);
                GLib.FileUtils.set_contents (full, content);
                run_git_sync (wd, { "git", "add", "--", rel_path });
                run_git_sync (wd, { "git", "commit", "-m", message });
                return true;
            }, cancel);
            emit_event_from_subclass (new AgentEvent (
                AgentEventKind.TOOL_RESULT, null, "Edit", "fake-edit", rel_path, "Committed: " + message, false, sid
            ));
        }

        private static void run_git_sync (string cwd, string[] argv) throws GLib.Error {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.set_cwd (cwd);
            launcher.unsetenv ("GIT_DIR");
            launcher.unsetenv ("GIT_WORK_TREE");
            launcher.unsetenv ("GIT_INDEX_FILE");
            launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
            if (GLib.Environment.get_variable ("GIT_AUTHOR_NAME") == null) {
                launcher.setenv ("GIT_AUTHOR_NAME", "Fake Agent", false);
                launcher.setenv ("GIT_AUTHOR_EMAIL", "fake@nogit.local", false);
                launcher.setenv ("GIT_COMMITTER_NAME", "Fake Agent", false);
                launcher.setenv ("GIT_COMMITTER_EMAIL", "fake@nogit.local", false);
            }
            string[] full_argv = new string[argv.length + 2];
            full_argv[0] = argv[0];
            full_argv[1] = "-c";
            full_argv[2] = "commit.gpgsign=false";
            for (int i = 1; i < argv.length; i++) {
                full_argv[i + 2] = argv[i];
            }
            var p = launcher.spawnv (full_argv);
            string? out_s = null;
            string? err_s = null;
            p.communicate_utf8 (null, null, out out_s, out err_s);
            if (!p.get_successful ()) {
                throw new GLib.IOError.FAILED ("Fake commit failed: %s", err_s ?? out_s ?? "");
            }
        }

        private string[] load_script_lines () {
            string? script_path = req.extra_env.get ("NOGIT_FAKE_SCRIPT")
                ?? GLib.Environment.get_variable ("NOGIT_FAKE_SCRIPT");
            if (script_path != null && script_path != "" && GLib.FileUtils.test (script_path, GLib.FileTest.IS_REGULAR)) {
                try {
                    string raw;
                    GLib.FileUtils.get_contents (script_path, out raw);
                    return raw.split ("\n");
                } catch (GLib.Error e) {
                }
            }
            if (req.max_turns == 1) {
                string summary = req.prompt.contains ("commit")
                    ? "feat: update workspace implementation"
                    : "Reviewed the staged diff: changes look concise and well-scoped.";
                return {
                    new AgentEvent (AgentEventKind.SESSION_STARTED, "One-shot fake", null, null, null, null, false, "fake-oneshot").to_json_line (),
                    new AgentEvent (AgentEventKind.TEXT_MESSAGE, summary, null, null, null, null, false, "fake-oneshot").to_json_line (),
                    new AgentEvent (AgentEventKind.RESULT, summary, null, null, null, null, false, "fake-oneshot", 0.001, 42, 16, 25).to_json_line ()
                };
            }
            string sid = req.resume_session_id ?? "fake-session-1";
            if (req.resume_session_id != null && req.resume_session_id != "") {
                return {
                    new AgentEvent (AgentEventKind.TEXT_MESSAGE, "Resuming session for: %s".printf (req.prompt), null, null, null, null, false, sid).to_json_line (),
                    """{"fake":"commit","path":"agent_note.txt","content":"Resumed note\n","message":"agent: resumed follow-up"}""",
                    new AgentEvent (AgentEventKind.RESULT, "Resume turn complete", null, null, null, null, false, sid, 0.01, 120, 48, 80).to_json_line ()
                };
            }
            return {
                new AgentEvent (AgentEventKind.SESSION_STARTED, "Fake Agent (fake-sonnet)", null, null, null, null, false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TEXT_MESSAGE, "Inspecting repository for: %s".printf (req.prompt), null, null, null, null, false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TOOL_USE, null, "Read", "call-1", "README.md", null, false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TOOL_RESULT, null, "Read", "call-1", "README.md", "# Repository\n", false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "call-2", "git status -sb", null, false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TOOL_RESULT, null, "Bash", "call-2", "git status -sb", "## main\n", false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.TEXT_MESSAGE, "Ready for feedback or steer instructions.", null, null, null, null, false, sid).to_json_line (),
                new AgentEvent (AgentEventKind.RESULT, "Done", null, null, null, null, false, sid, 0.02, 240, 96, 150).to_json_line ()
            };
        }

        private static bool try_parse_delay (string json, out int ms) {
            ms = 0;
            try {
                var p = new Json.Parser ();
                p.load_from_data (json, -1);
                var r = p.get_root ();
                if (r == null || r.get_node_type () != Json.NodeType.OBJECT) {
                    return false;
                }
                var obj = r.get_object ();
                if (obj.has_member ("fake") && obj.get_string_member ("fake") == "delay") {
                    ms = obj.has_member ("ms") ? (int) obj.get_int_member ("ms") : 10;
                    return true;
                }
            } catch (GLib.Error e) {
            }
            return false;
        }

        private static bool try_parse_commit (
            string json,
            out string? rel_path,
            out string? content,
            out string? message
        ) {
            rel_path = null;
            content = null;
            message = null;
            try {
                var p = new Json.Parser ();
                p.load_from_data (json, -1);
                var r = p.get_root ();
                if (r == null || r.get_node_type () != Json.NodeType.OBJECT) {
                    return false;
                }
                var obj = r.get_object ();
                if (obj.has_member ("fake") && obj.get_string_member ("fake") == "commit") {
                    rel_path = obj.has_member ("path") ? obj.get_string_member ("path") : "agent_change.txt";
                    content = obj.has_member ("content") ? obj.get_string_member ("content") : "changed\n";
                    message = obj.has_member ("message") ? obj.get_string_member ("message") : "agent: commit";
                    return true;
                }
            } catch (GLib.Error e) {
            }
            return false;
        }
    }
}
