namespace NoGit.Core {

    public enum AgentProviderId {
        CLAUDE_CODE,
        CODEX;

        public string to_id () {
            switch (this) {
                case CLAUDE_CODE: return "claude";
                case CODEX:       return "codex";
            }
            return "claude";
        }

        public static AgentProviderId from_id (string? id) {
            if (id != null && id.down ().strip () == "codex") {
                return CODEX;
            }
            return CLAUDE_CODE;
        }
    }

    public enum AgentSandboxMode {
        DEFAULT,
        READ_ONLY,
        WORKSPACE_WRITE,
        FULL_ACCESS;

        public string to_id () {
            switch (this) {
                case DEFAULT:         return "default";
                case READ_ONLY:       return "read-only";
                case WORKSPACE_WRITE: return "workspace-write";
                case FULL_ACCESS:     return "full-access";
            }
            return "default";
        }

        public static AgentSandboxMode from_id (string? id) {
            if (id == null) {
                return DEFAULT;
            }
            switch (id.down ().strip ()) {
                case "read-only":       return READ_ONLY;
                case "workspace-write": return WORKSPACE_WRITE;
                case "full-access":     return FULL_ACCESS;
                default:                return DEFAULT;
            }
        }
    }

    public enum AgentEffort {
        LOW,
        MEDIUM,
        HIGH,
        XHIGH,
        MAX;

        public string to_id () {
            switch (this) {
                case LOW:    return "low";
                case MEDIUM: return "medium";
                case HIGH:   return "high";
                case XHIGH:  return "xhigh";
                case MAX:    return "max";
            }
            return "medium";
        }

        public static AgentEffort from_id (string? id) {
            if (id == null) {
                return MEDIUM;
            }
            switch (id.down ().strip ()) {
                case "low":   return LOW;
                case "high":  return HIGH;
                case "xhigh": return XHIGH;
                case "max":   return MAX;
                default:      return MEDIUM;
            }
        }
    }

    public enum AgentSessionStatus {
        IDLE,
        RUNNING,
        ERROR,
        STOPPED,
        WORKTREE_MISSING;

        public string to_id () {
            switch (this) {
                case IDLE:             return "idle";
                case RUNNING:          return "running";
                case ERROR:            return "error";
                case STOPPED:          return "stopped";
                case WORKTREE_MISSING: return "worktree-missing";
            }
            return "idle";
        }

        public static AgentSessionStatus from_id (string? id) {
            if (id == null) {
                return IDLE;
            }
            switch (id.down ().strip ()) {
                case "running":          return RUNNING;
                case "error":            return ERROR;
                case "stopped":          return STOPPED;
                case "worktree-missing": return WORKTREE_MISSING;
                default:                 return IDLE;
            }
        }
    }

    public enum AgentEventKind {
        SESSION_STARTED,
        USER_PROMPT,
        TEXT_DELTA,
        TEXT_MESSAGE,
        THINKING_DELTA,
        THINKING_MESSAGE,
        TOOL_USE,
        TOOL_RESULT,
        PROGRESS,
        RESULT,
        ERROR;

        public string to_id () {
            switch (this) {
                case SESSION_STARTED:  return "session_started";
                case USER_PROMPT:      return "user_prompt";
                case TEXT_DELTA:       return "text_delta";
                case TEXT_MESSAGE:     return "text_message";
                case THINKING_DELTA:   return "thinking_delta";
                case THINKING_MESSAGE: return "thinking_message";
                case TOOL_USE:         return "tool_use";
                case TOOL_RESULT:      return "tool_result";
                case PROGRESS:         return "progress";
                case RESULT:           return "result";
                case ERROR:            return "error";
            }
            return "progress";
        }

        public static AgentEventKind from_id (string? id) {
            if (id == null) {
                return PROGRESS;
            }
            switch (id.down ().strip ()) {
                case "session_started":  return SESSION_STARTED;
                case "user_prompt":      return USER_PROMPT;
                case "text_delta":       return TEXT_DELTA;
                case "text_message":     return TEXT_MESSAGE;
                case "thinking_delta":   return THINKING_DELTA;
                case "thinking_message": return THINKING_MESSAGE;
                case "tool_use":         return TOOL_USE;
                case "tool_result":      return TOOL_RESULT;
                case "result":           return RESULT;
                case "error":            return ERROR;
                default:                 return PROGRESS;
            }
        }
    }

    public class AgentProviderDescriptor : GLib.Object {
        public AgentProviderId id { get; construct; }
        public string display_name { get; construct; }
        public string binary_name { get; construct; }
        public bool experimental { get; construct; }
        public string default_model { get; construct; }
        private string[] _models;
        public string[] models { get { return _models; } }
        public bool available { get; set; default = false; }
        public string? resolved_path { get; set; default = null; }
        public string? version { get; set; default = null; }
        public string? error_message { get; set; default = null; }

        public AgentProviderDescriptor (
            AgentProviderId id,
            string display_name,
            string binary_name,
            bool experimental,
            string default_model,
            string[] models
        ) {
            Object (
                id: id,
                display_name: display_name,
                binary_name: binary_name,
                experimental: experimental,
                default_model: default_model
            );
            _models = models;
        }
    }

    public class AgentRunRequest : GLib.Object {
        public AgentProviderId provider { get; set; default = AgentProviderId.CLAUDE_CODE; }
        public string prompt { get; set; default = ""; }
        public GLib.File? working_dir { get; set; default = null; }
        public string? model { get; set; default = null; }
        public AgentEffort effort { get; set; default = AgentEffort.MEDIUM; }
        public AgentSandboxMode sandbox { get; set; default = AgentSandboxMode.DEFAULT; }
        public string? resume_session_id { get; set; default = null; }
        public bool continue_latest { get; set; default = false; }
        public Gee.HashMap<string, string> extra_env { get; private set; default = new Gee.HashMap<string, string> (); }
        public int max_turns { get; set; default = 0; }
    }

    public class AgentEvent : GLib.Object {
        public string id { get; construct; }
        public AgentEventKind kind { get; construct; }
        public GLib.DateTime timestamp { get; construct; }
        public string? text { get; construct; }
        public string? tool_name { get; construct; }
        public string? tool_call_id { get; construct; }
        public string? tool_input { get; construct; }
        public string? tool_output { get; construct; }
        public bool is_error { get; construct; }
        public string? provider_session_id { get; construct; }
        public double cost_usd { get; construct; }
        public int64 input_tokens { get; construct; }
        public int64 output_tokens { get; construct; }
        public int64 duration_ms { get; construct; }

        public AgentEvent (
            AgentEventKind kind,
            string? text = null,
            string? tool_name = null,
            string? tool_call_id = null,
            string? tool_input = null,
            string? tool_output = null,
            bool is_error = false,
            string? provider_session_id = null,
            double cost_usd = 0.0,
            int64 input_tokens = 0,
            int64 output_tokens = 0,
            int64 duration_ms = 0,
            string? id = null,
            GLib.DateTime? timestamp = null
        ) {
            Object (
                id: id ?? GLib.Uuid.string_random (),
                kind: kind,
                timestamp: timestamp ?? new GLib.DateTime.now_utc (),
                text: text,
                tool_name: tool_name,
                tool_call_id: tool_call_id,
                tool_input: tool_input,
                tool_output: tool_output,
                is_error: is_error,
                provider_session_id: provider_session_id,
                cost_usd: cost_usd,
                input_tokens: input_tokens,
                output_tokens: output_tokens,
                duration_ms: duration_ms
            );
        }

        public string to_json_line () {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("id");
            b.add_string_value (id);
            b.set_member_name ("kind");
            b.add_string_value (kind.to_id ());
            b.set_member_name ("timestamp");
            b.add_string_value (timestamp.format_iso8601 ());
            if (text != null) {
                b.set_member_name ("text");
                b.add_string_value (text);
            }
            if (tool_name != null) {
                b.set_member_name ("tool_name");
                b.add_string_value (tool_name);
            }
            if (tool_call_id != null) {
                b.set_member_name ("tool_call_id");
                b.add_string_value (tool_call_id);
            }
            if (tool_input != null) {
                b.set_member_name ("tool_input");
                b.add_string_value (tool_input);
            }
            if (tool_output != null) {
                b.set_member_name ("tool_output");
                b.add_string_value (tool_output);
            }
            if (is_error) {
                b.set_member_name ("is_error");
                b.add_boolean_value (true);
            }
            if (provider_session_id != null) {
                b.set_member_name ("provider_session_id");
                b.add_string_value (provider_session_id);
            }
            if (cost_usd != 0.0) {
                b.set_member_name ("cost_usd");
                b.add_double_value (cost_usd);
            }
            if (input_tokens != 0) {
                b.set_member_name ("input_tokens");
                b.add_int_value (input_tokens);
            }
            if (output_tokens != 0) {
                b.set_member_name ("output_tokens");
                b.add_int_value (output_tokens);
            }
            if (duration_ms != 0) {
                b.set_member_name ("duration_ms");
                b.add_int_value (duration_ms);
            }
            b.end_object ();

            var gen = new Json.Generator ();
            gen.pretty = false;
            gen.set_root (b.get_root ());
            return gen.to_data (null);
        }

        public static AgentEvent? from_json_line (string line) {
            string trimmed = line.strip ();
            if (trimmed == "") {
                return null;
            }
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (trimmed, -1);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                var obj = root.get_object ();
                AgentEventKind k = AgentEventKind.from_id (
                    obj.has_member ("kind") ? obj.get_string_member ("kind") : null
                );
                GLib.DateTime? ts = null;
                if (obj.has_member ("timestamp")) {
                    string? raw_ts = obj.get_string_member ("timestamp");
                    if (raw_ts != null) {
                        ts = new GLib.DateTime.from_iso8601 (raw_ts, new GLib.TimeZone.utc ());
                    }
                }
                return new AgentEvent (
                    k,
                    obj.has_member ("text") ? obj.get_string_member ("text") : null,
                    obj.has_member ("tool_name") ? obj.get_string_member ("tool_name") : null,
                    obj.has_member ("tool_call_id") ? obj.get_string_member ("tool_call_id") : null,
                    obj.has_member ("tool_input") ? obj.get_string_member ("tool_input") : null,
                    obj.has_member ("tool_output") ? obj.get_string_member ("tool_output") : null,
                    obj.has_member ("is_error") && obj.get_boolean_member ("is_error"),
                    obj.has_member ("provider_session_id") ? obj.get_string_member ("provider_session_id") : null,
                    obj.has_member ("cost_usd") ? obj.get_double_member ("cost_usd") : 0.0,
                    obj.has_member ("input_tokens") ? obj.get_int_member ("input_tokens") : 0,
                    obj.has_member ("output_tokens") ? obj.get_int_member ("output_tokens") : 0,
                    obj.has_member ("duration_ms") ? obj.get_int_member ("duration_ms") : 0,
                    obj.has_member ("id") ? obj.get_string_member ("id") : null,
                    ts
                );
            } catch (GLib.Error e) {
                return null;
            }
        }
    }

    public class AgentSession : GLib.Object {
        public string session_id { get; construct; }
        public AgentProviderId provider { get; set; default = AgentProviderId.CLAUDE_CODE; }
        public string? provider_session_id { get; set; default = null; }
        public string repo_path { get; set; default = ""; }
        public string? worktree_path { get; set; default = null; }
        public string? branch_name { get; set; default = null; }
        public string? base_branch { get; set; default = null; }
        public string? base_oid { get; set; default = null; }
        public string title { get; set; default = ""; }
        public string? model { get; set; default = null; }
        public AgentEffort effort { get; set; default = AgentEffort.MEDIUM; }
        public AgentSandboxMode sandbox { get; set; default = AgentSandboxMode.DEFAULT; }
        public AgentSessionStatus status { get; set; default = AgentSessionStatus.IDLE; }
        public GLib.DateTime created_at { get; set; default = new GLib.DateTime.now_utc (); }
        public GLib.DateTime updated_at { get; set; default = new GLib.DateTime.now_utc (); }
        public double total_cost_usd { get; set; default = 0.0; }
        public int64 input_tokens { get; set; default = 0; }
        public int64 output_tokens { get; set; default = 0; }
        public string composer_text { get; set; default = ""; }
        public int changed_files_count { get; set; default = 0; }
        public int ahead_count { get; set; default = 0; }
        public bool unread { get; set; default = false; }
        public bool init_submodules { get; set; default = true; }

        public AgentSession (string? session_id = null) {
            Object (session_id: session_id ?? GLib.Uuid.string_random ());
        }

        public Json.Node to_json () {
            var b = new Json.Builder ();
            b.begin_object ();
            b.set_member_name ("session_id");
            b.add_string_value (session_id);
            b.set_member_name ("provider");
            b.add_string_value (provider.to_id ());
            if (provider_session_id != null) {
                b.set_member_name ("provider_session_id");
                b.add_string_value (provider_session_id);
            }
            b.set_member_name ("repo_path");
            b.add_string_value (repo_path);
            if (worktree_path != null) {
                b.set_member_name ("worktree_path");
                b.add_string_value (worktree_path);
            }
            if (branch_name != null) {
                b.set_member_name ("branch_name");
                b.add_string_value (branch_name);
            }
            if (base_branch != null) {
                b.set_member_name ("base_branch");
                b.add_string_value (base_branch);
            }
            if (base_oid != null) {
                b.set_member_name ("base_oid");
                b.add_string_value (base_oid);
            }
            b.set_member_name ("title");
            b.add_string_value (title);
            if (model != null) {
                b.set_member_name ("model");
                b.add_string_value (model);
            }
            b.set_member_name ("effort");
            b.add_string_value (effort.to_id ());
            b.set_member_name ("sandbox");
            b.add_string_value (sandbox.to_id ());
            b.set_member_name ("status");
            b.add_string_value (status.to_id ());
            b.set_member_name ("created_at");
            b.add_string_value (created_at.format_iso8601 ());
            b.set_member_name ("updated_at");
            b.add_string_value (updated_at.format_iso8601 ());
            b.set_member_name ("total_cost_usd");
            b.add_double_value (total_cost_usd);
            b.set_member_name ("input_tokens");
            b.add_int_value (input_tokens);
            b.set_member_name ("output_tokens");
            b.add_int_value (output_tokens);
            if (composer_text != "") {
                b.set_member_name ("composer_text");
                b.add_string_value (composer_text);
            }
            b.set_member_name ("unread");
            b.add_boolean_value (unread);
            b.end_object ();
            return b.get_root ();
        }

        public static AgentSession? from_json (Json.Node? root) {
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            var obj = root.get_object ();
            string? sid = obj.has_member ("session_id") ? obj.get_string_member ("session_id") : null;
            if (sid == null || sid == "") {
                return null;
            }
            var s = new AgentSession (sid);
            if (obj.has_member ("provider")) {
                s.provider = AgentProviderId.from_id (obj.get_string_member ("provider"));
            }
            if (obj.has_member ("provider_session_id")) {
                s.provider_session_id = obj.get_string_member ("provider_session_id");
            }
            if (obj.has_member ("repo_path")) {
                s.repo_path = obj.get_string_member ("repo_path") ?? "";
            }
            if (obj.has_member ("worktree_path")) {
                s.worktree_path = obj.get_string_member ("worktree_path");
            }
            if (obj.has_member ("branch_name")) {
                s.branch_name = obj.get_string_member ("branch_name");
            }
            if (obj.has_member ("base_branch")) {
                s.base_branch = obj.get_string_member ("base_branch");
            }
            if (obj.has_member ("base_oid")) {
                s.base_oid = obj.get_string_member ("base_oid");
            }
            if (obj.has_member ("title")) {
                s.title = obj.get_string_member ("title") ?? "";
            }
            if (obj.has_member ("model")) {
                s.model = obj.get_string_member ("model");
            }
            if (obj.has_member ("effort")) {
                s.effort = AgentEffort.from_id (obj.get_string_member ("effort"));
            }
            if (obj.has_member ("sandbox")) {
                s.sandbox = AgentSandboxMode.from_id (obj.get_string_member ("sandbox"));
            }
            if (obj.has_member ("status")) {
                s.status = AgentSessionStatus.from_id (obj.get_string_member ("status"));
            }
            if (obj.has_member ("created_at")) {
                string? ts = obj.get_string_member ("created_at");
                var dt = ts != null ? new GLib.DateTime.from_iso8601 (ts, new GLib.TimeZone.utc ()) : null;
                if (dt != null) {
                    s.created_at = dt;
                }
            }
            if (obj.has_member ("updated_at")) {
                string? ts = obj.get_string_member ("updated_at");
                var dt = ts != null ? new GLib.DateTime.from_iso8601 (ts, new GLib.TimeZone.utc ()) : null;
                if (dt != null) {
                    s.updated_at = dt;
                }
            }
            if (obj.has_member ("total_cost_usd")) {
                s.total_cost_usd = obj.get_double_member ("total_cost_usd");
            }
            if (obj.has_member ("input_tokens")) {
                s.input_tokens = obj.get_int_member ("input_tokens");
            }
            if (obj.has_member ("output_tokens")) {
                s.output_tokens = obj.get_int_member ("output_tokens");
            }
            if (obj.has_member ("composer_text")) {
                s.composer_text = obj.get_string_member ("composer_text") ?? "";
            }
            if (obj.has_member ("unread")) {
                s.unread = obj.get_boolean_member ("unread");
            }
            return s;
        }
    }
}
