using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _rw_app = null;

    private static Gtk.Application make_rw_app () {
        if (_rw_app == null) {
            _rw_app = new Gtk.Application ("dev.nogit.NoGit.RemoteWorkflowTest", ApplicationFlags.NON_UNIQUE);
            try {
                _rw_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _rw_app;
    }

    private delegate bool RemoteCondFn ();

    private static void wait_rw (string what, RemoteCondFn fn, int timeout_ms = 12000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (2000);
            }
        }
        if (!fn ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private static void drain_rw (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static string make_rw_tmp () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-rw-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void remove_dir_rw (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var dir = Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    remove_dir_rw (Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            DirUtils.remove (path);
        } else if (FileUtils.test (path, FileTest.EXISTS)) {
            FileUtils.chmod (path, 0644);
            FileUtils.unlink (path);
        }
    }

    private static BranchRow? find_branch_in (GLib.ListModel model, string name) {
        for (uint i = 0; i < model.get_n_items (); i++) {
            var row = model.get_item (i) as BranchRow;
            if (row != null && row.name == name) {
                return row;
            }
        }
        return null;
    }

    private static void init_bare_with_seed (RepoBuilder rb, string bare_path, string work_name) {
        rb.git (rb.root_tmp, { "init", "--bare", "--initial-branch=main", bare_path });
        string seed = rb.new_dir (work_name);
        rb.git (rb.root_tmp, { "init", "--initial-branch=main", seed });
        rb.git (seed, { "config", "user.name", "Seed User" });
        rb.git (seed, { "config", "user.email", "seed@example.com" });
        rb.commit_file (seed, "readme.txt", "base\n", "Seed commit");
        rb.commit_file (seed, "other.txt", "other-base\n", "Seed other");
        rb.git (seed, { "remote", "add", "origin", "file://" + bare_path });
        rb.git (seed, { "push", "-u", "origin", "main" });
    }

    private static void import_linear_commits (
        string repo,
        string branch,
        int start_num,
        int total_count,
        string? parent_ref = null
    ) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        var stream = new GLib.StringBuilder ();
        string last_mark = "";
        int64 base_epoch = 1700000000;
        for (int i = 0; i < total_count; i++) {
            int n = start_num + i;
            int mark = i + 1;
            stream.append_printf ("commit refs/heads/%s\n", branch);
            stream.append_printf ("mark :%d\n", mark);
            stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) (base_epoch + n));
            string msg = "Commit %05d\n".printf (n);
            stream.append_printf ("data %d\n%s\n", msg.length, msg);
            if (i == 0 && parent_ref != null) {
                stream.append_printf ("from %s\n", parent_ref);
            } else if (i > 0) {
                stream.append_printf ("from %s\n", last_mark);
            }
            if (i % 1000 == 0 || i == total_count - 1) {
                string payload = "rev-%05d\n".printf (n);
                stream.append_printf ("M 100644 inline counter.txt\n");
                stream.append_printf ("data %d\n%s\n", payload.length, payload);
            }
            last_mark = ":%d".printf (mark);
        }
        stream.append ("done\n");
        try {
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string out_s, err_s;
            proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("fast-import failed: %s", err_s);
            }
        } catch (GLib.Error e) {
            error ("fast-import spawn failed: %s", e.message);
        }
    }

    private class RwStallMeter : GLib.Object {
        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public void start () {
            reset ();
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

        public void reset () {
            max_gap_us = 0;
            stall_count = 0;
            last_tick = GLib.get_monotonic_time ();
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }
    }

    /* Stage 6.8: E2E remote workflow driven through CloneViewModel + Working Tree & Log windows. */
    private class RemoteWorkflowFixture : GLib.Object {
        public int completed_steps = 0;
        public string bare1;
        public string bare2;
        public string cfg_dir;
        public string clone1_dir;
        public MainWindowView? log_view;
        public Gtk.Window? log_win;
        public BranchRow? main_row;
        public Navigator nav;
        public AppServices? orig_services;
        public RepoBuilder rb;
        public OpOutcome? rejected_out;
        public AppServices services;
        public RepositorySession? session;
        public SettingsService settings;
        public Gee.ArrayList<string> stage_paths;
        public MainWindowView? wt_view;
        public Gtk.Window? wt_win;

        public RemoteWorkflowFixture () {
            rb = new RepoBuilder ();
            bare1 = rb.new_dir ("bare1.git");
            bare2 = rb.new_dir ("bare2.git");
            init_bare_with_seed (rb, bare1, "seed1");
            init_bare_with_seed (rb, bare2, "seed2");

            cfg_dir = make_rw_tmp ();
            settings = new SettingsService (
                GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var cli = new CliBackend ();
            // Watcher intentionally OFF for job-driven deterministic assertions.
            services = new AppServices (cli, settings, cfg_dir, 0, false, false);
            nav = Navigator.get_default ();
            orig_services = nav.services;
            nav.services = services;

            wt_win = null;
            log_win = null;
            session = null;

        }

        public void cleanup () {
            OperationFeedback.set_test_hook (null);
            Confirm.set_test_handler (null);
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_rw (cfg_dir);
        }
    }

    private static RemoteWorkflowFixture? _rw_fx = null;

    private static bool rw_step_ready (int step) {
        if (step == 1) {
            if (_rw_fx == null) {
                _rw_fx = new RemoteWorkflowFixture ();
            }
            return true;
        }
        if (_rw_fx == null || _rw_fx.completed_steps != step - 1) {
            Test.skip ("needs the earlier steps of this suite; run the whole executable");
            return false;
        }
        return true;
    }

    private static void test_rw_clone_and_open () {
        if (!rw_step_ready (1)) return;
        var fx = _rw_fx;
        try {
                // 1. Clone bare1 through CloneViewModel
                fx.clone1_dir = Path.build_filename (fx.rb.root_tmp, "clone1");
                var clone_vm = new CloneViewModel (fx.services, fx.rb.root_tmp);
                clone_vm.url = "file://" + fx.bare1;
                clone_vm.set_target_dir_from_browse (fx.clone1_dir);
                clone_vm.configure_credential_helper = false;
                assert (clone_vm.can_clone);

                RepoInfo? cloned_info = null;
                clone_vm.clone_succeeded.connect ((info) => { cloned_info = info; });
                clone_vm.start_clone.begin ();
                wait_rw ("clone1 finished", () => cloned_info != null && !clone_vm.cloning);
                assert (fx.services.registry.find_by_path (fx.clone1_dir) != null);
                clone_vm.dispose_vm ();

                // Open clone1 and both main windows sharing the session
                fx.services.open_repository.begin (File.new_for_path (fx.clone1_dir), null, (o, r) => {
                    try { fx.session = fx.services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
                });
                wait_rw ("clone1 session ready",
                    () => fx.session != null && fx.session.head != null && fx.session.refs != null && !fx.session.is_refreshing);

                var ctx = new ViewContext (fx.services, fx.session, false);
                fx.wt_win = fx.nav.build_window_for ("working_tree_window", make_rw_app (), ctx);
                fx.log_win = fx.nav.build_window_for ("log_window", make_rw_app (), ctx);
                fx.wt_win.present ();
                fx.log_win.present ();

                fx.wt_view = View.for_window (fx.wt_win) as MainWindowView;
                fx.log_view = View.for_window (fx.log_win) as MainWindowView;
                assert (fx.wt_view != null && fx.log_view != null);

                wait_rw ("both windows ready after clone",
                    () => !fx.session.is_refreshing
                       && !fx.log_view.graph_vm.loading
                       && fx.log_view.graph_vm.row_count == 2
                       && fx.wt_view.branches_vm.has_local_branch ("main")
                       && find_branch_in (fx.wt_view.branches_vm.remote_branches, "origin/main") != null
                       && find_branch_in (fx.log_view.branches_vm.remote_branches, "origin/main") != null);

                fx.main_row = find_branch_in (fx.wt_view.branches_vm.local_branches, "main");
                assert (fx.main_row != null && fx.main_row.ahead_behind == "");

                // Configure second remote pointing to bare2 briefly so multi-remote plumbing is live, then keep origin primary
                fx.rb.git (fx.clone1_dir, { "config", "user.name", "Clone One" });
                fx.rb.git (fx.clone1_dir, { "config", "user.email", "one@example.com" });

        } catch (GLib.Error e) {
            error ("test_remote_workflow step 1 failed: %s", e.message);
        }
        fx_done_rw (fx, 1);
    }

    private static void test_rw_commit_and_push () {
        if (!rw_step_ready (2)) return;
        var fx = _rw_fx;
            // 2. Edit -> Commit -> Push
            fx.rb.write_text (fx.clone1_dir, "readme.txt", "base\nlocal-step-2\n");
            bool refreshed = false;
            fx.session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
                fx.session.refresh_now.end (r);
                refreshed = true;
            });
            wait_rw ("edit reflected in status",
                () => refreshed && fx.wt_view.working_tree_vm.changed_count == 1);

            fx.stage_paths = new Gee.ArrayList<string> ();
            fx.stage_paths.add ("readme.txt");
            OpOutcome? stage_out = null;
            fx.session.operations.stage.begin (fx.stage_paths, (o, r) => { stage_out = fx.session.operations.stage.end (r); });
            wait_rw ("staged readme.txt", () => stage_out != null && stage_out.ok && !fx.session.operations.busy);

            var c_req = new CommitRequest () { message = "Clone1 step 2 commit" };
            OpOutcome? commit_out = null;
            fx.session.operations.commit.begin (c_req, (o, r) => { commit_out = fx.session.operations.commit.end (r); });
            wait_rw ("committed step 2",
                () => commit_out != null && commit_out.ok && !fx.session.operations.busy
                   && !fx.log_view.graph_vm.loading && fx.log_view.graph_vm.row_count == 3);

            fx.main_row = find_branch_in (fx.wt_view.branches_vm.local_branches, "main");
            assert (fx.main_row != null && fx.main_row.ahead_behind == "+1");

            // The toolbar Push button asks first; Cancel leaves the commit unpushed.
            fx.settings.reset_suppressed_confirmations ();
            int prompts = 0;
            string prompt_body = "";
            bool answer = false;
            Confirm.set_test_handler ((t, b, d, opt_l, ref opt_c) => {
                prompts++;
                prompt_body = b;
                assert (opt_l == "Don't show again" && d == "Push");
                opt_c = true;
                return answer;
            });
            fx.log_win.activate_action ("repo.push_confirm", null);
            wait_rw ("push prompt shown", () => prompts == 1);
            drain_rw ();
            assert ("push branch 'main'" in prompt_body && "to 'origin'" in prompt_body);
            assert (!fx.session.operations.network_busy);
            assert (!fx.settings.is_confirmation_suppressed (RemoteActions.PUSH_CONFIRMATION_ID));
            assert (find_branch_in (fx.log_view.branches_vm.local_branches, "main").ahead_behind == "+1");

            // Push with "Don't show again" ticked: pushes and stops asking.
            answer = true;
            fx.log_win.activate_action ("repo.push_confirm", null);
            wait_rw ("step 2 push finished",
                () => !fx.session.operations.network_busy
                   && !fx.session.operations.busy
                   && find_branch_in (fx.log_view.branches_vm.local_branches, "main").ahead_behind == "");
            assert ("Pushed" in fx.wt_view.status_vm.activity_text);
            assert ("Pushed" in fx.log_view.status_vm.activity_text);
            assert (fx.log_view.graph_vm.commit_at (fx.log_view.graph_vm.head_row ()).subject == "Clone1 step 2 commit");
            Confirm.set_test_handler (null);
            assert (prompts == 2);
            assert (fx.settings.is_confirmation_suppressed (RemoteActions.PUSH_CONFIRMATION_ID));
            fx.settings.reset_suppressed_confirmations ();

        fx_done_rw (fx, 2);
    }

    private static void test_rw_diverged_push_rejected () {
        if (!rw_step_ready (3)) return;
        var fx = _rw_fx;
            // 3. Second CLI clone pushes another commit on main -> local diverging commit -> push rejected NON_FF
            string cli2_dir = fx.rb.new_dir ("cli2");
            fx.rb.git (fx.rb.root_tmp, { "clone", "file://" + fx.bare1, cli2_dir });
            fx.rb.git (cli2_dir, { "config", "user.name", "Peer Two" });
            fx.rb.git (cli2_dir, { "config", "user.email", "two@example.com" });
            fx.rb.commit_file (cli2_dir, "other.txt", "peer-edit\n", "Peer commit on other.txt");
            fx.rb.git (cli2_dir, { "push", "origin", "main" });

            // Local diverging commit on readme.txt
            fx.rb.write_text (fx.clone1_dir, "readme.txt", "base\nlocal-step-2\nlocal-step-3\n");
            OpOutcome? stage2 = null;
            fx.session.operations.stage.begin (fx.stage_paths, (o, r) => { stage2 = fx.session.operations.stage.end (r); });
            wait_rw ("staged step 3", () => stage2 != null && stage2.ok && !fx.session.operations.busy);
            OpOutcome? commit2 = null;
            fx.session.operations.commit.begin (new CommitRequest () { message = "Local diverging commit" }, (o, r) => {
                commit2 = fx.session.operations.commit.end (r);
            });
            wait_rw ("committed step 3",
                () => commit2 != null && commit2.ok && !fx.session.operations.busy && fx.log_view.graph_vm.row_count == 4);

            // Capture REJECTED_NON_FF via OperationFeedback hook (simulating clicking "Pull and Push")
            fx.rejected_out = null;
            OperationFeedback.set_test_hook ((out_ev, title, summary, details) => {
                fx.rejected_out = out_ev;
            });
            fx.log_win.activate_action ("repo.push", null);
            wait_rw ("diverged push rejected",
                () => fx.rejected_out != null && !fx.session.operations.network_busy);
            OperationFeedback.set_test_hook (null);
            assert (fx.rejected_out.error is GitError.REJECTED_NON_FF);
            var expl = RemoteCommands.explain_failure (fx.rejected_out, fx.session);
            assert (expl != null && expl.actions.size == 2
                && expl.actions.get (0).kind == RemoteErrorActionKind.PULL_AND_PUSH);

        fx_done_rw (fx, 3);
    }

    private static void test_rw_pull_and_push_merges () {
        if (!rw_step_ready (4)) return;
        var fx = _rw_fx;
            // 4. Execute "Pull and Push" -> merge commit created -> push succeeds
            fx.settings.pull_strategy = PullStrategy.MERGE;
            bool sync_done = false;
            RemoteActions.execute_error_action.begin (
                fx.log_win, fx.session, fx.settings, RemoteErrorActionKind.PULL_AND_PUSH, fx.rejected_out,
                (o, r) => { RemoteActions.execute_error_action.end (r); sync_done = true; }
            );
            wait_rw ("Pull and Push merged & pushed",
                () => sync_done
                   && !fx.session.operations.network_busy
                   && !fx.session.operations.busy
                   && !fx.log_view.graph_vm.loading
                   && fx.log_view.graph_vm.row_count == 6);

            fx.main_row = find_branch_in (fx.wt_view.branches_vm.local_branches, "main");
            assert (fx.main_row != null && fx.main_row.ahead_behind == "");
            assert (find_branch_in (fx.log_view.branches_vm.local_branches, "main").ahead_behind == "");
            assert ("Pushed" in fx.wt_view.status_vm.activity_text);
            string ls_after = fx.rb.git (fx.bare1, { "rev-parse", "refs/heads/main" }).strip ();
            assert (ls_after == fx.session.head.oid.hex);

        fx_done_rw (fx, 4);
    }

    private static void test_rw_feature_branch_push_and_delete () {
        if (!rw_step_ready (5)) return;
        var fx = _rw_fx;
            // 5. Push a temporary feature branch to remote, then delete it from remote
            OpOutcome? br_out = null;
            fx.session.operations.create_branch.begin ("feature/temp-net", fx.session.head.oid.hex, true, false, false, (o, r) => {
                br_out = fx.session.operations.create_branch.end (r);
            });
            wait_rw ("created feature/temp-net",
                () => br_out != null && br_out.ok && fx.session.head.branch == "feature/temp-net");

            var push_feat = RemoteCommands.plan_push (fx.session, "origin", "feature/temp-net");
            push_feat.set_upstream = true;
            bool pushed_feat = false;
            RemoteCommands.execute_push.begin (fx.session, push_feat, PushTagMode.NONE, null, null, (o, r) => {
                var po = RemoteCommands.execute_push.end (r);
                assert (po != null && po.ok);
                pushed_feat = true;
            });
            wait_rw ("feature branch pushed to origin",
                () => pushed_feat
                   && find_branch_in (fx.wt_view.branches_vm.remote_branches, "origin/feature/temp-net") != null
                   && find_branch_in (fx.log_view.branches_vm.remote_branches, "origin/feature/temp-net") != null);

            OpOutcome? sw_out = null;
            fx.session.operations.switch_to.begin (new SwitchTarget.local ("main"), false, false, (o, r) => {
                sw_out = fx.session.operations.switch_to.end (r);
            });
            wait_rw ("switched back to main", () => sw_out != null && sw_out.ok && fx.session.head.branch == "main");

            Confirm.set_test_handler ((t, b, d, opt_l, ref opt_c) => true);
            assert (((Gtk.Widget) fx.log_win).activate_action_variant (
                "repo.delete_remote_branch", new GLib.Variant ("(ss)", "origin", "feature/temp-net")));
            wait_rw ("remote branch deleted from both windows",
                () => !fx.session.operations.network_busy
                   && find_branch_in (fx.wt_view.branches_vm.remote_branches, "origin/feature/temp-net") == null
                   && find_branch_in (fx.log_view.branches_vm.remote_branches, "origin/feature/temp-net") == null);
            Confirm.set_test_handler (null);
            assert ("Deleted origin/feature/temp-net" in fx.wt_view.status_vm.activity_text);
            assert (fx.rb.git (fx.bare1, { "branch", "--list", "feature/temp-net" }).strip () == "");

        fx_done_rw (fx, 5);
    }

    private static void test_rw_backup_remote_fetch () {
        if (!rw_step_ready (6)) return;
        var fx = _rw_fx;
            // Also verify bare2 is reachable by adding it as a second remote and fetching
            OpOutcome? add_r2 = null;
            fx.session.operations.remote_add.begin ("backup", "file://" + fx.bare2, (o, r) => {
                add_r2 = fx.session.operations.remote_add.end (r);
            });
            wait_rw ("added backup remote", () => add_r2 != null && add_r2.ok);
            OpOutcome? fetch_r2 = null;
            fx.session.operations.fetch.begin (new FetchRequest () { remote = "backup" }, null, true, false, true, (o, r) => {
                fetch_r2 = fx.session.operations.fetch.end (r);
            });
            wait_rw ("fetched backup remote",
                () => fetch_r2 != null && fetch_r2.ok
                   && find_branch_in (fx.log_view.branches_vm.remote_branches, "backup/main") != null);

            fx.wt_win.close ();
            fx.log_win.close ();
            fx.services.shutdown ();
            drain_rw (30);
        fx_done_rw (fx, 6);
    }

    private static void fx_done_rw (RemoteWorkflowFixture fx, int step) {
        fx.completed_steps = step;
        if (step == 6) {
            fx.cleanup ();
            _rw_fx = null;
        }
    }

    /* 20,000-commit fast-import clone & fetch without pathological main-loop stalls & throttled progress. */
    private static void test_large_clone_and_fetch_progress () {
        var rb = new RepoBuilder ();
        string bare20k = rb.new_dir ("bare20k.git");
        rb.git (rb.root_tmp, { "init", "--bare", "--initial-branch=main", bare20k });
        import_linear_commits (bare20k, "main", 1, 20000);

        string cfg_dir = make_rw_tmp ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var cli = new CliBackend ();
        var services = new AppServices (cli, settings, cfg_dir, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        var perf = new PerfMonitor ();
        var meter = new RwStallMeter ();
        Gtk.Window? wt_win = null;
        Gtk.Window? log_win = null;
        RepositorySession? session = null;

        try {
            int progress_events = 0;
            ulong job_sig = services.jobs.job_started.connect ((job) => {
                job.progress.notify["message"].connect ((_p) => {
                    progress_events++;
                });
            });

            // 1. Clone 20k commits through CloneViewModel while monitoring main-loop stalls
            string target = Path.build_filename (rb.root_tmp, "clone20k");
            var clone_vm = new CloneViewModel (services, rb.root_tmp);
            clone_vm.url = "file://" + bare20k;
            clone_vm.set_target_dir_from_browse (target);
            clone_vm.configure_credential_helper = false;

            perf.start ();
            meter.start ();
            int64 t0 = GLib.get_monotonic_time ();
            RepoInfo? cloned = null;
            clone_vm.clone_succeeded.connect ((info) => { cloned = info; });
            clone_vm.start_clone.begin ();
            wait_rw ("20k clone done", () => cloned != null && !clone_vm.cloning, 45000);
            int64 clone_us = GLib.get_monotonic_time () - t0;
            perf.stop ();
            meter.stop ();

            int64 clone_stall_ms = meter.max_gap_us / 1000;
            double clone_secs = double.max (clone_us / 1000000.0, 0.1);
            int clone_max_progress = (int) (clone_secs * 10.0) + 4;
            assert (cloned != null);
            // 10x sanity guard (500 ms); tight 50 ms budget runs in tests/test_perf_budgets.vala (/perf/remote_20k_clone_and_500_fetch_stall).
            assert (meter.max_gap_us < PerfMonitor.STALL_THRESHOLD_US * 10);
            assert (progress_events <= clone_max_progress);
            clone_vm.dispose_vm ();

            // Open Working Tree + Log windows on the 20k repo
            services.open_repository.begin (File.new_for_path (target), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_rw ("20k session ready",
                () => session != null && session.head != null && !session.is_refreshing, 20000);
            var ctx = new ViewContext (services, session, false);
            wt_win = nav.build_window_for ("working_tree_window", make_rw_app (), ctx);
            log_win = nav.build_window_for ("log_window", make_rw_app (), ctx);
            wt_win.present ();
            log_win.present ();

            var log_view = View.for_window (log_win) as MainWindowView;
            wait_rw ("20k windows loaded",
                () => !session.is_refreshing && !log_view.graph_vm.loading && log_view.graph_vm.commit_count == 20000, 25000);
            drain_rw (30);

            // Pause perf while fast-import appends 500 commits to bare20k
            string tip_oid = rb.git (bare20k, { "rev-parse", "refs/heads/main" }).strip ();
            import_linear_commits (bare20k, "main", 20001, 500, tip_oid);

            // 2. Fetch 500 new commits through open windows under StallMeter + PerfMonitor
            progress_events = 0;
            perf.start ();
            meter.start ();
            t0 = GLib.get_monotonic_time ();
            log_win.activate_action ("repo.fetch", null);
            wait_rw ("20k fetch done",
                () => !session.operations.network_busy
                   && !session.is_refreshing
                   && find_branch_in (log_view.branches_vm.local_branches, "main").ahead_behind == "-500", 20000);
            int64 fetch_us = GLib.get_monotonic_time () - t0;
            perf.stop ();
            meter.stop ();
            services.jobs.disconnect (job_sig);

            int64 fetch_stall_ms = meter.max_gap_us / 1000;
            double fetch_secs = double.max (fetch_us / 1000000.0, 0.1);
            int fetch_max_progress = (int) (fetch_secs * 10.0) + 4;
            // 10x sanity guard (500 ms); tight 50 ms budget runs in tests/test_perf_budgets.vala (/perf/remote_20k_clone_and_500_fetch_stall).
            assert (meter.max_gap_us < PerfMonitor.STALL_THRESHOLD_US * 10);
            assert (progress_events <= fetch_max_progress);

            GLib.Test.message (
                "Stage 6.8 20k perf: clone=%dms (max_stall=%dms), fetch=%dms (max_stall=%dms)",
                (int) (clone_us / 1000), (int) clone_stall_ms,
                (int) (fetch_us / 1000), (int) fetch_stall_ms
            );

            wt_win.close ();
            log_win.close ();
            services.shutdown ();
            drain_rw (30);
        } catch (GLib.Error e) {
            error ("test_perf_20k_clone_and_fetch failed: %s", e.message);
        } finally {
            perf.stop ();
            meter.stop ();
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_rw (cfg_dir);
        }
    }

    /* Stage 6.8: Two windows share session updates, and watcher limits our own fetch while catching external fetch. */
    private static void test_two_windows_and_watcher_fetch () {
        var rb = new RepoBuilder ();
        string bare = rb.new_dir ("bare_watch.git");
        init_bare_with_seed (rb, bare, "seed_w");

        string peer = rb.new_dir ("peer");
        rb.git (rb.root_tmp, { "clone", "file://" + bare, peer });
        rb.git (peer, { "config", "user.name", "Peer" });
        rb.git (peer, { "config", "user.email", "peer@example.com" });

        string local = rb.new_dir ("local");
        rb.git (rb.root_tmp, { "clone", "file://" + bare, local });
        rb.git (local, { "config", "user.name", "Local" });
        rb.git (local, { "config", "user.email", "local@example.com" });

        // Part A: Two windows sharing one session (watcher off)
        string cfg1 = make_rw_tmp ();
        var settings1 = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services1 = new AppServices (new CliBackend (), settings1, cfg1, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services1;

        Gtk.Window? wt_win = null;
        Gtk.Window? log_win = null;
        RepositorySession? s1 = null;

        try {
            services1.open_repository.begin (File.new_for_path (local), null, (o, r) => {
                try { s1 = services1.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_rw ("part A session ready",
                () => s1 != null && s1.head != null && !s1.is_refreshing);

            var ctx = new ViewContext (services1, s1, false);
            wt_win = nav.build_window_for ("working_tree_window", make_rw_app (), ctx);
            log_win = nav.build_window_for ("log_window", make_rw_app (), ctx);
            wt_win.present ();
            log_win.present ();

            var wt_view = View.for_window (wt_win) as MainWindowView;
            var log_view = View.for_window (log_win) as MainWindowView;
            wait_rw ("part A windows ready",
                () => !s1.is_refreshing && !log_view.graph_vm.loading
                   && wt_view.branches_vm.has_local_branch ("main"));

            // Peer pushes 2 commits + a new branch
            rb.commit_file (peer, "p1.txt", "1\n", "Peer commit 1");
            rb.commit_file (peer, "p2.txt", "2\n", "Peer commit 2");
            rb.git (peer, { "push", "origin", "main" });
            rb.git (peer, { "checkout", "-b", "feature/from-peer" });
            rb.git (peer, { "push", "origin", "feature/from-peer" });
            rb.git (peer, { "checkout", "main" });

            // Fetch from Log window -> Working Tree window updates branch list + ahead/behind
            log_win.activate_action ("repo.fetch", null);
            wait_rw ("Working Tree updated from Log fetch",
                () => !s1.operations.network_busy
                   && !s1.is_refreshing
                   && find_branch_in (wt_view.branches_vm.local_branches, "main").ahead_behind == "-2"
                   && find_branch_in (wt_view.branches_vm.remote_branches, "origin/feature/from-peer") != null);

            wt_win.close ();
            log_win.close ();
            services1.shutdown ();
            drain_rw (20);

            // Part B: Watcher ON — job refresh + at most 1 debounced watcher refresh, external git fetch still arrives
            string cfg2 = make_rw_tmp ();
            var settings2 = new SettingsService (
                GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services2 = new AppServices (new CliBackend (), settings2, cfg2, 0, true, false);
            services2.sessions.watch_debounce_ms = 60;
            services2.sessions.watch_max_delay_ms = 250;
            RepositorySession? s2 = null;
            services2.open_repository.begin (File.new_for_path (local), null, (o, r) => {
                try { s2 = services2.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_rw ("part B watched session ready",
                () => s2 != null && s2.head != null && s2.refs != null && !s2.is_refreshing);
            WatchHelpers.settle (200);

            int refresh_events = 0;
            ulong ref_sig = s2.refreshed.connect ((_scope) => { refresh_events++; });

            OpOutcome? fetch_out = null;
            s2.operations.fetch.begin (new FetchRequest (), null, true, false, true, (o, r) => {
                fetch_out = s2.operations.fetch.end (r);
            });
            wait_rw ("watched fetch completed", () => fetch_out != null && fetch_out.ok && !s2.is_refreshing);
            // Settle past watcher debounce window so any suppressed/debounced watcher trigger fires
            WatchHelpers.settle (350);
            assert (refresh_events >= 1 && refresh_events <= 2);

            // External branch pushed + external `git fetch` arrives via watcher
            rb.git (peer, { "checkout", "-b", "feature/external-fetch" });
            rb.commit_file (peer, "ext.txt", "ext\n", "External branch commit");
            rb.git (peer, { "push", "origin", "feature/external-fetch" });
            refresh_events = 0;
            rb.git (local, { "fetch", "origin" });
            wait_rw ("external git fetch observed by watcher", () => {
                foreach (var rf in s2.refs) {
                    if (rf.full_name == "refs/remotes/origin/feature/external-fetch") {
                        return true;
                    }
                }
                return false;
            }, 5000);
            assert (refresh_events >= 1);

            s2.disconnect (ref_sig);
            services2.shutdown ();
            drain_rw (20);
            remove_dir_rw (cfg2);
        } catch (GLib.Error e) {
            error ("test_two_windows_and_watcher_fetch failed: %s", e.message);
        } finally {
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_rw (cfg1);
        }
    }

    public static int main (string[] args) {
        string layout_dir = make_rw_tmp ();
        Environment.set_variable ("NOGIT_LAYOUT_DIR", layout_dir, true);
        Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", Path.build_filename (layout_dir, "log_layout.json"), true);

        Gtk.init ();
        Test.init (ref args);
        Test.add_func ("/integration/remote_workflow/clone_and_open", test_rw_clone_and_open);
        Test.add_func ("/integration/remote_workflow/commit_and_push", test_rw_commit_and_push);
        Test.add_func ("/integration/remote_workflow/diverged_push_rejected", test_rw_diverged_push_rejected);
        Test.add_func ("/integration/remote_workflow/pull_and_push_merges", test_rw_pull_and_push_merges);
        Test.add_func ("/integration/remote_workflow/feature_branch_push_and_delete", test_rw_feature_branch_push_and_delete);
        Test.add_func ("/integration/remote_workflow/backup_remote_fetch", test_rw_backup_remote_fetch);
        Test.add_func ("/integration/large_clone_and_fetch_progress", test_large_clone_and_fetch_progress);
        Test.add_func ("/integration/two_windows_and_watcher_fetch", test_two_windows_and_watcher_fetch);

        int rc = Test.run ();
        remove_dir_rw (layout_dir);
        return rc;
    }
}
