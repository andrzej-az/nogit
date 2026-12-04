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

    private static void test_fake_stage_unstage_discard () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        string path = "console/web/templates/propulsion.html";
        var one = new Gee.ArrayList<string> ();
        one.add (path);

        // Stage propulsion.html -> moves to staged and disappears from WORKTREE_VS_INDEX diff
        TestAsync.run ((done) => {
            fake.stage.begin (info, one, null, (o, r) => {
                try { fake.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        StatusSnapshot? snap = null;
        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        bool found_staged = false;
        foreach (var e in snap.entries) {
            if (e.path == path) {
                assert (e.index_status == FileStatus.MODIFIED);
                assert (e.worktree_status == FileStatus.UNMODIFIED);
                found_staged = true;
            }
        }
        assert (found_staged);

        Gee.List<FileDiff>? wt_diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.WORKTREE_VS_INDEX;
            spec.paths.add (path);
            fake.diff.begin (info, spec, null, (o, r) => {
                try { wt_diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (wt_diffs.size == 0);

        Gee.List<FileDiff>? idx_diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.INDEX_VS_HEAD;
            spec.paths.add (path);
            fake.diff.begin (info, spec, null, (o, r) => {
                try { idx_diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (idx_diffs.size == 1);

        // Unstage propulsion.html -> returns to unstaged
        TestAsync.run ((done) => {
            fake.unstage.begin (info, one, null, (o, r) => {
                try { fake.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var e in snap.entries) {
            if (e.path == path) {
                assert (e.index_status == FileStatus.UNMODIFIED);
                assert (e.worktree_status == FileStatus.MODIFIED);
            }
        }

        // Stage an untracked file and discard with include_staged: true -> returns it in left_untracked
        var untracked = new Gee.ArrayList<string> ();
        untracked.add ("docs/ground-station-notes.md");
        TestAsync.run ((done) => {
            fake.stage.begin (info, untracked, null, (o, r) => {
                try { fake.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Gee.List<string>? left = null;
        TestAsync.run ((done) => {
            fake.discard.begin (info, untracked, true, null, (o, r) => {
                try { left = fake.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (left != null && left.size == 1 && left.get (0) == "docs/ground-station-notes.md");

        // Discard tracked unstaged change -> disappears from status
        var tracked = new Gee.ArrayList<string> ();
        tracked.add ("console/docs/console.md");
        TestAsync.run ((done) => {
            fake.discard.begin (info, tracked, false, null, (o, r) => {
                try { fake.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var e in snap.entries) {
            assert (e.path != "console/docs/console.md");
        }
    }

    private static void test_fake_apply_patch_stage_unstage_revert () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        string path = "console/web/templates/propulsion.html";
        Gee.List<FileDiff>? wt_diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.WORKTREE_VS_INDEX;
            spec.paths.add (path);
            spec.context_lines = 1000000;
            fake.diff.begin (info, spec, null, (o, r) => {
                try { wt_diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (wt_diffs != null && wt_diffs.size == 1);
        var fd = wt_diffs.get (0);
        // Stage only the first changed pair (-/+ in first hunk region)
        var first_pair = LineRef.new_set ();
        var h = fd.hunks.get (0);
        for (int i = 0; i < h.lines.size && first_pair.size < 2; i++) {
            var k = h.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                first_pair.add (new LineRef (0, i));
            }
        }
        assert (first_pair.size == 2);

        GLib.Bytes patch;
        try {
            patch = PatchBuilder.for_lines (fd, first_pair, PatchDirection.STAGE);
        } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            fake.apply_patch.begin (info, patch, ApplyTarget.INDEX, false, null, (o, r) => {
                try { fake.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Path now has BOTH staged and unstaged changes
        StatusSnapshot? snap = null;
        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        bool saw_both = false;
        foreach (var e in snap.entries) {
            if (e.path == path) {
                assert (e.index_status == FileStatus.MODIFIED);
                assert (e.worktree_status == FileStatus.MODIFIED);
                saw_both = true;
            }
        }
        assert (saw_both);

        // Unstage the staged part back out -> only unstaged remains
        Gee.List<FileDiff>? idx_diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.INDEX_VS_HEAD;
            spec.paths.add (path);
            spec.context_lines = 1000000;
            fake.diff.begin (info, spec, null, (o, r) => {
                try { idx_diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (idx_diffs != null && idx_diffs.size == 1);
        var unstage_sel = LineRef.new_set ();
        var ih = idx_diffs.get (0).hunks.get (0);
        for (int i = 0; i < ih.lines.size; i++) {
            var k = ih.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                unstage_sel.add (new LineRef (0, i));
            }
        }
        GLib.Bytes un_patch;
        try {
            un_patch = PatchBuilder.for_lines (idx_diffs.get (0), unstage_sel, PatchDirection.UNSTAGE);
        } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            fake.apply_patch.begin (info, un_patch, ApplyTarget.INDEX, true, null, (o, r) => {
                try { fake.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var e in snap.entries) {
            if (e.path == path) {
                assert (e.index_status == FileStatus.UNMODIFIED);
                assert (e.worktree_status == FileStatus.MODIFIED);
            }
        }

        // Revert all unstaged changes -> file disappears from status
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.WORKTREE_VS_INDEX;
            spec.paths.add (path);
            spec.context_lines = 1000000;
            fake.diff.begin (info, spec, null, (o, r) => {
                try { wt_diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var rev_sel = LineRef.new_set ();
        var wh = wt_diffs.get (0).hunks.get (0);
        for (int i = 0; i < wh.lines.size; i++) {
            var k = wh.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                rev_sel.add (new LineRef (0, i));
            }
        }
        GLib.Bytes rev_patch;
        try {
            rev_patch = PatchBuilder.for_lines (wt_diffs.get (0), rev_sel, PatchDirection.REVERT);
        } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            fake.apply_patch.begin (info, rev_patch, ApplyTarget.WORKTREE, true, null, (o, r) => {
                try { fake.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = fake.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var e in snap.entries) {
            assert (e.path != path);
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/fake_ops/refresh_index_and_state", test_fake_operations_refresh_index_and_state);
        Test.add_func ("/fake_ops/stage_unstage_discard", test_fake_stage_unstage_discard);
        Test.add_func ("/fake_ops/apply_patch_stage_unstage_revert", test_fake_apply_patch_stage_unstage_revert);

        return Test.run ();
    }
}
