using NoGit.Core;
using NoGit.Git;
using NoGit.Fixtures;

namespace NoGitTests {

    private static void test_fake_stage8_worktree_and_global_config () {
        var fake = new FakeGitBackend ();
        var info = fake.primary_state.info;

        var wt_path = File.new_for_path ("/demo/worktrees/wt-agent");
        TestAsync.run ((done) => {
            fake.worktree_add.begin (info, wt_path, "nogit/agent/fake-1", null, true, null, (o, r) => {
                try { fake.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        fake.primary_state.dirty_worktree_paths.add ("/demo/worktrees/wt-agent");
        GLib.Error? dirty_err = null;
        TestAsync.run ((done) => {
            fake.worktree_remove.begin (info, wt_path, false, null, (o, r) => {
                try { fake.worktree_remove.end (r); } catch (GLib.Error e) { dirty_err = e; }
                done ();
            });
        });
        assert (dirty_err is GitError.WORKTREE_DIRTY);

        TestAsync.run ((done) => {
            fake.worktree_remove.begin (info, wt_path, true, null, (o, r) => {
                try { fake.worktree_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        TestAsync.run ((done) => {
            fake.set_global_config.begin ("user.email", "fake@example.com", null, (o, r) => {
                try { fake.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ConfigSnapshot? gcfg = null;
        TestAsync.run ((done) => {
            fake.global_config.begin (null, (o, r) => {
                try { gcfg = fake.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (gcfg != null && gcfg.get_string ("user.email") == "fake@example.com");
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/fake_ops/stage8_worktree_and_global_config",
            test_fake_stage8_worktree_and_global_config);

        return Test.run ();
    }
}
