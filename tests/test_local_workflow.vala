using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _wf_app = null;

    private static Gtk.Application make_wf_app () {
        if (_wf_app == null) {
            _wf_app = new Gtk.Application ("dev.nogit.NoGit.WorkflowTest", ApplicationFlags.NON_UNIQUE);
            try {
                _wf_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
        }
        return _wf_app;
    }

    private static void wait_cond (string what, CondFn fn, int timeout_ms = 8000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (2000);
            }
        }
        if (!fn ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private delegate bool CondFn ();

    private static void drain_ui (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static string make_tmp_cfg () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-wf-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static void remove_dir_recursive (string path) {
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            FileUtils.chmod (path, 0755);
            try {
                var dir = Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    remove_dir_recursive (Path.build_filename (path, name));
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

    /* Stage 5.10: full local workflow driven through live Working Tree + Log windows. */
    private static void test_local_workflow () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("wf");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Workflow Author" });
        rb.git (repo, { "config", "user.email", "workflow@example.com" });
        rb.commit_file (repo, "notes.txt", build_notes_content (false, false, false), "Initial notes");
        rb.commit_file (repo, "extra.txt", "extra-base\n", "Initial extra");

        string cfg_dir = make_tmp_cfg ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var cli = new CliBackend ();
        // Watcher intentionally OFF: all updates flow from jobs + refreshes.
        var services = new AppServices (cli, settings, cfg_dir, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;

        Gtk.Window? wt_win = null;
        Gtk.Window? log_win = null;
        RepositorySession? session = null;

        try {
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond ("session ready",
                () => session != null && session.head != null && session.refs != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            wt_win = nav.build_window_for ("working_tree_window", make_wf_app (), ctx);
            log_win = nav.build_window_for ("log_window", make_wf_app (), ctx);
            wt_win.present ();
            log_win.present ();

            var wt_b = View.builder_of (wt_win);
            var wt_view = View.for_window (wt_win) as MainWindowView;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (wt_view != null && log_view != null);

            wait_cond ("both windows loaded",
                () => !session.is_refreshing
                   && !log_view.graph_vm.loading
                   && log_view.graph_vm.row_count == 2
                   && wt_view.branches_vm.has_local_branch ("main")
                   && log_view.branches_vm.has_local_branch ("main"));
            drain_ui ();

            // 1. Edit a file creating two separate hunks -> Working Tree lists show unstaged change
            rb.write_text (repo, "notes.txt", build_notes_content (true, true, true));
            bool refreshed = false;
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                refreshed = true;
            });
            wait_cond ("status refreshed after edit",
                () => refreshed && list_has_working_path (wt_view.working_tree_vm.unstaged, "notes.txt"));
            assert (wt_view.working_tree_vm.staged.get_n_items () == 0);

            var unstaged_list = wt_b.get_object ("wt_files_list") as Gtk.ListView;
            assert (unstaged_list != null);
            Widgets.select_listview_item (unstaged_list, 0);
            wait_cond ("2 diff blocks loaded",
                () => !wt_view.changes_vm.busy && wt_view.changes_vm.blocks.size == 2 && wt_view.changes_vm.can_stage_hunk);
            assert (!wt_view.changes_vm.unified);
            wt_view.changes_vm.next_change ();
            assert (wt_view.changes_vm.current_block == 0);

            // 2. Stage hunk 0 via view.stage_hunk action
            assert (((Gtk.Widget) wt_win).activate_action ("view.stage_hunk", null));
            wait_cond ("hunk 0 staged",
                () => !session.operations.busy
                   && !wt_view.changes_vm.busy
                   && list_has_working_path (wt_view.working_tree_vm.staged, "notes.txt")
                   && list_has_working_path (wt_view.working_tree_vm.unstaged, "notes.txt")
                   && wt_view.changes_vm.blocks.size == 1);

            string cached_after_hunk = rb.git (repo, { "diff", "--cached" });
            assert ("+line-02-hunk1" in cached_after_hunk);
            assert (!("+line-22-a" in cached_after_hunk));

            // 3. Stage one single line (line-22-a) from remaining block via selection + view.stage_hunk
            assert (wt_view.changes_vm.can_stage_hunk);
            ulong ref_sig = wt_view.changes_vm.refused.connect ((t, m) => {
                error ("changes_vm refused single line stage: %s — %s", t, m);
            });
            var blk = wt_view.changes_vm.blocks.get (0);
            int target_row = -1;
            for (int r = blk.first_row; r <= blk.last_row; r++) {
                var row = wt_view.changes_vm.rows.get (r);
                if (row.right_text == "line-22-a") {
                    target_row = r;
                    break;
                }
            }
            assert (target_row >= 0);

            var right_tv = wt_b.get_object ("wt_diff_right") as Gtk.TextView;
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
            ulong ops_sig = session.operations.operation_finished.connect (() => {
                ops_done++;
            });

            uint expected_ops = ops_done + 1;
            assert (((Gtk.Widget) wt_win).activate_action ("view.stage_hunk", null));
            wait_cond ("single line staged",
                () => ops_done >= expected_ops
                   && !session.operations.busy
                   && !wt_view.changes_vm.busy
                   && wt_view.changes_vm.blocks.size == 2);
            session.operations.disconnect (ops_sig);
            wt_view.changes_vm.disconnect (ref_sig);

            string cached_after_line = rb.git (repo, { "diff", "--cached" });
            assert ("+line-02-hunk1" in cached_after_line);
            assert ("+line-22-a" in cached_after_line);
            assert (!("+line-23-b" in cached_after_line));
            string wt_leftover = rb.git (repo, { "diff" });
            assert ("+line-23-b" in wt_leftover);

            // 4. Commit via Working Tree commit box -> both Working Tree & Log window update live
            var wt_tv = wt_b.get_object ("wt_commit_text") as Gtk.TextView;
            var wt_btn = wt_b.get_object ("wt_commit_btn") as Gtk.Button;
            assert (wt_tv != null && wt_btn != null);
            wt_tv.get_buffer ().set_text ("Workflow partial commit", -1);
            assert (wt_btn.get_sensitive ());
            wt_btn.clicked ();

            wait_cond ("commit reflected in Log window",
                () => !session.operations.busy
                   && !log_view.graph_vm.loading
                   && wt_view.working_tree_vm.staged.get_n_items () == 0
                   && list_has_working_path (wt_view.working_tree_vm.unstaged, "notes.txt")
                   && log_view.graph_vm.has_working_tree_row
                   && log_view.graph_vm.commit_count == 3
                   && log_view.graph_vm.row_count == 4
                   && log_view.graph_vm.head_row () >= 0
                   && log_view.graph_vm.commit_at (log_view.graph_vm.head_row ()).subject == "Workflow partial commit");

            // 5. Modify extra.txt, stage it, and Amend via repo.commit CommitDialog -> Log updates live
            rb.write_text (repo, "extra.txt", "extra-amended\n");
            bool staged_extra = false;
            var stage_list = new Gee.ArrayList<string> ();
            stage_list.add ("extra.txt");
            session.operations.stage.begin (stage_list, (o, r) => {
                var res = session.operations.stage.end (r);
                assert (res.ok);
                staged_extra = true;
            });
            wait_cond ("extra.txt staged for amend",
                () => staged_extra && list_has_working_path (wt_view.working_tree_vm.staged, "extra.txt"));

            Gtk.Window? opened_commit_dlg = null;
            View.set_open_window_hook (wt_win, (child) => { opened_commit_dlg = child; });
            assert (((Gtk.Widget) wt_win).activate_action ("repo.commit", null));
            wait_cond ("commit dialog opened", () => opened_commit_dlg != null);
            View.set_open_window_hook (wt_win, null);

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

            wait_cond ("amend reflected in Log and Working Tree",
                () => commit_dlg_closed
                   && !session.operations.busy
                   && !log_view.graph_vm.loading
                   && wt_view.working_tree_vm.staged.get_n_items () == 0
                   && log_view.graph_vm.has_working_tree_row
                   && log_view.graph_vm.commit_count == 3
                   && log_view.graph_vm.row_count == 4
                   && log_view.graph_vm.head_row () >= 0
                   && log_view.graph_vm.commit_at (log_view.graph_vm.head_row ()).subject == "Workflow amended commit");
            opened_commit_dlg = null;
            c_view = null;
            c_b = null;
            drain_ui ();

            string head_files = rb.git (repo, { "show", "--name-only", "--format=", "HEAD" });
            assert ("notes.txt" in head_files && "extra.txt" in head_files);

            // 6. Create branch and switch to it via repo.add_branch -> both Branches panels update live
            Gtk.Window? opened_ab_dlg = null;
            View.set_open_window_hook (wt_win, (child) => { opened_ab_dlg = child; });
            assert (((Gtk.Widget) wt_win).activate_action ("repo.add_branch", null));
            wait_cond ("add_branch dialog opened", () => opened_ab_dlg != null);
            View.set_open_window_hook (wt_win, null);

            var ab_b = View.builder_of (opened_ab_dlg);
            var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
            var ab_checkout = ab_b.get_object ("add_branch_checkout_btn") as Gtk.Button;
            assert (ab_entry != null && ab_checkout != null);
            ab_entry.set_text ("feat/workflow");
            assert (ab_checkout.get_sensitive ());
            bool ab_closed = false;
            opened_ab_dlg.close_request.connect (() => { ab_closed = true; return false; });
            ab_checkout.clicked ();

            wait_cond ("created and switched to feat/workflow in both windows",
                () => ab_closed
                   && !session.operations.busy
                   && session.head != null && session.head.branch == "feat/workflow"
                   && wt_view.branches_vm.has_local_branch ("feat/workflow")
                   && log_view.branches_vm.has_local_branch ("feat/workflow")
                   && find_local_branch_row (wt_view.branches_vm, "feat/workflow").is_head
                   && find_local_branch_row (log_view.branches_vm, "feat/workflow").is_head);
            opened_ab_dlg = null;
            ab_b = null;
            drain_ui ();

            // 7. Stash remaining unstaged line-23-b -> Working Tree becomes clean & both windows show stash
            assert (list_has_working_path (wt_view.working_tree_vm.unstaged, "notes.txt"));
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "Workflow WIP stash";
                return true;
            });
            assert (((Gtk.Widget) wt_win).activate_action ("repo.save_stash", null));
            wait_cond ("stash saved in both windows",
                () => !session.operations.busy
                   && wt_view.working_tree_vm.unstaged.get_n_items () == 0
                   && !log_view.graph_vm.has_working_tree_row
                   && log_view.graph_vm.row_count == 3
                   && wt_view.branches_vm.has_stashes
                   && log_view.branches_vm.has_stashes);
            InputDialogView.set_test_handler (null);

            // 8. Switch back to main via repo.switch_branch (trigger from Log window to verify cross-window sync)
            assert (((Gtk.Widget) log_win).activate_action_variant (
                "repo.switch_branch", new GLib.Variant.string ("main")));
            wait_cond ("switched back to main in both windows",
                () => !session.operations.busy
                   && session.head != null && session.head.branch == "main"
                   && find_local_branch_row (wt_view.branches_vm, "main").is_head
                   && find_local_branch_row (log_view.branches_vm, "main").is_head);

            // 9. Pop the stash -> Working Tree gets notes.txt back & both windows drop stash entry
            string stash0 = "0|%s".printf (wt_view.branches_vm.stash_at (0).oid.hex);
            assert (((Gtk.Widget) wt_win).activate_action_variant (
                "repo.pop_stash_index", new GLib.Variant.string (stash0)));
            wait_cond ("stash popped in both windows",
                () => !session.operations.busy
                   && !wt_view.branches_vm.has_stashes
                   && !log_view.branches_vm.has_stashes
                   && log_view.graph_vm.has_working_tree_row
                   && log_view.graph_vm.row_count == 4
                   && list_has_working_path (wt_view.working_tree_vm.unstaged, "notes.txt"));
            assert ("+line-23-b" in rb.git (repo, { "diff" }));

            // 10. Delete feat/workflow branch -> both Branches panels drop it & git ref gone
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => true);
            assert (((Gtk.Widget) log_win).activate_action_variant (
                "repo.delete_branch", new GLib.Variant.string ("feat/workflow")));
            wait_cond ("feat/workflow deleted in both windows",
                () => !session.operations.busy
                   && !wt_view.branches_vm.has_local_branch ("feat/workflow")
                   && !log_view.branches_vm.has_local_branch ("feat/workflow"));
            Confirm.set_test_handler (null);

            string verify_out = rb.git (repo, { "branch", "--list", "feat/workflow" }).strip ();
            assert (verify_out == "");

            wt_win.close ();
            log_win.close ();
            services.shutdown ();
            drain_ui (30);
        } catch (GLib.Error e) {
            error ("test_local_workflow failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            InputDialogView.set_test_handler (null);
            View.set_open_window_hook (wt_win, null);
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_recursive (cfg_dir);
        }
    }

    private class StallMeter : GLib.Object {
        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public void start () {
            reset ();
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

        public void reset () {
            max_gap_us = 0;
            stall_count = 0;
            last_tick = GLib.get_monotonic_time ();
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }

        public void assert_no_stall (string step_name, PerfMonitor perf) {
            int64 guard_us = PerfMonitor.STALL_THRESHOLD_US * 10;
            if (max_gap_us >= guard_us) {
                GLib.Test.message (
                    "FAIL %s stall: max_gap=%lldms (10x guard=%lldms, perf_stalls=%u, longest=%lldms)",
                    step_name,
                    max_gap_us / 1000,
                    guard_us / 1000,
                    perf.stall_count,
                    perf.longest_stall_us / 1000
                );
            }
            // 10x sanity guard; tight 50 ms stall budgets run in tests/test_perf_budgets.vala (/perf/local_6k_ops_and_5k_switch_stall).
            assert (max_gap_us < guard_us);
        }
    }

    private static void import_branch_files (string repo, string branch, string content_prefix, int count, int64 epoch) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (repo);
        launcher.setenv ("LC_ALL", "C", true);
        var stream = new GLib.StringBuilder ();
        stream.append_printf ("commit refs/heads/%s\n", branch);
        stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) epoch);
        string msg = "Import %s\n".printf (branch);
        stream.append_printf ("data %d\n%s\n", msg.length, msg);
        for (int i = 0; i < count; i++) {
            string payload = "%s-%04d\n".printf (content_prefix, i);
            stream.append_printf ("M 100644 inline switch/f%04d.txt\n", i);
            stream.append_printf ("data %d\n%s\n", payload.length, payload);
        }
        stream.append ("done\n");
        try {
            string[] cmd = { "git", "fast-import", "--quiet" };
            var proc = launcher.spawnv (cmd);
            string out_s, err_s;
            proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
            if (!proc.get_successful ()) {
                error ("fast-import failed: %s", err_s);
            }
        } catch (GLib.Error e) {
            error ("fast-import spawn failed: %s", e.message);
        }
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

        import_branch_files (repo, "perf-b", "branch-b", switch_count, 1700001000);
        import_branch_files (repo, "main", "branch-a", switch_count, 1700002000);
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

        string cfg_dir = make_tmp_cfg ();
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
        var meter = new StallMeter ();

        try {
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_cond ("perf session ready",
                () => session != null && session.status != null && !session.is_refreshing, 15000);

            var ctx = new ViewContext (services, session, false);
            wt_win = nav.build_window_for ("working_tree_window", make_wf_app (), ctx);
            log_win = nav.build_window_for ("log_window", make_wf_app (), ctx);
            wt_win.present ();
            log_win.present ();

            var wt_view = View.for_window (wt_win) as MainWindowView;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (wt_view != null && log_view != null);
            wait_cond ("perf windows ready",
                () => !session.is_refreshing
                   && !log_view.graph_vm.loading
                   && log_view.details_vm.has_commit
                   && log_view.files_vm.total_count == switch_count
                   && !wt_view.changes_vm.busy
                   && !log_view.changes_vm.busy
                   && wt_view.working_tree_vm.changed_count == bulk_count, 15000);
            drain_ui (200);

            perf.start ();
            meter.start ();

            // 1. Stage 6000 files
            meter.reset ();
            int64 t0 = GLib.get_monotonic_time ();
            OpOutcome? stage_out = null;
            session.operations.stage.begin (bulk_paths, (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond ("stage 6000 done",
                () => stage_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
            drain_ui (40);
            int64 stage_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 stage_stall_ms = meter.max_gap_us / 1000;
            assert (stage_out.ok);
            meter.assert_no_stall ("stage(6k)", perf);

            // 2. Unstage 6000 files
            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? unstage_out = null;
            session.operations.unstage.begin (bulk_paths, (o, r) => {
                unstage_out = session.operations.unstage.end (r);
            });
            wait_cond ("unstage 6000 done",
                () => unstage_out != null && !session.operations.busy && wt_view.working_tree_vm.staged_count == 0, 30000);
            drain_ui (40);
            int64 unstage_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 unstage_stall_ms = meter.max_gap_us / 1000;
            assert (unstage_out.ok);
            meter.assert_no_stall ("unstage(6k)", perf);

            // Re-stage 6000 files, then measure commit 6000 files
            stage_out = null;
            session.operations.stage.begin (bulk_paths, (o, r) => {
                stage_out = session.operations.stage.end (r);
            });
            wait_cond ("re-stage 6000 done",
                () => stage_out != null && wt_view.working_tree_vm.staged_count == bulk_count, 30000);
            drain_ui (40);

            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? commit_out = null;
            session.operations.commit.begin (new CommitRequest () { message = "Commit 6000 files" }, (o, r) => {
                commit_out = session.operations.commit.end (r);
            });
            wait_cond ("commit 6000 done",
                () => commit_out != null && !session.operations.busy && !log_view.graph_vm.loading
                   && wt_view.working_tree_vm.staged_count == 0
                   && log_view.graph_vm.commit_at (0).subject == "Commit 6000 files", 30000);
            drain_ui (40);
            int64 commit_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 commit_stall_ms = meter.max_gap_us / 1000;
            assert (commit_out.ok);
            meter.assert_no_stall ("commit(6k)", perf);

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
            wait_cond ("6000 modified refreshed",
                () => disc_refreshed && wt_view.working_tree_vm.changed_count == bulk_count, 30000);
            drain_ui (40);
            perf.start ();
            meter.start ();

            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? discard_out = null;
            session.operations.discard.begin (bulk_paths, false, (o, r) => {
                discard_out = session.operations.discard.end (r);
            });
            wait_cond ("discard 6000 done",
                () => discard_out != null && !session.operations.busy && wt_view.working_tree_vm.changed_count == 0, 30000);
            drain_ui (40);
            int64 discard_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 discard_stall_ms = meter.max_gap_us / 1000;
            assert (discard_out.ok);
            meter.assert_no_stall ("discard(6k)", perf);

            // 5. Switch between branches differing in 5000 files
            meter.reset ();
            t0 = GLib.get_monotonic_time ();
            OpOutcome? switch_out = null;
            session.operations.switch_to.begin (new SwitchTarget.local ("perf-b"), false, false, (o, r) => {
                switch_out = session.operations.switch_to.end (r);
            });
            wait_cond ("switch 5000 done",
                () => switch_out != null && !session.operations.busy && !log_view.graph_vm.loading
                   && session.head != null && session.head.branch == "perf-b", 30000);
            drain_ui (40);
            int64 switch_ms = (GLib.get_monotonic_time () - t0) / 1000;
            int64 switch_stall_ms = meter.max_gap_us / 1000;
            assert (switch_out.ok);
            meter.assert_no_stall ("switch(5k)", perf);

            GLib.Test.message (
                "Stage 5.10 perf: stage(6k)=%dms (stall %dms), unstage(6k)=%dms (stall %dms), commit(6k)=%dms (stall %dms), discard(6k)=%dms (stall %dms), switch(5k)=%dms (stall %dms)",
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
            drain_ui (30);
        } catch (GLib.Error e) {
            error ("test_perf_large_repo_writes failed: %s", e.message);
        } finally {
            perf.stop ();
            meter.stop ();
            nav.services = orig_services;
            rb.cleanup ();
            remove_dir_recursive (cfg_dir);
        }
    }

    public static int main (string[] args) {
        string layout_dir = make_tmp_cfg ();
        Environment.set_variable ("NOGIT_LAYOUT_DIR", layout_dir, true);
        Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", Path.build_filename (layout_dir, "log_layout.json"), true);

        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/integration/local_workflow", test_local_workflow);
        Test.add_func ("/integration/large_repo_staged_writes_progress", test_large_repo_staged_writes_progress);

        int rc = Test.run ();
        remove_dir_recursive (layout_dir);
        return rc;
    }
}
