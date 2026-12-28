using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private class CommitCollector : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();

        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    private static RepoBuilder builder;
    private static CliBackend backend;

    private static RepoInfo open_sync (string path) {
        RepoInfo? res = null;
        TestAsync.run ((done) => {
            backend.open.begin (File.new_for_path (path), null, (o, r) => {
                try {
                    res = backend.open.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static HeadInfo head_sync (RepoInfo info) {
        HeadInfo? res = null;
        TestAsync.run ((done) => {
            backend.head.begin (info, null, (o, r) => {
                try {
                    res = backend.head.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static RepoState state_sync (RepoInfo info) {
        RepoState res = RepoState.CLEAN;
        TestAsync.run ((done) => {
            backend.state.begin (info, null, (o, r) => {
                try {
                    res = backend.state.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static StatusSnapshot status_sync (RepoInfo info, StatusOptions? opts = null) {
        StatusSnapshot? res = null;
        StatusOptions effective = opts ?? new StatusOptions ();
        TestAsync.run ((done) => {
            backend.status.begin (info, effective, null, (o, r) => {
                try {
                    res = backend.status.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static Gee.List<Ref> refs_sync (RepoInfo info) {
        Gee.List<Ref>? res = null;
        TestAsync.run ((done) => {
            backend.refs.begin (info, null, (o, r) => {
                try {
                    res = backend.refs.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static Gee.List<Commit> log_sync (RepoInfo info, LogQuery? q = null) {
        var collector = new CommitCollector ();
        LogQuery effective = q ?? new LogQuery ();
        TestAsync.run ((done) => {
            backend.log.begin (info, effective, collector, null, (o, r) => {
                try {
                    backend.log.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return collector.items;
    }

    private static CommitDetails details_sync (RepoInfo info, Oid id) {
        CommitDetails? res = null;
        TestAsync.run ((done) => {
            backend.commit_details.begin (info, id, null, (o, r) => {
                try {
                    res = backend.commit_details.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static Gee.List<FileDiff> diff_sync (RepoInfo info, DiffSpec spec) {
        Gee.List<FileDiff>? res = null;
        TestAsync.run ((done) => {
            backend.diff.begin (info, spec, null, (o, r) => {
                try {
                    res = backend.diff.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static BlameResult blame_sync (RepoInfo info, BlameQuery q) {
        BlameResult? res = null;
        TestAsync.run ((done) => {
            backend.blame.begin (info, q, null, (o, r) => {
                try {
                    res = backend.blame.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static GLib.Bytes blob_sync (RepoInfo info, BlobSpec spec) {
        GLib.Bytes? res = null;
        TestAsync.run ((done) => {
            backend.read_blob.begin (info, spec, null, (o, r) => {
                try {
                    res = backend.read_blob.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static StatusEntry? find_status (StatusSnapshot snap, string path) {
        foreach (var e in snap.entries) {
            if (e.path == path) {
                return e;
            }
        }
        return null;
    }

    private static void test_empty_and_not_a_repo () {
        string empty = builder.build_empty ();
        var info = open_sync (empty);
        assert (!info.is_bare);
        assert (info.object_format == "sha1");
        var head = head_sync (info);
        assert (head.unborn && !head.detached && head.oid == null && head.branch == "main");
        assert (state_sync (info) == RepoState.CLEAN);
        var snap = status_sync (info);
        assert (snap.entries.size == 0);
        assert (refs_sync (info).size == 0);
        assert (log_sync (info).size == 0);

        string not_repo = builder.build_not_a_repo ();
        TestAsync.run ((done) => {
            backend.open.begin (File.new_for_path (not_repo), null, (o, r) => {
                try {
                    backend.open.end (r);
                    error ("Expected NOT_A_REPOSITORY");
                } catch (GLib.Error e) {
                    assert (e is GitError.NOT_A_REPOSITORY);
                    done ();
                }
            });
        });
    }

    private static void test_linear_and_branches_merge () {
        string linear = builder.build_linear ();
        var info = open_sync (linear);
        var commits = log_sync (info);
        assert (commits.size == 5);
        assert (commits.get (0).subject == "Commit 5");
        assert (commits.get (4).subject == "Commit 1");
        assert (commits.get (4).parents.size == 0);

        var d0 = details_sync (info, commits.get (0).oid);
        assert (d0.body == "Body for commit 5.");
        assert (d0.diff_parent != null);
        assert (d0.changes.size == 1);
        assert (d0.changes.get (0).path == "file.txt");

        var root_det = details_sync (info, commits.get (4).oid);
        assert (root_det.diff_parent == null);
        assert (root_det.changes.size == 1);
        assert (root_det.changes.get (0).kind == ChangeKind.ADDED);

        var commit_diff = new DiffSpec ();
        commit_diff.kind = DiffKind.COMMIT;
        commit_diff.oid_a = commits.get (0).oid;
        var diffs = diff_sync (info, commit_diff);
        assert (diffs.size == 1 && diffs.get (0).hunks.size == 1);

        var root_diff = new DiffSpec ();
        root_diff.kind = DiffKind.COMMIT;
        root_diff.oid_a = commits.get (4).oid;
        var rdiffs = diff_sync (info, root_diff);
        assert (rdiffs.size == 1 && rdiffs.get (0).kind == ChangeKind.ADDED);

        // branches_merge
        string bm = builder.build_branches_merge ();
        var bm_info = open_sync (bm);
        var bm_refs = refs_sync (bm_info);
        bool saw_main = false;
        bool saw_tag_v1 = false;
        bool saw_tag_v01 = false;
        bool saw_remote_topic = false;
        foreach (var r in bm_refs) {
            if (r.kind == RefKind.LOCAL_BRANCH && r.short_name == "main") {
                saw_main = true;
                assert (r.is_head);
            } else if (r.kind == RefKind.TAG && r.short_name == "v1.0") {
                saw_tag_v1 = true;
                assert (!Oid.equal (r.target, r.peeled));
            } else if (r.kind == RefKind.TAG && r.short_name == "v0.1") {
                saw_tag_v01 = true;
                assert (Oid.equal (r.target, r.peeled));
            } else if (r.kind == RefKind.REMOTE_BRANCH && r.short_name == "origin/topic") {
                saw_remote_topic = true;
                assert (r.remote_name == "origin");
            }
        }
        assert (saw_main && saw_tag_v1 && saw_tag_v01 && saw_remote_topic);
        var bm_commits = log_sync (bm_info);
        assert (bm_commits.get (0).is_merge);

        // Regression: a merge commit's COMMIT diff is against its first parent (was empty).
        var merge_diff = new DiffSpec ();
        merge_diff.kind = DiffKind.COMMIT;
        merge_diff.oid_a = bm_commits.get (0).oid;
        var merge_files = diff_sync (bm_info, merge_diff);
        assert (merge_files.size == 1);
        assert (merge_files.get (0).new_path == "feat.txt");
        assert (merge_files.get (0).kind == ChangeKind.ADDED);
        assert (merge_files.get (0).hunks.size == 1);
    }

    private static void test_worktree_changes () {
        string r = builder.build_worktree_changes ();
        var info = open_sync (r);
        var opts = new StatusOptions ();
        opts.ignored = true;
        opts.untracked = UntrackedMode.ALL;
        var snap = status_sync (info, opts);

        var mod_wt = find_status (snap, "modified_wt.txt");
        assert (mod_wt != null && mod_wt.worktree_status == FileStatus.MODIFIED && !mod_wt.staged);
        var mod_st = find_status (snap, "modified_staged.txt");
        assert (mod_st != null && mod_st.index_status == FileStatus.MODIFIED && mod_st.staged && !mod_st.unstaged);
        var both = find_status (snap, "both.txt");
        assert (both != null && both.index_status == FileStatus.MODIFIED && both.worktree_status == FileStatus.MODIFIED);
        var del_wt = find_status (snap, "deleted_wt.txt");
        assert (del_wt != null && del_wt.worktree_status == FileStatus.DELETED);
        var del_st = find_status (snap, "deleted_staged.txt");
        assert (del_st != null && del_st.index_status == FileStatus.DELETED);
        var ren = find_status (snap, "rename_dst.txt");
        assert (ren != null && ren.index_status == FileStatus.RENAMED && ren.orig_path == "rename_src.txt");
        var tc = find_status (snap, "type_chg.txt");
        assert (tc != null && tc.worktree_status == FileStatus.TYPE_CHANGED);
        var unt = find_status (snap, "untracked.txt");
        assert (unt != null && unt.worktree_status == FileStatus.UNTRACKED);
        var ign = find_status (snap, "skip.ignored");
        assert (ign != null && ign.worktree_status == FileStatus.IGNORED);

        var wt_diff = new DiffSpec ();
        wt_diff.kind = DiffKind.WORKTREE_VS_INDEX;
        var wt_list = diff_sync (info, wt_diff);
        assert (wt_list.size >= 3);

        var idx_diff = new DiffSpec ();
        idx_diff.kind = DiffKind.INDEX_VS_HEAD;
        var idx_list = diff_sync (info, idx_diff);
        assert (idx_list.size >= 3);
    }

    private static void test_special_paths_and_binary_large () {
        string sp = builder.build_special_paths ();
        var info = open_sync (sp);
        var snap = status_sync (info);
        assert (find_status (snap, "žluťoučký.txt") != null);
        assert (find_status (snap, "-leading-dash.txt") != null);
        assert (find_status (snap, "has\"quote.txt") != null);

        StatusEntry? latin1 = null;
        foreach (var e in snap.entries) {
            if (e.path_bytes != null) {
                latin1 = e;
            }
        }
        assert (latin1 != null);

        // Log and diff filtered by leading-dash path and unicode path
        var lq = new LogQuery ();
        lq.paths.add ("-leading-dash.txt");
        lq.paths.add ("žluťoučký.txt");
        assert (log_sync (info, lq).size == 1);

        var ds = new DiffSpec ();
        ds.kind = DiffKind.WORKTREE_VS_INDEX;
        ds.paths.add ("-leading-dash.txt");
        var d_list = diff_sync (info, ds);
        assert (d_list.size == 1 && d_list.get (0).new_path == "-leading-dash.txt");

        // Regression: blob reads with special paths. A newline in a path used to split one
        // request into two and shift every later response by one (wrong contents returned).
        assert (blob_text (info, "has\nnewline.txt") == "nl\n");
        assert (blob_text (info, "has\ttab.txt") == "tab\n");
        assert (blob_text (info, "dir with spaces/file name.txt") == "spaces\n");
        try_missing_blob (info, "no\nsuch.txt");
        assert (blob_text (info, "has\"quote.txt") == "quote\n");
        assert (blob_text (info, "a/b/c/d/deep.txt") == "deep\n");

        // Regression: non-UTF-8 paths and contents keep their exact bytes in diffs.
        uint8[] latin1_line = { 'c', 'a', 'f', 0xe9, ' ', 'a', 'u', ' ', 'l', 'a', 'i', 't', '\n' };
        try {
            FileUtils.set_data (Path.build_filename (sp, "a/b/c/d/deep.txt"), latin1_line);
        } catch (GLib.FileError e) {
            error ("write latin1 content failed: %s", e.message);
        }
        var wt_all = new DiffSpec ();
        wt_all.kind = DiffKind.WORKTREE_VS_INDEX;
        bool saw_latin1_path = false;
        bool saw_latin1_line = false;
        foreach (var fd in diff_sync (info, wt_all)) {
            if (fd.new_path_bytes != null) {
                saw_latin1_path = true;
                unowned uint8[] pb = fd.new_path_bytes.get_data ();
                assert (pb.length == 8 && pb[3] == 0xe9);
                assert (fd.new_path.validate ());
            }
            foreach (var h in fd.hunks) {
                foreach (var ln in h.lines) {
                    assert (ln.text.validate ());
                    if (ln.kind == DiffLineKind.ADDED && ln.text_bytes != null) {
                        saw_latin1_line = true;
                        unowned uint8[] tb = ln.text_bytes.get_data ();
                        assert (tb.length == latin1_line.length - 1 && tb[3] == 0xe9);
                    }
                }
            }
        }
        assert (saw_latin1_path && saw_latin1_line);

        // binary_and_large
        string bl = builder.build_binary_and_large ();
        var bl_info = open_sync (bl);
        var bl_commits = log_sync (bl_info);
        var bl_det = details_sync (bl_info, bl_commits.get (0).oid);
        bool saw_bin = false;
        foreach (var ch in bl_det.changes) {
            if (ch.path == "image.png") {
                saw_bin = true;
                assert (ch.binary && ch.additions == -1 && ch.deletions == -1);
            }
        }
        assert (saw_bin);

        var wt_ds = new DiffSpec ();
        wt_ds.kind = DiffKind.WORKTREE_VS_INDEX;
        var wt_diffs = diff_sync (bl_info, wt_ds);
        bool saw_no_nl = false;
        bool saw_cr = false;
        foreach (var fd in wt_diffs) {
            foreach (var h in fd.hunks) {
                foreach (var ln in h.lines) {
                    if (ln.kind == DiffLineKind.NO_NEWLINE_MARKER) {
                        saw_no_nl = true;
                    }
                    if (ln.text.has_suffix ("\r")) {
                        saw_cr = true;
                    }
                }
            }
        }
        assert (saw_no_nl && saw_cr);

        // Over the size cap a diff is truncated (not an error): earlier files are complete,
        // the last one is marked truncated.
        var full = new DiffSpec ();
        full.kind = DiffKind.COMMIT;
        full.oid_a = bl_commits.get (0).oid;
        var full_diffs = diff_sync (bl_info, full);
        foreach (var fd in full_diffs) {
            assert (!fd.truncated);
        }
        var small_cap = new DiffSpec ();
        small_cap.kind = DiffKind.COMMIT;
        small_cap.oid_a = bl_commits.get (0).oid;
        small_cap.max_bytes = 512;
        var cut = diff_sync (bl_info, small_cap);
        assert (cut.size >= 1 && cut.size <= full_diffs.size);
        for (int i = 0; i < cut.size - 1; i++) {
            assert (!cut.get (i).truncated);
        }
        assert (cut.get (cut.size - 1).truncated);

        // Option-like revisions are rejected, never executed as options.
        string out_file = Path.build_filename (bl, "injected.txt");
        var evil_log = new LogQuery ();
        evil_log.revisions.add ("--output=" + out_file);
        expect_failure ((done) => {
            backend.log.begin (bl_info, evil_log, new NullCommitSink (), null, (o, r) => {
                try {
                    backend.log.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (!FileUtils.test (out_file, FileTest.EXISTS));
        var evil_blame = new BlameQuery ("crlf.txt");
        evil_blame.revision = "--output=" + out_file;
        expect_failure ((done) => {
            backend.blame.begin (bl_info, evil_blame, null, (o, r) => {
                try {
                    backend.blame.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (!FileUtils.test (out_file, FileTest.EXISTS));
    }

    private class NullCommitSink : GLib.Object, CommitSink {
        public void commits (Gee.List<Commit> batch) {
        }
    }

    /* Runs an async call that must fail with a GitError. */
    private static void expect_failure (owned AsyncStarter start) {
        bool failed = false;
        TestAsync.run ((done) => {
            start ((err) => {
                failed = err != null && err is GitError;
                done ();
            });
        });
        assert (failed);
    }

    private static string blob_text (RepoInfo info, string path) {
        var b = blob_sync (info, new BlobSpec (BlobKind.REVISION, path, "HEAD"));
        return ((string) b.get_data ()).make_valid ((ssize_t) b.get_size ());
    }

    private static void try_missing_blob (RepoInfo info, string path) {
        TestAsync.run ((done) => {
            backend.read_blob.begin (info, new BlobSpec (BlobKind.REVISION, path, "HEAD"), null, (o, r) => {
                try {
                    backend.read_blob.end (r);
                    error ("Expected NOT_FOUND for %s", path);
                } catch (GLib.Error e) {
                    assert (e is GitError.NOT_FOUND);
                    done ();
                }
            });
        });
    }

    private static void test_upstream_and_detached_and_stash_and_reflog () {
        string up = builder.build_upstream ();
        var up_info = open_sync (up);
        var up_snap = status_sync (up_info);
        assert (up_snap.branch.ahead == 2 && up_snap.branch.behind == 1);
        var up_refs = refs_sync (up_info);
        bool saw_gone = false;
        foreach (var r in up_refs) {
            if (r.short_name == "gone-branch") {
                assert (r.upstream != null && r.upstream.gone);
                saw_gone = true;
            }
        }
        assert (saw_gone);

        // detached
        string det = builder.build_detached ();
        var det_info = open_sync (det);
        var det_head = head_sync (det_info);
        assert (det_head.detached && det_head.branch == null && det_head.oid != null);
        var det_snap = status_sync (det_info);
        assert (det_snap.branch.head == null);

        // stash
        string st = builder.build_stash ();
        var st_info = open_sync (st);
        Gee.List<StashEntry>? stashes = null;
        TestAsync.run ((done) => {
            backend.stashes.begin (st_info, null, (o, r) => {
                try {
                    stashes = backend.stashes.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (stashes.size == 3);
        assert (stashes.get (0).index == 0 && "third stash" in stashes.get (0).message);
        assert (stashes.get (2).index == 2 && "first stash" in stashes.get (2).message);

        // reflog
        string rl = builder.build_reflog ();
        var rl_info = open_sync (rl);
        Gee.List<ReflogEntry>? reflogs = null;
        TestAsync.run ((done) => {
            backend.reflog.begin (rl_info, "HEAD", 10, null, (o, r) => {
                try {
                    reflogs = backend.reflog.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (reflogs.size >= 3);
        assert (reflogs.get (0).selector == "HEAD@{0}");
        assert (reflogs.get (0).old_oid != null);
    }

    private static void test_states_and_conflicts () {
        string cm = builder.build_conflict_merge ();
        var cm_info = open_sync (cm);
        assert (state_sync (cm_info) == RepoState.MERGING);
        var cm_snap = status_sync (cm_info);
        assert (find_status (cm_snap, "uu.txt").conflict == ConflictKind.BOTH_MODIFIED);
        assert (find_status (cm_snap, "aa.txt").conflict == ConflictKind.BOTH_ADDED);
        assert (find_status (cm_snap, "du.txt").conflict == ConflictKind.DELETED_BY_US);

        ConflictSet? cset = null;
        TestAsync.run ((done) => {
            backend.conflicts.begin (cm_info, null, (o, r) => {
                try {
                    cset = backend.conflicts.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (cset.entries.size == 3);

        var b1 = blob_sync (cm_info, new BlobSpec (BlobKind.INDEX_STAGE, "uu.txt", null, 1));
        var b2 = blob_sync (cm_info, new BlobSpec (BlobKind.INDEX_STAGE, "uu.txt", null, 2));
        var b3 = blob_sync (cm_info, new BlobSpec (BlobKind.INDEX_STAGE, "uu.txt", null, 3));
        assert (((string) b1.get_data ()).has_prefix ("base\n"));
        assert (((string) b2.get_data ()).has_prefix ("ours\n"));
        assert (((string) b3.get_data ()).has_prefix ("theirs\n"));

        string rb_int;
        string rb_plain;
        builder.build_rebase_in_progress (out rb_int, out rb_plain);
        assert (state_sync (open_sync (rb_int)) == RepoState.REBASE_INTERACTIVE);
        assert (state_sync (open_sync (rb_plain)) == RepoState.REBASING);

        string cp;
        string rev;
        builder.build_cherry_pick_and_revert (out cp, out rev);
        assert (state_sync (open_sync (cp)) == RepoState.CHERRY_PICKING);
        assert (state_sync (open_sync (rev)) == RepoState.REVERTING);
    }

    private static void test_bare_worktree_submodule_sha256_blame_config () {
        // bare
        string bare = builder.build_bare ();
        var bare_info = open_sync (bare);
        assert (bare_info.is_bare && bare_info.work_tree == null);
        assert (log_sync (bare_info).size == 5);
        TestAsync.run ((done) => {
            backend.status.begin (bare_info, new StatusOptions (), null, (o, r) => {
                try {
                    backend.status.end (r);
                    error ("Expected BARE_REPOSITORY");
                } catch (GLib.Error e) {
                    assert (e is GitError.BARE_REPOSITORY);
                    done ();
                }
            });
        });

        // linked_worktree
        string main_r;
        string wt_dir;
        builder.build_linked_worktree (out main_r, out wt_dir);
        var main_info = open_sync (main_r);
        var wt_info = open_sync (wt_dir);
        assert (!main_info.is_worktree);
        assert (wt_info.is_worktree);
        assert (wt_info.common_dir.equal (main_info.git_dir));

        // submodule
        string sub = builder.build_submodule ();
        var sub_info = open_sync (sub);
        var sub_snap = status_sync (sub_info);
        var sub_entry = find_status (sub_snap, "deps/sub");
        assert (sub_entry != null && sub_entry.is_submodule);

        // sha256
        string s256 = builder.build_sha256 ();
        var s256_info = open_sync (s256);
        assert (s256_info.object_format == "sha256");
        var s256_commits = log_sync (s256_info);
        assert (s256_commits.size == 2);
        assert (s256_commits.get (0).oid.hex.length == 64);

        // blame + config
        string bl = builder.build_blame ();
        var bl_info = open_sync (bl);
        var bq = new BlameQuery ("main.txt");
        bq.detect_moves = true;
        bq.detect_copies = 3;
        var br = blame_sync (bl_info, bq);
        assert (br.lines.size == 11);
        assert (br.hunks.size >= 3);

        ConfigSnapshot? cfg = null;
        TestAsync.run ((done) => {
            backend.config.begin (bl_info, null, (o, r) => {
                try {
                    cfg = backend.config.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (cfg.entries.size > 0);
        assert (cfg.get_bool ("core.bare", true) == false);
    }

    private static OperationState op_state_sync (RepoInfo info, StatusSnapshot? snap) {
        OperationState? res = null;
        TestAsync.run ((done) => {
            backend.operation_state.begin (info, snap, null, (o, r) => {
                try {
                    res = backend.operation_state.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        return res;
    }

    private static void test_detect_operation_real_git_states () {
        // 1. Clean repo
        string clean_dir = builder.new_dir ("op_clean");
        builder.git (clean_dir, { "init", "-b", "main" });
        builder.commit_file (clean_dir, "a.txt", "base\n", "Base");
        var clean_info = open_sync (clean_dir);
        var op_clean = op_state_sync (clean_info, status_sync (clean_info));
        assert (op_clean.kind == RepoState.CLEAN && !op_clean.can_abort && !op_clean.can_continue);

        // 2. Squash merge stopped on conflict (SQUASH_MSG + AUTO_MERGE, no MERGE_HEAD)
        string sq_dir = builder.new_dir ("op_squash");
        builder.git (sq_dir, { "init", "-b", "main" });
        builder.commit_file (sq_dir, "f.txt", "base\n", "Base");
        builder.git (sq_dir, { "checkout", "-b", "topic" });
        builder.commit_file (sq_dir, "f.txt", "topic\n", "Topic");
        builder.git (sq_dir, { "checkout", "main" });
        builder.commit_file (sq_dir, "f.txt", "main\n", "Main");
        builder.git (sq_dir, { "merge", "--squash", "topic" }, null, null, true);
        var sq_info = open_sync (sq_dir);
        var op_sq = op_state_sync (sq_info, status_sync (sq_info));
        assert (op_sq.kind == RepoState.SQUASH_MERGING);
        assert (op_sq.conflict_count == 1 && op_sq.conflicted_paths.get (0) == "f.txt");
        assert (op_sq.needs_commit && op_sq.can_abort && !op_sq.can_continue);

        // 3. Multi-commit cherry-pick: stopped on conflict -> committed -> COMMITTED_AWAITING_CONTINUE
        string cp_dir = builder.new_dir ("op_cp_seq");
        builder.git (cp_dir, { "init", "-b", "main" });
        builder.commit_file (cp_dir, "f.txt", "base\n", "Base");
        builder.git (cp_dir, { "checkout", "-b", "side" });
        builder.commit_file (cp_dir, "f.txt", "side1\n", "Side 1");
        string c1 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
        builder.commit_file (cp_dir, "g.txt", "side2\n", "Side 2");
        string c2 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
        builder.git (cp_dir, { "checkout", "main" });
        builder.commit_file (cp_dir, "f.txt", "main\n", "Main");
        builder.git (cp_dir, { "cherry-pick", c1, c2 }, null, null, true);
        var cp_info = open_sync (cp_dir);
        var op_cp1 = op_state_sync (cp_info, status_sync (cp_info));
        assert (op_cp1.kind == RepoState.CHERRY_PICKING);
        assert (op_cp1.stop_reason == OperationStopReason.CONFLICTS);
        assert (op_cp1.conflict_count == 1);
        assert (op_cp1.stopped_oid != null && op_cp1.stopped_oid.hex == c1);
        // Resolve and commit (CHERRY_PICK_HEAD disappears, sequencer/todo remains)
        try {
            FileUtils.set_contents (Path.build_filename (cp_dir, "f.txt"), "resolved\n");
        } catch (GLib.Error e) { error ("%s", e.message); }
        builder.git (cp_dir, { "add", "f.txt" });
        builder.git (cp_dir, { "commit", "--no-edit" });
        var op_cp2 = op_state_sync (cp_info, status_sync (cp_info));
        assert (op_cp2.kind == RepoState.CHERRY_PICKING);
        assert (op_cp2.stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE);
        assert (op_cp2.can_continue && op_cp2.can_abort && !op_cp2.needs_commit);

        // 4. Empty cherry-pick
        string empty_dir = builder.new_dir ("op_cp_empty");
        builder.git (empty_dir, { "init", "-b", "main" });
        builder.commit_file (empty_dir, "a.txt", "same\n", "Already there");
        string same_oid = builder.git (empty_dir, { "rev-parse", "HEAD" }).strip ();
        builder.git (empty_dir, { "cherry-pick", same_oid }, null, null, true);
        var empty_info = open_sync (empty_dir);
        var op_empty = op_state_sync (empty_info, status_sync (empty_info));
        assert (op_empty.kind == RepoState.CHERRY_PICKING);
        assert (op_empty.stop_reason == OperationStopReason.EMPTY);
        assert (op_empty.can_skip && op_empty.can_continue && op_empty.can_abort);

        // 5. UNMERGED from stash pop conflict (no MERGE_HEAD / operation file)
        string unm_dir = builder.new_dir ("op_unmerged");
        builder.git (unm_dir, { "init", "-b", "main" });
        builder.commit_file (unm_dir, "f.txt", "base\n", "Base");
        try { FileUtils.set_contents (Path.build_filename (unm_dir, "f.txt"), "stashed\n"); }
        catch (GLib.Error e) { error ("%s", e.message); }
        builder.git (unm_dir, { "stash" });
        builder.commit_file (unm_dir, "f.txt", "head\n", "Head");
        builder.git (unm_dir, { "stash", "pop" }, null, null, true);
        var unm_info = open_sync (unm_dir);
        var op_unm = op_state_sync (unm_info, status_sync (unm_info));
        assert (op_unm.kind == RepoState.UNMERGED);
        assert (op_unm.stop_reason == OperationStopReason.CONFLICTS);
        assert (op_unm.conflict_count == 1 && !op_unm.can_continue && op_unm.can_abort);

        // 6. Rebase msgnum/end + edit stop + head_name + onto_oid
        string rb_dir = builder.new_dir ("op_rebase_edit");
        builder.git (rb_dir, { "init", "-b", "feature/x" });
        builder.commit_file (rb_dir, "a.txt", "1\n", "C1");
        builder.commit_file (rb_dir, "a.txt", "2\n", "C2");
        builder.commit_file (rb_dir, "a.txt", "3\n", "C3");
        builder.git (rb_dir, { "rebase", "-i", "HEAD~2" }, null, null, false, "sed -i '1s/^pick/edit/'");
        var rb_info = open_sync (rb_dir);
        var op_rb = op_state_sync (rb_info, status_sync (rb_info));
        assert (op_rb.kind == RepoState.REBASE_INTERACTIVE);
        assert (op_rb.stop_reason == OperationStopReason.EDIT);
        assert (op_rb.head_name == "feature/x");
        assert (op_rb.onto_oid != null);
        assert (op_rb.stopped_oid != null);
        assert (op_rb.step == 1 && op_rb.total == 2);
        assert (op_rb.can_continue && !op_rb.can_skip && op_rb.can_abort);
    }

    private class CliCommitCollector : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();
        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    private static void test_worktree_line_history_pickaxe_reflog_and_global_config () {
        string dir = builder.new_dir ("stage8_reads");
        builder.git (dir, { "init", "-b", "main" });
        builder.commit_file (dir, "notes.txt", "header\nalpha_unique_fn ()\nfooter\n", "Initial notes");
        builder.commit_file (dir, "notes.txt", "header\nalpha_unique_fn (1)\nfooter\nextra\n", "Update alpha");
        builder.git (dir, { "mv", "notes.txt", "renamed.txt" });
        builder.git (dir, { "commit", "-m", "Rename notes to renamed" });

        // Linked worktree
        string wt_dir = Path.build_filename (dir + "-wt");
        builder.git (dir, { "worktree", "add", "-b", "feature/wt", wt_dir });

        var info = open_sync (dir);

        // 1. worktrees()
        Gee.List<WorktreeInfo>? wts = null;
        TestAsync.run ((done) => {
            backend.worktrees.begin (info, null, (o, r) => {
                try { wts = backend.worktrees.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (wts != null && wts.size == 2);
        assert (wts.get (0).is_main && wts.get (0).branch == "main");
        assert (!wts.get (1).is_main && wts.get (1).branch == "feature/wt");

        // 2. line_history() across rename
        Gee.List<Commit>? lh = null;
        TestAsync.run ((done) => {
            backend.line_history.begin (info, "HEAD", "renamed.txt", 2, 2, true, 50, null, (o, r) => {
                try { lh = backend.line_history.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (lh != null && lh.size >= 2);

        // 3. pickaxe() substring + changed filenames
        var pq = new PickaxeQuery ();
        pq.search = "alpha_unique_fn";
        Gee.List<CommitDetails>? pks = null;
        TestAsync.run ((done) => {
            backend.pickaxe.begin (info, pq, null, (o, r) => {
                try { pks = backend.pickaxe.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (pks != null && pks.size >= 1);
        assert (pks.get (0).changes.size >= 1);

        // 4. log() with walk_reflogs = true
        var rlog_q = new LogQuery ();
        rlog_q.walk_reflogs = true;
        rlog_q.revisions.add ("HEAD");
        var rlog_col = new CliCommitCollector ();
        TestAsync.run ((done) => {
            backend.log.begin (info, rlog_q, rlog_col, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rlog_col.items.size >= 3);
        assert (rlog_col.items.get (0).reflog_selector != null);
        assert (rlog_col.items.get (0).reflog_message != null);

        // 5. global_config() missing file returns empty snapshot; populated file reads values
        string? prev_gcfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        string missing_gcfg = Path.build_filename (builder.home_dir, "nonexistent-gitconfig");
        Environment.set_variable ("GIT_CONFIG_GLOBAL", missing_gcfg, true);
        ConfigSnapshot? empty_snap = null;
        TestAsync.run ((done) => {
            backend.global_config.begin (null, (o, r) => {
                try { empty_snap = backend.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (empty_snap != null && empty_snap.entries.size == 0);

        try {
            FileUtils.set_contents (missing_gcfg, "[user]\n\tname = Global Alice\n");
        } catch (GLib.Error e) {
            error (e.message);
        }
        ConfigSnapshot? pop_snap = null;
        TestAsync.run ((done) => {
            backend.global_config.begin (null, (o, r) => {
                try { pop_snap = backend.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (pop_snap != null && pop_snap.get_string ("user.name") == "Global Alice");
        if (prev_gcfg != null) {
            Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_gcfg, true);
        } else {
            Environment.unset_variable ("GIT_CONFIG_GLOBAL");
        }
    }

    /* A submodule (and a nested one) reports its immediate parent; an ordinary repository none. */
    private static void test_open_reports_superproject () {
        var rb = new RepoBuilder ();
        try {
            string leaf = rb.build_empty ();
            rb.commit_file (leaf, "l.txt", "l\n", "Leaf");
            string mid = rb.build_empty ();
            rb.commit_file (mid, "m.txt", "m\n", "Mid");
            rb.git (mid, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + leaf, "leaf" });
            rb.git (mid, { "commit", "-m", "Add leaf" });
            string top = rb.build_empty ();
            rb.commit_file (top, "t.txt", "t\n", "Top");
            rb.git (top, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + mid, "mid" });
            rb.git (top, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive" });
            rb.git (top, { "commit", "-m", "Add mid" });

            var top_info = open_sync (top);
            assert (!top_info.is_submodule && top_info.superproject == null);
            string mid_dir = Path.build_filename (top, "mid");
            var mid_info = open_sync (mid_dir);
            assert (mid_info.is_submodule);
            assert (mid_info.superproject.get_path () == top);
            var leaf_info = open_sync (Path.build_filename (mid_dir, "leaf"));
            assert (leaf_info.is_submodule);
            assert (leaf_info.superproject.get_path () == mid_dir);   // the immediate parent
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_worktree_in_use_error_mapping () {
        // git 2.42+
        var e_new = ErrorMapper.map (128, "fatal: 'topic' is already used by worktree at '/tmp/wt one'\n", { "switch", "topic" });
        assert (e_new is GitError.CHECKED_OUT_ELSEWHERE);
        assert (e_new.message.has_prefix ("Branch 'topic' is checked out in another worktree (/tmp/wt one)."));
        // git 2.38-2.41
        var e_old = ErrorMapper.map (128, "fatal: 'topic' is already checked out at '/tmp/wt-old'\n", { "worktree", "add", "--", "/tmp/x", "topic" });
        assert (e_old is GitError.CHECKED_OUT_ELSEWHERE);
        assert (e_old.message.has_prefix ("Branch 'topic' is checked out in another worktree (/tmp/wt-old)."));
        // branch -d of a branch open in a worktree, old and new wording
        var e_del_new = ErrorMapper.map (1, "error: cannot delete branch 'topic' used by worktree at '/tmp/wt'\n", { "branch", "-d", "topic" });
        assert (e_del_new is GitError.CHECKED_OUT_ELSEWHERE);
        var e_del_old = ErrorMapper.map (1, "error: Cannot delete branch 'topic' checked out at '/tmp/wt'\n", { "branch", "-d", "topic" });
        assert (e_del_old is GitError.CHECKED_OUT_ELSEWHERE);
        assert ("Branch 'topic' is checked out in another worktree (/tmp/wt)." in e_del_old.message);
        // an ordinary ref lock stays LOCKED
        var e_lock = ErrorMapper.map (128, "fatal: cannot lock ref 'refs/heads/topic': Unable to create '/r/.git/refs/heads/topic.lock'", { "branch", "topic" });
        assert (e_lock is GitError.LOCKED);
    }

    private static void test_submodule_status_unpushed_and_error_mapping () {
        var rb = new RepoBuilder ();
        try {
            // Nested submodule + tag/remote-branch/branch/detached/uninit label coverage
            string nest_bare = rb.new_dir ("nest.git");
            rb.git (nest_bare, { "init", "--bare" });
            string nest_seed = rb.build_empty ();
            rb.commit_file (nest_seed, "n.txt", "n1\n", "Nested one");
            rb.git (nest_seed, { "push", nest_bare, "HEAD:refs/heads/main" });

            string sub_a_src = rb.build_empty ();
            rb.commit_file (sub_a_src, "a.txt", "a1\n", "SubA one");
            rb.git (sub_a_src, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + nest_bare, "nested" });
            rb.git (sub_a_src, { "commit", "-m", "Add nested" });
            rb.git (sub_a_src, { "checkout", "-b", "develop" });

            string sub_b_src = rb.build_empty ();
            rb.commit_file (sub_b_src, "b.txt", "b1\n", "SubB v1");
            rb.git (sub_b_src, { "tag", "v2.8.0" });
            rb.commit_file (sub_b_src, "b.txt", "b2\n", "SubB v2");

            string sub_c_src = rb.build_empty ();
            rb.commit_file (sub_c_src, "c.txt", "c1\n", "SubC c1");
            rb.git (sub_c_src, { "checkout", "-b", "scarthgap" });
            rb.commit_file (sub_c_src, "c.txt", "c2\n", "SubC c2");
            rb.git (sub_c_src, { "checkout", "-b", "poky" });
            rb.commit_file (sub_c_src, "c.txt", "c3\n", "SubC c3");
            rb.commit_file (sub_c_src, "c.txt", "c4\n", "SubC c4");

            string sub_c_bare = rb.new_dir ("subc.git");
            rb.git (sub_c_bare, { "init", "--bare" });
            rb.git (sub_c_src, { "push", sub_c_bare, "--all" });

            string parent = rb.build_empty ();
            rb.commit_file (parent, "root.txt", "r\n", "Root");
            rb.git (parent, { "config", "protocol.file.allow", "always" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "-b", "develop", "file://" + sub_a_src, "libs/a" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + sub_b_src, "libs/tagsub" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + sub_c_bare, "libs/rem" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + sub_c_bare, "libs/detached" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "add", "file://" + sub_c_bare, "libs/uninit" });
            rb.git (parent, { "-c", "protocol.file.allow=always", "submodule", "update", "--init", "--recursive" });
            rb.git (parent, { "commit", "-m", "Add submodules" });

            // Tune states:
            // 1. libs/a checked out on branch 'develop', plus dirty nested child
            string dir_a = Path.build_filename (parent, "libs", "a");
            rb.git (dir_a, { "checkout", "develop" });
            rb.write_text (Path.build_filename (dir_a, "nested"), "n.txt", "dirty nested\n");

            // 2. libs/tagsub detached at exact tag v2.8.0 (and ahead/behind vs recorded -> OUT_OF_DATE)
            string dir_b = Path.build_filename (parent, "libs", "tagsub");
            string tag_oid = rb.git (dir_b, { "rev-parse", "v2.8.0" }).strip ();
            rb.git (dir_b, { "checkout", "--detach", tag_oid });

            // 3. libs/rem detached at origin/scarthgap
            string dir_c = Path.build_filename (parent, "libs", "rem");
            rb.git (dir_c, { "checkout", "--detach", "origin/scarthgap" });

            // 4. libs/detached detached at poky~1 + local detached-only commit + uncommitted file
            string dir_d = Path.build_filename (parent, "libs", "detached");
            rb.git (dir_d, { "checkout", "--detach", "origin/poky~1" });

            // 5. libs/uninit deinitialised
            rb.git (parent, { "submodule", "deinit", "-f", "libs/uninit" });

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (parent), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            Gee.List<SubmoduleInfo>? subs = null;
            TestAsync.run ((done) => {
                backend.submodules.begin (info, null, (o, r) => {
                    try { subs = backend.submodules.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (subs != null && subs.size == 5);
            var by_path = new Gee.HashMap<string, SubmoduleInfo> ();
            foreach (var sm in subs) {
                by_path[sm.path] = sm;
            }
            var sa = by_path["libs/a"];
            assert (sa.on_branch == "develop" && sa.head_label == "develop");
            assert (sa.flags.modified && sa.children.size == 1);
            assert (sa.children.get (0).path == "libs/a/nested" && sa.children.get (0).parent_key == "libs/a");

            var sb = by_path["libs/tagsub"];
            assert (sb.on_branch == null && sb.head_label == "v2.8.0" && sb.state == SubmoduleState.OUT_OF_DATE);

            var sc = by_path["libs/rem"];
            assert (sc.on_branch == null && sc.head_label == "origin/scarthgap");

            var sd = by_path["libs/detached"];
            string sd_short = ((Oid) sd.head_oid).short_hex ();
            assert (sd.head_label.has_prefix (sd_short + ": "));

            var su = by_path["libs/uninit"];
            assert (su.state == SubmoduleState.UNINITIALIZED && su.head_label == "not initialised");

            // Lazy nested child flags
            Gee.HashMap<string, SubmoduleFlags>? child_flags = null;
            TestAsync.run ((done) => {
                backend.submodule_child_flags.begin (info, "libs/a", null, (o, r) => {
                    try { child_flags = backend.submodule_child_flags.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (child_flags != null && child_flags.has_key ("libs/a/nested") && child_flags["libs/a/nested"].modified);

            // Detached-work + dirty risk guard
            rb.write_text (dir_d, "c.txt", "uncommitted\n");
            rb.commit_file (dir_d, "d_local.txt", "d\n", "Detached local commit");
            Gee.List<SubmoduleRisk>? risks = null;
            TestAsync.run ((done) => {
                backend.inspect_submodule_risks.begin (info, { "libs/detached" }, null, (o, r) => {
                    try { risks = backend.inspect_submodule_risks.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (risks != null && risks.size == 1);
            var rk = risks.get (0);
            assert (rk.has_uncommitted && rk.modified_count >= 1);
            assert (rk.has_detached_commits && rk.detached_commit_count == 1);
            assert (rk.detached_commits.size == 1 && "Detached local commit" in rk.detached_commits.get (0));

            // Submodule commit log between old and new OIDs
            Gee.List<Commit>? sm_log = null;
            TestAsync.run ((done) => {
                backend.submodule_commit_log.begin (info, "libs/detached", sd.recorded_oid, sd.head_oid, 10, null, (o, r) => {
                    try { sm_log = backend.submodule_commit_log.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sm_log != null && sm_log.size >= 2);

            // Detached at remote default branch when origin/HEAD points at origin/main -> label is origin/main (not origin/HEAD)
            rb.git (dir_c, { "remote", "set-head", "origin", "-a" });
            string rem_def_oid = rb.git (dir_c, { "rev-parse", "origin/HEAD" }).strip ();
            rb.git (dir_c, { "checkout", "--detach", rem_def_oid });
            Gee.List<SubmoduleInfo>? subs2 = null;
            TestAsync.run ((done) => {
                backend.submodules.begin (info, null, (o, r) => {
                    try { subs2 = backend.submodules.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (subs2 != null);
            SubmoduleInfo? sc2 = null;
            foreach (var sm in subs2) {
                if (sm.path == "libs/rem") {
                    sc2 = sm;
                    break;
                }
            }
            assert (sc2 != null && sc2.head_label != "origin/HEAD" && sc2.head_label.has_prefix ("origin/"));

            // Unpushed branch commits in .git/modules/<name>
            rb.git (dir_d, { "checkout", "-b", "local-wip" });
            rb.commit_file (dir_d, "wip.txt", "wip\n", "Unpushed branch commit in module dir");
            string d_mod_dir = Path.build_filename (parent, ".git", "modules", "libs", "detached");
            Gee.List<string>? mod_unpushed = null;
            TestAsync.run ((done) => {
                backend.submodule_unpushed_branches.begin (info, d_mod_dir, null, (o, r) => {
                    try { mod_unpushed = backend.submodule_unpushed_branches.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (mod_unpushed != null && mod_unpushed.size >= 1);
            bool saw_local_wip = false;
            foreach (string entry in mod_unpushed) {
                if ("local-wip" in entry) saw_local_wip = true;
            }
            assert (saw_local_wip);

            // .gitignore check helper
            rb.write_text (parent, ".gitignore", "ignored-mods/\n");
            bool ignored_hit = false;
            bool ignored_miss = true;
            TestAsync.run ((done) => {
                backend.is_path_ignored.begin (info, "ignored-mods/libX", null, (o, r) => {
                    try { ignored_hit = backend.is_path_ignored.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.is_path_ignored.begin (info, "libs/fresh", null, (o, r) => {
                    try { ignored_miss = backend.is_path_ignored.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (ignored_hit && !ignored_miss);

            // ErrorMapper cases (§5.1 + Git 2.56 P5)
            var e1 = ErrorMapper.map (128, "fatal: 'bad..name' is not a valid submodule name", { "submodule", "add" });
            assert (e1 is GitError.VALIDATION);
            var e2 = ErrorMapper.map (128, "fatal: 'libs/a' already exists in the index", { "submodule", "add" });
            assert (e2 is GitError.VALIDATION);
            var e3 = ErrorMapper.map (1, "fatal: Unable to checkout 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef' in submodule path 'libs/a'", { "submodule", "update" });
            assert ("libs/a" in e3.message);
            var e4 = ErrorMapper.map (1, "fatal: Server does not allow request for unadvertised object 1a2b3c4d5e6f1a2b3c4d5e6f1a2b3c4d5e6f1a2b", { "submodule", "update" });
            assert (e4 is GitError.NOT_FOUND && "Was it pushed?" in e4.message && "1a2b3c4" in e4.message);
            var e5 = ErrorMapper.map (1,
                "fatal: upload-pack: not our ref 1a2b3c4d5e6f1a2b3c4d5e6f1a2b3c4d5e6f1a2b\n"
                + "Fetched in submodule path 'libB', but it did not contain 1a2b3c4d5e6f1a2b3c4d5e6f1a2b3c4d5e6f1a2b. Direct fetching of that commit failed.",
                { "submodule", "update", "--init", "--recursive" });
            assert (e5 is GitError.NOT_FOUND && "Was it pushed?" in e5.message && "libB" in e5.message && "1a2b3c4" in e5.message);
            // Real git 2.56 stderr starts with unrelated lines; the detail must be the explanatory one.
            var e6 = ErrorMapper.map (1,
                "Submodule 'libB' (file:///tmp/r/libB.git) registered for path 'libB'\n"
                + "Cloning into '/tmp/w/libB'...\n"
                + "error: upload-pack: not our ref 1a2b3c4d5e6f1a2b3c4d5e6f1a2b3c4d5e6f1a2b\n"
                + "fatal: Fetched in submodule path 'libB', but it did not contain 1a2b3c4d5e6f1a2b3c4d5e6f1a2b3c4d5e6f1a2b. Direct fetching of that commit failed.",
                { "submodule", "update", "--init", "--recursive" });
            assert (e6 is GitError.NOT_FOUND && "Was it pushed?" in e6.message);
            assert (!("registered for path" in e6.message) && "did not contain" in e6.message && !("fatal:" in e6.message));
        } finally {
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        builder = new RepoBuilder ();
        Environment.set_variable ("HOME", builder.home_dir, true);
        Environment.set_variable ("GIT_CONFIG_GLOBAL", "/dev/null", true);
        Environment.set_variable ("GIT_CONFIG_NOSYSTEM", "1", true);

        backend = new CliBackend ();
        Test.init (ref args);

        Test.add_func ("/cli/empty_and_not_a_repo", test_empty_and_not_a_repo);
        Test.add_func ("/cli/linear_and_branches_merge", test_linear_and_branches_merge);
        Test.add_func ("/cli/worktree_changes", test_worktree_changes);
        Test.add_func ("/cli/special_paths_and_binary_large", test_special_paths_and_binary_large);
        Test.add_func ("/cli/upstream_detached_stash_reflog", test_upstream_and_detached_and_stash_and_reflog);
        Test.add_func ("/cli/states_and_conflicts", test_states_and_conflicts);
        Test.add_func ("/cli/detect_operation_real_git_states", test_detect_operation_real_git_states);
        Test.add_func ("/cli/bare_worktree_sub_sha256_blame", test_bare_worktree_submodule_sha256_blame_config);
        Test.add_func ("/cli/worktree_line_history_pickaxe_reflog_and_global_config", test_worktree_line_history_pickaxe_reflog_and_global_config);
        Test.add_func ("/cli/submodule_status_unpushed_and_error_mapping", test_submodule_status_unpushed_and_error_mapping);
        Test.add_func ("/cli/worktree_in_use_error_mapping", test_worktree_in_use_error_mapping);
        Test.add_func ("/cli/open_reports_superproject", test_open_reports_superproject);

        int rc = Test.run ();
        backend.close_all_batches ();
        builder.cleanup ();
        return rc;
    }
}
