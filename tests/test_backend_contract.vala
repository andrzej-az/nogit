using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static Gee.List<string> str_list (string[] items) {
        var list = new Gee.ArrayList<string> ();
        foreach (unowned string s in items) {
            list.add (s);
        }
        return list;
    }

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
        var u_paths = str_list ({ "hello world.txt", "-dash.txt" });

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

        var to_stage = str_list ({ "mod.txt", "del.txt", "old_name.txt", "new name.txt", "-extra.txt" });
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
            h.ops.discard.begin (repo, str_list ({ "mod.txt" }), false, null, (o, r) => {
                try { h.ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (read_blob_str (h, repo, BlobKind.WORKTREE, "mod.txt") == "v1\n");

        // Stage -extra.txt (not in HEAD) + edit & stage mod.txt -> discard(include_staged: true)
        h.write_file (repo, "mod.txt", "v3\n");
        TestAsync.run ((done) => {
            h.ops.stage.begin (repo, str_list ({ "-extra.txt", "mod.txt" }), null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        Gee.List<string>? left = null;
        TestAsync.run ((done) => {
            h.ops.discard.begin (repo, str_list ({ "-extra.txt", "mod.txt" }), true, null, (o, r) => {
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
                only_paths = str_list ({ "first.txt" })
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
            h.ops.stage.begin (repo, str_list ({ "pick.txt", "stay.txt" }), null, (o, r) => {
                try { h.ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        h.write_file (repo, "pick.txt", "worktree\n");

        Oid? c_pick = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () {
                message = "pick index only",
                index_paths = str_list ({ "pick.txt" })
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
                only_paths = str_list ({ "[ab].txt" })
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
            h.ops.stage.begin (repo, str_list ({ "base.txt" }), null, (o, r) => {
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
            h.ops.discard.begin (repo, str_list ({ "base.txt" }), false, null, (o, r) => {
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
            h.ops.discard.begin (repo, str_list ({ "base.txt" }), false, null, (o, r) => {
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
            h.ops.discard.begin (repo, str_list ({ "base.txt" }), false, null, (o, r) => {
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
        Test.add_func ("/contract/cli/history", () => run_cli (contract_history));
        Test.add_func ("/contract/fake/history", () => run_fake (contract_history));

        return Test.run ();
    }
}
