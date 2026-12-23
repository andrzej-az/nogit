using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _adv_app = null;

    private static Gtk.Application make_adv_app () {
        if (_adv_app == null) {
            _adv_app = new Gtk.Application ("dev.nogit.NoGit.AdvancedWorkflowTest", ApplicationFlags.NON_UNIQUE);
            try {
                _adv_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _adv_app;
    }

    private delegate bool AdvCondFn ();

    private static void wait_adv (string what, AdvCondFn fn, int timeout_ms = 12000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            while (!fn () && ctx.pending () && GLib.get_monotonic_time () < deadline) {
                ctx.iteration (false);
            }
            if (!fn ()) {
                ctx.iteration (false);
                if (!fn ()) {
                    Thread.usleep (1000);
                }
            }
        }
        if (!fn ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private static void drain_adv (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private class AdvStallMeter : GLib.Object {
        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public void start () {
            max_gap_us = 0;
            stall_count = 0;
            last_tick = GLib.get_monotonic_time ();
            if (timer_id == 0) {
                timer_id = GLib.Timeout.add (5, () => {
                    int64 now = GLib.get_monotonic_time ();
                    int64 gap = now - last_tick - 5 * 1000;
                    if (gap > max_gap_us) {
                        max_gap_us = gap;
                    }
                    if (gap > PerfMonitor.STALL_THRESHOLD_US) {
                        stall_count++;
                    }
                    last_tick = now;
                    return GLib.Source.CONTINUE;
                });
            }
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }

        public override void dispose () {
            stop ();
            base.dispose ();
        }
    }

    private static void write_shim_script (string dir, string name, string log_file) throws GLib.Error {
        string path = GLib.Path.build_filename (dir, name);
        string body = "#!/usr/bin/env bash\necho \"%s $*\" >> \"%s\"\nexit 99\n".printf (name, log_file);
        GLib.FileUtils.set_contents (path, body);
        GLib.FileUtils.chmod (path, 0755);
    }

    // Privacy invariant: while AI providers are off, no UI/service workflow ever invokes claude or codex.
    private static void test_advanced_privacy_zero_provider_calls () {
        var rb = new RepoBuilder ();
        string? prev_path = Environment.get_variable ("PATH");
        string? prev_gcfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        try {
            string shim_dir = rb.new_dir ("privacy-shims");
            string log_file = Path.build_filename (shim_dir, "provider-calls.log");
            write_shim_script (shim_dir, "claude", log_file);
            write_shim_script (shim_dir, "codex", log_file);
            Environment.set_variable ("PATH", shim_dir + ":" + (prev_path ?? "/usr/bin:/bin"), true);
            Environment.set_variable ("GIT_CONFIG_GLOBAL", Path.build_filename (shim_dir, "gitconfig"), true);
            GLib.FileUtils.set_contents (Environment.get_variable ("GIT_CONFIG_GLOBAL"), "");

            string repo = rb.new_dir ("privacy-repo");
            rb.git (repo, { "init", "-b", "main" });
            rb.commit_file (repo, "a.txt", "line 1\n", "Initial");
            GLib.FileUtils.set_contents (Path.build_filename (repo, "a.txt"), "line 2\n");
            rb.git (repo, { "add", "a.txt" });

            string xdg = rb.new_dir ("privacy-xdg");
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            assert (!settings.is_provider_enabled ("claude"));
            assert (!settings.is_provider_enabled ("codex"));
            var services = new AppServices (new CliBackend (), settings, xdg, 0, false, false);
            var nav = Navigator.get_default ();
            nav.services = services;

            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_adv ("privacy session ready", () => session != null && !session.is_refreshing);

            // Open Standard + Log + Preferences + Commit Dialog + Investigate with providers OFF
            var log_win = nav.build_window_for ("log_window", make_adv_app (), new ViewContext (services, session, false));
            var std_win = nav.build_window_for ("standard_history", make_adv_app (), new ViewContext (services, session, false));
            var prefs_win = nav.build_window_for ("prefs_window", make_adv_app (), new ViewContext (services, session, false));
            var inv_win = nav.build_window_for ("investigate", make_adv_app (),
                (new ViewContext (services, session, false)).for_child (new FileTarget ("a.txt", null, null, false, false, 1, 1)));
            log_win.present ();
            std_win.present ();
            prefs_win.present ();
            inv_win.present ();
            var pv = View.for_window (prefs_win) as PrefsView;
            wait_adv ("prefs loaded with providers off", () => pv != null && pv.view_model != null && !pv.view_model.loading_external);

            // Attempt direct start_session_async with disabled provider -> blocked cleanly
            bool turn_failed = false;
            var sess_obj = services.agents.create_draft_session (session, AgentProviderId.CLAUDE_CODE);
            services.agents.start_session_async.begin (session, sess_obj, "Do work", false, null, (o, r) => {
                try { services.agents.start_session_async.end (r); } catch (GLib.Error e) { turn_failed = true; }
            });
            wait_adv ("disabled provider start blocked", () => turn_failed);

            // Attempt commit prompt generation with providers OFF -> disabled
            var cvm = new CommitDialogViewModel.for_session (session, settings);
            assert (!services.agents.is_provider_allowed (AgentProviderId.CLAUDE_CODE));
            assert (!services.agents.is_provider_allowed (AgentProviderId.CODEX));
            cvm.dispose_vm ();

            inv_win.close ();
            prefs_win.close ();
            std_win.close ();
            log_win.close ();
            drain_adv (30);
            services.shutdown ();

            assert (!GLib.FileUtils.test (log_file, GLib.FileTest.EXISTS));
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (prev_path != null) Environment.set_variable ("PATH", prev_path, true);
            else Environment.unset_variable ("PATH");
            if (prev_gcfg != null) Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_gcfg, true);
            else Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            rb.cleanup ();
        }
    }

    private class AdvancedWorkflowFixture : GLib.Object {
        public int completed_steps = 0;
        public string base_oid;
        public string global_cfg;
        public MainWindowView? log_view;
        public Gtk.Window? log_win;
        public Navigator nav;
        public string? prev_fake_script;
        public string? prev_gcfg;
        public string? prev_xdg_cfg;
        public RepoBuilder rb;
        public string repo;
        public AppServices services;
        public RepositorySession? session;
        public SettingsService settings;
        public MainWindowView? std_view;
        public Gtk.Window? std_win;
        public string tmp_root;

        public AdvancedWorkflowFixture () {
            rb = new RepoBuilder ();
            prev_gcfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
            prev_xdg_cfg = Environment.get_variable ("XDG_CONFIG_HOME");
            prev_fake_script = Environment.get_variable ("NOGIT_FAKE_SCRIPT");
        }

        public void cleanup () {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            if (prev_fake_script != null) Environment.set_variable ("NOGIT_FAKE_SCRIPT", prev_fake_script, true);
            else Environment.unset_variable ("NOGIT_FAKE_SCRIPT");
            if (prev_xdg_cfg != null) Environment.set_variable ("XDG_CONFIG_HOME", prev_xdg_cfg, true);
            else Environment.unset_variable ("XDG_CONFIG_HOME");
            if (prev_gcfg != null) Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_gcfg, true);
            else Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            rb.cleanup ();
        }
    }

    private static AdvancedWorkflowFixture? _aw_fx = null;

    private static bool aw_step_ready (int step) {
        if (step == 1) {
            if (_aw_fx == null) {
                _aw_fx = new AdvancedWorkflowFixture ();
            }
            return true;
        }
        if (_aw_fx == null || _aw_fx.completed_steps != step - 1) {
            Test.skip ("needs the earlier steps of this suite; run the whole executable");
            return false;
        }
        return true;
    }

    private static void test_aw_investigate_blame_and_rename_log () {
        if (!aw_step_ready (1)) return;
        var fx = _aw_fx;
        try {
                fx.tmp_root = fx.rb.new_dir ("adv-e2e");
                fx.global_cfg = Path.build_filename (fx.tmp_root, "gitconfig");
                GLib.FileUtils.set_contents (fx.global_cfg, "[user]\n\tname = Original User\n\temail = orig@example.com\n");
                Environment.set_variable ("GIT_CONFIG_GLOBAL", fx.global_cfg, true);
                string xdg_cfg = Path.build_filename (fx.tmp_root, "xdg-cfg");
                DirUtils.create_with_parents (xdg_cfg, 0755);
                Environment.set_variable ("XDG_CONFIG_HOME", xdg_cfg, true);

                // Build fixture repo with moved block + rename history + extra commits for reflog/agent tests
                fx.repo = fx.rb.new_dir ("adv-repo");
                fx.rb.git (fx.repo, { "init", "-b", "main" });
                string moved_block = string.joinv ("\n", {
                    "public int compute_advanced_hash (int seed, int salt) {",
                    "    int acc = (seed * 1315423911) ^ salt;",
                    "    for (int step = 0; step < 8; step++) {",
                    "        acc = (acc << 5) ^ (acc >> 3) + (step * 17);",
                    "    }",
                    "    return acc & 0x7fffffff;",
                    "}"
                }) + "\n";
                fx.rb.commit_file (fx.repo, "source_mod.vala", "// source module\n" + moved_block + "// end source\n", "Add compute_advanced_hash in source_mod");
                fx.rb.git (fx.repo, { "mv", "source_mod.vala", "helper_mod.vala" });
                fx.rb.git (fx.repo, { "commit", "-m", "Rename source_mod to helper_mod" });
                fx.rb.commit_file (fx.repo, "helper_mod.vala", "// helper module\n" + moved_block + "// updated\n", "Update helper_mod footer");
                fx.rb.commit_file (fx.repo, "README.md", "# Demo\n", "Add README");

                string xdg_data = Path.build_filename (fx.tmp_root, "xdg-data");
                DirUtils.create_with_parents (xdg_data, 0755);
                fx.settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
                fx.services = new AppServices (new CliBackend (), fx.settings, xdg_data, 0, true, false);
                fx.services.sessions.watch_debounce_ms = 60;
                fx.services.sessions.watch_max_delay_ms = 250;
                fx.nav = Navigator.get_default ();
                fx.nav.services = fx.services;

                fx.session = null;
                fx.services.open_repository.begin (File.new_for_path (fx.repo), null, (o, r) => {
                    try { fx.session = fx.services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
                });
                wait_adv ("e2e session opened", () => fx.session != null && !fx.session.is_refreshing);

                // Open Log and Standard windows together simultaneously!
                fx.log_win = fx.nav.build_window_for ("log_window", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                fx.std_win = fx.nav.build_window_for ("standard_history", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                fx.log_win.present ();
                fx.std_win.present ();
                WatchHelpers.settle (200);
                drain_adv (20);

                fx.log_view = View.for_window (fx.log_win) as MainWindowView;
                fx.std_view = View.for_window (fx.std_win) as MainWindowView;
                assert (fx.log_view != null && fx.std_view != null);
                assert (fx.std_view.reflog_vm != null);

                // --- E2E 1: Investigate (Blame -> Select -> Move >= 90% -> Go deeper -> Rename Log) ---
                var blame_win = ToolActions.open (fx.log_win, "blame", new FileTarget ("helper_mod.vala"));
                assert (blame_win != null);
                var bv = View.for_window (blame_win) as BlameView;
                assert (bv != null && bv.view_model != null);
                wait_adv ("blame loaded", () => !bv.view_model.loading && bv.view_model.lines.get_n_items () > 0);
                bv.view_model.selected_line = 3;

                var inv_win = ToolActions.open (blame_win, "investigate",
                    new FileTarget ("helper_mod.vala", null, null, false, false, 2, 7));
                assert (inv_win != null);
                var iv = View.for_window (inv_win) as InvestigateView;
                assert (iv != null && iv.view_model != null);
                wait_adv ("investigate hits found", () => !iv.view_model.loading && iv.view_model.hits.get_n_items () > 0);
                bool found_origin = false;
                for (uint i = 0; i < iv.view_model.hits.get_n_items (); i++) {
                    var h = (InvestigateHit) iv.view_model.hits.get_item (i);
                    if (h.path == "source_mod.vala" && h.similarity >= 0.90) {
                        iv.view_model.select_hit ((int) i);
                        found_origin = true;
                        break;
                    }
                }
                assert (found_origin);
                assert (iv.view_model.can_go_deeper);
                iv.view_model.go_deeper ();
                wait_adv ("go deeper navigated", () => !iv.view_model.loading && iv.view_model.frame_count () == 2);
                assert (iv.view_model.path == "source_mod.vala");
                iv.view_model.go_back ();
                wait_adv ("go back restored frame 1", () => iv.view_model.frame_count () == 1);
                iv.view_model.perspective = InvestigatePerspective.LOG;
                drain_adv (10);
                assert (iv.view_model.hits.get_n_items () > 0);
                inv_win.close ();
                blame_win.close ();
                drain_adv (15);

        } catch (GLib.Error e) {
            error ("test_advanced_e2e_workflows step 1 failed: %s", e.message);
        }
        fx_done_aw (fx, 1);
    }

    private static void test_aw_reflog_and_recyclable_commits () {
        if (!aw_step_ready (2)) return;
        var fx = _aw_fx;
            // --- E2E 2: Reflog & Recyclable Commits with Log + Standard open together ---
            assert (((Gtk.Widget) fx.log_win).activate_action_variant ("view.show_recyclable", null));
            drain_adv (10);
            fx.base_oid = fx.rb.git (fx.repo, { "rev-parse", "HEAD" }).strip ();
            fx.rb.commit_file (fx.repo, "dropped.txt", "drop 1\n", "Dropped commit 1");
            fx.rb.commit_file (fx.repo, "dropped.txt", "drop 2\n", "Dropped commit 2");
            string dropped_tip = fx.rb.git (fx.repo, { "rev-parse", "HEAD" }).strip ();
            wait_adv ("watcher saw dropped tip", () => fx.session.head != null && fx.session.head.oid != null && fx.session.head.oid.hex == dropped_tip);
            fx.rb.git (fx.repo, { "reset", "--hard", fx.base_oid });

            wait_adv ("watcher reflects reset in both windows", () => {
                if (fx.session.head == null || fx.session.head.oid == null || fx.session.head.oid.hex != fx.base_oid) return false;
                if (fx.log_view.graph_vm.loading || fx.log_view.graph_vm.row_count == 0) return false;
                int dropped_row = fx.log_view.graph_vm.row_of_oid (dropped_tip);
                if (dropped_row < 0 || !fx.log_view.graph_vm.is_recyclable_at (dropped_row)) return false;
                for (uint i = 0; i < fx.std_view.reflog_vm.rows.get_n_items (); i++) {
                    var rr = (ReflogRow) fx.std_view.reflog_vm.rows.get_item (i);
                    if ("reset" in rr.entry.message) return true;
                }
                return false;
            });
            var ab_vm = new AddBranchViewModel (fx.session, Oid (dropped_tip));
            ab_vm.branch_name = "restored-work";
            OpOutcome? restore_out = null;
            ab_vm.create.begin (false, false, (o, r) => { restore_out = ab_vm.create.end (r); });
            wait_adv ("restore branch submitted", () => restore_out != null && restore_out.ok);
            ab_vm.dispose_vm ();
            assert (fx.rb.git (fx.repo, { "rev-parse", "restored-work" }).strip () == dropped_tip);
            assert (fx.rb.git (fx.repo, { "rev-parse", "main" }).strip () == fx.base_oid);

        fx_done_aw (fx, 2);
    }

    private static void test_aw_fake_agent_session_lifecycle () {
        if (!aw_step_ready (3)) return;
        var fx = _aw_fx;
        try {
                // --- E2E 3: Fake Agent E2E (Consent -> Stream/Tools/Bash -> Steer -> Stop -> Resume/Commit -> Compare -> Merge Back -> Delete) ---
                fx.settings.set_provider_enabled ("claude", true);
                fx.services.agents.use_fake_provider = true;

                string script_path = Path.build_filename (fx.tmp_root, "slow_turn.jsonl");
                GLib.FileUtils.set_contents (script_path, string.joinv ("\n", {
                    new AgentEvent (AgentEventKind.SESSION_STARTED, "Fake E2E", null, null, null, null, false, "fake-e2e-1").to_json_line (),
                    new AgentEvent (AgentEventKind.TEXT_MESSAGE, "Working on task", null, null, null, null, false, "fake-e2e-1").to_json_line (),
                    new AgentEvent (AgentEventKind.TOOL_USE, null, "Read", "c1", "README.md", null, false, "fake-e2e-1").to_json_line (),
                    new AgentEvent (AgentEventKind.TOOL_RESULT, null, "Read", "c1", "README.md", "# Demo\n", false, "fake-e2e-1").to_json_line (),
                    new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "c2", "git status", null, false, "fake-e2e-1").to_json_line (),
                    new AgentEvent (AgentEventKind.TOOL_RESULT, null, "Bash", "c2", "git status", "clean\n", false, "fake-e2e-1").to_json_line (),
                    """{"fake":"delay","ms":2500}""",
                    new AgentEvent (AgentEventKind.RESULT, "Done", null, null, null, null, false, "fake-e2e-1").to_json_line ()
                }) + "\n");
                Environment.set_variable ("NOGIT_FAKE_SCRIPT", script_path, true);

                var agent_win = fx.nav.build_window_for ("agent_window", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                agent_win.present ();
                drain_adv (15);
                var av = View.for_window (agent_win) as AgentWindowView;
                var ab = View.builder_of (agent_win);
                var new_claude_btn = ab.get_object ("agent_new_claude_btn") as Gtk.Button;
                assert (new_claude_btn != null && new_claude_btn.get_sensitive ());
                new_claude_btn.clicked ();
                drain_adv (10);
                assert (av != null && av.active_tab_vm != null && av.active_tab_vm.selected_session != null);
                var svm = av.active_tab_vm.selected_session;

                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
                    opt_chk = false;
                    return true;
                });
                var prompt_tv = ab.get_object ("agent_prompt_view") as Gtk.TextView;
                var steer_btn = ab.get_object ("agent_steer_btn") as Gtk.Button;
                var stop_btn = ab.get_object ("agent_header_stop_btn") as Gtk.Button;
                var resume_btn = ab.get_object ("agent_resume_btn") as Gtk.Button;
                var compare_btn = ab.get_object ("agent_compare_btn") as Gtk.Button;
                var merge_btn = ab.get_object ("agent_merge_btn") as Gtk.Button;
                assert (prompt_tv != null && steer_btn != null && stop_btn != null && resume_btn != null && compare_btn != null && merge_btn != null);

                GLib.Test.message ("E2E: starting fake agent");
                prompt_tv.get_buffer ().set_text ("Create feature commit", -1);
                steer_btn.clicked ();
                wait_adv ("streamed tool & bash while running", () =>
                    svm.is_running && svm.session.worktree_path != null && svm.session.branch_name != null && svm.rows.get_n_items () >= 3);
                assert (svm.session.branch_name.has_prefix ("nogit/agent/"));

                // Steer mid-turn
                GLib.Test.message ("E2E: steering agent");
                prompt_tv.get_buffer ().set_text ("Also add note", -1);
                steer_btn.clicked ();
                wait_adv ("steer reflected", () => {
                    for (uint i = 0; i < svm.rows.get_n_items (); i++) {
                        var r = (AgentRow) svm.rows.get_item (i);
                        if ("Adjusted plan after steer" in r.body) return true;
                    }
                    return false;
                });

                // Stop mid-turn
                GLib.Test.message ("E2E: stopping agent");
                stop_btn.clicked ();
                wait_adv ("agent stopped", () => !svm.is_running && svm.session.status == AgentSessionStatus.STOPPED);

                // Switch away from slow delay script so Resume runs default commit turn
                GLib.Test.message ("E2E: resuming agent");
                Environment.unset_variable ("NOGIT_FAKE_SCRIPT");
                prompt_tv.get_buffer ().set_text ("Continue and finish", -1);
                resume_btn.clicked ();
                wait_adv ("agent resumed and committed", () =>
                    !svm.is_running
                    && svm.session.status == AgentSessionStatus.IDLE
                    && GLib.FileUtils.test (Path.build_filename (svm.session.worktree_path, "agent_note.txt"), GLib.FileTest.IS_REGULAR));

                string agent_branch = svm.session.branch_name;
                string agent_wt = svm.session.worktree_path;
                string agent_tip = fx.rb.git (agent_wt, { "rev-parse", "HEAD" }).strip ();
                assert (agent_tip != fx.base_oid);

                // Compare with base opens Log window focused on agent branch
                GLib.Test.message ("E2E: compare with base");
                Gtk.Window? cmp_log_win = null;
                View.set_open_window_hook (agent_win, (child) => { cmp_log_win = child; });
                compare_btn.clicked ();
                wait_adv ("compare log opened", () => cmp_log_win != null);
                View.set_open_window_hook (agent_win, null);
                cmp_log_win.close ();
                drain_adv (10);

                // Merge Back into main through Merge dialog
                GLib.Test.message ("E2E: merging back");
                Gtk.Window? mrc_win = null;
                View.set_open_window_hook (agent_win, (child) => { mrc_win = child; });
                merge_btn.clicked ();
                wait_adv ("merge dialog opened", () => mrc_win != null);
                View.set_open_window_hook (agent_win, null);
                var mrc_b = View.builder_of (mrc_win);
                var mrc_ok = mrc_b.get_object ("mrc_merge_btn") as Gtk.Button;
                assert (mrc_ok != null);
                mrc_ok.clicked ();
                wait_adv ("agent branch merged into main", () =>
                    GLib.FileUtils.test (Path.build_filename (fx.repo, "agent_note.txt"), GLib.FileTest.IS_REGULAR)
                    && !mrc_win.get_visible ());
                assert (fx.rb.git (fx.repo, { "rev-parse", "HEAD" }).strip () != fx.base_oid);
                mrc_win = null;

                // Delete Session ("Delete Everything…") cleans up worktree & merged branch
                GLib.Test.message ("E2E: deleting session");
                Confirm.set_choose_test_handler ((t, b, btns, def, can) => 2);
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => true);
                var sess_list = ab.get_object ("agent_sessions_list") as Gtk.ListBox;
                assert (sess_list != null);
                assert (((Gtk.Widget) sess_list).activate_action_variant ("session.delete", null));
                wait_adv ("session deleted cleanly", () =>
                    av.active_tab_vm.sessions.get_n_items () == 0
                    && !GLib.FileUtils.test (agent_wt, GLib.FileTest.EXISTS));
                Confirm.set_choose_test_handler (null);
                Confirm.set_test_handler (null);
                assert (fx.rb.git (fx.repo, { "branch", "--list", agent_branch }).strip () == "");

                // Delete Session, Keep Branch cleans up worktree so switching to kept branch succeeds
                var new_btn2 = ab.get_object ("agent_new_claude_btn") as Gtk.Button;
                assert (new_btn2 != null);
                new_btn2.clicked ();
                wait_adv ("second draft created", () => av.active_tab_vm.sessions.get_n_items () == 1);
                var keep_vm = av.active_tab_vm.selected_session;
                assert (keep_vm != null);
                prompt_tv.get_buffer ().set_text ("Make branch to keep", -1);
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => true);
                steer_btn.clicked ();
                wait_adv ("keep session idle", () => keep_vm.session.worktree_path != null && !keep_vm.is_running && keep_vm.rows.get_n_items () >= 3);
                Confirm.set_test_handler (null);
                string kept_branch = keep_vm.session.branch_name;
                string kept_wt = keep_vm.session.worktree_path;
                Confirm.set_choose_test_handler ((t, b, btns, def, can) => 1);
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => true);
                assert (((Gtk.Widget) sess_list).activate_action_variant ("session.delete", null));
                wait_adv ("keep-branch delete finished", () =>
                    av.active_tab_vm.sessions.get_n_items () == 0
                    && !GLib.FileUtils.test (kept_wt, GLib.FileTest.EXISTS));
                Confirm.set_choose_test_handler (null);
                Confirm.set_test_handler (null);
                assert (fx.rb.git (fx.repo, { "branch", "--list", kept_branch }).strip () != "");
                fx.rb.git (fx.repo, { "switch", kept_branch });
                fx.rb.git (fx.repo, { "switch", "main" });

                // Worktree preset ("Audit") with default sandbox = Full Access fires BOTH Full Access + first-session confirmations
                fx.settings.ai_default_sandbox = "full-access";
                var preset_titles = new Gee.ArrayList<string> ();
                string? first_sess_body = null;
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
                    preset_titles.add (t);
                    if (t == "Start First Agent Session?") {
                        first_sess_body = b;
                    }
                    return true;
                });
                assert (((Gtk.Widget) agent_win).activate_action_variant ("view.prompt_audit", null));
                wait_adv ("audit preset started with confirmations", () =>
                    preset_titles.contains ("Allow Full Access Sandbox?")
                    && preset_titles.contains ("Start First Agent Session?")
                    && av.active_tab_vm.sessions.get_n_items () == 1
                    && av.active_tab_vm.selected_session != null
                    && !av.active_tab_vm.selected_session.is_running);
                assert (first_sess_body != null && ("Command:" in first_sess_body) && ("Working directory:" in first_sess_body));
                Confirm.set_test_handler (null);
                fx.settings.ai_default_sandbox = "workspace-write";
                bool cleanup_audit = false;
                fx.services.agents.delete_session_async.begin (
                    fx.session, av.active_tab_vm.selected_session.session, true, true, true, null,
                    (o, r) => {
                        try { fx.services.agents.delete_session_async.end (r); } catch (GLib.Error e) {}
                        cleanup_audit = true;
                    }
                );
                wait_adv ("audit cleanup", () => cleanup_audit);

                agent_win.close ();
                drain_adv (15);

        } catch (GLib.Error e) {
            error ("test_advanced_e2e_workflows step 3 failed: %s", e.message);
        }
        fx_done_aw (fx, 3);
    }

    private static void test_aw_prompt_preset_commit_message_generation () {
        if (!aw_step_ready (4)) return;
        var fx = _aw_fx;
        try {
                // --- E2E 4: Prompt Preset Commit Message Generation (staged-only + large diff + UI generate) ---
                GLib.FileUtils.set_contents (Path.build_filename (fx.repo, "README.md"), "# Unstaged only\n");
                bool empty_staged_refused = false;
                PromptPresets.build_commit_message_preview.begin (fx.session, fx.settings, null, (o, r) => {
                    try {
                        PromptPresets.build_commit_message_preview.end (r);
                        empty_staged_refused = false;
                    } catch (GLib.Error e) {
                        assert ("Stage changes first" in e.message);
                        empty_staged_refused = true;
                    }
                });
                wait_adv ("unstaged-only commit preset refused", () => empty_staged_refused);

                var big_sb = new GLib.StringBuilder ();
                for (int i = 0; i < 3200; i++) {
                    big_sb.append_printf ("line-%04d 0123456789abcdef0123456789abcdef\n", i);
                }
                GLib.FileUtils.set_contents (Path.build_filename (fx.repo, "big_staged.txt"), big_sb.str);
                fx.rb.git (fx.repo, { "add", "big_staged.txt", "README.md" });
                PromptPresetPreview? big_prev = null;
                PromptPresets.build_commit_message_preview.begin (fx.session, fx.settings, null, (o, r) => {
                    try { big_prev = PromptPresets.build_commit_message_preview.end (r); }
                    catch (GLib.Error e) { error (e.message); }
                });
                wait_adv ("large staged preview built", () => big_prev != null);
                assert (big_prev.bytes_size > 132000);
                assert (big_prev.consent_body ().contains ("big_staged.txt"));

                var commit_win = fx.nav.build_window_for ("commit_dialog", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                commit_win.present ();
                var cb = View.builder_of (commit_win);
                var gen_btn = cb.get_object ("commit_generate_btn") as Gtk.Button;
                var msg_tv = cb.get_object ("commit_message_view") as Gtk.TextView;
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => { opt_chk = true; return true; });
                gen_btn.clicked ();
                wait_adv ("commit preset filled message", () => {
                    Gtk.TextIter s_i; Gtk.TextIter e_i;
                    msg_tv.get_buffer ().get_bounds (out s_i, out e_i);
                    return msg_tv.get_buffer ().get_text (s_i, e_i, false).contains ("feat:");
                });
                Confirm.set_test_handler (null);
                commit_win.close ();
                drain_adv (10);

        } catch (GLib.Error e) {
            error ("test_advanced_e2e_workflows step 4 failed: %s", e.message);
        }
        fx_done_aw (fx, 4);
    }

    private static void test_aw_preferences_cancel_and_ok () {
        if (!aw_step_ready (5)) return;
        var fx = _aw_fx;
        try {
                // --- E2E 5: Preferences (Cancel vs OK) ---
                var prefs_cancel = fx.nav.build_window_for ("prefs_window", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                var pc_view = View.for_window (prefs_cancel) as PrefsView;
                prefs_cancel.present ();
                wait_adv ("prefs cancel loaded", () => !pc_view.view_model.loading_external);
                pc_view.view_model.theme_index = 1; // light
                pc_view.view_model.diff_context_lines = 7;
                pc_view.view_model.pull_strategy_index = 1;
                pc_view.view_model.global_user_email = "cancel@example.com";
                var cancel_btn = View.builder_of (prefs_cancel).get_object ("prefs_cancel_btn") as Gtk.Button;
                assert (cancel_btn != null);
                cancel_btn.clicked ();
                wait_adv ("prefs cancel closed", () => !prefs_cancel.get_visible ());
                assert (fx.settings.diff_context_lines == 3);
                string cfg_after_cancel = "";
                GLib.FileUtils.get_contents (fx.global_cfg, out cfg_after_cancel);
                assert ("orig@example.com" in cfg_after_cancel);

                var prefs_ok = fx.nav.build_window_for ("prefs_window", make_adv_app (), new ViewContext (fx.services, fx.session, false));
                var po_view = View.for_window (prefs_ok) as PrefsView;
                prefs_ok.present ();
                wait_adv ("prefs ok loaded", () => !po_view.view_model.loading_external);
                po_view.view_model.theme_index = 1;
                po_view.view_model.diff_context_lines = 6;
                po_view.view_model.pull_strategy_index = 1;
                po_view.view_model.global_user_email = "applied@example.com";
                var ok_btn = View.builder_of (prefs_ok).get_object ("prefs_ok_btn") as Gtk.Button;
                assert (ok_btn != null);
                ok_btn.clicked ();
                wait_adv ("prefs ok applied", () => !prefs_ok.get_visible () && fx.settings.diff_context_lines == 6);
                assert (fx.settings.pull_strategy == PullStrategy.REBASE);
                string cfg_after_ok = "";
                GLib.FileUtils.get_contents (fx.global_cfg, out cfg_after_ok);
                assert ("applied@example.com" in cfg_after_ok);

        } catch (GLib.Error e) {
            error ("test_advanced_e2e_workflows step 5 failed: %s", e.message);
        }
        fx_done_aw (fx, 5);
    }

    private static void test_aw_welcome_wizard_confirmation () {
        if (!aw_step_ready (6)) return;
        var fx = _aw_fx;
        try {
                // --- E2E 6: Welcome Wizard Step 3 explicit confirmation + failure keeps window open ---
                GLib.FileUtils.set_contents (fx.global_cfg, "");
                var wiz = fx.nav.build_window_for ("welcome_wizard", make_adv_app (), new ViewContext (fx.services, null, false));
                View.set_open_window_hook (wiz, (c) => { if (c != null) c.close (); });
                var wv = View.for_window (wiz) as WelcomeWizardView;
                wiz.present ();
                wait_adv ("wiz probed", () => wv.view_model.git_valid && wv.view_model.needs_identity_step);
                wv.show_step (3);
                wv.view_model.global_user_name = "Wiz E2E";
                wv.view_model.global_user_email = "wize2e@example.com";
                wv.view_model.save_global_identity = true;

                // Point GIT_CONFIG_GLOBAL to a directory so git config --global fails; wizard must stay open
                string dir_as_cfg = fx.rb.new_dir ("cfg-dir-fail");
                Environment.set_variable ("GIT_CONFIG_GLOBAL", dir_as_cfg, true);
                bool saw_wiz_err = false;
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
                    if (t == "Unable to Save Git Identity") saw_wiz_err = true;
                    return true;
                });
                var fin_btn = View.builder_of (wiz).get_object ("welcome_finish_btn") as Gtk.Button;
                assert (fin_btn != null);
                fin_btn.clicked ();
                wait_adv ("wiz error informed without closing", () => saw_wiz_err);
                assert (wiz.get_visible ());

                // Restore writable GIT_CONFIG_GLOBAL and finish cleanly
                Environment.set_variable ("GIT_CONFIG_GLOBAL", fx.global_cfg, true);
                int wiz_confirm = 0;
                Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => { wiz_confirm++; return true; });
                fin_btn.clicked ();
                wait_adv ("wiz wrote identity", () => wiz_confirm == 1 && !wiz.get_visible ());
                Confirm.set_test_handler (null);
                string cfg_wiz = "";
                GLib.FileUtils.get_contents (fx.global_cfg, out cfg_wiz);
                assert ("wize2e@example.com" in cfg_wiz);

                fx.std_win.close ();
                fx.log_win.close ();
                drain_adv (25);
                fx.services.shutdown ();
        } catch (GLib.Error e) {
            error ("test_advanced_e2e_workflows step 6 failed: %s", e.message);
        }
        fx_done_aw (fx, 6);
    }

    private static void fx_done_aw (AdvancedWorkflowFixture fx, int step) {
        fx.completed_steps = step;
        if (step == 6) {
            fx.cleanup ();
            _aw_fx = null;
        }
    }

    private static void test_large_investigate_blame_and_recyclable () {
        var rb = new RepoBuilder ();
        var perf = new PerfMonitor ();
        var meter = new AdvStallMeter ();
        try {
            string xdg = rb.new_dir ("perf-xdg");
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (new CliBackend (), settings, xdg, 0, true, false);
            var nav = Navigator.get_default ();
            nav.services = services;

            // Perf 1: 20,000-line file Investigate blame perspective < 500 ms + immediate cancel
            string inv_repo = rb.new_dir ("perf-investigate");
            rb.git (inv_repo, { "init", "-b", "main" });
            var sb20k = new GLib.StringBuilder ();
            for (int i = 1; i <= 20000; i++) {
                sb20k.append_printf ("// line %05d shared implementation token=%d\n", i, i % 97);
            }
            rb.commit_file (inv_repo, "huge20k.vala", sb20k.str, "Initial 20k lines");
            RepositorySession? inv_sess = null;
            services.open_repository.begin (File.new_for_path (inv_repo), null, (o, r) => {
                try { inv_sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_adv ("20k repo ready", () => inv_sess != null && !inv_sess.is_refreshing);

            int64 t_inv0 = GLib.get_monotonic_time ();
            var ivm = new InvestigateViewModel (inv_sess, settings,
                new FileTarget ("huge20k.vala", null, null, false, false, 100, 149));
            wait_adv ("20k blame loaded", () => ivm.current_blame != null && ivm.current_blame.lines.length == 20000);
            int64 blame_ms = (GLib.get_monotonic_time () - t_inv0) / 1000;
            ivm.cancel_active ();
            ivm.dispose_vm ();
            GLib.Test.message ("20k-line Investigate blame: %s ms", blame_ms.to_string ());
            // 10x sanity guard; tight 500 ms budget runs in tests/test_perf_budgets.vala (/perf/advanced_targets_and_agent_stream).
            assert (blame_ms < 5000);

            // Perf 2: Recyclable Commits load for 5,000 reflog entries < 300 ms
            string r5k_repo = rb.new_dir ("perf-reflog-5k");
            rb.git (r5k_repo, { "init", "-b", "main" });
            rb.commit_file (r5k_repo, "r.txt", "0\n", "Zero");
            string c0 = rb.git (r5k_repo, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (r5k_repo, "r.txt", "1\n", "Orphan 1");
            string c1 = rb.git (r5k_repo, { "rev-parse", "HEAD" }).strip ();
            rb.git (r5k_repo, { "reset", "--hard", c0 });
            var rsb = new GLib.StringBuilder ();
            for (int i = 0; i < 4998; i++) {
                rsb.append_printf ("%s %s Perf <p@e> 170000%04d +0000\tcheckout: step %d\n", c0, c1, i, i);
            }
            rsb.append_printf ("%s %s Perf <p@e> 1700005000 +0000\treset: moving to HEAD~1\n", c1, c0);
            GLib.FileUtils.set_contents (Path.build_filename (r5k_repo, ".git", "logs", "HEAD"), rsb.str);

            RepositorySession? r5k_sess = null;
            services.open_repository.begin (File.new_for_path (r5k_repo), null, (o, r) => {
                try { r5k_sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_adv ("5k reflog repo ready", () => r5k_sess != null && !r5k_sess.is_refreshing);

            int64 t_rec0 = GLib.get_monotonic_time ();
            Gee.Set<string>? rec5k = null;
            r5k_sess.backend.recyclable_commits.begin (r5k_sess.info, null, (o, r) => {
                try { rec5k = r5k_sess.backend.recyclable_commits.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_adv ("5k recyclable commits loaded", () => rec5k != null && rec5k.size >= 1);
            int64 rec_ms = (GLib.get_monotonic_time () - t_rec0) / 1000;
            GLib.Test.message ("5k-entry Recyclable Commits: %s ms", rec_ms.to_string ());
            // 10x sanity guard; tight 300 ms budget runs in tests/test_perf_budgets.vala (/perf/advanced_targets_and_agent_stream).
            assert (rec_ms < 3000);

            // Perf 3: 1,000 agent events/s through open Agent window without >50ms main-loop stall
            settings.set_provider_enabled ("claude", true);
            services.agents.use_fake_provider = true;
            var agent_win = nav.build_window_for ("agent_window", make_adv_app (), new ViewContext (services, inv_sess, false));
            agent_win.present ();
            drain_adv (10);
            var av = View.for_window (agent_win) as AgentWindowView;
            var new_c_btn = View.builder_of (agent_win).get_object ("agent_new_claude_btn") as Gtk.Button;
            assert (new_c_btn != null && new_c_btn.get_sensitive ());
            new_c_btn.clicked ();
            drain_adv (10);
            assert (av != null && av.active_tab_vm != null && av.active_tab_vm.selected_session != null);
            var sess_obj = av.active_tab_vm.selected_session.session;

            perf.start ();
            meter.start ();
            for (int i = 0; i < 1000; i++) {
                services.agents.session_event (sess_obj, new AgentEvent (
                    AgentEventKind.TEXT_MESSAGE, "Chunk %d".printf (i), null, null, null, null, false, "perf-sid"
                ));
                if (i % 50 == 0) {
                    while (GLib.MainContext.default ().pending ()) {
                        GLib.MainContext.default ().iteration (false);
                    }
                }
            }
            while (GLib.MainContext.default ().pending ()) {
                GLib.MainContext.default ().iteration (false);
            }
            perf.stop ();
            meter.stop ();
            GLib.Test.message ("1000 agent events max_gap=%s us stalls=%u",
                meter.max_gap_us.to_string (), meter.stall_count);
            // 10x sanity guard; tight 50 ms budget runs in tests/test_perf_budgets.vala (/perf/advanced_targets_and_agent_stream).
            assert (meter.max_gap_us < PerfMonitor.STALL_THRESHOLD_US * 10);

            agent_win.close ();
            drain_adv (20);
            services.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            meter.stop ();
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);
        Test.add_func ("/integration/advanced_privacy_zero_provider_calls",
            test_advanced_privacy_zero_provider_calls);
        Test.add_func ("/integration/advanced_workflow/investigate_blame_and_rename_log", test_aw_investigate_blame_and_rename_log);
        Test.add_func ("/integration/advanced_workflow/reflog_and_recyclable_commits", test_aw_reflog_and_recyclable_commits);
        Test.add_func ("/integration/advanced_workflow/fake_agent_session_lifecycle", test_aw_fake_agent_session_lifecycle);
        Test.add_func ("/integration/advanced_workflow/prompt_preset_commit_message_generation", test_aw_prompt_preset_commit_message_generation);
        Test.add_func ("/integration/advanced_workflow/preferences_cancel_and_ok", test_aw_preferences_cancel_and_ok);
        Test.add_func ("/integration/advanced_workflow/welcome_wizard_confirmation", test_aw_welcome_wizard_confirmation);
        Test.add_func ("/integration/large_investigate_blame_and_recyclable",
            test_large_investigate_blame_and_recyclable);
        int rc = Test.run ();
        if (_aw_fx != null) {
            _aw_fx.cleanup ();
            _aw_fx = null;
        }
        return rc;
    }
}
