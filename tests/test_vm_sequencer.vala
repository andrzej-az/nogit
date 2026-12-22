using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    private static void test_merge_rebase_cherrypick_plans_and_vm () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var st = fake.primary_state;
        string head_br = st.head.branch ?? "feature/2284";
        string other_br = "";
        foreach (var r in st.refs) {
            if (r.kind == RefKind.LOCAL_BRANCH && r.short_name != head_br) {
                other_br = r.short_name;
                break;
            }
        }
        assert (other_br != "");

        // 1. plan_merge from default / merge.ff config / self refusal / dirty count
        var mp = HistoryCommands.plan_merge (session, other_br);
        assert (mp.allowed && mp.source == other_br);
        assert (mp.default_message == "Merge branch '%s' into %s".printf (other_br, head_br));
        assert (mp.default_mode == MergeMode.DEFAULT);
        assert (mp.dirty_count > 0);

        var mp_self = HistoryCommands.plan_merge (session, head_br);
        assert (!mp_self.allowed);

        // Configure merge.ff = only / false
        bool cfg_done = false;
        fake.set_config.begin (session.info, "merge.ff", "only", null, (o, r) => {
            try { fake.set_config.end (r); cfg_done = true; } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => cfg_done);
        bool ref_cfg = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => { session.refresh_now.end (r); ref_cfg = true; });
        pump_until (() => ref_cfg);
        var mp_only = HistoryCommands.plan_merge (session, other_br);
        assert (mp_only.allowed && mp_only.default_mode == MergeMode.FF_ONLY);

        cfg_done = false;
        fake.set_config.begin (session.info, "merge.ff", "false", null, (o, r) => {
            try { fake.set_config.end (r); cfg_done = true; } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => cfg_done);
        ref_cfg = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => { session.refresh_now.end (r); ref_cfg = true; });
        pump_until (() => ref_cfg);
        var mp_noff = HistoryCommands.plan_merge (session, other_br);
        assert (mp_noff.allowed && mp_noff.default_mode == MergeMode.NO_FF);

        // 2. plan_rebase: detached HEAD refusal + attached ready
        var orig_head = st.head;
        st.head = new HeadInfo (null, st.commits.get (0).oid, true, false);
        bool ref_hd = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_hd = true; });
        pump_until (() => ref_hd);
        var rp_det = HistoryCommands.plan_rebase (session, other_br);
        assert (!rp_det.allowed && "Check out a branch" in (rp_det.refuse_body ?? ""));

        st.head = orig_head;
        ref_hd = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_hd = true; });
        pump_until (() => ref_hd);
        var rp_ok = HistoryCommands.plan_rebase (session, other_br);
        assert (rp_ok.allowed && rp_ok.current_branch == head_br);

        // 3. plan_cherry_pick: reachable HEAD refused, merge commit mainline prompt, multi-commit oldest first
        var head_commit = st.commits.get (0);
        foreach (var c in st.commits) {
            if (st.head.oid != null && Oid.equal (c.oid, st.head.oid)) {
                head_commit = c;
                break;
            }
        }
        var cp_head_list = new Gee.ArrayList<Commit> ();
        cp_head_list.add (head_commit);
        CherryPickPlan? cp_reach = null;
        HistoryCommands.plan_cherry_pick.begin (session, cp_head_list, null, (o, r) => {
            cp_reach = HistoryCommands.plan_cherry_pick.end (r);
        });
        pump_until (() => cp_reach != null);
        assert (!cp_reach.allowed && "reachable" in (cp_reach.refuse_body ?? "").ascii_down ());

        // Merge commit detection + ordering on unreachable commits (pick a merge or create two synthetic unreachable commits)
        var non_head_commits = new Gee.ArrayList<Commit> ();
        foreach (var c in st.commits) {
            if (c.parents.size > 1) {
                var lst = new Gee.ArrayList<Commit> ();
                lst.add (c);
                // Ensure not ancestor of HEAD by testing any merge commit not in HEAD
                CommitRangePreview? test_prev = null;
                HistoryCommands.load_range_preview.begin (
                    session, "HEAD..%s".printf (c.oid.hex), 10, null, (o, r) => {
                        test_prev = HistoryCommands.load_range_preview.end (r);
                    }
                );
                pump_until (() => test_prev != null);
                if (test_prev.total_count > 0) {
                    non_head_commits.add (c);
                    break;
                }
            }
        }
        if (non_head_commits.size > 0) {
            CherryPickPlan? cp_merge = null;
            HistoryCommands.plan_cherry_pick.begin (session, non_head_commits, null, (o, r) => {
                cp_merge = HistoryCommands.plan_cherry_pick.end (r);
            });
            pump_until (() => cp_merge != null);
            assert (cp_merge.allowed && cp_merge.needs_mainline && cp_merge.parent_subjects.size >= 2);
        }

        // 4. GraphPanelViewModel multi-select (toggle_select / select_range / selected_oids)
        var graph_vm = new GraphPanelViewModel (session, settings);
        pump_until (() => !graph_vm.loading && graph_vm.commit_count >= 5);
        int first_commit_row = graph_vm.has_working_tree_row ? 1 : 0;
        graph_vm.select_single (first_commit_row);
        assert (graph_vm.selected_oids.size == 1);
        graph_vm.toggle_select (first_commit_row + 2);
        assert (graph_vm.selected_oids.size == 2 && graph_vm.can_cherry_pick_selection);
        assert (graph_vm.is_row_selected (first_commit_row) && graph_vm.is_row_selected (first_commit_row + 2));
        var oldest = graph_vm.selected_commits_oldest_first ();
        assert (oldest.size == 2);
        assert (Oid.equal (oldest.get (0).oid, graph_vm.commit_at (first_commit_row + 2).oid));
        assert (Oid.equal (oldest.get (1).oid, graph_vm.commit_at (first_commit_row).oid));

        graph_vm.select_single (first_commit_row);
        graph_vm.select_range (first_commit_row + 2);
        assert (graph_vm.selected_oids.size == 3);

        // 5. MergeRebaseCherryPickViewModel across all 3 modes
        var mrc_vm = new MergeRebaseCherryPickViewModel (
            session, MergeRebaseCherryPickViewModel.MODE_MERGE, oldest
        );
        assert (mrc_vm.action_label == "Merge");
        assert (mrc_vm.show_merge_options && mrc_vm.show_source_row);
        assert (mrc_vm.merge_mode == MergeMode.NO_FF && mrc_vm.show_merge_message);
        assert ("Merge branch" in mrc_vm.merge_message);
        mrc_vm.mode = MergeRebaseCherryPickViewModel.MODE_REBASE;
        assert (mrc_vm.action_label == "Rebase" && !mrc_vm.show_merge_options && mrc_vm.show_source_row);
        mrc_vm.mode = MergeRebaseCherryPickViewModel.MODE_CHERRYPICK;
        assert (mrc_vm.action_label == "Cherry-Pick" && !mrc_vm.show_source_row && !mrc_vm.show_merge_options);
        assert (mrc_vm.can_execute && mrc_vm.preview_rows.get_n_items () == 2);

        // Mirror active operation
        st.state = RepoState.MERGING;
        st.ignore_sample_unmerged = false;
        st.conflict_by_path.set ("README.md", ConflictKind.BOTH_MODIFIED);
        st.rebuild_status ();
        bool op_ref = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); op_ref = true;
        });
        pump_until (() => op_ref);
        assert (mrc_vm.op_active && mrc_vm.op_has_conflicts && mrc_vm.op_can_abort && !mrc_vm.op_can_continue);

        mrc_vm.dispose_vm ();
        graph_vm.dispose_vm ();
        services.shutdown ();
    }


    private static void test_conflict_document_and_classification () {
        string txt = "top\r\n"
            + "<<<<<<< HEAD\r\ncur-a\r\n=======\r\ninc-a\r\n>>>>>>> topic\r\n"
            + "mid\r\n"
            + "<<<<<<< HEAD\r\ncur-b\r\n=======\r\ninc-b\r\n>>>>>>> topic\r\n";
        var parsed = ConflictRegionParser.parse_bytes (new GLib.Bytes (txt.data), 7);
        var doc = new ConflictDocument (parsed);
        assert (doc.region_count == 2 && doc.unresolved_count == 2);
        assert (!doc.can_undo && !doc.can_redo);

        // Apply base regions alignment
        var bases = new Gee.ArrayList<Gee.ArrayList<string>?> ();
        var b0 = new Gee.ArrayList<string> (); b0.add ("base-a");
        var b1 = new Gee.ArrayList<string> (); b1.add ("base-b");
        bases.add (b0);
        bases.add (b1);
        doc.apply_base_regions (bases);
        assert (doc.base_available && doc.regions.get (0).aligned_base_lines.get (0) == "base-a");

        // Resolve region 0 with CURRENT, region 1 with CURRENT_THEN_INCOMING
        doc.resolve_region (0, ConflictChoice.CURRENT);
        assert (doc.unresolved_count == 1 && doc.can_undo);
        assert (doc.next_conflict (-1) == doc.first_line_of_region (1));
        assert (doc.next_change (-1) == doc.first_line_of_region (0));

        doc.resolve_region (1, ConflictChoice.INCOMING_THEN_CURRENT);
        assert (doc.unresolved_count == 0);
        string rendered = doc.render ();
        assert (rendered == "top\r\ncur-a\r\nmid\r\ninc-b\r\ncur-b\r\n");

        // Undo & Redo
        assert (doc.undo ());
        assert (doc.unresolved_count == 1 && "<<<<<<< HEAD" in doc.render ());
        assert (doc.can_redo && doc.redo ());
        assert (doc.unresolved_count == 0);

        // Classifications
        var oid = Oid.parse ("1111111111111111111111111111111111111111");
        var sub_entry = new ConflictEntry ("sub", null, new IndexStageEntry ("160000", oid), new IndexStageEntry ("160000", oid));
        var c_sub = ConflictClassification.classify (sub_entry, ConflictKind.BOTH_MODIFIED, null, null, null, null);
        assert (c_sub.mode == ConflictFileMode.SUBMODULE && "Submodule" in c_sub.reason);

        var sym_entry = new ConflictEntry ("link", null, new IndexStageEntry ("120000", oid), new IndexStageEntry ("100644", oid));
        var c_sym = ConflictClassification.classify (sym_entry, ConflictKind.BOTH_MODIFIED, null, null, null, null);
        assert (c_sym.mode == ConflictFileMode.FILE_LEVEL);

        var du_entry = new ConflictEntry ("del.txt", new IndexStageEntry ("100644", oid), null, new IndexStageEntry ("100644", oid));
        var c_du = ConflictClassification.classify (du_entry, ConflictKind.DELETED_BY_US, null, null, null, null);
        assert (c_du.mode == ConflictFileMode.FILE_LEVEL && c_du.incoming_button_label == "Keep (Modified by Incoming)");

        uint8[] bin = { 0x89, 0x50, 0x00, 0x47 };
        var bm_entry = new ConflictEntry ("img.png", null, new IndexStageEntry ("100644", oid), new IndexStageEntry ("100644", oid));
        var c_bin = ConflictClassification.classify (bm_entry, ConflictKind.BOTH_MODIFIED, new GLib.Bytes (bin), null, null, null);
        assert (c_bin.mode == ConflictFileMode.FILE_LEVEL && "Binary" in c_bin.reason);
    }


    /* Ribbon markers: take a side, then append the other ("both") only where it makes sense. */
    private static void test_conflict_document_side_take () {
        string txt = "<<<<<<< HEAD\ncur-a\n=======\ninc-a\n>>>>>>> topic\n"
            + "mid\n"
            + "<<<<<<< HEAD\n=======\ninc-b\n>>>>>>> topic\n"
            + "mid2\n"
            + "<<<<<<< HEAD\nsame\n=======\nsame\n>>>>>>> topic\n";
        var doc = new ConflictDocument (ConflictRegionParser.parse_bytes (new GLib.Bytes (txt.data), 7));
        assert (doc.region_count == 3);

        // Unresolved: each side takes itself.
        assert (doc.side_take_choice (0, true) == ConflictChoice.CURRENT);
        assert (doc.side_take_choice (0, false) == ConflictChoice.INCOMING);
        assert (doc.both_sides_suitable (0));

        // Current taken: nothing more from Current, Incoming is appended after it.
        doc.resolve_region (0, ConflictChoice.CURRENT);
        assert (doc.side_take_choice (0, true) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (0, false) == ConflictChoice.CURRENT_THEN_INCOMING);
        doc.resolve_region (0, doc.side_take_choice (0, false));
        assert (doc.render ().has_prefix ("cur-a\ninc-a\nmid\n"));
        assert (doc.side_take_choice (0, true) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (0, false) == ConflictChoice.UNRESOLVED);

        // Incoming taken first: Current goes after it.
        assert (doc.undo () && doc.undo ());
        doc.resolve_region (0, ConflictChoice.INCOMING);
        assert (doc.side_take_choice (0, true) == ConflictChoice.INCOMING_THEN_CURRENT);
        assert (doc.side_take_choice (0, false) == ConflictChoice.UNRESOLVED);

        // Current side empty: "both" is not suitable, the other side replaces instead.
        assert (!doc.both_sides_suitable (1));
        doc.resolve_region (1, ConflictChoice.CURRENT);
        assert (doc.side_take_choice (1, false) == ConflictChoice.INCOMING);
        doc.resolve_region (1, ConflictChoice.INCOMING);
        assert (doc.side_take_choice (1, true) == ConflictChoice.CURRENT);

        // Identical sides: once one is in, the other adds nothing.
        assert (!doc.both_sides_suitable (2));
        doc.resolve_region (2, ConflictChoice.INCOMING);
        assert (doc.side_take_choice (2, true) == ConflictChoice.UNRESOLVED);

        // Edited by hand: no markers.
        var edited = new Gee.ArrayList<string> ();
        edited.add ("mine");
        doc.resolve_region (0, ConflictChoice.EDITED, edited);
        assert (doc.side_take_choice (0, true) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (0, false) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (-1, true) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (9, false) == ConflictChoice.UNRESOLVED);
    }


    private static Gee.ArrayList<string> lines_of (string[] items) {
        var l = new Gee.ArrayList<string> ();
        foreach (string it in items) {
            l.add (it);
        }
        return l;
    }

    private static void test_line_diff () {
        var a = lines_of ({ "a", "b", "c", "d", "e" });
        var h = LineDiff.diff (a, lines_of ({ "a", "B", "c", "d", "e", "f" }));
        assert (h != null && h.size == 2);
        assert (h.get (0).a_start == 1 && h.get (0).a_end == 2 && h.get (0).b_start == 1 && h.get (0).b_end == 2);
        assert (h.get (1).a_start == 5 && h.get (1).a_end == 5 && h.get (1).b_end == 6 && h.get (1).delta == 1);
        h = LineDiff.diff (a, lines_of ({ "a", "e" }));
        assert (h != null && h.size == 1 && h.get (0).a_start == 1 && h.get (0).a_end == 4 && h.get (0).delta == -3);
        h = LineDiff.diff (a, a);
        assert (h != null && h.size == 0);
        h = LineDiff.diff (new Gee.ArrayList<string> (), lines_of ({ "x" }));
        assert (h != null && h.size == 1 && h.get (0).b_end == 1);
        assert (LineDiff.diff (lines_of ({ "1", "2", "3" }), lines_of ({ "4", "5", "6" }), 2) == null);
    }

    /* Real stage texts: auto-merged blocks become resolved regions with both sides. */
    private static void test_conflict_document_side_texts () {
        string txt = "head\n<<<<<<< HEAD\ncur\n=======\ninc\n>>>>>>> topic\n"
            + "keep1\nadded-by-ours\nkeep2\nnew-by-theirs\nkeep3\nkeep4\n";
        var doc = new ConflictDocument (ConflictRegionParser.parse_bytes (new GLib.Bytes (txt.data), 7));
        string merged_before = doc.render ();
        var ours = lines_of ({ "head", "cur", "keep1", "added-by-ours", "keep2", "old-line", "keep3", "gone", "keep4" });
        var theirs = lines_of ({ "head", "inc", "keep1", "keep2", "new-by-theirs", "keep3", "keep4" });
        assert (doc.apply_side_texts (ours, theirs));
        assert (doc.render () == merged_before);
        assert (doc.region_count == 4 && doc.conflict_region_count == 1 && doc.unresolved_count == 1);
        Gee.ArrayList<ConflictLineSpan> spans;
        assert (doc.build_ours_lines (out spans).size == ours.size);
        assert (doc.build_theirs_lines (out spans).size == theirs.size);

        // Ours added a line: merged has it, Incoming has nothing there.
        var r1 = doc.regions.get (1);
        assert (r1.auto_merged && r1.choice == ConflictChoice.CURRENT && r1.segment.incoming_lines.size == 0);
        assert (doc.side_take_choice (1, true) == ConflictChoice.UNRESOLVED);
        assert (doc.side_take_choice (1, false) == ConflictChoice.INCOMING);
        // Theirs changed a line: merged took Incoming; Current replaces it.
        var r2 = doc.regions.get (2);
        assert (r2.auto_merged && r2.choice == ConflictChoice.INCOMING);
        assert (doc.side_take_choice (2, true) == ConflictChoice.CURRENT);
        // Theirs deleted a line: an empty merged block that Current can bring back.
        var r3 = doc.regions.get (3);
        assert (r3.auto_merged && r3.effective_lines (7).size == 0 && r3.segment.current_lines.get (0) == "gone");

        doc.resolve_region (2, doc.side_take_choice (2, true));
        doc.resolve_region (3, doc.side_take_choice (3, true));
        assert ("keep2\nold-line\nkeep3\ngone\nkeep4\n" in doc.render ());
        assert (doc.unresolved_count == 1);

        // Base regions map onto the conflict only.
        var bases = new Gee.ArrayList<Gee.ArrayList<string>?> ();
        bases.add (lines_of ({ "base" }));
        doc.apply_base_regions (bases);
        assert (doc.base_available && doc.regions.get (0).aligned_base_lines.get (0) == "base");
        assert (doc.regions.get (1).aligned_base_lines == null);

        // Sides that do not line up with the conflict sections: the document stays as it was.
        var doc2 = new ConflictDocument (ConflictRegionParser.parse_bytes (new GLib.Bytes (txt.data), 7));
        assert (!doc2.apply_side_texts (lines_of ({ "head", "other", "keep1" }), theirs));
        assert (doc2.region_count == 1 && doc2.render () == merged_before);
        // A change right against a conflict section: left alone too.
        assert (!doc2.apply_side_texts (
            lines_of ({ "head", "cur", "touching", "keep1", "added-by-ours", "keep2", "new-by-theirs", "keep3", "keep4" }),
            lines_of ({ "head", "inc", "keep1", "added-by-ours", "keep2", "new-by-theirs", "keep3", "keep4" })));
        assert (doc2.region_count == 1);
        // Sides equal to the merged text outside the conflict: nothing to add.
        assert (!doc2.apply_side_texts (
            lines_of ({ "head", "cur", "keep1", "added-by-ours", "keep2", "new-by-theirs", "keep3", "keep4" }),
            lines_of ({ "head", "inc", "keep1", "added-by-ours", "keep2", "new-by-theirs", "keep3", "keep4" })));
    }


    private static void test_conflict_solver_vm () {
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            var a_base = "header\nline-base-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-base-2\nfooter\n";
            rb.write_text (tmp, "a.txt", a_base);
            rb.write_text (tmp, "del.txt", "base del\n");
            rb.git (tmp, { "add", "a.txt", "del.txt" });
            rb.git (tmp, { "commit", "-m", "base commit" });
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();

            rb.git (tmp, { "checkout", "-b", "incoming", base_oid });
            rb.write_text (
                tmp, "a.txt",
                "header\nline-inc-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-inc-2\nfooter\n"
            );
            rb.write_text (tmp, "del.txt", "incoming modified\n");
            rb.git (tmp, { "add", "a.txt", "del.txt" });
            rb.git (tmp, { "commit", "-m", "incoming commit" });

            rb.git (tmp, { "checkout", "main" });
            rb.write_text (
                tmp, "a.txt",
                "header\nline-cur-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-cur-2\nfooter\n"
            );
            rb.git (tmp, { "rm", "del.txt" });
            rb.git (tmp, { "add", "a.txt" });
            rb.git (tmp, { "commit", "-m", "ours commit" });

            // Start a merge that conflicts in both a.txt (2 regions) and del.txt (DELETED_BY_US)
            rb.git (tmp, { "merge", "incoming" }, null, null, true);

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (
                () => session != null && session.status != null && session.operation.kind == RepoState.MERGING,
                3000
            ));

            var vm = new ConflictSolverViewModel (session, settings, new FileTarget ("a.txt"));
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.document != null, 3000));
            assert (vm.current_path == "a.txt");
            assert (vm.file_count == 2);
            assert (!vm.file_level_only);
            assert (vm.document != null && vm.document.region_count == 2);
            assert (vm.document.unresolved_count == 2);

            // Resolve region 0 -> ours, region 1 -> theirs
            vm.take_region (0, ConflictChoice.CURRENT);
            vm.take_region (1, ConflictChoice.INCOMING);
            assert (vm.dirty);
            assert (vm.document.unresolved_count == 0);

            // Simulate external modification to trigger changed-on-disk detection
            string a_path = GLib.Path.build_filename (tmp, "a.txt");
            string disk_before;
            GLib.FileUtils.get_contents (a_path, out disk_before);
            GLib.Thread.usleep (20000);
            GLib.FileUtils.set_contents (a_path, disk_before + "# external edit\n");

            bool saw_disk_conflict = false;
            vm.disk_conflict_detected.connect ((p) => {
                if (p == "a.txt") saw_disk_conflict = true;
            });

            bool saved_first = false;
            TestAsync.run ((done) => {
                vm.save.begin (false, (o, res) => {
                    saved_first = vm.save.end (res);
                    done ();
                });
            });
            assert (!saved_first && saw_disk_conflict);

            // Force overwrite: saves, stages a.txt, and auto-advances to del.txt
            bool saved_force = false;
            TestAsync.run ((done) => {
                vm.save.begin (true, (o, res) => {
                    saved_force = vm.save.end (res);
                    done ();
                });
            });
            assert (saved_force);
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.current_path == "del.txt", 3000));
            assert (vm.file_level_only);
            assert (vm.classification != null);

            string a_after;
            GLib.FileUtils.get_contents (a_path, out a_after);
            assert ("line-cur-1" in a_after && "line-inc-2" in a_after && !("<<<<<<<" in a_after));

            // Resolve file-level conflict -> Keep incoming -> all conflicts resolved
            TestAsync.run ((done) => {
                vm.resolve_file_level.begin (ConflictResolutionKind.USE_INCOMING, (o, res) => {
                    vm.resolve_file_level.end (res);
                    done ();
                });
            });
            assert (WatchHelpers.wait_until (() => vm.file_count == 0 && vm.all_conflicts_resolved, 3000));
            assert ("All conflicts resolved" in vm.all_resolved_prompt);

            vm.dispose_vm ();
            app.shutdown ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict solver VM test: %s", e.message);
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_rebase_plan_vm () {
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            rb.commit_file (tmp, "base.txt", "b\n", "Base");
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (tmp, "c1.txt", "1\n", "First Commit", "Alice");
            rb.commit_file (tmp, "c2.txt", "2\n", "Second Commit", "Bob");
            rb.commit_file (tmp, "c3.txt", "3\n", "Third Commit", "Alice");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => session != null && session.refs != null, 3000));

            var vm = new RebasePlanViewModel (session, base_oid);
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.rows.size == 3, 3000));
            assert (vm.can_start && !vm.all_dropped);
            assert (vm.rows.get (0).subject == "First Commit");
            assert (vm.rows.get (2).subject == "Third Commit");

            // Validation: first row cannot be Squash or Fixup
            vm.set_action (0, RebaseAction.SQUASH);
            assert (!vm.can_start && vm.validation_error != null);
            vm.set_action (0, RebaseAction.PICK);
            assert (vm.can_start);

            // Validation: empty Reword refused
            vm.selected_index = 0;
            vm.set_action (0, RebaseAction.REWORD);
            vm.update_selected_message ("   ");
            assert (!vm.can_start && vm.validation_error != null);
            vm.update_selected_message ("Updated First");
            assert (vm.can_start);

            // Squash group + credit_contributors trailer toggle
            vm.set_action (1, RebaseAction.SQUASH);
            vm.selected_index = 1;
            string with_credit = vm.effective_message_for_leader (0);
            assert ("Co-authored-by: Bob <" in with_credit);
            vm.credit_contributors = false;
            string without_credit = vm.effective_message_for_leader (0);
            assert (!("Co-authored-by:" in without_credit));

            // All dropped triggers all_dropped flag
            vm.set_action (0, RebaseAction.DROP);
            vm.set_action (1, RebaseAction.DROP);
            vm.set_action (2, RebaseAction.DROP);
            assert (vm.all_dropped && vm.can_start);

            // Detached HEAD refused
            rb.git (tmp, { "checkout", "--detach", "HEAD" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            assert (session.head.detached);
            var vm2 = new RebasePlanViewModel (session, base_oid);
            assert (WatchHelpers.wait_until (() => !vm2.loading, 3000));
            assert (!vm2.can_start && vm2.validation_error != null && "Detached HEAD" in vm2.validation_error);

            vm.dispose_vm ();
            vm2.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_git_flow_cli_and_fake () {
        // 1. CLI: fresh repo init + feature start/finish + release finish + conflicting finish resumed
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            rb.commit_file (tmp, "app.txt", "v0\n", "Initial main");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => session != null && session.refs != null && session.config != null, 3000));

            // Save config on fresh repo -> creates develop from main + writes gitflow.* keys
            var gf_vm = new GitFlowDialogViewModel (session);
            gf_vm.versiontag_prefix = "v";
            bool saved = false;
            TestAsync.run ((done) => {
                gf_vm.save.begin ((o, r) => {
                    saved = gf_vm.save.end (r);
                    done ();
                });
            });
            assert (saved);
            var cfg = GitFlowConfig.load (session);
            assert (cfg.is_initialized && cfg.develop_exists && cfg.prefix_versiontag == "v");
            gf_vm.dispose_vm ();

            // Feature start + commit + finish
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.FEATURE, "login", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            assert (session.head.branch == "feature/login");
            rb.commit_file (tmp, "login.txt", "auth\n", "Add login");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var f_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.FEATURE, "feature/login", "login", "", false, false
            );
            GitFlowFinishResult? f_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, f_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (session.head.branch == "develop");
            assert (FileUtils.test (Path.build_filename (tmp, "login.txt"), FileTest.EXISTS));

            // Release finish with tag v1.0 and back-merge
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.RELEASE, "1.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            assert (session.head.branch == "release/1.0");
            rb.commit_file (tmp, "ver.txt", "1.0\n", "Bump 1.0");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var r_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/1.0", "1.0", "Release 1.0", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, r_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            string tags_out = rb.git (tmp, { "tag", "-l", "v1.0" }).strip ();
            assert (tags_out == "v1.0");
            assert (GitFlowCommands.read_paused_finish (session) == null);

            // Conflicting release finish -> paused on conflicts -> conclude merge -> resume finishes cleanly
            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "app.txt", "main-conflict-line\n", "Main diverge app");
            rb.git (tmp, { "checkout", "develop" });
            rb.commit_file (tmp, "app.txt", "develop-line\n", "Dev change app");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.RELEASE, "2.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            rb.commit_file (tmp, "app.txt", "release-2.0\n", "Rel 2.0 app");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var c_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/2.0", "2.0", "Release 2.0", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, c_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (session.operation.kind == RepoState.MERGING);
            var paused = GitFlowCommands.read_paused_finish (session);
            assert (paused != null && paused.steps.size == 4 && paused.steps.get (0) == "merge_master");

            var banner_vm = new OperationBannerViewModel (session);
            assert (banner_vm.visible && banner_vm.git_flow_note != null
                && "3 steps left" in banner_vm.git_flow_note);

            // Resolve conflict & conclude merge -> banner shows Finish Remaining Steps
            TestAsync.run ((done) => {
                session.operations.resolve_conflict.begin (
                    "app.txt", ConflictResolution.with_content (new GLib.Bytes ("merged-2.0\n".data)),
                    (o, r) => { session.operations.resolve_conflict.end (r); done (); }
                );
            });
            TestAsync.run ((done) => {
                session.operations.commit.begin (
                    new CommitRequest () { message = "Merge release/2.0" },
                    (o, r) => { session.operations.commit.end (r); done (); }
                );
            });
            assert (session.operation.kind == RepoState.CLEAN);
            assert (banner_vm.visible && banner_vm.show_git_flow_finish);

            TestAsync.run ((done) => {
                GitFlowCommands.resume_finish.begin (session, (o, r) => {
                    f_res = GitFlowCommands.resume_finish.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (GitFlowCommands.read_paused_finish (session) == null);
            assert (rb.git (tmp, { "tag", "-l", "v2.0" }).strip () == "v2.0");
            banner_vm.dispose_vm ();
            app.shutdown ();

            // 2. AVH pre-configured repo detected cleanly
            string avh = rb.build_empty ();
            rb.commit_file (avh, "init.txt", "i\n", "Init");
            rb.git (avh, { "checkout", "-b", "dev" });
            rb.git (avh, { "config", "gitflow.branch.master", "main" });
            rb.git (avh, { "config", "gitflow.branch.develop", "dev" });
            rb.git (avh, { "config", "gitflow.prefix.feature", "feat/" });
            var avh_app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? avh_s = null;
            TestAsync.run ((done) => {
                avh_app.open_repository.begin (GLib.File.new_for_path (avh), null, (o, r) => {
                    try { avh_s = avh_app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => avh_s != null && avh_s.config != null && avh_s.refs != null, 3000));
            var avh_cfg = GitFlowConfig.load (avh_s);
            assert (avh_cfg.is_initialized && avh_cfg.develop_branch == "dev" && avh_cfg.prefix_feature == "feat/");
            avh_app.shutdown ();

            // 3. Fake backend: init + feature start & finish
            var fake = new FakeGitBackend ();
            var fst = fake.primary_state;
            fst.conflict_by_path.clear ();
            fst.stage1_files.clear ();
            fst.stage2_files.clear ();
            fst.stage3_files.clear ();
            fst.index_files.clear ();
            fst.index_files.set_all (fst.head_files);
            fst.worktree_files.clear ();
            fst.worktree_files.set_all (fst.head_files);
            fst.state = RepoState.CLEAN;
            fst.rebuild_status ();
            var fapp = new AppServices (fake, settings, null, 0, false, false);
            RepositorySession? fs = null;
            TestAsync.run ((done) => {
                fapp.open_repository.begin (fake.primary_state.info.work_tree, null, (o, r) => {
                    try { fs = fapp.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => fs != null && fs.refs != null && fs.config != null, 3000));
            var fgf = new GitFlowDialogViewModel (fs);
            bool fsaved = false;
            TestAsync.run ((done) => {
                fgf.save.begin ((o, r) => { fsaved = fgf.save.end (r); done (); });
            });
            assert (fsaved);
            var fcfg = GitFlowConfig.load (fs);
            assert (fcfg.is_initialized);
            OpOutcome? fst_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (fs, fcfg, GitFlowKind.FEATURE, "fake-feat", (o, r) => {
                    fst_res = GitFlowCommands.start_branch.end (r); done ();
                });
            });
            assert (fst_res != null && fst_res.status == OpStatus.OK);
            assert (fs.head.branch == "feature/fake-feat");
            var f_fin = GitFlowCommands.build_finish_state (
                fcfg, GitFlowKind.FEATURE, "feature/fake-feat", "fake-feat", "", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (fs, f_fin, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (fs.head.branch == "develop");
            fgf.dispose_vm ();
            fapp.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_conflict_marker_refusal_and_cherry_pick_commit_offer () {
        // 1. ConflictMarkers refusal points to Conflict Solver
        var mpaths = new Gee.ArrayList<string> ();
        mpaths.add ("src/a.txt");
        assert ("Conflict Solver" in ConflictMarkers.refusal_text (mpaths));

        // 2. CommitDialogViewModel offers continuing cherry-pick after committing conflict #1 of 2
        var rb = new RepoBuilder ();
        try {
            string dir = rb.build_empty ();
            rb.commit_file (dir, "f.txt", "base\n", "Base");
            rb.git (dir, { "checkout", "-b", "topic" });
            rb.commit_file (dir, "f.txt", "topic1\n", "Topic 1");
            string c1 = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir, "g.txt", "topic2\n", "Topic 2");
            string c2 = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.git (dir, { "checkout", "main" });
            rb.commit_file (dir, "f.txt", "main1\n", "Main diverges");

            var settings = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (dir), null, (o, r) => {
                    try { sess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => sess != null && sess.head != null && sess.config != null, 3000));

            var cp_req = new CherryPickRequest ();
            cp_req.commits.add (Oid (c1));
            cp_req.commits.add (Oid (c2));
            TestAsync.run ((done) => {
                sess.operations.cherry_pick.begin (cp_req, (o, r) => {
                    sess.operations.cherry_pick.end (r); done ();
                });
            });
            assert (sess.operation.kind == RepoState.CHERRY_PICKING);
            assert (sess.operation.stop_reason == OperationStopReason.CONFLICTS);

            rb.write_text (dir, "f.txt", "resolved\n");
            rb.git (dir, { "add", "f.txt" });
            TestAsync.run ((done) => {
                sess.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    sess.refresh_now.end (r); done ();
                });
            });

            var cd_vm = new CommitDialogViewModel.for_session (sess, settings);
            string? offered_word = null;
            int offered_left = -1;
            cd_vm.continue_sequence_offered.connect ((w, l) => {
                offered_word = w;
                offered_left = l;
            });
            cd_vm.message = "Resolved Topic 1";
            bool ok = false;
            TestAsync.run ((done) => {
                cd_vm.commit.begin ((o, r) => { ok = cd_vm.commit.end (r); done (); });
            });
            assert (ok);
            assert (offered_word == "cherry-pick");
            assert (offered_left == 1);

            cd_vm.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_revert_many_newest_first_order () {
        var rb = new RepoBuilder ();
        try {
            // plan_revert orders commits newest-first for linear multi-commit revert
            string rev_dir = rb.build_empty ();
            rb.commit_file (rev_dir, "seq.txt", "base\n", "Base");
            rb.commit_file (rev_dir, "r.txt", "first\n", "C1 add");
            string c1_oid = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (rev_dir, "r.txt", "second\n", "C2 edit");
            string c2_oid = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? rsess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (rev_dir), null, (o, r) => {
                    try { rsess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => rsess != null && rsess.head != null, 3000));
            var sel = new Gee.ArrayList<Commit> ();
            var dt = new GLib.DateTime.now_utc ();
            var sig1 = new Signature ("A", "a@a", dt);
            var sig2 = new Signature ("A", "a@a", dt);
            var cm1 = new Commit (Oid (c1_oid), new Gee.ArrayList<Oid?> (), sig1, sig1, "C1 add");
            var cm2 = new Commit (Oid (c2_oid), new Gee.ArrayList<Oid?> (), sig2, sig2, "C2 edit");
            // Pass chronological [oldest, newest] order -> plan_revert MUST schedule [C2, C1] newest-first!
            sel.add (cm1);
            sel.add (cm2);
            var rev_plan = HistoryCommands.plan_revert (rsess, sel);
            assert (rev_plan.allowed && rev_plan.commits.size == 2);
            assert (rev_plan.commits.get (0).hex == c2_oid);
            assert (rev_plan.commits.get (1).hex == c1_oid);
            var r_req = new RevertRequest ();
            r_req.commits.add_all (rev_plan.commits);
            OpOutcome? rev_out = null;
            TestAsync.run ((done) => {
                rsess.operations.revert_many.begin (r_req, (o, r) => {
                    rev_out = rsess.operations.revert_many.end (r);
                    done ();
                });
            });
            assert (rev_out != null && rev_out.ok && rsess.state == RepoState.CLEAN);
            assert (!GLib.FileUtils.test (GLib.Path.build_filename (rev_dir, "r.txt"), GLib.FileTest.EXISTS));
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_rebase_plan_survives_refresh () {
        var rb = new RepoBuilder ();
        try {
            // RebasePlanViewModel.build_request () survives session.refresh_now (CLEAN) before rebase starts
            string rev_dir = rb.build_empty ();
            rb.commit_file (rev_dir, "seq.txt", "base\n", "Base");
            rb.git (rev_dir, { "checkout", "-b", "rb-race" });
            string base_rb = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (rev_dir, "p1.txt", "1\n", "P1");
            rb.commit_file (rev_dir, "p2.txt", "2\n", "P2");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? rsess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (rev_dir), null, (o, r) => {
                    try { rsess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => rsess != null && rsess.head != null, 3000));
            var rp_vm = new RebasePlanViewModel (rsess, base_rb);
            assert (WatchHelpers.wait_until (() => !rp_vm.loading && rp_vm.rows.size == 2, 3000));
            rp_vm.set_action (0, RebaseAction.REWORD);
            rp_vm.update_selected_message ("Race Safe Reword\n");
            RebaseRequest? rreq = null;
            try {
                rreq = rp_vm.build_request ();
            } catch (GLib.Error e) {
                error ("build_request failed: %s", e.message);
            }
            // Refresh before starting rebase -> must NOT break rreq
            TestAsync.run ((done) => {
                rsess.refresh_now.begin (RefreshScope.ALL, (o, r) => { rsess.refresh_now.end (r); done (); });
            });
            OpOutcome? rb_race_out = null;
            TestAsync.run ((done) => {
                rsess.operations.rebase.begin (rreq, (o, r) => {
                    rb_race_out = rsess.operations.rebase.end (r);
                    done ();
                });
            });
            assert (rb_race_out != null && rb_race_out.ok);
            assert ("Race Safe Reword" in rb.git (rev_dir, { "log", "--format=%s", base_rb + "..HEAD" }));
            rp_vm.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_git_flow_aborted_resume_and_published_finish () {
        var rb = new RepoBuilder ();
        try {
            // Git-Flow paused finish where user manually aborted merge ->
            // zero-commit branch switches to target & retries merge instead of deleting unmerged branch
            string gf_dir = rb.build_empty ();
            rb.commit_file (gf_dir, "app.txt", "v0\n", "Init");
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? gfs = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (gf_dir), null, (o, r) => {
                    try { gfs = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => gfs != null && gfs.refs != null && gfs.config != null, 3000));
            var gf_dlg = new GitFlowDialogViewModel (gfs);
            TestAsync.run ((done) => { gf_dlg.save.begin ((o, r) => { gf_dlg.save.end (r); done (); }); });
            var cfg = GitFlowConfig.load (gfs);
            gf_dlg.dispose_vm ();

            // Advance main independently so feature/rel conflict can occur
            rb.git (gf_dir, { "checkout", "main" });
            rb.commit_file (gf_dir, "app.txt", "main-div\n", "Main diverge");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (gfs, cfg, GitFlowKind.RELEASE, "3.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r); done ();
                });
            });
            rb.commit_file (gf_dir, "app.txt", "rel-3.0\n", "Release 3.0 commit");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            var rel_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/3.0", "3.0", "Rel 3.0", false, false
            );
            GitFlowFinishResult? gf_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (gfs, rel_state, (o, r) => {
                    gf_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (gf_res != null && gf_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (rb.git (gf_dir, { "tag", "-l", "v3.0" }).strip () == "");

            // User aborts the conflicted merge -> state returns to CLEAN on main without tag or deleting branch
            rb.git (gf_dir, { "merge", "--abort" });
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            assert (gfs.state == RepoState.CLEAN);
            var gfb = new OperationBannerViewModel (gfs);
            assert (WatchHelpers.wait_until (
                () => gfb.detail != "" && "aborted" in gfb.detail.ascii_down (),
                3000
            ));
            // Resuming now retries the merge into main -> pauses on conflict again, no premature tag or delete
            TestAsync.run ((done) => {
                GitFlowCommands.resume_finish.begin (gfs, (o, r) => {
                    gf_res = GitFlowCommands.resume_finish.end (r); done ();
                });
            });
            assert (gf_res != null && gf_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (rb.git (gf_dir, { "tag", "-l", "v3.0" }).strip () == "");
            assert (rb.git (gf_dir, { "branch", "--list", "release/3.0" }).strip () != "");
            rb.git (gf_dir, { "merge", "--abort" });
            TestAsync.run ((done) => {
                GitFlowCommands.cancel_finish.begin (gfs, (o, r) => {
                    GitFlowCommands.cancel_finish.end (r); done ();
                });
            });
            gfb.dispose_vm ();

            // Published feature branch with unpushed local commit deletes cleanly once merged into develop
            string gf_remote = rb.new_dir ("gf_bare_remote");
            rb.git (gf_remote, { "init", "--bare" });
            rb.git (gf_dir, { "remote", "add", "origin", gf_remote });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (gfs, cfg, GitFlowKind.FEATURE, "pub", (o, r) => {
                    GitFlowCommands.start_branch.end (r); done ();
                });
            });
            rb.commit_file (gf_dir, "pub1.txt", "1\n", "Pub 1");
            rb.git (gf_dir, { "push", "-u", "origin", "feature/pub" });
            rb.commit_file (gf_dir, "pub2.txt", "2\n", "Pub 2 local unpushed");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            var pub_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.FEATURE, "feature/pub", "pub", "", false, false
            );
            GitFlowFinishResult? pub_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (gfs, pub_state, (o, r) => {
                    pub_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (pub_res != null && pub_res.status == GitFlowFinishStatus.COMPLETED);
            assert (rb.git (gf_dir, { "branch", "--list", "feature/pub" }).strip () == "");
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_conflict_solver_binary_deleted_and_titles () {
        var rb = new RepoBuilder ();
        try {
            // Non-UTF-8 FILE_LEVEL + BOTH_DELETED Restore from Base + Operation-aware titles
            string cs_dir = rb.build_empty ();
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n' });
            rb.write_text (cs_dir, "bothdel.txt", "valuable-base\n");
            rb.write_text (cs_dir, "c.txt", "base\n");
            rb.git (cs_dir, { "add", "nu.dat", "bothdel.txt", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Base" });
            rb.git (cs_dir, { "checkout", "-b", "topic" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFF, 0xFE, '\n' });
            rb.git (cs_dir, { "rm", "bothdel.txt" });
            rb.write_text (cs_dir, "c.txt", "topic\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Topic" });
            rb.git (cs_dir, { "checkout", "main" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFD, '\n' });
            rb.git (cs_dir, { "rm", "bothdel.txt" });
            rb.write_text (cs_dir, "c.txt", "main\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Main" });
            rb.git (cs_dir, { "merge", "topic" }, null, null, true);
            // Force a DD (stage 1 only) unmerged entry for bothdel.txt to exercise BOTH_DELETED + Restore from Base
            string base_blob = rb.git (cs_dir, { "rev-parse", "HEAD~1:bothdel.txt" }).strip ();
            var ui_launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_SILENCE
            );
            ui_launcher.set_cwd (cs_dir);
            var ui_proc = ui_launcher.spawnv ({ "git", "update-index", "--index-info" });
            ui_proc.communicate_utf8 (
                "0 %s\t%s\n100644 %s 1\t%s\n".printf (
                    string.nfill (40, '0'), "bothdel.txt", base_blob, "bothdel.txt"
                ),
                null, null, null
            );
            assert (ui_proc.get_successful ());

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css != null && css.operation.kind == RepoState.MERGING, 3000));
            var cs_vm = new ConflictSolverViewModel (css, settings, new FileTarget ("c.txt"));
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "c.txt", 3000));
            // Operation-aware titles avoid ours/theirs labels
            assert ("Current (" in cs_vm.ours_title && "Incoming (" in cs_vm.theirs_title);
            assert (!("ours" in cs_vm.ours_title.ascii_down ()) && !("theirs" in cs_vm.theirs_title.ascii_down ()));

            // Invalid UTF-8 classifies as FILE_LEVEL
            cs_vm.select_file.begin ("nu.dat");
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "nu.dat", 3000));
            assert (cs_vm.file_level_only && cs_vm.classification != null
                && "UTF-8" in cs_vm.classification.reason);

            // BOTH_DELETED offers CONTENT "Restore from Base"
            cs_vm.select_file.begin ("bothdel.txt");
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "bothdel.txt", 3000));
            assert (cs_vm.file_level_only && cs_vm.classification != null
                && cs_vm.classification.incoming_resolution == ConflictResolutionKind.CONTENT);
            TestAsync.run ((done) => {
                cs_vm.resolve_file_level.begin (ConflictResolutionKind.CONTENT, (o, r) => {
                    cs_vm.resolve_file_level.end (r); done ();
                });
            });
            string restored_bd;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (cs_dir, "bothdel.txt"), out restored_bd);
            assert (restored_bd == "valuable-base\n");
            cs_vm.dispose_vm ();
            app.shutdown ();
        } catch (GLib.Error e) {
            GLib.warning ("Unexpected error in conflict solver VM test: %s", e.message);
            assert_not_reached ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_autostash_orphan_banner_and_restart_resume () {
        var rb = new RepoBuilder ();
        try {
            // 1. Orphan nogit-autostash on CLEAN surfaces Restore banner
            string cs_dir = rb.build_empty ();
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n' });
            rb.write_text (cs_dir, "c.txt", "base\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Base" });
            rb.git (cs_dir, { "checkout", "-b", "topic" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFF, 0xFE, '\n' });
            rb.write_text (cs_dir, "c.txt", "topic\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Topic" });
            rb.git (cs_dir, { "checkout", "main" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFD, '\n' });
            rb.write_text (cs_dir, "c.txt", "main\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Main" });

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css != null && css.head != null, 3000));

            rb.write_text (cs_dir, "c.txt", "dirty-stash\n");
            rb.git (cs_dir, { "stash", "push", "-m", "NoGit autostash" });
            string stash_oid = rb.git (cs_dir, { "rev-parse", "stash@{0}" }).strip ();
            GLib.FileUtils.set_contents (
                GLib.Path.build_filename (cs_dir, ".git", "nogit-autostash"),
                "%s|cherry_pick\n".printf (stash_oid)
            );
            TestAsync.run ((done) => {
                css.refresh_now.begin (RefreshScope.ALL, (o, r) => { css.refresh_now.end (r); done (); });
            });
            assert (css.state == RepoState.CLEAN && css.operation.autostash_ref == stash_oid
                && css.operation.autostash_op == "cherry_pick");
            var as_banner = new OperationBannerViewModel (css);
            assert (as_banner.visible && as_banner.show_restore_autostash
                && "stash@{0}" in as_banner.detail);
            as_banner.dispose_vm ();

            // 2. Restart mid-autostash cherry-pick -> reopen session -> Continue restores uncommitted changes
            rb.git (cs_dir, { "stash", "drop" });
            GLib.FileUtils.unlink (GLib.Path.build_filename (cs_dir, ".git", "nogit-autostash"));
            rb.write_text (cs_dir, "keep-dirty.txt", "unsaved-work\n");
            rb.git (cs_dir, { "add", "keep-dirty.txt" });
            string cp_target = rb.git (cs_dir, { "rev-parse", "topic" }).strip ();
            TestAsync.run ((done) => {
                css.refresh_now.begin (RefreshScope.ALL, (o, r) => { css.refresh_now.end (r); done (); });
            });
            var cp_req = new CherryPickRequest () { autostash = true };
            cp_req.commits.add (Oid (cp_target));
            OpOutcome? cp_out = null;
            TestAsync.run ((done) => {
                css.operations.cherry_pick.begin (cp_req, (o, r) => {
                    cp_out = css.operations.cherry_pick.end (r); done ();
                });
            });
            assert (cp_out != null && cp_out.status == OpStatus.CONFLICTS
                && css.state == RepoState.CHERRY_PICKING && css.operation.autostash_ref != null);
            app.shutdown ();

            // Reopen in brand new AppServices
            var app2 = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css2 = null;
            TestAsync.run ((done) => {
                app2.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css2 = app2.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css2 != null && css2.state == RepoState.CHERRY_PICKING, 3000));
            assert (css2.operation.autostash_ref != null);
            var rb_ban = new OperationBannerViewModel (css2);
            assert (rb_ban.visible && "stash" in rb_ban.stash_note.ascii_down ());
            rb_ban.dispose_vm ();

            TestAsync.run ((done) => {
                css2.operations.resolve_conflict.begin (
                    "c.txt", ConflictResolution.with_content (new GLib.Bytes ("resolved\n".data)),
                    (o, r) => { css2.operations.resolve_conflict.end (r); done (); }
                );
            });
            TestAsync.run ((done) => {
                css2.operations.resolve_conflict.begin ("nu.dat", ConflictResolution.use_current (),
                    (o, r) => { css2.operations.resolve_conflict.end (r); done (); });
            });
            OpOutcome? cp_cont = null;
            TestAsync.run ((done) => {
                css2.operations.continue_operation.begin ((o, r) => {
                    cp_cont = css2.operations.continue_operation.end (r); done ();
                });
            });
            assert (cp_cont != null && cp_cont.ok && css2.state == RepoState.CLEAN);
            string restored_dirty;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (cs_dir, "keep-dirty.txt"), out restored_dirty);
            assert (restored_dirty == "unsaved-work\n");
            app2.shutdown ();
        } catch (GLib.Error e) {
            error ("Unexpected error in autostash banner/resume VM test: %s", e.message);
        } finally {
            rb.cleanup ();
        }
    }


    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/viewmodels/merge_rebase_cherrypick_plans_and_vm",
            test_merge_rebase_cherrypick_plans_and_vm);
        Test.add_func ("/viewmodels/conflict_document_and_classification",
            test_conflict_document_and_classification);
        Test.add_func ("/viewmodels/conflict_document_side_take", test_conflict_document_side_take);
        Test.add_func ("/viewmodels/line_diff", test_line_diff);
        Test.add_func ("/viewmodels/conflict_document_side_texts", test_conflict_document_side_texts);
        Test.add_func ("/viewmodels/conflict_solver_vm",
            test_conflict_solver_vm);
        Test.add_func ("/viewmodels/rebase_plan_vm",
            test_rebase_plan_vm);
        Test.add_func ("/viewmodels/git_flow_cli_and_fake",
            test_git_flow_cli_and_fake);
        Test.add_func ("/viewmodels/conflict_marker_refusal_and_cherry_pick_commit_offer",
            test_conflict_marker_refusal_and_cherry_pick_commit_offer);
        Test.add_func ("/viewmodels/revert_many_newest_first_order",
            test_revert_many_newest_first_order);
        Test.add_func ("/viewmodels/rebase_plan_survives_refresh",
            test_rebase_plan_survives_refresh);
        Test.add_func ("/viewmodels/git_flow_aborted_resume_and_published_finish",
            test_git_flow_aborted_resume_and_published_finish);
        Test.add_func ("/viewmodels/conflict_solver_binary_deleted_and_titles",
            test_conflict_solver_binary_deleted_and_titles);
        Test.add_func ("/viewmodels/autostash_orphan_banner_and_restart_resume",
            test_autostash_orphan_banner_and_restart_resume);

        return Test.run ();
    }
}
