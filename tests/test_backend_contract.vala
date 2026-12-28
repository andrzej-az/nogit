using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static Gee.List<FileDiff> diff_of (BackendHarness h, RepoInfo r, DiffKind kind, string path, int ctx_lines = 3) {
        Gee.List<FileDiff>? list = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = kind;
            spec.paths.add (path);
            spec.context_lines = ctx_lines;
            h.backend.diff.begin (r, spec, null, (o, res) => {
                try { list = h.backend.diff.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (list != null);
        return list;
    }

    private static string read_blob_str (BackendHarness h, RepoInfo r, BlobKind kind, string path, string? rev = null) {
        GLib.Bytes? bytes = null;
        TestAsync.run ((done) => {
            h.backend.read_blob.begin (r, new BlobSpec (kind, path, rev), null, (o, res) => {
                try { bytes = h.backend.read_blob.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (bytes != null);
        unowned uint8[] d = bytes.get_data ();
        if (d.length == 0) {
            return "";
        }
        return ((string) d).substring (0, d.length);
    }

    private static void contract_index_stage_unstage_discard (BackendHarness h) {
        // 1. Unborn repository: stage & unstage paths with spaces and leading '-'
        var unborn = ContractHelpers.create_repo (h, "main");
        h.write_file (unborn, "hello world.txt", "hi\n");
        h.write_file (unborn, "-dash.txt", "dash\n");
        var u_paths = TestHelpers.str_list ({ "hello world.txt", "-dash.txt" });

        TestAsync.run ((done) => {
            h.ops.stage.begin (unborn, u_paths, null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var s = ContractHelpers.status_set (ContractHelpers.status_of (h, unborn));
        assert (s.size == 2 && s.contains ("A hello world.txt") && s.contains ("A -dash.txt"));

        TestAsync.run ((done) => {
            h.ops.unstage.begin (unborn, u_paths, null, (o, r) => {
                try { h.ops.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, unborn));
        assert (s.size == 2 && s.contains ("? hello world.txt") && s.contains ("? -dash.txt"));

        // 2. Committed repository: modification, deletion, rename, special path, stage_all
        var repo = ContractHelpers.create_repo (h, "main");
        h.write_file (repo, "mod.txt", "v1\n");
        h.write_file (repo, "del.txt", "bye\n");
        h.write_file (repo, "old_name.txt", "rename line 1\nrename line 2\nrename line 3\n");
        TestAsync.run ((done) => {
            h.ops.stage_all.begin (repo, null, (o, r) => {
                try {
                    h.ops.stage_all.end (r);
                    h.ops.commit.begin (repo, new CommitRequest () { message = "init" }, null, (o2, r2) => {
                        try { h.ops.commit.end (r2); done (); } catch (GLib.Error e) { done (e); }
                    });
                } catch (GLib.Error e) { done (e); }
            });
        });

        h.write_file (repo, "mod.txt", "v2\n");
        h.delete_file (repo, "del.txt");
        h.delete_file (repo, "old_name.txt");
        h.write_file (repo, "new name.txt", "rename line 1\nrename line 2\nrename line 3\n");
        h.write_file (repo, "-extra.txt", "extra\n");

        var to_stage = TestHelpers.str_list ({ "mod.txt", "del.txt", "old_name.txt", "new name.txt", "-extra.txt" });
        TestAsync.run ((done) => {
            h.ops.stage.begin (repo, to_stage, null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.size == 4);
        assert (s.contains ("M mod.txt"));
        assert (s.contains ("D del.txt"));
        assert (s.contains ("R old_name.txt->new name.txt"));
        assert (s.contains ("A -extra.txt"));

        TestAsync.run ((done) => {
            h.ops.unstage.begin (repo, to_stage, null, (o, r) => {
                try { h.ops.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        foreach (var e in ContractHelpers.status_of (h, repo).entries) {
            assert (e.index_status == FileStatus.UNMODIFIED || e.index_status == FileStatus.UNTRACKED);
        }

        TestAsync.run ((done) => {
            h.ops.stage_all.begin (repo, null, (o, r) => {
                try { h.ops.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.size == 4);
        foreach (var e in ContractHelpers.status_of (h, repo).entries) {
            assert (e.worktree_status == FileStatus.UNMODIFIED);
        }

        // Unstage all and test discard (include_staged: false and true keeps new untracked file)
        TestAsync.run ((done) => {
            h.ops.unstage.begin (repo, to_stage, null, (o, r) => {
                try { h.ops.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        // Discard tracked modification only
        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, TestHelpers.str_list ({ "mod.txt" }), false, null, (o, r) => {
                try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "mod.txt") == "v1\n");

        // Stage -extra.txt (not in HEAD) + edit & stage mod.txt -> discard(include_staged: true)
        h.write_file (repo, "mod.txt", "v3\n");
        TestAsync.run ((done) => {
            h.ops.stage.begin (repo, TestHelpers.str_list ({ "-extra.txt", "mod.txt" }), null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Gee.List<string>? left = null;
        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, TestHelpers.str_list ({ "-extra.txt", "mod.txt" }), true, null, (o, r) => {
                try { left = h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (left != null && left.size == 1 && left.get (0) == "-extra.txt");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "-extra.txt") == "extra\n");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "mod.txt") == "v1\n");
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.contains ("? -extra.txt"));
        assert (!s.contains ("M mod.txt"));

        // refresh_index succeeds on dirty repo
        TestAsync.run ((done) => {
            h.ops.refresh_index.begin (repo, null, (o, r) => {
                try { h.ops.refresh_index.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
    }

    private static void contract_index_apply_patch (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        var base_sb = new StringBuilder ();
        var wt_sb = new StringBuilder ();
        for (int i = 1; i <= 15; i++) {
            base_sb.append ("line %d\n".printf (i));
            if (i == 2) wt_sb.append ("line 2 edited\n");
            else if (i == 13) wt_sb.append ("line 13 edited\n");
            else wt_sb.append ("line %d\n".printf (i));
        }
        ContractHelpers.commit_file (h, repo, "multi.txt", base_sb.str, "base multi");
        h.write_file (repo, "multi.txt", wt_sb.str);

        // Stage first changed pair only
        var wt_diffs = diff_of (h, repo, DiffKind.WORKTREE_VS_INDEX, "multi.txt", 1000000);
        assert (wt_diffs.size == 1);
        var fd = wt_diffs.get (0);
        var first_pair = LineRef.new_set ();
        var hunk = fd.hunks.get (0);
        for (int i = 0; i < hunk.lines.size && first_pair.size < 2; i++) {
            var k = hunk.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                first_pair.add (new LineRef (0, i));
            }
        }
        assert (first_pair.size == 2);
        GLib.Bytes p_stage;
        try { p_stage = PatchBuilder.for_lines (fd, first_pair, PatchDirection.STAGE); } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            h.ops.apply_patch.begin (repo, p_stage, ApplyTarget.INDEX, false, null, (o, r) => {
                try { h.ops.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.contains ("MM multi.txt"));
        string idx_str = read_blob_str (h, repo, BlobKind.INDEX, "multi.txt");
        assert ("line 2 edited" in idx_str && !("line 13 edited" in idx_str));

        // Unstage the staged change back out
        var idx_diffs = diff_of (h, repo, DiffKind.INDEX_VS_HEAD, "multi.txt", 1000000);
        assert (idx_diffs.size == 1);
        var unstage_sel = LineRef.new_set ();
        var ih = idx_diffs.get (0).hunks.get (0);
        for (int i = 0; i < ih.lines.size; i++) {
            var k = ih.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                unstage_sel.add (new LineRef (0, i));
            }
        }
        GLib.Bytes p_unstage;
        try { p_unstage = PatchBuilder.for_lines (idx_diffs.get (0), unstage_sel, PatchDirection.UNSTAGE); } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            h.ops.apply_patch.begin (repo, p_unstage, ApplyTarget.INDEX, true, null, (o, r) => {
                try { h.ops.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.INDEX, "multi.txt") == base_sb.str);

        // Revert all worktree changes via WORKTREE reverse patch -> clean status
        wt_diffs = diff_of (h, repo, DiffKind.WORKTREE_VS_INDEX, "multi.txt", 1000000);
        assert (wt_diffs.size == 1);
        var rev_sel = LineRef.new_set ();
        var wh = wt_diffs.get (0).hunks.get (0);
        for (int i = 0; i < wh.lines.size; i++) {
            var k = wh.lines.get (i).kind;
            if (k == DiffLineKind.REMOVED || k == DiffLineKind.ADDED) {
                rev_sel.add (new LineRef (0, i));
            }
        }
        GLib.Bytes p_rev;
        try { p_rev = PatchBuilder.for_lines (wt_diffs.get (0), rev_sel, PatchDirection.REVERT); } catch (GLib.Error e) { error (e.message); }
        TestAsync.run ((done) => {
            h.ops.apply_patch.begin (repo, p_rev, ApplyTarget.WORKTREE, true, null, (o, r) => {
                try { h.ops.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ContractHelpers.status_of (h, repo).entries.size == 0);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "multi.txt") == base_sb.str);
    }

    private static void contract_index_write_entry (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "app.txt", "v1\n", "base app");

        TestAsync.run ((done) => {
            h.ops.write_index_entry.begin (repo, "app.txt", new GLib.Bytes ("v2\n".data), null, null, (o, r) => {
                try { h.ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.INDEX, "app.txt") == "v2\n");
        var idx_diffs = diff_of (h, repo, DiffKind.INDEX_VS_HEAD, "app.txt");
        assert (idx_diffs.size == 1 && idx_diffs.get (0).hunks.size == 1);

        // Lost-update guard: expected_oid conflict throws GitError.CONFLICT and preserves concurrent edit
        string? cur_oid = null;
        TestAsync.run ((done) => {
            h.backend.index_entry_oid.begin (repo, "app.txt", null, (o, r) => {
                try { cur_oid = h.backend.index_entry_oid.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cur_oid != null);
        TestAsync.run ((done) => {
            h.ops.write_index_entry.begin (repo, "app.txt", new GLib.Bytes ("concurrent\n".data), null, null, (o, r) => {
                try { h.ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        GLib.Error? conflict_err = null;
        TestAsync.run ((done) => {
            h.ops.write_index_entry.begin (repo, "app.txt", new GLib.Bytes ("stale\n".data), cur_oid, null, (o, r) => {
                try { h.ops.write_index_entry.end (r); } catch (GLib.Error e) { conflict_err = e; }
                done ();
            });
        });
        assert (conflict_err is GitError.CONFLICT);
        assert (read_blob_str (h, repo, BlobKind.INDEX, "app.txt") == "concurrent\n");
    }

    private static CommitDetails commit_details_of (BackendHarness h, RepoInfo r, Oid oid) {
        CommitDetails? det = null;
        TestAsync.run ((done) => {
            h.backend.commit_details.begin (r, oid, null, (o, res) => {
                try { det = h.backend.commit_details.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (det != null);
        return det;
    }

    private static Gee.TreeSet<string> change_paths (CommitDetails det) {
        var set = new Gee.TreeSet<string> ();
        foreach (var ch in det.changes) {
            set.add (ch.path);
        }
        return set;
    }

    private static void contract_commit_operations (BackendHarness h) {
        // 1. Unborn repo: first commit with UTF-8 multi-line message, sign_off, and only_paths
        var repo = ContractHelpers.create_repo (h, "main");
        h.write_file (repo, "first.txt", "hello\n");
        Oid? c1 = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Feat: initial commit — café\n\nBody naïve résumé",
                sign_off = true,
                only_paths = TestHelpers.str_list ({ "first.txt" })
            };
            h.ops.commit.begin (repo, req, null, (o, r) => {
                try { c1 = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c1 != null);
        var head = ContractHelpers.head_of (h, repo);
        assert (!head.unborn && Oid.equal (head.oid, c1));
        var d1 = commit_details_of (h, repo, c1);
        assert ("café" in d1.commit.subject);
        assert ("naïve résumé" in d1.body);
        assert ("Signed-off-by: Test Author <author@example.com>" in d1.message);
        assert (change_paths (d1).contains ("first.txt"));

        // 2. index_paths commits only staged snapshot of chosen path, leaving other staged files staged
        h.write_file (repo, "pick.txt", "staged\n");
        h.write_file (repo, "stay.txt", "stay\n");
        TestAsync.run ((done) => {
            h.ops.stage.begin (repo, TestHelpers.str_list ({ "pick.txt", "stay.txt" }), null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.write_file (repo, "pick.txt", "worktree\n");

        Oid? c_pick = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "pick index only",
                index_paths = TestHelpers.str_list ({ "pick.txt" })
            };
            h.ops.commit.begin (repo, req, null, (o, r) => {
                try { c_pick = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c_pick != null);
        assert (read_blob_str (h, repo, BlobKind.REVISION, "pick.txt", "HEAD") == "staged\n");
        var cp_paths = change_paths (commit_details_of (h, repo, c_pick));
        assert (cp_paths.contains ("pick.txt") && !cp_paths.contains ("stay.txt"));
        var st = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (st.contains ("A stay.txt"));

        // 3. Amend with author override, then message-only amend (empty only_paths) keeps author and stay.txt
        Oid? c_auth = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Amended override",
                amend = true,
                author = "Override User <override@example.com>",
                only_paths = new Gee.ArrayList<string> ()
            };
            h.ops.commit.begin (repo, req, null, (o, r) => {
                try { c_auth = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c_auth != null && !Oid.equal (c_auth, c_pick));
        var da = commit_details_of (h, repo, c_auth);
        assert (da.commit.author.name == "Override User" && da.commit.author.email == "override@example.com");
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("A stay.txt"));

        Oid? c_keep = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Amended keep author",
                amend = true,
                only_paths = new Gee.ArrayList<string> ()
            };
            h.ops.commit.begin (repo, req, null, (o, r) => {
                try { c_keep = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c_keep != null && !Oid.equal (c_keep, c_auth));
        var dk = commit_details_of (h, repo, c_keep);
        assert (dk.commit.subject == "Amended keep author");
        assert (dk.commit.author.name == "Override User" && dk.commit.author.email == "override@example.com");
        assert (!change_paths (dk).contains ("stay.txt"));
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("A stay.txt"));

        // Author log filter finds only the override-authored commit
        var auth_q = new LogQuery ();
        auth_q.author = "override@example.com";
        var auth_log = ContractHelpers.log_of (h, repo, auth_q);
        assert (auth_log.size == 1 && Oid.equal (auth_log.get (0).oid, c_keep));

        // 4. Literal path matching + only_paths + no_verify accepted while stay.txt stays staged
        h.write_file (repo, "a.txt", "a\n");
        h.write_file (repo, "[ab].txt", "lit\n");
        Oid? c_lit = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "Only literal",
                no_verify = true,
                only_paths = TestHelpers.str_list ({ "[ab].txt" })
            };
            h.ops.commit.begin (repo, req, null, (o, r) => {
                try { c_lit = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (c_lit != null);
        var dl = change_paths (commit_details_of (h, repo, c_lit));
        assert (dl.contains ("[ab].txt") && !dl.contains ("a.txt") && !dl.contains ("stay.txt"));
        st = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (st.contains ("A stay.txt") && st.contains ("? a.txt"));
    }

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
        assert ("dirty_switch.txt" in err.message);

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

    private static Gee.List<StashEntry> stashes_of (BackendHarness h, RepoInfo r) {
        Gee.List<StashEntry>? list = null;
        TestAsync.run ((done) => {
            h.backend.stashes.begin (r, null, (o, res) => {
                try { list = h.backend.stashes.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (list != null);
        return list;
    }

    /* Commit ids a log_stream with `sel` produces. */
    private static Gee.HashSet<string> walk_of (BackendHarness h, RepoInfo repo, RefSelection sel) {
        var q = new LogQuery ();
        q.selection = sel;
        var col = new ContractCommitCollector ();
        TestAsync.run ((done) => {
            h.backend.log_stream.begin (repo, q, col, null, null, (o, r) => {
                try { h.backend.log_stream.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var out_set = new Gee.HashSet<string> ();
        foreach (var cm in col.items) {
            out_set.add (cm.oid.hex);
        }
        return out_set;
    }

    private static void contract_log_ref_selection (BackendHarness h) {
        // main: c1; tag v2: c2 (only the tag reaches it); topic (HEAD): c3.
        var repo = ContractHelpers.create_repo (h, "main");
        Oid c1 = ContractHelpers.commit_file (h, repo, "a.txt", "1\n", "c1");
        Oid c2 = ContractHelpers.commit_file (h, repo, "a.txt", "2\n", "c2");
        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "v2", "HEAD", null, null, (o, r) => {
                try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c1, ResetMode.HARD, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "topic", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid c3 = ContractHelpers.commit_file (h, repo, "b.txt", "3\n", "c3");

        var branches = new RefSelection ();
        branches.branches = true;
        var got = walk_of (h, repo, branches);
        assert (got.size == 2 && got.contains (c1.hex) && got.contains (c3.hex));

        var tags = new RefSelection ();
        tags.tags = true;
        got = walk_of (h, repo, tags);
        assert (got.size == 2 && got.contains (c1.hex) && got.contains (c2.hex));

        var one = new RefSelection ();
        one.tips.add ("refs/heads/main");
        got = walk_of (h, repo, one);
        assert (got.size == 1 && got.contains (c1.hex));

        var head = new RefSelection ();
        head.head = true;
        got = walk_of (h, repo, head);
        assert (got.size == 2 && got.contains (c3.hex));

        var by_id = new RefSelection ();
        by_id.tips.add (c2.hex);
        by_id.tips.add ("refs/heads/topic");
        got = walk_of (h, repo, by_id);
        assert (got.size == 3);

        // Nothing selected: no commits at all (git log alone would walk HEAD).
        got = walk_of (h, repo, new RefSelection ());
        assert (got.size == 0);
    }

    private static void contract_tags_and_stash (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        Oid c1 = ContractHelpers.commit_file (h, repo, "base.txt", "line1\n", "c1");
        Oid c2 = ContractHelpers.commit_file (h, repo, "base.txt", "line2\n", "c2");

        // 1. Lightweight + annotated tags, invalid name, duplicate tag, delete tag
        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "v0.1-lw", c1.hex, null, null, (o, r) => {
                try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var refs = ContractHelpers.refs_of (h, repo);
        var lw = ContractHelpers.find_ref (refs, "refs/tags/v0.1-lw");
        assert (lw != null && lw.kind == RefKind.TAG);
        assert (Oid.equal (lw.peeled, c1) && Oid.equal (lw.target, c1));

        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "v1.0-ann", "HEAD", "Release 1.0\n#123 fixed crash\nBody line", null, (o, r) => {
                try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        refs = ContractHelpers.refs_of (h, repo);
        var ann = ContractHelpers.find_ref (refs, "refs/tags/v1.0-ann");
        assert (ann != null && ann.kind == RefKind.TAG);
        assert (Oid.equal (ann.peeled, c2) && !Oid.equal (ann.target, c2));

        GLib.Error? err = null;
        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "v1.0-ann", "HEAD", null, null, (o, r) => {
                try { h.ops.create_tag.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err != null);

        err = null;
        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "bad..tag", "HEAD", null, null, (o, r) => {
                try { h.ops.create_tag.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.INVALID_REF_NAME);

        TestAsync.run ((done) => {
            h.ops.delete_tag.begin (repo, "v0.1-lw", null, (o, r) => {
                try { h.ops.delete_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ContractHelpers.find_ref (ContractHelpers.refs_of (h, repo), "refs/tags/v0.1-lw") == null);

        // Rename keeps the annotated tag's object and refuses an existing name.
        TestAsync.run ((done) => {
            h.ops.rename_tag.begin (repo, "v1.0-ann", "v1.0-renamed", null, (o, r) => {
                try { h.ops.rename_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        refs = ContractHelpers.refs_of (h, repo);
        assert (ContractHelpers.find_ref (refs, "refs/tags/v1.0-ann") == null);
        var renamed = ContractHelpers.find_ref (refs, "refs/tags/v1.0-renamed");
        assert (renamed != null && renamed.kind == RefKind.TAG);
        assert (Oid.equal (renamed.target, ann.target) && Oid.equal (renamed.peeled, c2));

        TestAsync.run ((done) => {
            h.ops.create_tag.begin (repo, "v2-lw", "HEAD", null, null, (o, r) => {
                try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        err = null;
        TestAsync.run ((done) => {
            h.ops.rename_tag.begin (repo, "v2-lw", "v1.0-renamed", null, (o, r) => {
                try { h.ops.rename_tag.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err != null);
        refs = ContractHelpers.refs_of (h, repo);
        assert (ContractHelpers.find_ref (refs, "refs/tags/v2-lw") != null);
        assert (Oid.equal (ContractHelpers.find_ref (refs, "refs/tags/v1.0-renamed").target, ann.target));

        err = null;
        TestAsync.run ((done) => {
            h.ops.rename_tag.begin (repo, "v2-lw", "bad..tag", null, (o, r) => {
                try { h.ops.rename_tag.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.INVALID_REF_NAME);

        // 2. Stash push refuses clean tree and untracked-only without -u
        err = null;
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "empty", false, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOTHING_TO_COMMIT);

        h.write_file (repo, "only_untracked.txt", "u\n");
        err = null;
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "untracked ignored", false, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOTHING_TO_COMMIT && "Include untracked files" in err.message);
        h.delete_file (repo, "only_untracked.txt");

        // 3. Stash push with --keep-index preserves index & matching worktree
        h.write_file (repo, "base.txt", "staged-keep\n");
        TestAsync.run ((done) => {
            h.ops.stage.begin (repo, TestHelpers.str_list ({ "base.txt" }), null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.write_file (repo, "base.txt", "staged-keep\nunstaged-part\n");
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "keep idx", false, true, null, (o, r) => {
                try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "base.txt") == "staged-keep\n");
        assert (read_blob_str (h, repo, BlobKind.INDEX, "base.txt") == "staged-keep\n");
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("M base.txt"));

        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c2, ResetMode.HARD, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // 4. Stash push with --include-untracked & commit_details includes 3rd-parent untracked file
        h.write_file (repo, "base.txt", "tracked-with-untr\n");
        h.write_file (repo, "new_untracked.txt", "u-content\n");
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "with untracked", true, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ContractHelpers.status_of (h, repo).entries.size == 0);
        var stashes = stashes_of (h, repo);
        assert (stashes.size == 2);
        var s0 = stashes.get (0);
        var s1 = stashes.get (1);
        assert (s0.index == 0 && "with untracked" in s0.message && s1.index == 1);

        var sdet = commit_details_of (h, repo, s0.oid);
        var spaths = change_paths (sdet);
        assert (spaths.contains ("base.txt") && spaths.contains ("new_untracked.txt"));
        Gee.List<FileDiff>? sdiffs = null;
        TestAsync.run ((done) => {
            h.backend.diff.begin (repo, new DiffSpec () { kind = DiffKind.COMMIT, oid_a = s0.oid }, null, (o, r) => {
                try { sdiffs = h.backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sdiffs != null && sdiffs.size >= 2);

        // 5. Stale expected_oid refuses apply / pop / drop with CONFLICT and preserves stashes
        foreach (int mode in new int[] { 0, 1, 2 }) {
            err = null;
            TestAsync.run ((done) => {
                if (mode == 2) {
                    h.ops.stash_drop.begin (repo, 0, null, s1.oid, (o, r) => {
                        try { h.ops.stash_drop.end (r); } catch (GLib.Error e) { err = e; }
                        done ();
                    });
                } else {
                    h.ops.stash_apply.begin (repo, 0, mode == 1, null, s1.oid, (o, r) => {
                        try { h.ops.stash_apply.end (r); } catch (GLib.Error e) { err = e; }
                        done ();
                    });
                }
            });
            assert (err is GitError.CONFLICT);
        }
        assert (stashes_of (h, repo).size == 2);

        // 6. STASH_UNTRACKED_EXISTS applies tracked changes first, keeps stash & existing untracked
        h.write_file (repo, "new_untracked.txt", "existing-untracked\n");
        err = null;
        TestAsync.run ((done) => {
            h.ops.stash_apply.begin (repo, 0, true, null, s0.oid, (o, r) => {
                try { h.ops.stash_apply.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.STASH_UNTRACKED_EXISTS && "new_untracked.txt" in err.message);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "base.txt") == "tracked-with-untr\n");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "new_untracked.txt") == "existing-untracked\n");
        assert (stashes_of (h, repo).size == 2);

        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, TestHelpers.str_list ({ "base.txt" }), false, null, (o, r) => {
                try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.delete_file (repo, "new_untracked.txt");

        // 7. Apply (keep), pop (remove), drop
        TestAsync.run ((done) => {
            h.ops.stash_apply.begin (repo, 0, false, null, s0.oid, (o, r) => {
                try { h.ops.stash_apply.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "new_untracked.txt") == "u-content\n");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "base.txt") == "tracked-with-untr\n");
        assert (stashes_of (h, repo).size == 2);

        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, TestHelpers.str_list ({ "base.txt" }), false, null, (o, r) => {
                try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.delete_file (repo, "new_untracked.txt");

        TestAsync.run ((done) => {
            h.ops.stash_apply.begin (repo, 0, true, null, s0.oid, (o, r) => {
                try { h.ops.stash_apply.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "new_untracked.txt") == "u-content\n");
        stashes = stashes_of (h, repo);
        assert (stashes.size == 1 && Oid.equal (stashes.get (0).oid, s1.oid));

        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, TestHelpers.str_list ({ "base.txt" }), false, null, (o, r) => {
                try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.delete_file (repo, "new_untracked.txt");

        TestAsync.run ((done) => {
            h.ops.stash_drop.begin (repo, 0, null, s1.oid, (o, r) => {
                try { h.ops.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (stashes_of (h, repo).size == 0);

        // 8. STASH_CONFLICT applies non-conflicting change, leaves conflict marker, keeps stash
        ContractHelpers.commit_file (h, repo, "clean.txt", "c0\n", "add clean");
        h.write_file (repo, "base.txt", "stash-side\n");
        h.write_file (repo, "clean.txt", "clean-stashed\n");
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "conflict stash", false, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "base.txt", "head-side\n", "diverge base");

        err = null;
        TestAsync.run ((done) => {
            h.ops.stash_apply.begin (repo, 0, true, null, null, (o, r) => {
                try { h.ops.stash_apply.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.STASH_CONFLICT);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "clean.txt") == "clean-stashed\n");
        assert ("<<<<<<<" in read_blob_str (h, repo, BlobKind.WORKTREE, "base.txt"));
        ConflictSet? confs = null;
        TestAsync.run ((done) => {
            h.backend.conflicts.begin (repo, null, (o, r) => {
                try { confs = h.backend.conflicts.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (confs != null && confs.entries.size == 1 && confs.entries.get (0).path == "base.txt");
        assert (stashes_of (h, repo).size == 1);
    }

    private static RepoState state_of (BackendHarness h, RepoInfo r) {
        RepoState st = RepoState.CLEAN;
        TestAsync.run ((done) => {
            h.backend.state.begin (r, null, (o, res) => {
                try { st = h.backend.state.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return st;
    }

    private static int parent_count_of (BackendHarness h, RepoInfo r, Oid oid) {
        foreach (var cm in ContractHelpers.log_of (h, r)) {
            if (Oid.equal (cm.oid, oid)) {
                return cm.parents.size;
            }
        }
        assert_not_reached ();
    }

    /* `--no-commit` stops with the merge staged; the commit is then a merge or, with
     * drop_merge_head, a normal single-parent commit. */
    private static void contract_merge_no_commit (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "base.txt", "base\n", "Base");
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "side", "HEAD", false, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "main.txt", "m\n", "Main work");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("side"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "side.txt", "s\n", "Side work");
        ContractHelpers.commit_file (h, repo, "side2.txt", "s2\n", "Side work 2");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid main_tip = ContractHelpers.head_of (h, repo).oid;

        for (int round = 0; round < 2; round++) {
            bool as_merge = (round == 0);
            SequenceResult? res = null;
            TestAsync.run ((done) => {
                var req = new MergeRequest () { target = "side", mode = MergeMode.NO_COMMIT };
                h.ops.merge.begin (repo, req, null, (o, r) => {
                    try { res = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res != null && res.status == SequenceStatus.OK && res.ready_to_commit);
            assert (state_of (h, repo) == RepoState.MERGING);
            assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, main_tip));
            var snap = ContractHelpers.status_of (h, repo);
            assert (op_state_of (h, repo, snap).needs_commit);

            Oid? committed = null;
            TestAsync.run ((done) => {
                var creq = new CommitRequest () {
                    message = as_merge ? "Merge side" : "Side as one commit",
                    drop_merge_head = !as_merge
                };
                h.ops.commit.begin (repo, creq, null, (o, r) => {
                    try { committed = h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (state_of (h, repo) == RepoState.CLEAN);
            assert (parent_count_of (h, repo, committed) == (as_merge ? 2 : 1));
            assert (ContractHelpers.status_of (h, repo).entries.size == 0);

            TestAsync.run ((done) => {
                h.ops.reset.begin (repo, main_tip, ResetMode.HARD, null, (o, r) => {
                    try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
        }
    }

    private static void contract_reset_keep_merge (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "a.txt", "a1\n", "c1");
        Oid c2 = ContractHelpers.commit_file (h, repo, "u.txt", "u1\n", "c2");
        Oid c3 = ContractHelpers.commit_file (h, repo, "a.txt", "a2\n", "c3");

        // 1. --keep with a local change to a file that differs between HEAD and the target
        //    (a.txt) is refused; nothing moves.
        h.write_file (repo, "a.txt", "local\n");
        bool refused = false;
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c2, ResetMode.KEEP, null, (o, r) => {
                try { h.ops.reset.end (r); } catch (GLib.Error e) { refused = true; }
                done ();
            });
        });
        assert (refused);
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c3));
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "a.txt") == "local\n");
        h.write_file (repo, "a.txt", "a2\n");

        // 2. --keep with a local change to a file that is the same in both (u.txt) keeps it.
        h.write_file (repo, "u.txt", "u-local\n");
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c2, ResetMode.KEEP, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c2));
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "a.txt") == "a1\n");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "u.txt") == "u-local\n");
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("M u.txt"));

        // 3. --merge is refused for a local change to a.txt as well.
        h.write_file (repo, "a.txt", "a-local\n");
        refused = false;
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c3, ResetMode.MERGE, null, (o, r) => {
                try { h.ops.reset.end (r); } catch (GLib.Error e) { refused = true; }
                done ();
            });
        });
        assert (refused);
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c2));
        h.write_file (repo, "a.txt", "a1\n");

        // 4. --merge back to c3 updates a.txt and keeps the unstaged u.txt change.
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c3, ResetMode.MERGE, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c3));
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "a.txt") == "a2\n");
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "u.txt") == "u-local\n");
        assert (read_blob_str (h, repo, BlobKind.INDEX, "u.txt") == "u1\n");
    }

    private static void contract_move_remove_and_stash_paths (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "keep.txt", "keep\n", "c1");
        ContractHelpers.commit_file (h, repo, "old name.txt", "rename me\n", "c2");
        ContractHelpers.commit_file (h, repo, "gone.txt", "gone\n", "c3");
        ContractHelpers.commit_file (h, repo, "cached.txt", "cached\n", "c4");

        // 1. Tracked file: rename is staged. Untracked file: renamed on disk only.
        h.write_file (repo, "loose.txt", "loose\n");
        TestAsync.run ((done) => {
            h.ops.move_path.begin (repo, "old name.txt", "dir/new name.txt", null, (o, r) => {
                try {
                    h.ops.move_path.end (r);
                    h.ops.move_path.begin (repo, "loose.txt", "loose2.txt", null, (o2, r2) => {
                        try { h.ops.move_path.end (r2); done (); } catch (GLib.Error e) { done (e); }
                    });
                } catch (GLib.Error e) { done (e); }
            });
        });
        var s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.contains ("R old name.txt->dir/new name.txt"));
        assert (s.contains ("? loose2.txt"));
        assert (!s.contains ("? loose.txt"));

        // Renaming onto an existing file fails and changes nothing.
        GLib.Error? err = null;
        TestAsync.run ((done) => {
            h.ops.move_path.begin (repo, "keep.txt", "gone.txt", null, (o, r) => {
                try { h.ops.move_path.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err != null);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "gone.txt") == "gone\n");

        // 2. Remove: deleted from index and disk, or kept on disk as untracked.
        var gone = TestHelpers.str_list ({ "gone.txt" });
        var cached = TestHelpers.str_list ({ "cached.txt" });
        TestAsync.run ((done) => {
            h.ops.remove_paths.begin (repo, gone, false, null, (o, r) => {
                try {
                    h.ops.remove_paths.end (r);
                    h.ops.remove_paths.begin (repo, cached, true, null, (o2, r2) => {
                        try { h.ops.remove_paths.end (r2); done (); } catch (GLib.Error e) { done (e); }
                    });
                } catch (GLib.Error e) { done (e); }
            });
        });
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
        assert (s.contains ("D gone.txt"));
        assert (s.contains ("D cached.txt"));
        assert (s.contains ("? cached.txt"));
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "cached.txt") == "cached\n");

        // 3. Stash only the selected paths; other changes stay.
        var repo2 = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo2, "a.txt", "a1\n", "c1");
        ContractHelpers.commit_file (h, repo2, "b.txt", "b1\n", "c2");
        h.write_file (repo2, "a.txt", "a2\n");
        h.write_file (repo2, "b.txt", "b2\n");
        TestAsync.run ((done) => {
            h.ops.stash_push_paths.begin (repo2, "only a", TestHelpers.str_list ({ "a.txt" }), false, null, (o, r) => {
                try { h.ops.stash_push_paths.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        s = ContractHelpers.status_set (ContractHelpers.status_of (h, repo2));
        assert (s.size == 1 && s.contains ("M b.txt"));
        assert (read_blob_str (h, repo2, BlobKind.WORKTREE, "a.txt") == "a1\n");
        var stashes = stashes_of (h, repo2);
        assert (stashes.size == 1);
        assert ("only a" in stashes.get (0).message);

        // A path without changes has nothing to stash.
        err = null;
        TestAsync.run ((done) => {
            h.ops.stash_push_paths.begin (repo2, null, TestHelpers.str_list ({ "a.txt" }), false, null, (o, r) => {
                try { h.ops.stash_push_paths.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        assert (err is GitError.NOTHING_TO_COMMIT);
    }

    private static void contract_format_patch (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        Oid c1 = ContractHelpers.commit_file (h, repo, "a.txt", "a\n", "First patch");
        Oid c2 = ContractHelpers.commit_file (h, repo, "b.txt", "b\n", "Second: patch!");
        string out_path = "";
        try {
            out_path = DirUtils.make_tmp ("nogit-contract-patches-XXXXXX");
        } catch (GLib.Error e) {
            error (e.message);
        }
        var commits = new Gee.ArrayList<Oid?> ();
        commits.add (c1);
        commits.add (c2);
        Gee.List<string>? written = null;
        TestAsync.run ((done) => {
            h.ops.format_patch.begin (repo, commits, GLib.File.new_for_path (out_path), null, (o, r) => {
                try { written = h.ops.format_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (written != null && written.size == 2);
        assert (GLib.Path.get_basename (written.get (0)) == "0001-First-patch.patch");
        assert (GLib.Path.get_basename (written.get (1)) == "0002-Second-patch.patch");
        string text;
        try {
            FileUtils.get_contents (written.get (1), out text);
        } catch (GLib.Error e) {
            error (e.message);
        }
        assert ("Subject: [PATCH] Second: patch!" in text);
        assert (c2.hex in text);
        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (out_path));
        } catch (GLib.Error e) {}
    }

    private static void contract_history (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        Oid c1 = ContractHelpers.commit_file (h, repo, "file.txt", "c1\n", "c1");
        Oid c2 = ContractHelpers.commit_file (h, repo, "f2.txt", "step2\n", "c2");
        Oid c3 = ContractHelpers.commit_file (h, repo, "f2.txt", "step3\n", "c3");

        // 1. Soft reset c3 -> c2 keeps c3 change staged
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c2, ResetMode.SOFT, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c2));
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("M f2.txt"));
        assert (read_blob_str (h, repo, BlobKind.INDEX, "f2.txt") == "step3\n");

        // 2. Mixed reset c2 -> c1 moves HEAD & index to c1, keeps step3 in worktree
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c1, ResetMode.MIXED, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (Oid.equal (ContractHelpers.head_of (h, repo).oid, c1));
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("? f2.txt"));
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "f2.txt") == "step3\n");

        // 3. Hard reset back to c2 restores f2.txt, then hard reset to c1 clears tracked f2.txt while keeping untracked
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c2, ResetMode.HARD, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "f2.txt") == "step2\n");

        h.write_file (repo, "keep_untr.txt", "keep\n");
        TestAsync.run ((done) => {
            h.ops.reset.begin (repo, c1, ResetMode.HARD, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ContractHelpers.status_set (ContractHelpers.status_of (h, repo)).contains ("? keep_untr.txt"));
        assert (ContractHelpers.status_of (h, repo).entries.size == 1);
        h.delete_file (repo, "keep_untr.txt");

        // 4. Recyclable commits & LogQuery.include_reflog find c2 & c3, excluding live stashes
        h.write_file (repo, "file.txt", "stashed-work\n");
        TestAsync.run ((done) => {
            h.ops.stash_push.begin (repo, "live stash", true, false, null, (o, r) => {
                try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var stashes = stashes_of (h, repo);
        assert (stashes.size == 1);
        Oid stash0_oid = stashes.get (0).oid;

        Gee.Set<string>? rec = null;
        TestAsync.run ((done) => {
            h.backend.recyclable_commits.begin (repo, null, (o, r) => {
                try { rec = h.backend.recyclable_commits.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rec != null && rec.size == 2);
        assert (rec.contains (c2.hex) && rec.contains (c3.hex) && !rec.contains (c1.hex));
        assert (!rec.contains (stash0_oid.hex));

        var norm_log = ContractHelpers.log_of (h, repo, new LogQuery ());
        assert (norm_log.size == 1 && Oid.equal (norm_log.get (0).oid, c1));

        var reflog_commits = ContractHelpers.log_of (h, repo, new LogQuery () { include_reflog = true });
        assert (reflog_commits.size == 3);
        foreach (var cm in reflog_commits) {
            assert (!Oid.equal (cm.oid, stash0_oid));
        }

        TestAsync.run ((done) => {
            h.ops.stash_drop.begin (repo, 0, null, stash0_oid, (o, r) => {
                try { h.ops.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // 5. Clean revert removes added file & records Revert subject
        Oid add_other = ContractHelpers.commit_file (h, repo, "other.txt", "v1\n", "add other");
        OpStatus rev_ok = OpStatus.CONFLICTS;
        TestAsync.run ((done) => {
            h.ops.revert.begin (repo, add_other, null, (o, r) => {
                try { rev_ok = h.ops.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rev_ok == OpStatus.OK);
        assert (ContractHelpers.status_of (h, repo).entries.size == 0);
        var log_after_rev = ContractHelpers.log_of (h, repo, new LogQuery () { max_count = 1 });
        assert (log_after_rev.size == 1 && "Revert \"add other\"" in log_after_rev.get (0).subject);

        // 6. Conflicting revert enters REVERTING state; abort_operation restores CLEAN & worktree
        Oid edit_a = ContractHelpers.commit_file (h, repo, "rev_c.txt", "val-a\n", "edit a");
        ContractHelpers.commit_file (h, repo, "rev_c.txt", "val-b\n", "edit b");

        OpStatus rev_conf = OpStatus.OK;
        TestAsync.run ((done) => {
            h.ops.revert.begin (repo, edit_a, null, (o, r) => {
                try { rev_conf = h.ops.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rev_conf == OpStatus.CONFLICTS);
        assert (state_of (h, repo) == RepoState.REVERTING);

        ConflictSet? confs = null;
        TestAsync.run ((done) => {
            h.backend.conflicts.begin (repo, null, (o, r) => {
                try { confs = h.backend.conflicts.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (confs != null && confs.entries.size == 1 && confs.entries.get (0).path == "rev_c.txt");

        TestAsync.run ((done) => {
            h.ops.abort_operation.begin (repo, null, (o, r) => {
                try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (state_of (h, repo) == RepoState.CLEAN);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "rev_c.txt") == "val-b\n");
    }

    private static OperationState op_state_of (BackendHarness h, RepoInfo r, StatusSnapshot snap) {
        OperationState? op = null;
        TestAsync.run ((done) => {
            h.backend.operation_state.begin (r, snap, null, (o, res) => {
                try { op = h.backend.operation_state.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (op != null);
        return op;
    }

    private static ConflictSet conflicts_of (BackendHarness h, RepoInfo r) {
        ConflictSet? cset = null;
        TestAsync.run ((done) => {
            h.backend.conflicts.begin (r, null, (o, res) => {
                try { cset = h.backend.conflicts.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cset != null);
        return cset;
    }

    private static bool worktree_has (BackendHarness h, RepoInfo r, string path) {
        bool exists = false;
        TestAsync.run ((done) => {
            h.backend.read_blob.begin (r, new BlobSpec (BlobKind.WORKTREE, path), null, (o, res) => {
                try {
                    h.backend.read_blob.end (res);
                    exists = true;
                } catch (GLib.Error e) {
                    exists = false;
                }
                done ();
            });
        });
        return exists;
    }

    private static void contract_sequencer_merge (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "f.txt", "base\n", "Base");
        ContractHelpers.commit_file (h, repo, "du.txt", "base\n", "Base DU");

        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "topic", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "f.txt", "topic\n", "Topic f");
        ContractHelpers.commit_file (h, repo, "du.txt", "theirs\n", "Theirs du");

        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "f.txt", "main\n", "Main f");
        h.delete_file (repo, "du.txt");
        TestAsync.run ((done) => {
            h.ops.stage_all.begin (repo, null, (o, r) => {
                try { h.ops.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.commit.begin (repo, new CommitRequest () { message = "Main rm du" }, null, (o, r) => {
                try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        // 1. FF_ONLY fails on diverged branch
        GLib.Error? ff_err = null;
        TestAsync.run ((done) => {
            var req = new MergeRequest () { target = "topic", mode = MergeMode.FF_ONLY };
            h.ops.merge.begin (repo, req, null, (o, r) => {
                try { h.ops.merge.end (r); } catch (GLib.Error e) { ff_err = e; }
                done ();
            });
        });
        assert (ff_err is GitError.NOT_FAST_FORWARD);

        // 2. SQUASH conflict enters SQUASH_MERGING -> abort returns to CLEAN
        SequenceResult? sq_res = null;
        TestAsync.run ((done) => {
            var req = new MergeRequest () { target = "topic", mode = MergeMode.SQUASH };
            h.ops.merge.begin (repo, req, null, (o, r) => {
                try { sq_res = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sq_res != null && sq_res.status == SequenceStatus.CONFLICTS);
        assert (state_of (h, repo) == RepoState.SQUASH_MERGING);
        TestAsync.run ((done) => {
            h.ops.abort_operation.begin (repo, null, (o, r) => {
                try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (state_of (h, repo) == RepoState.CLEAN);

        // 3. Regular merge conflict -> operation_state -> restore -> resolve -> commit -> CLEAN
        SequenceResult? m_res = null;
        TestAsync.run ((done) => {
            h.ops.merge.begin (repo, new MergeRequest () { target = "topic", mode = MergeMode.DEFAULT }, null, (o, r) => {
                try { m_res = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
        assert (state_of (h, repo) == RepoState.MERGING);
        var snap = ContractHelpers.status_of (h, repo);
        assert (snap.conflict_count == 2);
        var op = op_state_of (h, repo, snap);
        assert (op.kind == RepoState.MERGING && op.conflict_count == 2 && op.needs_commit);

        TestAsync.run ((done) => {
            h.ops.restore_conflict.begin (repo, "f.txt", null, (o, r) => {
                try { h.ops.restore_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert ("|||||||" in read_blob_str (h, repo, BlobKind.WORKTREE, "f.txt"));

        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "f.txt", ConflictResolution.with_content (new GLib.Bytes ("merged\n".data)), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "du.txt", ConflictResolution.use_current (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (ContractHelpers.status_of (h, repo).conflict_count == 0);
        assert (!worktree_has (h, repo, "du.txt"));

        GLib.Error? restore_err = null;
        TestAsync.run ((done) => {
            h.ops.restore_conflict.begin (repo, "f.txt", null, (o, r) => {
                try { h.ops.restore_conflict.end (r); } catch (GLib.Error e) { restore_err = e; }
                done ();
            });
        });
        assert (restore_err is GitError.CONFLICT);

        TestAsync.run ((done) => {
            h.ops.commit.begin (repo, new CommitRequest () { message = "Merge topic" }, null, (o, r) => {
                try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (state_of (h, repo) == RepoState.CLEAN);
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "f.txt") == "merged\n");
    }

    private static void contract_sequencer_conflicts (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "two.txt",
            "h1\nbase-1\nmid\n" + string.nfill (20, 'x') + "\nbase-2\nend\n", "Base");
        ContractHelpers.commit_file (h, repo, "du.txt", "du-base\n", "Base DU");
        ContractHelpers.commit_file (h, repo, "dt.txt", "dt-base\n", "Base DT");
        ContractHelpers.commit_file (h, repo, "ba.txt", "ba-base\n", "Base BA");

        TestAsync.run ((done) => {
            h.ops.create_branch.begin (repo, "topic", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "two.txt",
            "h1\ntopic-1\nmid\n" + string.nfill (20, 'x') + "\ntopic-2\nend\n", "Topic 2-region");
        ContractHelpers.commit_file (h, repo, "du.txt", "du-topic\n", "Topic modify DU");
        h.delete_file (repo, "dt.txt");
        TestAsync.run ((done) => {
            h.ops.stage_all.begin (repo, null, (o, r) => {
                try { h.ops.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.commit.begin (repo, new CommitRequest () { message = "Topic rm dt" }, null, (o, r) => {
                try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "ba.txt", "ba-topic\n", "Topic BA");

        TestAsync.run ((done) => {
            h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "two.txt",
            "h1\nmain-1\nmid\n" + string.nfill (20, 'x') + "\nmain-2\nend\n", "Main 2-region");
        h.delete_file (repo, "du.txt");
        TestAsync.run ((done) => {
            h.ops.stage_all.begin (repo, null, (o, r) => {
                try { h.ops.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.commit.begin (repo, new CommitRequest () { message = "Main rm du" }, null, (o, r) => {
                try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, repo, "dt.txt", "dt-main\n", "Main modify DT");
        ContractHelpers.commit_file (h, repo, "ba.txt", "ba-main\n", "Main BA");

        SequenceResult? mr = null;
        TestAsync.run ((done) => {
            h.ops.merge.begin (repo, new MergeRequest () { target = "topic" }, null, (o, r) => {
                try { mr = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (mr != null && mr.status == SequenceStatus.CONFLICTS);

        ConflictEntry? two_entry = null;
        foreach (var e in conflicts_of (h, repo).entries) {
            if (e.path == "two.txt") {
                two_entry = e;
                break;
            }
        }
        assert (two_entry != null);

        Gee.ArrayList<Gee.ArrayList<string>?>? bases = null;
        TestAsync.run ((done) => {
            h.ops.conflict_base_regions.begin (repo, two_entry, null, (o, r) => {
                try { bases = h.ops.conflict_base_regions.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (bases != null && bases.size == 2);
        assert (bases.get (0) != null && bases.get (0).get (0) == "base-1");
        assert (bases.get (1) != null && bases.get (1).get (0) == "base-2");

        h.write_file (repo, "two.txt", "manually mangled\n");
        TestAsync.run ((done) => {
            h.ops.restore_conflict.begin (repo, "two.txt", null, (o, r) => {
                try { h.ops.restore_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        string restored = read_blob_str (h, repo, BlobKind.WORKTREE, "two.txt");
        assert ("<<<<<<<" in restored && "base-1" in restored);

        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "du.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "du.txt") == "du-topic\n");

        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "dt.txt", ConflictResolution.use_current (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "dt.txt") == "dt-main\n");

        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "ba.txt", ConflictResolution.delete_file (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (!worktree_has (h, repo, "ba.txt"));

        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (repo, "two.txt", ConflictResolution.with_content (new GLib.Bytes ("resolved\n".data)), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (conflicts_of (h, repo).entries.size == 0);
    }

    private static void contract_sequencer_rebase_cp_revert (BackendHarness h) {
        // 1. Rebase conflict -> abort restores head -> re-run -> resolve -> continue -> OK
        var rb = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, rb, "f.txt", "base\n", "Base");
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (rb, "feat", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, rb, "c1.txt", "1\n", "C1");
        ContractHelpers.commit_file (h, rb, "f.txt", "feat\n", "C2 conflict");
        ContractHelpers.commit_file (h, rb, "c3.txt", "3\n", "C3");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (rb, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, rb, "f.txt", "main\n", "Main f");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (rb, new SwitchTarget.local ("feat"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid pre_rb_head = ContractHelpers.head_of (h, rb).oid;

        SequenceResult? rb_res = null;
        TestAsync.run ((done) => {
            h.ops.rebase.begin (rb, new RebaseRequest () { upstream = "main" }, null, null, (o, r) => {
                try { rb_res = h.ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rb_res != null && rb_res.status == SequenceStatus.CONFLICTS && rb_res.step == 2 && rb_res.total == 3);
        var rb_state = state_of (h, rb);
        assert (rb_state == RepoState.REBASING || rb_state == RepoState.REBASE_INTERACTIVE);

        TestAsync.run ((done) => {
            h.ops.abort_operation.begin (rb, null, (o, r) => {
                try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (state_of (h, rb) == RepoState.CLEAN && Oid.equal (ContractHelpers.head_of (h, rb).oid, pre_rb_head));

        TestAsync.run ((done) => {
            h.ops.rebase.begin (rb, new RebaseRequest () { upstream = "main" }, null, null, (o, r) => {
                try { rb_res = h.ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rb_res.status == SequenceStatus.CONFLICTS);
        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (rb, "f.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        SequenceResult? cont_res = null;
        TestAsync.run ((done) => {
            h.ops.continue_operation.begin (rb, null, (o, r) => {
                try { cont_res = h.ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cont_res != null && cont_res.status == SequenceStatus.OK && state_of (h, rb) == RepoState.CLEAN);

        // 2. Cherry-pick: merge commit needs mainline, multi-commit + autostash + conflict + empty skip
        var cp = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, cp, "base.txt", "base\n", "Base");
        Oid base_oid = ContractHelpers.head_of (h, cp).oid;
        TestAsync.run ((done) => {
            h.ops.create_branch.begin (cp, "side", "HEAD", true, null, (o, r) => {
                try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid s1 = ContractHelpers.commit_file (h, cp, "base.txt", "side1\n", "Side 1");
        Oid s2 = ContractHelpers.commit_file (h, cp, "extra.txt", "extra\n", "Side 2");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (cp, new SwitchTarget.local ("main"), null, (o, r) => {
                try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, cp, "other.txt", "o\n", "Main other");
        TestAsync.run ((done) => {
            h.ops.merge.begin (cp, new MergeRequest () { target = "side", mode = MergeMode.NO_FF }, null, (o, r) => {
                try { h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Oid merge_oid = ContractHelpers.head_of (h, cp).oid;
        TestAsync.run ((done) => {
            h.ops.reset.begin (cp, base_oid, ResetMode.HARD, null, (o, r) => {
                try { h.ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        ContractHelpers.commit_file (h, cp, "base.txt", "main\n", "Main base");

        GLib.Error? mm_err = null;
        TestAsync.run ((done) => {
            var req = new CherryPickRequest ();
            req.commits.add (merge_oid);
            h.ops.cherry_pick.begin (cp, req, null, null, (o, r) => {
                try { h.ops.cherry_pick.end (r); } catch (GLib.Error e) { mm_err = e; }
                done ();
            });
        });
        assert (mm_err is GitError.MERGE_COMMIT_NEEDS_MAINLINE);

        h.write_file (cp, "dirty.txt", "local wip\n");
        SequenceResult? cp_res = null;
        TestAsync.run ((done) => {
            var req = new CherryPickRequest () { autostash = true, append_origin = true };
            req.commits.add (s1);
            req.commits.add (s2);
            h.ops.cherry_pick.begin (cp, req, null, null, (o, r) => {
                try { cp_res = h.ops.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.CONFLICTS);
        TestAsync.run ((done) => {
            h.ops.resolve_conflict.begin (cp, "base.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.continue_operation.begin (cp, null, (o, r) => {
                try { cp_res = h.ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.OK);
        assert (read_blob_str (h, cp, BlobKind.WORKTREE, "dirty.txt") == "local wip\n");
        assert (state_of (h, cp) == RepoState.CLEAN);
        h.delete_file (cp, "dirty.txt");

        Oid cp_head = ContractHelpers.head_of (h, cp).oid;
        TestAsync.run ((done) => {
            var req = new CherryPickRequest ();
            req.commits.add (cp_head);
            h.ops.cherry_pick.begin (cp, req, null, null, (o, r) => {
                try { cp_res = h.ops.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.EMPTY);
        TestAsync.run ((done) => {
            h.ops.skip_operation.begin (cp, null, (o, r) => {
                try { cp_res = h.ops.skip_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cp_res != null && cp_res.status == SequenceStatus.OK && state_of (h, cp) == RepoState.CLEAN);

        // 3. revert_many with autostash + conflict restores stash on BOTH continue and abort
        foreach (bool do_abort in new bool[] { false, true }) {
            var rv = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, rv, "r.txt", "a\n", "Base");
            Oid rv_c1 = ContractHelpers.commit_file (h, rv, "r.txt", "a\nx\n", "C1 add x");
            Oid rv_tip = ContractHelpers.commit_file (h, rv, "r.txt", "a\ny\n", "C2 x to y");
            h.write_file (rv, "wip.txt", "my wip\n");
            TestAsync.run ((done) => {
                h.ops.stage.begin (rv, TestHelpers.str_list ({ "wip.txt" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            SequenceResult? rv_res = null;
            TestAsync.run ((done) => {
                var req = new RevertRequest () { autostash = true };
                req.commits.add (rv_c1);
                h.ops.revert_many.begin (rv, req, null, null, (o, r) => {
                    try { rv_res = h.ops.revert_many.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rv_res != null && rv_res.status == SequenceStatus.CONFLICTS);
            assert (!worktree_has (h, rv, "wip.txt"));

            if (do_abort) {
                TestAsync.run ((done) => {
                    h.ops.abort_operation.begin (rv, null, (o, r) => {
                        try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (Oid.equal (ContractHelpers.head_of (h, rv).oid, rv_tip));
            } else {
                TestAsync.run ((done) => {
                    h.ops.resolve_conflict.begin (rv, "r.txt", ConflictResolution.with_content (new GLib.Bytes ("a\n".data)), null, (o, r) => {
                        try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                TestAsync.run ((done) => {
                    h.ops.continue_operation.begin (rv, null, (o, r) => {
                        try { rv_res = h.ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (rv_res != null && rv_res.status == SequenceStatus.OK);
                assert ("Revert" in ContractHelpers.log_of (h, rv, new LogQuery () { max_count = 1 }).get (0).subject);
            }
            assert (read_blob_str (h, rv, BlobKind.WORKTREE, "wip.txt") == "my wip\n");
            assert (stashes_of (h, rv).size == 0);
        }
    }

    private static void contract_interactive_rebase (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-irebase-XXXXXX");

            // 1. Mismatch refused + Reorder, squash+exec amend, drop
            var repo = ContractHelpers.create_repo (h, "main");
            Oid base_oid = ContractHelpers.commit_file (h, repo, "a.txt", "base\n", "Base");
            Oid c1 = ContractHelpers.commit_file (h, repo, "f1.txt", "1\n", "Commit One");
            Oid c2 = ContractHelpers.commit_file (h, repo, "f2.txt", "2\n", "Commit Two");
            Oid c3 = ContractHelpers.commit_file (h, repo, "f3.txt", "3\n", "Commit Three");
            Oid c4 = ContractHelpers.commit_file (h, repo, "f4.txt", "4\n", "Commit Four");
            Oid c5 = ContractHelpers.commit_file (h, repo, "f5.txt", "5\n", "Commit Five");

            string bad_dir = Path.build_filename (tmp, "bad");
            var bad_files = new Gee.HashMap<string, string> ();
            bad_files.set ("expected", "%s\n".printf (c1.hex));
            bad_files.set ("todo", "pick %s\n".printf (c1.hex));
            GLib.Error? stale_err = null;
            TestAsync.run ((done) => {
                h.ops.rebase.begin (repo, new RebaseRequest () {
                    upstream = base_oid.hex,
                    interactive_dir = bad_dir,
                    interactive_plan_files = bad_files
                }, null, null, (o, r) => {
                    try { h.ops.rebase.end (r); } catch (GLib.Error e) { stale_err = e; }
                    done ();
                });
            });
            assert (stale_err != null && "History changed" in stale_err.message && state_of (h, repo) == RepoState.CLEAN);

            string pdir = Path.build_filename (tmp, "plan");
            var pf = new Gee.HashMap<string, string> ();
            pf.set ("expected", "%s\n%s\n%s\n%s\n%s\n".printf (c1.hex, c2.hex, c3.hex, c4.hex, c5.hex));
            string m_sq = Path.build_filename (pdir, "msg-1");
            string m_rw = Path.build_filename (pdir, "msg-2");
            pf.set ("msg-1", "Squashed One+Five\n\nBody kept.\n");
            pf.set ("msg-2", "Reworded Three\n");
            pf.set ("todo",
                "pick %s\nfixup %s\nexec git commit --amend --no-verify -q -F '%s'\ndrop %s\npick %s\nexec git commit --amend --no-verify -q -F '%s'\npick %s\n"
                .printf (c1.hex, c5.hex, m_sq, c2.hex, c3.hex, m_rw, c4.hex));

            SequenceResult? res = null;
            TestAsync.run ((done) => {
                h.ops.rebase.begin (repo, new RebaseRequest () {
                    upstream = base_oid.hex,
                    interactive_dir = pdir,
                    interactive_plan_files = pf
                }, null, null, (o, r) => {
                    try { res = h.ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res != null && res.status == SequenceStatus.OK && state_of (h, repo) == RepoState.CLEAN);
            assert (!worktree_has (h, repo, "f2.txt") && worktree_has (h, repo, "f5.txt"));
            var subjects = new Gee.HashSet<string> ();
            foreach (var cm in ContractHelpers.log_of (h, repo, new LogQuery () { max_count = 4 })) {
                subjects.add (cm.subject);
            }
            assert (subjects.contains ("Squashed One+Five") && subjects.contains ("Reworded Three") && subjects.contains ("Commit Four"));
            assert (!subjects.contains ("Commit Two") && !subjects.contains ("Commit Five"));

            // 2. Edit stop -> amend -> continue -> conflict -> resolve -> continue -> OK
            var er = ContractHelpers.create_repo (h, "main");
            Oid e_base = ContractHelpers.commit_file (h, er, "shared.txt", "v0\n", "Init");
            Oid ec1 = ContractHelpers.commit_file (h, er, "shared.txt", "v1\n", "EditTarget");
            Oid ec2 = ContractHelpers.commit_file (h, er, "other.txt", "o1\n", "SqHead");
            Oid ec3 = ContractHelpers.commit_file (h, er, "shared.txt", "v2\n", "SqFollower");

            string edir = Path.build_filename (tmp, "edit");
            var ef = new Gee.HashMap<string, string> ();
            ef.set ("expected", "%s\n%s\n%s\n".printf (ec1.hex, ec2.hex, ec3.hex));
            string m_es = Path.build_filename (edir, "msg-sq");
            ef.set ("msg-sq", "Final Squashed With Exec After Conflict\n");
            ef.set ("todo",
                "edit %s\npick %s\nfixup %s\nexec git commit --amend --no-verify -q -F '%s'\n"
                .printf (ec1.hex, ec2.hex, ec3.hex, m_es));

            SequenceResult? e_res = null;
            TestAsync.run ((done) => {
                h.ops.rebase.begin (er, new RebaseRequest () {
                    upstream = e_base.hex,
                    interactive_dir = edir,
                    interactive_plan_files = ef
                }, null, null, (o, r) => {
                    try { e_res = h.ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_res != null && e_res.status == SequenceStatus.STOPPED && e_res.stop_reason == OperationStopReason.EDIT);
            assert (state_of (h, er) == RepoState.REBASE_INTERACTIVE);

            h.write_file (er, "shared.txt", "v-edited-at-stop\n");
            TestAsync.run ((done) => {
                h.ops.stage.begin (er, TestHelpers.str_list ({ "shared.txt" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.commit.begin (er, new CommitRequest () { message = "EditTarget (amended)", amend = true }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            TestAsync.run ((done) => {
                h.ops.continue_operation.begin (er, null, (o, r) => {
                    try { e_res = h.ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_res != null && e_res.status == SequenceStatus.CONFLICTS);

            TestAsync.run ((done) => {
                h.ops.resolve_conflict.begin (er, "shared.txt", ConflictResolution.with_content (new GLib.Bytes ("v-resolved\n".data)), null, (o, r) => {
                    try { h.ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.continue_operation.begin (er, null, (o, r) => {
                    try { e_res = h.ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_res != null && e_res.status == SequenceStatus.OK && state_of (h, er) == RepoState.CLEAN);
            var e_subs = new Gee.HashSet<string> ();
            foreach (var cm in ContractHelpers.log_of (h, er, new LogQuery () { max_count = 3 })) {
                e_subs.add (cm.subject);
            }
            assert (e_subs.contains ("Final Squashed With Exec After Conflict"));
            assert (e_subs.contains ("EditTarget (amended)"));
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_interactive_rebase: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static ConfigSnapshot config_of (BackendHarness h, RepoInfo r) {
        ConfigSnapshot? cfg = null;
        TestAsync.run ((done) => {
            h.backend.config.begin (r, null, (o, res) => {
                try { cfg = h.backend.config.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cfg != null);
        return cfg;
    }

    private static void contract_config_remotes_and_init (BackendHarness h) {
        var repo = ContractHelpers.create_repo (h, "main");
        ContractHelpers.commit_file (h, repo, "f.txt", "1\n", "c1");

        // 1. Config set & unset (leading '-' value, idempotent double unset removes local entry)
        TestAsync.run ((done) => {
            h.ops.set_config.begin (repo, "user.name", "-Dash Local Name", null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.set_config.begin (repo, "user.email", "cfg6@example.com", null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var cfg = config_of (h, repo);
        assert (cfg.get_string ("user.name") == "-Dash Local Name");
        assert (cfg.get_string ("user.email") == "cfg6@example.com");

        TestAsync.run ((done) => {
            h.ops.set_config.begin (repo, "user.name", null, null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.set_config.begin (repo, "user.name", null, null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        cfg = config_of (h, repo);
        bool has_local_name = false;
        foreach (var e in cfg.entries) {
            if (e.scope == ConfigScope.LOCAL && e.key.ascii_down () == "user.name") {
                has_local_name = true;
            }
        }
        assert (!has_local_name);

        // 1b. Multi-valued config: replace all values, then unset with an empty list
        TestAsync.run ((done) => {
            h.ops.set_config.begin (repo, "nogit.worktree.copyFiles", "old", null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.set_config_values.begin (repo, "nogit.worktree.copyFiles", { ".env", "-dash.txt", ".vscode/" }, null, (o, r) => {
                try { h.ops.set_config_values.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var multi = config_of (h, repo).get_all ("nogit.worktree.copyFiles");
        assert (multi.size == 3);
        assert (multi[0] == ".env" && multi[1] == "-dash.txt" && multi[2] == ".vscode/");
        TestAsync.run ((done) => {
            h.ops.set_config_values.begin (repo, "nogit.worktree.copyFiles", {}, null, (o, r) => {
                try { h.ops.set_config_values.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.set_config_values.begin (repo, "nogit.worktree.copyFiles", {}, null, (o, r) => {
                try { h.ops.set_config_values.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (config_of (h, repo).get_all ("nogit.worktree.copyFiles").size == 0);

        // 2. Remotes: add / set-url / rename / remove + NOT_FOUND on missing remote
        TestAsync.run ((done) => {
            h.ops.remote_add.begin (repo, "upstream", "https://example.com/upstream.git", null, (o, r) => {
                try { h.ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (config_of (h, repo).get_string ("remote.upstream.url") == "https://example.com/upstream.git");

        TestAsync.run ((done) => {
            h.ops.remote_set_url.begin (repo, "upstream", "git@example.com:team/up.git", null, (o, r) => {
                try { h.ops.remote_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (config_of (h, repo).get_string ("remote.upstream.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            h.ops.remote_rename.begin (repo, "upstream", "mirror", null, (o, r) => {
                try { h.ops.remote_rename.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        cfg = config_of (h, repo);
        assert (cfg.get_string ("remote.upstream.url") == null);
        assert (cfg.get_string ("remote.mirror.url") == "git@example.com:team/up.git");

        TestAsync.run ((done) => {
            h.ops.remote_remove.begin (repo, "mirror", null, (o, r) => {
                try { h.ops.remote_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (config_of (h, repo).get_string ("remote.mirror.url") == null);

        GLib.Error? miss_err = null;
        TestAsync.run ((done) => {
            h.ops.remote_remove.begin (repo, "missing", null, (o, r) => {
                try { h.ops.remote_remove.end (r); } catch (GLib.Error e) { miss_err = e; }
                done ();
            });
        });
        assert (miss_err is GitError.NOT_FOUND);

        // 3. Init creates an unborn empty repo with specified branch, openable via backend.open
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-init-XXXXXX");
            var init_dir = GLib.File.new_for_path (Path.build_filename (tmp, "trunk-repo"));
            RepoInfo? inited = null;
            TestAsync.run ((done) => {
                h.ops.init.begin (init_dir, "trunk", null, (o, r) => {
                    try { inited = h.ops.init.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (inited != null && inited.work_tree.get_path () == init_dir.get_path ());

            RepoInfo? reopened = null;
            TestAsync.run ((done) => {
                h.backend.open.begin (init_dir, null, (o, r) => {
                    try { reopened = h.backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (reopened != null);
            var uh = ContractHelpers.head_of (h, reopened);
            assert (uh.unborn && uh.branch == "trunk");
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_config_remotes_and_init: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static RepoInfo create_bare (BackendHarness h, string name) {
        RepoInfo? bare = null;
        TestAsync.run ((done) => {
            h.create_bare_remote.begin (name, (o, r) => {
                try { bare = h.create_bare_remote.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (bare != null);
        return bare;
    }

    private static RepoInfo clone_repo (BackendHarness h, string url, string dir_path, CloneRequest? template = null) {
        RepoInfo? out_info = null;
        var req = new CloneRequest () {
            url = url,
            directory = GLib.File.new_for_path (dir_path)
        };
        if (template != null) {
            req.branch = template.branch;
            req.depth = template.depth;
            req.recurse_submodules = template.recurse_submodules;
            req.single_branch = template.single_branch;
            req.no_tags = template.no_tags;
        }
        TestAsync.run ((done) => {
            h.ops.clone.begin (req, null, null, null, (o, r) => {
                try { out_info = h.ops.clone.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (out_info != null);
        TestAsync.run ((done) => {
            h.ops.set_config.begin (out_info, "user.name", "Test Author", null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            h.ops.set_config.begin (out_info, "user.email", "author@example.com", null, (o, r) => {
                try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return out_info;
    }

    private static int contract_count_unpushed (BackendHarness h, RepoInfo repo, string branch) {
        int n = -1;
        TestAsync.run ((done) => {
            h.backend.count_unpushed.begin (repo, branch, null, (o, r) => {
                try { n = h.backend.count_unpushed.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return n;
    }

    private static void contract_network_fetch_and_branches (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-net-fetch-XXXXXX");
            var bare = create_bare (h, "origin");
            string bare_url = h.remote_url (bare);

            var seed = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, seed, "a.txt", "v1\n", "c1");
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (seed, "topic", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, seed, "topic.txt", "t1\n", "topic1");
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (seed, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.remote_add.begin (seed, "origin", bare_url, null, (o, r) => {
                    try { h.ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            foreach (string br in new string[] { "main", "topic" }) {
                TestAsync.run ((done) => {
                    var req = new PushRequest () {
                        remote = "origin",
                        src_ref = "refs/heads/" + br,
                        dst_ref = "refs/heads/" + br
                    };
                    h.ops.push.begin (seed, req, null, null, null, (o, r) => {
                        try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
            }

            var clone_info = clone_repo (h, bare_url, Path.build_filename (tmp, "clone1"));

            // Advance main, add new-branch, and delete topic on bare
            Oid main_v2 = ContractHelpers.commit_file (h, seed, "a.txt", "v2\n", "main-v2");
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (seed, "new-branch", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, seed, "new.txt", "n1\n", "new1");
            // count_unpushed: topic is on origin; new-branch has main-v2 and new1 that no remote has
            assert (contract_count_unpushed (h, seed, "topic") == 0);
            assert (contract_count_unpushed (h, seed, "new-branch") == 2);
            foreach (string br in new string[] { "main", "new-branch" }) {
                TestAsync.run ((done) => {
                    var req = new PushRequest () {
                        remote = "origin",
                        src_ref = "refs/heads/" + br,
                        dst_ref = "refs/heads/" + br
                    };
                    h.ops.push.begin (seed, req, null, null, null, (o, r) => {
                        try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
            }
            TestAsync.run ((done) => {
                h.ops.push_delete.begin (seed, "origin", "refs/heads/topic", null, null, null, (o, r) => {
                    try { h.ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 1. Fetch without prune updates origin/main, adds origin/new-branch, keeps origin/topic
            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin", prune = false }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var refs = ContractHelpers.refs_of (h, clone_info);
            var names = ContractHelpers.ref_names (refs);
            assert (names.contains ("refs/remotes/origin/main"));
            assert (names.contains ("refs/remotes/origin/new-branch"));
            assert (names.contains ("refs/remotes/origin/topic"));
            assert (Oid.equal (ContractHelpers.find_ref (refs, "refs/remotes/origin/main").peeled, main_v2));

            // 2. Fetch with prune removes origin/topic
            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin", prune = true }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            names = ContractHelpers.ref_names (ContractHelpers.refs_of (h, clone_info));
            assert (names.contains ("refs/remotes/origin/new-branch"));
            assert (!names.contains ("refs/remotes/origin/topic"));

            // 3. SwitchTarget.remote creates tracking local branch with upstream set
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (clone_info, new SwitchTarget.remote ("origin/new-branch"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var head = ContractHelpers.head_of (h, clone_info);
            assert (head.branch == "new-branch" && !head.detached);
            var nb_ref = ContractHelpers.find_ref (ContractHelpers.refs_of (h, clone_info), "refs/heads/new-branch");
            assert (nb_ref != null && nb_ref.upstream != null && "origin/new-branch" in nb_ref.upstream.upstream_ref);
            assert (read_blob_str (h, clone_info, BlobKind.WORKTREE, "new.txt") == "n1\n");

            // 4. delete_branch -d respects upstream reachability
            // Merged to HEAD (main) only, NOT its divergent upstream -> refused with NOT_FULLY_MERGED
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (clone_info, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Oid ahead_up = ContractHelpers.commit_file (h, clone_info, "up_diverge.txt", "u1\n", "ahead-up");
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (clone_info, "head-only", "HEAD", false, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/head-only",
                    dst_ref = "refs/heads/head-only",
                    set_upstream = true
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            TestAsync.run ((done) => {
                h.ops.switch_to.begin (seed, new SwitchTarget.local ("new-branch"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, seed, "up_extra.txt", "u2\n", "divergent upstream commit");
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/new-branch",
                    dst_ref = "refs/heads/head-only",
                    force_with_lease_oid = ahead_up.hex
                };
                h.ops.push.begin (seed, req, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin" }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Error? del_err = null;
            TestAsync.run ((done) => {
                h.ops.delete_branch.begin (clone_info, "head-only", false, null, (o, r) => {
                    try { h.ops.delete_branch.end (r); } catch (GLib.Error e) { del_err = e; }
                    done ();
                });
            });
            assert (del_err is GitError.NOT_FULLY_MERGED);
            TestAsync.run ((done) => {
                h.ops.delete_branch.begin (clone_info, "head-only", true, null, (o, r) => {
                    try { h.ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_network_fetch_and_branches: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static void contract_network_push (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-net-push-XXXXXX");
            var bare = create_bare (h, "origin");
            string bare_url = h.remote_url (bare);

            var seed = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, seed, "a.txt", "v1\n", "initial");
            TestAsync.run ((done) => {
                h.ops.remote_add.begin (seed, "origin", bare_url, null, (o, r) => {
                    try { h.ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var clone_info = clone_repo (h, bare_url, Path.build_filename (tmp, "clone1"));

            // 1. Push new branch with -u
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (clone_info, "feat/push-test", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "feat.txt", "f1\n", "feat 1");
            PushResult? res1 = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/feat/push-test",
                    dst_ref = "refs/heads/feat/push-test",
                    set_upstream = true
                }, null, null, null, (o, r) => {
                    try { res1 = h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res1 != null && res1.refs.size == 1 && res1.refs.get (0).flag == PushRefFlag.NEW);
            assert (config_of (h, clone_info).get_string ("branch.feat/push-test.merge") == "refs/heads/feat/push-test");

            // 2. Fast-forward push
            ContractHelpers.commit_file (h, clone_info, "feat.txt", "f2\n", "feat 2");
            PushResult? res_ff = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/feat/push-test",
                    dst_ref = "refs/heads/feat/push-test"
                }, null, null, null, (o, r) => {
                    try { res_ff = h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_ff != null && res_ff.refs.size >= 1 && res_ff.refs.get (0).flag == PushRefFlag.FAST_FORWARD);

            // 3. Non-FF rejection + force-with-lease stale/matching
            var refs = ContractHelpers.refs_of (h, clone_info);
            string stale_oid = ContractHelpers.find_ref (refs, "refs/remotes/origin/main").peeled.hex;

            Oid remote_main_oid = ContractHelpers.commit_file (h, seed, "seed.txt", "from seed\n", "seed main 2");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            TestAsync.run ((done) => {
                h.ops.switch_to.begin (clone_info, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "local.txt", "from clone\n", "clone main diverge");

            GLib.Error? non_ff_err = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); } catch (GLib.Error e) { non_ff_err = e; }
                    done ();
                });
            });
            assert (non_ff_err is GitError.REJECTED_NON_FF);

            GLib.Error? lease_fail_err = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    force_with_lease_oid = stale_oid
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); } catch (GLib.Error e) { lease_fail_err = e; }
                    done ();
                });
            });
            assert (lease_fail_err is GitError.REJECTED_NON_FF);

            GLib.Error? empty_lease_fail_err = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    force_with_lease_oid = ""
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); } catch (GLib.Error e) { empty_lease_fail_err = e; }
                    done ();
                });
            });
            assert (empty_lease_fail_err is GitError.REJECTED_NON_FF);

            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin" }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            PushResult? lease_ok = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    force_with_lease_oid = remote_main_oid.hex
                }, null, null, null, (o, r) => {
                    try { lease_ok = h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (lease_ok != null && lease_ok.refs.get (0).flag == PushRefFlag.FORCED);

            // Empty force_with_lease_oid succeeds once local tracking ref matches remote after fetch.
            Oid seed_rebased = ContractHelpers.commit_file (h, seed, "seed3.txt", "seed3\n", "seed branch advance");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/lease-test"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin" }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (clone_info, "lease-test", seed_rebased.hex, true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            // Advance remote lease-test from seed -> empty lease must reject until clone fetches.
            ContractHelpers.commit_file (h, seed, "seed4.txt", "seed4\n", "seed lease-test advance");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/lease-test"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "clone_lease.txt", "cl\n", "clone diverge lease-test");
            GLib.Error? empty_lease_fail2 = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/lease-test",
                    dst_ref = "refs/heads/lease-test",
                    force_with_lease_oid = ""
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); } catch (GLib.Error e) { empty_lease_fail2 = e; }
                    done ();
                });
            });
            assert (empty_lease_fail2 is GitError.REJECTED_NON_FF);
            TestAsync.run ((done) => {
                h.ops.fetch.begin (clone_info, new FetchRequest () { remote = "origin" }, null, null, null, (o, r) => {
                    try { h.ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            PushResult? empty_lease_ok = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/lease-test",
                    dst_ref = "refs/heads/lease-test",
                    force_with_lease_oid = ""
                }, null, null, null, (o, r) => {
                    try { empty_lease_ok = h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (empty_lease_ok != null && empty_lease_ok.refs.get (0).flag == PushRefFlag.FORCED);
            TestAsync.run ((done) => {
                h.ops.push_delete.begin (clone_info, "origin", "refs/heads/lease-test", null, null, null, (o, r) => {
                    try { h.ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (clone_info, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 4. Push tags (--tags) & push_delete branch and tag
            TestAsync.run ((done) => {
                h.ops.create_tag.begin (clone_info, "v1.0", "HEAD", "Release 1.0", null, (o, r) => {
                    try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            PushResult? tag_res = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (clone_info, new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    tags = true
                }, null, null, null, (o, r) => {
                    try { tag_res = h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (tag_res != null);
            bool saw_tag = false;
            foreach (var pr in tag_res.refs) {
                if (pr.dst == "refs/tags/v1.0" && pr.flag == PushRefFlag.NEW) saw_tag = true;
            }
            assert (saw_tag);

            PushResult? del_br = null;
            TestAsync.run ((done) => {
                h.ops.push_delete.begin (clone_info, "origin", "refs/heads/feat/push-test", null, null, null, (o, r) => {
                    try { del_br = h.ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (del_br != null && del_br.refs.get (0).flag == PushRefFlag.DELETED);

            PushResult? del_tag = null;
            TestAsync.run ((done) => {
                h.ops.push_delete.begin (clone_info, "origin", "refs/tags/v1.0", null, null, null, (o, r) => {
                    try { del_tag = h.ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (del_tag != null && del_tag.refs.get (0).flag == PushRefFlag.DELETED);
            var verify_clone = clone_repo (h, bare_url, Path.build_filename (tmp, "verify"));
            var vnames = ContractHelpers.ref_names (ContractHelpers.refs_of (h, verify_clone));
            assert (!vnames.contains ("refs/remotes/origin/feat/push-test") && !vnames.contains ("refs/tags/v1.0"));
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_network_push: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static void contract_network_pull_and_clone_opts (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-net-pull-XXXXXX");
            var bare = create_bare (h, "origin");
            string bare_url = h.remote_url (bare);

            var seed = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, seed, "a.txt", "base\n", "base");
            ContractHelpers.commit_file (h, seed, "shared.txt", "line1\nline2\n", "base shared");
            TestAsync.run ((done) => {
                h.ops.create_tag.begin (seed, "v1.0", "HEAD", null, null, (o, r) => {
                    try { h.ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (seed, "topic", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, seed, "topic.txt", "t1\n", "topic1");
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (seed, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.remote_add.begin (seed, "origin", bare_url, null, (o, r) => {
                    try { h.ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            foreach (string br in new string[] { "main", "topic" }) {
                TestAsync.run ((done) => {
                    h.ops.push.begin (seed, new PushRequest () {
                        remote = "origin", src_ref = "refs/heads/" + br, dst_ref = "refs/heads/" + br, tags = true
                    }, null, null, null, (o, r) => {
                        try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
            }

            // Clone with options (branch, single_branch, no_tags)
            var opts_clone = clone_repo (h, bare_url, Path.build_filename (tmp, "opts"), new CloneRequest () {
                branch = "topic",
                depth = 1,
                single_branch = true,
                no_tags = true
            });
            assert (ContractHelpers.head_of (h, opts_clone).branch == "topic");
            var opts_refs = ContractHelpers.refs_of (h, opts_clone);
            var opts_names = ContractHelpers.ref_names (opts_refs);
            assert (!opts_names.contains ("refs/remotes/origin/main"));
            assert (!opts_names.contains ("refs/tags/v1.0"));

            var clone_info = clone_repo (h, bare_url, Path.build_filename (tmp, "puller"));

            // 1. Fast-forward pull
            ContractHelpers.commit_file (h, seed, "a.txt", "ff1\n", "remote ff");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            PullResult? res_ff = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.MERGE
                }, null, null, null, (o, r) => {
                    try { res_ff = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_ff != null && res_ff.status == PullStatus.OK && res_ff.fast_forward);
            assert (read_blob_str (h, clone_info, BlobKind.WORKTREE, "a.txt") == "ff1\n");

            // 2. Diverged: ff-only fails, merge creates 2-parent merge commit
            ContractHelpers.commit_file (h, seed, "remote_only.txt", "r2\n", "remote diverge");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "local_only.txt", "l2\n", "local diverge");

            GLib.Error? ff_err = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.FF_ONLY
                }, null, null, null, (o, r) => {
                    try { h.ops.pull.end (r); } catch (GLib.Error e) { ff_err = e; }
                    done ();
                });
            });
            assert (ff_err is GitError.NOT_FAST_FORWARD);

            PullResult? res_merge = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.MERGE
                }, null, null, null, (o, r) => {
                    try { res_merge = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_merge != null && res_merge.status == PullStatus.OK && !res_merge.fast_forward);
            assert (ContractHelpers.log_of (h, clone_info, new LogQuery () { max_count = 1 }).get (0).parent_count == 2);

            // 3. Rebase pull with autostash over dirty tracked file
            ContractHelpers.commit_file (h, seed, "remote_only.txt", "r3\n", "remote rebase target");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "local_only.txt", "l3\n", "local rebase commit");
            h.write_file (clone_info, "a.txt", "dirty local change\n");

            PullResult? res_rebase = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.REBASE, autostash = true
                }, null, null, null, (o, r) => {
                    try { res_rebase = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_rebase != null && res_rebase.status == PullStatus.OK);
            assert (read_blob_str (h, clone_info, BlobKind.WORKTREE, "a.txt") == "dirty local change\n");
            TestAsync.run ((done) => {
                h.ops.discard.begin (clone_info, TestHelpers.str_list ({ "a.txt" }), false, null, (o, r) => {
                    try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 4. Conflicting merge pull -> MERGING -> abort; conflicting rebase pull -> REBASING -> abort
            ContractHelpers.commit_file (h, seed, "shared.txt", "remote conflict\n", "remote conflict");
            TestAsync.run ((done) => {
                h.ops.push.begin (seed, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, clone_info, "shared.txt", "local conflict\n", "local conflict");

            PullResult? res_mc = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.MERGE
                }, null, null, null, (o, r) => {
                    try { res_mc = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_mc != null && res_mc.status == PullStatus.CONFLICTS && state_of (h, clone_info) == RepoState.MERGING);
            TestAsync.run ((done) => {
                h.ops.abort_operation.begin (clone_info, null, (o, r) => {
                    try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            PullResult? res_rc = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (clone_info, new PullRequest () {
                    remote = "origin", branch = "main", mode = PullMode.REBASE
                }, null, null, null, (o, r) => {
                    try { res_rc = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_rc != null && res_rc.status == PullStatus.CONFLICTS);
            var rstate = state_of (h, clone_info);
            assert (rstate == RepoState.REBASING || rstate == RepoState.REBASE_INTERACTIVE);
            TestAsync.run ((done) => {
                h.ops.abort_operation.begin (clone_info, null, (o, r) => {
                    try { h.ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 5. Autostash conflict reported cleanly for both MERGE and REBASE
            foreach (var pmode in new PullMode[] { PullMode.MERGE, PullMode.REBASE }) {
                string tag = (pmode == PullMode.REBASE) ? "rb" : "mg";
                var peer = clone_repo (h, bare_url, Path.build_filename (tmp, "peer-" + tag));
                var local = clone_repo (h, bare_url, Path.build_filename (tmp, "local-" + tag));
                ContractHelpers.commit_file (h, peer, "shared.txt", "peer-" + tag + "\n", "peer edit " + tag);
                TestAsync.run ((done) => {
                    h.ops.push.begin (peer, new PushRequest () {
                        remote = "origin", src_ref = "refs/heads/main", dst_ref = "refs/heads/main"
                    }, null, null, null, (o, r) => {
                        try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                h.write_file (local, "shared.txt", "local-uncommitted-" + tag + "\n");
                PullResult? a_res = null;
                TestAsync.run ((done) => {
                    h.ops.pull.begin (local, new PullRequest () {
                        remote = "origin", branch = "main", mode = pmode, autostash = true
                    }, null, null, null, (o, r) => {
                        try { a_res = h.ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (a_res != null && a_res.status == PullStatus.AUTOSTASH_CONFLICT);
                assert ("kept in the stash" in a_res.summary);
                assert (conflicts_of (h, local).entries.size >= 1);
                assert (stashes_of (h, local).size >= 1);
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_network_pull_and_clone_opts: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static Gee.List<WorktreeInfo> worktrees_of (BackendHarness h, RepoInfo r) {
        Gee.List<WorktreeInfo>? wts = null;
        TestAsync.run ((done) => {
            h.backend.worktrees.begin (r, null, (o, res) => {
                try { wts = h.backend.worktrees.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (wts != null);
        return wts;
    }

    private static ConfigSnapshot global_config_of (BackendHarness h) {
        ConfigSnapshot? cfg = null;
        TestAsync.run ((done) => {
            h.backend.global_config.begin (null, (o, res) => {
                try { cfg = h.backend.global_config.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cfg != null);
        return cfg;
    }

    private static WorktreeInfo? find_worktree (Gee.List<WorktreeInfo> list, GLib.File path) {
        foreach (var w in list) {
            if ((w.path.get_path () ?? "") == (path.get_path () ?? "")) return w;
        }
        return null;
    }

    private static GLib.Error? try_worktree_add (BackendHarness h, RepoInfo repo, WorktreeAddRequest req) {
        GLib.Error? err = null;
        TestAsync.run ((done) => {
            h.ops.worktree_add.begin (repo, req, null, (o, r) => {
                try { h.ops.worktree_add.end (r); } catch (GLib.Error e) { err = e; }
                done ();
            });
        });
        return err;
    }

    private static void contract_worktree_modes_move_and_lock (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-wtm-XXXXXX");
            var repo = ContractHelpers.create_repo (h, "main");
            Oid c1 = ContractHelpers.commit_file (h, repo, "a.txt", "one\n", "First");
            ContractHelpers.commit_file (h, repo, "a.txt", "two\n", "Second");
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (repo, "existing", c1.hex, false, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // NEW_BRANCH from a start point
            var wt_new = GLib.File.new_for_path (Path.build_filename (tmp, "wt-new"));
            var e1 = try_worktree_add (h, repo, new WorktreeAddRequest.new_branch (wt_new, "feature/new", c1.hex));
            assert (e1 == null);
            // NEW_BRANCH with a name that exists
            var e1b = try_worktree_add (h, repo, new WorktreeAddRequest.new_branch (
                GLib.File.new_for_path (Path.build_filename (tmp, "wt-dup")), "existing", null));
            assert (e1b != null);

            // EXISTING_BRANCH
            var wt_existing = GLib.File.new_for_path (Path.build_filename (tmp, "wt-existing"));
            assert (try_worktree_add (h, repo, new WorktreeAddRequest.existing_branch (wt_existing, "existing")) == null);
            // The same branch again: it is checked out in wt-existing now
            var e2 = try_worktree_add (h, repo, new WorktreeAddRequest.existing_branch (
                GLib.File.new_for_path (Path.build_filename (tmp, "wt-again")), "existing"));
            assert (e2 is GitError.CHECKED_OUT_ELSEWHERE);
            assert ("existing" in e2.message);
            // ... and the main worktree's branch
            var e2b = try_worktree_add (h, repo, new WorktreeAddRequest.existing_branch (
                GLib.File.new_for_path (Path.build_filename (tmp, "wt-main")), "main"));
            assert (e2b is GitError.CHECKED_OUT_ELSEWHERE);

            // Switching the main worktree to a branch open elsewhere
            GLib.Error? sw_err = null;
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (repo, new SwitchTarget.local ("existing"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); } catch (GLib.Error e) { sw_err = e; }
                    done ();
                });
            });
            assert (sw_err is GitError.CHECKED_OUT_ELSEWHERE);

            // DETACHED
            var wt_detached = GLib.File.new_for_path (Path.build_filename (tmp, "wt-detached"));
            assert (try_worktree_add (h, repo, new WorktreeAddRequest.detached (wt_detached, c1.hex)) == null);

            var list = worktrees_of (h, repo);
            assert (list.size == 4);
            assert (list.get (0).is_main && list.get (0).admin_id == "");
            var w_new = find_worktree (list, wt_new);
            var w_existing = find_worktree (list, wt_existing);
            var w_detached = find_worktree (list, wt_detached);
            assert (w_new != null && w_new.branch == "feature/new" && Oid.equal (w_new.head, c1));
            assert (w_existing != null && w_existing.branch == "existing");
            assert (w_detached != null && w_detached.is_detached && w_detached.branch == null);
            assert (Oid.equal (w_detached.head, c1));
            assert (w_new.admin_id == "wt-new");
            assert (w_existing.admin_id == "wt-existing");
            assert (w_detached.admin_id == "wt-detached");

            // Lock with a reason, then unlock
            TestAsync.run ((done) => {
                h.ops.worktree_lock.begin (repo, wt_new, "on a USB stick", null, (o, r) => {
                    try { h.ops.worktree_lock.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var locked = find_worktree (worktrees_of (h, repo), wt_new);
            assert (locked != null && locked.is_locked && locked.lock_reason == "on a USB stick");
            // A locked worktree cannot be moved
            GLib.Error? mv_locked_err = null;
            TestAsync.run ((done) => {
                h.ops.worktree_move.begin (repo, wt_new, GLib.File.new_for_path (Path.build_filename (tmp, "nope")), null, (o, r) => {
                    try { h.ops.worktree_move.end (r); } catch (GLib.Error e) { mv_locked_err = e; }
                    done ();
                });
            });
            assert (mv_locked_err != null);
            TestAsync.run ((done) => {
                h.ops.worktree_unlock.begin (repo, wt_new, null, (o, r) => {
                    try { h.ops.worktree_unlock.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var unlocked = find_worktree (worktrees_of (h, repo), wt_new);
            assert (unlocked != null && !unlocked.is_locked && unlocked.lock_reason == null);

            // Move: the list shows the new folder, the admin id stays
            var wt_moved = GLib.File.new_for_path (Path.build_filename (tmp, "moved", "wt-new-moved"));
            GLib.DirUtils.create_with_parents (Path.build_filename (tmp, "moved"), 0755);
            TestAsync.run ((done) => {
                h.ops.worktree_move.begin (repo, wt_new, wt_moved, null, (o, r) => {
                    try { h.ops.worktree_move.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var after_move = worktrees_of (h, repo);
            assert (find_worktree (after_move, wt_new) == null);
            var w_moved = find_worktree (after_move, wt_moved);
            assert (w_moved != null && w_moved.branch == "feature/new" && w_moved.admin_id == "wt-new");
            RepoInfo? moved_info = null;
            TestAsync.run ((done) => {
                h.backend.open.begin (wt_moved, null, (o, r) => {
                    try { moved_info = h.backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (moved_info != null);
            assert (read_blob_str (h, moved_info, BlobKind.WORKTREE, "a.txt") == "one\n");

            // Moving or locking the main worktree is refused
            GLib.Error? main_err = null;
            TestAsync.run ((done) => {
                h.ops.worktree_lock.begin (repo, list.get (0).path, null, null, (o, r) => {
                    try { h.ops.worktree_lock.end (r); } catch (GLib.Error e) { main_err = e; }
                    done ();
                });
            });
            assert (main_err != null);
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_worktree_modes_move_and_lock: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static void contract_worktrees_and_global_config (BackendHarness h) {
        string? tmp = null;
        try {
            tmp = GLib.DirUtils.make_tmp ("nogit-contract-wt-XXXXXX");
            var repo = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, repo, "a.txt", "hello\n", "Initial");

            // 1. Worktree add -> open -> dirty refuses non-force remove -> forced remove succeeds
            string managed_root = Path.build_filename (tmp, "managed");
            var wt1_file = GLib.File.new_for_path (Path.build_filename (managed_root, "wt-1"));
            TestAsync.run ((done) => {
                h.ops.worktree_add.begin (repo, new WorktreeAddRequest.new_branch (wt1_file, "nogit/agent/demo-1"), null, (o, r) => {
                    try { h.ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            RepoInfo? wt1_info = null;
            TestAsync.run ((done) => {
                h.backend.open.begin (wt1_file, null, (o, r) => {
                    try { wt1_info = h.backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (wt1_info != null);
            assert (read_blob_str (h, wt1_info, BlobKind.WORKTREE, "a.txt") == "hello\n");

            h.write_file (wt1_info, "dirty.txt", "unsaved\n");
            GLib.Error? rm_err = null;
            TestAsync.run ((done) => {
                h.ops.worktree_remove.begin (repo, wt1_file, false, null, (o, r) => {
                    try { h.ops.worktree_remove.end (r); } catch (GLib.Error e) { rm_err = e; }
                    done ();
                });
            });
            assert (rm_err is GitError.WORKTREE_DIRTY);

            TestAsync.run ((done) => {
                h.ops.worktree_remove.begin (repo, wt1_file, true, null, (o, r) => {
                    try { h.ops.worktree_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 2. worktree_prune limited strictly to only_under_prefix
            var wt_managed_prunable = GLib.File.new_for_path (Path.build_filename (managed_root, "wt-gone"));
            var wt_external_prunable = GLib.File.new_for_path (Path.build_filename (tmp, "external-gone"));
            TestAsync.run ((done) => {
                h.ops.worktree_add.begin (repo, new WorktreeAddRequest.new_branch (wt_managed_prunable, "nogit/agent/gone-1"), null, (o, r) => {
                    try { h.ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.worktree_add.begin (repo, new WorktreeAddRequest.new_branch (wt_external_prunable, "user/external-branch"), null, (o, r) => {
                    try { h.ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            h.remove_worktree_dir (repo, wt_managed_prunable);
            h.remove_worktree_dir (repo, wt_external_prunable);

            TestAsync.run ((done) => {
                h.ops.worktree_prune.begin (repo, GLib.File.new_for_path (managed_root), null, (o, r) => {
                    try { h.ops.worktree_prune.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            bool saw_managed = false;
            bool saw_external = false;
            foreach (var w in worktrees_of (h, repo)) {
                string wp = w.path.get_path () ?? "";
                if (wp == wt_managed_prunable.get_path ()) saw_managed = true;
                if (wp == wt_external_prunable.get_path ()) saw_external = true;
            }
            assert (!saw_managed);
            assert (saw_external);

            // 3. set_global_config + unset + global_config
            TestAsync.run ((done) => {
                h.ops.set_global_config.begin ("user.email", "stage8@example.com", null, (o, r) => {
                    try { h.ops.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (global_config_of (h).get_string ("user.email") == "stage8@example.com");

            TestAsync.run ((done) => {
                h.ops.set_global_config.begin ("user.email", null, null, (o, r) => {
                    try { h.ops.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (global_config_of (h).get_string ("user.email") == null);
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_worktrees_and_global_config: %s", e.message);
        } finally {
            if (tmp != null) TestHelpers.remove_tree (tmp);
        }
    }

    private static Gee.List<SubmoduleInfo> submodules_of (BackendHarness h, RepoInfo r) throws GLib.Error {
        Gee.List<SubmoduleInfo>? list = null;
        TestAsync.run ((done) => {
            h.backend.submodules.begin (r, null, (o, res) => {
                try { list = h.backend.submodules.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (list != null);
        return list;
    }

    private static SubmoduleInfo? find_submodule (Gee.List<SubmoduleInfo> list, string path) {
        foreach (var sm in list) {
            if (sm.path == path) return sm;
        }
        return null;
    }

    private static void contract_submodules (BackendHarness h) {
        try {
            var sub_src = ContractHelpers.create_repo (h, "develop");
            Oid sub_v1 = ContractHelpers.commit_file (h, sub_src, "s.txt", "s1\n", "Sub v1");
            var sub_bare = create_bare (h, "sub");
            string sub_url = h.remote_url (sub_bare);
            TestAsync.run ((done) => {
                h.ops.remote_add.begin (sub_src, "origin", sub_url, null, (o, r) => {
                    try { h.ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.push.begin (sub_src, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/develop", dst_ref = "refs/heads/develop"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var parent = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, parent, "p.txt", "p1\n", "Parent init");
            TestAsync.run ((done) => {
                h.ops.set_config.begin (parent, "protocol.file.allow", "always", null, (o, r) => {
                    try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 1. Add submodule with branch and commit in parent.
            TestAsync.run ((done) => {
                h.ops.submodule_add.begin (parent, sub_url, "libs/mod", "develop", null, true, null, null, null, (o, r) => {
                    try { h.ops.submodule_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.commit.begin (parent, new CommitRequest () { message = "Add libs/mod" }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var sms = submodules_of (h, parent);
            var sm = find_submodule (sms, "libs/mod");
            assert (sm != null);
            assert (sm.recorded_oid != null && Oid.equal ((Oid) sm.recorded_oid, sub_v1));
            assert (sm.head_oid != null && Oid.equal ((Oid) sm.head_oid, sub_v1));
            assert (sm.state == SubmoduleState.SYNCED);

            // 2. Push new commit to submodule bare remote -> REMOTE_CHECKOUT updates to it.
            Oid sub_v2 = ContractHelpers.commit_file (h, sub_src, "s.txt", "s2\n", "Sub v2");
            TestAsync.run ((done) => {
                h.ops.push.begin (sub_src, new PushRequest () {
                    remote = "origin", src_ref = "refs/heads/develop", dst_ref = "refs/heads/develop"
                }, null, null, null, (o, r) => {
                    try { h.ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.submodule_init_update.begin (
                    parent, { "libs/mod" }, true, true, SubmoduleUpdateMode.REMOTE_CHECKOUT, 2, null, null, null, (o, r) => {
                        try { h.ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });
            RepoInfo? mod_repo = null;
            var mod_dir = parent.work_tree.get_child ("libs").get_child ("mod");
            TestAsync.run ((done) => {
                h.backend.open.begin (mod_dir, null, (o, r) => {
                    try { mod_repo = h.backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (mod_repo != null);
            TestAsync.run ((done) => {
                h.ops.set_config.begin (mod_repo, "user.name", "Contract Test", null, (o, r) => {
                    try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.set_config.begin (mod_repo, "user.email", "contract@example.com", null, (o, r) => {
                    try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var mod_head = ContractHelpers.head_of (h, mod_repo);
            assert (mod_head.oid != null && Oid.equal ((Oid) mod_head.oid, sub_v2));

            // 3. Update back to recorded commit.
            TestAsync.run ((done) => {
                h.ops.submodule_init_update.begin (
                    parent, { "libs/mod" }, false, true, SubmoduleUpdateMode.RECORDED, 2, null, null, null, (o, r) => {
                        try { h.ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });
            mod_head = ContractHelpers.head_of (h, mod_repo);
            assert (mod_head.oid != null && Oid.equal ((Oid) mod_head.oid, sub_v1));

            // 4. Set branch + default, set URL + sync.
            TestAsync.run ((done) => {
                h.ops.submodule_set_branch.begin (parent, "libs/mod", "release", null, (o, r) => {
                    try { h.ops.submodule_set_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            sm = find_submodule (submodules_of (h, parent), "libs/mod");
            assert (sm != null && sm.branch == "release");

            TestAsync.run ((done) => {
                h.ops.submodule_set_branch.begin (parent, "libs/mod", null, null, (o, r) => {
                    try { h.ops.submodule_set_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            sm = find_submodule (submodules_of (h, parent), "libs/mod");
            assert (sm != null && (sm.branch == null || sm.branch == ""));

            TestAsync.run ((done) => {
                h.ops.submodule_set_url.begin (parent, "libs/mod", sub_url, null, (o, r) => {
                    try { h.ops.submodule_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.submodule_sync.begin (parent, "libs/mod", true, null, (o, r) => {
                    try { h.ops.submodule_sync.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.stage.begin (parent, TestHelpers.str_list ({ ".gitmodules" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.commit.begin (parent, new CommitRequest () { message = "Sync config" }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 5. Deinit cleanly -> UNINITIALIZED, then re-init with RECORDED -> SYNCED.
            TestAsync.run ((done) => {
                h.ops.submodule_deinit.begin (parent, "libs/mod", false, null, (o, r) => {
                    try { h.ops.submodule_deinit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            sm = find_submodule (submodules_of (h, parent), "libs/mod");
            assert (sm != null && sm.state == SubmoduleState.UNINITIALIZED);

            TestAsync.run ((done) => {
                h.ops.submodule_init_update.begin (
                    parent, { "libs/mod" }, true, true, SubmoduleUpdateMode.RECORDED, 2, null, null, null, (o, r) => {
                        try { h.ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });
            sm = find_submodule (submodules_of (h, parent), "libs/mod");
            assert (sm != null && sm.state == SubmoduleState.SYNCED);

            // 6. Create submodule pointer conflict via merge, and resolve_submodule_conflict.
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (parent, "branch-b", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Oid oid_b = ContractHelpers.commit_file (h, mod_repo, "b.txt", "b\n", "Commit B");
            TestAsync.run ((done) => {
                h.ops.stage.begin (parent, TestHelpers.str_list ({ "libs/mod" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.commit.begin (parent, new CommitRequest () { message = "Move mod B" }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            TestAsync.run ((done) => {
                h.ops.switch_to.begin (parent, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (mod_repo, new SwitchTarget.detached (sub_v1), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, mod_repo, "a.txt", "a\n", "Commit A");
            TestAsync.run ((done) => {
                h.ops.stage.begin (parent, TestHelpers.str_list ({ "libs/mod" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.ops.commit.begin (parent, new CommitRequest () { message = "Move mod A" }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            SequenceResult? m_res = null;
            TestAsync.run ((done) => {
                h.ops.merge.begin (parent, new MergeRequest () { target = "branch-b" }, null, (o, r) => {
                    try { m_res = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
            assert (conflicts_of (h, parent).entries.size > 0);

            TestAsync.run ((done) => {
                h.ops.resolve_submodule_conflict.begin (parent, "libs/mod", oid_b, true, null, (o, r) => {
                    try { h.ops.resolve_submodule_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (conflicts_of (h, parent).entries.size == 0);
            mod_head = ContractHelpers.head_of (h, mod_repo);
            assert (mod_head.oid != null && Oid.equal ((Oid) mod_head.oid, oid_b));
            TestAsync.run ((done) => {
                h.ops.commit.begin (parent, new CommitRequest () { message = "Merge branch-b" }, null, (o, r) => {
                    try { h.ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 7. Remove submodule cleanly without trashing .git/modules.
            TestAsync.run ((done) => {
                h.ops.submodule_remove.begin (parent, "libs/mod", true, false, null, (o, r) => {
                    try { h.ops.submodule_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (find_submodule (submodules_of (h, parent), "libs/mod") == null);
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_submodules: %s", e.message);
        }
    }

    private static Gee.List<Commit> log_query_of (BackendHarness h, RepoInfo r, LogQuery q) throws GLib.Error {
        var col = new ContractCommitCollector ();
        TestAsync.run ((done) => {
            h.backend.log.begin (r, q, col, null, (o, res) => {
                try { h.backend.log.end (res); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return col.items;
    }

    private static void contract_reads_history_and_blobs (BackendHarness h) {
        try {
            var repo = ContractHelpers.create_repo (h, "main");
            Oid c1 = ContractHelpers.commit_file (h, repo, "a.txt", "l1\nl2\nl3\nl4\nl5\n", "Commit 1");
            Oid c2 = ContractHelpers.commit_file (h, repo, "a.txt", "l1\nl2-edit\nl3\nl4\nl5\n", "Commit 2");
            ContractHelpers.commit_file (h, repo, "x.txt", "x\n", "Commit 3");
            ContractHelpers.commit_file (h, repo, "y.txt", "y\n", "Commit 4");

            TestAsync.run ((done) => {
                h.ops.create_branch.begin (repo, "topic", c2.hex, true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Oid topic_c = ContractHelpers.commit_file (h, repo, "topic.txt", "topic\n", "Topic commit");
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Oid main_tip = ContractHelpers.head_of (h, repo).oid;

            // refs + status (staged + unstaged + untracked)
            var refs = ContractHelpers.refs_of (h, repo);
            assert (ContractHelpers.find_ref (refs, "refs/heads/main") != null);
            assert (ContractHelpers.find_ref (refs, "refs/heads/topic") != null);

            h.write_file (repo, "a.txt", "l1\nl2-staged\nl3\nl4\nl5\n");
            TestAsync.run ((done) => {
                h.ops.stage.begin (repo, TestHelpers.str_list ({ "a.txt" }), null, (o, r) => {
                    try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            h.write_file (repo, "a.txt", "l1\nl2-wt\nl3\nl4\nl5\n");
            h.write_file (repo, "untracked.txt", "u\n");

            var st_set = ContractHelpers.status_set (ContractHelpers.status_of (h, repo));
            assert (st_set.contains ("MM a.txt") && st_set.contains ("? untracked.txt"));

            // log: all, skip/max_count, path filter, ranges, walk_reflogs, and GraphLayout
            var all_commits = log_query_of (h, repo, new LogQuery ());
            assert (all_commits.size == 5);

            var paged_q = new LogQuery ();
            paged_q.skip = 1;
            paged_q.max_count = 2;
            var paged = log_query_of (h, repo, paged_q);
            assert (paged.size == 2 && Oid.equal (paged.get (0).oid, all_commits.get (1).oid));

            var path_q = new LogQuery ();
            path_q.paths.add ("a.txt");
            var path_commits = log_query_of (h, repo, path_q);
            assert (path_commits.size == 2);

            var out_q = new LogQuery ();
            out_q.revisions.add ("topic..HEAD");
            assert (log_query_of (h, repo, out_q).size == 2);

            var in_q = new LogQuery ();
            in_q.revisions.add ("HEAD..topic");
            var in_commits = log_query_of (h, repo, in_q);
            assert (in_commits.size == 1 && Oid.equal (in_commits.get (0).oid, topic_c));

            int range_cnt = -1;
            TestAsync.run ((done) => {
                h.backend.count_range.begin (repo, "HEAD..topic", null, (o, r) => {
                    try { range_cnt = h.backend.count_range.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (range_cnt == 1);

            var rlog_q = new LogQuery ();
            rlog_q.walk_reflogs = true;
            var rlog_commits = log_query_of (h, repo, rlog_q);
            assert (rlog_commits.size >= 4 && rlog_commits.get (0).reflog_selector != null);

            var layout = new GraphLayout ();
            var rows = layout.add (all_commits);
            assert (rows.size == all_commits.size);

            // log_stream + paused LogStream backpressure resume
            var stream_col = new ContractCommitCollector ();
            var stream_ctl = new LogStream ();
            TestAsync.run ((done) => {
                h.backend.log_stream.begin (repo, new LogQuery (), stream_col, stream_ctl, null, (o, r) => {
                    try { h.backend.log_stream.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (stream_col.items.size == all_commits.size);

            var paused_col = new ContractCommitCollector ();
            var paused_ctl = new LogStream ();
            paused_ctl.pause ();
            bool resumed_from_idle = false;
            GLib.Timeout.add (20, () => {
                resumed_from_idle = true;
                paused_ctl.resume ();
                return GLib.Source.REMOVE;
            });
            TestAsync.run ((done) => {
                h.backend.log_stream.begin (repo, new LogQuery (), paused_col, paused_ctl, null, (o, r) => {
                    try { h.backend.log_stream.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (resumed_from_idle && paused_col.items.size == all_commits.size);

            // is_ancestor_of_any
            bool c1_in_head = false;
            bool c1_empty_tips = false;
            bool topic_in_main = true;
            bool topic_in_topic = false;
            bool bogus_anc = true;
            TestAsync.run ((done) => {
                h.backend.is_ancestor_of_any.begin (repo, c1, { "HEAD" }, null, (o, r) => {
                    try { c1_in_head = h.backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.is_ancestor_of_any.begin (repo, c1, {}, null, (o, r) => {
                    try { c1_empty_tips = h.backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.is_ancestor_of_any.begin (repo, topic_c, { "HEAD" }, null, (o, r) => {
                    try { topic_in_main = h.backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.is_ancestor_of_any.begin (repo, topic_c, { "refs/heads/topic" }, null, (o, r) => {
                    try { topic_in_topic = h.backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.is_ancestor_of_any.begin (repo, Oid.parse (string.nfill (40, 'a')), {}, null, (o, r) => {
                    try { bogus_anc = h.backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (c1_in_head && c1_empty_tips && !topic_in_main && topic_in_topic && !bogus_anc);

            // commit_details + read_blob + object_size
            var det = commit_details_of (h, repo, c2);
            assert (change_paths (det).contains ("a.txt"));

            var known_spec = new BlobSpec (BlobKind.REVISION, "a.txt", "HEAD");
            GLib.Bytes? known_bytes = null;
            int64 known_sz = -1;
            int64 missing_sz = 0;
            TestAsync.run ((done) => {
                h.backend.read_blob.begin (repo, known_spec, null, (o, r) => {
                    try { known_bytes = h.backend.read_blob.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.object_size.begin (repo, known_spec, null, (o, r) => {
                    try { known_sz = h.backend.object_size.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                h.backend.object_size.begin (repo, new BlobSpec (BlobKind.REVISION, "missing/file.txt", "HEAD"), null, (o, r) => {
                    try { missing_sz = h.backend.object_size.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (known_bytes != null && known_sz == (int64) known_bytes.get_size () && known_sz > 0);
            assert (missing_sz == -1);

            // diff: unstaged, staged, commit, range
            Gee.List<FileDiff>? wt_diffs = null;
            TestAsync.run ((done) => {
                h.backend.diff.begin (repo, new DiffSpec (), null, (o, r) => {
                    try { wt_diffs = h.backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (wt_diffs != null && wt_diffs.size == 1 && wt_diffs.get (0).hunks.size == 1);

            Gee.List<FileDiff>? idx_diffs = null;
            var idx_spec = new DiffSpec ();
            idx_spec.kind = DiffKind.INDEX_VS_HEAD;
            TestAsync.run ((done) => {
                h.backend.diff.begin (repo, idx_spec, null, (o, r) => {
                    try { idx_diffs = h.backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (idx_diffs != null && idx_diffs.size == 1 && idx_diffs.get (0).hunks.size == 1);

            Gee.List<FileDiff>? cm_diffs = null;
            var cm_spec = new DiffSpec ();
            cm_spec.kind = DiffKind.COMMIT;
            cm_spec.oid_a = c2;
            TestAsync.run ((done) => {
                h.backend.diff.begin (repo, cm_spec, null, (o, r) => {
                    try { cm_diffs = h.backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cm_diffs != null && cm_diffs.size == 1 && cm_diffs.get (0).new_path == "a.txt");

            Gee.List<FileDiff>? rng_diffs = null;
            var rng_spec = new DiffSpec ();
            rng_spec.kind = DiffKind.RANGE;
            rng_spec.oid_a = main_tip;
            rng_spec.oid_b = topic_c;
            TestAsync.run ((done) => {
                h.backend.diff.begin (repo, rng_spec, null, (o, r) => {
                    try { rng_diffs = h.backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rng_diffs != null && rng_diffs.size == 3);

            // blame + line_history
            BlameResult? blame = null;
            var bq = new BlameQuery ("a.txt");
            bq.revision = "HEAD";
            TestAsync.run ((done) => {
                h.backend.blame.begin (repo, bq, null, (o, r) => {
                    try { blame = h.backend.blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (blame != null && blame.lines.size == 5 && blame.hunks.size >= 2);
            assert (blame.lines.get (1) == "l2-edit");

            Gee.List<Commit>? lh = null;
            TestAsync.run ((done) => {
                h.backend.line_history.begin (repo, "HEAD", "a.txt", 1, 5, true, 10, null, (o, r) => {
                    try { lh = h.backend.line_history.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (lh != null && lh.size >= 2);
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_reads_history_and_blobs: %s", e.message);
        }
    }

    private static void contract_reads_repo_metadata (BackendHarness h) {
        try {
            var repo = ContractHelpers.create_repo (h, "main");
            ContractHelpers.commit_file (h, repo, "shared.txt", "base\n", "Initial");

            // config + reflog + worktrees + empty submodules
            TestAsync.run ((done) => {
                h.ops.set_config.begin (repo, "contract.readkey", "readval", null, (o, r) => {
                    try { h.ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var cfg = config_of (h, repo);
            assert (cfg.get_string ("contract.readkey") == "readval");

            Gee.List<ReflogEntry>? reflogs = null;
            TestAsync.run ((done) => {
                h.backend.reflog.begin (repo, "HEAD", 10, null, (o, r) => {
                    try { reflogs = h.backend.reflog.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (reflogs != null && reflogs.size >= 1);

            var wts = worktrees_of (h, repo);
            assert (wts.size == 1 && wts.get (0).is_main);
            assert (submodules_of (h, repo).size == 0);

            // stashes
            h.write_file (repo, "shared.txt", "stashed edit\n");
            TestAsync.run ((done) => {
                h.ops.stash_push.begin (repo, "WIP read check", false, false, null, (o, r) => {
                    try { h.ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var stashes = stashes_of (h, repo);
            assert (stashes.size == 1 && stashes.get (0).message.contains ("WIP read check"));

            // conflicts
            TestAsync.run ((done) => {
                h.ops.create_branch.begin (repo, "side", "HEAD", true, null, (o, r) => {
                    try { h.ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, repo, "shared.txt", "side line\n", "Side edit");
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (repo, new SwitchTarget.local ("main"), null, (o, r) => {
                    try { h.ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ContractHelpers.commit_file (h, repo, "shared.txt", "main line\n", "Main edit");
            SequenceResult? m_res = null;
            TestAsync.run ((done) => {
                h.ops.merge.begin (repo, new MergeRequest () { target = "side" }, null, (o, r) => {
                    try { m_res = h.ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
            var cs = conflicts_of (h, repo);
            assert (cs.entries.size == 1 && cs.entries.get (0).path == "shared.txt");
        } catch (GLib.Error e) {
            error ("Unexpected error in contract_reads_repo_metadata: %s", e.message);
        }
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
        Test.add_func ("/contract/cli/index_stage_unstage_discard", () => run_cli (contract_index_stage_unstage_discard));
        Test.add_func ("/contract/fake/index_stage_unstage_discard", () => run_fake (contract_index_stage_unstage_discard));
        Test.add_func ("/contract/cli/index_apply_patch", () => run_cli (contract_index_apply_patch));
        Test.add_func ("/contract/fake/index_apply_patch", () => run_fake (contract_index_apply_patch));
        Test.add_func ("/contract/cli/index_write_entry", () => run_cli (contract_index_write_entry));
        Test.add_func ("/contract/fake/index_write_entry", () => run_fake (contract_index_write_entry));
        Test.add_func ("/contract/cli/commit", () => run_cli (contract_commit_operations));
        Test.add_func ("/contract/fake/commit", () => run_fake (contract_commit_operations));
        Test.add_func ("/contract/cli/tags_and_stash", () => run_cli (contract_tags_and_stash));
        Test.add_func ("/contract/fake/tags_and_stash", () => run_fake (contract_tags_and_stash));
        Test.add_func ("/contract/cli/log_ref_selection", () => run_cli (contract_log_ref_selection));
        Test.add_func ("/contract/fake/log_ref_selection", () => run_fake (contract_log_ref_selection));
        Test.add_func ("/contract/cli/history", () => run_cli (contract_history));
        Test.add_func ("/contract/fake/history", () => run_fake (contract_history));
        Test.add_func ("/contract/cli/merge_no_commit", () => run_cli (contract_merge_no_commit));
        Test.add_func ("/contract/fake/merge_no_commit", () => run_fake (contract_merge_no_commit));
        Test.add_func ("/contract/cli/reset_keep_merge", () => run_cli (contract_reset_keep_merge));
        Test.add_func ("/contract/fake/reset_keep_merge", () => run_fake (contract_reset_keep_merge));
        Test.add_func ("/contract/cli/move_remove_stash_paths", () => run_cli (contract_move_remove_and_stash_paths));
        Test.add_func ("/contract/fake/move_remove_stash_paths", () => run_fake (contract_move_remove_and_stash_paths));
        Test.add_func ("/contract/cli/format_patch", () => run_cli (contract_format_patch));
        Test.add_func ("/contract/fake/format_patch", () => run_fake (contract_format_patch));
        Test.add_func ("/contract/cli/sequencer_merge", () => run_cli (contract_sequencer_merge));
        Test.add_func ("/contract/fake/sequencer_merge", () => run_fake (contract_sequencer_merge));
        Test.add_func ("/contract/cli/sequencer_conflicts", () => run_cli (contract_sequencer_conflicts));
        Test.add_func ("/contract/fake/sequencer_conflicts", () => run_fake (contract_sequencer_conflicts));
        Test.add_func ("/contract/cli/sequencer_rebase_cp_revert", () => run_cli (contract_sequencer_rebase_cp_revert));
        Test.add_func ("/contract/fake/sequencer_rebase_cp_revert", () => run_fake (contract_sequencer_rebase_cp_revert));
        Test.add_func ("/contract/cli/interactive_rebase", () => run_cli (contract_interactive_rebase));
        Test.add_func ("/contract/fake/interactive_rebase", () => run_fake (contract_interactive_rebase));
        Test.add_func ("/contract/cli/config_remotes_and_init", () => run_cli (contract_config_remotes_and_init));
        Test.add_func ("/contract/fake/config_remotes_and_init", () => run_fake (contract_config_remotes_and_init));
        Test.add_func ("/contract/cli/network_fetch_and_branches", () => run_cli (contract_network_fetch_and_branches));
        Test.add_func ("/contract/fake/network_fetch_and_branches", () => run_fake (contract_network_fetch_and_branches));
        Test.add_func ("/contract/cli/network_push", () => run_cli (contract_network_push));
        Test.add_func ("/contract/fake/network_push", () => run_fake (contract_network_push));
        Test.add_func ("/contract/cli/network_pull_and_clone_opts", () => run_cli (contract_network_pull_and_clone_opts));
        Test.add_func ("/contract/fake/network_pull_and_clone_opts", () => run_fake (contract_network_pull_and_clone_opts));
        Test.add_func ("/contract/cli/worktrees_and_global_config", () => run_cli (contract_worktrees_and_global_config));
        Test.add_func ("/contract/fake/worktrees_and_global_config", () => run_fake (contract_worktrees_and_global_config));
        Test.add_func ("/contract/cli/worktree_modes_move_and_lock", () => run_cli (contract_worktree_modes_move_and_lock));
        Test.add_func ("/contract/fake/worktree_modes_move_and_lock", () => run_fake (contract_worktree_modes_move_and_lock));
        Test.add_func ("/contract/cli/submodules", () => run_cli (contract_submodules));
        Test.add_func ("/contract/fake/submodules", () => run_fake (contract_submodules));
        Test.add_func ("/contract/cli/reads_history_and_blobs", () => run_cli (contract_reads_history_and_blobs));
        Test.add_func ("/contract/fake/reads_history_and_blobs", () => run_fake (contract_reads_history_and_blobs));
        Test.add_func ("/contract/cli/reads_repo_metadata", () => run_cli (contract_reads_repo_metadata));
        Test.add_func ("/contract/fake/reads_repo_metadata", () => run_fake (contract_reads_repo_metadata));

        return Test.run ();
    }
}
