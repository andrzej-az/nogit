using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static bool list_has_working_path (GLib.ListModel model, string path) {
        for (uint i = 0; i < model.get_n_items (); i++) {
            var row = model.get_item (i) as WorkingFileRow;
            if (row != null && row.path == path) {
                return true;
            }
        }
        return false;
    }

    private static BranchRow? find_local_branch_row (BranchesPanelViewModel vm, string name) {
        for (uint i = 0; i < vm.local_branches.get_n_items (); i++) {
            var br = vm.local_branches.get_item (i) as BranchRow;
            if (br != null && br.name == name) {
                return br;
            }
        }
        return null;
    }

    private static string build_notes_content (bool hunk1, bool line22, bool line23) {
        var sb = new GLib.StringBuilder ();
        for (int i = 1; i <= 25; i++) {
            if (i == 2 && hunk1) {
                sb.append ("line-02-hunk1\n");
            } else if (i == 22 && line22) {
                sb.append ("line-22-a\n");
            } else if (i == 23 && line23) {
                sb.append ("line-23-b\n");
            } else {
                sb.append_printf ("line-%02d\n", i);
            }
        }
        return sb.str;
    }

    private class LocalWorkflowFixture : GLib.Object {
        public bool healthy = false;
        public RepoBuilder rb;
        public string repo;
        public AppServices services;
        public Navigator nav;
        public AppServices? orig_services;
        public Gtk.Window? wt_win = null;
        public Gtk.Window? log_win = null;
        public Gtk.Builder wt_b;
        public MainWindowView wt_view;
        public MainWindowView log_view;
        public RepositorySession? session = null;

        public LocalWorkflowFixture () {
            rb = new RepoBuilder ();
            repo = rb.build_empty ();
            rb.commit_file (repo, "notes.txt", build_notes_content (false, false, false), "Initial notes");
            rb.commit_file (repo, "extra.txt", "extra-base\n", "Initial extra");

            string cfg_dir = rb.new_dir ("cfg");
            var settings = new SettingsService (
                GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
                GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var cli = new CliBackend ();
            // Watcher intentionally OFF: all updates flow from jobs + refreshes.
            services = new AppServices (cli, settings, cfg_dir, 0, false, false);
            nav = Navigator.get_default ();
            orig_services = nav.services;
            nav.services = services;

            try {
                services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                    try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
                });
                wait_cond_ms ("session ready",
                    () => session != null && session.head != null && session.refs != null && !session.is_refreshing,
                    8000);

                var ctx = new ViewContext (services, session, false);
                wt_win = nav.build_window_for ("working_tree_window", make_test_app (), ctx);
                log_win = nav.build_window_for ("log_window", make_test_app (), ctx);
                wt_win.present ();
                log_win.present ();

                wt_b = View.builder_of (wt_win);
                wt_view = View.for_window (wt_win) as MainWindowView;
                log_view = View.for_window (log_win) as MainWindowView;
                assert (wt_view != null && log_view != null);

                wait_cond_ms ("both windows loaded",
                    () => !session.is_refreshing
                       && !log_view.graph_vm.loading
                       && log_view.graph_vm.row_count == 2
                       && wt_view.branches_vm.has_local_branch ("main")
                       && log_view.branches_vm.has_local_branch ("main"),
                    8000);
                drain_passes ();
                healthy = true;
            } catch (GLib.Error e) {
                error ("LocalWorkflowFixture setup failed: %s", e.message);
            }
        }

        public void cleanup () {
            Confirm.set_test_handler (null);
            InputDialogView.set_test_handler (null);
            if (wt_win != null) {
                View.set_open_window_hook (wt_win, null);
                wt_win.close ();
                wt_win = null;
            }
            if (log_win != null) {
                log_win.close ();
                log_win = null;
            }
            if (services != null) {
                services.shutdown ();
            }
            drain_passes (30);
            if (nav != null) {
                nav.services = orig_services;
            }
            rb.cleanup ();
        }
    }

    private static LocalWorkflowFixture? _local_fx = null;

    /* Functional stall guard: the tight 50 ms budget lives in tests/test_perf_budgets.vala. */
    private static void assert_no_stall (string step_name, PerfStallMeter meter, PerfMonitor perf) {
        int64 guard_us = PerfMonitor.STALL_THRESHOLD_US * 10;
        if (meter.max_gap_us >= guard_us) {
            GLib.Test.message (
                "FAIL %s stall: max_gap=%lldms (10x guard=%lldms, perf_stalls=%u, longest=%lldms)",
                step_name,
                meter.max_gap_us / 1000,
                guard_us / 1000,
                perf.stall_count,
                perf.longest_stall_us / 1000
            );
        }
        assert (meter.max_gap_us < guard_us);
    }

    private static bool begin_local_step (bool create = false) {
        if (create && _local_fx == null) {
            _local_fx = new LocalWorkflowFixture ();
        }
        // Steps share one fixture and run in order. A step run on its own has no fixture to
        // use, so it is skipped with the reason. A failed step aborts the whole executable.
        if (_local_fx == null || !_local_fx.healthy) {
            Test.skip ("needs the earlier steps of this suite; run the whole executable");
            return false;
        }
        _local_fx.healthy = false;
        return true;
    }

    private static void test_local_edit_and_stage_hunk () {
        if (!begin_local_step (true)) return;
        var fx = _local_fx;

        // Edit a file creating two separate hunks -> Working Tree lists show unstaged change
        fx.rb.write_text (fx.repo, "notes.txt", build_notes_content (true, true, true));
        bool refreshed = false;
        fx.session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            fx.session.refresh_now.end (r);
            refreshed = true;
        });
        wait_cond_ms ("status refreshed after edit",
            () => refreshed && list_has_working_path (fx.wt_view.working_tree_vm.unstaged, "notes.txt"),
            8000);
        assert (fx.wt_view.working_tree_vm.staged.get_n_items () == 0);

        var unstaged_list = fx.wt_b.get_object ("wt_files_list") as Gtk.ListView;
        assert (unstaged_list != null);
        Widgets.select_listview_item (unstaged_list, 0);
        wait_cond_ms ("2 diff blocks loaded",
            () => !fx.wt_view.changes_vm.busy && fx.wt_view.changes_vm.blocks.size == 2 && fx.wt_view.changes_vm.can_stage_hunk,
            8000);
        assert (!fx.wt_view.changes_vm.unified);
        fx.wt_view.changes_vm.next_change ();
        assert (fx.wt_view.changes_vm.current_block == 0);

        // Stage hunk 0 via view.stage_hunk action
        assert (((Gtk.Widget) fx.wt_win).activate_action ("view.stage_hunk", null));
        wait_cond_ms ("hunk 0 staged",
            () => !fx.session.operations.busy
               && !fx.wt_view.changes_vm.busy
               && list_has_working_path (fx.wt_view.working_tree_vm.staged, "notes.txt")
               && list_has_working_path (fx.wt_view.working_tree_vm.unstaged, "notes.txt")
               && fx.wt_view.changes_vm.blocks.size == 1,
            8000);

        string cached_after_hunk = fx.rb.git (fx.repo, { "diff", "--cached" });
        assert ("+line-02-hunk1" in cached_after_hunk);
        assert (!("+line-22-a" in cached_after_hunk));

        fx.healthy = true;
    }

    private static void test_local_stage_single_line () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Stage one single line (line-22-a) from remaining block via selection + view.stage_hunk
        assert (fx.wt_view.changes_vm.can_stage_hunk);
        ulong ref_sig = fx.wt_view.changes_vm.refused.connect ((t, m) => {
            error ("changes_vm refused single line stage: %s — %s", t, m);
        });
        var blk = fx.wt_view.changes_vm.blocks.get (0);
        int target_row = -1;
        for (int r = blk.first_row; r <= blk.last_row; r++) {
            var row = fx.wt_view.changes_vm.rows.get (r);
            if (row.right_text == "line-22-a") {
                target_row = r;
                break;
            }
        }
        assert (target_row >= 0);

        var right_tv = fx.wt_b.get_object ("wt_diff_right") as Gtk.TextView;
        assert (right_tv != null);
        var right_buf = right_tv.get_buffer ();
        Gtk.TextIter s_iter;
        Gtk.TextIter e_iter;
        right_buf.get_iter_at_line (out s_iter, target_row);
        right_buf.get_iter_at_line (out e_iter, target_row);
        if (!e_iter.ends_line ()) {
            e_iter.forward_to_line_end ();
        }
        right_buf.select_range (s_iter, e_iter);
        assert (right_buf.get_has_selection ());

        uint ops_done = 0;
        ulong ops_sig = fx.session.operations.operation_finished.connect (() => {
            ops_done++;
        });

        uint expected_ops = ops_done + 1;
        assert (((Gtk.Widget) fx.wt_win).activate_action ("view.stage_hunk", null));
        wait_cond_ms ("single line staged",
            () => ops_done >= expected_ops
               && !fx.session.operations.busy
               && !fx.wt_view.changes_vm.busy
               && fx.wt_view.changes_vm.blocks.size == 2,
            8000);
        fx.session.operations.disconnect (ops_sig);
        fx.wt_view.changes_vm.disconnect (ref_sig);

        string cached_after_line = fx.rb.git (fx.repo, { "diff", "--cached" });
        assert ("+line-02-hunk1" in cached_after_line);
        assert ("+line-22-a" in cached_after_line);
        assert (!("+line-23-b" in cached_after_line));
        string wt_leftover = fx.rb.git (fx.repo, { "diff" });
        assert ("+line-23-b" in wt_leftover);

        fx.healthy = true;
    }

    private static void test_local_commit_from_working_tree () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Commit via Working Tree commit box -> both Working Tree & Log window update live
        var wt_tv = fx.wt_b.get_object ("wt_commit_text") as Gtk.TextView;
        var wt_btn = fx.wt_b.get_object ("wt_commit_btn") as Gtk.Button;
        assert (wt_tv != null && wt_btn != null);
        wt_tv.get_buffer ().set_text ("Workflow partial commit", -1);
        assert (wt_btn.get_sensitive ());
        wt_btn.clicked ();

        wait_cond_ms ("commit reflected in Log window",
            () => !fx.session.operations.busy
               && !fx.log_view.graph_vm.loading
               && fx.wt_view.working_tree_vm.staged.get_n_items () == 0
               && list_has_working_path (fx.wt_view.working_tree_vm.unstaged, "notes.txt")
               && fx.log_view.graph_vm.has_working_tree_row
               && fx.log_view.graph_vm.commit_count == 3
               && fx.log_view.graph_vm.row_count == 4
               && fx.log_view.graph_vm.head_row () >= 0
               && fx.log_view.graph_vm.commit_at (fx.log_view.graph_vm.head_row ()).subject == "Workflow partial commit",
            8000);

        fx.healthy = true;
    }

    private static void test_local_amend_via_commit_dialog () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Modify extra.txt, stage it, and Amend via repo.commit CommitDialog -> Log updates live
        fx.rb.write_text (fx.repo, "extra.txt", "extra-amended\n");
        bool staged_extra = false;
        var stage_list = new Gee.ArrayList<string> ();
        stage_list.add ("extra.txt");
        fx.session.operations.stage.begin (stage_list, (o, r) => {
            var res = fx.session.operations.stage.end (r);
            assert (res.ok);
            staged_extra = true;
        });
        wait_cond_ms ("extra.txt staged for amend",
            () => staged_extra && list_has_working_path (fx.wt_view.working_tree_vm.staged, "extra.txt"),
            8000);

        Gtk.Window? opened_commit_dlg = null;
        View.set_open_window_hook (fx.wt_win, (child) => { opened_commit_dlg = child; });
        assert (((Gtk.Widget) fx.wt_win).activate_action ("repo.commit", null));
        wait_cond_ms ("commit dialog opened", () => opened_commit_dlg != null, 8000);
        View.set_open_window_hook (fx.wt_win, null);

        var c_b = View.builder_of (opened_commit_dlg);
        var c_view = View.for_window (opened_commit_dlg) as CommitDialogView;
        assert (c_b != null && c_view != null && c_view.view_model != null);
        var radio_staged = c_b.get_object ("commit_radio_staged") as Gtk.CheckButton;
        var amend_chk = c_b.get_object ("commit_amend_check") as Gtk.CheckButton;
        var msg_tv = c_b.get_object ("commit_message_view") as Gtk.TextView;
        var ok_btn = c_b.get_object ("commit_ok_btn") as Gtk.Button;
        assert (radio_staged != null && amend_chk != null && msg_tv != null && ok_btn != null);
        radio_staged.set_active (true);
        amend_chk.set_active (true);
        msg_tv.get_buffer ().set_text ("Workflow amended commit", -1);
        assert (ok_btn.get_sensitive ());
        bool commit_dlg_closed = false;
        opened_commit_dlg.close_request.connect (() => { commit_dlg_closed = true; return false; });
        ok_btn.clicked ();

        wait_cond_ms ("amend reflected in Log and Working Tree",
            () => commit_dlg_closed
               && !fx.session.operations.busy
               && !fx.log_view.graph_vm.loading
               && fx.wt_view.working_tree_vm.staged.get_n_items () == 0
               && fx.log_view.graph_vm.has_working_tree_row
               && fx.log_view.graph_vm.commit_count == 3
               && fx.log_view.graph_vm.row_count == 4
               && fx.log_view.graph_vm.head_row () >= 0
               && fx.log_view.graph_vm.commit_at (fx.log_view.graph_vm.head_row ()).subject == "Workflow amended commit",
            8000);
        opened_commit_dlg = null;
        c_view = null;
        c_b = null;
        drain_passes ();

        string head_files = fx.rb.git (fx.repo, { "show", "--name-only", "--format=", "HEAD" });
        assert ("notes.txt" in head_files && "extra.txt" in head_files);

        fx.healthy = true;
    }

    private static void test_local_create_and_switch_branch () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Create branch and switch to it via repo.add_branch -> both Branches panels update live
        Gtk.Window? opened_ab_dlg = null;
        View.set_open_window_hook (fx.wt_win, (child) => { opened_ab_dlg = child; });
        assert (((Gtk.Widget) fx.wt_win).activate_action ("repo.add_branch", null));
        wait_cond_ms ("add_branch dialog opened", () => opened_ab_dlg != null, 8000);
        View.set_open_window_hook (fx.wt_win, null);

        var ab_b = View.builder_of (opened_ab_dlg);
        var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
        var ab_checkout = ab_b.get_object ("add_branch_checkout_btn") as Gtk.Button;
        assert (ab_entry != null && ab_checkout != null);
        ab_entry.set_text ("feat/workflow");
        assert (ab_checkout.get_sensitive ());
        bool ab_closed = false;
        opened_ab_dlg.close_request.connect (() => { ab_closed = true; return false; });
        ab_checkout.clicked ();

        wait_cond_ms ("created and switched to feat/workflow in both windows",
            () => ab_closed
               && !fx.session.operations.busy
               && fx.session.head != null && fx.session.head.branch == "feat/workflow"
               && fx.wt_view.branches_vm.has_local_branch ("feat/workflow")
               && fx.log_view.branches_vm.has_local_branch ("feat/workflow")
               && find_local_branch_row (fx.wt_view.branches_vm, "feat/workflow").is_head
               && find_local_branch_row (fx.log_view.branches_vm, "feat/workflow").is_head,
            8000);
        opened_ab_dlg = null;
        ab_b = null;
        drain_passes ();

        fx.healthy = true;
    }

    private static void test_local_stash_switch_and_pop () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Stash remaining unstaged line-23-b -> Working Tree becomes clean & both windows show stash
        assert (list_has_working_path (fx.wt_view.working_tree_vm.unstaged, "notes.txt"));
        InputDialogView.set_test_handler ((ivm) => {
            ivm.value = "Workflow WIP stash";
            return true;
        });
        assert (((Gtk.Widget) fx.wt_win).activate_action ("repo.save_stash", null));
        wait_cond_ms ("stash saved in both windows",
            () => !fx.session.operations.busy
               && fx.wt_view.working_tree_vm.unstaged.get_n_items () == 0
               && !fx.log_view.graph_vm.has_working_tree_row
               && fx.log_view.graph_vm.row_count == 3
               && fx.wt_view.branches_vm.has_stashes
               && fx.log_view.branches_vm.has_stashes,
            8000);
        InputDialogView.set_test_handler (null);

        // Switch back to main via repo.switch_branch (trigger from Log window to verify cross-window sync)
        assert (((Gtk.Widget) fx.log_win).activate_action_variant (
            "repo.switch_branch", new GLib.Variant.string ("main")));
        wait_cond_ms ("switched back to main in both windows",
            () => !fx.session.operations.busy
               && fx.session.head != null && fx.session.head.branch == "main"
               && find_local_branch_row (fx.wt_view.branches_vm, "main").is_head
               && find_local_branch_row (fx.log_view.branches_vm, "main").is_head,
            8000);

        // Pop the stash -> Working Tree gets notes.txt back & both windows drop stash entry
        string stash0 = "0|%s".printf (fx.wt_view.branches_vm.stash_at (0).oid.hex);
        assert (((Gtk.Widget) fx.wt_win).activate_action_variant (
            "repo.pop_stash_index", new GLib.Variant.string (stash0)));
        wait_cond_ms ("stash popped in both windows",
            () => !fx.session.operations.busy
               && !fx.wt_view.branches_vm.has_stashes
               && !fx.log_view.branches_vm.has_stashes
               && fx.log_view.graph_vm.has_working_tree_row
               && fx.log_view.graph_vm.row_count == 4
               && list_has_working_path (fx.wt_view.working_tree_vm.unstaged, "notes.txt"),
            8000);
        assert ("+line-23-b" in fx.rb.git (fx.repo, { "diff" }));

        fx.healthy = true;
    }

    private static void test_local_delete_branch () {
        if (!begin_local_step ()) return;
        var fx = _local_fx;

        // Delete feat/workflow branch -> both Branches panels drop it & git ref gone
        Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => true);
        assert (((Gtk.Widget) fx.log_win).activate_action_variant (
            "repo.delete_branch", new GLib.Variant.string ("feat/workflow")));
        wait_cond_ms ("feat/workflow deleted in both windows",
            () => !fx.session.operations.busy
               && !fx.wt_view.branches_vm.has_local_branch ("feat/workflow")
               && !fx.log_view.branches_vm.has_local_branch ("feat/workflow"),
            8000);
        Confirm.set_test_handler (null);

        string verify_out = fx.rb.git (fx.repo, { "branch", "--list", "feat/workflow" }).strip ();
        assert (verify_out == "");

        fx.healthy = true;
        fx.cleanup ();
        _local_fx = null;
    }

    /* Large-repo stage/unstage/commit/discard (6000 files) & switch (5000 files) without pathological stalls. */
    private static void test_large_repo_staged_writes_progress () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("perf-writes");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Perf Author" });
        rb.git (repo, { "config", "user.email", "perf@example.com" });

        int switch_count = 5000;
        int bulk_count = 6000;

        TestHelpers.import_branch_files (repo, "perf-b", "branch-b", switch_count, 1700001000);
        TestHelpers.import_branch_files (repo, "main", "branch-a", switch_count, 1700002000);
        rb.git (repo, { "checkout", "-f", "main" });

        // Create 6000 untracked files in bulk/
        string bulk_dir = Path.build_filename (repo, "bulk");
        DirUtils.create_with_parents (bulk_dir, 0755);
        var bulk_paths = new Gee.ArrayList<string> ();
        for (int i = 0; i < bulk_count; i++) {
            string rel = "bulk/b%04d.txt".printf (i);
            bulk_paths.add (rel);
            try {
                FileUtils.set_contents (Path.build_filename (repo, rel), "bulk-v1-%04d\n".printf (i));
            } catch (GLib.FileError e) {
                error (e.message);
            }
        }

        string cfg_dir = rb.new_dir ("cfg");
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var cli = new CliBackend ();
        var services = new AppServices (cli, settings, cfg_dir, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        Gtk.Window? wt_win = null;
        Gtk.Window? log_win = null;
        RepositorySession? session = null;
        var perf = new PerfMonitor ();
        var meter = new PerfStallMeter ();

        try {
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond_ms ("perf session ready",
                () => session != null && session.status != null && !session.is_refreshing, 15000);

            var ctx = new ViewContext (services, session, false);
            wt_win = nav.build_window_for ("working_tree_window", make_test_app (), ctx);
            log_win = nav.build_window_for ("log_window", make_test_app (), ctx);
            wt_win.present ();
            log_win.present ();

            var wt_view = View.for_window (wt_win) as MainWindowView;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (wt_view != null && log_view != null);
            wait_cond_ms ("perf windows ready",
                () => !session.is_refreshing
                   && !log_view.graph_vm.loading
                   && log_view.details_vm.has_commit
                   && log_view.files_vm.total_count == switch_count
                   && !wt_view.changes_vm.busy
                   && !log_view.changes_vm.busy
                   && wt_view.working_tree_vm.changed_count == bulk_count, 15000);
            drain_passes (200);

            perf.start ();
            meter.start ();

            // 1. Stage 6000 files
            meter.reset ();
            int64 t0 = GLib.get_monotonic_time ();
            OpOutcome? stage_out = null;
            session.operations.stage.begin (bulk_paths, (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond_ms ("stage 6000 done",
                () => stage_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
            drain_passes (40);
            int64 stage_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 stage_stall_ms = meter.max_gap_us / 1000;
            assert (stage_out.ok);
            assert_no_stall ("stage(6k)", meter, perf);

            // 2. Unstage 6000 files
            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? unstage_out = null;
            session.operations.unstage.begin (bulk_paths, (o, r) => {
                unstage_out = session.operations.unstage.end (r);
            });
            wait_cond_ms ("unstage 6000 done",
                () => unstage_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == 0, 30000);
            drain_passes (40);
            int64 unstage_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 unstage_stall_ms = meter.max_gap_us / 1000;
            assert (unstage_out.ok);
            assert_no_stall ("unstage(6k)", meter, perf);

            // Re-stage 6000 files, then measure commit 6000 files
            stage_out = null;
            session.operations.stage.begin (bulk_paths, (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond_ms ("re-stage 6000 done",
                () => stage_out != null && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
            drain_passes (40);

            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? commit_out = null;
            session.operations.commit.begin (new CommitRequest () { message = "Commit 6000 files" }, (o, r) => {
                commit_out = session.operations.commit.end (r);
            });
            wait_cond_ms ("commit 6000 done",
                () => commit_out != null && !session.operations.busy && !log_view.graph_vm.loading
                   && wt_view.working_tree_vm.staged_count == 0
                   && log_view.graph_vm.commit_at (0).subject == "Commit 6000 files", 30000);
            drain_passes (40);
            int64 commit_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 commit_stall_ms = meter.max_gap_us / 1000;
            assert (commit_out.ok);
            assert_no_stall ("commit(6k)", meter, perf);

            // 4. Modify 6000 tracked files cleanly with perf paused during test-setup disk I/O
            perf.stop ();
            meter.stop ();
            for (int i = 0; i < bulk_count; i++) {
                try {
                    FileUtils.set_contents (Path.build_filename (repo, bulk_paths.get (i)), "bulk-v2-%04d\n".printf (i));
                } catch (GLib.FileError e) {
                    error (e.message);
                }
            }
            bool disc_refreshed = false;
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                disc_refreshed = true;
            });
            wait_cond_ms ("6000 modified refreshed",
                () => disc_refreshed && wt_view.working_tree_vm.changed_count == bulk_count, 30000);
            drain_passes (40);
            perf.start ();
            meter.start ();

            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? discard_out = null;
            session.operations.discard.begin (bulk_paths, false, (o, r) => {
                discard_out = session.operations.discard.end (r);
            });
            wait_cond_ms ("discard 6000 done",
                () => discard_out != null && !session.operations.busy && wt_view.working_tree_vm.changed_count == 0, 30000);
            drain_passes (40);
            int64 discard_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 discard_stall_ms = meter.max_gap_us / 1000;
            assert (discard_out.ok);
            assert_no_stall ("discard(6k)", meter, perf);

            // 5. Switch between branches differing in 5000 files
            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? switch_out = null;
            session.operations.switch_to.begin (new SwitchTarget.local ("perf-b"), false, false, (o, r) => {
                switch_out = session.operations.switch_to.end (r);
            });
            wait_cond_ms ("switch 5000 done",
                () => switch_out != null && !session.operations.busy && !log_view.graph_vm.loading
                   && session.head != null && session.head.branch == "perf-b", 30000);
            drain_passes (40);
            int64 switch_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 switch_stall_ms = meter.max_gap_us / 1000;
            assert (switch_out.ok);
            assert_no_stall ("switch(5k)", meter, perf);

            GLib.Test.message (
                "Large repo writes: stage(6k)=%dms (stall %dms), unstage(6k)=%dms (stall %dms), commit(6k)=%dms (stall %dms), discard(6k)=%dms (stall %dms), switch(5k)=%dms (stall %dms)",
                (int) stage_ms, (int) stage_stall_ms,
                (int) unstage_ms, (int) unstage_stall_ms,
                (int) commit_ms, (int) commit_stall_ms,
                (int) discard_ms, (int) discard_stall_ms,
                (int) switch_ms, (int) switch_stall_ms
            );

            perf.stop ();
            meter.stop ();
            wt_win.close ();
            log_win.close ();
            services.shutdown ();
            drain_passes (30);
        } catch (GLib.Error e) {
            error ("test_large_repo_staged_writes_progress failed: %s", e.message);
        } finally {
            perf.stop ();
            meter.stop ();
            nav.services = orig_services;
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        var sandbox = new WindowTestSandbox ("nogit-wf-");

        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/local_workflow/edit_and_stage_hunk", test_local_edit_and_stage_hunk);
        Test.add_func ("/local_workflow/stage_single_line", test_local_stage_single_line);
        Test.add_func ("/local_workflow/commit_from_working_tree", test_local_commit_from_working_tree);
        Test.add_func ("/local_workflow/amend_via_commit_dialog", test_local_amend_via_commit_dialog);
        Test.add_func ("/local_workflow/create_and_switch_branch", test_local_create_and_switch_branch);
        Test.add_func ("/local_workflow/stash_switch_and_pop", test_local_stash_switch_and_pop);
        Test.add_func ("/local_workflow/delete_branch", test_local_delete_branch);
        Test.add_func ("/local_workflow/large_repo_staged_writes_progress", test_large_repo_staged_writes_progress);

        int rc = Test.run ();
        if (_local_fx != null) {
            _local_fx.cleanup ();
            _local_fx = null;
        }
        sandbox.cleanup ();
        return rc;
    }
}
