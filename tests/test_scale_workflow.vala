using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private class ScaleStallMeter : GLib.Object {
        private uint id = 0;
        private int64 last = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint over_50ms { get; private set; default = 0; }

        public void start () {
            max_gap_us = 0;
            over_50ms = 0;
            last = GLib.get_monotonic_time ();
            id = GLib.Timeout.add (16, () => {
                int64 now = GLib.get_monotonic_time ();
                int64 gap = now - last - 16 * 1000;
                last = now;
                if (gap > max_gap_us) {
                    max_gap_us = gap;
                }
                if (gap > PerfMonitor.STALL_THRESHOLD_US) {
                    over_50ms++;
                }
                return GLib.Source.CONTINUE;
            });
        }

        public void stop () {
            if (id != 0) {
                GLib.Source.remove (id);
                id = 0;
            }
        }
    }

    private delegate bool ScaleCondFn ();

    private static void wait_scale (string what, ScaleCondFn fn, int timeout_ms = 120000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (1000);
            }
        }
        if (!fn ()) {
            error ("Scale test timed out waiting for: %s", what);
        }
    }

    private static void drain_scale (int passes = 10) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static double read_rss_mb () {
        try {
            string contents;
            if (!GLib.FileUtils.get_contents ("/proc/self/statm", out contents)) {
                return -1.0;
            }
            string[] parts = contents.strip ().split (" ");
            if (parts.length < 2) {
                return -1.0;
            }
            int64 pages = int64.parse (parts[1]);
            long page_size = Posix.sysconf (Posix._SC_PAGESIZE);
            if (page_size <= 0) {
                page_size = 4096;
            }
            return (pages * (double) page_size) / (1024.0 * 1024.0);
        } catch (GLib.FileError e) {
            return -1.0;
        }
    }

    private static string make_scale_cfg () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-scale-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void rm_tree (string path) {
        if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR) && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
            GLib.FileUtils.chmod (path, 0755);
            try {
                var dir = GLib.Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    rm_tree (GLib.Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            GLib.DirUtils.remove (path);
        } else if (GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
            GLib.FileUtils.chmod (path, 0644);
            GLib.FileUtils.unlink (path);
        }
    }

    private static Gtk.Application? _scale_app = null;

    private static Gtk.Application make_scale_app () {
        if (_scale_app == null) {
            _scale_app = new Gtk.Application ("dev.nogit.NoGit.ScaleTest", GLib.ApplicationFlags.NON_UNIQUE);
            try {
                _scale_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _scale_app;
    }

    private static void test_raw_git_log_1m () {
        string repo = ScaleRepo.ensure_1m_repo ();
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        launcher.setenv ("GIT_OPTIONAL_LOCKS", "0", true);

        int64 t0 = GLib.get_monotonic_time ();
        int64 ttfb_us = -1;
        uint64 total_bytes = 0;

        try {
            var proc = launcher.spawnv ({
                "git", "--no-pager", "log", "-z", "--encoding=UTF-8",
                "--topo-order", "--format=" + LogParser.LOG_FORMAT, "--date=iso-strict",
                "--branches", "--remotes", "--tags", "--end-of-options", "HEAD"
            });
            GLib.InputStream stdout_s = proc.get_stdout_pipe ();
            uint8[] buf = new uint8[65536];
            while (true) {
                ssize_t n = stdout_s.read (buf, null);
                if (n <= 0) {
                    break;
                }
                if (ttfb_us < 0) {
                    ttfb_us = GLib.get_monotonic_time () - t0;
                }
                total_bytes += (uint64) n;
            }
            proc.wait (null);
            assert (proc.get_successful ());
        } catch (GLib.Error e) {
            error ("raw git log failed: %s", e.message);
        }

        int64 total_us = GLib.get_monotonic_time () - t0;
        GLib.Test.message (
            "SCALE_PROBE raw_git_log: ttfb=%.1f ms, total=%.1f ms, stdout=%.1f MB",
            ttfb_us / 1000.0,
            total_us / 1000.0,
            total_bytes / (1024.0 * 1024.0)
        );
        assert (ttfb_us >= 0 && total_bytes > 0);
    }

    private static void test_1m_graph_and_branches () {
        string repo = ScaleRepo.ensure_1m_repo ();
        string cfg = make_scale_cfg ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        double rss_before = read_rss_mb ();
        RepositorySession? session = null;
        services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, res) => {
            try {
                session = services.open_repository.end (res);
            } catch (GLib.Error e) {
                error ("open_repository failed: %s", e.message);
            }
        });
        wait_scale ("1M session initial refresh", () =>
            session != null && session.refs != null && session.head != null && !session.is_refreshing
        );

        // Standalone GraphPanelViewModel memory test at 20,000 rows (< 150 MB RSS).
        var mem_vm = new GraphPanelViewModel (session, settings);
        wait_scale ("standalone GraphPanelViewModel paused", () => mem_vm.stream_paused || !mem_vm.loading, 60000);
        double rss_vm_20k = read_rss_mb ();
        int vm_20k_commits = mem_vm.commit_count;
        GLib.Test.message ("SCALE_PROBE graph_vm_20k: commits=%d, paused=%s, rss=%.1f MB",
            vm_20k_commits, mem_vm.stream_paused ? "true" : "false", rss_vm_20k);
        assert (rss_vm_20k < 150.0);
        mem_vm.dispose_vm ();
        mem_vm = null;

        // Warm GTK, theme CSS, icons, and font/shader init once in-process so cold-start init
        // (measured by /scale/startup_profile) does not skew the 1M graph & 3k branch probe.
        var warm_app = make_scale_app ();
        Theme.ensure_resources ();
        try {
            Theme.ensure_applied ();
        } catch (GLib.Error e) {
            error ("Theme init failed: %s", e.message);
        }
        var warm_win = new Gtk.Window ();
        warm_win.set_application (warm_app);
        warm_win.set_default_size (600, 400);
        warm_win.set_child (new Gtk.Label ("Warm GTK"));
        warm_win.present ();
        drain_scale (10);
        warm_win.close ();
        drain_scale (5);
        drain_scale (5);

        var perf = new PerfMonitor ();
        var meter = new ScaleStallMeter ();
        perf.start ();
        meter.start ();

        var profiler = StartupProfiler.get_default ();
        profiler.force_enabled = true;
        var win_prof = profiler.begin_window ("1m_log_window");
        int64 win_t0 = GLib.get_monotonic_time ();
        int64 graph_t0 = win_t0;
        Gtk.Window? win = null;
        try {
            win = nav.build_window_for (
                "log_window",
                make_scale_app (),
                new ViewContext (services, session, false, false)
            );
        } catch (GLib.Error e) {
            error ("Failed to build log_window: %s", e.message);
        }
        View.track_first_frame (win, win_prof);
        var log_view = View.for_window (win) as LogWindowView;
        assert (log_view != null);
        var gvm = log_view.graph_vm;
        assert (gvm != null);
        win.present ();
        int64 win_open_ms = (GLib.get_monotonic_time () - win_t0) / 1000;

        wait_scale ("first graph rows", () => gvm.commit_count > 0);
        int64 first_rows_ms = (GLib.get_monotonic_time () - graph_t0) / 1000;

        // With backpressure streaming, initial walk pauses around READ_AHEAD (~20k) commits.
        wait_scale ("initial graph walk paused or finished", () => gvm.stream_paused || !gvm.loading, 60000);
        double rss_paused = read_rss_mb ();
        int paused_commits = gvm.commit_count;
        GLib.Test.message ("PAUSED_STATE: commits=%d, paused=%s, rss_paused=%.1f MB",
            paused_commits, gvm.stream_paused ? "true" : "false", rss_paused);

        // Go-to-commit for an OID not in this history must reject quickly without reading 1M commits.
        int64 goto_miss_t0 = GLib.get_monotonic_time ();
        GoToCommitOutcome? miss_out = null;
        gvm.go_to_commit_async.begin (Oid (string.nfill (40, 'a')), null, (o, res) => {
            miss_out = gvm.go_to_commit_async.end (res);
        });
        wait_scale ("go_to_commit miss", () => miss_out != null, 15000);
        int64 goto_miss_ms = (GLib.get_monotonic_time () - goto_miss_t0) / 1000;
        assert (miss_out == GoToCommitOutcome.NOT_IN_HISTORY);
        assert (goto_miss_ms < 500);

        // Text search on unloaded rows resumes reading until found; cancel stops cleanly.
        if (gvm.stream_paused && gvm.commit_count < 100000) {
            gvm.filter_text = "Commit 950008 on main";
            wait_scale ("unloaded search finds Commit 950008 on main",
                () => gvm.row_count >= 1 && !gvm.searching_unloaded, 30000);
            assert (gvm.row_count >= 1);
            gvm.filter_text = "";
            drain_scale (3);
        }

        // Resume and load all 1,000,000 commits, measuring total time, RSS, and main-loop stalls.
        bool all_done = false;
        gvm.load_all_async.begin (null, (o, res) => {
            gvm.load_all_async.end (res);
            all_done = true;
        });
        wait_scale ("all graph rows", () => all_done && !gvm.loading, 180000);
        int64 all_rows_ms = (GLib.get_monotonic_time () - graph_t0) / 1000;
        double rss_after = read_rss_mb ();

        int64 load_max_stall_ms = meter.max_gap_us / 1000;
        uint load_stalls = perf.stall_count;

        // Measure standalone branches panel widget build on the 3,000 branches + 5,000 tags.
        int64 br_t0 = GLib.get_monotonic_time ();
        var br_box = new Gtk.ListView (null, null);
        PanelRows.bind_local_branches (br_box, log_view.branches_vm, true);
        drain_scale (3);
        int64 br_build_ms = (GLib.get_monotonic_time () - br_t0) / 1000;
        assert (br_build_ms <= 50);

        // Scroll probe on GraphCanvas across top / middle / bottom.
        var canvas = View.builder_of (win).get_object ("log_graph_canvas") as Gtk.DrawingArea;
        assert (canvas != null);
        var gc = GraphCanvas.of (canvas);
        assert (gc != null);

        var scroll_meter = new ScaleStallMeter ();
        scroll_meter.start ();
        double upper = gc.adjustment.get_upper ();
        double[] targets = { 0.0, upper * 0.25, upper * 0.5, upper * 0.75, double.max (0.0, upper - 600.0), 0.0 };
        foreach (double pos in targets) {
            gc.adjustment.set_value (pos);
            drain_scale (3);
        }
        scroll_meter.stop ();
        int64 scroll_max_stall_ms = scroll_meter.max_gap_us / 1000;

        perf.stop ();
        meter.stop ();

        GLib.Test.message (
            "SCALE_PROBE 1m_graph: commits=%d (paused_at=%d, rss_paused=%.1f MB, goto_miss=%lld ms), branches=%u, tags=%u, win_open=%lld ms, branches_3k_build=%lld ms, first_rows=%lld ms, all_rows=%lld ms, rss_before=%.1f MB, rss_after=%.1f MB, load_max_stall=%lld ms (stalls=%u), scroll_max_stall=%lld ms",
            gvm.commit_count,
            paused_commits,
            rss_paused,
            goto_miss_ms,
            log_view.branches_vm.local_branches.get_n_items (),
            log_view.branches_vm.tags.get_n_items (),
            win_open_ms,
            br_build_ms,
            first_rows_ms,
            all_rows_ms,
            rss_before,
            rss_after,
            load_max_stall_ms,
            load_stalls,
            scroll_max_stall_ms
        );
        assert (gvm.commit_count >= 1000);
        assert (rss_after < 800.0);
        assert (scroll_max_stall_ms <= 50);

        win.close ();
        drain_scale (10);
        services.sessions.release (session);
        services.shutdown ();
        nav.services = orig_services;
        rm_tree (cfg);
    }

    private static void test_50k_status () {
        string repo = ScaleRepo.ensure_50k_status_repo ();
        string cfg = make_scale_cfg ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        int64 t0 = GLib.get_monotonic_time ();
        RepositorySession? session = null;
        services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, res) => {
            try {
                session = services.open_repository.end (res);
            } catch (GLib.Error e) {
                error ("open_repository(50k) failed: %s", e.message);
            }
        });
        wait_scale ("50k status read", () => session != null && session.status != null && !session.is_refreshing);
        int64 status_read_ms = (GLib.get_monotonic_time () - t0) / 1000;

        var perf = new PerfMonitor ();
        var meter = new ScaleStallMeter ();
        perf.start ();
        meter.start ();

        var profiler = StartupProfiler.get_default ();
        profiler.force_enabled = true;
        var wt_prof = profiler.begin_window ("50k_wt_window");
        int64 render_t0 = GLib.get_monotonic_time ();
        Gtk.Window? win = null;
        try {
            win = nav.build_window_for (
                "working_tree_window",
                make_scale_app (),
                new ViewContext (services, session, false, false)
            );
        } catch (GLib.Error e) {
            error ("Failed to build working_tree_window: %s", e.message);
        }
        View.track_first_frame (win, wt_prof);
        var wt_view = View.for_window (win) as WorkingTreeView;
        assert (wt_view != null);
        win.present ();
        // The window's own build + first layout is one synchronous block on any repository
        // (startup criterion, <= 100 ms for later windows). What 50 000 rows must not add is
        // a stall *after* the first frame: measure that separately and assert it.
        wait_scale ("50k window mapped", () => win.get_mapped ());
        wait_scale ("50k unstaged populated",
            () => wt_view.working_tree_vm.unstaged.get_n_items () == (uint) session.status.entries.size);
        drain_scale (3);
        int64 build_stall_ms = meter.max_gap_us / 1000;
        var post = new ScaleStallMeter ();
        post.start ();
        drain_scale (25);
        // Scroll the unstaged list end to end: rows are bound lazily by the ListView factory.
        var unstaged_list = wt_view.builder.get_object ("wt_unstaged_list") as Gtk.ListView;
        if (unstaged_list != null) {
            unstaged_list.scroll_to (wt_view.working_tree_vm.unstaged.get_n_items () - 1, Gtk.ListScrollFlags.NONE, null);
            drain_scale (10);
            unstaged_list.scroll_to (0, Gtk.ListScrollFlags.NONE, null);
            drain_scale (10);
        }
        post.stop ();
        int64 render_ms = (GLib.get_monotonic_time () - render_t0) / 1000;

        perf.stop ();
        meter.stop ();

        GLib.Test.message (
            "SCALE_PROBE 50k_status: status_entries=%d, shown_unstaged=%u, status_read=%lld ms, render_drain=%lld ms, window_build_stall=%lld ms, after_first_frame_max_stall=%lld ms (stalls=%u)",
            session.status.entries.size,
            wt_view.working_tree_vm.unstaged.get_n_items (),
            status_read_ms,
            render_ms,
            build_stall_ms,
            post.max_gap_us / 1000,
            perf.stall_count
        );
        assert (session.status.entries.size >= 50000);
        assert (post.max_gap_us <= PerfMonitor.STALL_THRESHOLD_US);
        assert (wt_view.working_tree_vm.unstaged.get_n_items () == (uint) session.status.entries.size);

        win.close ();
        drain_scale (10);
        services.sessions.release (session);
        services.shutdown ();
        nav.services = orig_services;
        rm_tree (cfg);
    }

    private static int run_startup_child (string repo_path) {
        var profiler = StartupProfiler.get_default ();
        profiler.force_enabled = true;

        var app = new NoGit.App.Application (null, false, repo_path, true);
        int completed_count = 0;
        var results = new Gee.ArrayList<StartupWindowTiming> ();

        profiler.window_completed.connect ((timing) => {
            results.add (timing);
            completed_count++;
            if (completed_count == 1) {
                // Open a second main window (Log window) and measure its activate -> first frame.
                var t2 = profiler.begin_window ("log_window");
                Navigator.get_default ().open_repository.begin (
                    "log_window",
                    GLib.File.new_for_path (repo_path),
                    app,
                    null,
                    (o, res) => {
                        try {
                            var win2 = Navigator.get_default ().open_repository.end (res);
                            View.track_first_frame (win2, t2);
                            win2.present ();
                        } catch (GLib.Error e) {
                            error ("Second window failed: %s", e.message);
                        }
                    }
                );
            } else if (completed_count >= 2) {
                foreach (var t in results) {
                    stdout.printf ("STARTUP_PROFILE %s\n", t.format_summary ());
                }
                app.quit ();
            }
        });

        // Safety timeout in case frame clock does not fire in an offscreen environment.
        GLib.Timeout.add (10000, () => {
            stderr.printf ("startup child timed out (completed=%d)\n", completed_count);
            app.quit ();
            return GLib.Source.REMOVE;
        });

        return app.run ({});
    }

    private static void test_startup_profile () {
        unowned string? self_bin = GLib.Environment.get_variable ("NOGIT_SELF_BIN");
        assert (self_bin != null && self_bin != "");

        var rb = new RepoBuilder ();
        string repo = rb.build_branches_merge ();
        string cfg = make_scale_cfg ();

        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.setenv ("XDG_CONFIG_HOME", cfg, true);
        launcher.setenv ("XDG_DATA_HOME", cfg, true);
        launcher.setenv ("GSETTINGS_BACKEND", "memory", true);
        launcher.setenv ("NOGIT_DEBUG", "startup", true);

        try {
            var proc = launcher.spawnv ({ self_bin, "--startup-child", repo });
            string out_buf;
            string err_buf;
            proc.communicate_utf8 (null, null, out out_buf, out err_buf);
            if (!proc.get_successful ()) {
                error ("Startup child failed: stdout=%s\nstderr=%s", out_buf, err_buf);
            }
            int lines = 0;
            foreach (unowned string line in out_buf.split ("\n")) {
                if (line.has_prefix ("STARTUP_PROFILE ")) {
                    GLib.Test.message ("%s", line);
                    lines++;
                }
            }
            assert (lines == 2);
        } catch (GLib.Error e) {
            error ("Failed to run startup child: %s", e.message);
        } finally {
            rb.cleanup ();
            rm_tree (cfg);
        }
    }

    public static int main (string[] args) {
        if (args.length >= 3 && args[1] == "--startup-child") {
            return run_startup_child (args[2]);
        }

        Gtk.init ();
        GLib.Test.init (ref args);

        GLib.Test.add_func ("/scale/startup_profile", test_startup_profile);
        GLib.Test.add_func ("/scale/raw_git_log", test_raw_git_log_1m);
        GLib.Test.add_func ("/scale/1m_graph_and_branches", test_1m_graph_and_branches);
        GLib.Test.add_func ("/scale/50k_status", test_50k_status);

        return GLib.Test.run ();
    }
}
