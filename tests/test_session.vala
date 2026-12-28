using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGitTests {

    private static void test_refresh_scope_git_path_mapping () {
        assert (RefreshScope.for_git_path ("index.lock") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("refs/heads/main.lock") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("objects/ab/cdef") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("logs/HEAD") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("logs/refs/heads/main") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("worktrees") == RefreshScope.REFS);
        assert (RefreshScope.for_git_path ("worktrees/feature-x") == RefreshScope.REFS);
        assert (RefreshScope.for_git_path ("worktrees/feature-x/HEAD") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("worktrees/feature-x/index") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("hooks/pre-commit") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("info/exclude") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("COMMIT_EDITMSG") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("gc.log") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("fsmonitor--daemon/cookies") == RefreshScope.NONE);

        assert (RefreshScope.for_git_path ("HEAD") == (RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("./HEAD") == (RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("index") == RefreshScope.STATUS);
        assert (RefreshScope.for_git_path ("refs/stash") == (RefreshScope.STASHES | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("logs/refs/stash") == (RefreshScope.STASHES | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("refs/heads/main") == (RefreshScope.HEAD | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("packed-refs") == (RefreshScope.HEAD | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("FETCH_HEAD") == (RefreshScope.HEAD | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("ORIG_HEAD") == (RefreshScope.HEAD | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("MERGE_HEAD") == (RefreshScope.STATE | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("CHERRY_PICK_HEAD") == (RefreshScope.STATE | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("BISECT_LOG") == (RefreshScope.STATE | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("rebase-merge/git-rebase-todo") == (RefreshScope.STATE | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("config") == (RefreshScope.CONFIG | RefreshScope.REFS));
        assert (RefreshScope.for_git_path ("config.worktree") == (RefreshScope.CONFIG | RefreshScope.REFS));

        // Submodule gitdirs under .git/modules/<name>/
        assert (RefreshScope.for_git_path ("modules/libs/ui/HEAD") == RefreshScope.SUBMODULES);
        assert (RefreshScope.for_git_path ("modules/libs/ui/index") == (RefreshScope.SUBMODULES | RefreshScope.STATUS));
        assert (RefreshScope.for_git_path ("modules/libs/ui/refs/heads/main") == RefreshScope.SUBMODULES);
        assert (RefreshScope.for_git_path ("modules/libs/ui/packed-refs") == RefreshScope.SUBMODULES);
        assert (RefreshScope.for_git_path ("modules/libs/core/modules/third-party/HEAD") == RefreshScope.SUBMODULES);
        assert (RefreshScope.for_git_path ("modules/libs/ui/objects/ab/cdef") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("modules/libs/ui/logs/HEAD") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("modules/libs/ui/logs/refs/heads/main") == RefreshScope.NONE);
        assert (RefreshScope.for_git_path ("modules/libs/ui/hooks/pre-commit") == RefreshScope.NONE);
    }

    private static void test_session_selective_signals_and_coalescing () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/session-test"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var queue = new JobQueue (4);
        var session = new RepositorySession (info, fake, queue);

        int head_sigs = 0, state_sigs = 0, refs_sigs = 0, status_sigs = 0, stashes_sigs = 0, config_sigs = 0;
        int refreshed_sigs = 0;
        session.head_changed.connect (() => { head_sigs++; });
        session.state_changed.connect (() => { state_sigs++; });
        session.refs_changed.connect (() => { refs_sigs++; });
        session.status_changed.connect (() => { status_sigs++; });
        session.stashes_changed.connect (() => { stashes_sigs++; });
        session.config_changed.connect (() => { config_sigs++; });
        session.refreshed.connect (() => { refreshed_sigs++; });

        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        assert (refreshed_sigs == 1);
        assert (head_sigs == 1 && state_sigs == 1 && refs_sigs == 1);
        assert (status_sigs == 1 && stashes_sigs == 1 && config_sigs == 1);

        // No-op refresh: snapshots equal, so zero *_changed signals fire.
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        assert (refreshed_sigs == 2);
        assert (head_sigs == 1 && status_sigs == 1 && config_sigs == 1);

        // Mutate only status: only status_changed should increment.
        var next_entries = new Gee.ArrayList<StatusEntry> ();
        foreach (var e in fake.current_status.entries) {
            next_entries.add (e);
        }
        next_entries.add (new StatusEntry ("added_file.txt", null,
            FileStatus.UNTRACKED, FileStatus.UNTRACKED));
        fake.current_status = new StatusSnapshot (fake.current_status.branch, next_entries);

        fake.reset_counts ();
        // Multiple rapid coalesced requests while idle should run 1 batch.
        session.request_refresh (RefreshScope.STATUS);
        session.request_refresh (RefreshScope.HEAD);
        session.request_refresh (RefreshScope.STATUS);
        assert (WatchHelpers.wait_until (() => refreshed_sigs == 3, 2000));
        assert (status_sigs == 2);
        assert (head_sigs == 1);
        assert (fake.status_calls == 1);
        assert (fake.head_calls == 1);
    }

    private static void test_session_broken_on_not_a_repository () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/broken"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var session = new RepositorySession (info, fake, null);
        bool saw_broken = false;
        session.session_broken.connect (() => { saw_broken = true; });

        fake.fail_next (new GitError.NOT_A_REPOSITORY ("gone"), "state");
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATE, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        assert (saw_broken);
        assert (session.broken);
    }

    private static void test_session_manager_refcount_grace_and_close () {
        var fake = new FakeGitBackend ();
        fake.set_delay ("open", 30);
        var queue = new JobQueue (4);
        var mgr = new SessionManager (fake, queue, null, 120, false);

        var dir = GLib.File.new_for_path ("/demo/shared-repo");
        RepositorySession? s1 = null;
        RepositorySession? s2 = null;

        // Concurrent acquires share one open call and return the same instance.
        int completed = 0;
        mgr.acquire.begin (dir, null, (o, r) => {
            try { s1 = mgr.acquire.end (r); } catch (GLib.Error e) { error (e.message); }
            completed++;
        });
        mgr.acquire.begin (dir, null, (o, r) => {
            try { s2 = mgr.acquire.end (r); } catch (GLib.Error e) { error (e.message); }
            completed++;
        });

        assert (WatchHelpers.wait_until (() => completed == 2, 2000));
        assert (s1 != null && s1 == s2);
        assert (fake.open_calls == 1);
        assert (mgr.sessions.get_n_items () == 1);
        assert (mgr.lookup (s1.repo_key) == s1);

        // Release first ref: session remains alive.
        mgr.release (s1);
        WatchHelpers.settle (160);
        assert (!s1.closed);
        assert (fake.close_calls == 0);

        // Release second ref: stays alive briefly inside grace period, then closes.
        mgr.release (s2);
        WatchHelpers.settle (40);
        assert (!s1.closed);

        // Re-acquire cancels grace period.
        RepositorySession? s3 = null;
        TestAsync.run ((done) => {
            mgr.acquire.begin (dir, null, (o, r) => {
                try { s3 = mgr.acquire.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (s3 == s1);
        WatchHelpers.settle (160);
        assert (!s1.closed);
        assert (fake.close_calls == 0);

        // Release last ref and wait past grace period.
        mgr.release (s3);
        assert (WatchHelpers.wait_until (() => s1.closed && fake.close_calls == 1, 2000));
        assert (mgr.sessions.get_n_items () == 0);

        mgr.close_all ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/session/refresh_scope_git_path", test_refresh_scope_git_path_mapping);
        Test.add_func ("/services/session/selective_signals_and_coalescing", test_session_selective_signals_and_coalescing);
        Test.add_func ("/services/session/broken_on_not_a_repository", test_session_broken_on_not_a_repository);
        Test.add_func ("/services/session/manager_refcount_grace_and_close", test_session_manager_refcount_grace_and_close);
        return Test.run ();
    }
}
