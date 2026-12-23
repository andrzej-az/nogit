using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGitTests {

    private static SessionManager make_manager (CliBackend backend,
                                              JobQueue queue,
                                              int budget_override = -1) {
        var mgr = new SessionManager (backend, queue, backend.runner, 0, true);
        mgr.watch_debounce_ms = 60;
        mgr.watch_max_delay_ms = 250;
        mgr.watch_budget_override = budget_override;
        return mgr;
    }

    private static void sync_initial (RepositorySession session) {
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        WatchHelpers.settle (150);
    }

    private static bool status_has_path (StatusSnapshot? snap, string path) {
        if (snap == null) return false;
        foreach (var e in snap.entries) {
            if (e.path == path) return true;
        }
        return false;
    }

    private static bool refs_has_name (Gee.List<Ref>? list, string full_name) {
        if (list == null) return false;
        foreach (var r in list) {
            if (r.full_name == full_name) return true;
        }
        return false;
    }

    private static void test_watcher_file_events_and_ignore () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.write_text (repo, ".gitignore", "*.log\nignored_dir/\n");
        rb.commit_file (repo, ".gitignore", "*.log\nignored_dir/\n", "Add gitignore");

        var repo_file = GLib.File.new_for_path (repo);
        var backend = new CliBackend ();
        var queue = new JobQueue ();
        var mgr = make_manager (backend, queue);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (repo_file, null, (o, r) => {
                try { session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (session);

        int status_fires = 0;
        session.status_changed.connect (() => { status_fires++; });

        // 1. Tracked file modification -> status_changed.
        rb.write_text (repo, "README.md", "edited on disk\n");
        assert (WatchHelpers.wait_until (() => {
            return status_fires >= 1 && status_has_path (session.status, "README.md");
        }, 3000));

        // 2. Untracked non-ignored file -> status_changed.
        int prev_fires = status_fires;
        rb.write_text (repo, "fresh_untracked.txt", "hello\n");
        assert (WatchHelpers.wait_until (() => {
            return status_fires > prev_fires && status_has_path (session.status, "fresh_untracked.txt");
        }, 3000));

        // 3. Ignored file and ignored directory -> no refresh fired.
        prev_fires = status_fires;
        rb.write_text (repo, "debug.log", "ignored log\n");
        var ignored_dir = repo_file.get_child ("ignored_dir");
        try { ignored_dir.make_directory_with_parents (null); } catch (GLib.Error e) {}
        rb.write_text (repo, "ignored_dir/cache.bin", "nope\n");
        WatchHelpers.settle (250);
        assert (status_fires == prev_fires);

        // 4. .lock file in .git -> no refresh fired.
        int refs_fires = 0;
        session.refs_changed.connect (() => { refs_fires++; });
        var lock_file = session.info.git_dir.get_child ("index.lock");
        try {
            GLib.FileUtils.set_contents (lock_file.get_path (), "lock");
        } catch (GLib.Error e) { error (e.message); }
        WatchHelpers.settle (250);
        try { lock_file.delete (null); } catch (GLib.Error e) {}
        WatchHelpers.settle (150);
        assert (refs_fires == 0);

        // 5. New subdirectory + file inside it -> picked up cleanly.
        prev_fires = status_fires;
        rb.write_text (repo, "deep/sub/module.txt", "nested\n");
        assert (WatchHelpers.wait_until (() => {
            return status_fires > prev_fires && status_has_path (session.status, "deep/sub/module.txt");
        }, 3000));

        // 6. .gitignore edit unignores *.log -> rebuilt & status picks up debug.log.
        prev_fires = status_fires;
        rb.write_text (repo, ".gitignore", "ignored_dir/\n");
        assert (WatchHelpers.wait_until (() => {
            return status_fires > prev_fires && status_has_path (session.status, "debug.log");
        }, 3000));

        mgr.close_all ();
        rb.cleanup ();
    }

    private static void test_watcher_git_cli_refs_stash_conflict () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        var backend = new CliBackend ();
        var queue = new JobQueue ();
        var mgr = make_manager (backend, queue);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (session);

        // External commit updates HEAD & refs.
        Oid old_head = session.head.oid;
        int head_fires = 0;
        int refs_fires = 0;
        session.head_changed.connect (() => { head_fires++; });
        session.refs_changed.connect (() => { refs_fires++; });

        rb.commit_file (repo, "ext.txt", "external", "External commit");
        assert (WatchHelpers.wait_until (() => {
            return head_fires >= 1 && refs_fires >= 1 && !Oid.equal (session.head.oid, old_head);
        }, 3000));

        // External branch creation updates refs_changed.
        int prev_refs = refs_fires;
        rb.git (repo, { "branch", "watcher-branch" });
        assert (WatchHelpers.wait_until (() => {
            return refs_fires > prev_refs && refs_has_name (session.refs, "refs/heads/watcher-branch");
        }, 3000));

        // External stash push updates stashes_changed.
        int stash_fires = 0;
        session.stashes_changed.connect (() => { stash_fires++; });
        rb.write_text (repo, "stash_untracked.txt", "stashable change\n");
        WatchHelpers.settle (120);
        rb.git (repo, { "stash", "push", "-u", "-m", "watched stash" });
        assert (WatchHelpers.wait_until (() => {
            return stash_fires >= 1 && session.stashes != null && session.stashes.size == 1;
        }, 3000));

        // Conflict repo: MERGING state detected & aborting returns to CLEAN.
        string conflict_repo = rb.build_conflict_merge ();
        RepositorySession? c_sess = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (GLib.File.new_for_path (conflict_repo), null, (o, r) => {
                try { c_sess = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (c_sess);
        assert (c_sess.state == RepoState.MERGING);

        int state_fires = 0;
        c_sess.state_changed.connect (() => { state_fires++; });
        rb.git (conflict_repo, { "merge", "--abort" });
        assert (WatchHelpers.wait_until (() => {
            return state_fires >= 1 && c_sess.state == RepoState.CLEAN;
        }, 3000));

        mgr.close_all ();
        rb.cleanup ();
    }

    private static void test_watcher_linked_worktree_shared_refs () {
        var rb = new RepoBuilder ();
        string main_repo;
        string wt_repo;
        rb.build_linked_worktree (out main_repo, out wt_repo);

        var backend = new CliBackend ();
        var queue = new JobQueue ();
        var mgr = make_manager (backend, queue);

        RepositorySession? wt_session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (GLib.File.new_for_path (wt_repo), null, (o, r) => {
                try { wt_session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (wt_session);

        int refs_fires = 0;
        wt_session.refs_changed.connect (() => { refs_fires++; });

        rb.git (main_repo, { "branch", "shared-from-main" });
        assert (WatchHelpers.wait_until (() => {
            return refs_fires >= 1 && refs_has_name (wt_session.refs, "refs/heads/shared-from-main");
        }, 3000));

        mgr.close_all ();
        rb.cleanup ();
    }

    private static void test_watcher_budget_fallback_and_suspend_resume () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.write_text (repo, "d1/a.txt", "1");
        rb.write_text (repo, "d2/b.txt", "2");
        rb.write_text (repo, "d3/c.txt", "3");
        rb.commit_file (repo, "d4/d.txt", "4", "Nested dirs");

        var repo_file = GLib.File.new_for_path (repo);
        var backend = new CliBackend ();
        var queue = new JobQueue ();
        var mgr = make_manager (backend, queue, 2);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (repo_file, null, (o, r) => {
                try { session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (session);

        var tm = session.get_watcher ().tree_monitor;
        assert (tm != null);
        assert (WatchHelpers.wait_until (() => tm.mode == WatchMode.POLLING, 2000));

        tm.poll_interval_override_ms = 80;
        tm.active = false;
        tm.active = true;
        int refreshes = 0;
        session.refreshed.connect (() => { refreshes++; });
        assert (WatchHelpers.wait_until (() => refreshes >= 1, 2000));

        mgr.close_all ();

        // Suspend/resume around a write job suppresses noise and triggers one refresh after.
        var mgr2 = make_manager (backend, queue);
        RepositorySession? sess2 = null;
        TestAsync.run ((done) => {
            mgr2.acquire.begin (repo_file, null, (o, r) => {
                try { sess2 = mgr2.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (sess2);

        int r_count = 0;
        sess2.refreshed.connect (() => { r_count++; });

        var write_job = new SuspendedWriteJob (sess2.repo_key, repo_file);
        queue.submit (write_job, sess2);

        WatchHelpers.settle (150);
        // While write_job is running (300ms total), watcher must remain quiet.
        assert (write_job.state == JobState.RUNNING);
        assert (r_count == 0);

        assert (WatchHelpers.wait_until (() => write_job.state == JobState.COMPLETED, 2000));
        assert (WatchHelpers.wait_until (() => r_count == 1, 2000));
        assert (status_has_path (sess2.status, "written_during_job.txt"));

        mgr2.close_all ();
        rb.cleanup ();
    }

    private class SuspendedWriteJob : Job {
        private GLib.File repo;

        public SuspendedWriteJob (string repo_key, GLib.File repo) {
            base ("write-touch", JobKind.WRITE, repo_key, true);
            this.repo = repo;
            this.refresh_after = RefreshScope.STATUS;
        }

        public override async void run (JobContext ctx) throws GLib.Error {
            GLib.FileUtils.set_contents (repo.get_child ("written_during_job.txt").get_path (), "ok");
            var w = new SimpleDelay (300);
            yield w.wait_async ();
        }

        private class SimpleDelay : GLib.Object {
            private uint ms;
            public SimpleDelay (uint ms) { this.ms = ms; }
            public async void wait_async () {
                GLib.SourceFunc cb = wait_async.callback;
                GLib.Timeout.add (ms, () => {
                    cb ();
                    return GLib.Source.REMOVE;
                });
                yield;
            }
        }
    }

    private static void test_watcher_real_op_single_refresh_and_external_edit () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.write_text (repo, "tracked.txt", "initial\n");
        rb.commit_file (repo, "tracked.txt", "initial\n", "Base tracked");

        var repo_file = GLib.File.new_for_path (repo);
        var backend = new CliBackend ();
        var queue = new JobQueue ();
        var mgr = make_manager (backend, queue);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (repo_file, null, (o, r) => {
                try { session = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        sync_initial (session);

        // Make a clean edit on disk and let watcher deliver it.
        rb.write_text (repo, "tracked.txt", "modified-1\n");
        assert (WatchHelpers.wait_until (() => status_has_path (session.status, "tracked.txt"), 2000));
        WatchHelpers.settle (350);

        // 1. Real RepositoryOperations write (stage + commit) with watcher ON causes ONE refresh each.
        int refreshes = 0;
        int refreshes_at_done = -1;
        ulong ref_id = session.refreshed.connect (() => { refreshes++; });

        var paths = new Gee.ArrayList<string> ();
        paths.add ("tracked.txt");
        TestAsync.run ((done) => {
            session.operations.stage.begin (paths, (o, r) => {
                var res = session.operations.stage.end (r);
                assert (res.ok);
                refreshes_at_done = refreshes;
                done ();
            });
        });
        // The operation refreshes exactly once, before it completes (resume delivers the job's scope).
        assert (refreshes_at_done == 1);
        // GLib's inotify backend can deliver the operation's own .git events ~100 ms late under
        // load; they arrive after resume and cause at most one extra debounced watcher refresh.
        // Suppressing them would also drop external git commands run right after the operation.
        WatchHelpers.settle (350);
        assert (refreshes <= 2);

        refreshes = 0;
        refreshes_at_done = -1;
        var req = new CommitRequest () { message = "Real watcher commit" };
        TestAsync.run ((done) => {
            session.operations.commit.begin (req, (o, r) => {
                var res = session.operations.commit.end (r);
                assert (res.ok);
                refreshes_at_done = refreshes;
                done ();
            });
        });
        assert (refreshes_at_done == 1);
        WatchHelpers.settle (350);
        assert (refreshes <= 2);
        assert (session.head != null);
        session.disconnect (ref_id);

        // 2. Concurrent external change made during an active write operation arrives once it finishes.
        refreshes = 0;
        ulong ref_id2 = session.refreshed.connect (() => { refreshes++; });

        var slow_write = new SuspendedWriteJob (session.repo_key, repo_file);
        queue.submit (slow_write, session);
        WatchHelpers.settle (100);
        assert (slow_write.state == JobState.RUNNING);
        // External editor touches a new file in the repository while the write job is running.
        rb.write_text (repo, "external_concurrent.txt", "from-terminal\n");
        // While suspended, watcher stays quiet.
        WatchHelpers.settle (100);
        assert (refreshes == 0);

        // After the write job finishes, resume + external change deliver the update.
        assert (WatchHelpers.wait_until (() => {
            return slow_write.state == JobState.COMPLETED
                && refreshes >= 1
                && status_has_path (session.status, "written_during_job.txt")
                && status_has_path (session.status, "external_concurrent.txt");
        }, 3000));
        WatchHelpers.settle (350);
        assert (refreshes <= 2);

        session.disconnect (ref_id2);
        mgr.close_all ();
        rb.cleanup ();
    }

    private static void test_watcher_tree_event_filter_and_fs_types () {
        // Windows recursive watch: a change counts only when its directory is watched.
        var watched = new Gee.HashSet<string> ();
        watched.add ("");
        watched.add ("src");
        watched.add ("src/ui");
        GLib.FileMonitorEvent ev;
        assert (DirectoryTreeMonitor.classify_tree_event ("README.md", 3, watched, out ev));
        assert (ev == GLib.FileMonitorEvent.CHANGED);
        assert (DirectoryTreeMonitor.classify_tree_event ("src/ui/new.vala", 1, watched, out ev));
        assert (ev == GLib.FileMonitorEvent.CREATED);
        assert (DirectoryTreeMonitor.classify_tree_event ("src/old.vala", 2, watched, out ev));
        assert (ev == GLib.FileMonitorEvent.DELETED);
        assert (DirectoryTreeMonitor.classify_tree_event ("src/a.vala", 4, watched, out ev));
        assert (ev == GLib.FileMonitorEvent.DELETED);
        assert (DirectoryTreeMonitor.classify_tree_event ("src/b.vala", 5, watched, out ev));
        assert (ev == GLib.FileMonitorEvent.CREATED);
        // A new directory in a watched one counts (it then gets added); ignored trees don't.
        assert (DirectoryTreeMonitor.classify_tree_event ("src/newdir", 1, watched, out ev));
        assert (!DirectoryTreeMonitor.classify_tree_event ("node_modules/x/index.js", 3, watched, out ev));
        assert (!DirectoryTreeMonitor.classify_tree_event ("src/ui/gen/out.c", 3, watched, out ev));
        assert (!DirectoryTreeMonitor.classify_tree_event ("", 3, watched, out ev));

        // "remote" is what Windows reports for network drives and UNC shares.
        assert (DirectoryTreeMonitor.is_network_fs_type ("remote"));
        assert (DirectoryTreeMonitor.is_network_fs_type ("cifs"));
        assert (!DirectoryTreeMonitor.is_network_fs_type ("ntfs"));
        assert (!DirectoryTreeMonitor.is_network_fs_type ("ext4"));
        assert (!DirectoryTreeMonitor.is_network_fs_type (null));
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/watcher/file_events_and_ignore", test_watcher_file_events_and_ignore);
        Test.add_func ("/services/watcher/tree_event_filter_and_fs_types", test_watcher_tree_event_filter_and_fs_types);
        Test.add_func ("/services/watcher/git_cli_refs_stash_conflict", test_watcher_git_cli_refs_stash_conflict);
        Test.add_func ("/services/watcher/linked_worktree_shared_refs", test_watcher_linked_worktree_shared_refs);
        Test.add_func ("/services/watcher/budget_fallback_and_suspend_resume", test_watcher_budget_fallback_and_suspend_resume);
        Test.add_func ("/services/watcher/real_op_single_refresh_and_external_edit", test_watcher_real_op_single_refresh_and_external_edit);
        return Test.run ();
    }
}
