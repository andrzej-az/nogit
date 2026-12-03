using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGitTests {

    private static RepoInfo open_fake (GitBackend backend, string path = "/demo/cache-test") {
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            backend.open.begin (GLib.File.new_for_path (path), null, (o, r) => {
                try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return info;
    }

    private static void test_cached_backend_hits_and_bypass () {
        var inner = new FakeGitBackend ();
        var cached = new CachedGitBackend (inner);
        var info = open_fake (cached);
        string oid_hex = inner.sample.commits.get (0).oid.hex;
        var oid = Oid.parse (oid_hex);

        // commit_details caches on hit.
        TestAsync.run ((done) => {
            cached.commit_details.begin (info, oid, null, (o, r) => {
                try { cached.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            cached.commit_details.begin (info, oid, null, (o, r) => {
                try { cached.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inner.commit_details_calls == 1);

        // Diff COMMIT caches, WORKTREE_VS_INDEX bypasses.
        var spec_commit = new DiffSpec ();
        spec_commit.kind = DiffKind.COMMIT;
        spec_commit.oid_a = oid;
        TestAsync.run ((done) => {
            cached.diff.begin (info, spec_commit, null, (o, r) => {
                try { cached.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            cached.diff.begin (info, spec_commit, null, (o, r) => {
                try { cached.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inner.diff_calls == 1);

        var spec_wt = new DiffSpec ();
        spec_wt.kind = DiffKind.WORKTREE_VS_INDEX;
        TestAsync.run ((done) => {
            cached.diff.begin (info, spec_wt, null, (o, r) => {
                try { cached.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            cached.diff.begin (info, spec_wt, null, (o, r) => {
                try { cached.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inner.diff_calls == 3);

        // Blame with full OID caches; symbolic ref bypasses.
        var b_oid = new BlameQuery ("src/main.vala");
        b_oid.revision = oid_hex;
        var b_ref = new BlameQuery ("src/main.vala");
        b_ref.revision = "HEAD";
        for (int i = 0; i < 2; i++) {
            TestAsync.run ((done) => {
                cached.blame.begin (info, b_oid, null, (o, r) => {
                    try { cached.blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                cached.blame.begin (info, b_ref, null, (o, r) => {
                    try { cached.blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
        }
        assert (inner.blame_calls == 3);

        // close() evicts cached entries for this repo.
        assert (cached.cache_count > 0);
        cached.close (info);
        assert (cached.cache_count == 0);
        assert (inner.close_calls == 1);
    }

    private static void test_cached_backend_inflight_and_error_skip () {
        var inner = new FakeGitBackend ();
        inner.set_delay ("commit_details", 40);
        var cached = new CachedGitBackend (inner);
        var info = open_fake (cached);
        var oid = inner.sample.commits.get (1).oid;

        // Two concurrent identical calls share one inner call.
        int done_count = 0;
        CommitDetails? d1 = null;
        CommitDetails? d2 = null;
        cached.commit_details.begin (info, oid, null, (o, r) => {
            try { d1 = cached.commit_details.end (r); } catch (GLib.Error e) { error (e.message); }
            done_count++;
        });
        cached.commit_details.begin (info, oid, null, (o, r) => {
            try { d2 = cached.commit_details.end (r); } catch (GLib.Error e) { error (e.message); }
            done_count++;
        });
        assert (WatchHelpers.wait_until (() => done_count == 2, 2000));
        assert (d1 != null && d2 != null);
        assert (inner.commit_details_calls == 1);

        // Errors are never cached.
        var oid3 = inner.sample.commits.get (2).oid;
        inner.fail_next (new GitError.FAILED ("transient"), "commit_details");
        bool saw_err = false;
        TestAsync.run ((done) => {
            cached.commit_details.begin (info, oid3, null, (o, r) => {
                try {
                    cached.commit_details.end (r);
                } catch (GLib.Error e) {
                    saw_err = true;
                }
                done ();
            });
        });
        assert (saw_err);
        TestAsync.run ((done) => {
            cached.commit_details.begin (info, oid3, null, (o, r) => {
                try { cached.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inner.commit_details_calls == 3);
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/cache/hits_and_bypass", test_cached_backend_hits_and_bypass);
        Test.add_func ("/services/cache/inflight_and_error_skip", test_cached_backend_inflight_and_error_skip);
        return Test.run ();
    }
}
