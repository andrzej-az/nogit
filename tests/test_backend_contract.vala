using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static void contract_branches (BackendHarness h) {
        var unborn = ContractHelpers.create_repo (h, "main");
        GLib.Error? err = null;
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (unborn, "no-chk", "", false, null, (o, r) => {
                try { h.ops.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FOUND);

        TestAsync.run ((done) => {
            h.ops.create_branch.begin (unborn, "feature/first", "", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var uh = ContractHelpers.head_of (h, unborn);
        assert (uh.unborn && uh.branch == "feature/first");

        var repo = ContractHelpers.create_repo (h, "main");
        Oid c1 = ContractHelpers.commit_file (h, repo, "file.txt", "base\n", "c1 base");
        Oid c2 = ContractHelpers.commit_file (h, repo, "file.txt", "second\n", "c2 second");

        // 1. Create branch at c1 without checkout; duplicate and invalid names fail
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "at-c1", c1.hex, false, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var head = ContractHelpers.head_of (h, repo);
        assert (head.branch == "main" && !head.detached && Oid.equal (head.oid, c2));
        var refs = ContractHelpers.refs_of (h, repo);
        var at_c1 = ContractHelpers.find_ref (refs, "refs/heads/at-c1");
        assert (at_c1 != null && Oid.equal (at_c1.peeled, c1));

        err = null;
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "at-c1", "HEAD", false, null, (o, r) => {
                try { h.ops.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.BRANCH_EXISTS);

        err = null;
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "bad..name", "HEAD", false, null, (o, r) => {
                try { h.ops.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.INVALID_REF_NAME);

        // 2. Switch local & rename (including nested branch name)
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("at-c1"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (head.branch == "at-c1" && !head.detached && Oid.equal (head.oid, c1));

        TestAsync.run ((done) => {
            h.ops.rename_branch.begin (repo, "at-c1", "at-c1/sub", null, (o, r) => {
                try { h.ops.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (head.branch == "at-c1/sub");
        var names = ContractHelpers.ref_names (ContractHelpers.refs_of (h, repo));
        assert (!names.contains ("refs/heads/at-c1") && names.contains ("refs/heads/at-c1/sub"));

        TestAsync.run ((done) => {
            h.ops.rename_branch.begin (repo, "at-c1/sub", "renamed-c1", null, (o, r) => {
                try { h.ops.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (head.branch == "renamed-c1");

        // 3. Unmerged delete refuses with NOT_FULLY_MERGED then force deletes; merged delete succeeds
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "unmerged-topic", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "topic.txt", "topic\n", "topic commit");

        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        err = null;
        TestAsync.run ((done) => {
            h.ops.delete_branch.begin (repo, "unmerged-topic", false, null, (o, r) => {
                try { h.ops.delete_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FULLY_MERGED);

        TestAsync.run ((done) => {
            h.ops.delete_branch.begin (repo, "unmerged-topic", true, null, (o, r) => {
                try { h.ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.delete_branch.begin (repo, "renamed-c1", false, null, (o, r) => {
                try { h.ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        names = ContractHelpers.ref_names (ContractHelpers.refs_of (h, repo));
        assert (!names.contains ("refs/heads/unmerged-topic") && !names.contains ("refs/heads/renamed-c1"));

        // 4. Detached HEAD checkout & return to main
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.detached (c1), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (head.detached && Oid.equal (head.oid, c1));

        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (!head.detached && head.branch == "main");

        // 5. Dirty tracked file differing across branches triggers WOULD_OVERWRITE, stash_push clears it
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "feature/ovw", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "dirty_switch.txt", "v2\n", "add dirty_switch");
        h.write_file (repo, "dirty_switch.txt", "unsaved edit\n");

        err = null;
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.WOULD_OVERWRITE);
        assert (ErrorMapper.parse_would_overwrite_paths (err.message).contains ("dirty_switch.txt"));

        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "Before switch", false, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        head = ContractHelpers.head_of (h, repo);
        assert (head.branch == "main" && !head.detached);
    }

    [CCode (has_target = false)]
    private delegate void ContractScenario (BackendHarness h);

    private static void run_cli (ContractScenario scenario) {
        var h = new CliHarness ();
        try {
            scenario (h);
        } finally {
            h.cleanup ();
        }
    }

    private static void run_fake (ContractScenario scenario) {
        var h = new FakeHarness ();
        try {
            scenario (h);
        } finally {
            h.cleanup ();
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/contract/cli/branches", () => run_cli (contract_branches));
        Test.add_func ("/contract/fake/branches", () => run_fake (contract_branches));

        return Test.run ();
    }
}
