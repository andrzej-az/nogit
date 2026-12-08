using NoGit.Core;

namespace NoGit.Services {

    /**
     * OpenAI Codex CLI adapter (`codex exec --json`). Marked experimental.
     * Codex exec does not support stdin steering, so Steer stops and invokes `exec resume`.
     */
    public class CodexProvider : GLib.Object, AgentProvider {
        private AgentProviderDescriptor _descriptor;

        public CodexProvider () {
            _descriptor = new AgentProviderDescriptor (
                AgentProviderId.CODEX,
                "Codex",
                "codex",
                true,
                "o4-mini",
                { "o4-mini", "gpt-5.3-codex", "o3" }
            );
        }

        public AgentProviderId id { get { return AgentProviderId.CODEX; } }
        public AgentProviderDescriptor descriptor { get { return _descriptor; } }

        public async AgentProviderDescriptor detect (
            string? custom_path = null,
            GLib.Cancellable? c = null
        ) {
            yield AgentBinaryProbe.probe_version (_descriptor, custom_path, "codex", c);
            return _descriptor;
        }

        public string[] build_command (AgentRunRequest req, string? resolved_binary) {
            string bin = (resolved_binary != null && resolved_binary.strip () != "")
                ? resolved_binary.strip ()
                : "codex";
            bool one_shot = (req.max_turns == 1);

            var argv = new Gee.ArrayList<string> ();
            argv.add (bin);
            argv.add ("exec");
            if (req.resume_session_id != null && req.resume_session_id.strip () != "") {
                argv.add ("resume");
                argv.add (req.resume_session_id.strip ());
            }
            argv.add ("--json");

            if (req.model != null && req.model.strip () != "") {
                argv.add ("-m");
                argv.add (req.model.strip ());
            }

            argv.add ("--sandbox");
            argv.add (sandbox_flag_for (one_shot ? AgentSandboxMode.READ_ONLY : req.sandbox));

            argv.add ("-c");
            string eff_id = (req.effort == AgentEffort.MAX) ? "xhigh" : req.effort.to_id ();
            argv.add ("model_reasoning_effort=%s".printf (eff_id));

            if (req.working_dir != null) {
                string? cwd = req.working_dir.get_path ();
                if (cwd != null && cwd != "") {
                    argv.add ("-C");
                    argv.add (cwd);
                }
            }

            argv.add ("-");
            return argv.to_array ();
        }

        public bool writes_initial_prompt_to_stdin (AgentRunRequest req) {
            return true;
        }

        public string? format_initial_input (AgentRunRequest req) {
            return req.prompt.has_suffix ("\n") ? req.prompt : req.prompt + "\n";
        }

        public void parse_output_line (
            string line,
            Gee.List<AgentEvent> out_events,
            ref string? provider_session_id
        ) {
            string trimmed = line.strip ();
            if (trimmed == "") {
                return;
            }
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (trimmed, -1);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    out_events.add (new AgentEvent (AgentEventKind.PROGRESS, trimmed));
                    return;
                }
                var obj = root.get_object ();
                if (obj.has_member ("thread_id")) {
                    string? tid = obj.get_string_member ("thread_id");
                    if (tid != null && tid != "") {
                        provider_session_id = tid;
                    }
                }
                string? ev_type = obj.has_member ("type") ? obj.get_string_member ("type") : null;
                switch (ev_type) {
                    case "thread.started":
                        out_events.add (new AgentEvent (
                            AgentEventKind.SESSION_STARTED, "Codex thread started",
                            null, null, null, null, false, provider_session_id
                        ));
                        return;
                    case "turn.started":
                        out_events.add (new AgentEvent (
                            AgentEventKind.PROGRESS, "Turn started",
                            null, null, null, null, false, provider_session_id
                        ));
                        return;
                    case "turn.completed":
                        parse_turn_completed (obj, out_events, provider_session_id);
                        return;
                    case "turn.failed":
                    case "error":
                        string msg = obj.has_member ("message")
                            ? (obj.get_string_member ("message") ?? trimmed)
                            : trimmed;
                        if (obj.has_member ("error")) {
                            var en = obj.get_member ("error");
                            if (en != null && en.get_node_type () == Json.NodeType.OBJECT) {
                                var eo = en.get_object ();
                                if (eo.has_member ("message")) {
                                    msg = eo.get_string_member ("message") ?? msg;
                                }
                            }
                        }
                        out_events.add (new AgentEvent (
                            AgentEventKind.ERROR, msg, null, null, null, null, true, provider_session_id
                        ));
                        return;
                    case "item.started":
                    case "item.updated":
                    case "item.completed":
                        parse_item_event (ev_type, obj, out_events, provider_session_id);
                        return;
                    default:
                        out_events.add (new AgentEvent (
                            AgentEventKind.PROGRESS, trimmed, null, null, null, null, false, provider_session_id
                        ));
                        return;
                }
            } catch (GLib.Error e) {
                out_events.add (new AgentEvent (AgentEventKind.PROGRESS, trimmed));
            }
        }

        private static string sandbox_flag_for (AgentSandboxMode mode) {
            switch (mode) {
                case AgentSandboxMode.READ_ONLY:       return "read-only";
                case AgentSandboxMode.WORKSPACE_WRITE: return "workspace-write";
                case AgentSandboxMode.FULL_ACCESS:     return "danger-full-access";
                default:                               return "workspace-write";
            }
        }

        private static void parse_turn_completed (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            int64 in_tok = 0;
            int64 out_tok = 0;
            var usage = obj.has_member ("usage") ? obj.get_object_member ("usage") : null;
            if (usage != null) {
                if (usage.has_member ("input_tokens")) {
                    in_tok = usage.get_int_member ("input_tokens");
                }
                if (usage.has_member ("output_tokens")) {
                    out_tok = usage.get_int_member ("output_tokens");
                }
            }
            out_events.add (new AgentEvent (
                AgentEventKind.RESULT, "Turn completed", null, null, null, null, false, sid,
                0.0, in_tok, out_tok, 0
            ));
        }

        private static void parse_item_event (
            string ev_type,
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            var item = obj.has_member ("item") ? obj.get_object_member ("item") : null;
            if (item == null) {
                return;
            }
            string? itype = item.has_member ("type") ? item.get_string_member ("type") : null;
            string? iid = item.has_member ("id") ? item.get_string_member ("id") : null;
            switch (itype) {
                case "agent_message":
                    if (ev_type == "item.completed" && item.has_member ("text")) {
                        string? txt = item.get_string_member ("text");
                        if (txt != null && txt != "") {
                            out_events.add (new AgentEvent (
                                AgentEventKind.TEXT_MESSAGE, txt, null, iid, null, null, false, sid
                            ));
                        }
                    }
                    return;
                case "reasoning":
                    if (ev_type == "item.completed" && item.has_member ("text")) {
                        string? txt = item.get_string_member ("text");
                        if (txt != null && txt != "") {
                            out_events.add (new AgentEvent (
                                AgentEventKind.THINKING_MESSAGE, txt, null, iid, null, null, false, sid
                            ));
                        }
                    }
                    return;
                case "command_execution":
                    string? cmd = item.has_member ("command") ? item.get_string_member ("command") : "";
                    if (ev_type == "item.started") {
                        out_events.add (new AgentEvent (
                            AgentEventKind.TOOL_USE, null, "Bash", iid, cmd, null, false, sid
                        ));
                    } else if (ev_type == "item.completed") {
                        string? out_txt = item.has_member ("aggregated_output")
                            ? item.get_string_member ("aggregated_output")
                            : "";
                        int64 code = item.has_member ("exit_code") ? item.get_int_member ("exit_code") : 0;
                        out_events.add (new AgentEvent (
                            AgentEventKind.TOOL_RESULT, null, "Bash", iid, cmd, out_txt, code != 0, sid
                        ));
                    }
                    return;
                case "file_change":
                    if (ev_type == "item.completed") {
                        string summary = item.has_member ("changes")
                            ? AgentBinaryProbe.summarize_json_node (item.get_member ("changes"))
                            : "file change";
                        out_events.add (new AgentEvent (
                            AgentEventKind.TOOL_RESULT, null, "Edit", iid, null, summary, false, sid
                        ));
                    }
                    return;
                default:
                    if (ev_type == "item.completed") {
                        out_events.add (new AgentEvent (
                            AgentEventKind.PROGRESS,
                            AgentBinaryProbe.summarize_json_node (obj.get_member ("item")),
                            null, iid, null, null, false, sid
                        ));
                    }
                    return;
            }
        }
    }
}
