using NoGit.Core;
using NoGit.Git;
using NoGit.Fixtures;

namespace NoGitTests {

    private class FakeCommitCollector : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> items = new Gee.ArrayList<Commit> ();

        public void commits (Gee.List<Commit> batch) {
            items.add_all (batch);
        }
    }

    private static void test_fake_backend_data_and_graph () {
        var backend = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            backend.open.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try {
                    info = backend.open.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });
        assert (info != null && !info.is_bare);

        HeadInfo? head = null;
        StatusSnapshot? snap = null;
        Gee.List<Ref>? refs = null;
        Gee.List<StashEntry>? stashes = null;
        Gee.List<ReflogEntry>? reflogs = null;
        ConflictSet? conflicts = null;
        ConfigSnapshot? cfg = null;
        BlameResult? blame = null;
        Gee.List<FileDiff>? diffs = null;

        TestAsync.run ((done) => {
            backend.head.begin (info, null, (o, r) => {
                try { head = backend.head.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (head != null && head.branch == "feature/2284-keyboard-command-shortcuts");

        TestAsync.run ((done) => {
            backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (snap.entries.size == SampleData.local_files ().size);

        TestAsync.run ((done) => {
            backend.refs.begin (info, null, (o, r) => {
                try { refs = backend.refs.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (refs.size > 0);

        // Log + skip/max_count + path filter + GraphLayout sanity check
        var all_col = new FakeCommitCollector ();
        TestAsync.run ((done) => {
            backend.log.begin (info, new LogQuery (), all_col, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        // The graph sample plus the journal's incoming commit (the upstream tip).
        assert (all_col.items.size == SampleData.graph_commits ().size + 1);

        // Revision ranges: outgoing / incoming against the upstream, like `git log A..B`.
        string upstream = "refs/remotes/origin/feature/2284-keyboard-command-shortcuts";
        var outgoing = new FakeCommitCollector ();
        var out_q = new LogQuery ();
        out_q.revisions.add (upstream + "..HEAD");
        TestAsync.run ((done) => {
            backend.log.begin (info, out_q, outgoing, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var incoming = new FakeCommitCollector ();
        var in_q = new LogQuery ();
        in_q.revisions.add ("HEAD.." + upstream);
        TestAsync.run ((done) => {
            backend.log.begin (info, in_q, incoming, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (incoming.items.size == 1 && incoming.items.get (0).oid.short_hex () == "b720f91a");
        assert (outgoing.items.size >= 1 && outgoing.items.size < all_col.items.size);

        int max_sample_lane = 0;
        foreach (var gc in SampleData.graph_commits ()) {
            if (gc.lane > max_sample_lane) {
                max_sample_lane = gc.lane;
            }
        }
        var layout = new GraphLayout ();
        var rows = layout.add (all_col.items);
        assert (rows.size == all_col.items.size);
        int max_layout_width = 0;
        foreach (var row in rows) {
            if (row.lane_count > max_layout_width) {
                max_layout_width = row.lane_count;
            }
        }
        assert (max_layout_width <= max_sample_lane + 1);

        var paged_q = new LogQuery ();
        paged_q.skip = 2;
        paged_q.max_count = 3;
        var paged_col = new FakeCommitCollector ();
        TestAsync.run ((done) => {
            backend.log.begin (info, paged_q, paged_col, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (paged_col.items.size == 3);
        assert (Oid.equal (paged_col.items.get (0).oid, all_col.items.get (2).oid));

        var path_q = new LogQuery ();
        path_q.paths.add ("console/web/templates/propulsion.html");
        var path_col = new FakeCommitCollector ();
        TestAsync.run ((done) => {
            backend.log.begin (info, path_q, path_col, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (path_col.items.size > 0 && path_col.items.size < all_col.items.size);

        CommitDetails? det = null;
        TestAsync.run ((done) => {
            backend.commit_details.begin (info, all_col.items.get (0).oid, null, (o, r) => {
                try { det = backend.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (det.changes.size == SampleData.graph_commits ().get (0).files.size);

        TestAsync.run ((done) => {
            backend.diff.begin (info, new DiffSpec (), null, (o, r) => {
                try { diffs = backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (diffs.size == 1 && diffs.get (0).hunks.size == 1);

        TestAsync.run ((done) => {
            backend.blame.begin (info, new BlameQuery ("console/web/templates/propulsion.html"), null, (o, r) => {
                try { blame = backend.blame.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (blame.lines.size == SampleData.blame_lines ().size);

        TestAsync.run ((done) => {
            backend.stashes.begin (info, null, (o, r) => {
                try { stashes = backend.stashes.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (stashes.size == SampleData.branch_tree ().get ("Stashes").size);

        TestAsync.run ((done) => {
            backend.reflog.begin (info, "HEAD", 10, null, (o, r) => {
                try { reflogs = backend.reflog.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (reflogs.size == SampleData.branch_tree ().get ("Reflog").size);

        TestAsync.run ((done) => {
            backend.conflicts.begin (info, null, (o, r) => {
                try { conflicts = backend.conflicts.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (conflicts.entries.size == 1);

        TestAsync.run ((done) => {
            backend.config.begin (info, null, (o, r) => {
                try { cfg = backend.config.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (cfg.get_string ("user.name") == "Stuart Corrans");

        // Stage 8 backend reads on FakeGitBackend
        Gee.List<WorktreeInfo>? wts = null;
        TestAsync.run ((done) => {
            backend.worktrees.begin (info, null, (o, r) => {
                try { wts = backend.worktrees.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (wts != null && wts.size >= 1 && wts.get (0).is_main);

        var rlog_q = new LogQuery ();
        rlog_q.walk_reflogs = true;
        var rlog_col = new FakeCommitCollector ();
        TestAsync.run ((done) => {
            backend.log.begin (info, rlog_q, rlog_col, null, (o, r) => {
                try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (rlog_col.items.size == SampleData.branch_tree ().get ("Reflog").size);
        assert (rlog_col.items.get (0).reflog_selector != null);

        Gee.List<Commit>? lh = null;
        TestAsync.run ((done) => {
            backend.line_history.begin (info, "HEAD", "console/web/templates/propulsion.html", 1, 5, true, 10, null, (o, r) => {
                try { lh = backend.line_history.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (lh != null && lh.size >= 1);

        // fail_next injects error once then recovers
        backend.fail_next (new GitError.LOCKED ("index.lock exists"));
        TestAsync.run ((done) => {
            backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                try {
                    backend.status.end (r);
                    error ("Expected LOCKED error");
                } catch (GLib.Error e) {
                    assert (e is GitError.LOCKED);
                    done ();
                }
            });
        });
        TestAsync.run ((done) => {
            backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                try {
                    var ok_snap = backend.status.end (r);
                    assert (ok_snap.entries.size == SampleData.local_files ().size);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });

        // Step 4.1: log_stream, is_ancestor_of_any, object_size
        var stream_col = new FakeCommitCollector ();
        var stream_ctl = new LogStream ();
        TestAsync.run ((done) => {
            backend.log_stream.begin (info, new LogQuery (), stream_col, stream_ctl, null, (o, r) => {
                try { backend.log_stream.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (stream_col.items.size == all_col.items.size);

        // Pre-paused LogStream waits until resumed
        var paused_col = new FakeCommitCollector ();
        var paused_ctl = new LogStream ();
        paused_ctl.pause ();
        bool resumed_from_idle = false;
        GLib.Timeout.add (20, () => {
            resumed_from_idle = true;
            paused_ctl.resume ();
            return GLib.Source.REMOVE;
        });
        TestAsync.run ((done) => {
            backend.log_stream.begin (info, new LogQuery (), paused_col, paused_ctl, null, (o, r) => {
                try { backend.log_stream.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (resumed_from_idle && paused_col.items.size == all_col.items.size);

        bool head_anc = false;
        bool head_empty_tips = false;
        bool incoming_in_head = true;
        bool incoming_in_upstream = false;
        bool fake_oid_anc = true;
        Oid incoming_oid = incoming.items.get (0).oid;
        TestAsync.run ((done) => {
            backend.is_ancestor_of_any.begin (info, head.oid, { "HEAD" }, null, (o, r) => {
                try { head_anc = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.is_ancestor_of_any.begin (info, head.oid, {}, null, (o, r) => {
                try { head_empty_tips = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.is_ancestor_of_any.begin (info, incoming_oid, { "HEAD" }, null, (o, r) => {
                try { incoming_in_head = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.is_ancestor_of_any.begin (info, incoming_oid, { upstream }, null, (o, r) => {
                try { incoming_in_upstream = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.is_ancestor_of_any.begin (info, Oid.parse (string.nfill (40, 'a')), {}, null, (o, r) => {
                try { fake_oid_anc = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (head_anc);
        assert (head_empty_tips);
        assert (!incoming_in_head);
        assert (incoming_in_upstream);
        assert (!fake_oid_anc);

        var known_spec = new BlobSpec (BlobKind.REVISION, "console/web/templates/propulsion.html", "HEAD");
        GLib.Bytes? known_bytes = null;
        int64 known_sz = -1;
        int64 missing_sz = 0;
        TestAsync.run ((done) => {
            backend.read_blob.begin (info, known_spec, null, (o, r) => {
                try { known_bytes = backend.read_blob.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.object_size.begin (info, known_spec, null, (o, r) => {
                try { known_sz = backend.object_size.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            backend.object_size.begin (info, new BlobSpec (BlobKind.REVISION, "does/not/exist.txt", "HEAD"), null, (o, r) => {
                try { missing_sz = backend.object_size.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (known_bytes != null && known_sz == (int64) known_bytes.get_size () && known_sz > 0);
        assert (missing_sz == -1);
    }

    private static void test_sample_data_seeds () {
        assert (SampleData.repositories ().size == 6);
        assert (SampleData.branch_tree ().has_key ("My History"));
        assert (SampleData.branch_tree ().has_key ("Local Branches"));
        assert (SampleData.branch_tree ().has_key ("origin"));
        assert (SampleData.branch_tree ().has_key ("Tags"));
        assert (SampleData.branch_tree ().has_key ("Other Refs"));
        assert (SampleData.branch_tree ().has_key ("Stashes"));
        assert (SampleData.branch_tree ().has_key ("Reflog"));
        assert (SampleData.branch_tree ().has_key ("Recyclable Commits"));

        assert (SampleData.graph_commits ().size >= 12);
        assert (SampleData.journal_commits ().size >= 5);
        assert (SampleData.local_files ().size == 10);
        assert (SampleData.propulsion_diff_left ().size == 17);
        assert (SampleData.propulsion_diff_right ().size == 17);
        assert (SampleData.conflict_panes ().ours.lines.size == 10);
        assert (SampleData.conflict_panes ().working.lines.size == 16);
        assert (SampleData.conflict_panes ().theirs.lines.size == 10);
        assert (SampleData.agent_sessions ().size == 4);
        assert (SampleData.blame_lines ().size == 16);
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/fixtures/fake_backend", test_fake_backend_data_and_graph);
        Test.add_func ("/fixtures/sample_data_seeds", test_sample_data_seeds);
        return Test.run ();
    }
}
