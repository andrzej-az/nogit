using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    private static void test_format_helpers () {
        var now = new GLib.DateTime.local (2026, 12, 3, 15, 0, 0);
        assert (Format.relative_date (new GLib.DateTime.local (2026, 12, 3, 14, 22, 0), now) == "Today 14:22");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 12, 2, 9, 5, 0), now) == "Yesterday 09:05");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 11, 30, 9, 5, 0), now) == "3d ago");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 11, 12, 9, 5, 0), now) == "12 Nov");
        assert (Format.relative_date (new GLib.DateTime.local (2024, 11, 12, 9, 5, 0), now) == "12 Nov 2024");
        assert (Format.initials ("Maya Singh") == "MS");
        assert (Format.initials ("maya") == "M");
        assert (Format.initials ("") == "?");
        assert (Format.ahead_behind (3, 1) == "+3-1");
        assert (Format.ahead_behind (2, 0) == "+2");
        assert (Format.ahead_behind (0, 2) == "-2");
        assert (Format.ahead_behind (0, 0) == "");
        assert (Format.file_state (FileStatus.ADDED) == "added");
        assert (Format.file_state (FileStatus.UNMERGED) == "conflict");
        assert (Format.display_path (GLib.Path.build_filename (GLib.Environment.get_home_dir (), "x"))
                == "~" + GLib.Path.DIR_SEPARATOR_S + "x");
    }


    /* Stage 4.7: Standard window header, reflog list, directories and diff stats (sample data). */
    private static void test_standard_window () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new StandardWindowViewModel (session);
        assert (vm.head_pill_text == "▶ feature/2284-keyboard-command-shortcuts");
        assert (vm.ahead_behind == "+5-1" && vm.push_count_text == "5");
        assert (vm.commit_branch == "feature/2284-keyboard-command-shortcuts");
        assert (vm.status_text.has_suffix (" · HEAD 4e1167f1 · 5 ahead, 1 behind"));

        var reflog = new ReflogListViewModel (session);
        pump_until (() => !reflog.loading && reflog.rows.get_n_items () > 0);
        var first = (ReflogRow) reflog.rows.get_item (0);
        assert (reflog.rows.get_n_items () == 3 && first.selector == "HEAD@{0}");
        assert (first.message.has_prefix ("commit: "));

        var wt = new WorkingTreeViewModel (session);
        assert (wt.directories.get_n_items () == 5);
        var root = (DirectoryRow) wt.directories.get_item (0);
        assert (root.path == "" && root.label.has_prefix (". ("));
        assert (((DirectoryRow) wt.directories.get_item (1)).path == "console/docs");
        wt.directory = "docs";
        assert (wt.unstaged.get_n_items () == 1 && wt.staged.get_n_items () == 3);
        assert (wt.directories.get_n_items () == 5);   // the directory list ignores the filter
        wt.directory = "console";                       // a parent directory includes its children
        assert (wt.unstaged.get_n_items () == 2 && wt.staged.get_n_items () == 0);
        wt.directory = "";
        assert (wt.unstaged.get_n_items () == 6);

        var changes = new ChangesPanelViewModel (session, services.settings);
        changes.show_working_file ((WorkingFileRow) wt.unstaged.get_item (0));
        pump_until (() => !changes.busy && changes.rows.size > 0);
        assert (changes.stats_text != "" && ("~" in changes.stats_text));
        changes.show_working_file (null);
        assert (changes.stats_text == "");

        changes.dispose_vm ();
        wt.dispose_vm ();
        reflog.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }


    /* Stage 4.8: tool window view models on the sample repository. */
    private static void test_tool_windows () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var target = new FileTarget ("console/web/templates/propulsion.html");

        // Compare: HEAD vs. working tree.
        var compare = new CompareViewModel (session, services.settings, target);
        pump_until (() => !compare.changes.busy && compare.changes.rows.size > 0);
        assert (compare.window_title == "Compare — propulsion.html");
        assert (compare.left_title == "HEAD: 4e1167f1" && compare.right_title == "Working Tree");
        assert (compare.summary_text == "3 changes (+3 ~3)");
        assert (compare.status_text == "propulsion.html · HEAD (4e1167f1) vs. Working Tree");
        compare.dispose_vm ();

        // Index Editor: nothing staged, three unstaged blocks; HEAD and index aligned with the working tree.
        var index = new IndexEditorViewModel (session, services.settings, target);
        pump_until (() => !index.busy && index.rows.size > 0);
        assert (index.notice == null && index.staged_blocks.size == 0 && index.unstaged_blocks.size == 3);
        assert (index.summary_text == "0 staged · 3 unstaged hunks");
        int wt_only = 0;
        foreach (var r in index.rows) {
            assert (r.head_text == r.index_text);   // unstaged change: index = HEAD
            if (r.index_text == null) {
                assert (r.wt_text != null && r.unstaged_kind == DiffRowKind.ADDED);
                wt_only++;
            }
        }
        assert (wt_only == 3 && index.rows.size == 17);
        index.dispose_vm ();
        var untracked = new IndexEditorViewModel (session, services.settings,
                                                  new FileTarget ("docs/ground-station-notes.md", null, null, false, true));
        assert (untracked.notice != null && ("untracked" in untracked.notice));
        untracked.dispose_vm ();

        // Blame: lines, authors, change navigation, highlight.
        var blame = new BlameViewModel (session, target);
        pump_until (() => !blame.loading && blame.lines.get_n_items () > 0);
        assert (blame.lines.get_n_items () == 16 && blame.selected_line == 1);
        assert (blame.summary_text == "16 lines · 5 authors");
        assert (blame.revision_label == "Working Tree" && blame.window_title == "Blame — propulsion.html");
        var first = (BlameLineRow) blame.lines.get_item (0);
        assert (first.short_id == "21d0c4a7" && blame.selected_commit_id == "21d0c4a7");
        assert (blame.current_line_text.has_prefix ("Line 1 · Daria Novak"));
        blame.next_change ();
        assert (blame.selected_line == 2);
        blame.selected_line = 11;   // 52a7d91c block is lines 10-12
        blame.prev_change ();
        assert (blame.selected_line == 9);
        blame.selected_line = 11;
        blame.next_change ();
        assert (blame.selected_line == 13);
        double newest = 1.0;
        for (uint i = 0; i < blame.lines.get_n_items (); i++) {
            newest = double.min (newest, ((BlameLineRow) blame.lines.get_item (i)).age);
        }
        assert (newest == 0.0);
        blame.highlight = BlameHighlight.AUTHOR;
        assert (blame.status_text.has_suffix ("Highlight: Author"));
        pump_until (() => blame.line_history.get_n_items () > 0);
        blame.dispose_vm ();

        // Scoped log: Working Tree row at 0 when dirty + commits touching the file, parents rewritten.
        var graph = new GraphPanelViewModel (session, services.settings, target.path);
        pump_until (() => !graph.loading && graph.row_count > 0);
        assert (graph.has_working_tree_row && graph.commit_count == 6 && graph.row_count == 7);
        assert (graph.is_working_tree_at (0) && graph.commit_at (0) == null);
        var listed = new Gee.HashSet<string> ();
        for (int i = 1; i < graph.row_count; i++) {
            listed.add (graph.commit_at (i).oid.hex);
        }
        for (int i = 1; i < graph.row_count; i++) {
            foreach (var p in graph.commit_at (i).parents) {
                assert (listed.contains (p.hex));
            }
        }
        graph.dispose_vm ();

        // The files list prefers the scoped file.
        var files = new FilesPanelViewModel ();
        files.preferred_path = "console/docs/console.md";
        var changes = new Gee.ArrayList<FileChange> ();
        changes.add (new FileChange (ChangeKind.MODIFIED, "console/web/templates/propulsion.html", null, 0, 1, 1, false, "100644", "100644"));
        changes.add (new FileChange (ChangeKind.MODIFIED, "console/docs/console.md", null, 0, 1, 1, false, "100644", "100644"));
        files.show_changes (null, changes);
        assert (files.selected != null && files.selected.path == "console/docs/console.md");
        services.shutdown ();
    }


    private static void test_operation_banner_view_model () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (fake.primary_state.info.work_tree, null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null);

        var st = fake.state_for (session.info);
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.index_files.set_all (st.head_files);
        st.worktree_files.clear ();
        st.worktree_files.set_all (st.head_files);
        st.state = RepoState.CLEAN;
        st.rebuild_status ();
        bool refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);

        var vm = new OperationBannerViewModel (session);
        assert (!vm.visible);
        assert (!vm.can_continue && !vm.can_skip && !vm.can_abort);

        // 1. Conflicting merge -> banner visible, commit disabled while conflicts > 0
        SequenceResult? m_res = null;
        session.operations.merge.begin (new MergeRequest () { target = "develop" }, (o, r) => {
            m_res = session.operations.merge.end (r).sequence_result;
        });
        pump_until (() => m_res != null && !session.operations.busy);
        assert (vm.visible && vm.has_conflicts && vm.conflict_count == 2);
        assert (vm.show_commit && !vm.can_commit && vm.can_abort && !vm.can_continue);
        assert (vm.abort_label == "Abort Merge");
        assert (vm.conflicted.get_n_items () == 2);

        // Resolve both conflicts -> can_commit becomes true
        bool r1 = false;
        session.operations.resolve_conflict.begin ("config/telemetry.toml", ConflictResolution.use_current (), (o, r) => {
            session.operations.resolve_conflict.end (r); r1 = true;
        });
        pump_until (() => r1);
        bool r2 = false;
        session.operations.resolve_conflict.begin ("config/shortcuts.json", ConflictResolution.use_incoming (), (o, r) => {
            session.operations.resolve_conflict.end (r); r2 = true;
        });
        pump_until (() => r2);
        assert (!vm.has_conflicts && vm.can_commit && vm.conflicted.get_n_items () == 0);

        // Abort merge -> returns to CLEAN and hides banner
        bool ab = false;
        session.operations.abort_operation.begin ((o, r) => {
            session.operations.abort_operation.end (r); ab = true;
        });
        pump_until (() => ab);
        assert (!vm.visible);

        // 2. Rebase conflict -> step/total, disabled Continue with tooltip
        SequenceResult? rb_res = null;
        session.operations.rebase.begin (new RebaseRequest () { upstream = "develop" }, (o, r) => {
            rb_res = session.operations.rebase.end (r).sequence_result;
        });
        pump_until (() => rb_res != null && !session.operations.busy);
        assert (vm.visible && "Rebasing" in vm.title && "step " in vm.title);
        assert (vm.show_continue && !vm.can_continue && "Resolve 2 conflicted files first" == vm.continue_tooltip);
        assert (vm.abort_label == "Abort Rebase");

        // 3. Edit stop, cherry-pick autostash note, UNMERGED state
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        st.state = RepoState.REBASE_INTERACTIVE;
        st.seq_stop_reason = OperationStopReason.EDIT;
        st.seq_stopped_oid = st.commits.get (0).oid;
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.can_amend && vm.can_continue && !vm.can_skip && "Stopped for editing" in vm.detail);

        st.state = RepoState.CHERRY_PICKING;
        st.seq_stop_reason = OperationStopReason.EMPTY;
        st.seq_autostash_ref = st.commits.get (0).oid.hex;
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.can_skip && "stash@{0}" in vm.stash_note && "already applied" in vm.detail);

        st.seq_autostash_ref = null;
        st.state = RepoState.UNMERGED;
        st.conflict_by_path.set ("config/telemetry.toml", ConflictKind.BOTH_MODIFIED);
        st.rebuild_status ();
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.abort_label == "Reset Conflicted Files…" && !vm.can_continue);

        // HistoryCommands skip & abort plans
        var abort_rb = HistoryCommands.plan_abort_operation (null,
            new OperationState (RepoState.REBASING), "1a2b3c4");
        assert ("returns to 1a2b3c4" in abort_rb.confirm_body);
        var skip_pl = HistoryCommands.plan_skip_operation (
            new OperationState (RepoState.CHERRY_PICKING, 0, null, null, null, st.commits.get (0).oid));
        assert ("Skip commit" in skip_pl.confirm_body);

        vm.dispose_vm ();
        services.shutdown ();
    }


    private static void test_investigate_vm_and_perf () {
        var rb = new RepoBuilder ();
        string dir = rb.new_dir ("investigate-vm");
        try {
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (
                dir,
                "legacy.vala",
                "// top\npublic int investigate_calc (int x, int y) {\n    return (x * 3) + y;\n}\n// bottom\n",
                "Add investigate_calc in legacy.vala"
            );
            rb.git (dir, { "mv", "legacy.vala", "modern.vala" });
            rb.git (dir, { "commit", "-m", "Move legacy.vala to modern.vala" });
            rb.commit_file (
                dir,
                "modern.vala",
                "// top\npublic   int   investigate_calc (int x, int y) {\n    return (x * 3) + y;\n}\n// extra\n",
                "Reformat whitespace in modern.vala"
            );

            var settings = new SettingsService ("/nonexistent-schema-dir");
            var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);

            var vm = new InvestigateViewModel (sess, settings, new FileTarget ("modern.vala", null, null, false, false, 2, 3));
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.hits.get_n_items () > 0 && vm.diff_text != "", 5000));
            assert (vm.frame_count () == 1);
            assert (!vm.can_go_back);
            assert (vm.can_go_deeper);

            // Ignore whitespace toggle persists to settings and re-runs
            vm.ignore_whitespace = true;
            assert (settings.investigate_ignore_ws == true);
            assert (WatchHelpers.wait_until (() => !vm.loading, 5000));

            // Step deeper pushes breadcrumb; Go back pops cleanly
            vm.select_hit (0);
            vm.go_deeper ();
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.frame_count () == 2, 5000));
            assert (vm.can_go_back);
            vm.go_back ();
            assert (vm.frame_count () == 1);
            assert (!vm.can_go_back);

            // Blame-origin candidates must use BLAME_ORIGIN (not LINE_HISTORY) and not spoof 1.0 when unreadable
            var inv_b_svc = new InvestigateService (sess, settings);
            var fake_sig = new Signature ("Dev", "dev@example.com", new GLib.DateTime.now_utc ());
            var missing_cm = new BlameCommit (
                Oid.parse ("deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"),
                fake_sig, fake_sig, "Synthetic missing origin"
            );
            var hunks = new Gee.ArrayList<BlameHunk> ();
            hunks.add (new BlameHunk (missing_cm, "nonexistent/orig.vala", 1, 2, 2));
            var fake_blame = new BlameResult (hunks, new Gee.ArrayList<string> ());
            Gee.ArrayList<InvestigateHit>? b_hits = null;
            TestAsync.run ((done) => {
                inv_b_svc.investigate_range_with_blame.begin (
                    "modern.vala", null,
                    { "// top", "public   int   investigate_calc (int x, int y) {", "    return (x * 3) + y;", "}" },
                    2, 3, true, false, 50, fake_blame, null,
                    (o, r) => {
                        try { b_hits = inv_b_svc.investigate_range_with_blame.end (r); done (); }
                        catch (GLib.Error e) { done (e); }
                    }
                );
            });
            assert (b_hits != null);
            foreach (var h in b_hits) {
                assert (h.path != "nonexistent/orig.vala");
            }

            // 10x sanity guard for rapid cancel responsiveness; tight 100 ms budget runs in tests/test_perf_budgets.vala (/perf/investigate_20k_and_reflog_5k_vm).
            int64 t_can = GLib.get_monotonic_time ();
            vm.select_lines (1, 1);
            vm.cancel_active ();
            int64 can_ms = (GLib.get_monotonic_time () - t_can) / 1000;
            assert (can_ms < 1000);
            vm.dispose_vm ();

            // 10x sanity guards; tight 500 ms / 3000 ms budgets run in tests/test_perf_budgets.vala (/perf/investigate_20k_and_reflog_5k_vm).
            var big_sb = new GLib.StringBuilder ();
            for (int i = 1; i <= 20000; i++) {
                if (i == 12345) {
                    big_sb.append ("    public int unique_perf_token_probe_20k (int n) { return n + 42; }\n");
                } else {
                    big_sb.append_printf ("    int line_padding_value_%d = %d;\n", i, i);
                }
            }
            rb.commit_file (dir, "big_20k.vala", big_sb.str, "Add 20k line file");

            var inv_svc = new InvestigateService (sess, settings);
            InvestigateBlameData? bdata = null;
            int64 t_blame = GLib.get_monotonic_time ();
            TestAsync.run ((done) => {
                inv_svc.load_file_blame.begin ("big_20k.vala", null, true, false, null, (o, r) => {
                    try { bdata = inv_svc.load_file_blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            int64 blame_ms = (GLib.get_monotonic_time () - t_blame) / 1000;
            assert (bdata != null && bdata.lines.length == 20000);
            assert (blame_ms < 5000);

            int64 t_search = GLib.get_monotonic_time ();
            Gee.ArrayList<InvestigateHit>? big_hits = null;
            TestAsync.run ((done) => {
                inv_svc.investigate_range_with_blame.begin (
                    "big_20k.vala", null, bdata.lines, 12345, 12345, true, false, 50, null, null,
                    (o, r) => {
                        try { big_hits = inv_svc.investigate_range_with_blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });
            int64 search_ms = (GLib.get_monotonic_time () - t_search) / 1000;
            assert (big_hits != null && big_hits.size >= 1 && big_hits.size <= 50);
            assert (search_ms < 30000);

            services.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_agent_vm_and_prompt_presets () {
        var rb = new RepoBuilder ();
        try {
            string dir = rb.new_dir ("agent-vm-repo");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "a.txt", "hello\n", "Initial");

            string data_dir = rb.new_dir ("agent-vm-xdg");
            var settings = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new AppServices (
                new CliBackend (), settings, data_dir, 0, false, false
            );
            services.agents.use_fake_provider = true;
            settings.set_provider_enabled ("claude", true);

            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);

            var wvm = new AgentWindowViewModel (services.agents, settings, sess);
            var tab = wvm.selected_tab;
            assert (tab != null);
            assert (tab.claude_enabled && !tab.codex_enabled);
            var svm = tab.create_draft (AgentProviderId.CLAUDE_CODE);
            assert (svm.is_draft);

            // Draft persistence
            svm.draft_prompt = "Check `foo & bar`";
            assert (WatchHelpers.wait_until (() => svm.session.composer_text == "Check `foo & bar`", 1000));
            svm.rename ("My custom title");
            assert (svm.title_text == "My custom title");

            // Folding consecutive Bash / Tool uses + deltas + simple markdown
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "b1", "git status"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "b2", "git diff"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Read", "t1", "a.txt"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Edit", "t2", "b.txt"));
            svm.apply_event (new AgentEvent (AgentEventKind.TEXT_DELTA, "Part 1 "));
            svm.apply_event (new AgentEvent (AgentEventKind.TEXT_DELTA, "Part 2"));
            bool saw_bash_2 = false;
            bool saw_tool_2 = false;
            bool saw_msg = false;
            for (uint i = 0; i < svm.rows.get_n_items (); i++) {
                var row = svm.rows.get_item (i) as AgentRow;
                if (row.kind == AgentRowKind.BASH_GROUP && row.count == 2) saw_bash_2 = true;
                if (row.kind == AgentRowKind.TOOL_GROUP && row.count == 2) saw_tool_2 = true;
                if (row.kind == AgentRowKind.ASSISTANT_MESSAGE && row.body == "Part 1 Part 2") saw_msg = true;
            }
            assert (saw_bash_2 && saw_tool_2 && saw_msg);

            string mk = AgentSessionViewModel.format_simple_markdown_pango ("- item `x & y`\n# Header");
            assert (mk.contains ("• item <tt>x &amp; y</tt>"));
            assert (mk.contains ("# Header"));

            // 5,000-row cap check
            for (int i = 0; i < 5020; i++) {
                svm.apply_event (new AgentEvent (AgentEventKind.TEXT_MESSAGE, "row %d".printf (i)));
            }
            assert (svm.rows.get_n_items () == AgentSessionViewModel.MAX_ROWS);

            // PromptPresets diff cap (200 KiB) & binary omission
            var big_lines = new Gee.ArrayList<NoGit.Core.DiffLine> ();
            for (int i = 0; i < 4000; i++) {
                big_lines.add (new NoGit.Core.DiffLine (DiffLineKind.ADDED, -1, i + 1, "line content payload 01234567890123456789012345678901234567890123456789"));
            }
            var hunks = new Gee.ArrayList<NoGit.Core.Hunk> ();
            hunks.add (new NoGit.Core.Hunk (1, 0, 1, 4000, "@@ -0,0 +1,4000 @@", big_lines));
            var fdiffs = new Gee.ArrayList<NoGit.Core.FileDiff> ();
            fdiffs.add (new NoGit.Core.FileDiff ("big.bin", "big.bin", ChangeKind.MODIFIED, "100644", "100644", 0, true, false, new Gee.ArrayList<NoGit.Core.Hunk> ()));
            fdiffs.add (new NoGit.Core.FileDiff ("big.txt", "big.txt", ChangeKind.MODIFIED, "100644", "100644", 0, false, false, hunks));
            int fc;
            int sz;
            bool trunc;
            string diff_txt = PromptPresets.build_diff_text (fdiffs, out fc, out sz, out trunc);
            assert (fc == 2 && trunc && sz <= PromptPresets.MAX_DIFF_BYTES);
            assert (diff_txt.contains ("big.bin (binary file)"));

            // CommitDialogViewModel.generate_message_async + user-edit preservation
            GLib.FileUtils.set_contents (GLib.Path.build_filename (dir, "a.txt"), "changed\n");
            rb.git (dir, { "add", "a.txt" });
            var cvm = new CommitDialogViewModel.for_session (sess, settings);
            PromptPresetPreview? preview = null;
            TestAsync.run ((done) => {
                PromptPresets.build_commit_message_preview.begin (sess, settings, null, (o, r) => {
                    try { preview = PromptPresets.build_commit_message_preview.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (preview != null && preview.file_count >= 1);
            bool gen_done = false;
            cvm.generate_message_async.begin (services.agents, AgentProviderId.CLAUDE_CODE, preview.prompt, (o, r) => {
                cvm.generate_message_async.end (r);
                gen_done = true;
            });
            assert (WatchHelpers.wait_until (() => gen_done, 5000));
            assert (cvm.message == "feat: update workspace implementation");
            assert (cvm.pending_generated_message == null);

            cvm.dispose_vm ();
            wvm.dispose_vm ();
            services.shutdown ();
        } catch (GLib.FileError e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }


    private static void test_prefs_welcome_and_tag_grouping () {
        var rb = new RepoBuilder ();
        string? prev_global_cfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        try {
            string tmp_dir = rb.new_dir ("prefs-vm");
            string global_cfg = Path.build_filename (tmp_dir, "gitconfig");
            GLib.FileUtils.set_contents (global_cfg, "[user]\n\tname = Old Name\n\temail = old@example.com\n");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", global_cfg, true);

            var backend = new NoGit.Git.CliBackend ();
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (backend, settings, null, 0, false, false);

            // 1. PrefsViewModel draft buffering, validation, global config write, privacy & low-level reset
            var prefs = new PrefsViewModel (services);
            assert (prefs.categories.get_n_items () == 9);
            assert (!settings.is_provider_enabled ("claude") && !settings.is_provider_enabled ("codex"));

            bool loaded = false;
            prefs.load_external_state_async.begin (null, (o, r) => {
                prefs.load_external_state_async.end (r);
                loaded = true;
            });
            assert (WatchHelpers.wait_until (() => loaded, 8000));
            assert (prefs.global_user_name == "Old Name");
            assert (prefs.global_user_email == "old@example.com");

            // Search filtering
            prefs.search_query = "AI";
            assert (prefs.categories.get_n_items () == 2);
            prefs.search_query = "Codex";
            assert (prefs.categories.get_n_items () == 1);
            assert (((PrefCategoryItem) prefs.categories.get_item (0)).id == "ai");
            prefs.search_query = "";
            assert (prefs.categories.get_n_items () == 9);

            // Discard leaves SettingsService and global config untouched
            prefs.tab_width = 8;
            prefs.global_user_name = "Discarded";
            prefs.discard ();
            assert (prefs.tab_width == 4 && settings.tab_width == 4);
            assert (prefs.global_user_name == "Old Name");

            // Validation blocks bad email and out-of-range tab width
            prefs.global_user_email = "not-an-email";
            assert (!prefs.can_apply && prefs.validation_error != null);
            prefs.global_user_email = "new@example.com";
            prefs.tab_width = 99;
            assert (!prefs.can_apply && prefs.validation_error != null);
            prefs.tab_width = 2;
            assert (prefs.can_apply && prefs.validation_error == null);

            // Apply persists GSettings + global git config via AppServices.set_global_config
            prefs.global_user_name = "New User";
            prefs.claude_enabled = true;
            bool applied = false;
            bool apply_ok = false;
            prefs.apply_async.begin (null, (o, r) => {
                apply_ok = prefs.apply_async.end (r);
                applied = true;
            });
            assert (WatchHelpers.wait_until (() => applied, 8000));
            assert (apply_ok);
            assert (settings.tab_width == 2);
            assert (settings.is_provider_enabled ("claude"));

            // Worktrees (Commands page): location, folder, name pattern, after creating
            assert (prefs.worktree_location_index == 0 && prefs.worktree_name_pattern == "{repo}-{branch}");
            assert (prefs.worktree_path_preview == "Example: ~/code/nogit-feature-login");
            prefs.worktree_name_pattern = "{repo}";
            assert (!prefs.can_apply && prefs.validation_error != null);
            prefs.worktree_name_pattern = "wt-{repo}-{branch}";
            assert (prefs.can_apply);
            assert (prefs.worktree_path_preview.has_suffix ("wt-nogit-feature-login"));
            string not_dir = Path.build_filename (tmp_dir, "gitconfig");
            prefs.worktree_root = not_dir;
            prefs.worktree_location_index = 1;
            assert (!prefs.can_apply && prefs.validation_error != null);
            string wt_root = Path.build_filename (tmp_dir, "trees");
            prefs.worktree_root = wt_root;
            assert (prefs.can_apply);
            assert (prefs.worktree_path_preview.has_suffix (Path.build_filename ("trees", "nogit", "feature-login")));
            prefs.worktree_after_create_index = 2;
            applied = false;
            prefs.apply_async.begin (null, (o, r) => {
                apply_ok = prefs.apply_async.end (r);
                applied = true;
            });
            assert (WatchHelpers.wait_until (() => applied, 8000));
            assert (apply_ok);
            assert (settings.worktree_location == WorktreeLocation.IN_FOLDER);
            assert (settings.worktree_root == wt_root && settings.effective_worktree_root () == wt_root);
            assert (settings.worktree_name_pattern == "wt-{repo}-{branch}");
            assert (settings.worktree_after_create == WorktreeAfterCreateMode.STAY);
            prefs.reset_low_level_key ("worktree-location");
            prefs.reset_low_level_key ("worktree-name-pattern");
            prefs.reset_low_level_key ("worktree-after-create");
            prefs.reset_low_level_key ("worktree-root");
            assert (settings.worktree_location == WorktreeLocation.NEXT_TO_REPO && settings.effective_worktree_root () == null);
            assert (settings.worktree_name_pattern == "{repo}-{branch}" && settings.worktree_root == "");
            assert (settings.worktree_after_create == WorktreeAfterCreateMode.SWITCH_HERE);
            assert (prefs.worktree_location_index == 0 && prefs.worktree_after_create_index == 0);

            string disk_cfg = "";
            GLib.FileUtils.get_contents (global_cfg, out disk_cfg);
            assert ("New User" in disk_cfg && "new@example.com" in disk_cfg);

            // Privacy actions & low-level reset
            settings.mark_preset_confirmed ("commit");
            assert (settings.is_preset_confirmed ("commit"));
            prefs.forget_confirmed_presets ();
            assert (!settings.is_preset_confirmed ("commit"));
            prefs.reset_low_level_key ("tab-width");
            assert (settings.tab_width == 4);

            // 2. CredentialService test listing & ssh-agent status check
            var cred = new CredentialService ();
            var items = new Gee.ArrayList<StoredCredential> ();
            items.add (new StoredCredential ("https", "github.com", "", "alice", ""));
            cred.set_test_saved_credentials (items);
            Gee.ArrayList<StoredCredential>? listed = null;
            cred.list_saved.begin (null, (o, r) => {
                try { listed = cred.list_saved.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            assert (WatchHelpers.wait_until (() => listed != null, 3000));
            assert (listed.size == 1 && listed.get (0).host == "github.com");
            string? ssh_status = null;
            CredentialService.check_ssh_agent_status.begin (null, (o, r) => {
                ssh_status = CredentialService.check_ssh_agent_status.end (r);
            });
            assert (WatchHelpers.wait_until (() => ssh_status != null, 3000));
            assert (ssh_status.length > 0);
            cred.set_test_saved_credentials (null);

            // 3. WelcomeWizardViewModel Steps 1 & 3
            var empty_cfg = Path.build_filename (tmp_dir, "empty_gitconfig");
            GLib.FileUtils.set_contents (empty_cfg, "");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", empty_cfg, true);

            var wizard = new WelcomeWizardViewModel (settings);
            bool probed = false;
            wizard.probe_environment_async.begin (services, null, (o, r) => {
                wizard.probe_environment_async.end (r);
                probed = true;
            });
            assert (WatchHelpers.wait_until (() => probed, 8000));
            assert (wizard.git_valid);
            assert (wizard.needs_identity_step);
            assert (!wizard.save_global_identity);

            wizard.git_path = "/nonexistent/nogit-missing-git";
            bool bad_git_done = false;
            bool bad_git_ok = true;
            wizard.check_git_async.begin (null, (o, r) => {
                bad_git_ok = wizard.check_git_async.end (r);
                bad_git_done = true;
            });
            assert (WatchHelpers.wait_until (() => bad_git_done, 5000));
            assert (!bad_git_ok && !wizard.git_valid && wizard.git_error != null);

            wizard.global_user_name = "Wizard User";
            wizard.global_user_email = "wiz@example.com";
            assert ("Wizard User" in wizard.identity_confirm_message ());
            bool id_written = false;
            wizard.write_global_identity_async.begin (services, null, (o, r) => {
                wizard.write_global_identity_async.end (r);
                id_written = true;
            });
            assert (WatchHelpers.wait_until (() => id_written, 5000));
            string wiz_cfg = "";
            GLib.FileUtils.get_contents (empty_cfg, out wiz_cfg);
            assert ("Wizard User" in wiz_cfg && "wiz@example.com" in wiz_cfg);

            // 4. Tag-Grouping classification in BranchesPanelViewModel
            var dummy_oid = Oid ("0123456789abcdef0123456789abcdef01234567");
            var tag_store = new GLib.ListStore (typeof (BranchRow));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/v1.0.0", "v1.0.0", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 0, 0));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/milestone-alpha", "milestone-alpha", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 1, 1));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/misc-snap", "misc-snap", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 2, 2));
            var groups = BranchesPanelViewModel.compute_tag_groups (tag_store, "v*", "milestone-*", "Other");
            assert (groups.size == 3);
            assert (groups.get (0).label == "Release (1)");
            assert (groups.get (1).label == "Milestone (1)");
            assert (groups.get (2).label == "Other (1)");

            wizard.dispose_vm ();
            prefs.dispose_vm ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (prev_global_cfg != null) {
                Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_global_cfg, true);
            } else {
                Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            }
            rb.cleanup ();
        }
    }


    private static void test_welcome_wizard () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        assert (!settings.first_run_completed);
        var vm = new WelcomeWizardViewModel (settings);
        assert (vm.style == MainWindowStyle.LOG && vm.theme_index == 0);
        bool finished = false;
        vm.finished.connect (() => { finished = true; });
        vm.style = MainWindowStyle.STANDARD;
        vm.theme_index = 2;
        vm.actions.activate_action ("finish", null);
        assert (finished);
        assert (settings.first_run_completed);
        assert (settings.main_window_style == MainWindowStyle.STANDARD);
        assert (settings.window_theme == "system");
        assert (MainWindowStyle.LOG.screen_id () == "log_window");
    }


    private static void test_welcome_wizard_dismiss () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var vm = new WelcomeWizardViewModel (settings);
        bool finished = false;
        vm.finished.connect (() => { finished = true; });
        vm.style = MainWindowStyle.WORKING_TREE;
        vm.dismiss ();
        assert (vm.completed);
        assert (settings.first_run_completed);
        assert (settings.main_window_style == MainWindowStyle.WORKING_TREE);
        assert (!finished);  // dismiss opens nothing else
        vm.finish ();        // a later finish is a no-op
        assert (!finished);

        var revisit = new WelcomeWizardViewModel (settings, true);
        bool revisit_finished = false;
        revisit.finished.connect (() => { revisit_finished = true; });
        revisit.finish ();
        assert (revisit_finished && revisit.revisit);
    }


    /* Review finding 5: an executable that failed the check is not saved when the wizard is dismissed. */
    private static void test_welcome_wizard_dismiss_skips_invalid_git () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        settings.git_path = "";
        var vm = new WelcomeWizardViewModel (settings);
        vm.git_path = "/nonexistent/nogit-review-git";
        bool checked = false;
        vm.check_git_async.begin (null, (o, res) => {
            vm.check_git_async.end (res);
            checked = true;
        });
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + 5000000;
        while (!checked && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        assert (checked && !vm.git_valid);

        vm.style = MainWindowStyle.LOG;
        vm.dismiss ();
        assert (settings.git_path == "");                       // the bad path is not saved
        assert (settings.main_window_style == MainWindowStyle.LOG);  // the other choices are
        assert (settings.first_run_completed);
    }


    private static void test_startup_plan_table () {
        // first_run, show_on_startup, has_last -> action
        // first_run_completed, has_last_repository -> action
        assert (StartupPlan.decide (false, true) == StartupAction.WIZARD);
        assert (StartupPlan.decide (false, false) == StartupAction.WIZARD);
        assert (StartupPlan.decide (true, true) == StartupAction.OPEN_LAST);
        assert (StartupPlan.decide (true, false) == StartupAction.EMPTY_MAIN_WINDOW);
    }


    private static void test_switch_guard_table () {
        // busy, network, title, amend dirty -> verdict
        assert (RepositorySwitchGuard.check ("r", false, false, null, false).kind == SwitchVerdictKind.OK);
        assert (RepositorySwitchGuard.check ("r", true, false, "Push", false).kind == SwitchVerdictKind.BLOCKED);
        assert (RepositorySwitchGuard.check ("r", false, true, "Fetch", true).kind == SwitchVerdictKind.BLOCKED);
        assert (RepositorySwitchGuard.check ("r", true, false, null, false).message.contains ("An operation"));
        assert (RepositorySwitchGuard.check ("r", false, false, null, true).kind == SwitchVerdictKind.CONFIRM);
        // A running job wins over an unsaved amend message: the switch is blocked, not confirmed.
        assert (RepositorySwitchGuard.check ("r", true, false, "Commit", true).kind == SwitchVerdictKind.BLOCKED);
    }


    private static void test_repository_switcher_vm () {
        var reg = new RepositoryRegistry (null, 0, true);
        var a = reg.add ("/t/alpha", "alpha");
        var b = reg.add ("/t/beta", "beta");
        var c = reg.add ("/t/gamma", "gamma");
        var now = new GLib.DateTime.now_utc ();
        a.last_opened = now;
        b.last_opened = now.add_seconds (-60);
        c.last_opened = now.add_seconds (-120);

        var recent = RepositorySwitcherViewModel.recent_for (reg, "/t/alpha");
        assert (recent.size == 2);
        assert (recent.get (0).path == "/t/beta");
        assert (recent.get (1).path == "/t/gamma");
        assert (RepositorySwitcherViewModel.recent_for (reg, "/t/alpha", 1).size == 1);

        assert (RepositorySwitcherViewModel.label_for ("odyssey", "main") == "odyssey \u00b7 main");
        assert (RepositorySwitcherViewModel.label_for ("odyssey", null) == "odyssey");
        assert (RepositorySwitcherViewModel.label_for ("odyssey", "") == "odyssey");
    }


    private static void test_repo_settings_and_init_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.config != null && !session.is_refreshing);

        var vm = new RepoSettingsViewModel (session);
        assert (vm.user_name == "" && vm.user_email == "");
        assert ("Stuart Corrans" in vm.effective_identity_hint);
        assert (vm.remotes.get_n_items () == 1);
        assert (vm.selected_remote != null && vm.selected_remote.name == "origin");

        // Identity save sets local overrides; empty save unsets back to global
        vm.user_name = "Local Author";
        vm.user_email = "local@example.com";
        bool id_saved = false;
        vm.save_identity.begin ((o, r) => { id_saved = vm.save_identity.end (r); });
        pump_until (() => id_saved);
        assert (session.config.get_string ("user.name") == "Local Author");
        assert (session.config.get_string ("user.email") == "local@example.com");

        vm.user_name = "";
        vm.user_email = "";
        bool id_cleared = false;
        vm.save_identity.begin ((o, r) => { id_cleared = vm.save_identity.end (r); });
        pump_until (() => id_cleared);
        assert (session.config.get_string ("user.name") == "Stuart Corrans");

        // SSH command: saved trimmed to the local core.sshCommand, removed again by an empty field
        assert (vm.ssh_command == "");
        assert (vm.effective_ssh_hint != "");
        vm.ssh_command = "  ssh -i ~/.ssh/id_ed25519_test  ";
        bool ssh_saved = false;
        vm.save_ssh_command.begin ((o, r) => { ssh_saved = vm.save_ssh_command.end (r); });
        pump_until (() => ssh_saved && session.config.get_string ("core.sshCommand") != null);
        assert (session.config.get_string ("core.sshCommand") == "ssh -i ~/.ssh/id_ed25519_test");
        assert (vm.ssh_command_error == null);
        // A config refresh after the save keeps the field in step with .git/config
        pump_until (() => !session.is_refreshing);
        assert (vm.ssh_command == "ssh -i ~/.ssh/id_ed25519_test");

        vm.ssh_command = "";
        bool ssh_cleared = false;
        vm.save_ssh_command.begin ((o, r) => { ssh_cleared = vm.save_ssh_command.end (r); });
        pump_until (() => ssh_cleared && session.config.get_string ("core.sshCommand") == null);

        // Worktrees tab: copy-files patterns (multi-valued) and the default color
        assert (vm.worktree_copy_files == "" && vm.worktree_default_color_index == 0);
        vm.worktree_copy_files = " .env\n\n.vscode/\n.env\n  local.properties ";
        assert (string.joinv ("|", vm.worktree_copy_patterns ()) == ".env|.vscode/|local.properties");
        vm.worktree_default_color_index = 3;   // orange
        bool wt_saved = false;
        vm.save_all_async.begin ((o, r) => { wt_saved = vm.save_all_async.end (r); });
        pump_until (() => wt_saved && session.config.get_string (NoGit.Services.WorktreeService.DEFAULT_COLOR_KEY) == "orange");
        var copy_vals = session.config.get_all (NoGit.Services.WorktreeService.COPY_FILES_KEY);
        assert (copy_vals.size == 3 && copy_vals[0] == ".env" && copy_vals[2] == "local.properties");
        assert (session.worktrees.copy_patterns ().size == 3);
        var vm_again = new RepoSettingsViewModel (session);
        assert (vm_again.worktree_copy_files == ".env\n.vscode/\nlocal.properties");
        assert (vm_again.worktree_default_color_index == 3);
        vm_again.worktree_copy_files = "";
        vm_again.worktree_default_color_index = 0;
        wt_saved = false;
        vm_again.save_all_async.begin ((o, r) => { wt_saved = vm_again.save_all_async.end (r); });
        pump_until (() => wt_saved && session.config.get_string (NoGit.Services.WorktreeService.DEFAULT_COLOR_KEY) == null);
        assert (session.config.get_all (NoGit.Services.WorktreeService.COPY_FILES_KEY).size == 0);
        vm_again.dispose_vm ();

        // The hint names an inherited value and warns when GIT_SSH_COMMAND overrides the setting
        assert ("ssh -i ~/.ssh/global" in RepoSettingsViewModel.ssh_hint_text ("ssh -i ~/.ssh/global", null));
        assert (!("GIT_SSH_COMMAND" in RepoSettingsViewModel.ssh_hint_text ("", null)));
        assert (!("GIT_SSH_COMMAND" in RepoSettingsViewModel.ssh_hint_text ("", "  ")));
        assert ("GIT_SSH_COMMAND" in RepoSettingsViewModel.ssh_hint_text ("", "ssh -v"));

        // Syntactic URL validation + add / rename / set-url / remove
        assert (NoGit.Git.RefNameRules.validate_remote_url ("https://example.com/org/repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("git@github.com:org/repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("/tmp/bare-repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("not a url") != null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("https://") != null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("-opt") != null);

        assert (!vm.has_unsaved_remote_edits ());
        vm.begin_add_remote ();
        assert (!vm.has_unsaved_remote_edits ());
        vm.remote_name_input = "upstream";
        assert (vm.has_unsaved_remote_edits ());
        vm.remote_url_input = "bad url";
        assert (!vm.can_apply_remote && vm.remote_validation_error != null);

        vm.remote_url_input = "https://example.com/upstream.git";
        assert (vm.can_apply_remote && vm.remote_validation_error == null);
        bool added = false;
        vm.apply_remote_form.begin ((o, r) => { added = vm.apply_remote_form.end (r); });
        pump_until (() => added && session.config.get_string ("remote.upstream.url") != null);
        assert (vm.remotes.get_n_items () == 2);
        assert (!vm.has_unsaved_remote_edits ());

        vm.select_remote_by_name ("upstream");
        vm.remote_name_input = "mirror";
        vm.remote_url_input = "git@example.com:team/mirror.git";
        assert (vm.can_apply_remote);
        bool updated = false;
        vm.apply_remote_form.begin ((o, r) => { updated = vm.apply_remote_form.end (r); });
        pump_until (() => updated && session.config.get_string ("remote.mirror.url") == "git@example.com:team/mirror.git");
        assert (session.config.get_string ("remote.upstream.url") == null);

        vm.select_remote_by_name ("mirror");
        bool removed = false;
        vm.remove_remote.begin (vm.selected_remote.name, (o, r) => { removed = vm.remove_remote.end (r); });
        pump_until (() => removed && vm.remotes.get_n_items () == 1);

        // Performance toggles: untrackedCache & fsmonitor config updates
        bool uc_ok = false;
        vm.set_untracked_cache_async.begin (true, (o, r) => { uc_ok = vm.set_untracked_cache_async.end (r); });
        pump_until (() => uc_ok && vm.untracked_cache_enabled);
        assert (session.config.get_string ("core.untrackedCache") == "true");

        bool fsm_ok = false;
        vm.set_fsmonitor_async.begin (true, (o, r) => { fsm_ok = vm.set_fsmonitor_async.end (r); });
        pump_until (() => fsm_ok && vm.fsmonitor_enabled);
        assert (session.config.get_string ("core.fsmonitor") == "true");

        // Repository intake: init, and the nested refusal on disk (RepositoryIntake)
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-vm-init-XXXXXX");
            string repo_dir = Path.build_filename (tmp, "fresh-repo");
            DirUtils.create_with_parents (repo_dir, 0755);
            string? inited = null;
            RepositoryIntake.init_repository.begin (services, repo_dir, null, false, null, (o, r) => {
                try { inited = RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => inited != null);
            assert (RepositoryIntake.is_same_path (repo_dir, repo_dir + "/"));
            assert (!RepositoryIntake.is_same_path (repo_dir, Path.build_filename (repo_dir, "nested")));
            assert (inited == NoGit.Core.PathUtil.canonical_path (repo_dir));

            // Real .git folder inside repo_dir/sub triggers nested refusal unless allow_nested == true
            string sub = Path.build_filename (repo_dir, "nested");
            DirUtils.create_with_parents (Path.build_filename (repo_dir, ".git"), 0755);
            DirUtils.create_with_parents (sub, 0755);
            GLib.Error? nested_err = null;
            bool nested_done = false;
            RepositoryIntake.init_repository.begin (services, sub, "main", false, null, (o, r) => {
                try { RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { nested_err = e; }
                nested_done = true;
            });
            pump_until (() => nested_done);
            assert (nested_err != null && "already inside" in nested_err.message);

            string? nested_ok = null;
            RepositoryIntake.init_repository.begin (services, sub, "main", true, null, (o, r) => {
                try { nested_ok = RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => nested_ok != null);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp)); } catch (GLib.Error _e) {}
            }
        }

        vm.dispose_vm ();
        services.shutdown ();
    }


    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/viewmodels/format_helpers", test_format_helpers);
        Test.add_func ("/viewmodels/standard_window", test_standard_window);
        Test.add_func ("/viewmodels/tool_windows", test_tool_windows);
        Test.add_func ("/viewmodels/operation_banner", test_operation_banner_view_model);
        Test.add_func ("/viewmodels/investigate_vm_and_perf",
            test_investigate_vm_and_perf);
        Test.add_func ("/viewmodels/agent_vm_and_prompt_presets",
            test_agent_vm_and_prompt_presets);
        Test.add_func ("/viewmodels/prefs_welcome_and_tag_grouping",
            test_prefs_welcome_and_tag_grouping);
        Test.add_func ("/viewmodels/welcome_wizard", test_welcome_wizard);
        Test.add_func ("/viewmodels/welcome_wizard/dismiss", test_welcome_wizard_dismiss);
        Test.add_func ("/viewmodels/welcome_wizard/dismiss_skips_invalid_git", test_welcome_wizard_dismiss_skips_invalid_git);
        Test.add_func ("/viewmodels/startup_plan/table", test_startup_plan_table);
        Test.add_func ("/viewmodels/switch_guard/table", test_switch_guard_table);
        Test.add_func ("/viewmodels/repository_switcher/recent_and_label", test_repository_switcher_vm);
        Test.add_func ("/viewmodels/repo_settings_and_init_vm", test_repo_settings_and_init_vm);

        return Test.run ();
    }
}
