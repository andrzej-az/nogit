using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

/*
 * Regression tests for the Stage 3 review findings (2026-12-03). Each test failed before its fix.
 */
namespace NoGitTests {

    private static SessionManager regression_manager (GitBackend backend, JobQueue queue, GitRunner runner) {
        var mgr = new SessionManager (backend, queue, runner, 0, true);
        mgr.watch_debounce_ms = 60;
        mgr.watch_max_delay_ms = 250;
        return mgr;
    }

    private static RepositorySession acquire_sync (SessionManager mgr, string path) {
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (GLib.File.new_for_path (path), null, (o, r) => {
                try { session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return session;
    }

    private static bool status_lists (RepositorySession s, string path) {
        if (s.status == null) return false;
        foreach (var e in s.status.entries) {
            if (e.path == path) return true;
        }
        return false;
    }

    /* Bare repository used to be marked broken (status failed) with no refs/head; acquire alone
       used to leave a session empty until something changed on disk. */
    private static void test_bare_repository_loads_on_acquire () {
        var rb = new RepoBuilder ();
        string bare = rb.build_bare ();
        var cli = new CliBackend ();
        var mgr = regression_manager (cli, new JobQueue (), cli.runner);
        var session = acquire_sync (mgr, bare);
        assert (WatchHelpers.wait_until (() => session.refs != null && session.head != null, 3000));
        assert (!session.broken);
        assert (session.last_error == null);
        assert (session.status == null);
        assert (session.refs.size >= 1);
        mgr.close_all ();
        rb.cleanup ();
    }

    /* One failing part used to discard the whole refresh and fail the refresh job (job_failed). */
    private static void test_partial_refresh_failure_applies_other_parts () {
        var fake = new FakeGitBackend ();
        var center = new JobCenter (new JobQueue ());
        int job_failures = 0;
        center.job_failed.connect (() => { job_failures++; });
        var mgr = regression_manager (fake, center.queue, new GitRunner ());
        mgr.watch_enabled = false;
        fake.fail_next (new GitError.LOCKED ("stash list failed"), "stashes");
        var session = acquire_sync (mgr, "/nonexistent-demo-repo");
        int failed_signals = 0;
        session.refresh_failed.connect (() => { failed_signals++; });
        assert (WatchHelpers.wait_until (() => session.status != null && session.refs != null, 3000));
        assert (session.head != null);
        assert (session.last_error != null && session.last_error is GitError.LOCKED);
        assert (!session.broken);
        WatchHelpers.settle (100);
        assert (job_failures == 0);

        // The next successful refresh clears last_error.
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); done (); });
        });
        assert (session.last_error == null);
        mgr.close_all ();
    }

    /* Changes made just before and during a write job used to be dropped by suspend(). */
    private static void test_changes_around_write_job_are_delivered () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        var cli = new CliBackend ();
        var mgr = regression_manager (cli, new JobQueue (), cli.runner);
        var session = acquire_sync (mgr, repo);
        assert (WatchHelpers.wait_until (() => session.status != null, 3000));
        WatchHelpers.settle (200);

        rb.write_text (repo, "before_job.txt", "edited just before the job\n");
        WatchHelpers.settle (20);            // inside the debounce window
        session.suspend_watcher ();
        WatchHelpers.settle (150);
        rb.write_text (repo, "during_job.txt", "edited while the job runs\n");
        WatchHelpers.settle (200);
        session.resume_watcher (RefreshScope.NONE);   // job declared no refresh scope
        assert (WatchHelpers.wait_until (() => {
            return status_lists (session, "before_job.txt") && status_lists (session, "during_job.txt");
        }, 3000));
        mgr.close_all ();
        rb.cleanup ();
    }

    /* Subdirectories of an untracked directory that existed at startup used to get no monitor. */
    private static void test_untracked_nested_directory_is_watched () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.write_text (repo, "newdir/sub/x.txt", "untracked\n");
        var cli = new CliBackend ();
        var mgr = regression_manager (cli, new JobQueue (), cli.runner);
        var session = acquire_sync (mgr, repo);
        assert (WatchHelpers.wait_until (() => status_lists (session, "newdir/sub/x.txt"), 3000));
        WatchHelpers.settle (300);
        rb.write_text (repo, "newdir/sub/y.txt", "new file\n");
        assert (WatchHelpers.wait_until (() => status_lists (session, "newdir/sub/y.txt"), 3000));
        mgr.close_all ();
        rb.cleanup ();
    }

    /* Every file event used to start its own `git check-ignore` (900 processes for 300 files). */
    private static void test_ignore_checks_are_batched () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.commit_file (repo, "src/keep.txt", "k\n", "src dir");
        string tmp;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-gitlog-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
        string log_path = GLib.Path.build_filename (tmp, "calls.log");
        string wrapper = GLib.Path.build_filename (tmp, "git-logging");
        try {
            GLib.FileUtils.set_contents (wrapper,
                "#!/bin/sh\necho \"$*\" >> '%s'\nexec git \"$@\"\n".printf (log_path));
        } catch (GLib.FileError e) {
            error (e.message);
        }
        GLib.FileUtils.chmod (wrapper, 0755);

        var runner = new GitRunner (wrapper);
        var cli = new CliBackend (runner);
        var mgr = regression_manager (cli, new JobQueue (), runner);
        var session = acquire_sync (mgr, repo);
        assert (WatchHelpers.wait_until (() => session.status != null, 3000));
        WatchHelpers.settle (300);
        GLib.FileUtils.remove (log_path);

        for (int i = 0; i < 200; i++) {
            rb.write_text (repo, "src/f%03d.txt".printf (i), "%d\n".printf (i));
        }
        assert (WatchHelpers.wait_until (() => status_lists (session, "src/f199.txt"), 5000));
        WatchHelpers.settle (300);

        string log_text = "";
        try {
            GLib.FileUtils.get_contents (log_path, out log_text);
        } catch (GLib.FileError e) {
            // no calls logged
        }
        int check_ignore = 0;
        foreach (unowned string line in log_text.split ("\n")) {
            if (" check-ignore " in line) {
                check_ignore++;
            }
        }
        assert (check_ignore <= 10);
        mgr.close_all ();
        rb.cleanup ();
    }

    /* Once in POLLING mode the work-tree monitor never went back to file monitoring. */
    private static void test_polling_recovers_when_tree_fits_budget () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.write_text (repo, "d1/a.txt", "1");
        rb.write_text (repo, "d2/b.txt", "2");
        rb.write_text (repo, "d3/c.txt", "3");
        rb.git (repo, { "add", "-A" });
        rb.git (repo, { "commit", "-q", "-m", "dirs" });
        var wt = GLib.File.new_for_path (repo);
        var mon = new DirectoryTreeMonitor (wt, wt.get_child (".git"), wt.get_child (".git"), new GitRunner (), 2);
        mon.recovery_ticks = 2;
        mon.poll_interval_override_ms = 50;
        mon.start ();
        assert (WatchHelpers.wait_until (() => mon.mode == WatchMode.POLLING, 3000));
        mon.active = false;   // restart the poll timer with the short interval
        mon.active = true;

        rb.git (repo, { "rm", "-r", "-q", "d2", "d3" });
        rb.git (repo, { "commit", "-q", "-m", "fewer dirs" });
        assert (WatchHelpers.wait_until (() => mon.mode == WatchMode.INOTIFY, 3000));
        assert (mon.watched_dir_count () <= 2);
        mon.stop ();
        rb.cleanup ();
    }

    /* AppServices used to replace a backend's own runner with the (empty) git-path setting. */
    private static void test_app_services_keeps_custom_runner () {
        string cfg;
        try {
            cfg = GLib.DirUtils.make_tmp ("nogit-svc-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
        var custom = new GitRunner ("/usr/bin/git");
        var cli = new CliBackend (custom);
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (cli, settings, cfg, 0, false);
        assert (cli.runner == custom);
        settings.git_path = "/usr/bin/git";
        assert (cli.runner != custom && cli.runner.git_path == "/usr/bin/git");
        services.shutdown ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/regressions/bare_repository_loads_on_acquire", test_bare_repository_loads_on_acquire);
        Test.add_func ("/services/regressions/partial_refresh_failure", test_partial_refresh_failure_applies_other_parts);
        Test.add_func ("/services/regressions/changes_around_write_job", test_changes_around_write_job_are_delivered);
        Test.add_func ("/services/regressions/untracked_nested_directory", test_untracked_nested_directory_is_watched);
        Test.add_func ("/services/regressions/ignore_checks_batched", test_ignore_checks_are_batched);
        Test.add_func ("/services/regressions/polling_recovers", test_polling_recovers_when_tree_fits_budget);
        Test.add_func ("/services/regressions/app_services_keeps_runner", test_app_services_keeps_custom_runner);
        return Test.run ();
    }
}
