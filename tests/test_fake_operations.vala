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
        assert (st.head_files.get ("pick.txt").compare (new GLib.Bytes ("staged\n".data)) == 0);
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

    private static void test_fake_branch_operations () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();

        // Create branch + validation/duplicate error
        Oid base_oid = st.head.oid;
        string orig_branch = st.head.branch;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/new-one", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/new-one", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.BRANCH_EXISTS);

        err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "bad..name", "HEAD", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.INVALID_REF_NAME);

        // Switch & rename current branch
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local ("feature/new-one"), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == "feature/new-one");
        TestAsync.run ((done) => {
            fake.rename_branch.begin (info, "feature/new-one", "feature/renamed", null, (o, r) => {
                try { fake.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == "feature/renamed");

        // Commit on feature/renamed, switch back, overwrite check + stash_push, then unmerged delete
        st.worktree_files.set ("dirty_switch.txt", new GLib.Bytes ("v2\n".data));
        st.index_files.set ("dirty_switch.txt", new GLib.Bytes ("v2\n".data));
        st.rebuild_status ();
        Oid? commit_oid = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "Add dirty_switch" }, null, (o, r) => {
                try { commit_oid = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (commit_oid != null);
        // Dirty tracked file that changed between orig_branch and feature/renamed
        st.worktree_files.set ("dirty_switch.txt", new GLib.Bytes ("unsaved edit\n".data));
        st.rebuild_status ();
        err = null;
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.WOULD_OVERWRITE);
        assert (ErrorMapper.parse_would_overwrite_paths (err.message).contains ("dirty_switch.txt"));

        int stashes_before = st.stashes.size;
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "Fake stash", false, false, null, (o, r) => {
                try { fake.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == stashes_before + 1);
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.branch == orig_branch);

        // Unmerged delete fails with NOT_FULLY_MERGED then force deletes
        err = null;
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "feature/renamed", false, null, (o, r) => {
                try { fake.delete_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FULLY_MERGED);
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "feature/renamed", true, null, (o, r) => {
                try { fake.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Switch detached
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.detached (base_oid), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.detached && Oid.equal (st.head.oid, base_oid));

        // delete_branch -d against upstream (mirrors CLI behavior)
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "merged-to-up", orig_branch, true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        st.worktree_files.set ("up_fake.txt", new GLib.Bytes ("u\n".data));
        st.index_files.set ("up_fake.txt", new GLib.Bytes ("u\n".data));
        st.rebuild_status ();
        Oid? up_oid = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "up commit" }, null, (o, r) => {
                try { up_oid = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (up_oid != null);
        st.refs.add (new Ref (
            "refs/remotes/origin/merged-to-up",
            "origin/merged-to-up",
            RefKind.REMOTE_BRANCH,
            up_oid,
            up_oid,
            false,
            null,
            null,
            "origin"
        ));
        for (int i = 0; i < st.refs.size; i++) {
            var rf = st.refs.get (i);
            if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == "merged-to-up") {
                st.refs.set (i, new Ref (
                    rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, rf.is_head,
                    rf.symref_target, new UpstreamTrack ("refs/remotes/origin/merged-to-up", 0, 0, false), rf.remote_name
                ));
                break;
            }
        }
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local (orig_branch), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "merged-to-up", false, null, (o, r) => {
                try { fake.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Merged to HEAD only, upstream not merged -> NOT_FULLY_MERGED
        var orphan_up_oid = st.next_commit_oid ("orphan-upstream");
        var empty_parents = new Gee.ArrayList<Oid?> ();
        st.commits.add (new Commit (
            orphan_up_oid,
            empty_parents,
            new Signature ("Test", "t@example.com", new GLib.DateTime.now_utc ()),
            new Signature ("Test", "t@example.com", new GLib.DateTime.now_utc ()),
            "Orphan upstream"
        ));
        st.refs.add (new Ref (
            "refs/remotes/origin/orphan-up",
            "origin/orphan-up",
            RefKind.REMOTE_BRANCH,
            orphan_up_oid,
            orphan_up_oid,
            false,
            null,
            null,
            "origin"
        ));
        st.refs.add (new Ref (
            "refs/heads/head-only",
            "head-only",
            RefKind.LOCAL_BRANCH,
            base_oid,
            base_oid,
            false,
            null,
            new UpstreamTrack ("refs/remotes/origin/orphan-up", 0, 1, false)
        ));
        err = null;
        TestAsync.run ((done) => {
            fake.delete_branch.begin (info, "head-only", false, null, (o, r) => {
                try { fake.delete_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FULLY_MERGED);

        // Unborn repo create_branch with checkout
        st.head = new HeadInfo ("main", null, false, true);
        st.refs.clear ();
        st.rebuild_status ();
        err = null;
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "no-chk", "", false, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOT_FOUND);
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feature/first", "", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.head.unborn && st.head.branch == "feature/first");
    }

    private static void test_fake_tags_and_stashes () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        Oid head_oid = st.head.oid;

        // 1. Lightweight + annotated tags, invalid/duplicate/delete
        TestAsync.run ((done) => {
            fake.create_tag.begin (info, "v0.1-lw", "HEAD", null, null, (o, r) => {
                try { fake.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.create_tag.begin (info, "v1.0-ann", head_oid.hex, "Annotated msg", null, (o, r) => {
                try { fake.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        bool found_lw = false;
        bool found_ann = false;
        foreach (var rf in st.refs) {
            if (rf.kind == RefKind.TAG && rf.short_name == "v0.1-lw") {
                found_lw = Oid.equal (rf.target, head_oid) && Oid.equal (rf.peeled, head_oid);
            }
            if (rf.kind == RefKind.TAG && rf.short_name == "v1.0-ann") {
                found_ann = !Oid.equal (rf.target, head_oid) && Oid.equal (rf.peeled, head_oid);
            }
        }
        assert (found_lw && found_ann);

        GLib.Error? bad_tag = null;
        TestAsync.run ((done) => {
            fake.create_tag.begin (info, "bad tag", "HEAD", null, null, (o, r) => {
                try { fake.create_tag.end (r); } catch (GLib.Error e) { bad_tag = e; }
                done ();
            });
        });
        assert (bad_tag is GitError.INVALID_REF_NAME);

        TestAsync.run ((done) => {
            fake.delete_tag.begin (info, "v0.1-lw", null, (o, r) => {
                try { fake.delete_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var rf in st.refs) {
            assert (!(rf.kind == RefKind.TAG && rf.short_name == "v0.1-lw"));
        }

        // 2. Stash push empty/untracked-only guard, -u commit_details/diff, apply, pop, drop, collisions & stale oid
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.rebuild_status ();
        GLib.Error? fake_clean_err = null;
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "empty", false, false, null, (o, r) => {
                try { fake.stash_push.end (r); } catch (GLib.Error e) { fake_clean_err = e; }
                done ();
            });
        });
        assert (fake_clean_err is GitError.NOTHING_TO_COMMIT);

        st.worktree_files.set ("stash_untr.txt", new GLib.Bytes ("untracked stash\n".data));
        st.rebuild_status ();
        GLib.Error? fake_untr_only_err = null;
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "untracked only", false, false, null, (o, r) => {
                try { fake.stash_push.end (r); } catch (GLib.Error e) { fake_untr_only_err = e; }
                done ();
            });
        });
        assert (fake_untr_only_err is GitError.NOTHING_TO_COMMIT);
        assert ("Include untracked files" in fake_untr_only_err.message);

        st.worktree_files.set ("stash_mod.txt", new GLib.Bytes ("base\n".data));
        st.index_files.set ("stash_mod.txt", new GLib.Bytes ("base\n".data));
        st.head_files.set ("stash_mod.txt", new GLib.Bytes ("base\n".data));
        st.worktree_files.set ("stash_clean.txt", new GLib.Bytes ("clean-base\n".data));
        st.index_files.set ("stash_clean.txt", new GLib.Bytes ("clean-base\n".data));
        st.head_files.set ("stash_clean.txt", new GLib.Bytes ("clean-base\n".data));
        st.rebuild_status ();
        st.worktree_files.set ("stash_mod.txt", new GLib.Bytes ("stashed-edit\n".data));
        st.worktree_files.set ("stash_clean.txt", new GLib.Bytes ("stashed-clean\n".data));
        st.rebuild_status ();

        int orig_stashes = st.stashes.size;
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "Fake stash test", true, false, null, (o, r) => {
                try { fake.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == orig_stashes + 1);
        assert (!st.worktree_files.has_key ("stash_untr.txt"));

        var stash_oid = st.stashes.get (0).oid;
        CommitDetails? sdet = null;
        TestAsync.run ((done) => {
            fake.commit_details.begin (info, stash_oid, null, (o, r) => {
                try { sdet = fake.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sdet != null && sdet.changes.size >= 3);
        Gee.List<FileDiff>? sdiffs = null;
        TestAsync.run ((done) => {
            fake.diff.begin (info, new DiffSpec () { kind = DiffKind.COMMIT, oid_a = stash_oid }, null, (o, r) => {
                try { sdiffs = fake.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sdiffs != null && sdiffs.size >= 3);

        // Stale entry OID check after pushing a second stash (Finding 2)
        st.worktree_files.set ("stash_mod.txt", new GLib.Bytes ("second-stash\n".data));
        st.rebuild_status ();
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "Second stash", false, false, null, (o, r) => {
                try { fake.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == orig_stashes + 2);
        foreach (int mode in new int[] { 0, 1, 2 }) {
            GLib.Error? fake_stale_err = null;
            TestAsync.run ((done) => {
                if (mode == 2) {
                    fake.stash_drop.begin (info, 0, null, stash_oid, (o, r) => {
                        try { fake.stash_drop.end (r); } catch (GLib.Error e) { fake_stale_err = e; }
                        done ();
                    });
                } else {
                    fake.stash_apply.begin (info, 0, mode == 1, null, stash_oid, (o, r) => {
                        try { fake.stash_apply.end (r); } catch (GLib.Error e) { fake_stale_err = e; }
                        done ();
                    });
                }
            });
            assert (fake_stale_err is GitError.CONFLICT);
        }
        assert (st.stashes.size == orig_stashes + 2);
        TestAsync.run ((done) => {
            fake.stash_drop.begin (info, 0, null, st.stashes.get (0).oid, (o, r) => {
                try { fake.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == orig_stashes + 1);

        TestAsync.run ((done) => {
            fake.stash_apply.begin (info, 0, false, null, stash_oid, (o, r) => {
                try { fake.stash_apply.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == orig_stashes + 1);
        assert (st.worktree_files.get ("stash_untr.txt").compare (new GLib.Bytes ("untracked stash\n".data)) == 0);

        // Untracked collision on clean tracked tree -> applies tracked changes FIRST, throws STASH_UNTRACKED_EXISTS, keeps stash (Finding 4)
        st.worktree_files.set ("stash_mod.txt", st.head_files.get ("stash_mod.txt"));
        st.worktree_files.set ("stash_clean.txt", st.head_files.get ("stash_clean.txt"));
        st.worktree_files.set ("stash_untr.txt", new GLib.Bytes ("existing-untracked\n".data));
        st.rebuild_status ();
        GLib.Error? untr_conf = null;
        TestAsync.run ((done) => {
            fake.stash_apply.begin (info, 0, true, null, stash_oid, (o, r) => {
                try { fake.stash_apply.end (r); } catch (GLib.Error e) { untr_conf = e; }
                done ();
            });
        });
        assert (untr_conf is GitError.STASH_UNTRACKED_EXISTS);
        assert ("stash_untr.txt" in untr_conf.message);
        assert (st.worktree_files.get ("stash_mod.txt").compare (new GLib.Bytes ("stashed-edit\n".data)) == 0);
        assert (st.worktree_files.get ("stash_untr.txt").compare (new GLib.Bytes ("existing-untracked\n".data)) == 0);
        assert (st.stashes.size == orig_stashes + 1);

        // Divergent HEAD -> content STASH_CONFLICT keeps stash, marks conflict AND still applies non-conflicting stash_clean.txt (Finding 4)
        st.worktree_files.unset ("stash_untr.txt");
        st.head_files.set ("stash_mod.txt", new GLib.Bytes ("upstream-edit\n".data));
        st.index_files.set ("stash_mod.txt", new GLib.Bytes ("upstream-edit\n".data));
        st.worktree_files.set ("stash_mod.txt", new GLib.Bytes ("upstream-edit\n".data));
        st.worktree_files.set ("stash_clean.txt", st.head_files.get ("stash_clean.txt"));
        st.rebuild_status ();
        GLib.Error? content_conf = null;
        TestAsync.run ((done) => {
            fake.stash_apply.begin (info, 0, true, null, stash_oid, (o, r) => {
                try { fake.stash_apply.end (r); } catch (GLib.Error e) { content_conf = e; }
                done ();
            });
        });
        assert (content_conf is GitError.STASH_CONFLICT);
        assert (st.stashes.size == orig_stashes + 1);
        assert (st.conflict_by_path.has_key ("stash_mod.txt"));
        assert (st.worktree_files.get ("stash_clean.txt").compare (new GLib.Bytes ("stashed-clean\n".data)) == 0);

        TestAsync.run ((done) => {
            fake.stash_drop.begin (info, 0, null, stash_oid, (o, r) => {
                try { fake.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == orig_stashes);
    }

    private static void test_fake_reset_revert_abort_and_recyclable () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.rebuild_status ();

        Oid c1 = st.head.oid;
        st.worktree_files.set ("f58.txt", new GLib.Bytes ("step2\n".data));
        st.index_files.set ("f58.txt", new GLib.Bytes ("step2\n".data));
        st.rebuild_status ();
        Oid? c2 = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "f58 step2" }, null, (o, r) => {
                try { c2 = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        st.worktree_files.set ("f58.txt", new GLib.Bytes ("step3\n".data));
        st.index_files.set ("f58.txt", new GLib.Bytes ("step3\n".data));
        st.rebuild_status ();
        Oid? c3 = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "f58 step3" }, null, (o, r) => {
                try { c3 = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Soft reset c3 -> c2 keeps c3 change staged
        TestAsync.run ((done) => {
            fake.reset.begin (info, c2, ResetMode.SOFT, null, (o, r) => {
                try { fake.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (st.head.oid, c2));
        assert (st.index_files.get ("f58.txt").compare (new GLib.Bytes ("step3\n".data)) == 0);

        // Mixed reset c2 -> c1 moves HEAD & index to c1, keeps step3 in worktree
        TestAsync.run ((done) => {
            fake.reset.begin (info, c1, ResetMode.MIXED, null, (o, r) => {
                try { fake.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (st.head.oid, c1));
        assert (!st.index_files.has_key ("f58.txt"));
        assert (st.worktree_files.get ("f58.txt").compare (new GLib.Bytes ("step3\n".data)) == 0);

        // Hard reset back to c2 restores f58.txt, then hard reset to c1 clears tracked f58.txt while keeping untracked file
        TestAsync.run ((done) => {
            fake.reset.begin (info, c2, ResetMode.HARD, null, (o, r) => {
                try { fake.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.worktree_files.has_key ("f58.txt"));
        st.worktree_files.set ("untr58.txt", new GLib.Bytes ("keep\n".data));
        st.rebuild_status ();
        TestAsync.run ((done) => {
            fake.reset.begin (info, c1, ResetMode.HARD, null, (o, r) => {
                try { fake.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (!st.worktree_files.has_key ("f58.txt"));
        assert (st.worktree_files.has_key ("untr58.txt"));

        // Live stash must never show up as recyclable
        int stashes_before = st.stashes.size;
        st.worktree_files.set ("stash58.txt", new GLib.Bytes ("live-stash\n".data));
        st.rebuild_status ();
        TestAsync.run ((done) => {
            fake.stash_push.begin (info, "live fake stash", true, false, null, (o, r) => {
                try { fake.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.stashes.size == stashes_before + 1);

        Gee.Set<string>? rec = null;
        TestAsync.run ((done) => {
            fake.recyclable_commits.begin (info, null, (o, r) => {
                try { rec = fake.recyclable_commits.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rec != null && rec.size == 2);
        assert (rec.contains (c2.hex) && rec.contains (c3.hex) && !rec.contains (c1.hex));
        assert (!rec.contains (st.stashes.get (0).oid.hex));

        TestAsync.run ((done) => {
            fake.stash_drop.begin (info, 0, null, st.stashes.get (0).oid, (o, r) => {
                try { fake.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // Clean revert + conflicting revert + abort
        st.worktree_files.set ("rev58.txt", new GLib.Bytes ("added\n".data));
        st.index_files.set ("rev58.txt", new GLib.Bytes ("added\n".data));
        st.rebuild_status ();
        Oid? add_rev = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "add rev58" }, null, (o, r) => {
                try { add_rev = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        OpStatus rev_ok = OpStatus.CONFLICTS;
        TestAsync.run ((done) => {
            fake.revert.begin (info, add_rev, null, (o, r) => {
                try { rev_ok = fake.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rev_ok == OpStatus.OK && !st.worktree_files.has_key ("rev58.txt"));

        // Divergent edit causes revert conflict -> REVERTING -> abort_operation restores CLEAN
        st.worktree_files.set ("rev_c.txt", new GLib.Bytes ("val-a\n".data));
        st.index_files.set ("rev_c.txt", new GLib.Bytes ("val-a\n".data));
        st.rebuild_status ();
        Oid? ed_a = null;
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "edit a" }, null, (o, r) => {
                try { ed_a = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        st.worktree_files.set ("rev_c.txt", new GLib.Bytes ("val-b\n".data));
        st.index_files.set ("rev_c.txt", new GLib.Bytes ("val-b\n".data));
        st.rebuild_status ();
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "edit b" }, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        OpStatus rev_conf = OpStatus.OK;
        TestAsync.run ((done) => {
            fake.revert.begin (info, ed_a, null, (o, r) => {
                try { rev_conf = fake.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rev_conf == OpStatus.CONFLICTS);
        assert (st.state == RepoState.REVERTING && st.conflict_by_path.has_key ("rev_c.txt"));

        TestAsync.run ((done) => {
            fake.abort_operation.begin (info, null, (o, r) => {
                try { fake.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.state == RepoState.CLEAN && !st.conflict_by_path.has_key ("rev_c.txt"));
        assert (st.worktree_files.get ("rev_c.txt").compare (new GLib.Bytes ("val-b\n".data)) == 0);
    }

    private static void test_fake_config_remotes_and_init () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var st = fake.primary_state;

        // 1. Local config set / unset preserves inherited global fallback
        TestAsync.run ((done) => {
            fake.set_config.begin (info, "user.name", "Fake Local", null, (o, r) => {
                try { fake.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("user.name") == "Fake Local");
        TestAsync.run ((done) => {
            fake.set_config.begin (info, "user.name", null, null, (o, r) => {
                try { fake.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("user.name") == "Stuart Corrans");

        // 2. Remote add / set-url / rename / remove + NOT_FOUND on missing remote
        TestAsync.run ((done) => {
            fake.remote_add.begin (info, "upstream", "https://example.com/upstream.git", null, (o, r) => {
                try { fake.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == "https://example.com/upstream.git");

        TestAsync.run ((done) => {
            fake.remote_set_url.begin (info, "upstream", "git@example.com:team/up.git", null, (o, r) => {
                try { fake.remote_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            fake.remote_rename.begin (info, "upstream", "mirror", null, (o, r) => {
                try { fake.remote_rename.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.upstream.url") == null);
        assert (st.config.get_string ("remote.mirror.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            fake.remote_remove.begin (info, "mirror", null, (o, r) => {
                try { fake.remote_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.config.get_string ("remote.mirror.url") == null);

        GLib.Error? rm_err = null;
        TestAsync.run ((done) => {
            fake.remote_remove.begin (info, "missing", null, (o, r) => {
                try { fake.remote_remove.end (r); } catch (GLib.Error e) { rm_err = e; }
                done ();
            });
        });
        assert (rm_err is GitError.NOT_FOUND);

        // 3. Init creates an unborn empty repository openable via fake.open
        var init_dir = GLib.File.new_for_path ("/tmp/fake-init-59");
        RepoInfo? inited = null;
        TestAsync.run ((done) => {
            fake.init.begin (init_dir, "trunk", null, (o, r) => {
                try { inited = fake.init.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (inited != null && inited.work_tree.get_path () == "/tmp/fake-init-59");
        HeadInfo? h = null;
        TestAsync.run ((done) => {
            fake.head.begin (inited, null, (o, r) => {
                try { h = fake.head.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (h != null && h.unborn && h.branch == "trunk");
    }

    private class FakeProgressCollector : GLib.Object, ProgressSink {
        public int count = 0;
        public double last_fraction = -1.0;

        public void report (string phase, double fraction, string detail) {
            count++;
            last_fraction = fraction;
        }

        public void server_message (string line) {}
    }

    private static void test_fake_fetch_remote_model () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        assert (st.remote_states.has_key ("origin"));
        Oid remote_tip = st.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Incoming CI fix");

        var prog = new FakeProgressCollector ();
        TestAsync.run ((done) => {
            fake.fetch.begin (info, new FetchRequest () { remote = "origin" }, prog, null, null, (o, r) => {
                try { fake.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (prog.count >= 3);
        assert (Math.fabs (prog.last_fraction - 1.0) < 0.001);

        Ref? remote_ref = null;
        Ref? head_ref = null;
        foreach (var rf in st.refs) {
            if (rf.full_name == "refs/remotes/origin/feature/2284-keyboard-command-shortcuts") {
                remote_ref = rf;
            } else if (rf.is_head) {
                head_ref = rf;
            }
        }
        assert (remote_ref != null && Oid.equal (remote_ref.peeled, remote_tip));
        assert (head_ref != null && head_ref.upstream != null && head_ref.upstream.behind == 2);
    }

    private static void test_fake_push_modes_and_deletes () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        // 1. Push new branch with -u + --tags
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feat/fake-push", "HEAD", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.create_tag.begin (info, "v0.9-fake", "HEAD", "release tag", null, (o, r) => {
                try { fake.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        PushResult? new_res = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                set_upstream = true,
                tags = true
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { new_res = fake.push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (new_res != null && new_res.refs.get (0).flag == PushRefFlag.NEW);
        bool saw_tag = false;
        foreach (var pr in new_res.refs) {
            if (pr.dst == "refs/tags/v0.9-fake" && pr.flag == PushRefFlag.NEW) {
                saw_tag = true;
            }
        }
        assert (saw_tag);

        // 2. Non-FF rejection + force-with-lease stale/valid + delete + remote rejection
        Oid remote_tip = st.add_remote_commit ("origin", "feat/fake-push", "Diverged remote commit");
        GLib.Error? non_ff = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push"
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { non_ff = e; }
                done ();
            });
        });
        assert (non_ff != null && non_ff is GitError.REJECTED_NON_FF);

        GLib.Error? stale_err = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                force_with_lease_oid = "deadbeef00000000000000000000000000000000"
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { stale_err = e; }
                done ();
            });
        });
        assert (stale_err != null && stale_err is GitError.REJECTED_NON_FF);

        PushResult? forced = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () {
                remote = "origin",
                src_ref = "refs/heads/feat/fake-push",
                dst_ref = "refs/heads/feat/fake-push",
                force_with_lease_oid = remote_tip.hex
            };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { forced = fake.push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (forced != null && forced.refs.get (0).flag == PushRefFlag.FORCED);

        PushResult? del_res = null;
        TestAsync.run ((done) => {
            fake.push_delete.begin (info, "origin", "refs/heads/feat/fake-push", null, null, null, (o, r) => {
                try { del_res = fake.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (del_res != null && del_res.refs.get (0).flag == PushRefFlag.DELETED);

        st.push_rejection_reason = "branch protected";
        GLib.Error? rej = null;
        TestAsync.run ((done) => {
            var req = new PushRequest () { remote = "origin", src_ref = "HEAD", dst_ref = "refs/heads/main" };
            fake.push.begin (info, req, null, null, null, (o, r) => {
                try { fake.push.end (r); } catch (GLib.Error e) { rej = e; }
                done ();
            });
        });
        assert (rej != null && rej is GitError.REMOTE_REJECTED && "branch protected" in rej.message);
        st.push_rejection_reason = null;
    }

    private static void test_fake_pull_ff_and_merge_modes () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        // Clear dirty demo tree so branch switch is clean
        TestAsync.run ((done) => {
            fake.stage_all.begin (info, null, (o, r) => {
                try { fake.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "Clean tree before pull test" }, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        // 1. FF pull on a branch at origin/feature/2284-keyboard-command-shortcuts when remote advances cleanly
        TestAsync.run ((done) => {
            fake.create_branch.begin (info, "feat/fake-ff", "origin/feature/2284-keyboard-command-shortcuts", true, null, (o, r) => {
                try { fake.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        st.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Upstream FF commit");
        PullResult? ff_out = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.FF_ONLY,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { ff_out = fake.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ff_out != null && ff_out.status == PullStatus.OK && ff_out.fast_forward);

        // 2. Diverged branch: FF_ONLY fails with NOT_FAST_FORWARD, MERGE creates merge commit
        TestAsync.run ((done) => {
            fake.switch_to.begin (info, new SwitchTarget.local ("feature/2284-keyboard-command-shortcuts"), null, (o, r) => {
                try { fake.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? non_ff = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.FF_ONLY,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { fake.pull.end (r); } catch (GLib.Error e) { non_ff = e; }
                done ();
            });
        });
        assert (non_ff != null && non_ff is GitError.NOT_FAST_FORWARD);

        PullResult? m_out = null;
        TestAsync.run ((done) => {
            var req = new PullRequest () {
                remote = "origin",
                branch = "feature/2284-keyboard-command-shortcuts",
                mode = PullMode.MERGE,
                autostash = true
            };
            fake.pull.begin (info, req, null, null, null, (o, r) => {
                try { m_out = fake.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (m_out != null && m_out.status == PullStatus.OK && !m_out.fast_forward);
    }

    private static void test_fake_clone_adds_repository () {
        var fake = new FakeGitBackend ();
        var prog = new FakeProgressCollector ();
        RepoInfo? cloned = null;
        TestAsync.run ((done) => {
            var req = new CloneRequest () {
                url = "https://git.orbital.example/team/new-repo.git",
                directory = File.new_for_path ("/tmp/fake-clone-repo")
            };
            fake.clone.begin (req, prog, null, null, (o, r) => {
                try { cloned = fake.clone.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cloned != null && cloned.work_tree.get_path () == "/tmp/fake-clone-repo");
        assert (fake.clone_calls == 1);
        assert (prog.count >= 3);

        RepoInfo? opened = null;
        TestAsync.run ((done) => {
            fake.open.begin (File.new_for_path ("/tmp/fake-clone-repo"), null, (o, r) => {
                try { opened = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (opened != null);
    }

    private static void clean_fake_sample_repo (FakeGitBackend fake, RepoInfo info) {
        var st = fake.state_for (info);
        st.conflict_by_path.clear ();
        st.stage1_files.clear ();
        st.stage2_files.clear ();
        st.stage3_files.clear ();
        st.index_files.clear ();
        st.index_files.set_all (st.head_files);
        st.worktree_files.clear ();
        st.worktree_files.set_all (st.head_files);
        st.state = RepoState.CLEAN;
        st.rebuild_status ();
    }

    private static void test_fake_stage7_merge_rebase_cherry_pick_revert_and_conflicts () {
        var fake = new FakeGitBackend ();
        var info = fake.primary_state.info;
        var st = fake.primary_state;
        clean_fake_sample_repo (fake, info);

        // 1. Demo sample branch conflict with develop on 2 files -> resolve -> commit
        SequenceResult? m_res = null;
        TestAsync.run ((done) => {
            fake.merge.begin (info, new MergeRequest () { target = "develop" }, null, (o, r) => {
                try { m_res = fake.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
        assert (st.state == RepoState.MERGING);
        assert (st.status.conflict_count == 2);

        OperationState? op_m = null;
        TestAsync.run ((done) => {
            fake.operation_state.begin (info, st.status, null, (o, r) => {
                try { op_m = fake.operation_state.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (op_m != null && op_m.kind == RepoState.MERGING && op_m.conflict_count == 2 && op_m.needs_commit);

        // Restore conflict & resolve both files
        TestAsync.run ((done) => {
            fake.restore_conflict.begin (info, "config/telemetry.toml", null, (o, r) => {
                try { fake.restore_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.resolve_conflict.begin (info, "config/telemetry.toml", ConflictResolution.use_current (), null, (o, r) => {
                try { fake.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            fake.resolve_conflict.begin (info, "config/shortcuts.json", ConflictResolution.use_incoming (), null, (o, r) => {
                try { fake.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.status.conflict_count == 0);
        TestAsync.run ((done) => {
            fake.commit.begin (info, new CommitRequest () { message = "Merge origin/main" }, null, (o, r) => {
                try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.state == RepoState.CLEAN);

        // 2. Fresh fake repo for rebase conflict -> resolve -> continue, cherry-pick multi & skip, revert_many
        fake.reset_state ();
        info = fake.primary_state.info;
        st = fake.primary_state;
        clean_fake_sample_repo (fake, info);
        Oid? pre_head = st.head.oid;

        SequenceResult? rb_res = null;
        TestAsync.run ((done) => {
            fake.rebase.begin (info, new RebaseRequest () { upstream = "develop" }, null, null, (o, r) => {
                try { rb_res = fake.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rb_res != null && rb_res.status == SequenceStatus.CONFLICTS);
        assert (st.state == RepoState.REBASING);
        // Abort restores pre_head
        TestAsync.run ((done) => {
            fake.abort_operation.begin (info, null, (o, r) => {
                try { fake.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (st.state == RepoState.CLEAN && Oid.equal (st.head.oid, pre_head));

        // Cherry-pick merge commit develop without -m -> MERGE_COMMIT_NEEDS_MAINLINE; with -m 1 -> conflicts -> skip -> OK
        Oid dev_oid = st.commits.get (0).oid;
        foreach (var rf in st.refs) {
            if (rf.short_name == "develop") {
                dev_oid = rf.peeled;
                break;
            }
        }
        GLib.Error? mm_err = null;
        TestAsync.run ((done) => {
            var req = new CherryPickRequest ();
            req.commits.add (dev_oid);
            fake.cherry_pick.begin (info, req, null, null, (o, r) => {
                try { fake.cherry_pick.end (r); } catch (GLib.Error e) { mm_err = e; }
                done ();
            });
        });
        assert (mm_err != null && mm_err is GitError.MERGE_COMMIT_NEEDS_MAINLINE);

        SequenceResult? cp_res = null;
        TestAsync.run ((done) => {
            var req = new CherryPickRequest () { mainline_parent = 1 };
            req.commits.add (dev_oid);
            fake.cherry_pick.begin (info, req, null, null, (o, r) => {
                try { cp_res = fake.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.CONFLICTS);
        TestAsync.run ((done) => {
            fake.skip_operation.begin (info, null, (o, r) => {
                try { cp_res = fake.skip_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.OK);
        assert (st.state == RepoState.CLEAN);
    }

    private static void remove_dir_recursive (string path) {
        if (!FileUtils.test (path, FileTest.EXISTS)) return;
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            try {
                var dir = GLib.Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    remove_dir_recursive (Path.build_filename (path, name));
                }
            } catch (GLib.Error e) {}
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    private static void test_fake_interactive_rebase () {
        var fake = new FakeGitBackend ();
        var info = fake.primary_state.info;
        var st = fake.primary_state;
        clean_fake_sample_repo (fake, info);
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-fake-irebase-XXXXXX");
            // Switch to develop and build 4 commits on top of current HEAD
            string orig_branch = st.head.branch ?? "main";
            string base_oid = st.head.oid.hex;
            var commits = new Gee.ArrayList<string> ();
            for (int i = 1; i <= 4; i++) {
                st.worktree_files.set ("ir%d.txt".printf (i), new GLib.Bytes ("line %d\n".printf (i).data));
                var stage_list = new Gee.ArrayList<string> ();
                stage_list.add ("ir%d.txt".printf (i));
                TestAsync.run ((done) => {
                    fake.stage.begin (info, stage_list, null, (o, r) => {
                        try { fake.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                Oid? coid = null;
                TestAsync.run ((done) => {
                    fake.commit.begin (info, new CommitRequest () { message = "IR Commit %d".printf (i) }, null, (o, r) => {
                        try { coid = fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (coid != null);
                commits.add (coid.hex);
            }

            // Test mismatch refused
            string bad_dir = Path.build_filename (tmp, "bad");
            DirUtils.create_with_parents (bad_dir, 0700);
            FileUtils.set_contents (Path.build_filename (bad_dir, "expected"), "%s\n".printf (commits.get (0)));
            FileUtils.set_contents (Path.build_filename (bad_dir, "todo"), "pick %s\n".printf (commits.get (0)));
            GLib.Error? m_err = null;
            TestAsync.run ((done) => {
                fake.rebase.begin (info, new RebaseRequest () { upstream = base_oid, interactive_dir = bad_dir },
                    null, null, (o, r) => {
                        try { fake.rebase.end (r); } catch (GLib.Error e) { m_err = e; }
                        done ();
                    });
            });
            assert (m_err != null && "History changed" in m_err.message && st.state == RepoState.CLEAN);

            // Reorder, squash+exec amend, drop, edit+amend+continue
            string pdir = Path.build_filename (tmp, "plan");
            DirUtils.create_with_parents (pdir, 0700);
            FileUtils.set_contents (
                Path.build_filename (pdir, "expected"),
                "%s\n%s\n%s\n%s\n".printf (commits.get (0), commits.get (1), commits.get (2), commits.get (3))
            );
            string msg_sq = Path.build_filename (pdir, "msg-sq");
            FileUtils.set_contents (msg_sq, "Fake Squashed 1+4\n");
            FileUtils.set_contents (
                Path.build_filename (pdir, "todo"),
                "pick %s\nfixup %s\nexec git commit --amend --no-verify -q -F '%s'\ndrop %s\nedit %s\n".printf (
                    commits.get (0), commits.get (3), msg_sq, commits.get (1), commits.get (2)
                )
            );
            SequenceResult? res = null;
            GLib.Error? rb_err = null;
            TestAsync.run ((done) => {
                fake.rebase.begin (info, new RebaseRequest () { upstream = base_oid, interactive_dir = pdir },
                    null, null, (o, r) => {
                        try { res = fake.rebase.end (r); } catch (GLib.Error e) { rb_err = e; }
                        done ();
                    });
            });
            if (rb_err != null) error ("fake rebase threw: %s", rb_err.message);
            if (res == null || res.status != SequenceStatus.STOPPED
                || st.state != RepoState.REBASE_INTERACTIVE || res.stop_reason != OperationStopReason.EDIT) {
                error ("unexpected fake rebase result: status=%d state=%d reason=%d summary=%s",
                    res != null ? (int) res.status : -1, (int) st.state,
                    res != null ? (int) res.stop_reason : -1, res != null ? res.summary : "null");
            }
            assert (!st.head_files.has_key ("ir2.txt") && st.head_files.has_key ("ir4.txt"));

            TestAsync.run ((done) => {
                fake.commit.begin (info, new CommitRequest () { message = "Fake Edit Amended", amend = true }, null, (o, r) => {
                    try { fake.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (st.state == RepoState.REBASE_INTERACTIVE);

            TestAsync.run ((done) => {
                fake.continue_operation.begin (info, null, (o, r) => {
                    try { res = fake.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res != null && res.status == SequenceStatus.OK && st.state == RepoState.CLEAN);
            assert (st.commits.get (0).subject == "Fake Edit Amended");
            if (orig_branch == "") {}
        } catch (GLib.Error e) {
            error ("Fake interactive rebase error: %s", e.message);
        } finally {
            if (tmp != null) remove_dir_recursive (tmp);
        }
    }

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

        Test.add_func ("/fake_ops/refresh_index_and_state", test_fake_operations_refresh_index_and_state);
        Test.add_func ("/fake_ops/stage_unstage_discard", test_fake_stage_unstage_discard);
        Test.add_func ("/fake_ops/apply_patch_stage_unstage_revert", test_fake_apply_patch_stage_unstage_revert);
        Test.add_func ("/fake_ops/commit_amend_only_and_read_git_file", test_fake_commit_amend_only_and_read_git_file);
        Test.add_func ("/fake_ops/commit_index_paths_and_message_only_amend", test_fake_commit_index_paths_and_message_only_amend);
        Test.add_func ("/fake_ops/write_index_entry_mode_and_conflict", test_fake_write_index_entry_preserves_mode_and_clears_conflict);
        Test.add_func ("/fake_ops/branch_operations", test_fake_branch_operations);
        Test.add_func ("/fake_ops/tags_and_stashes", test_fake_tags_and_stashes);
        Test.add_func ("/fake_ops/reset_revert_abort_and_recyclable",
            test_fake_reset_revert_abort_and_recyclable);
        Test.add_func ("/fake_ops/config_remotes_and_init", test_fake_config_remotes_and_init);
        Test.add_func ("/fake_ops/fetch_remote_model", test_fake_fetch_remote_model);
        Test.add_func ("/fake_ops/push_modes_and_deletes", test_fake_push_modes_and_deletes);
        Test.add_func ("/fake_ops/pull_ff_and_merge_modes", test_fake_pull_ff_and_merge_modes);
        Test.add_func ("/fake_ops/clone_adds_repository", test_fake_clone_adds_repository);
        Test.add_func ("/fake_ops/stage7_merge_rebase_cherry_pick_revert_and_conflicts",
            test_fake_stage7_merge_rebase_cherry_pick_revert_and_conflicts);
        Test.add_func ("/fake_ops/interactive_rebase",
            test_fake_interactive_rebase);
        Test.add_func ("/fake_ops/stage8_worktree_and_global_config",
            test_fake_stage8_worktree_and_global_config);

        return Test.run ();
    }
}
