using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public class AgentDeleteSafety : GLib.Object {
        public bool has_worktree { get; set; default = false; }
        public bool has_branch { get; set; default = false; }
        public Gee.ArrayList<string> dirty_files { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> unmerged_commits { get; private set; default = new Gee.ArrayList<string> (); }

        public bool needs_force {
            get { return dirty_files.size > 0 || unmerged_commits.size > 0; }
        }
    }

    /**
     * Manages AI coding agent sessions across repositories: worktree creation,
     * provider process lifecycle, event streaming, transcript persistence,
     * restart recovery, and safe session deletion.
     */
    public class AgentService : GLib.Object {
        public const int64 MAX_TRANSCRIPT_BYTES = 50 * 1024 * 1024;
        public const int MAX_CACHED_TAIL_EVENTS = 5000;
        private const string BASE36_CHARS = "0123456789abcdefghijklmnopqrstuvwxyz";

        public SettingsService settings { get; private set; }
        public JobQueue jobs { get; private set; }
        public string? custom_data_dir { get; private set; }
        public bool use_fake_provider { get; set; default = false; }
        public bool persist_to_disk { get; set; default = true; }

        public signal void session_added (string repo_key, AgentSession session);
        public signal void session_removed (string repo_key, string session_id);
        public signal void session_updated (AgentSession session);
        public signal void session_event (AgentSession session, AgentEvent ev);

        private ClaudeCodeProvider claude_provider = new ClaudeCodeProvider ();
        private CodexProvider codex_provider = new CodexProvider ();
        private FakeAgentProvider fake_provider = new FakeAgentProvider ();

        private Gee.HashMap<string, GLib.ListStore> repo_sessions = new Gee.HashMap<string, GLib.ListStore> ();
        private Gee.HashMap<string, AgentProcess> active_processes = new Gee.HashMap<string, AgentProcess> ();
        private Gee.HashMap<string, bool> stop_requested_ids = new Gee.HashMap<string, bool> ();
        private Gee.HashMap<string, Gee.ArrayList<AgentEvent>> cached_events =
            new Gee.HashMap<string, Gee.ArrayList<AgentEvent>> ();
        private Gee.HashMap<string, Gee.ArrayList<AgentEvent>> pending_live_events =
            new Gee.HashMap<string, Gee.ArrayList<AgentEvent>> ();
        private Gee.HashSet<string> loading_events_ids = new Gee.HashSet<string> ();
        private Gee.HashMap<string, int64?> events_start_offset = new Gee.HashMap<string, int64?> ();
        private Gee.HashMap<string, bool> transcript_truncated = new Gee.HashMap<string, bool> ();

        public AgentService (SettingsService settings, JobQueue jobs, string? data_dir = null) {
            this.settings = settings;
            this.jobs = jobs;
            this.custom_data_dir = data_dir;
        }

        public AgentProvider provider_for (AgentProviderId id) {
            if (use_fake_provider) {
                return fake_provider;
            }
            switch (id) {
                case AgentProviderId.CODEX:       return codex_provider;
                default:                          return claude_provider;
            }
        }

        public AgentProvider[] all_real_providers () {
            return { claude_provider, codex_provider };
        }

        public async AgentProviderDescriptor detect_provider (
            AgentProviderId id,
            GLib.Cancellable? c = null
        ) {
            var prov = provider_for (id);
            string? custom_path = (id == AgentProviderId.CLAUDE_CODE)
                ? settings.ai_claude_path
                : settings.ai_codex_path;
            return yield prov.detect (custom_path, c);
        }

        public int active_sessions_count () {
            int n = 0;
            foreach (var p in active_processes.values) {
                if (p.running) {
                    n++;
                }
            }
            return n;
        }

        public async void stop_all_async () {
            var running_list = new Gee.ArrayList<AgentProcess> ();
            foreach (var entry in active_processes.entries) {
                if (entry.value.running) {
                    stop_requested_ids[entry.key] = true;
                    running_list.add (entry.value);
                }
            }
            foreach (var proc in running_list) {
                yield proc.stop_async ();
            }
        }

        public string data_root () {
            if (custom_data_dir != null && custom_data_dir != "") {
                return custom_data_dir;
            }
            string? xdg = GLib.Environment.get_variable ("XDG_DATA_HOME");
            if (xdg != null && xdg != "") {
                return xdg;
            }
            return GLib.Environment.get_user_data_dir ();
        }

        public string effective_worktree_root () {
            string configured = settings.ai_worktree_root.strip ();
            if (configured != "") {
                return configured;
            }
            return GLib.Path.build_filename (data_root (), "nogit", "worktrees");
        }

        public string sessions_root () {
            return GLib.Path.build_filename (data_root (), "nogit", "agents");
        }

        public static string safe_repo_slug (string repo_key) {
            string parent = GLib.Path.get_dirname (repo_key);
            string name = GLib.Path.get_basename (parent);
            if (name == "" || name == "/" || name == ".") {
                name = GLib.Path.get_basename (repo_key);
            }
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < name.length && sb.len < 24; i++) {
                char c = name[i];
                if (c.isalnum () || c == '-' || c == '_') {
                    sb.append_c (c);
                } else {
                    sb.append_c ('-');
                }
            }
            if (sb.len == 0) {
                sb.append ("repo");
            }
            string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, repo_key);
            return "%s-%s".printf (sb.str, hash.substring (0, 8));
        }

        public string repo_sessions_dir (string repo_key) {
            return GLib.Path.build_filename (sessions_root (), safe_repo_slug (repo_key));
        }

        public string session_dir_for (string repo_key, string session_id) {
            return GLib.Path.build_filename (repo_sessions_dir (repo_key), session_id);
        }

        public GLib.ListStore sessions_for (string repo_key) {
            var existing = repo_sessions.get (repo_key);
            if (existing != null) {
                return existing;
            }
            var store = new GLib.ListStore (typeof (AgentSession));
            repo_sessions[repo_key] = store;
            load_saved_sessions (repo_key, store);
            return store;
        }

        public string[] known_repo_keys () {
            var list = new Gee.ArrayList<string> ();
            foreach (string k in repo_sessions.keys) {
                list.add (k);
            }
            return list.to_array ();
        }

        private void load_saved_sessions (string repo_key, GLib.ListStore store) {
            string dir_path = repo_sessions_dir (repo_key);
            if (!GLib.FileUtils.test (dir_path, GLib.FileTest.IS_DIR)) {
                return;
            }
            try {
                var dir = GLib.Dir.open (dir_path, 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string sfile = GLib.Path.build_filename (dir_path, name, "session.json");
                    if (!GLib.FileUtils.test (sfile, GLib.FileTest.IS_REGULAR)) {
                        continue;
                    }
                    string? backup = null;
                    var node = JsonStore.load_or_backup (sfile, out backup);
                    var s = AgentSession.from_json (node);
                    if (s == null) {
                        continue;
                    }
                    if (s.status == AgentSessionStatus.RUNNING) {
                        s.status = AgentSessionStatus.STOPPED;
                        save_session (repo_key, s);
                    }
                    store.append (s);
                }
            } catch (GLib.Error e) {
                GLib.warning ("Unable to scan agent sessions directory '%s': %s", dir_path, e.message);
            }
        }

        public async void reconcile_repository_async (
            RepositorySession repo,
            GLib.Cancellable? c = null
        ) {
            if (!persist_to_disk) {
                return;
            }
            var store = sessions_for (repo.repo_key);
            string managed_prefix = GLib.Path.build_filename (
                effective_worktree_root (),
                safe_repo_slug (repo.repo_key)
            );
            if (store.get_n_items () == 0 && !GLib.FileUtils.test (managed_prefix, GLib.FileTest.IS_DIR)) {
                return;
            }
            var existing_paths = new Gee.HashSet<string> ();
            try {
                var wts = yield repo.backend.worktrees (repo.info, c);
                foreach (var wt in wts) {
                    if (wt.path != null) {
                        string? p = wt.path.get_path ();
                        if (p != null) {
                            existing_paths.add (PathUtil.canonical_path (p));
                        }
                    }
                }
            } catch (GLib.Error e) {
                return;
            }

            try {
                if (repo.git_operations != null && GLib.FileUtils.test (managed_prefix, GLib.FileTest.IS_DIR)) {
                    var job = new WorktreePruneJob (repo, GLib.File.new_for_path (managed_prefix));
                    yield jobs.submit_and_wait (job, repo, c);
                }
            } catch (GLib.Error e) {
            }

            uint n = store.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var s = store.get_item (i) as AgentSession;
                if (s == null || s.worktree_path == null || s.worktree_path == "") {
                    continue;
                }
                string canon = PathUtil.canonical_path (s.worktree_path);
                if (!existing_paths.contains (canon) || !GLib.FileUtils.test (s.worktree_path, GLib.FileTest.IS_DIR)) {
                    if (s.status != AgentSessionStatus.WORKTREE_MISSING) {
                        s.status = AgentSessionStatus.WORKTREE_MISSING;
                        save_session (repo.repo_key, s);
                        session_updated (s);
                    }
                } else {
                    yield refresh_worktree_metrics_async (repo, s, c);
                }
            }
        }

        public AgentSession create_draft_session (
            RepositorySession repo,
            AgentProviderId provider,
            string? base_branch = null,
            string title = ""
        ) {
            var store = sessions_for (repo.repo_key);
            string sid = generate_short_id (store);
            var s = new AgentSession (sid);
            s.provider = provider;
            s.repo_path = (repo.info.work_tree ?? repo.info.git_dir).get_path () ?? "";
            string? resolved_base = base_branch;
            if (resolved_base == null || resolved_base == "") {
                resolved_base = (repo.head != null && !repo.head.detached && repo.head.branch != null)
                    ? repo.head.branch
                    : "HEAD";
            }
            s.base_branch = resolved_base;
            if (repo.head != null && repo.head.oid != null) {
                s.base_oid = repo.head.oid.hex;
            }
            s.model = settings.get_default_model (provider.to_id ())
                ?? provider_for (provider).descriptor.default_model;
            s.effort = AgentEffort.from_id (settings.ai_default_effort);
            s.sandbox = AgentSandboxMode.from_id (settings.ai_default_sandbox);
            s.title = title.strip () != "" ? title.strip () : "New %s Conversation".printf (
                provider == AgentProviderId.CODEX ? "Codex" : "Claude"
            );
            s.status = AgentSessionStatus.IDLE;
            s.created_at = new GLib.DateTime.now_utc ();
            s.updated_at = s.created_at;
            save_session (repo.repo_key, s);
            store.insert (0, s);
            session_added (repo.repo_key, s);
            return s;
        }

        public string planned_branch_name (AgentProviderId provider, string session_id, GitBackend? backend = null, RepoInfo? info = null) {
            return RefNameRules.agent_branch_name (provider.to_id (), session_id);
        }

        public string planned_worktree_path (string repo_key, string session_id) {
            return GLib.Path.build_filename (
                effective_worktree_root (),
                safe_repo_slug (repo_key),
                session_id
            );
        }

        public bool is_provider_allowed (AgentProviderId provider) {
            return settings.is_provider_enabled (provider.to_id ());
        }

        public async void start_session_async (
            RepositorySession repo,
            AgentSession session,
            string prompt,
            bool create_worktree = true,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (!is_provider_allowed (session.provider)) {
                throw new GitError.FAILED (
                    "Provider '%s' is disabled in Preferences.", session.provider.to_id ()
                );
            }
            if (active_processes.has_key (session.session_id) && active_processes[session.session_id].running) {
                throw new GitError.FAILED ("Agent session is already running.");
            }

            if (session.title.has_prefix ("New ") && prompt.strip () != "") {
                string first_line = prompt.strip ().split ("\n")[0].strip ();
                if (first_line.length > 60) {
                    first_line = first_line.substring (0, 60) + "…";
                }
                session.title = first_line;
            }

            if (create_worktree && (session.worktree_path == null || session.worktree_path == "")) {
                yield prepare_worktree_async (repo, session, session.init_submodules, c);
            }

            var req = build_run_request (repo, session, prompt, false);
            yield launch_process_async (repo, session, req, prompt);
        }

        public async void resume_session_async (
            RepositorySession repo,
            AgentSession session,
            string prompt,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (!is_provider_allowed (session.provider)) {
                throw new GitError.FAILED (
                    "Provider '%s' is disabled in Preferences.", session.provider.to_id ()
                );
            }
            if (active_processes.has_key (session.session_id) && active_processes[session.session_id].running) {
                throw new GitError.FAILED ("Agent session is already running.");
            }
            if (session.worktree_path != null && session.worktree_path != "" &&
                !GLib.FileUtils.test (session.worktree_path, GLib.FileTest.IS_DIR)) {
                session.status = AgentSessionStatus.WORKTREE_MISSING;
                save_session (repo.repo_key, session);
                session_updated (session);
                throw new GitError.FAILED ("Session worktree is missing from disk.");
            }
            var req = build_run_request (repo, session, prompt, true);
            yield launch_process_async (repo, session, req, prompt);
        }

        public async bool steer_session_async (
            RepositorySession repo,
            AgentSession session,
            string message,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var proc = active_processes.get (session.session_id);
            if (proc != null && proc.running) {
                var prov = provider_for (session.provider);
                if (prov.supports_stdin_steer ()) {
                    append_and_emit_event (repo.repo_key, session, new AgentEvent (
                        AgentEventKind.USER_PROMPT, message
                    ), true);
                    return proc.send_steer (message);
                }
                // Non-streaming provider (Codex): stop active turn then resume with the new message.
                stop_requested_ids[session.session_id] = true;
                yield proc.stop_async ();
                yield resume_session_async (repo, session, message, c);
                return true;
            }
            yield resume_session_async (repo, session, message, c);
            return true;
        }

        public async void stop_session_async (string repo_key, AgentSession session) {
            var proc = active_processes.get (session.session_id);
            if (proc != null && proc.running) {
                stop_requested_ids[session.session_id] = true;
                yield proc.stop_async ();
            }
            if (session.status == AgentSessionStatus.RUNNING) {
                session.status = AgentSessionStatus.STOPPED;
                session.updated_at = new GLib.DateTime.now_utc ();
                save_session (repo_key, session);
                session_updated (session);
            }
        }

        public async string run_one_shot_async (
            AgentProviderId provider_id,
            string prompt,
            GLib.File? working_dir = null,
            int timeout_seconds = 120,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (!is_provider_allowed (provider_id)) {
                throw new GitError.FAILED (
                    "Provider '%s' is disabled in Preferences.", provider_id.to_id ()
                );
            }
            var prov = provider_for (provider_id);
            string? custom_path = (provider_id == AgentProviderId.CLAUDE_CODE)
                ? settings.ai_claude_path
                : settings.ai_codex_path;
            string? bin = (custom_path != null && custom_path.strip () != "")
                ? custom_path.strip ()
                : null;

            var req = new AgentRunRequest ();
            req.provider = provider_id;
            req.prompt = prompt;
            req.working_dir = working_dir;
            req.model = settings.get_default_model (provider_id.to_id ()) ?? prov.descriptor.default_model;
            req.effort = AgentEffort.from_id (settings.ai_default_effort);
            req.sandbox = AgentSandboxMode.READ_ONLY;
            req.max_turns = 1;

            var proc = prov.create_process (req, bin);
            var text_acc = new GLib.StringBuilder ();
            string? final_result = null;
            string? last_error = null;
            bool done = false;
            bool timed_out = false;
            int exit_code = 0;
            string err_tail = "";

            proc.event_received.connect ((ev) => {
                if (ev.kind == AgentEventKind.TEXT_DELTA && ev.text != null) {
                    text_acc.append (ev.text);
                } else if (ev.kind == AgentEventKind.TEXT_MESSAGE && ev.text != null) {
                    text_acc.assign (ev.text);
                } else if (ev.kind == AgentEventKind.RESULT) {
                    if (ev.is_error) {
                        last_error = ev.text ?? "Provider returned error result";
                    } else if (ev.text != null && ev.text.strip () != "") {
                        final_result = ev.text;
                    }
                } else if (ev.kind == AgentEventKind.ERROR && ev.text != null) {
                    last_error = ev.text;
                }
            });

            GLib.SourceFunc? cb = run_one_shot_async.callback;
            proc.exited.connect ((status, tail) => {
                done = true;
                exit_code = status;
                err_tail = tail;
                if (cb != null) {
                    var r = (owned) cb;
                    r ();
                }
            });

            uint timeout_id = 0;
            if (timeout_seconds > 0) {
                timeout_id = GLib.Timeout.add_seconds ((uint) timeout_seconds, () => {
                    timeout_id = 0;
                    if (!done) {
                        timed_out = true;
                        proc.stop_async.begin ();
                    }
                    return GLib.Source.REMOVE;
                });
            }
            ulong cancel_id = 0;
            if (c != null) {
                cancel_id = c.connect (() => {
                    if (!done) {
                        proc.stop_async.begin ();
                    }
                });
            }

            proc.start ();
            while (!done) {
                yield;
            }
            if (timeout_id != 0) {
                GLib.Source.remove (timeout_id);
            }
            if (c != null && cancel_id != 0) {
                c.disconnect (cancel_id);
            }

            if (c != null && c.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Cancelled");
            }
            if (timed_out) {
                throw new GLib.IOError.TIMED_OUT ("Timed out after %d s", timeout_seconds);
            }
            if (last_error != null) {
                throw new GitError.FAILED (last_error);
            }
            if (exit_code != 0) {
                throw new GitError.FAILED (err_tail.strip () != "" ? err_tail.strip () : "Exited with %d".printf (exit_code));
            }
            string reply = text_acc.str.strip ();
            if (reply == "" && final_result != null) {
                reply = final_result.strip ();
            }
            if (reply == "") {
                throw new GitError.FAILED ("Provider returned an empty reply.");
            }
            return reply;
        }

        public async AgentDeleteSafety check_delete_safety_async (
            RepositorySession repo,
            AgentSession session,
            GLib.Cancellable? c = null
        ) {
            var safety = new AgentDeleteSafety ();
            if (session.worktree_path != null && session.worktree_path != "" &&
                GLib.FileUtils.test (session.worktree_path, GLib.FileTest.IS_DIR)) {
                safety.has_worktree = true;
                string wd = session.worktree_path;
                try {
                    var files = yield AsyncUtil.run_in_thread<Gee.ArrayList<string>> (() => {
                        return read_dirty_worktree_files (wd);
                    }, c);
                    foreach (string f in files) {
                        safety.dirty_files.add (f);
                    }
                } catch (GLib.Error e) {
                }
            }
            if (session.branch_name != null && session.branch_name != "") {
                try {
                    var refs = yield repo.backend.refs (repo.info, c);
                    string target_full = "refs/heads/" + session.branch_name;
                    foreach (var r in refs) {
                        if (r.full_name == target_full || r.short_name == session.branch_name) {
                            safety.has_branch = true;
                            break;
                        }
                    }
                    if (safety.has_branch) {
                        string? base_ref = session.base_branch;
                        if (base_ref == null || base_ref == "") {
                            base_ref = (repo.head != null && repo.head.branch != null) ? repo.head.branch : null;
                        }
                        if (base_ref != null && base_ref != "" && base_ref != session.branch_name) {
                            var commits = yield collect_range_commits (
                                repo, "%s..%s".printf (base_ref, session.branch_name), 50, c
                            );
                            foreach (var cm in commits) {
                                safety.unmerged_commits.add ("%s %s".printf (cm.oid.short_hex (), cm.subject));
                            }
                        }
                    }
                } catch (GLib.Error e) {
                }
            }
            return safety;
        }

        public async void delete_session_async (
            RepositorySession repo,
            AgentSession session,
            bool remove_worktree,
            bool delete_branch,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield stop_session_async (repo.repo_key, session);

            if (remove_worktree) {
                if (session.worktree_path != null && session.worktree_path != "") {
                    if (GLib.FileUtils.test (session.worktree_path, GLib.FileTest.EXISTS)) {
                        var wt_file = GLib.File.new_for_path (session.worktree_path);
                        var job = new WorktreeRemoveJob (repo, wt_file, force);
                        JobState st = yield jobs.submit_and_wait (job, repo, c);
                        if (st == JobState.CANCELLED) {
                            throw new GLib.IOError.CANCELLED ("Cancelled");
                        }
                    } else if (repo.git_operations != null) {
                        string managed_prefix = GLib.Path.build_filename (
                            effective_worktree_root (),
                            safe_repo_slug (repo.repo_key)
                        );
                        yield jobs.submit_and_wait (
                            new WorktreePruneJob (repo, GLib.File.new_for_path (managed_prefix)),
                            repo,
                            c
                        );
                    }
                }
            }
            if (delete_branch) {
                if (session.branch_name != null && session.branch_name != "" && repo.operations != null) {
                    var refs = yield repo.backend.refs (repo.info, c);
                    string target_full = "refs/heads/" + session.branch_name;
                    foreach (var r in refs) {
                        if (r.full_name == target_full || r.short_name == session.branch_name) {
                            OpOutcome outc = yield repo.operations.delete_branch (session.branch_name, force, false);
                            if (!outc.ok) {
                                if (outc.error != null) {
                                    throw outc.error;
                                }
                                throw new GitError.FAILED (outc.summary ?? "Delete branch failed");
                            }
                            break;
                        }
                    }
                }
            }

            string sdir = session_dir_for (repo.repo_key, session.session_id);
            remove_dir_recursive (sdir);
            cached_events.unset (session.session_id);
            pending_live_events.unset (session.session_id);
            loading_events_ids.remove (session.session_id);
            events_start_offset.unset (session.session_id);
            transcript_truncated.unset (session.session_id);

            var store = sessions_for (repo.repo_key);
            uint n = store.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var item = store.get_item (i) as AgentSession;
                if (item != null && item.session_id == session.session_id) {
                    store.remove (i);
                    break;
                }
            }
            session_removed (repo.repo_key, session.session_id);
        }

        public bool has_cached_events (string session_id) {
            return cached_events.has_key (session_id);
        }

        public bool has_events_file (string repo_key, AgentSession session) {
            if (!persist_to_disk) {
                return false;
            }
            string efile = GLib.Path.build_filename (session_dir_for (repo_key, session.session_id), "events.jsonl");
            return GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR);
        }

        public bool has_older_events (string session_id) {
            int64? off = events_start_offset.get (session_id);
            return off != null && off > 0;
        }

        public Gee.ArrayList<AgentEvent> events_for (string repo_key, AgentSession session) {
            var existing = cached_events.get (session.session_id);
            if (existing != null) {
                return existing;
            }
            var list = new Gee.ArrayList<AgentEvent> ();
            string efile = GLib.Path.build_filename (session_dir_for (repo_key, session.session_id), "events.jsonl");
            if (persist_to_disk && GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR)) {
                try {
                    var prov = provider_for (session.provider);
                    var win = read_events_window_from_file (
                        efile, prov, session.provider_session_id, MAX_CACHED_TAIL_EVENTS, null, null
                    );
                    list = win.events;
                    events_start_offset[session.session_id] = win.start_offset;
                } catch (GLib.Error e) {
                }
            }
            cached_events[session.session_id] = list;
            return list;
        }

        public async Gee.ArrayList<AgentEvent> load_events_async (
            string repo_key,
            AgentSession session,
            int max_events = MAX_CACHED_TAIL_EVENTS,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var existing = cached_events.get (session.session_id);
            if (existing != null) {
                return existing;
            }
            string efile = GLib.Path.build_filename (session_dir_for (repo_key, session.session_id), "events.jsonl");
            if (!persist_to_disk || !GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR)) {
                var merged = new Gee.ArrayList<AgentEvent> ();
                var pend = pending_live_events.get (session.session_id);
                if (pend != null) {
                    merged.add_all (pend);
                    pending_live_events.unset (session.session_id);
                }
                cached_events[session.session_id] = merged;
                events_start_offset[session.session_id] = 0;
                return merged;
            }
            loading_events_ids.add (session.session_id);
            int64? cutoff_bytes = null;
            try {
                var finfo = GLib.File.new_for_path (efile).query_info (
                    GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, c
                );
                cutoff_bytes = finfo.get_size ();
            } catch (GLib.Error e) {
                loading_events_ids.remove (session.session_id);
                throw e;
            }
            var prov = provider_for (session.provider);
            string? init_sid = session.provider_session_id;
            TailWindow win;
            try {
                win = yield AsyncUtil.run_in_thread<TailWindow> (() => {
                    return read_events_window_from_file (efile, prov, init_sid, max_events, cutoff_bytes, c);
                }, c);
            } catch (GLib.Error e) {
                loading_events_ids.remove (session.session_id);
                throw e;
            }
            loading_events_ids.remove (session.session_id);

            var already = cached_events.get (session.session_id);
            if (already != null) {
                return already;
            }
            var live = pending_live_events.get (session.session_id);
            if (live != null && live.size > 0) {
                foreach (var le in live) {
                    win.events.add (le);
                }
                while (win.events.size > MAX_CACHED_TAIL_EVENTS) {
                    win.events.remove_at (0);
                }
                pending_live_events.unset (session.session_id);
            }
            cached_events[session.session_id] = win.events;
            events_start_offset[session.session_id] = win.start_offset;
            return win.events;
        }

        public async Gee.ArrayList<AgentEvent> load_older_events_async (
            string repo_key,
            AgentSession session,
            int max_events = 500,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            int64? cur_off = events_start_offset.get (session.session_id);
            if (cur_off == null || cur_off <= 0) {
                return new Gee.ArrayList<AgentEvent> ();
            }
            string efile = GLib.Path.build_filename (session_dir_for (repo_key, session.session_id), "events.jsonl");
            if (!GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR)) {
                events_start_offset[session.session_id] = 0;
                return new Gee.ArrayList<AgentEvent> ();
            }
            var prov = provider_for (session.provider);
            string? init_sid = session.provider_session_id;
            int64 limit_off = cur_off;
            TailWindow win = yield AsyncUtil.run_in_thread<TailWindow> (() => {
                return read_events_window_from_file (efile, prov, init_sid, max_events, limit_off, c);
            }, c);

            events_start_offset[session.session_id] = win.start_offset;
            var cached = cached_events.get (session.session_id);
            if (cached != null && win.events.size > 0) {
                for (int i = 0; i < win.events.size; i++) {
                    cached.insert (i, win.events.get (i));
                }
            }
            return win.events;
        }

        private class TailWindow : GLib.Object {
            public Gee.ArrayList<AgentEvent> events;
            public int64 start_offset;

            public TailWindow (Gee.ArrayList<AgentEvent> events, int64 start_offset) {
                this.events = events;
                this.start_offset = start_offset;
            }
        }

        private static TailWindow read_events_window_from_file (
            string efile,
            AgentProvider prov,
            string? init_sid,
            int max_events,
            int64? end_offset,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var file = GLib.File.new_for_path (efile);
            var info = file.query_info (GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, c);
            int64 total_size = info.get_size ();
            int64 limit = (end_offset != null && end_offset < total_size) ? end_offset : total_size;
            if (limit <= 0 || max_events <= 0) {
                return new TailWindow (new Gee.ArrayList<AgentEvent> (), 0);
            }

            const int64 CHUNK = 65536;
            var fis = file.read (c);
            int64 pos = limit;
            int newlines = 0;
            int64 seek_start = 0;
            uint8[] buf = new uint8[CHUNK];
            while (pos > 0) {
                if (c != null) {
                    c.set_error_if_cancelled ();
                }
                int64 chunk_start = int64.max (0, pos - CHUNK);
                size_t to_read = (size_t) (pos - chunk_start);
                fis.seek (chunk_start, GLib.SeekType.SET, c);
                size_t got = 0;
                fis.read_all (buf[0:to_read], out got, c);
                if (got == 0) {
                    break;
                }
                for (ssize_t i = (ssize_t) got - 1; i >= 0; i--) {
                    if (buf[i] == '\n') {
                        newlines++;
                        if (newlines >= max_events + 2) {
                            seek_start = chunk_start + i + 1;
                            pos = 0;
                            break;
                        }
                    }
                }
                if (pos > 0) {
                    pos = chunk_start;
                }
            }

            fis.seek (seek_start, GLib.SeekType.SET, c);
            var raw_events = new Gee.ArrayList<AgentEvent> ();
            var event_offsets = new Gee.ArrayList<int64?> ();
            string? sid = init_sid;
            var line_buf = new GLib.ByteArray ();
            int64 line_start = seek_start;
            int64 cur = seek_start;
            while (cur < limit) {
                if (c != null) {
                    c.set_error_if_cancelled ();
                }
                size_t to_read = (size_t) int64.min (CHUNK, limit - cur);
                size_t got = 0;
                fis.read_all (buf[0:to_read], out got, c);
                if (got == 0) {
                    break;
                }
                for (size_t i = 0; i < got; i++) {
                    uint8 b = buf[i];
                    if (b == '\n') {
                        parse_raw_event_line (line_buf, line_start, prov, ref sid, raw_events, event_offsets);
                        line_buf.set_size (0);
                        line_start = cur + (int64) i + 1;
                    } else if (b != '\r') {
                        uint8[] one = { b };
                        line_buf.append (one);
                    }
                }
                cur += (int64) got;
            }
            if (line_buf.len > 0) {
                parse_raw_event_line (line_buf, line_start, prov, ref sid, raw_events, event_offsets);
            }
            try {
                fis.close (c);
            } catch (GLib.Error e) {
            }

            int64 final_start = seek_start;
            if (raw_events.size > max_events) {
                int drop = raw_events.size - max_events;
                final_start = event_offsets[drop];
                var sliced = new Gee.ArrayList<AgentEvent> ();
                for (int i = drop; i < raw_events.size; i++) {
                    sliced.add (raw_events.get (i));
                }
                raw_events = sliced;
            }
            return new TailWindow (raw_events, final_start);
        }

        private static void parse_raw_event_line (
            GLib.ByteArray line_buf,
            int64 line_start,
            AgentProvider prov,
            ref string? sid,
            Gee.ArrayList<AgentEvent> out_events,
            Gee.ArrayList<int64?> out_offsets
        ) {
            if (line_buf.len == 0) {
                return;
            }
            // Ensure nul-terminated slice matching exact ByteArray length.
            uint8[] nul = { 0 };
            line_buf.append (nul);
            string raw = (string) line_buf.data;
            string valid = raw.validate () ? raw : raw.make_valid ();
            string trimmed = valid.strip ();
            if (trimmed == "") {
                return;
            }
            var ev = AgentEvent.from_json_line (trimmed);
            if (ev != null) {
                out_events.add (ev);
                out_offsets.add (line_start);
                return;
            }
            var batch = new Gee.ArrayList<AgentEvent> ();
            prov.parse_output_line (trimmed, batch, ref sid);
            foreach (var parsed_ev in batch) {
                out_events.add (parsed_ev);
                out_offsets.add (line_start);
            }
        }

        public void save_session (string repo_key, AgentSession session) {
            if (!persist_to_disk) {
                return;
            }
            string path = GLib.Path.build_filename (
                session_dir_for (repo_key, session.session_id),
                "session.json"
            );
            try {
                JsonStore.save_atomic (path, session.to_json ());
            } catch (GLib.Error e) {
                GLib.warning ("Unable to save agent session '%s': %s", session.session_id, e.message);
            }
        }

        public int clear_all_transcripts () {
            cached_events.clear ();
            pending_live_events.clear ();
            loading_events_ids.clear ();
            events_start_offset.clear ();
            transcript_truncated.clear ();
            string root = sessions_root ();
            if (!GLib.FileUtils.test (root, GLib.FileTest.IS_DIR)) {
                return 0;
            }
            int removed = 0;
            try {
                var rdir = GLib.Dir.open (root, 0);
                string? repo_slug;
                while ((repo_slug = rdir.read_name ()) != null) {
                    string rp = GLib.Path.build_filename (root, repo_slug);
                    if (!GLib.FileUtils.test (rp, GLib.FileTest.IS_DIR)) {
                        continue;
                    }
                    var sdir = GLib.Dir.open (rp, 0);
                    string? sid;
                    while ((sid = sdir.read_name ()) != null) {
                        string efile = GLib.Path.build_filename (rp, sid, "events.jsonl");
                        if (GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR)) {
                            if (GLib.FileUtils.unlink (efile) == 0) {
                                removed++;
                            }
                        }
                    }
                }
            } catch (GLib.Error e) {
            }
            return removed;
        }

        public async void refresh_worktree_metrics_async (
            RepositorySession repo,
            AgentSession session,
            GLib.Cancellable? c = null
        ) {
            if (session.worktree_path == null || session.worktree_path == "" ||
                !GLib.FileUtils.test (session.worktree_path, GLib.FileTest.IS_DIR)) {
                return;
            }
            string wd = session.worktree_path;
            int dirty_count = 0;
            try {
                dirty_count = yield AsyncUtil.run_in_thread<int> (() => {
                    return read_dirty_worktree_files (wd).size;
                }, c);
            } catch (GLib.Error e) {
            }
            int ahead = 0;
            if (session.branch_name != null && session.branch_name != "" &&
                session.base_branch != null && session.base_branch != "" &&
                session.base_branch != session.branch_name) {
                try {
                    ahead = yield repo.backend.count_range (
                        repo.info, "%s..%s".printf (session.base_branch, session.branch_name), c
                    );
                } catch (GLib.Error e) {
                }
            }
            if (session.changed_files_count != dirty_count || session.ahead_count != ahead) {
                session.changed_files_count = dirty_count;
                session.ahead_count = ahead;
                session_updated (session);
            }
        }

        private async void prepare_worktree_async (
            RepositorySession repo,
            AgentSession session,
            bool init_submodules,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var refs = yield repo.backend.refs (repo.info, c);
            var existing_names = new Gee.HashSet<string> ();
            foreach (var r in refs) {
                existing_names.add (r.short_name);
            }
            string base_name = RefNameRules.agent_branch_name (session.provider.to_id (), session.session_id);
            string candidate = base_name;
            int suffix = 2;
            while (existing_names.contains (candidate)) {
                candidate = "%s-%d".printf (base_name, suffix++);
            }
            session.branch_name = candidate;
            string wt_path = planned_worktree_path (repo.repo_key, session.session_id);
            session.worktree_path = wt_path;
            string start_point = (session.base_branch != null && session.base_branch != "" && session.base_branch != "HEAD")
                ? session.base_branch
                : (session.base_oid ?? "HEAD");

            var wt_file = GLib.File.new_for_path (wt_path);
            var job = new WorktreeAddJob (repo, wt_file, candidate, start_point);
            try {
                JobState st = yield jobs.submit_and_wait (job, repo, c);
                if (st == JobState.CANCELLED) {
                    throw new GLib.IOError.CANCELLED ("Cancelled");
                }
            } catch (GLib.Error e) {
                session.worktree_path = null;
                throw e;
            }
            bool has_subs = (repo.submodules != null && repo.submodules.size > 0)
                || GLib.FileUtils.test (Path.build_filename (wt_path, ".gitmodules"), GLib.FileTest.IS_REGULAR);
            if (init_submodules && has_subs && repo.git_operations != null) {
                var sub_job = new SubmoduleInitWorktreeJob (repo, wt_file);
                JobState sub_st = yield jobs.submit_and_wait (sub_job, repo, c);
                if (sub_st == JobState.CANCELLED) {
                    throw new GLib.IOError.CANCELLED ("Cancelled");
                }
            }
            save_session (repo.repo_key, session);
        }

        private AgentRunRequest build_run_request (
            RepositorySession repo,
            AgentSession session,
            string prompt,
            bool is_resume
        ) {
            var req = new AgentRunRequest ();
            req.provider = session.provider;
            req.prompt = prompt;
            string? wd = (session.worktree_path != null && session.worktree_path != "")
                ? session.worktree_path
                : ((repo.info.work_tree ?? repo.info.git_dir).get_path ());
            if (wd != null && wd != "") {
                req.working_dir = GLib.File.new_for_path (wd);
            }
            req.model = session.model;
            req.effort = session.effort;
            req.sandbox = session.sandbox;
            if (is_resume) {
                if (session.provider_session_id != null && session.provider_session_id != "") {
                    req.resume_session_id = session.provider_session_id;
                } else {
                    req.continue_latest = true;
                }
            }
            return req;
        }

        private async void launch_process_async (
            RepositorySession repo,
            AgentSession session,
            AgentRunRequest req,
            string prompt
        ) throws GLib.Error {
            var prov = provider_for (session.provider);
            string? custom_path = (session.provider == AgentProviderId.CLAUDE_CODE)
                ? settings.ai_claude_path
                : settings.ai_codex_path;
            string? bin = (custom_path != null && custom_path.strip () != "")
                ? custom_path.strip ()
                : null;

            append_and_emit_event (repo.repo_key, session, new AgentEvent (
                AgentEventKind.USER_PROMPT, prompt
            ), true);

            var proc = prov.create_process (req, bin);
            active_processes[session.session_id] = proc;
            stop_requested_ids.unset (session.session_id);
            session.status = AgentSessionStatus.RUNNING;
            session.updated_at = new GLib.DateTime.now_utc ();
            save_session (repo.repo_key, session);
            session_updated (session);

            string rk = repo.repo_key;
            proc.raw_line_received.connect ((raw) => {
                append_raw_line (rk, session.session_id, raw);
            });
            proc.event_received.connect ((ev) => {
                if (ev.provider_session_id != null && ev.provider_session_id != "") {
                    session.provider_session_id = ev.provider_session_id;
                }
                if (ev.kind == AgentEventKind.RESULT) {
                    session.total_cost_usd += ev.cost_usd;
                    session.input_tokens += ev.input_tokens;
                    session.output_tokens += ev.output_tokens;
                    if (!ev.is_error) {
                        refresh_worktree_metrics_async.begin (repo, session);
                    }
                }
                append_and_emit_event (rk, session, ev, false);
            });
            proc.exited.connect ((status, stderr_tail) => {
                active_processes.unset (session.session_id);
                bool was_stopped = stop_requested_ids.has_key (session.session_id);
                stop_requested_ids.unset (session.session_id);
                if (was_stopped) {
                    session.status = AgentSessionStatus.STOPPED;
                } else if (status != 0) {
                    session.status = AgentSessionStatus.ERROR;
                    if (stderr_tail.strip () != "") {
                        append_and_emit_event (rk, session, new AgentEvent (
                            AgentEventKind.ERROR, stderr_tail.strip (), null, null, null, null, true
                        ), true);
                    }
                } else {
                    session.status = AgentSessionStatus.IDLE;
                }
                session.updated_at = new GLib.DateTime.now_utc ();
                save_session (rk, session);
                session_updated (session);
                refresh_worktree_metrics_async.begin (repo, session);
            });

            proc.start ();
        }

        private void append_and_emit_event (
            string repo_key,
            AgentSession session,
            AgentEvent ev,
            bool persist_line
        ) {
            var list = cached_events.get (session.session_id);
            if (list != null) {
                list.add (ev);
                while (list.size > MAX_CACHED_TAIL_EVENTS) {
                    list.remove_at (0);
                }
            } else if (!has_events_file (repo_key, session)) {
                list = new Gee.ArrayList<AgentEvent> ();
                list.add (ev);
                cached_events[session.session_id] = list;
                events_start_offset[session.session_id] = 0;
            } else {
                if (!loading_events_ids.contains (session.session_id)) {
                    load_events_async.begin (repo_key, session);
                }
                var pend = pending_live_events.get (session.session_id);
                if (pend == null) {
                    pend = new Gee.ArrayList<AgentEvent> ();
                    pending_live_events[session.session_id] = pend;
                }
                pend.add (ev);
                while (pend.size > MAX_CACHED_TAIL_EVENTS) {
                    pend.remove_at (0);
                }
            }
            if (persist_line) {
                append_raw_line (repo_key, session.session_id, ev.to_json_line ());
            }
            session_event (session, ev);
        }

        private void append_raw_line (string repo_key, string session_id, string line) {
            if (!persist_to_disk || transcript_truncated.has_key (session_id)) {
                return;
            }
            string sdir = session_dir_for (repo_key, session_id);
            if (GLib.DirUtils.create_with_parents (sdir, 0755) != 0) {
                return;
            }
            string efile = GLib.Path.build_filename (sdir, "events.jsonl");
            try {
                uint64 cur_size = 0;
                if (GLib.FileUtils.test (efile, GLib.FileTest.IS_REGULAR)) {
                    var info = GLib.File.new_for_path (efile).query_info (
                        GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE
                    );
                    cur_size = (uint64) info.get_size ();
                }
                if ((int64) cur_size >= MAX_TRANSCRIPT_BYTES) {
                    transcript_truncated[session_id] = true;
                    string marker = new AgentEvent (
                        AgentEventKind.PROGRESS, "Transcript truncated at 50 MiB limit"
                    ).to_json_line () + "\n";
                    append_bytes_to_file (efile, marker);
                    return;
                }
                append_bytes_to_file (efile, line + "\n");
            } catch (GLib.Error e) {
            }
        }

        private static void append_bytes_to_file (string path, string data) throws GLib.Error {
            var file = GLib.File.new_for_path (path);
            var stream = file.append_to (GLib.FileCreateFlags.NONE);
            size_t written;
            stream.write_all (data.data, out written);
            stream.close ();
        }

        private static string generate_short_id (GLib.ListStore store) {
            var taken = new Gee.HashSet<string> ();
            uint n = store.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var s = store.get_item (i) as AgentSession;
                if (s != null) {
                    taken.add (s.session_id);
                }
            }
            while (true) {
                var sb = new GLib.StringBuilder ();
                for (int i = 0; i < 6; i++) {
                    int idx = GLib.Random.int_range (0, BASE36_CHARS.length);
                    sb.append_c (BASE36_CHARS[idx]);
                }
                if (!taken.contains (sb.str)) {
                    return sb.str;
                }
            }
        }

        private static Gee.ArrayList<string> read_dirty_worktree_files (string wd) {
            var dirty = new Gee.ArrayList<string> ();
            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                launcher.set_cwd (wd);
                launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
                var p = launcher.spawnv ({ "git", "--no-optional-locks", "status", "--porcelain=v1", "-z" });
                GLib.Bytes? out_b = null;
                GLib.Bytes? err_b = null;
                p.communicate (null, null, out out_b, out err_b);
                if (p.get_successful () && out_b != null) {
                    string[] parts = PathUtil.split_nul (out_b);
                    foreach (string entry in parts) {
                        if (entry.length >= 4) {
                            dirty.add (entry.substring (3));
                        }
                    }
                }
            } catch (GLib.Error e) {
            }
            return dirty;
        }

        private static void remove_dir_recursive (string path) {
            if (!GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                return;
            }
            if (!GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                GLib.FileUtils.unlink (path);
                return;
            }
            try {
                var dir = GLib.Dir.open (path, 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    remove_dir_recursive (GLib.Path.build_filename (path, name));
                }
            } catch (GLib.Error e) {
            }
            GLib.DirUtils.remove (path);
        }

        private class WorktreeAddJob : Job {
            private RepositorySession repo;
            private GLib.File path;
            private string branch;
            private string start_point;

            public WorktreeAddJob (RepositorySession repo, GLib.File path, string branch, string start_point) {
                base ("Create agent worktree '%s'".printf (branch), JobKind.WRITE, repo.repo_key, false);
                this.repo = repo;
                this.path = path;
                this.branch = branch;
                this.start_point = start_point;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                string? p = path.get_path ();
                if (p != null) {
                    GLib.DirUtils.create_with_parents (GLib.Path.get_dirname (p), 0755);
                }
                yield repo.git_operations.worktree_add (repo.info, path, branch, start_point, true, ctx.cancellable);
            }
        }

        private class WorktreeProgressSink : GLib.Object, ProgressSink {
            private JobContext ctx;
            public WorktreeProgressSink (JobContext ctx) { this.ctx = ctx; }
            public void report (string phase, double fraction, string detail) {
                ctx.report_progress (fraction, detail != "" ? "%s (%s)".printf (phase, detail) : phase);
            }
            public void server_message (string line) {}
        }

        private class SubmoduleInitWorktreeJob : Job {
            private RepositorySession repo;
            private GLib.File worktree_dir;

            public SubmoduleInitWorktreeJob (RepositorySession repo, GLib.File worktree_dir) {
                base ("Initialising submodules in agent worktree", JobKind.NETWORK, repo.repo_key, true);
                this.repo = repo;
                this.worktree_dir = worktree_dir;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                var wt_info = yield repo.backend.open (worktree_dir, ctx.cancellable);
                string? issued_tok = null;
                NetworkEnv? env = repo.credentials != null
                    ? repo.credentials.prepare_network_env (true, repo.repo_key, ctx.cancellable, out issued_tok)
                    : new NetworkEnv () { interactive = true };
                try {
                    yield repo.git_operations.submodule_init_update (
                        wt_info,
                        null,
                        true,
                        true,
                        SubmoduleUpdateMode.RECORDED,
                        0,
                        new WorktreeProgressSink (ctx),
                        ctx.cancellable,
                        env
                    );
                } finally {
                    if (issued_tok != null && repo.credentials != null) {
                        repo.credentials.askpass.revoke_token (issued_tok);
                    }
                    repo.backend.close (wt_info);
                }
            }
        }

        private class RangeCommitCollector : GLib.Object, CommitSink {
            public Gee.ArrayList<Commit> list = new Gee.ArrayList<Commit> ();
            public void commits (Gee.List<Commit> batch) {
                list.add_all (batch);
            }
        }

        private static async Gee.ArrayList<Commit> collect_range_commits (
            RepositorySession repo,
            string range,
            int max_count,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var q = new LogQuery ();
            q.revisions.add (range);
            q.max_count = max_count;
            var sink = new RangeCommitCollector ();
            yield repo.backend.log (repo.info, q, sink, c);
            return sink.list;
        }

        private class WorktreeRemoveJob : Job {
            private RepositorySession repo;
            private GLib.File path;
            private bool force;

            public WorktreeRemoveJob (RepositorySession repo, GLib.File path, bool force) {
                base ("Remove agent worktree", JobKind.WRITE, repo.repo_key, false);
                this.repo = repo;
                this.path = path;
                this.force = force;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                yield repo.git_operations.worktree_remove (repo.info, path, force, ctx.cancellable);
            }
        }

        private class WorktreePruneJob : Job {
            private RepositorySession repo;
            private GLib.File? managed_prefix;

            public WorktreePruneJob (RepositorySession repo, GLib.File? managed_prefix) {
                base ("Prune stale agent worktrees", JobKind.WRITE, repo.repo_key, false);
                this.repo = repo;
                this.managed_prefix = managed_prefix;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                yield repo.git_operations.worktree_prune (repo.info, managed_prefix, ctx.cancellable);
            }
        }
    }
}
