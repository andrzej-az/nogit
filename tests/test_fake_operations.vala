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

    private class FakeAuthorLogSink : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();
        public void commits (Gee.List<Commit> batch) { items.add_all (batch); }
    }

    private static void test_fake_commit_amend_only_and_read_git_file () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        fake.primary_state.git_files.set ("MERGE_MSG", "Merge branch 'topic'\n");
        string? merge_msg = null;
        TestAsync.run ((done) => {
            fake.read_git_file.begin (info, "MERGE_MSG", null, (o, r) => {
                try { merge_msg = fake.read_git_file.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (merge_msg == "Merge branch 'topic'\n");

        // Commit only propulsion.html while already staged files stay staged
        fake.primary_state.worktree_files.set ("extra_untracked.txt", new GLib.Bytes ("u\n".data));
        var only = new Gee.ArrayList<string> ();
        only.add ("extra_untracked.txt");
        Oid? c1 = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Fake commit café",
                sign_off = true,
                only_paths = only
            };
            fake.commit.begin (info, req, null, (o, r) => {
                try { c1 = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c1 != null);
        assert (fake.primary_state.git_files.get ("MERGE_MSG") == null);
        assert (Oid.equal (fake.primary_state.head.oid, c1));

        // Sign-off + author log filter
        CommitDetails? det1 = null;
        TestAsync.run ((done) => {
            fake.commit_details.begin (info, c1, null, (o, r) => {
                try { det1 = fake.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (det1 != null && "Signed-off-by: Stuart Corrans" in det1.message);

        // Amend with custom author, then amend keeping author
        Oid? c2 = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Amended by override",
                amend = true,
                author = "Override User <override@example.com>"
            };
            fake.commit.begin (info, req, null, (o, r) => {
                try { c2 = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid? c3 = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Amended keep author",
                amend = true
            };
            fake.commit.begin (info, req, null, (o, r) => {
                try { c3 = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c2 != null && c3 != null && c2.hex != c3.hex);
        var sink = new FakeAuthorLogSink ();
        TestAsync.run ((done) => {
            var q = new LogQuery ();
            q.author = "override@example.com";
            fake.log.begin (info, q, sink, null, (o, r) => {
                try { fake.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sink.items.size == 1);
        assert (sink.items.get (0).subject == "Amended keep author");
        assert (sink.items.get (0).author.name == "Override User");
    }

    /* Review fixes (5.4): a staged partial commit and a message-only amend, like real git. */
    private static void test_fake_commit_index_paths_and_message_only_amend () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.index_files.set ("pick.txt", new GLib.Bytes ("staged\n".data));
        st.worktree_files.set ("pick.txt", new GLib.Bytes ("worktree\n".data));
        st.index_files.set ("stay.txt", new GLib.Bytes ("stay\n".data));
        st.worktree_files.set ("stay.txt", new GLib.Bytes ("stay\n".data));
        st.rebuild_status ();

        var idx = new Gee.ArrayList<string> ();
        idx.add ("pick.txt");
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "pick", index_paths = idx }, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert ((string) st.head_files.get ("pick.txt").get_data () == "staged\n");
        assert (!st.head_files.has_key ("stay.txt"));
        assert (st.index_files.has_key ("stay.txt"));

        Oid? before = st.head.oid;
        TestAsync.run ((done) => {
            var req = new CommitRequest () { message = "pick, reworded", amend = true, only_paths = new Gee.ArrayList<string> () };
            fake.commit.begin (info, req, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (!Oid.equal (st.head.oid, before));
        assert (!st.head_files.has_key ("stay.txt"));   // still only staged, not swept in
        assert (st.index_files.has_key ("stay.txt"));
    }

    private static void test_fake_write_index_entry_preserves_mode_and_clears_conflict () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.file_modes.set ("scripts/launch.sh", "100755");
        st.head_files.set ("scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho old\n".data));
        st.index_files.set ("scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho old\n".data));
        st.worktree_files.set ("scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho wt\n".data));
        st.rebuild_status ();

        TestAsync.run ((done) => {
            fake.write_index_entry.begin (info, "scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho idx\n".data), null, null, (o, r) => {
                try { fake.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.index_files.get ("scripts/launch.sh").compare (new GLib.Bytes ("#!/bin/sh\necho idx\n".data)) == 0);
        assert (st.file_modes.get ("scripts/launch.sh") == "100755");

        Gee.List<FileDiff>? diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = DiffKind.INDEX_VS_HEAD;
            spec.paths.add ("scripts/launch.sh");
            fake.diff.begin (info, spec, null, (o, r) => {
                try { diffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (diffs != null && diffs.size == 1 && diffs.get (0).hunks.size == 1);

        // Lost-update guard: writing with stale expected_oid throws CONFLICT and preserves new content
        string? cur_oid = null;
        TestAsync.run ((done) => {
            fake.index_entry_oid.begin (info, "scripts/launch.sh", null, (o, r) => {
                try { cur_oid = fake.index_entry_oid.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cur_oid != null);
        TestAsync.run ((done) => {
            fake.write_index_entry.begin (info, "scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho concurrent\n".data), null, null, (o, r) => {
                try { fake.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? conflict_err = null;
        TestAsync.run ((done) => {
            fake.write_index_entry.begin (info, "scripts/launch.sh", new GLib.Bytes ("#!/bin/sh\necho stale\n".data), cur_oid, null, (o, r) => {
                try { fake.write_index_entry.end (r); } catch (GLib.Error e) { conflict_err = e; }
                done ();
            });
        });
        assert (conflict_err != null && conflict_err is GitError.CONFLICT);
        assert (st.index_files.get ("scripts/launch.sh").compare (new GLib.Bytes ("#!/bin/sh\necho concurrent\n".data)) == 0);

        // Resolving README.md conflict via write_index_entry clears conflict_by_path
        TestAsync.run ((done) => {
            fake.write_index_entry.begin (info, "README.md", new GLib.Bytes ("resolved\n".data), null, null, (o, r) => {
                try { fake.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (!st.conflict_by_path.has_key ("README.md"));
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/fake_ops/refresh_index_and_state", test_fake_operations_refresh_index_and_state);
        Test.add_func ("/fake_ops/stage_unstage_discard", test_fake_stage_unstage_discard);
        Test.add_func ("/fake_ops/apply_patch_stage_unstage_revert", test_fake_apply_patch_stage_unstage_revert);
        Test.add_func ("/fake_ops/commit_amend_only_and_read_git_file", test_fake_commit_amend_only_and_read_git_file);
        Test.add_func ("/fake_ops/commit_index_paths_and_message_only_amend", test_fake_commit_index_paths_and_message_only_amend);
        Test.add_func ("/fake_ops/write_index_entry_mode_and_conflict", test_fake_write_index_entry_preserves_mode_and_clears_conflict);

        return Test.run ();
    }
}
