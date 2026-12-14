using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _hw_app = null;

    private static Gtk.Application make_hw_app () {
        if (_hw_app == null) {
            _hw_app = new Gtk.Application ("dev.nogit.NoGit.HistoryWorkflowTest", ApplicationFlags.NON_UNIQUE);
            try {
                _hw_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _hw_app;
    }

    private delegate bool HistoryCondFn ();

    private static void wait_hw (string what, HistoryCondFn fn, int timeout_ms = 12000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            while (!fn () && ctx.pending ()) {
                ctx.iteration (false);
            }
            if (!fn ()) {
                ctx.iteration (false);
                if (!fn ()) {
                    Thread.usleep (1000);
                }
            }
        }
        if (!fn ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private static void drain_hw (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static string make_hw_tmp () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-hw-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void remove_dir_hw (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var dir = Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    remove_dir_hw (Path.build_filename (path, name));
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            DirUtils.remove (path);
        } else if (FileUtils.test (path, FileTest.EXISTS)) {
            FileUtils.chmod (path, 0644);
            FileUtils.unlink (path);
        }
    }

    private class HwStallMeter : GLib.Object {
        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public void start () {
            max_gap_us = 0;
            stall_count = 0;
            last_tick = GLib.get_monotonic_time ();
            if (timer_id == 0) {
                timer_id = GLib.Timeout.add (5, () => {
                    int64 now = GLib.get_monotonic_time ();
                    int64 gap = now - last_tick - 5 * 1000;
                    if (gap > max_gap_us) {
                        max_gap_us = gap;
                    }
                    if (gap > PerfMonitor.STALL_THRESHOLD_US) {
                        stall_count++;
                    }
                    last_tick = now;
                    return GLib.Source.CONTINUE;
                });
            }
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }

        public override void dispose () {
            stop ();
            base.dispose ();
        }
    }

    private static void import_rebase_commits (
        string repo,
        string branch,
        int start_num,
        int total_count,
        string? parent_ref = null
    ) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        var stream = new GLib.StringBuilder ();
        string last_mark = "";
        int64 base_epoch = 1700000000;
        for (int i = 0; i < total_count; i++) {
            int n = start_num + i;
            int mark = i + 1;
            stream.append_printf ("commit refs/heads/%s\n", branch);
            stream.append_printf ("mark :%d\n", mark);
            stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) (base_epoch + n));
            string msg = "Commit %05d\n".printf (n);
            stream.append_printf ("data %d\n%s\n", msg.length, msg);
            if (i == 0 && parent_ref != null) {
                stream.append_printf ("from %s\n", parent_ref);
            } else if (i > 0) {
                stream.append_printf ("from %s\n", last_mark);
            }
            string fname = "file_%s.txt".printf (branch.replace ("/", "_"));
            string payload = "rev-%05d\n".printf (n);
            stream.append_printf ("M 100644 inline %s\n", fname);
            stream.append_printf ("data %d\n%s\n", payload.length, payload);
            last_mark = ":%d".printf (mark);
        }
        stream.append ("done\n");
        try {
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string out_s, err_s;
            proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("fast-import failed: %s", err_s);
            }
        } catch (GLib.Error e) {
            error ("fast-import spawn failed: %s", e.message);
        }
    }

    private static Gtk.Window open_solver_for (
        Gtk.Window parent,
        RepositorySession session,
        string path
    ) {
        Gtk.Window? cs_win = null;
        View.set_open_window_hook (parent, (child) => { cs_win = child; });
        var opened = ToolActions.open (parent, "conflict_solver", new FileTarget (path));
        if (cs_win == null) {
            cs_win = opened;
        }
        wait_hw ("conflict solver opened for " + path, () => cs_win != null);
        View.set_open_window_hook (parent, null);

        var cs_view = View.for_window (cs_win) as ConflictSolverView;
        assert (cs_view != null && cs_view.view_model != null);
        wait_hw ("conflict solver loaded " + path,
            () => !cs_view.view_model.loading
               && cs_view.view_model.document != null
               && cs_view.view_model.current_path == path);
        return cs_win;
    }

    private static void resolve_and_save_path (
        Gtk.Window cs_win,
        RepositorySession session,
        string path,
        bool take_ours = true
    ) {
        var cs_view = View.for_window (cs_win) as ConflictSolverView;
        assert (cs_view != null && cs_view.view_model != null);
        if (cs_view.view_model.current_path != path) {
            cs_view.view_model.select_file.begin (path);
            wait_hw ("switched solver to " + path,
                () => !cs_view.view_model.loading && cs_view.view_model.current_path == path);
        }
        var choice = take_ours ? ConflictChoice.CURRENT : ConflictChoice.INCOMING;
        int nreg = cs_view.view_model.document.region_count;
        for (int i = 0; i < nreg; i++) {
            cs_view.view_model.take_region (i, choice);
        }
        assert (cs_view.view_model.document.unresolved_count == 0);
        bool saved = false;
        cs_view.view_model.save.begin (true, (o, r) => {
            saved = cs_view.view_model.save.end (r);
        });
        wait_hw ("saved " + path, () => saved && !(path in session.operation.conflicted_paths));
    }

    private static void commit_concluding_via_dialog (
        Gtk.Window parent,
        RepositorySession session,
        string? override_message = null
    ) {
        Gtk.Window? dlg = null;
        View.set_open_window_hook (parent, (child) => { dlg = child; });
        assert (((Gtk.Widget) parent).activate_action_variant ("repo.commit", null));
        wait_hw ("commit dialog opens", () => dlg != null);
        View.set_open_window_hook (parent, null);

        var cd_view = View.for_window (dlg) as CommitDialogView;
        var b = View.builder_of (dlg);
        assert (cd_view != null && cd_view.view_model != null && b != null);
        assert (cd_view.view_model.concluding_operation);
        if (override_message != null) {
            cd_view.view_model.message = override_message;
        } else {
            wait_hw ("commit message prefilled", () => cd_view.view_model.message.strip () != "");
        }
        var ok_btn = b.get_object ("commit_ok_btn") as Gtk.Button;
        assert (ok_btn != null);
        ok_btn.clicked ();
        wait_hw ("commit dialog closes after commit", () => !dlg.get_visible ());
        drain_hw (15);
    }

    /**
     * E2E integration test for all 7 Stage 7 flows with BOTH Log and Working Tree windows open
     * simultaneously on one shared RepositorySession, verifying cross-window live updates.
     */
    private static void test_history_workflow_two_windows () {
        var rb = new RepoBuilder ();
        string cfg_dir = make_hw_tmp ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg_dir, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        Gtk.Window? log_win = null;
        Gtk.Window? wt_win = null;

        try {
            // Setup repo with 2-file conflict, 3-commit rebase conflict, 2-commit cherry-pick, and revert target
            string tmp = rb.build_empty ();
            rb.commit_file (tmp, "a.txt", "a-base\n", "Base A");
            rb.commit_file (tmp, "b.txt", "b-base\n", "Base B");
            rb.commit_file (tmp, "r.txt", "r-base\n", "Base R");
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();

            rb.git (tmp, { "checkout", "-b", "topic-merge" });
            rb.commit_file (tmp, "a.txt", "a-topic\n", "Topic merges A");
            rb.commit_file (tmp, "b.txt", "b-topic\n", "Topic merges B");

            rb.git (tmp, { "checkout", "-b", "topic-cp", base_oid });
            rb.commit_file (tmp, "a.txt", "a-cp1\n", "CP 1 conflict");
            string cp1 = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (tmp, "cp2.txt", "cp2\n", "CP 2 clean");
            string cp2 = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();

            rb.git (tmp, { "checkout", "-b", "topic-rebase", base_oid });
            rb.commit_file (tmp, "rb1.txt", "1\n", "RB 1");
            rb.commit_file (tmp, "a.txt", "a-rb2\n", "RB 2 conflict");
            rb.commit_file (tmp, "rb3.txt", "3\n", "RB 3");

            rb.git (tmp, { "checkout", "-b", "topic-ir", base_oid });
            rb.commit_file (tmp, "ir1.txt", "1\n", "IR One");
            rb.commit_file (tmp, "ir2.txt", "2\n", "IR Two drop");
            rb.commit_file (tmp, "ir3.txt", "3\n", "IR Three");
            rb.commit_file (tmp, "ir4.txt", "4\n", "IR Four");
            rb.commit_file (tmp, "ir5.txt", "5\n", "IR Five");

            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "a.txt", "a-main\n", "Main diverges A");
            rb.commit_file (tmp, "b.txt", "b-main\n", "Main diverges B");
            rb.commit_file (tmp, "r.txt", "r-1\n", "Revert target R");
            string rev_target = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (tmp, "r.txt", "r-2\n", "Main later R");

            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_hw ("session ready", () => session != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            log_win = nav.build_window_for ("log_window", make_hw_app (), ctx);
            wt_win = nav.build_window_for ("working_tree_window", make_hw_app (), ctx);
            log_win.present ();
            wt_win.present ();

            var log_view = View.for_window (log_win) as MainWindowView;
            var wt_view = View.for_window (wt_win) as MainWindowView;
            assert (log_view != null && wt_view != null);
            wait_hw ("both windows ready",
                () => !session.is_refreshing && !log_view.graph_vm.loading && log_view.graph_vm.commit_count > 0);
            drain_hw (15);

            // ---- Flow 1: 2-file conflicting merge -> Conflict Solver -> Commit dialog ----
            string pre_merge_head = session.head.oid.hex;
            session.operations.merge.begin (new MergeRequest () { target = "topic-merge" });
            wait_hw ("both banners show MERGING w/ 2 conflicts", () =>
                log_view.banner_vm.visible && wt_view.banner_vm.visible
                && session.operation.kind == RepoState.MERGING
                && session.operation.conflicted_paths.size == 2
                && log_view.banner_vm.has_conflicts && wt_view.banner_vm.has_conflicts);

            // Conflict marker staging refusal check
            string? refused_msg = null;
            ulong ref_sig = wt_view.working_tree_vm.refused.connect ((t, m) => { refused_msg = m; });
            OpOutcome? stage_out = null;
            wt_view.working_tree_vm.stage_all.begin ((o, r) => {
                stage_out = wt_view.working_tree_vm.stage_all.end (r);
            });
            wait_hw ("conflict marker stage refused", () => refused_msg != null);
            assert (stage_out == null && "Conflict Solver" in refused_msg);
            wt_view.working_tree_vm.disconnect (ref_sig);

            // Resolve both files in one reused Conflict Solver window
            var cs = open_solver_for (wt_win, session, "a.txt");
            resolve_and_save_path (cs, session, "a.txt", true);
            resolve_and_save_path (cs, session, "b.txt", false);
            cs.close ();
            cs = null;
            drain_hw (10);
            wait_hw ("both banners show all conflicts resolved", () =>
                !log_view.banner_vm.has_conflicts && !wt_view.banner_vm.has_conflicts
                && log_view.banner_vm.show_commit && wt_view.banner_vm.show_commit);

            commit_concluding_via_dialog (log_win, session);
            wait_hw ("merge concluded cleanly in both windows", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && !log_view.banner_vm.visible && !wt_view.banner_vm.visible
                && session.head.oid.hex != pre_merge_head);
            assert (rb.git (tmp, { "rev-list", "--parents", "-n", "1", "HEAD" }).strip ().split (" ").length == 3);

            // Reset main back to pre-merge HEAD for clean remaining flows
            rb.git (tmp, { "reset", "--hard", pre_merge_head });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("reset back to pre-merge", () => session.head.oid.hex == pre_merge_head && !session.is_refreshing);

            // ---- Flow 2: Abort checks on merge, rebase, cherry-pick, and revert ----
            Confirm.set_test_handler ((t, b, pos, opt, ref opt_v) => true);
            // 2a Merge abort
            session.operations.merge.begin (new MergeRequest () { target = "topic-merge" });
            wait_hw ("merge conflict for abort", () =>
                !session.operations.busy && !session.is_refreshing && session.operation.kind == RepoState.MERGING);
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.abort_operation", null));
            wait_hw ("merge aborted", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && session.head.oid.hex == pre_merge_head);
            // 2b Rebase abort (topic-rebase onto main)
            rb.git (tmp, { "checkout", "topic-rebase" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("on topic-rebase", () => session.head.branch == "topic-rebase" && !session.is_refreshing);
            string pre_rb_head = session.head.oid.hex;
            OpOutcome? rb_ab_res = null;
            session.operations.rebase.begin (new RebaseRequest () { upstream = "main" }, (o, r) => {
                rb_ab_res = session.operations.rebase.end (r);
            });
            wait_hw ("rebase conflict op returned", () => rb_ab_res != null && !session.operations.busy && !session.is_refreshing);
            if (rb_ab_res.status != OpStatus.CONFLICTS) {
                error ("Unexpected rebase status=%s err=%s state=%s",
                    rb_ab_res.status.to_string (),
                    rb_ab_res.error != null ? rb_ab_res.error.message : "none",
                    session.operation.kind.to_string ());
            }
            assert (((Gtk.Widget) wt_win).activate_action_variant ("repo.abort_operation", null));
            wait_hw ("rebase aborted", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && session.head.oid.hex == pre_rb_head);
            // 2c Cherry-pick abort & Revert abort
            rb.git (tmp, { "checkout", "main" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("back on main", () => session.head.branch == "main" && !session.is_refreshing);
            var cp_ab = new CherryPickRequest ();
            cp_ab.commits.add (Oid (cp1));
            session.operations.cherry_pick.begin (cp_ab);
            wait_hw ("cherry-pick conflict for abort", () =>
                !session.operations.busy && !session.is_refreshing && session.operation.kind == RepoState.CHERRY_PICKING);
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.abort_operation", null));
            wait_hw ("cherry-pick aborted", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && session.head.oid.hex == pre_merge_head);
            session.operations.revert.begin (Oid (rev_target));
            wait_hw ("revert conflict for abort", () =>
                !session.operations.busy && !session.is_refreshing && session.operation.kind == RepoState.REVERTING);
            assert (((Gtk.Widget) wt_win).activate_action_variant ("repo.abort_operation", null));
            wait_hw ("revert aborted", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && session.head.oid.hex == pre_merge_head);
            Confirm.set_test_handler (null);

            // ---- Flow 3: 3-commit rebase w/ conflict on #2 -> Conflict Solver -> Continue ----
            rb.git (tmp, { "checkout", "topic-rebase" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("checked out topic-rebase", () => session.head.branch == "topic-rebase" && !session.is_refreshing);
            OpOutcome? rb3_res = null;
            session.operations.rebase.begin (new RebaseRequest () { upstream = "main" }, (o, r) => {
                rb3_res = session.operations.rebase.end (r);
            });
            wait_hw ("rebase stopped on conflict", () => rb3_res != null && !session.operations.busy && !session.is_refreshing);
            if (rb3_res.status != OpStatus.CONFLICTS) {
                error ("Flow 3 rebase status=%s err=%s state=%s step=%d total=%d",
                    rb3_res.status.to_string (),
                    rb3_res.error != null ? rb3_res.error.message : "none",
                    session.operation.kind.to_string (),
                    session.operation.step, session.operation.total);
            }
            assert (log_view.banner_vm.visible && wt_view.banner_vm.visible);
            assert (session.operation.kind == RepoState.REBASING
                    || session.operation.kind == RepoState.REBASE_INTERACTIVE);
            assert (session.operation.step == 2 && session.operation.total == 3);
            cs = open_solver_for (log_win, session, "a.txt");
            resolve_and_save_path (cs, session, "a.txt", true);
            cs.close ();
            cs = null;
            assert (((Gtk.Widget) wt_win).activate_action_variant ("repo.continue_operation", null));
            wait_hw ("rebase finished cleanly on both windows", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && !log_view.banner_vm.visible && !wt_view.banner_vm.visible
                && session.head.oid.hex != pre_rb_head);
            assert (rb.git (tmp, { "log", "--oneline", "-n", "3" }).contains ("RB 3"));

            // ---- Flow 4: 2-commit cherry-pick w/ conflict #1 -> Commit dialog offers Continue -> #2 finishes ----
            rb.git (tmp, { "checkout", "main" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("main ready for cherry-pick", () => session.head.branch == "main" && !session.is_refreshing);
            var cp_req = new CherryPickRequest ();
            cp_req.commits.add (Oid (cp1));
            cp_req.commits.add (Oid (cp2));
            session.operations.cherry_pick.begin (cp_req);
            wait_hw ("cherry-pick stopped on #1 conflict", () =>
                !session.operations.busy && !session.is_refreshing
                && session.operation.kind == RepoState.CHERRY_PICKING && session.operation.conflicted_paths.size == 1);
            cs = open_solver_for (wt_win, session, "a.txt");
            resolve_and_save_path (cs, session, "a.txt", false);
            cs.close ();
            cs = null;

            string? cp_prompt_body = null;
            Confirm.set_test_handler ((t, b, pos, opt, ref opt_v) => {
                if ("Continue Cherry-Pick" in t) {
                    cp_prompt_body = b;
                    return true;
                }
                return false;
            });
            commit_concluding_via_dialog (log_win, session, "CP 1 resolved");
            wait_hw ("cherry-pick auto-continued and finished #2", () =>
                !session.operations.busy && !session.is_refreshing
                && cp_prompt_body != null && "1 commit left" in cp_prompt_body
                && session.state == RepoState.CLEAN && !log_view.banner_vm.visible && !wt_view.banner_vm.visible);
            Confirm.set_test_handler (null);
            assert (rb.git (tmp, { "log", "--oneline", "-n", "2" }).contains ("CP 2 clean"));

            // ---- Flow 5: Conflicting revert -> Conflict Solver -> Commit dialog concludes ----
            session.operations.revert.begin (Oid (rev_target));
            wait_hw ("revert conflict on r.txt", () =>
                !session.operations.busy && !session.is_refreshing
                && session.operation.kind == RepoState.REVERTING && "r.txt" in session.operation.conflicted_paths);
            cs = open_solver_for (log_win, session, "r.txt");
            resolve_and_save_path (cs, session, "r.txt", false);
            cs.close ();
            cs = null;
            commit_concluding_via_dialog (wt_win, session);
            wait_hw ("revert concluded", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && !log_view.banner_vm.visible);
            assert ("Revert" in rb.git (tmp, { "log", "-1", "--pretty=%s" }));
            assert (rb.git (tmp, { "show", "HEAD:r.txt" }) == "r-base\n");

            // ---- Flow 6: Interactive Rebase via dialog (reorder, drop, reword, squash+msg, edit -> Continue) ----
            rb.git (tmp, { "checkout", "topic-ir" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("on topic-ir", () => session.head.branch == "topic-ir" && !session.is_refreshing);

            Gtk.Window? ir_dlg = null;
            View.set_open_window_hook (log_win, (child) => { ir_dlg = child; });
            assert (((Gtk.Widget) log_win).activate_action_variant (
                "repo.interactive_rebase_commit", new GLib.Variant.string (base_oid)
            ));
            wait_hw ("interactive rebase dialog opens", () => ir_dlg != null);
            View.set_open_window_hook (log_win, null);
            var ir_view = View.for_window (ir_dlg) as WorkflowDialogView;
            var ir_b = View.builder_of (ir_dlg);
            assert (ir_view != null && ir_view.rebase_vm != null && ir_b != null);
            wait_hw ("rebase plan rows loaded (5)", () => ir_view.rebase_vm.rows.size == 5);
            // Oldest-first: [0=One, 1=Two drop, 2=Three, 3=Four, 4=Five]
            ir_view.rebase_vm.set_action (0, RebaseAction.REWORD);
            ir_view.rebase_vm.selected_index = 0;
            ir_view.rebase_vm.update_selected_message ("IR One Reworded");
            ir_view.rebase_vm.set_action (1, RebaseAction.DROP);
            ir_view.rebase_vm.set_action (3, RebaseAction.SQUASH);
            ir_view.rebase_vm.selected_index = 3;
            ir_view.rebase_vm.update_selected_message ("IR Three+Four Squashed");
            ir_view.rebase_vm.move_row (4, 3);
            ir_view.rebase_vm.move_row (3, 4);
            ir_view.rebase_vm.set_action (4, RebaseAction.EDIT);
            var ir_start = ir_b.get_object ("rebase_start_btn") as Gtk.Button;
            assert (ir_start != null);
            ir_start.clicked ();
            wait_hw ("interactive rebase paused at EDIT on both banners", () =>
                !session.operations.busy && !session.is_refreshing
                && !ir_dlg.get_visible ()
                && session.operation.kind == RepoState.REBASE_INTERACTIVE
                && session.operation.stop_reason == OperationStopReason.EDIT
                && log_view.banner_vm.visible && wt_view.banner_vm.visible);
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.continue_operation", null));
            wait_hw ("interactive rebase finished", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN && !log_view.banner_vm.visible && !wt_view.banner_vm.visible);
            string ir_log = rb.git (tmp, { "log", "--format=%s", "-n", "4" });
            assert ("IR Five" in ir_log);
            assert ("IR Three+Four Squashed" in ir_log);
            assert ("IR One Reworded" in ir_log);
            assert (!("IR Two drop" in ir_log));

            // ---- Flow 7: Git-Flow end-to-end (init, clean feature finish, conflicting finish + banner resume) ----
            rb.git (tmp, { "checkout", "main" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("back on main for git-flow", () => session.head.branch == "main" && !session.is_refreshing);

            Gtk.Window? gf_dlg = null;
            View.set_open_window_hook (log_win, (child) => { gf_dlg = child; });
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.git_flow", null));
            wait_hw ("git-flow dialog opens", () => gf_dlg != null);
            View.set_open_window_hook (log_win, null);
            var gf_save = View.builder_of (gf_dlg).get_object ("gf_save_btn") as Gtk.Button;
            gf_save.clicked ();
            wait_hw ("git-flow initialized", () =>
                !session.operations.busy && !session.is_refreshing
                && !gf_dlg.get_visible () && GitFlowConfig.load (session).is_initialized);

            var gf_cfg = GitFlowConfig.load (session);
            GitFlowCommands.start_branch.begin (session, gf_cfg, GitFlowKind.FEATURE, "e2e-clean");
            wait_hw ("feature/e2e-clean active", () =>
                !session.operations.busy && !session.is_refreshing && session.head.branch == "feature/e2e-clean");
            rb.commit_file (tmp, "gf_clean.txt", "clean\n", "GF clean commit");
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("gf_clean committed", () => !session.is_refreshing);

            GitFlowFinishResult? gf_clean_res = null;
            GitFlowCommands.finish_branch.begin (session, GitFlowCommands.build_finish_state (
                gf_cfg, GitFlowKind.FEATURE, "feature/e2e-clean", "e2e-clean", "", false, false
            ), (o, r) => {
                gf_clean_res = GitFlowCommands.finish_branch.end (r);
            });
            wait_hw ("feature/e2e-clean finished", () =>
                !session.operations.busy && !session.is_refreshing
                && gf_clean_res != null && gf_clean_res.status == GitFlowFinishStatus.COMPLETED
                && session.head.branch == "develop");

            // Conflicting git-flow finish -> banner note -> conclude merge -> Finish Remaining Steps
            GitFlowCommands.start_branch.begin (session, gf_cfg, GitFlowKind.FEATURE, "e2e-conf");
            wait_hw ("feature/e2e-conf active", () =>
                !session.operations.busy && !session.is_refreshing && session.head.branch == "feature/e2e-conf");
            rb.commit_file (tmp, "gf_conf.txt", "feat-conf\n", "Feat conf");
            rb.git (tmp, { "checkout", "develop" });
            rb.commit_file (tmp, "gf_conf.txt", "dev-conf\n", "Dev conf");
            rb.git (tmp, { "checkout", "feature/e2e-conf" });
            session.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("ready for conflicting finish", () => session.head.branch == "feature/e2e-conf" && !session.is_refreshing);

            GitFlowFinishResult? gf_p_res = null;
            GitFlowCommands.finish_branch.begin (session, GitFlowCommands.build_finish_state (
                gf_cfg, GitFlowKind.FEATURE, "feature/e2e-conf", "e2e-conf", "", false, false
            ), (o, r) => {
                gf_p_res = GitFlowCommands.finish_branch.end (r);
            });
            wait_hw ("conflicting finish paused with banner note", () =>
                gf_p_res != null && gf_p_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS
                && log_view.banner_vm.git_flow_note != null && wt_view.banner_vm.git_flow_note != null);

            cs = open_solver_for (log_win, session, "gf_conf.txt");
            resolve_and_save_path (cs, session, "gf_conf.txt", true);
            cs.close ();
            cs = null;
            commit_concluding_via_dialog (log_win, session);
            wait_hw ("banner stays visible on CLEAN with Finish Remaining Steps", () =>
                !session.operations.busy && !session.is_refreshing
                && session.state == RepoState.CLEAN
                && log_view.banner_vm.visible && log_view.banner_vm.show_git_flow_finish
                && wt_view.banner_vm.visible && wt_view.banner_vm.show_git_flow_finish);

            Confirm.set_test_handler ((t, b, pos, opt, ref opt_v) => {
                error ("Unexpected Confirm dialog in gf_resume_finish: %s / %s", t, b);
            });
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.gf_resume_finish", null));
            wait_hw ("git-flow finish resumed & completed", () =>
                !session.operations.busy && !session.is_refreshing
                && !log_view.banner_vm.visible && !wt_view.banner_vm.visible
                && GitFlowFinishState.load (session) == null);
            Confirm.set_test_handler (null);

            // Cleanup windows & refs cleanly
            log_view = null;
            wt_view = null;
            gf_dlg = null;
            gf_save = null;
            ir_dlg = null;
            ir_view = null;
            ir_b = null;
            ir_start = null;
            log_win.close ();
            wt_win.close ();
            log_win = null;
            wt_win = null;
            services.shutdown ();
            drain_hw (25);
        } catch (GLib.Error e) {
            error ("test_history_workflow_two_windows failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            if (log_win != null) View.set_open_window_hook (log_win, null);
            if (wt_win != null) View.set_open_window_hook (wt_win, null);
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_hw (cfg_dir);
        }
    }

    /**
     * External terminal operations with RepoWatcher active:
     * rebase conflict & `--continue` executed externally auto-update both open windows.
     */
    private static void test_history_watcher_sync () {
        var rb = new RepoBuilder ();
        string cfg_dir = make_hw_tmp ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg_dir, 0, true, false);
        services.sessions.watch_debounce_ms = 60;
        services.sessions.watch_max_delay_ms = 250;
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        Gtk.Window? log_win = null;
        Gtk.Window? wt_win = null;

        try {
            string tmp = rb.build_empty ();
            rb.commit_file (tmp, "shared.txt", "base\n", "Base");
            rb.git (tmp, { "checkout", "-b", "ext-topic" });
            rb.commit_file (tmp, "shared.txt", "topic\n", "Topic Change");
            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "shared.txt", "main\n", "Main Change");
            rb.git (tmp, { "checkout", "ext-topic" });

            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_hw ("watched session ready", () => session != null && session.head != null && !session.is_refreshing);
            var ctx = new ViewContext (services, session, false);
            log_win = nav.build_window_for ("log_window", make_hw_app (), ctx);
            wt_win = nav.build_window_for ("working_tree_window", make_hw_app (), ctx);
            log_win.present ();
            wt_win.present ();
            var log_view = View.for_window (log_win) as MainWindowView;
            var wt_view = View.for_window (wt_win) as MainWindowView;
            wait_hw ("both watched windows settled", () => !session.is_refreshing && !log_view.graph_vm.loading);
            WatchHelpers.settle (200);

            // 1. External terminal starts conflicting rebase -> both banners appear automatically
            rb.git (tmp, { "rebase", "main" }, null, null, true);
            wait_hw ("watcher showed external rebase conflict on both windows", () =>
                log_view.banner_vm.visible && wt_view.banner_vm.visible
                && (session.operation.kind == RepoState.REBASING
                    || session.operation.kind == RepoState.REBASE_INTERACTIVE)
                && "shared.txt" in session.operation.conflicted_paths, 8000);

            // 2. External terminal resolves and `git rebase --continue` -> banners clear & graph updates
            rb.write_text (tmp, "shared.txt", "externally-resolved\n");
            rb.git (tmp, { "add", "shared.txt" });
            rb.git (tmp, { "commit", "--no-edit" });
            rb.git (tmp, { "rebase", "--continue" });
            wait_hw ("watcher cleared banners and updated graph after external continue", () =>
                session.state == RepoState.CLEAN
                && !log_view.banner_vm.visible && !wt_view.banner_vm.visible
                && !log_view.graph_vm.loading
                && log_view.graph_vm.commit_count == 3, 8000);

            log_view = null;
            wt_view = null;
            log_win.close ();
            wt_win.close ();
            log_win = null;
            wt_win = null;
            services.shutdown ();
            drain_hw (25);
        } catch (GLib.Error e) {
            error ("test_history_watcher_sync failed: %s", e.message);
        } finally {
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_hw (cfg_dir);
        }
    }

    /**
     * Stage 7.9 Performance & Cancellation:
     * 1. 10,000-line / 200-region Conflict Solver open <300ms + actions <50ms stall.
     * 2. 500-commit fast-import rebase emits throttled progress with 0 stalls >50ms,
     *    and mid-flight cancellation + Abort restores original HEAD cleanly.
     */
    private static void test_large_conflict_solver_and_500_rebase () {
        var rb = new RepoBuilder ();
        string cfg_dir = make_hw_tmp ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg_dir, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        Gtk.Window? wt_win = null;
        Gtk.Window? cs_win = null;
        var perf = new PerfMonitor ();
        var meter = new HwStallMeter ();

        try {
            // Part A: 10,000-line / 200-region Conflict Solver
            string large_repo = rb.build_empty ();
            var base_sb = new GLib.StringBuilder ();
            var ours_sb = new GLib.StringBuilder ();
            var theirs_sb = new GLib.StringBuilder ();
            for (int r = 0; r < 200; r++) {
                ours_sb.append_printf ("ours-region-%03d\n", r);
                theirs_sb.append_printf ("theirs-region-%03d\n", r);
                base_sb.append_printf ("base-region-%03d\n", r);
                for (int pad = 0; pad < 47; pad++) {
                    string line = "shared-line-%03d-%02d\n".printf (r, pad);
                    base_sb.append (line);
                    ours_sb.append (line);
                    theirs_sb.append (line);
                }
            }
            rb.commit_file (large_repo, "huge.txt", base_sb.str, "Base huge");
            rb.git (large_repo, { "checkout", "-b", "other" });
            rb.commit_file (large_repo, "huge.txt", theirs_sb.str, "Theirs huge");
            rb.git (large_repo, { "checkout", "main" });
            rb.commit_file (large_repo, "huge.txt", ours_sb.str, "Ours huge");
            rb.git (large_repo, { "merge", "other" }, null, null, true);

            RepositorySession? lsess = null;
            services.open_repository.begin (File.new_for_path (large_repo), null, (o, r) => {
                try { lsess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_hw ("large conflict repo opened", () => lsess != null && lsess.state == RepoState.MERGING);
            wt_win = nav.build_window_for ("working_tree_window", make_hw_app (),
                new ViewContext (services, lsess, false));
            wt_win.present ();
            var wt_view = View.for_window (wt_win) as MainWindowView;
            assert (wt_view != null && wt_view.changes_vm != null);
            wait_hw ("wt window settled before conflict solver timing",
                () => !lsess.is_refreshing && !wt_view.changes_vm.busy);
            drain_hw (10);

            int64 t0 = GLib.get_monotonic_time ();
            cs_win = Navigator.get_default ().build_window_for (
                "conflict_solver", null,
                (new ViewContext (services, lsess, false)).for_child (new FileTarget ("huge.txt"))
            );
            cs_win.present ();
            int64 open_ms = (GLib.get_monotonic_time () - t0) / 1000;
            var cs_view = View.for_window (cs_win) as ConflictSolverView;
            wait_hw ("all 200 regions loaded",
                () => !cs_view.view_model.loading && cs_view.view_model.document != null
                   && cs_view.view_model.document.region_count == 200);
            int64 doc_ms = (GLib.get_monotonic_time () - t0) / 1000;
            drain_hw (10);

            perf.start ();
            meter.start ();
            var next_btn = View.builder_of (cs_win).get_object ("conflict_next_conflict_btn") as Gtk.Button;
            for (int i = 0; i < 10; i++) {
                if (next_btn != null) {
                    next_btn.clicked ();
                }
                cs_view.view_model.take_region (
                    i, (i % 2 == 0) ? ConflictChoice.CURRENT : ConflictChoice.INCOMING
                );
                while (GLib.MainContext.default ().pending ()) {
                    GLib.MainContext.default ().iteration (false);
                }
            }
            bool saved = false;
            cs_view.view_model.save.begin (false, (o, r) => { saved = cs_view.view_model.save.end (r); });
            wait_hw ("huge.txt saved", () => saved);
            perf.stop ();
            meter.stop ();

            GLib.Test.message ("10k/200-region Conflict Solver: open=%dms, doc=%dms, action_max_stall=%dms",
                (int) open_ms, (int) doc_ms, (int) (meter.max_gap_us / 1000));
            // 10x sanity guards; tight budgets (300/800/50 ms) run in tests/test_perf_budgets.vala (/perf/conflict_solver_10k_and_rebase_500).
            assert (open_ms < 3000);
            assert (doc_ms < 8000);
            assert (meter.max_gap_us < PerfMonitor.STALL_THRESHOLD_US * 10);

            cs_view = null;
            cs_win.close ();
            wt_win.close ();
            cs_win = null;
            wt_win = null;
            drain_hw (15);

            // Part B: 500-commit fast-import rebase w/ progress & non-blocking main loop + Cancel/Abort
            string rb_repo = rb.build_empty ();
            rb.commit_file (rb_repo, "file_topic-500.txt", "seed\n", "Root");
            string root_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();
            import_rebase_commits (rb_repo, "main", 1, 5, root_oid);
            rb.git (rb_repo, { "branch", "topic-500", root_oid });
            import_rebase_commits (rb_repo, "topic-500", 1000, 500, root_oid);
            rb.git (rb_repo, { "checkout", "topic-500" });
            string orig_topic_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();

            RepositorySession? rsess = null;
            services.open_repository.begin (File.new_for_path (rb_repo), null, (o, r) => {
                try { rsess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_hw ("500-commit repo ready", () => rsess != null && rsess.head != null && !rsess.is_refreshing);

            int prog_msgs = 0;
            bool saw_rebasing = false;
            string last_msg = "";
            int jobs_seen = 0;
            ulong job_sig = services.jobs.job_started.connect ((job) => {
                jobs_seen++;
                job.progress.notify["message"].connect ((sender, _ps) => {
                    var pr = sender as JobProgress;
                    prog_msgs++;
                    if (pr != null) {
                        last_msg = pr.message;
                        if ("Rebas" in pr.message) {
                            saw_rebasing = true;
                        }
                    }
                });
            });

            perf.start ();
            meter.start ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? rb_out = null;
            rsess.operations.rebase.begin (new RebaseRequest () { upstream = "main" }, (o, r) => {
                rb_out = rsess.operations.rebase.end (r);
            });
            wait_hw ("500-commit rebase settled", () =>
                rb_out != null && !rsess.operations.busy && !rsess.is_refreshing, 30000);
            int64 rb_ms = (GLib.get_monotonic_time () - t0) / 1000;
            perf.stop ();
            meter.stop ();
            services.jobs.disconnect (job_sig);

            assert (rb_out != null && rb_out.ok);
            GLib.Test.message ("Stage 7.9 500-commit rebase: time=%dms, jobs=%d, progress_msgs=%d, last='%s', max_stall=%dms",
                (int) rb_ms, jobs_seen, prog_msgs, last_msg, (int) (meter.max_gap_us / 1000));
            assert (saw_rebasing && prog_msgs >= 1);
            // 10x sanity guard; tight 50 ms stall budget runs in tests/test_perf_budgets.vala (/perf/conflict_solver_10k_and_rebase_500).
            assert (meter.max_gap_us < PerfMonitor.STALL_THRESHOLD_US * 10);

            // Part C: Deterministic cancel mid-flight rebase -> Abort restores original tip cleanly
            rb.git (rb_repo, { "branch", "topic-cancel", orig_topic_oid });
            import_rebase_commits (rb_repo, "topic-cancel", 2000, 1200, orig_topic_oid);
            rb.git (rb_repo, { "checkout", "topic-cancel" });
            string cancel_orig_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();
            rsess.refresh_now.begin (RefreshScope.ALL);
            wait_hw ("topic-cancel ready",
                () => rsess.head != null && rsess.head.oid != null
                   && rsess.head.oid.hex == cancel_orig_oid && !rsess.is_refreshing);

            OpOutcome? cancel_out = null;
            Job? active_rb_job = null;
            bool cancel_sent = false;
            ulong js2 = services.jobs.job_started.connect ((job) => {
                if (active_rb_job == null && job.kind == JobKind.WRITE && job.write_cancel_noun == "rebase") {
                    active_rb_job = job;
                    job.progress.notify["message"].connect ((sender, _ps) => {
                        var pr = sender as JobProgress;
                        if (!cancel_sent && pr != null && "Rebas" in pr.message) {
                            cancel_sent = true;
                            active_rb_job.cancel ();
                        }
                    });
                }
            });
            rsess.operations.rebase.begin (new RebaseRequest () { upstream = "main" }, (o, r) => {
                cancel_out = rsess.operations.rebase.end (r);
            });
            wait_hw ("cancelled rebase settled", () =>
                cancel_out != null && !rsess.operations.busy && !rsess.is_refreshing, 30000);
            services.jobs.disconnect (js2);
            assert (cancel_sent && cancel_out != null && cancel_out.cancelled);
            if (rsess.state != RepoState.CLEAN) {
                OpOutcome? ab_out = null;
                rsess.operations.abort_operation.begin ((o, r) => {
                    ab_out = rsess.operations.abort_operation.end (r);
                });
                wait_hw ("abort after cancel finished", () =>
                    ab_out != null && ab_out.ok && !rsess.operations.busy && !rsess.is_refreshing);
            }
            assert (rsess.state == RepoState.CLEAN);
            assert (rb.git (rb_repo, { "rev-parse", "HEAD" }).strip () == cancel_orig_oid);

            services.shutdown ();
            drain_hw (25);
        } catch (GLib.Error e) {
            error ("test_perf_stage7_solver_and_500_rebase failed: %s", e.message);
        } finally {
            meter.stop ();
            perf.stop ();
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_hw (cfg_dir);
        }
    }

    public static int main (string[] args) {
        string layout_dir = make_hw_tmp ();
        Environment.set_variable ("NOGIT_LAYOUT_DIR", layout_dir, true);
        Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", Path.build_filename (layout_dir, "log_layout.json"), true);

        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/integration/history_workflow_two_windows", test_history_workflow_two_windows);
        Test.add_func ("/integration/history_watcher_sync", test_history_watcher_sync);
        Test.add_func ("/integration/large_conflict_solver_and_500_rebase", test_large_conflict_solver_and_500_rebase);

        int rc = Test.run ();
        remove_dir_hw (layout_dir);
        return rc;
    }
}
