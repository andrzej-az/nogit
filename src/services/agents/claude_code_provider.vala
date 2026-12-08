using NoGit.Core;

namespace NoGit.Services {

    /**
     * Claude Code CLI adapter (`claude -p --output-format stream-json`).
     */
    public class ClaudeCodeProvider : GLib.Object, AgentProvider {
        private AgentProviderDescriptor _descriptor;

        public ClaudeCodeProvider () {
            _descriptor = new AgentProviderDescriptor (
                AgentProviderId.CLAUDE_CODE,
                "Claude Code",
                "claude",
                false,
                "sonnet",
                { "sonnet", "opus", "haiku" }
            );
        }

        public AgentProviderId id { get { return AgentProviderId.CLAUDE_CODE; } }
        public AgentProviderDescriptor descriptor { get { return _descriptor; } }

        public async AgentProviderDescriptor detect (
            string? custom_path = null,
            GLib.Cancellable? c = null
        ) {
            yield AgentBinaryProbe.probe_version (_descriptor, custom_path, "claude", c);
            return _descriptor;
        }

        public string[] build_command (AgentRunRequest req, string? resolved_binary) {
            string bin = (resolved_binary != null && resolved_binary.strip () != "")
                ? resolved_binary.strip ()
                : "claude";
            bool one_shot = (req.max_turns == 1);

            var argv = new Gee.ArrayList<string> ();
            argv.add (bin);
            argv.add ("-p");
            argv.add ("--output-format");
            argv.add ("stream-json");
            if (!one_shot) {
                argv.add ("--input-format");
                argv.add ("stream-json");
            }
            argv.add ("--verbose");
            argv.add ("--include-partial-messages");

            if (req.model != null && req.model.strip () != "") {
                argv.add ("--model");
                argv.add (req.model.strip ());
            }

            argv.add ("--effort");
            argv.add (req.effort.to_id ());

            argv.add ("--permission-mode");
            argv.add (permission_mode_for (req.sandbox, one_shot));

            if (req.resume_session_id != null && req.resume_session_id.strip () != "") {
                argv.add ("--resume");
                argv.add (req.resume_session_id.strip ());
            } else if (req.continue_latest) {
                argv.add ("--continue");
            }

            if (one_shot) {
                argv.add ("--max-turns");
                argv.add ("1");
                argv.add ("--tools");
                argv.add ("");
            }
            return argv.to_array ();
        }

        public bool supports_stdin_steer () {
            return true;
        }

        public bool writes_initial_prompt_to_stdin (AgentRunRequest req) {
            return true;
        }

        public string? format_initial_input (AgentRunRequest req) {
            if (req.max_turns == 1) {
                return req.prompt.has_suffix ("\n") ? req.prompt : req.prompt + "\n";
            }
            return format_steer_input (req.prompt);
        }

        public string? format_steer_input (string message) {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("type");
            b.add_string_value ("user");
            b.set_member_name ("message");
            b.begin_object ();
            b.set_member_name ("role");
            b.add_string_value ("user");
            b.set_member_name ("content");
            b.add_string_value (message);
            b.end_object ();
            b.end_object ();
            var gen = new Json.Generator ();
            gen.pretty = false;
            gen.set_root (b.get_root ());
            return (gen.to_data (null) ?? "") + "\n";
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
                if (obj.has_member ("session_id")) {
                    string? sid = obj.get_string_member ("session_id");
                    if (sid != null && sid != "") {
                        provider_session_id = sid;
                    }
                }
                string? ev_type = obj.has_member ("type") ? obj.get_string_member ("type") : null;
                switch (ev_type) {
                    case "system":
                        parse_system_event (obj, out_events, provider_session_id);
                        return;
                    case "stream_event":
                        parse_stream_event (obj, out_events, provider_session_id);
                        return;
                    case "assistant":
                        parse_assistant_message (obj, out_events, provider_session_id);
                        return;
                    case "user":
                        parse_user_message (obj, out_events, provider_session_id);
                        return;
                    case "result":
                        parse_result_event (obj, out_events, provider_session_id);
                        return;
                    case "error":
                        string msg = extract_error_text (obj, trimmed);
                        out_events.add (new AgentEvent (
                            AgentEventKind.ERROR, msg, null, null, null, null, true, provider_session_id
                        ));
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

        private static string permission_mode_for (AgentSandboxMode mode, bool one_shot) {
            if (one_shot) {
                return "plan";
            }
            switch (mode) {
                case AgentSandboxMode.READ_ONLY:       return "plan";
                case AgentSandboxMode.WORKSPACE_WRITE: return "acceptEdits";
                case AgentSandboxMode.FULL_ACCESS:     return "bypassPermissions";
                default:                               return "acceptEdits";
            }
        }

        private static void parse_system_event (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            string? sub = obj.has_member ("subtype") ? obj.get_string_member ("subtype") : null;
            if (sub == "init") {
                string? model = obj.has_member ("model") ? obj.get_string_member ("model") : null;
                string info = model != null && model != ""
                    ? "Session started (%s)".printf (model)
                    : "Session started";
                out_events.add (new AgentEvent (
                    AgentEventKind.SESSION_STARTED, info, null, null, null, null, false, sid
                ));
            } else {
                out_events.add (new AgentEvent (
                    AgentEventKind.PROGRESS, sub ?? "system", null, null, null, null, false, sid
                ));
            }
        }

        private static void parse_stream_event (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            var ev = obj.has_member ("event") ? obj.get_object_member ("event") : null;
            if (ev == null) {
                return;
            }
            string? et = ev.has_member ("type") ? ev.get_string_member ("type") : null;
            if (et != "content_block_delta") {
                return;
            }
            var delta = ev.has_member ("delta") ? ev.get_object_member ("delta") : null;
            if (delta == null) {
                return;
            }
            string? dt = delta.has_member ("type") ? delta.get_string_member ("type") : null;
            if (dt == "text_delta" && delta.has_member ("text")) {
                string? txt = delta.get_string_member ("text");
                if (txt != null && txt != "") {
                    out_events.add (new AgentEvent (
                        AgentEventKind.TEXT_DELTA, txt, null, null, null, null, false, sid
                    ));
                }
            } else if (dt == "thinking_delta" && delta.has_member ("thinking")) {
                string? th = delta.get_string_member ("thinking");
                if (th != null && th != "") {
                    out_events.add (new AgentEvent (
                        AgentEventKind.THINKING_DELTA, th, null, null, null, null, false, sid
                    ));
                }
            }
        }

        private static void parse_assistant_message (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            var msg = obj.has_member ("message") ? obj.get_object_member ("message") : null;
            if (msg == null || !msg.has_member ("content")) {
                return;
            }
            var arr = msg.get_array_member ("content");
            if (arr == null) {
                return;
            }
            uint n = arr.get_length ();
            for (uint i = 0; i < n; i++) {
                var blk = arr.get_object_element (i);
                if (blk == null) {
                    continue;
                }
                string? btype = blk.has_member ("type") ? blk.get_string_member ("type") : null;
                if (btype == "text" && blk.has_member ("text")) {
                    string? txt = blk.get_string_member ("text");
                    if (txt != null && txt != "") {
                        out_events.add (new AgentEvent (
                            AgentEventKind.TEXT_MESSAGE, txt, null, null, null, null, false, sid
                        ));
                    }
                } else if (btype == "thinking" && blk.has_member ("thinking")) {
                    string? th = blk.get_string_member ("thinking");
                    if (th != null && th != "") {
                        out_events.add (new AgentEvent (
                            AgentEventKind.THINKING_MESSAGE, th, null, null, null, null, false, sid
                        ));
                    }
                } else if (btype == "tool_use") {
                    string? name = blk.has_member ("name") ? blk.get_string_member ("name") : "Tool";
                    string? call_id = blk.has_member ("id") ? blk.get_string_member ("id") : null;
                    string input_str = blk.has_member ("input")
                        ? AgentBinaryProbe.summarize_json_node (blk.get_member ("input"))
                        : "";
                    out_events.add (new AgentEvent (
                        AgentEventKind.TOOL_USE, null, name, call_id, input_str, null, false, sid
                    ));
                }
            }
        }

        private static void parse_user_message (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            var msg = obj.has_member ("message") ? obj.get_object_member ("message") : null;
            if (msg == null || !msg.has_member ("content")) {
                return;
            }
            var node = msg.get_member ("content");
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                return;
            }
            var arr = node.get_array ();
            uint n = arr.get_length ();
            for (uint i = 0; i < n; i++) {
                var blk = arr.get_object_element (i);
                if (blk == null) {
                    continue;
                }
                string? btype = blk.has_member ("type") ? blk.get_string_member ("type") : null;
                if (btype == "tool_result") {
                    string? call_id = blk.has_member ("tool_use_id") ? blk.get_string_member ("tool_use_id") : null;
                    bool err = blk.has_member ("is_error") && blk.get_boolean_member ("is_error");
                    string output_str = blk.has_member ("content")
                        ? AgentBinaryProbe.summarize_json_node (blk.get_member ("content"))
                        : "";
                    out_events.add (new AgentEvent (
                        AgentEventKind.TOOL_RESULT, null, null, call_id, null, output_str, err, sid
                    ));
                }
            }
        }

        private static void parse_result_event (
            Json.Object obj,
            Gee.List<AgentEvent> out_events,
            string? sid
        ) {
            bool is_err = obj.has_member ("is_error") && obj.get_boolean_member ("is_error");
            string? text = obj.has_member ("result") ? obj.get_string_member ("result") : null;
            double cost = 0.0;
            if (obj.has_member ("total_cost_usd")) {
                cost = obj.get_double_member ("total_cost_usd");
            } else if (obj.has_member ("cost_usd")) {
                cost = obj.get_double_member ("cost_usd");
            }
            int64 dur = obj.has_member ("duration_ms") ? obj.get_int_member ("duration_ms") : 0;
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
                AgentEventKind.RESULT, text, null, null, null, null, is_err, sid,
                cost, in_tok, out_tok, dur
            ));
        }

        private static string extract_error_text (Json.Object obj, string fallback) {
            if (obj.has_member ("error")) {
                var en = obj.get_member ("error");
                if (en != null && en.get_node_type () == Json.NodeType.OBJECT) {
                    var eo = en.get_object ();
                    if (eo.has_member ("message")) {
                        return eo.get_string_member ("message") ?? fallback;
                    }
                } else if (en != null && en.get_node_type () == Json.NodeType.VALUE) {
                    return en.get_string () ?? fallback;
                }
            }
            if (obj.has_member ("message")) {
                return obj.get_string_member ("message") ?? fallback;
            }
            return fallback;
        }
    }
}
