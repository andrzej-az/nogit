using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum AgentRowKind {
        LAUNCH_PARAMS,
        USER_MESSAGE,
        ASSISTANT_MESSAGE,
        THINKING,
        BASH_GROUP,
        TOOL_GROUP,
        FILE_CHANGE,
        RESULT,
        ERROR,
        RAW
    }

    public class AgentRow : GLib.Object {
        public AgentRowKind kind { get; set; }
        public string title { get; set; default = ""; }
        public string body { get; set; default = ""; }
        public Gee.ArrayList<string> items { get; private set; default = new Gee.ArrayList<string> (); }
        public int count { get; set; default = 1; }
        public bool expanded { get; set; default = false; }
        public bool is_error { get; set; default = false; }
        public double cost_usd { get; set; default = 0.0; }
        public int64 input_tokens { get; set; default = 0; }
        public int64 output_tokens { get; set; default = 0; }
        public string tokens_summary { get; set; default = ""; }

        public AgentRow (AgentRowKind kind, string title = "", string body = "") {
            Object (kind: kind, title: title, body: body);
        }

        public string combined_items_text () {
            if (items.size == 0) {
                return body;
            }
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < items.size; i++) {
                if (i > 0) {
                    sb.append_c ('\n');
                }
                sb.append (items[i]);
            }
            return sb.str;
        }
    }

    /**
     * Presentation and composer state for a single {@link AgentSession}.
     */
    public class AgentSessionViewModel : ViewModel {
        public const int MAX_ROWS = 5000;

        public AgentSession session { get; construct; }
        public RepositorySession repo { get; construct; }
        public AgentService agent_service { get; construct; }

        public GLib.ListStore rows { get; private set; }
        public bool expand_tools { get; set; default = false; }

        public string title_text { get; set; default = ""; }
        public string subtitle_text { get; private set; default = ""; }
        public string branch_text { get; private set; default = ""; }
        public string status_badge_text { get; private set; default = ""; }
        public string status_style_class { get; private set; default = "sg-pill-remote"; }
        public string dirty_summary { get; private set; default = ""; }
        public string worktree_label { get; private set; default = ""; }

        public string composer_model { get; set; default = ""; }
        public int effort_index { get; set; default = 1; }
        public int sandbox_index { get; set; default = 0; }
        public string draft_prompt { get; set; default = ""; }

        public bool is_running { get; private set; default = false; }
        public bool is_draft { get; private set; default = true; }
        public bool worktree_missing { get; private set; default = false; }
        public bool can_steer { get; private set; default = false; }
        public bool can_stop { get; private set; default = false; }
        public bool can_resume { get; private set; default = true; }
        public bool can_open_worktree { get; private set; default = false; }
        public bool can_compare_or_merge { get; private set; default = false; }
        public bool has_older_events { get; private set; default = false; }
        public bool loading_older { get; private set; default = false; }

        private AgentRow? streaming_text_row = null;
        private AgentRow? streaming_thinking_row = null;
        private AgentRow? last_bash_row = null;
        private AgentRow? last_tool_row = null;
        private uint draft_save_tid = 0;
        private bool syncing = false;
        private ulong ev_sig = 0;
        private ulong upd_sig = 0;
        private GLib.Cancellable? history_cancel = null;

        public AgentSessionViewModel (
            AgentSession session,
            RepositorySession repo,
            AgentService agent_service
        ) {
            Object (session: session, repo: repo, agent_service: agent_service);
        }

        construct {
            status_badge_text = _("Draft");
            rows = new GLib.ListStore (typeof (AgentRow));
            sync_from_session ();
            rebuild_rows ();

            ev_sig = agent_service.session_event.connect ((s, ev) => {
                if (s.session_id == session.session_id) {
                    apply_event (ev);
                }
            });
            upd_sig = agent_service.session_updated.connect ((s) => {
                if (s.session_id == session.session_id) {
                    sync_from_session ();
                }
            });

            notify["composer-model"].connect (() => {
                if (!syncing && composer_model != "") {
                    session.model = composer_model;
                    agent_service.save_session (repo.repo_key, session);
                }
            });
            notify["effort-index"].connect (() => {
                if (!syncing) {
                    session.effort = effort_from_index (effort_index);
                    agent_service.save_session (repo.repo_key, session);
                }
            });
            notify["sandbox-index"].connect (() => {
                if (!syncing) {
                    session.sandbox = sandbox_from_index (sandbox_index);
                    agent_service.save_session (repo.repo_key, session);
                }
            });
            notify["draft-prompt"].connect (() => {
                if (!syncing) {
                    session.composer_text = draft_prompt;
                    schedule_draft_save ();
                }
            });
            notify["expand-tools"].connect (() => {
                uint n = rows.get_n_items ();
                for (uint i = 0; i < n; i++) {
                    var r = rows.get_item (i) as AgentRow;
                    if (r != null && (r.kind == AgentRowKind.BASH_GROUP ||
                                      r.kind == AgentRowKind.TOOL_GROUP ||
                                      r.kind == AgentRowKind.RAW)) {
                        r.expanded = expand_tools;
                    }
                }
            });
        }

        public override void dispose_vm () {
            if (history_cancel != null) {
                history_cancel.cancel ();
                history_cancel = null;
            }
            if (draft_save_tid != 0) {
                GLib.Source.remove (draft_save_tid);
                draft_save_tid = 0;
                agent_service.save_session (repo.repo_key, session);
            }
            if (ev_sig != 0) {
                agent_service.disconnect (ev_sig);
                ev_sig = 0;
            }
            if (upd_sig != 0) {
                agent_service.disconnect (upd_sig);
                upd_sig = 0;
            }
            base.dispose_vm ();
        }

        public void rename (string new_title) {
            string t = new_title.strip ();
            if (t == "") {
                return;
            }
            session.title = t;
            session.updated_at = new GLib.DateTime.now_utc ();
            agent_service.save_session (repo.repo_key, session);
            sync_from_session ();
        }

        public void mark_read () {
            if (session.unread) {
                session.unread = false;
                agent_service.save_session (repo.repo_key, session);
                sync_from_session ();
            }
        }

        public void sync_from_session () {
            syncing = true;
            title_text = session.title != "" ? session.title : "Conversation";
            bool started = (session.worktree_path != null && session.worktree_path != "");
            is_draft = !started && session.status == AgentSessionStatus.IDLE &&
                session.provider_session_id == null;
            is_running = session.status == AgentSessionStatus.RUNNING;
            worktree_missing = session.status == AgentSessionStatus.WORKTREE_MISSING;
            branch_text = (session.branch_name != null && session.branch_name != "")
                ? session.branch_name
                : (session.base_branch ?? "HEAD");
            worktree_label = started ? session.worktree_path : _("(No worktree yet — draft)");

            string prov_name = session.provider == AgentProviderId.CODEX ? "Codex" : "Claude";
            string model_lbl = session.model ?? (session.provider == AgentProviderId.CODEX ? "o4-mini" : "sonnet");
            subtitle_text = "%s · %s · %s".printf (prov_name, branch_text, model_lbl);

            switch (session.status) {
                case AgentSessionStatus.RUNNING:
                    status_badge_text = _("Running");
                    status_style_class = "sg-badge-pass";
                    break;
                case AgentSessionStatus.ERROR:
                    status_badge_text = _("Failed");
                    status_style_class = "sg-danger-btn";
                    break;
                case AgentSessionStatus.STOPPED:
                    status_badge_text = _("Stopped");
                    status_style_class = "sg-pill-remote";
                    break;
                case AgentSessionStatus.WORKTREE_MISSING:
                    status_badge_text = _("Worktree missing");
                    status_style_class = "sg-danger-btn";
                    break;
                default:
                    if (is_draft) {
                        status_badge_text = _("Draft");
                        status_style_class = "sg-pill-remote";
                    } else if (session.unread) {
                        status_badge_text = _("Unread");
                        status_style_class = "sg-badge-ahead";
                    } else {
                        status_badge_text = _("Done");
                        status_style_class = "sg-pill-local";
                    }
                    break;
            }

            composer_model = model_lbl;
            effort_index = index_for_effort (session.effort);
            sandbox_index = index_for_sandbox (session.sandbox);
            if (draft_prompt != session.composer_text) {
                draft_prompt = session.composer_text;
            }

            if (session.changed_files_count > 0 || session.ahead_count > 0) {
                dirty_summary = _("%d changed · %d ahead").printf (
                    session.changed_files_count, session.ahead_count
                );
            } else {
                dirty_summary = started ? _("Clean worktree") : _("Draft");
            }

            can_steer = is_running;
            can_stop = is_running;
            can_resume = !worktree_missing && !is_running;
            can_open_worktree = started && !worktree_missing;
            can_compare_or_merge = (session.branch_name != null && session.branch_name != "" && !worktree_missing);
            syncing = false;
        }

        public void rebuild_rows () {
            if (history_cancel != null) {
                history_cancel.cancel ();
                history_cancel = null;
            }
            rows.remove_all ();
            streaming_text_row = null;
            streaming_thinking_row = null;
            last_bash_row = null;
            last_tool_row = null;

            append_launch_params_row ();
            if (agent_service.has_cached_events (session.session_id) ||
                !agent_service.has_events_file (repo.repo_key, session)) {
                var events = agent_service.events_for (repo.repo_key, session);
                foreach (var ev in events) {
                    apply_event (ev);
                }
                has_older_events = agent_service.has_older_events (session.session_id);
                return;
            }

            var cancel = new GLib.Cancellable ();
            history_cancel = cancel;
            load_history_async.begin (cancel);
        }

        private async void load_history_async (GLib.Cancellable cancel) {
            try {
                var events = yield agent_service.load_events_async (
                    repo.repo_key, session, AgentService.MAX_CACHED_TAIL_EVENTS, cancel
                );
                if (cancel.is_cancelled () || history_cancel != cancel) {
                    return;
                }
                rows.remove_all ();
                reset_streaming_folds ();
                append_launch_params_row ();
                foreach (var ev in events) {
                    apply_event (ev);
                }
                has_older_events = agent_service.has_older_events (session.session_id);
            } catch (GLib.Error e) {
            } finally {
                if (history_cancel == cancel) {
                    history_cancel = null;
                }
            }
        }

        public async int load_older_async () {
            if (loading_older || !agent_service.has_older_events (session.session_id)) {
                return 0;
            }
            loading_older = true;
            try {
                var older = yield agent_service.load_older_events_async (
                    repo.repo_key, session, 500, history_cancel
                );
                has_older_events = agent_service.has_older_events (session.session_id);
                if (older.size == 0) {
                    return 0;
                }
                var built = new Gee.ArrayList<AgentRow> ();
                AgentRow? tmp_text = null;
                AgentRow? tmp_think = null;
                AgentRow? tmp_bash = null;
                AgentRow? tmp_tool = null;
                foreach (var ev in older) {
                    append_event_to_list (
                        built, ev, expand_tools,
                        ref tmp_text, ref tmp_think, ref tmp_bash, ref tmp_tool
                    );
                }
                if (built.size == 0) {
                    return 0;
                }
                GLib.Object[] arr = new GLib.Object[built.size];
                for (int i = 0; i < built.size; i++) {
                    arr[i] = built[i];
                }
                uint insert_pos = (rows.get_n_items () > 0) ? 1 : 0;
                rows.splice (insert_pos, 0, arr);
                return built.size;
            } catch (GLib.Error e) {
                return 0;
            } finally {
                loading_older = false;
            }
        }

        private void append_launch_params_row () {
            string prov = session.provider == AgentProviderId.CODEX ? "Codex" : "Claude Code";
            string mod = session.model ?? _("default");
            string wt = session.worktree_path ?? _("(pending on start)");
            string br = session.branch_name ?? session.base_branch ?? "HEAD";
            string text = _("Provider: %s | Model: %s | Effort: %s | Sandbox: %s | Branch: %s | Worktree: %s").printf (
                prov, mod, session.effort.to_id (), sandbox_label (session.sandbox), br, wt
            );
            var row = new AgentRow (AgentRowKind.LAUNCH_PARAMS, _("Launch Parameters"), text);
            row.expanded = true;
            push_row (row);
        }

        public void apply_event (AgentEvent ev) {
            var added = new Gee.ArrayList<AgentRow> ();
            append_event_to_list (
                added, ev, expand_tools,
                ref streaming_text_row, ref streaming_thinking_row,
                ref last_bash_row, ref last_tool_row
            );
            foreach (var r in added) {
                push_row (r);
            }
        }

        private static void append_event_to_list (
            Gee.ArrayList<AgentRow> target,
            AgentEvent ev,
            bool expand_tools,
            ref AgentRow? s_text,
            ref AgentRow? s_think,
            ref AgentRow? l_bash,
            ref AgentRow? l_tool
        ) {
            switch (ev.kind) {
                case AgentEventKind.SESSION_STARTED:
                    break;
                case AgentEventKind.USER_PROMPT:
                    s_text = null;
                    s_think = null;
                    l_bash = null;
                    l_tool = null;
                    target.add (new AgentRow (AgentRowKind.USER_MESSAGE, "Prompt", ev.text ?? ""));
                    break;
                case AgentEventKind.THINKING_DELTA:
                    if (s_think == null) {
                        s_think = new AgentRow (AgentRowKind.THINKING, "Reasoning", ev.text ?? "");
                        target.add (s_think);
                    } else if (ev.text != null) {
                        s_think.body += ev.text;
                    }
                    break;
                case AgentEventKind.THINKING_MESSAGE:
                    if (s_think != null) {
                        s_think.body = ev.text ?? s_think.body;
                        s_think = null;
                    } else {
                        target.add (new AgentRow (AgentRowKind.THINKING, "Reasoning", ev.text ?? ""));
                    }
                    break;
                case AgentEventKind.TEXT_DELTA:
                    l_bash = null;
                    l_tool = null;
                    if (s_text == null) {
                        s_text = new AgentRow (AgentRowKind.ASSISTANT_MESSAGE, _("Response"), ev.text ?? "");
                        target.add (s_text);
                    } else if (ev.text != null) {
                        s_text.body += ev.text;
                    }
                    break;
                case AgentEventKind.TEXT_MESSAGE:
                    l_bash = null;
                    l_tool = null;
                    if (s_text != null) {
                        s_text.body = ev.text ?? s_text.body;
                        s_text = null;
                    } else {
                        target.add (new AgentRow (AgentRowKind.ASSISTANT_MESSAGE, _("Response"), ev.text ?? ""));
                    }
                    break;
                case AgentEventKind.TOOL_USE:
                    s_text = null;
                    if (ev.tool_name == "Bash") {
                        l_tool = null;
                        string cmd = "$ " + (ev.tool_input ?? "(command)");
                        if (l_bash == null) {
                            l_bash = new AgentRow (AgentRowKind.BASH_GROUP, "Bash", "");
                            l_bash.expanded = expand_tools;
                            l_bash.items.add (cmd);
                            l_bash.count = 1;
                            l_bash.body = cmd;
                            target.add (l_bash);
                        } else {
                            l_bash.items.add (cmd);
                            l_bash.count = l_bash.items.size;
                            l_bash.body = l_bash.combined_items_text ();
                        }
                    } else {
                        l_bash = null;
                        string call = "%s(%s)".printf (ev.tool_name ?? "tool", ev.tool_input ?? "");
                        if (l_tool == null) {
                            l_tool = new AgentRow (AgentRowKind.TOOL_GROUP, _("Tool Uses"), "");
                            l_tool.expanded = expand_tools;
                            l_tool.items.add (call);
                            l_tool.count = 1;
                            l_tool.body = call;
                            target.add (l_tool);
                        } else {
                            l_tool.items.add (call);
                            l_tool.count = l_tool.items.size;
                            l_tool.body = l_tool.combined_items_text ();
                        }
                    }
                    break;
                case AgentEventKind.TOOL_RESULT:
                    string res = ev.tool_output ?? "";
                    if (ev.tool_name == "Edit" && res != "") {
                        var frow = new AgentRow (AgentRowKind.FILE_CHANGE, "File Change", res);
                        frow.is_error = ev.is_error;
                        target.add (frow);
                    } else if (ev.is_error && res != "") {
                        var erow = new AgentRow (AgentRowKind.ERROR, "Tool Error", res);
                        erow.is_error = true;
                        target.add (erow);
                    }
                    break;
                case AgentEventKind.RESULT:
                    s_text = null;
                    s_think = null;
                    l_bash = null;
                    l_tool = null;
                    string summary = (ev.text != null && ev.text != "") ? ev.text : (ev.is_error ? "Failed" : "Completed");
                    var rrow = new AgentRow (
                        ev.is_error ? AgentRowKind.ERROR : AgentRowKind.RESULT,
                        ev.is_error ? "Run Failed" : "Result",
                        summary
                    );
                    rrow.is_error = ev.is_error;
                    rrow.cost_usd = ev.cost_usd;
                    rrow.input_tokens = ev.input_tokens;
                    rrow.output_tokens = ev.output_tokens;
                    rrow.tokens_summary = _("Tokens: %lld in / %lld out · \$%.4f").printf (
                        ev.input_tokens, ev.output_tokens, ev.cost_usd
                    );
                    target.add (rrow);
                    break;
                case AgentEventKind.ERROR:
                    s_text = null;
                    s_think = null;
                    l_bash = null;
                    l_tool = null;
                    var err = new AgentRow (AgentRowKind.ERROR, "Error", ev.text ?? "Unknown error");
                    err.is_error = true;
                    target.add (err);
                    break;
                default:
                    string raw_txt = ev.text ?? "";
                    if (raw_txt != "" && raw_txt != "Turn started") {
                        var raw_row = new AgentRow (AgentRowKind.RAW, "Raw event", raw_txt);
                        raw_row.expanded = expand_tools;
                        target.add (raw_row);
                    }
                    break;
            }
        }

        private void reset_streaming_folds () {
            streaming_text_row = null;
            streaming_thinking_row = null;
            last_bash_row = null;
            last_tool_row = null;
        }

        private void push_row (AgentRow row) {
            rows.append (row);
            while ((int) rows.get_n_items () > MAX_ROWS && rows.get_n_items () > 1) {
                rows.remove (1);
            }
        }

        private void schedule_draft_save () {
            if (draft_save_tid != 0) {
                GLib.Source.remove (draft_save_tid);
            }
            draft_save_tid = GLib.Timeout.add (250, () => {
                draft_save_tid = 0;
                agent_service.save_session (repo.repo_key, session);
                return GLib.Source.REMOVE;
            });
        }

        /**
         * Renders paragraphs, bullet lines (`- ` / `* ` / `• `), and inline `` `code` `` spans
         * into safe Pango markup; any other markdown constructs render as escaped plain text.
         */
        public static string format_simple_markdown_pango (string raw) {
            var out_sb = new GLib.StringBuilder ();
            string[] lines = raw.split ("\n");
            for (int i = 0; i < lines.length; i++) {
                if (i > 0) {
                    out_sb.append_c ('\n');
                }
                string line = lines[i];
                string trimmed_l = line.chomp ();
                if (trimmed_l.has_prefix ("- ") || trimmed_l.has_prefix ("* ")) {
                    out_sb.append ("• ");
                    trimmed_l = trimmed_l.substring (2);
                }
                append_inline_code_pango (out_sb, trimmed_l);
            }
            return out_sb.str;
        }

        private static void append_inline_code_pango (GLib.StringBuilder sb, string text) {
            int pos = 0;
            while (pos < text.length) {
                int open = text.index_of_char ('`', pos);
                if (open < 0) {
                    sb.append (GLib.Markup.escape_text (text.substring (pos)));
                    break;
                }
                int close = text.index_of_char ('`', open + 1);
                if (close < 0) {
                    sb.append (GLib.Markup.escape_text (text.substring (pos)));
                    break;
                }
                if (open > pos) {
                    sb.append (GLib.Markup.escape_text (text.substring (pos, open - pos)));
                }
                string inner = text.substring (open + 1, close - open - 1);
                sb.append ("<tt>");
                sb.append (GLib.Markup.escape_text (inner));
                sb.append ("</tt>");
                pos = close + 1;
            }
        }

        public static string sandbox_label (AgentSandboxMode m) {
            switch (m) {
                case AgentSandboxMode.READ_ONLY:       return _("Read Only");
                case AgentSandboxMode.FULL_ACCESS:     return _("Full Access");
                default:                               return _("Workspace Write");
            }
        }

        public static AgentEffort effort_from_index (int idx) {
            switch (idx) {
                case 0:  return AgentEffort.LOW;
                case 2:  return AgentEffort.HIGH;
                case 3:  return AgentEffort.XHIGH;
                case 4:  return AgentEffort.MAX;
                default: return AgentEffort.MEDIUM;
            }
        }

        public static int index_for_effort (AgentEffort e) {
            switch (e) {
                case AgentEffort.LOW:   return 0;
                case AgentEffort.HIGH:  return 2;
                case AgentEffort.XHIGH: return 3;
                case AgentEffort.MAX:   return 4;
                default:                return 1;
            }
        }

        public static AgentSandboxMode sandbox_from_index (int idx) {
            switch (idx) {
                case 1: return AgentSandboxMode.READ_ONLY;
                case 2: return AgentSandboxMode.FULL_ACCESS;
                default: return AgentSandboxMode.WORKSPACE_WRITE;
            }
        }

        public static int index_for_sandbox (AgentSandboxMode m) {
            switch (m) {
                case AgentSandboxMode.READ_ONLY:   return 1;
                case AgentSandboxMode.FULL_ACCESS: return 2;
                default:                           return 0;
            }
        }
    }

    /** One repository tab inside {@link AgentWindowViewModel} (and reused in Standard Agents mode). */
    public class AgentRepoTabViewModel : ViewModel {
        public RepositorySession repo { get; construct; }
        public AgentService agent_service { get; construct; }
        public SettingsService settings { get; construct; }

        public GLib.ListStore sessions { get; private set; }
        public AgentSessionViewModel? selected_session { get; set; default = null; }
        public bool show_drafts { get; set; default = true; }
        public bool expand_tools { get; set; default = false; }

        public string repo_name { get; private set; default = ""; }
        public string tab_title { get; private set; default = ""; }
        public string header_title { get; private set; default = ""; }
        public string active_badge_text { get; private set; default = ""; }
        public string status_bar_text { get; private set; default = ""; }
        public string status_activity_text { get; private set; default = ""; }
        public int active_count { get; private set; default = 0; }
        public int draft_count { get; private set; default = 0; }

        public bool claude_enabled { get; private set; default = false; }
        public bool codex_enabled { get; private set; default = false; }
        public bool init_submodules_on_start { get; set; default = true; }
        public bool has_submodules { get; private set; default = false; }
        public string new_claude_tooltip { get; private set; default = ""; }
        public string new_codex_tooltip { get; private set; default = ""; }

        private ulong add_sig = 0;
        private ulong rem_sig = 0;
        private ulong upd_sig = 0;
        private ulong set_sig = 0;
        private ulong sub_sig = 0;

        public AgentRepoTabViewModel (
            RepositorySession repo,
            AgentService agent_service,
            SettingsService settings
        ) {
            Object (repo: repo, agent_service: agent_service, settings: settings);
        }

        construct {
            active_badge_text = _("0 active");
            status_activity_text = _("Ready");
            new_claude_tooltip = _("Start a Claude Code agent session");
            new_codex_tooltip = _("Start an experimental Codex agent session");
            sessions = new GLib.ListStore (typeof (AgentSessionViewModel));
            var root = repo.info.work_tree ?? repo.info.git_dir;
            repo_name = GLib.Path.get_basename (root.get_path () ?? "Repository");

            sync_sessions ();
            refresh_provider_availability ();
            has_submodules = (repo.submodules != null && repo.submodules.size > 0);
            sub_sig = repo.submodules_changed.connect (() => {
                has_submodules = (repo.submodules != null && repo.submodules.size > 0);
            });

            add_sig = agent_service.session_added.connect ((rk, s) => {
                if (rk == repo.repo_key) {
                    sync_sessions (s.session_id);
                }
            });
            rem_sig = agent_service.session_removed.connect ((rk, sid) => {
                if (rk == repo.repo_key) {
                    sync_sessions ();
                }
            });
            upd_sig = agent_service.session_updated.connect ((s) => {
                update_counts ();
            });
            set_sig = settings.changed.connect ((key) => {
                if (key == "ai-providers-enabled" || key.has_prefix ("ai-")) {
                    refresh_provider_availability ();
                }
            });
            notify["show-drafts"].connect (() => {
                sync_sessions ();
            });
            notify["expand-tools"].connect (() => {
                uint n = sessions.get_n_items ();
                for (uint i = 0; i < n; i++) {
                    var vm = sessions.get_item (i) as AgentSessionViewModel;
                    if (vm != null) {
                        vm.expand_tools = expand_tools;
                    }
                }
            });
            notify["selected-session"].connect (() => {
                if (selected_session != null) {
                    selected_session.mark_read ();
                }
            });
        }

        public override void dispose_vm () {
            dispose_all_session_vms ();
            if (add_sig != 0) { agent_service.disconnect (add_sig); add_sig = 0; }
            if (rem_sig != 0) { agent_service.disconnect (rem_sig); rem_sig = 0; }
            if (upd_sig != 0) { agent_service.disconnect (upd_sig); upd_sig = 0; }
            if (set_sig != 0) { settings.disconnect (set_sig); set_sig = 0; }
            if (sub_sig != 0) { repo.disconnect (sub_sig); sub_sig = 0; }
            base.dispose_vm ();
        }

        public void refresh_provider_availability () {
            claude_enabled = settings.is_provider_enabled ("claude");
            codex_enabled = settings.is_provider_enabled ("codex");
            new_claude_tooltip = claude_enabled
                ? _("Start a Claude Code agent session in an isolated worktree")
                : _("Enable Claude Code in Preferences → AI Integration");
            new_codex_tooltip = codex_enabled
                ? _("Start a Codex agent session in an isolated worktree (experimental)")
                : _("Enable Codex in Preferences → AI Integration");
        }

        public AgentSessionViewModel create_draft (AgentProviderId provider) {
            var sess = agent_service.create_draft_session (repo, provider);
            sync_sessions (sess.session_id);
            return selected_session;
        }

        public bool needs_first_session_consent () {
            return !settings.is_confirmation_suppressed ("agent-first-session");
        }

        public void mark_first_session_confirmed (bool dont_ask_again) {
            if (dont_ask_again) {
                settings.suppress_confirmation ("agent-first-session");
            }
        }

        public string build_launch_preview (AgentSessionViewModel vm, string prompt) {
            var req = new AgentRunRequest ();
            req.provider = vm.session.provider;
            req.prompt = prompt;
            req.model = vm.composer_model;
            req.effort = AgentSessionViewModel.effort_from_index (vm.effort_index);
            req.sandbox = AgentSessionViewModel.sandbox_from_index (vm.sandbox_index);
            string wd = vm.session.worktree_path ?? agent_service.planned_worktree_path (repo.repo_key, vm.session.session_id);
            req.working_dir = GLib.File.new_for_path (wd);
            var prov = agent_service.provider_for (vm.session.provider);
            string[] cmd = prov.build_command (req, null);
            return "Command: %s\nWorking directory: %s\nBranch: %s".printf (
                string.joinv (" ", cmd),
                wd,
                vm.session.branch_name ?? agent_service.planned_branch_name (vm.session.provider, vm.session.session_id)
            );
        }

        public async void send_or_steer_async (AgentSessionViewModel vm, string prompt) throws GLib.Error {
            string p = prompt.strip ();
            if (p == "") {
                return;
            }
            vm.draft_prompt = "";
            vm.session.composer_text = "";
            if (vm.is_running) {
                yield agent_service.steer_session_async (repo, vm.session, p);
            } else if (vm.session.worktree_path == null || vm.session.worktree_path == "") {
                vm.session.init_submodules = init_submodules_on_start;
                yield agent_service.start_session_async (repo, vm.session, p, true);
            } else {
                yield agent_service.resume_session_async (repo, vm.session, p);
            }
        }

        public async void stop_selected_async () {
            if (selected_session != null) {
                yield agent_service.stop_session_async (repo.repo_key, selected_session.session);
            }
        }

        private void dispose_all_session_vms () {
            uint n = sessions.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var vm = sessions.get_item (i) as AgentSessionViewModel;
                if (vm != null) {
                    vm.dispose_vm ();
                }
            }
            sessions.remove_all ();
        }

        public void sync_sessions (string? select_id = null) {
            string? target_id = select_id ?? (selected_session != null ? selected_session.session.session_id : null);
            var store = agent_service.sessions_for (repo.repo_key);
            var old_map = new Gee.HashMap<string, AgentSessionViewModel> ();
            for (uint i = 0; i < sessions.get_n_items (); i++) {
                var old_vm = sessions.get_item (i) as AgentSessionViewModel;
                if (old_vm != null) {
                    old_map[old_vm.session.session_id] = old_vm;
                }
            }

            sessions.remove_all ();
            AgentSessionViewModel? next_sel = null;
            for (uint i = 0; i < store.get_n_items (); i++) {
                var s = store.get_item (i) as AgentSession;
                if (s == null) {
                    continue;
                }
                bool s_is_draft = (s.worktree_path == null || s.worktree_path == "") &&
                    s.status == AgentSessionStatus.IDLE && s.provider_session_id == null;
                if (!show_drafts && s_is_draft) {
                    continue;
                }
                AgentSessionViewModel? vm = old_map.get (s.session_id);
                if (vm == null) {
                    vm = new AgentSessionViewModel (s, repo, agent_service);
                    vm.expand_tools = expand_tools;
                } else {
                    old_map.unset (s.session_id);
                }
                sessions.append (vm);
                if (target_id != null && s.session_id == target_id) {
                    next_sel = vm;
                } else if (next_sel == null) {
                    next_sel = vm;
                }
            }
            foreach (var unused in old_map.values) {
                unused.dispose_vm ();
            }
            selected_session = next_sel;
            update_counts ();
        }

        private void update_counts () {
            int active = 0;
            int drafts = 0;
            var store = agent_service.sessions_for (repo.repo_key);
            for (uint i = 0; i < store.get_n_items (); i++) {
                var s = store.get_item (i) as AgentSession;
                if (s == null) {
                    continue;
                }
                if (s.status == AgentSessionStatus.RUNNING) {
                    active++;
                }
                if ((s.worktree_path == null || s.worktree_path == "") &&
                    s.status == AgentSessionStatus.IDLE && s.provider_session_id == null) {
                    drafts++;
                }
            }
            active_count = active;
            draft_count = drafts;
            int badge_num = active > 0 ? active : (int) store.get_n_items ();
            tab_title = "%s (%d)".printf (repo_name, badge_num);
            header_title = _("Sessions & Drafts — %s").printf (repo_name);
            active_badge_text = _("%d active").printf (active);
            status_bar_text = "%s · %s · %s".printf (
                repo_name,
                ngettext ("%d active session", "%d active sessions", (ulong) active).printf (active),
                ngettext ("%d draft", "%d drafts", (ulong) drafts).printf (drafts)
            );
            status_activity_text = active > 0 ? _("Running") : _("Ready");
        }
    }

    /** Multi-repository controller backing `tool_agent_window.ui`. */
    public class AgentWindowViewModel : ViewModel {
        public AgentService agent_service { get; construct; }
        public SettingsService settings { get; construct; }
        public GLib.ListStore tabs { get; private set; }
        public AgentRepoTabViewModel? selected_tab { get; set; default = null; }

        public AgentWindowViewModel (
            AgentService agent_service,
            SettingsService settings,
            RepositorySession? initial_repo = null
        ) {
            Object (agent_service: agent_service, settings: settings);
            if (initial_repo != null) {
                open_or_select_repo (initial_repo);
            }
        }

        construct {
            tabs = new GLib.ListStore (typeof (AgentRepoTabViewModel));
        }

        public AgentRepoTabViewModel open_or_select_repo (RepositorySession repo) {
            for (uint i = 0; i < tabs.get_n_items (); i++) {
                var t = tabs.get_item (i) as AgentRepoTabViewModel;
                if (t != null && t.repo.repo_key == repo.repo_key) {
                    selected_tab = t;
                    return t;
                }
            }
            var tab = new AgentRepoTabViewModel (repo, agent_service, settings);
            tabs.append (tab);
            selected_tab = tab;
            return tab;
        }

        public void close_tab (AgentRepoTabViewModel tab) {
            for (uint i = 0; i < tabs.get_n_items (); i++) {
                var t = tabs.get_item (i) as AgentRepoTabViewModel;
                if (t == tab) {
                    t.dispose_vm ();
                    tabs.remove (i);
                    break;
                }
            }
            if (tabs.get_n_items () > 0) {
                selected_tab = tabs.get_item (0) as AgentRepoTabViewModel;
            } else {
                selected_tab = null;
            }
        }

        public override void dispose_vm () {
            for (uint i = 0; i < tabs.get_n_items (); i++) {
                var t = tabs.get_item (i) as AgentRepoTabViewModel;
                if (t != null) {
                    t.dispose_vm ();
                }
            }
            tabs.remove_all ();
            base.dispose_vm ();
        }
    }
}
