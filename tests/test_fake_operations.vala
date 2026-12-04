using NoGit.Core;
using NoGit.Git;
using NoGit.Fixtures;

namespace NoGitTests {

    private static void test_fake_operations_refresh_index_and_state () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (info != null);
        assert (fake.primary_state.worktree_files.has_key ("console/web/templates/propulsion.html"));

        // No-op write succeeds and increments counter.
        TestAsync.run ((done) => {
            fake.refresh_index.begin (info, null, (o, r) => {
                try { fake.refresh_index.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (fake.refresh_index_calls == 1);

        // fail_next propagates GitError on write operations too.
        fake.fail_next (new GitError.INDEX_LOCKED ("index.lock exists"), "refresh_index");
        TestAsync.run ((done) => {
            fake.refresh_index.begin (info, null, (o, r) => {
                try {
                    fake.refresh_index.end (r);
                    error ("Expected INDEX_LOCKED");
                } catch (GLib.Error e) {
                    assert (e is GitError.INDEX_LOCKED);
                    done ();
                }
            });
        });
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/fake_ops/refresh_index_and_state", test_fake_operations_refresh_index_and_state);

        return Test.run ();
    }
}
