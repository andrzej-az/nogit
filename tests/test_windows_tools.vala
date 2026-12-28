using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    private static string buf_text (Gtk.TextBuffer buf) {
        Gtk.TextIter s, e;
        buf.get_bounds (out s, out e);
        return buf.get_text (s, e, false);
    }

    private static bool line_has_tag (Gtk.TextBuffer buf, int line, string tag_name) {
        var tag = buf.get_tag_table ().lookup (tag_name);
        if (tag == null) {
            return false;
        }
        Gtk.TextIter it;
        buf.get_iter_at_line (out it, line);
        return it.has_tag (tag);
    }

    private static int cursor_line (Gtk.TextBuffer buf) {
        Gtk.TextIter it;
        buf.get_iter_at_mark (out it, buf.get_insert ());
        return it.get_line ();
    }

    private static int widget_drawn_color_count (Gtk.Widget w, string tmp_dir, string name) {
        string png_path = Path.build_filename (tmp_dir, name + ".png");
        try {
            Widgets.render_widget_to_png (w, png_path);
        } catch (GLib.Error e) {
            error ("render_widget_to_png failed for %s: %s", name, e.message);
        }
        var surface = new Cairo.ImageSurface.from_png (png_path);
        assert (surface.status () == Cairo.Status.SUCCESS);
        int width = surface.get_width ();
        int height = surface.get_height ();
        int stride = surface.get_stride ();
        unowned uint8[] data = surface.get_data ();
        var colors = new Gee.HashSet<uint32> ();
        for (int y = 0; y < height; y++) {
            int row_off = y * stride;
            for (int x = 0; x < width; x++) {
                int idx = row_off + x * 4;
                uint32 b = data[idx];
                uint32 g = data[idx + 1];
                uint32 r = data[idx + 2];
                colors.add ((r << 16) | (g << 8) | b);
            }
        }
        return colors.size;
    }


    private static WeakWindowTracker run_merge_rebase_cherrypick_workflows (
        RepoBuilder rb,
        string tmp,
        NoGit.Services.AppServices services
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("s7 mrc session ready",
            () => session != null && session.status != null && session.refs != null && !session.is_refreshing);

        var log_win = Navigator.get_default ().build_window_for (
            "log_window", null, new ViewContext (services, session, false)
        );
        var tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
        var log_view = View.for_window (log_win) as MainWindowView;
        assert (log_view != null && log_view.graph_vm != null);
        log_win.present ();
        drain_pending ();
        wait_window_cond ("s7 mrc graph ready", () => !log_view.graph_vm.loading && log_view.graph_vm.row_count >= 3);

        // 1. Open MRC dialog in Merge mode -> select Squash -> triggers Commit dialog with SQUASH_MSG
        Gtk.Window? opened_mrc = null;
        View.set_open_window_hook (log_win, (child) => { opened_mrc = child; });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.merge", null));
        wait_window_cond ("MRC dialog opens", () => opened_mrc != null);
        View.set_open_window_hook (log_win, null);

        var mrc_b = View.builder_of (opened_mrc);
        var mrc_view = View.for_window (opened_mrc) as WorkflowDialogView;
        assert (mrc_b != null && mrc_view != null && mrc_view.mrc_vm != null);
        var mode_rb = mrc_b.get_object ("mrc_mode_rebase") as Gtk.ToggleButton;
        var mode_cp = mrc_b.get_object ("mrc_mode_cherrypick") as Gtk.ToggleButton;
        var mode_mg = mrc_b.get_object ("mrc_mode_merge") as Gtk.ToggleButton;
        var sq_radio = mrc_b.get_object ("mrc_radio_squash") as Gtk.CheckButton;
        var mrc_btn = mrc_b.get_object ("mrc_merge_btn") as Gtk.Button;
        assert (mode_rb != null && mode_cp != null && mode_mg != null && sq_radio != null && mrc_btn != null);
        assert (mrc_btn.get_label () == "Merge");

        mode_rb.set_active (true);
        assert (mrc_btn.get_label () == "Rebase");
        mode_cp.set_active (true);
        assert (mrc_btn.get_label () == "Cherry-Pick");
        mode_mg.set_active (true);
        assert (mrc_btn.get_label () == "Merge");

        // Select "topic" branch as source and squash-merge it into main -> opens CommitDialog
        int topic_idx = -1;
        for (int i = 0; i < mrc_view.mrc_vm.sources.size; i++) {
            if (mrc_view.mrc_vm.sources.get (i) == "topic") {
                topic_idx = i;
                break;
            }
        }
        assert (topic_idx >= 0);
        var dd = mrc_b.get_object ("mrc_source_dropdown") as Gtk.DropDown;
        assert (dd != null);
        dd.set_selected ((uint) topic_idx);
        sq_radio.set_active (true);
        wait_window_cond ("mrc merge preview loaded", () => mrc_view.mrc_vm.can_execute);

        Gtk.Window? opened_commit = null;
        View.set_open_window_hook (log_win, (child) => { opened_commit = child; });
        mrc_btn.clicked ();
        wait_window_cond ("squash merge opens commit dialog with SQUASH_MSG",
            () => opened_commit != null && session.state == NoGit.Core.RepoState.SQUASH_MERGING);
        View.set_open_window_hook (log_win, null);

        var cdlg_view = View.for_window (opened_commit) as CommitDialogView;
        assert (cdlg_view != null && cdlg_view.view_model != null);
        wait_window_cond ("SQUASH_MSG loaded into commit dialog",
            () => cdlg_view.view_model.concluding_operation && cdlg_view.view_model.message != "");
        opened_commit.close ();
        opened_commit = null;
        cdlg_view = null;
        mrc_view = null;
        mrc_b = null;
        opened_mrc = null;
        drain_pending ();

        // Reset clean from squash merge
        Confirm.set_test_handler ((t, b, d, opt, ref chk) => true);
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.abort_operation", null));
        wait_window_cond ("abort squash restores clean", () => session.state == NoGit.Core.RepoState.CLEAN);

        // 2. Branch context menu direct merge ("Merge into main…"): main and clean_topic have
        // diverged, so no Fast-Forward choice; Create Merge-Commit makes a two-parent commit.
        string[]? merge_btns = null;
        string? merge_title = null;
        Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
            merge_title = t;
            merge_btns = btns;
            return 1;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant (
            "repo.merge_branch", new GLib.Variant.string ("clean_topic")));
        wait_window_cond ("branch context menu direct merge finishes",
            () => !session.operations.busy && FileUtils.test (Path.build_filename (tmp, "clean_topic.txt"), FileTest.EXISTS));
        assert (merge_title == "How to merge 'clean_topic' into 'main'?");
        assert (merge_btns != null && merge_btns.length == 3);
        assert (merge_btns[1] == "Create Merge-Commit" && merge_btns[2] == "Merge to Working Tree");
        assert (git_out (tmp, "rev-list --parents -n1 HEAD").split (" ").length == 3);

        // 2b. A branch ahead of main offers Fast-Forward first, and picking it moves main
        // without a merge commit.
        rb.git (tmp, { "checkout", "-q", "-b", "ff_topic" });
        rb.commit_file (tmp, "ff.txt", "ff\n", "FF work");
        rb.git (tmp, { "checkout", "-q", "main" });
        string ff_hex = git_out (tmp, "rev-parse ff_topic");
        bool synced_ff = false;
        session.refresh_now.begin (
            NoGit.Services.RefreshScope.ALL,
            (o, r) => { session.refresh_now.end (r); synced_ff = true; }
        );
        wait_window_cond ("refs refreshed before ff merge", () => synced_ff && !session.is_refreshing);
        merge_btns = null;
        int ff_default = -1;
        Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
            merge_btns = btns;
            ff_default = def;
            return 1;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant (
            "repo.merge_branch", new GLib.Variant.string ("ff_topic")));
        wait_window_cond ("direct fast-forward merge finishes",
            () => !session.operations.busy && session.head.oid != null && session.head.oid.hex == ff_hex);
        assert (merge_btns != null && merge_btns.length == 4);
        assert (merge_btns[1] == "Fast-Forward" && merge_btns[2] == "Create Merge-Commit");
        assert (ff_default == 1);

        // 2c. Merge to Working Tree stops with the merge staged and opens the commit dialog;
        // unchecking "Create merge commit" commits it as a normal single-parent commit.
        rb.git (tmp, { "checkout", "-q", "-b", "tree_topic" });
        rb.commit_file (tmp, "tree.txt", "tree\n", "Tree work");
        rb.git (tmp, { "checkout", "-q", "main" });
        string pre_tree_head = git_out (tmp, "rev-parse HEAD");
        bool synced_tree = false;
        session.refresh_now.begin (
            NoGit.Services.RefreshScope.ALL,
            (o, r) => { session.refresh_now.end (r); synced_tree = true; }
        );
        wait_window_cond ("refs refreshed before working-tree merge", () => synced_tree && !session.is_refreshing);
        Confirm.set_choose_test_handler ((t, body, btns, def, can) => {
            assert (btns[3] == "Merge to Working Tree");
            return 3;
        });
        Gtk.Window? tree_commit = null;
        View.set_open_window_hook (log_win, (child) => { tree_commit = child; });
        assert (((Gtk.Widget) log_win).activate_action_variant (
            "repo.merge_branch", new GLib.Variant.string ("tree_topic")));
        wait_window_cond ("working-tree merge opens commit dialog",
            () => tree_commit != null && session.state == NoGit.Core.RepoState.MERGING);
        View.set_open_window_hook (log_win, null);
        assert (git_out (tmp, "rev-parse HEAD") == pre_tree_head);
        var tree_view = View.for_window (tree_commit) as CommitDialogView;
        assert (tree_view != null && tree_view.view_model != null);
        var tree_vm = tree_view.view_model;
        var merge_chk = View.builder_of (tree_commit).get_object ("commit_merge_commit_check") as Gtk.CheckButton;
        assert (merge_chk != null);
        wait_window_cond ("merge-commit choice offered",
            () => tree_vm.can_choose_merge_commit && merge_chk.get_visible () && merge_chk.get_active ());
        merge_chk.set_active (false);
        assert (!tree_vm.merge_commit);
        assert ("normal commit" in (tree_vm.state_note ?? ""));
        tree_vm.message = "Tree work as one commit";
        bool tree_done = false;
        tree_vm.commit.begin ((o, r) => { assert (tree_vm.commit.end (r)); tree_done = true; });
        wait_window_cond ("normal commit of the merge result",
            () => tree_done && !session.operations.busy && session.state == NoGit.Core.RepoState.CLEAN);
        assert (git_out (tmp, "rev-list --parents -n1 HEAD").split (" ").length == 2);
        assert (git_out (tmp, "log -1 --format=%s") == "Tree work as one commit");
        assert (FileUtils.test (Path.build_filename (tmp, "tree.txt"), FileTest.EXISTS));
        tree_commit.close ();
        tree_commit = null;
        tree_view = null;
        tree_vm = null;
        merge_chk = null;
        drain_pending ();
        Confirm.set_choose_test_handler (null);
        Confirm.set_test_handler (null);

        // 3. Graph multi-select cherry-pick of 2 commits where one conflicts -> banner appears -> resolve -> Continue
        bool synced_cp = false;
        session.refresh_now.begin (
            NoGit.Services.RefreshScope.ALL,
            (o, r) => { session.refresh_now.end (r); synced_cp = true; }
        );
        wait_window_cond ("graph refreshed before multi cherry-pick",
            () => synced_cp && !log_view.graph_vm.loading);
        string cp1_hex = git_out (tmp, "rev-parse cp_branch~1");
        string cp2_hex = git_out (tmp, "rev-parse cp_branch");
        int row1 = log_view.graph_vm.row_of_oid (cp1_hex);
        int row2 = log_view.graph_vm.row_of_oid (cp2_hex);
        assert (row1 >= 0 && row2 >= 0);
        log_view.graph_vm.select_single (row2);
        log_view.graph_vm.toggle_select (row1);
        assert (log_view.graph_vm.selected_oids.size == 2);

        var cp_menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, cp_menu, row1));
        assert (menu_contains_label (cp_menu, "Cherry-Pick 2 Commits…"));
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.cherry_pick_selection", null));
        var log_banner = log_win.get_data<OperationBanner> ("nogit-op-banner");
        wait_window_cond ("multi cherry-pick conflicts and shows banner",
            () => session.state == NoGit.Core.RepoState.CHERRY_PICKING
               && session.operation.conflict_count == 1
               && log_banner != null && log_banner.revealer.get_reveal_child ());

        Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
            return true;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
            new GLib.Variant ("(ss)", "shared.txt", "use_incoming")));
        wait_window_cond ("conflict resolved allows Continue",
            () => session.operation.conflict_count == 0 && session.operation.can_continue);
        Confirm.set_test_handler (null);
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.continue_operation", null));
        wait_window_cond ("cherry-pick finishes cleanly",
            () => session.state == NoGit.Core.RepoState.CLEAN && !session.operations.busy);

        // 4. Revert of 2 commits via multi-select repo.revert
        bool synced_rev = false;
        session.refresh_now.begin (
            NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
            (o, r) => { session.refresh_now.end (r); synced_rev = true; }
        );
        wait_window_cond ("graph refreshed before multi revert", () => synced_rev && !log_view.graph_vm.loading);
        string r1_hex = git_out (tmp, "rev-parse rev_a");
        string r2_hex = git_out (tmp, "rev-parse rev_b");
        // Put two clean commits onto main first, or select two existing commits on main
        int rr1 = log_view.graph_vm.row_of_oid (r1_hex);
        int rr2 = log_view.graph_vm.row_of_oid (r2_hex);
        assert (rr1 >= 0 && rr2 >= 0);
        log_view.graph_vm.select_single (rr2);
        log_view.graph_vm.toggle_select (rr1);
        assert (log_view.graph_vm.can_revert_selection);
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.revert", null));
        wait_window_cond ("multi-revert restores CLEAN and removes rev files",
            () => !session.operations.busy
               && session.state == NoGit.Core.RepoState.CLEAN
               && !FileUtils.test (Path.build_filename (tmp, "rev_a.txt"), FileTest.EXISTS)
               && !FileUtils.test (Path.build_filename (tmp, "rev_b.txt"), FileTest.EXISTS));

        log_win.close ();
        drain_pending ();
        return tracker;
    }


    private static void run_conflict_solver_workflow_and_perf (
        RepoBuilder rb,
        string tmp,
        NoGit.Services.AppServices services,
        string large_repo,
        out WeakWindowTracker wt_tracker,
        out WeakWindowTracker cs_tracker,
        out WeakWindowTracker large_tracker
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("merge conflict detected",
            () => session != null && session.state == NoGit.Core.RepoState.MERGING && session.status != null);

        var wt_win = Navigator.get_default ().build_window_for (
            "working_tree_window", null, new ViewContext (services, session, false)
        );
        wt_tracker = new WeakWindowTracker (wt_win, View.builder_of (wt_win));
        wt_win.present ();
        drain_pending ();

        var wt_banner = wt_win.get_data<OperationBanner> ("nogit-op-banner");
        assert (wt_banner != null);
        wait_window_cond ("operation banner visible with solver button",
            () => wt_banner.revealer.get_reveal_child () && wt_banner.solver_button.get_visible ());

        // Open Conflict Solver via OperationBanner "Conflict Solver" button -> wait for load
        Gtk.Window? cs_win = null;
        View.set_open_window_hook (wt_win, (child) => { cs_win = child; });
        wt_banner.solver_button.clicked ();
        wt_banner = null;
        wait_window_cond ("conflict solver window opened", () => cs_win != null);
        View.set_open_window_hook (wt_win, null);
        cs_tracker = new WeakWindowTracker (cs_win, View.builder_of (cs_win));

        var cs_view = View.for_window (cs_win) as ConflictSolverView;
        var cs_b = View.builder_of (cs_win);
        assert (cs_view != null && cs_view.view_model != null && cs_b != null);
        wait_window_cond ("conflict solver loaded a.txt",
            () => !cs_view.view_model.loading && cs_view.view_model.document != null && cs_view.view_model.current_path == "a.txt");
        assert (cs_view.view_model.document.region_count == 2);

        // Single-window reuse: requesting same file returns the exact same Gtk.Window
        var reused = ToolActions.open (wt_win, "conflict_solver", new NoGit.ViewModels.FileTarget ("a.txt"));
        assert (reused == cs_win);

        // Resolve region 0 (Take Left) and region 1 (Take Right) using toolbar buttons
        var next_btn = cs_b.get_object ("conflict_next_conflict_btn") as Gtk.Button;
        var take_left = cs_b.get_object ("conflict_take_left_btn") as Gtk.Button;
        var take_right = cs_b.get_object ("conflict_take_right_btn") as Gtk.Button;
        var save_btn = cs_b.get_object ("conflict_save_btn") as Gtk.Button;
        assert (next_btn != null && take_left != null && take_right != null && save_btn != null);

        next_btn.clicked ();
        take_left.clicked ();
        assert (cs_view.view_model.document.unresolved_count == 1);

        next_btn.clicked ();
        take_right.clicked ();
        assert (cs_view.view_model.document.unresolved_count == 0);

        save_btn.clicked ();
        wait_window_cond ("all conflicts resolved after save & auto-stage",
            () => cs_view.view_model.all_conflicts_resolved && session.operation.conflicted_paths.size == 0);
        assert (cs_view.all_resolved_bar != null && cs_view.all_resolved_bar.get_visible ());

        string resolved_content;
        GLib.FileUtils.get_contents (GLib.Path.build_filename (tmp, "a.txt"), out resolved_content);
        assert ("line-cur-1" in resolved_content && "line-inc-2" in resolved_content && !("<<<<<<<" in resolved_content));

        cs_win.close ();
        wt_win.close ();
        cs_view = null;
        cs_b = null;
        cs_win = null;
        reused = null;
        wt_win = null;
        drain_pending ();

        // 2. Perf test: 10,000-line / 200-region conflicted file opens well within 300ms
        NoGit.Services.RepositorySession? large_session = null;
        services.open_repository.begin (File.new_for_path (large_repo), null, (o, r) => {
            try { large_session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("large merge conflict detected",
            () => large_session != null && large_session.state == NoGit.Core.RepoState.MERGING);

        int64 t0 = GLib.get_monotonic_time ();
        var large_cs = Navigator.get_default ().build_window_for (
            "conflict_solver", null,
            (new ViewContext (services, large_session, false)).for_child (
                new NoGit.ViewModels.FileTarget ("big.txt")
            )
        );
        large_tracker = new WeakWindowTracker (large_cs, View.builder_of (large_cs));
        large_cs.present ();
        int64 open_us = GLib.get_monotonic_time () - t0;
        // 10x sanity guard; tight 300 ms budget runs in tests/test_perf_budgets.vala (/perf/conflict_solver_10k_and_rebase_500).
        assert (open_us < 3000000);

        var large_view = View.for_window (large_cs) as ConflictSolverView;
        assert (large_view != null && large_view.view_model != null);
        wait_window_cond ("large conflict solver parsed 200 regions",
            () => !large_view.view_model.loading && large_view.view_model.document != null &&
                  large_view.view_model.document.region_count == 200);
        drain_pending ();
        assert (!large_view.view_model.is_dirty ());

        large_cs.close ();
        drain_pending ();
        assert (!large_cs.get_visible ());
        large_view = null;
        large_cs = null;
        drain_pending ();
    }


    private static WeakWindowTracker run_interactive_rebase_window_workflow (
        RepoBuilder rb,
        string tmp,
        string base_oid,
        NoGit.Services.AppServices services
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("s7 irebase session ready", () => session != null && session.refs != null);

        var ctx = (new ViewContext (services, session, false)).for_interactive_rebase (base_oid);
        var dlg = Navigator.get_default ().build_window_for ("interactive_rebase", null, ctx);
        var tracker = new WeakWindowTracker (dlg, View.builder_of (dlg));
        var wf_view = View.for_window (dlg) as WorkflowDialogView;
        var b = View.builder_of (dlg);
        assert (wf_view != null && wf_view.rebase_vm != null && b != null);
        dlg.present ();
        drain_pending ();

        wait_window_cond ("interactive rebase rows loaded",
            () => !wf_view.rebase_vm.loading && wf_view.rebase_vm.rows.size == 3);

        // Reorder row 2 ("Third") up to row 1, then squash it into row 0 ("First"), edit message, Start
        wf_view.rebase_vm.move_row (2, 1);
        wf_view.rebase_vm.selected_index = 1;
        var sq_btn = b.get_object ("rebase_squash_btn") as Gtk.Button;
        var start_btn = b.get_object ("rebase_start_btn") as Gtk.Button;
        var msg_tv = b.get_object ("rebase_message_view") as Gtk.TextView;
        assert (sq_btn != null && start_btn != null && msg_tv != null);

        sq_btn.clicked ();
        wait_window_cond ("squash consolidated message editable",
            () => msg_tv.get_editable () && wf_view.rebase_vm.rows.get (1).action == NoGit.ViewModels.RebaseAction.SQUASH);
        msg_tv.get_buffer ().set_text ("UI Squashed First+Third\n", -1);
        assert (wf_view.rebase_vm.can_start);

        start_btn.clicked ();
        wait_window_cond ("interactive rebase completed & dialog closed",
            () => !dlg.get_visible () && session.operation.kind == NoGit.Core.RepoState.CLEAN);

        string log_out = rb.git (tmp, { "log", "--format=%s", base_oid + "..HEAD" }).strip ();
        string count_out = rb.git (tmp, { "rev-list", "--count", base_oid + "..HEAD" }).strip ();
        assert (count_out == "2" && "UI Squashed First+Third" in log_out && "Second" in log_out);

        wf_view = null;
        b = null;
        sq_btn = null;
        start_btn = null;
        msg_tv = null;
        dlg = null;
        drain_pending ();
        return tracker;
    }


    private static Gtk.Widget? find_widget_by_name (Gtk.Widget root, string name) {
        if (root.get_name () == name) {
            return root;
        }
        for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
            var found = find_widget_by_name (c, name);
            if (found != null) {
                return found;
            }
        }
        return null;
    }


    private static void import_test_commits (string repo, string branch, int start_idx, int count, string base_oid) {
        var sb = new GLib.StringBuilder ();
        string ref_name = "refs/heads/" + branch;
        sb.append_printf ("commit %s\n", ref_name);
        sb.append_printf ("mark :1\nauthor Test <t@t> %d +0000\ncommitter Test <t@t> %d +0000\ndata %d\n%s\nfrom %s\nM 100644 inline file_%s_%d.txt\ndata %d\n%s\n",
            1700000000 + start_idx, 1700000000 + start_idx, 7, "Msg 001", base_oid,
            branch, start_idx, 5, "val0\n");
        for (int i = 1; i < count; i++) {
            string msg = "Msg %04d".printf (start_idx + i);
            string body = "val %d\n".printf (i);
            sb.append_printf ("commit %s\nmark :%d\nauthor Test <t@t> %d +0000\ncommitter Test <t@t> %d +0000\ndata %d\n%s\nM 100644 inline file_%s_%d.txt\ndata %d\n%s\n",
                ref_name, i + 1, 1700000000 + start_idx + i, 1700000000 + start_idx + i,
                msg.length, msg, branch, start_idx + i, body.length, body);
        }
        try {
            var launcher = new GLib.SubprocessLauncher (GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_SILENCE);
            launcher.set_cwd (repo);
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            proc.communicate_utf8 (sb.str, null, null, null);
            assert (proc.get_successful ());
        } catch (GLib.Error e) {
            error ("fast-import failed: %s", e.message);
        }
    }


    private static WeakWindowTracker run_reflog_scoped_step (
        NoGit.Services.AppServices services,
        NoGit.Services.RepositorySession sess,
        RepoBuilder rb,
        string dir,
        string keep_oid,
        string dropped_oid
    ) throws GLib.Error {
        var std_win = Navigator.get_default ().build_window_for (
            "standard_history", null, new ViewContext (services, sess, false)
        );
        std_win.present ();
        drain_pending ();
        var std_view = View.for_window (std_win) as MainWindowView;
        var std_b = View.builder_of (std_win);
        assert (std_view != null && std_view.reflog_vm != null && std_b != null);
        wait_window_cond ("reflog and recyclable loaded",
            () => !std_view.reflog_vm.loading && std_view.reflog_vm.rows.get_n_items () > 0);

        Gtk.Window? reflog_win = null;
        View.set_open_window_hook (std_win, (child) => { reflog_win = child; });
        var exp = std_b.get_object ("std_history_expander_reflog") as Gtk.Expander;
        assert (exp != null);
        exp.set_expanded (true);
        drain_pending ();
        var show_all_btn = std_b.get_object ("std_history_reflog_show_all_btn") as Gtk.Button;
        assert (show_all_btn != null);
        show_all_btn.clicked ();
        drain_pending ();
        View.set_open_window_hook (std_win, null);

        assert (reflog_win != null && View.for_window (reflog_win) is ScopedLogView);
        var tracker = new WeakWindowTracker (reflog_win, View.builder_of (reflog_win));
        reflog_win.present ();
        drain_pending ();
        var s_view = View.for_window (reflog_win) as ScopedLogView;
        assert (s_view != null && s_view.graph_vm != null);
        assert (reflog_win.get_title () == "Reflog — HEAD");
        wait_window_cond ("scoped reflog loaded rows", () => !s_view.graph_vm.loading && s_view.graph_vm.row_count >= 3);

        // Restore orphaned commit as a new branch via AddBranchViewModel (never resets existing 'main').
        var ab_vm = new NoGit.ViewModels.AddBranchViewModel (sess, NoGit.Core.Oid (dropped_oid), "Reflog restore");
        ab_vm.branch_name = "restored/from-reflog";
        bool res = false;
        ab_vm.create.begin (false, false, (o, r) => {
            var outc = ab_vm.create.end (r);
            res = (outc != null && outc.ok);
        });
        wait_window_cond ("restore branch finished", () => res);
        ab_vm.dispose_vm ();
        assert (rb.git (dir, { "rev-parse", "main" }).strip () == keep_oid);
        assert (rb.git (dir, { "rev-parse", "restored/from-reflog" }).strip () == dropped_oid);

        reflog_win.close ();
        std_win.close ();
        drain_pending ();
        return tracker;
    }


    private static void run_agent_and_commit_generate_step (
        NoGit.Services.AppServices services,
        NoGit.Services.RepositorySession sess,
        NoGit.Services.SettingsService settings,
        out WeakWindowTracker agent_tracker,
        out WeakWindowTracker std_tracker,
        out WeakWindowTracker commit_tracker
    ) throws GLib.Error {
        // 1. Agents off by default -> New Claude/Codex buttons disabled and Mic hidden
        var agent_win = Navigator.get_default ().build_window_for (
            "agent_window", null, new ViewContext (services, sess, false)
        );
        agent_tracker = new WeakWindowTracker (agent_win, View.builder_of (agent_win));
        agent_win.present ();
        drain_pending ();
        var ab = View.builder_of (agent_win);
        var claude_btn = ab.get_object ("agent_new_claude_btn") as Gtk.Button;
        var codex_btn = ab.get_object ("agent_new_codex_btn") as Gtk.Button;
        var mic_btn = ab.get_object ("agent_mic_btn") as Gtk.Button;
        assert (claude_btn != null && codex_btn != null && mic_btn != null);
        assert (!claude_btn.get_sensitive () && !codex_btn.get_sensitive ());
        assert (!mic_btn.get_visible ());

        // Enable Claude -> button becomes sensitive; create draft & start with first-session consent
        settings.set_provider_enabled ("claude", true);
        drain_pending ();
        assert (claude_btn.get_sensitive ());
        claude_btn.clicked ();
        drain_pending ();

        var av = View.for_window (agent_win) as AgentWindowView;
        assert (av != null && av.active_tab_vm != null && av.active_tab_vm.selected_session != null);
        string? consent_body = null;
        Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
            consent_body = b;
            opt_chk = true;
            return true;
        });
        var prompt_tv = ab.get_object ("agent_prompt_view") as Gtk.TextView;
        var steer_btn = ab.get_object ("agent_steer_btn") as Gtk.Button;
        assert (prompt_tv != null && steer_btn != null);
        prompt_tv.get_buffer ().set_text ("Run repository check", -1);
        steer_btn.clicked ();
        drain_pending ();
        Confirm.set_test_handler (null);
        assert (consent_body != null && consent_body.contains ("Command:") && consent_body.contains ("Working directory:"));

        var svm = av.active_tab_vm.selected_session;
        wait_window_cond ("fake agent session finished turn",
            () => svm.session.worktree_path != null && !svm.is_running && svm.rows.get_n_items () >= 4);

        // 2. Standard window Agents mode binds live sessions and hides Mic
        var std_win = Navigator.get_default ().build_window_for (
            "standard_agents", null, new ViewContext (services, sess, false)
        );
        std_tracker = new WeakWindowTracker (std_win, View.builder_of (std_win));
        std_win.present ();
        drain_pending ();
        var sb = View.builder_of (std_win);
        var std_mic = sb.get_object ("std_agents_mic_btn") as Gtk.Button;
        assert (std_mic != null && !std_mic.get_visible ());
        var std_agents = sb.get_object ("std_agents_sessions_list") as Gtk.ListBox;
        assert (std_agents != null && count_listbox_rows (std_agents) >= 1);

        // 3. Commit Dialog Generate Message one-time consent + fills commit message
        var commit_win = Navigator.get_default ().build_window_for (
            "commit_dialog", null, new ViewContext (services, sess, false)
        );
        commit_tracker = new WeakWindowTracker (commit_win, View.builder_of (commit_win));
        commit_win.present ();
        drain_pending ();
        var cb = View.builder_of (commit_win);
        var gen_btn = cb.get_object ("commit_generate_btn") as Gtk.Button;
        var cmsg = cb.get_object ("commit_message_view") as Gtk.TextView;
        assert (gen_btn != null && cmsg != null && gen_btn.get_visible ());
        string? gen_consent = null;
        Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
            gen_consent = b;
            opt_chk = true;
            return true;
        });
        gen_btn.clicked ();
        wait_window_cond ("commit message generated", () => {
            Gtk.TextIter s_it;
            Gtk.TextIter e_it;
            cmsg.get_buffer ().get_bounds (out s_it, out e_it);
            return cmsg.get_buffer ().get_text (s_it, e_it, false).contains ("feat:");
        });
        Confirm.set_test_handler (null);
        assert (gen_consent != null && gen_consent.contains ("file"));

        commit_win.close ();
        std_win.close ();
        agent_win.close ();
        drain_pending ();
    }


    /*
     * Fails when a shortcut controller registered with `win`'s shortcut manager is not attached
     * to any widget. GTK 4.24 crashes on such a controller at the next key press (Ctrl+S in the
     * Compare editor did).
     */
    private static void assert_shortcut_controllers_attached (Gtk.Window win, string where) {
        foreach (unowned string key in new string[] { "gtk-shortcut-manager-bubble", "gtk-shortcut-manager-capture" }) {
            var model = win.get_data<Gtk.FlattenListModel> (key);
            if (model == null) {
                continue;
            }
            var store = model.get_model ();
            for (uint i = 0; i < store.get_n_items (); i++) {
                var c = store.get_item (i) as Gtk.EventController;
                if (c == null || c.get_widget () == null) {
                    error ("%s: shortcut controller %u of %s has no widget", where, i, key);
                }
            }
        }
    }

    private static void test_index_and_compare_editor_round_trip () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-edit-XXXXXX");
            int st;
            string out_s, err_s;
            Process.spawn_command_line_sync ("git -C %s init -q -b main".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.name 'Win Test'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.email 'win@example.com'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            string fpath = Path.build_filename (tmp, "note.txt");
            FileUtils.set_contents (fpath, "line1\nline2\n");
            FileUtils.set_contents (Path.build_filename (tmp, "old_r.txt"), "rename content\n");
            Process.spawn_command_line_sync ("git -C %s add note.txt old_r.txt".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s commit -q -m 'base'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            FileUtils.set_contents (fpath, "line1\nline2-wt\n");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);

            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("cli session ready", () => session != null && session.status != null && !session.is_refreshing);

            // 1. Index Editor edit + cancel close prompt + Save confirmation + realign + hunk stage
            var ie_ctx = new ViewContext (services, session, false);
            ie_ctx.target = new NoGit.ViewModels.FileTarget ("note.txt");
            var ie_win = Navigator.get_default ().build_window_for ("index_editor", null, ie_ctx);
            var ie_b = View.builder_of (ie_win);
            var ie_view = View.for_window (ie_win) as IndexEditorView;
            assert (ie_view != null);
            wait_window_cond ("index editor loaded", () => !ie_view.view_model.busy && ie_view.view_model.rows.size > 0);
            drain_window (ie_win);

            var ie_staged = ie_b.get_object ("index_staged_view") as Gtk.TextView;
            var ie_edit = ie_b.get_object ("index_edit_toggle") as Gtk.ToggleButton;
            var ie_save = ie_b.get_object ("index_save_btn") as Gtk.Button;
            assert (!ie_staged.get_editable ());
            assert (ie_edit.get_sensitive () && !ie_save.get_sensitive ());

            ie_edit.set_active (true);
            wait_window_cond ("index edit active", () => ie_view.view_model.editing && ie_staged.get_editable ());

            ie_staged.get_buffer ().set_text ("line1\nline2-staged-edit\n", -1);
            assert (ie_view.view_model.dirty);
            assert (ie_save.get_sensitive ());
            assert (ie_win.get_title ().has_prefix ("• "));

            // Closing while dirty asks before closing; Cancel keeps window open
            int close_asks = 0;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                close_asks++;
                assert ("Unsaved" in title);
                return false;
            });
            ie_win.close ();
            drain_pending ();
            assert (close_asks == 1 && ie_view.view_model != null && ie_view.view_model.dirty);

            // Save asks confirmation ("Replace the staged content of note.txt?"), then writes index
            int save_asks = 0;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                save_asks++;
                assert ("Replace the staged content of note.txt?" in body);
                return true;
            });
            ie_save.clicked ();
            wait_window_cond ("index save finishes", () => !session.operations.busy && !ie_view.view_model.dirty);
            Confirm.set_test_handler (null);
            assert (save_asks == 1);
            assert (!ie_win.get_title ().has_prefix ("• "));
            assert (!ie_staged.get_buffer ().get_can_undo ());

            string idx_show = "";
            Process.spawn_command_line_sync ("git -C %s show :note.txt".printf (Shell.quote (tmp)), out idx_show, out err_s, out st);
            assert (idx_show == "line1\nline2-staged-edit\n");

            ie_edit.set_active (false);
            wait_window_cond ("index edit off & realigned", () => !ie_view.view_model.editing && !ie_view.view_model.busy);
            assert (!ie_staged.get_editable ());
            assert (ie_view.view_model.can_unstage_hunk);

            // Finding 9: repo.unstage_all in Index Editor unstages both paths of a staged rename
            Process.spawn_command_line_sync ("git -C %s mv old_r.txt new_r.txt".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            bool ren_refreshed = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                ren_refreshed = true;
            });
            wait_window_cond ("rename status refreshed", () => ren_refreshed);
            ((Gtk.Widget) ie_win).activate_action ("repo.unstage_all", null);
            wait_window_cond ("unstage_all finishes", () => !session.operations.busy && !session.is_refreshing);
            string cached_names = "";
            Process.spawn_command_line_sync ("git -C %s diff --cached --name-only".printf (Shell.quote (tmp)), out cached_names, out err_s, out st);
            assert (cached_names.strip () == "");

            // 2. Compare Editor working-tree edit, Save round trip, Findings 7 & 8, and dirty close
            var cmp_ctx = new ViewContext (services, session, false);
            cmp_ctx.target = new NoGit.ViewModels.FileTarget ("note.txt");
            var cmp_win = Navigator.get_default ().build_window_for ("compare_editor", null, cmp_ctx);
            var cmp_b = View.builder_of (cmp_win);
            var cmp_view = View.for_window (cmp_win) as CompareEditorView;
            assert (cmp_view != null);
            wait_window_cond ("compare loaded", () => !cmp_view.view_model.changes.busy && cmp_view.view_model.can_edit);
            drain_window (cmp_win);
            assert_shortcut_controllers_attached (cmp_win, "compare editor loaded");

            var cmp_right = cmp_b.get_object ("compare_right_view") as Gtk.TextView;
            assert (cmp_b.get_object ("compare_edit_toggle") == null);   // no Edit switch any more
            var cmp_compact = cmp_b.get_object ("compare_compact_btn") as Gtk.ToggleButton;
            var cmp_save = cmp_b.get_object ("compare_save_btn") as Gtk.Button;
            var cmp_unified = cmp_b.get_object ("compare_mode_unified") as Gtk.ToggleButton;
            var cmp_side = cmp_b.get_object ("compare_mode_side") as Gtk.ToggleButton;
            var cmp_ribbon = cmp_b.get_object ("compare_ribbon_center") as Gtk.DrawingArea;
            var cmp_stripe_l = cmp_b.get_object ("compare_stripe_left") as Gtk.DrawingArea;
            var cmp_stripe_r = cmp_b.get_object ("compare_stripe_right") as Gtk.DrawingArea;
            var act_view_unified = cmp_view.view_actions.lookup_action ("view_unified") as GLib.SimpleAction;
            var act_next_change = cmp_view.view_actions.lookup_action ("next_change") as GLib.SimpleAction;

            // The result pane opens editable: editing starts by itself for a working-tree file.
            wait_window_cond ("compare edits by default",
                () => cmp_view.view_model.editing && cmp_right.get_editable ());
            assert (!cmp_view.view_model.dirty && !cmp_save.get_sensitive ());
            assert (!cmp_win.get_title ().has_prefix ("• "));
            assert (buf_text (cmp_right.get_buffer ()) == "line1\nline2-wt\n");

            // The view buttons stay usable while editing (they choose read-only or editable);
            // stripes are blank and the ribbon links each change to the editor, with a
            // take-left marker.
            assert (cmp_unified.get_sensitive () && cmp_side.get_sensitive () && cmp_compact.get_sensitive ());
            assert (cmp_side.get_active () && act_view_unified.get_enabled ());
            assert (act_next_change.get_enabled ());
            drain_pending ();
            var cmp_dp = DiffPanes.of (cmp_b.get_object ("compare_left_view") as Gtk.TextView);
            wait_window_cond ("compare change anchored in editor", () => cmp_dp.pending_take_count () >= 1);
            drain_pending ();
            assert (widget_drawn_color_count (cmp_ribbon, tmp, "ribbon_editing") >= 2);
            assert (widget_drawn_color_count (cmp_stripe_l, tmp, "stripe_l_editing") == 1);
            assert (widget_drawn_color_count (cmp_stripe_r, tmp, "stripe_r_editing") == 1);

            // The diff highlight stays on the editable text and follows the edits.
            var ebuf = cmp_right.get_buffer ();
            assert (line_has_tag (ebuf, 1, "diff-modified") && !line_has_tag (ebuf, 0, "diff-modified"));
            assert (!cmp_view.view_model.dirty && !ebuf.get_modified ());   // highlighting is no edit
            Gtk.TextIter ins_it;
            ebuf.get_end_iter (out ins_it);
            ebuf.insert (ref ins_it, "typed\n", -1);
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 1);
            assert (line_has_tag (ebuf, 1, "diff-modified") && line_has_tag (ebuf, 2, "diff-modified"));
            ebuf.set_text ("line1\nline2\n", -1);   // back to the left side: nothing to highlight
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 0);
            assert (!line_has_tag (ebuf, 1, "diff-modified"));
            ebuf.set_text ("added-top\nline1\nline2\n", -1);
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 1 && cmp_dp.pending_take_count () == 1);
            assert (line_has_tag (ebuf, 0, "diff-added"));
            Gtk.TextIter end_it;
            ebuf.get_end_iter (out end_it);
            ebuf.place_cursor (end_it);
            act_next_change.activate (null);
            assert (cursor_line (ebuf) == 3);   // no change after the cursor: it stays
            cmp_view.view_actions.lookup_action ("prev_change").activate (null);
            assert (cursor_line (ebuf) == 0);
            assert (cmp_dp.take_left (cmp_dp.first_pending_take ()));
            assert (buf_text (ebuf) == "line1\nline2\n");
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 0);

            // Ignore Whitespace applies to the live diff too.
            ebuf.set_text ("line1\n  line2 \n", -1);
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 1);
            cmp_view.view_model.changes.ignore_whitespace = true;
            wait_window_cond ("ignore-ws diff loaded", () => !cmp_view.view_model.changes.busy);
            cmp_dp.flush_live_diff ();
            assert (cmp_view.view_model.editing && buf_text (ebuf) == "line1\n  line2 \n");
            assert (cmp_dp.edit_change_count () == 0 && !line_has_tag (ebuf, 1, "diff-modified"));
            cmp_view.view_model.changes.ignore_whitespace = false;
            wait_window_cond ("exact diff loaded", () => !cmp_view.view_model.changes.busy);
            cmp_dp.flush_live_diff ();
            assert (cmp_dp.edit_change_count () == 1);

            // Unsaved edits, then Unified: asked first; Cancel stays in Side by Side, editing.
            int leave_asks = 0;
            Confirm.set_choose_test_handler ((t, b, btns, def, can) => {
                leave_asks++;
                assert (btns.length == 3);
                return 0;
            });
            act_view_unified.activate (null);
            wait_window_cond ("leave-edit prompt answered", () => leave_asks == 1 && !cmp_view.view_model.changes.unified);
            Confirm.set_choose_test_handler (null);
            assert (cmp_view.view_model.editing && cmp_view.view_model.dirty && cmp_side.get_active ());

            cmp_right.get_buffer ().set_text ("line1\nline2-compare-saved\n", -1);
            assert (cmp_view.view_model.dirty && cmp_save.get_sensitive ());
            assert (cmp_win.get_title ().has_prefix ("• "));

            cmp_save.clicked ();
            wait_window_cond ("compare save finishes", () => !cmp_view.view_model.dirty && !cmp_view.view_model.saving);
            // Ctrl+S runs view.save through the window's shortcut controller: it must stay
            // attached across a save (the crash was in GTK's lookup of that controller's widget).
            cmp_right.get_buffer ().set_text ("line1\nline2-compare-saved2\n", -1);
            ((Gtk.Widget) cmp_win).activate_action ("view.save", null);
            wait_window_cond ("view.save finishes", () => !cmp_view.view_model.dirty && !cmp_view.view_model.saving);
            assert_shortcut_controllers_attached (cmp_win, "compare editor after view.save");
            cmp_right.get_buffer ().set_text ("line1\nline2-compare-saved\n", -1);
            ((Gtk.Widget) cmp_win).activate_action ("view.save", null);
            wait_window_cond ("second view.save finishes", () => !cmp_view.view_model.dirty && !cmp_view.view_model.saving);
            assert (!cmp_win.get_title ().has_prefix ("• "));
            assert (!cmp_right.get_buffer ().get_can_undo ());
            string disk_txt;
            FileUtils.get_contents (fpath, out disk_txt);
            assert (disk_txt == "line1\nline2-compare-saved\n");

            // Compact (like Unified) shows the read-only diff; without unsaved edits, no prompt.
            cmp_compact.set_active (true);
            wait_window_cond ("compact is read-only",
                () => !cmp_view.view_model.editing && !cmp_view.view_model.changes.busy);
            drain_pending ();
            assert (!cmp_right.get_editable ());
            assert ("Compact" in cmp_view.view_model.right_note);
            assert (widget_drawn_color_count (cmp_ribbon, tmp, "ribbon_read_only") >= 2);
            assert (widget_drawn_color_count (cmp_stripe_l, tmp, "stripe_l_read_only") >= 2);

            // Finding 7: a binary file is never edited, and no error prompt comes up.
            uint8[] bin_data = { 'b', 'i', 'n', 0, '!' };
            FileUtils.set_data (fpath, bin_data);
            int bin_prompts = 0;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                bin_prompts++;
                return true;
            });
            cmp_compact.set_active (false);
            drain_pending ();
            wait_window_cond ("binary stays read-only", () => !cmp_view.view_model.changes.busy);
            drain_pending ();
            assert (bin_prompts == 0 && !cmp_view.view_model.editing && !cmp_right.get_editable ());
            Confirm.set_test_handler (null);

            // Text again: editing resumes; make it dirty and confirm Discard closes the window
            FileUtils.set_contents (fpath, "line1\nline2-compare-saved\n");
            cmp_view.view_model.changes.show_target (cmp_view.view_model.target);
            wait_window_cond ("compare re-enter edit", () => cmp_view.view_model.editing && cmp_right.get_editable ());
            cmp_right.get_buffer ().set_text ("line1\nunsaved-change\n", -1);
            assert (cmp_view.view_model.dirty);
            bool cmp_closed = false;
            cmp_win.close_request.connect (() => {
                cmp_closed = (cmp_view.view_model == null || !cmp_view.view_model.dirty);
                return false;
            });
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                assert ("Unsaved" in title);
                return true;
            });
            cmp_win.close ();
            wait_window_cond ("dirty compare closed after discard confirm", () => cmp_closed);
            Confirm.set_test_handler (null);

            ie_win.close ();
            services.shutdown ();
            ie_win = null;
            cmp_win = null;
            ie_view = null;
            cmp_view = null;
            ie_staged = null;
            ie_edit = null;
            ie_save = null;
            cmp_right = null;
            cmp_compact = null;
            cmp_save = null;
            cmp_unified = null;
            cmp_side = null;
            cmp_ribbon = null;
            cmp_stripe_l = null;
            cmp_stripe_r = null;
            act_view_unified = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.5 window test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }


    private static void test_conflict_solver_merge_below () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("conflict_solver", make_test_app ());
            var builder = View.builder_of (win);
            assert (builder != null);

            var ours_col = builder.get_object ("conflict_ours_col") as Gtk.Widget;
            var working_col = builder.get_object ("conflict_working_col") as Gtk.Widget;
            var theirs_col = builder.get_object ("conflict_theirs_col") as Gtk.Widget;
            var btn_all = builder.get_object ("conflict_view_all") as Gtk.ToggleButton;
            var btn_mb = builder.get_object ("conflict_view_merge_below") as Gtk.ToggleButton;
            assert (ours_col != null && working_col != null && theirs_col != null);
            assert (btn_all != null && btn_mb != null);

            drain_window (win);

            assert (ours_col.get_visible ());
            assert (working_col.get_visible ());
            assert (theirs_col.get_visible ());
            assert ((ours_col.get_width () - working_col.get_width ()).abs () <= 2);

            btn_mb.set_active (true);
            Graphene.Rect ours_bounds = Graphene.Rect.zero ();
            Graphene.Rect theirs_bounds = Graphene.Rect.zero ();
            Graphene.Rect working_bounds = Graphene.Rect.zero ();
            int64 mb_deadline = GLib.get_monotonic_time () + 1500000;
            while (GLib.get_monotonic_time () < mb_deadline) {
                drain_pending ();
                if (ours_col.compute_bounds (win, out ours_bounds) &&
                    theirs_col.compute_bounds (win, out theirs_bounds) &&
                    working_col.compute_bounds (win, out working_bounds) &&
                    working_bounds.get_y () >= ours_bounds.get_y () + ours_bounds.get_height () &&
                    working_bounds.get_y () >= theirs_bounds.get_y () + theirs_bounds.get_height () &&
                    working_bounds.get_width () > ours_bounds.get_width ()) {
                    break;
                }
                Thread.usleep (10000);
            }

            assert (ours_col.get_visible ());
            assert (theirs_col.get_visible ());
            assert (working_col.get_visible ());
            assert (ours_col.compute_bounds (win, out ours_bounds));
            assert (theirs_col.compute_bounds (win, out theirs_bounds));
            assert (working_col.compute_bounds (win, out working_bounds));
            assert (working_bounds.get_y () >= ours_bounds.get_y () + ours_bounds.get_height ());
            assert (working_bounds.get_y () >= theirs_bounds.get_y () + theirs_bounds.get_height ());
            assert (working_bounds.get_width () > ours_bounds.get_width ());

            btn_all.set_active (true);
            int64 all_deadline = GLib.get_monotonic_time () + 1500000;
            while (GLib.get_monotonic_time () < all_deadline) {
                drain_pending ();
                if ((ours_col.get_width () - working_col.get_width ()).abs () <= 2 &&
                    (working_col.get_width () - theirs_col.get_width ()).abs () <= 2) {
                    break;
                }
                Thread.usleep (10000);
            }

            assert (ours_col.get_visible ());
            assert (working_col.get_visible ());
            assert (theirs_col.get_visible ());
            assert ((ours_col.get_width () - working_col.get_width ()).abs () <= 2);
            assert ((working_col.get_width () - theirs_col.get_width ()).abs () <= 2);

            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict_solver Merge Below test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_conflict_solver_workflow_and_perf () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            // Repo 1: 2-region conflict
            string tmp = rb.build_empty ();
            rb.write_text (tmp, "a.txt", "header\nline-base-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-base-2\nfooter\n");
            rb.git (tmp, { "add", "a.txt" });
            rb.git (tmp, { "commit", "-m", "base" });
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.git (tmp, { "checkout", "-b", "inc", base_oid });
            rb.write_text (tmp, "a.txt", "header\nline-inc-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-inc-2\nfooter\n");
            rb.git (tmp, { "add", "a.txt" });
            rb.git (tmp, { "commit", "-m", "inc" });
            rb.git (tmp, { "checkout", "main" });
            rb.write_text (tmp, "a.txt", "header\nline-cur-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-cur-2\nfooter\n");
            rb.git (tmp, { "add", "a.txt" });
            rb.git (tmp, { "commit", "-m", "cur" });
            rb.git (tmp, { "merge", "inc" }, null, null, true);

            // Repo 2: 10,000-line / 200-region file (50 lines per block)
            string large_repo = rb.build_empty ();
            var sb_base = new GLib.StringBuilder ();
            var sb_inc = new GLib.StringBuilder ();
            var sb_cur = new GLib.StringBuilder ();
            for (int r = 0; r < 200; r++) {
                sb_base.append_printf ("block_%d_base\n", r);
                sb_inc.append_printf ("block_%d_incoming\n", r);
                sb_cur.append_printf ("block_%d_current\n", r);
                for (int k = 0; k < 49; k++) {
                    string line = "ctx_%d_%d\n".printf (r, k);
                    sb_base.append (line);
                    sb_inc.append (line);
                    sb_cur.append (line);
                }
            }
            rb.write_text (large_repo, "big.txt", sb_base.str);
            rb.git (large_repo, { "add", "big.txt" });
            rb.git (large_repo, { "commit", "-m", "large base" });
            string l_base = rb.git (large_repo, { "rev-parse", "HEAD" }).strip ();
            rb.git (large_repo, { "checkout", "-b", "inc", l_base });
            rb.write_text (large_repo, "big.txt", sb_inc.str);
            rb.git (large_repo, { "add", "big.txt" });
            rb.git (large_repo, { "commit", "-m", "large inc" });
            rb.git (large_repo, { "checkout", "main" });
            rb.write_text (large_repo, "big.txt", sb_cur.str);
            rb.git (large_repo, { "add", "big.txt" });
            rb.git (large_repo, { "commit", "-m", "large cur" });
            rb.git (large_repo, { "merge", "inc" }, null, null, true);

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            WeakWindowTracker wt_tracker;
            WeakWindowTracker cs_tracker;
            WeakWindowTracker large_tracker;
            run_conflict_solver_workflow_and_perf (
                rb, tmp, services, large_repo, out wt_tracker, out cs_tracker, out large_tracker
            );
            services.shutdown ();
            drain_pending ();
            wt_tracker.assert_all_finalized ();
            cs_tracker.assert_all_finalized ();
            large_tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in Conflict Solver workflow/perf test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_conflict_solver_base_changes_typing_and_undo () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            // CRLF + Base Changes ON + typing inside region & common line + undo/redo + Save
            string dir = rb.build_empty ();
            rb.commit_file (dir, "lf.txt", "common1\norig-r0\nm1\nm2\nm3\nm4\nm5\nm6\norig-r1\ncommon2\n", "Base");
            rb.write_text (dir, "crlf.txt", "top\r\norig-c\r\nend\r\n");
            rb.git (dir, { "add", "crlf.txt" });
            rb.git (dir, { "commit", "-m", "Base CRLF" });

            rb.git (dir, { "checkout", "-b", "topic" });
            rb.write_text (dir, "lf.txt", "common1\ninc-r0\nm1\nm2\nm3\nm4\nm5\nm6\ninc-r1\ncommon2\n");
            rb.write_text (dir, "crlf.txt", "top\r\ninc-c\r\nend\r\n");
            rb.git (dir, { "add", "lf.txt", "crlf.txt" });
            rb.git (dir, { "commit", "-m", "Topic" });

            rb.git (dir, { "checkout", "main" });
            rb.write_text (dir, "lf.txt", "common1\ncur-r0\nm1\nm2\nm3\nm4\nm5\nm6\ncur-r1\ncommon2\n");
            rb.write_text (dir, "crlf.txt", "top\r\ncur-c\r\nend\r\n");
            rb.git (dir, { "add", "lf.txt", "crlf.txt" });
            rb.git (dir, { "commit", "-m", "Main" });
            rb.git (dir, { "merge", "topic" }, null, null, true);

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );

            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("conflict solver typing session ready",
                () => session != null && session.state == NoGit.Core.RepoState.MERGING);

            var cs_win = Navigator.get_default ().build_window_for (
                "conflict_solver", null,
                (new ViewContext (services, session, false)).for_child (
                    new NoGit.ViewModels.FileTarget ("crlf.txt")
                )
            );
            var cs_tracker = new WeakWindowTracker (cs_win, View.builder_of (cs_win));
            cs_win.present ();
            drain_pending ();

            var cs_view = View.for_window (cs_win) as ConflictSolverView;
            var cs_b = View.builder_of (cs_win);
            assert (cs_view != null && cs_view.view_model != null && cs_b != null);
            wait_window_cond ("crlf loaded",
                () => !cs_view.view_model.loading && cs_view.view_model.current_path == "crlf.txt");

            // Enable Base Changes ON -> take left -> save -> CRLF exact, no base lines leaked!
            var base_btn = cs_b.get_object ("conflict_base_changes_btn") as Gtk.ToggleButton;
            var tl_btn = cs_b.get_object ("conflict_take_left_btn") as Gtk.Button;
            var save_btn = cs_b.get_object ("conflict_save_btn") as Gtk.Button;
            var work_tv = cs_b.get_object ("conflict_working_view") as Gtk.TextView;
            assert (base_btn != null && tl_btn != null && save_btn != null && work_tv != null);

            base_btn.set_active (true);
            drain_pending ();
            assert (cs_view.view_model.show_base_changes);
            tl_btn.clicked ();
            drain_pending ();
            save_btn.clicked ();
            wait_window_cond ("crlf saved and auto-advanced to lf.txt",
                () => !session.operations.busy && !session.is_refreshing
                   && session.operation.conflicted_paths.size == 1
                   && !cs_view.view_model.loading && cs_view.view_model.current_path == "lf.txt");

            string crlf_raw;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (dir, "crlf.txt"), out crlf_raw);
            assert (crlf_raw == "top\r\ncur-c\r\nend\r\n");

            // lf.txt is already loaded: take region 0, edit common line + type twice into region 0, take region 1, save
            cs_view.view_model.take_region (0, NoGit.ViewModels.ConflictChoice.CURRENT);
            drain_pending ();
            var wbuf = work_tv.get_buffer ();
            // Edit line 0 common text ("common1" -> "EDITED-common1") and type double chars into region 0
            Gtk.TextIter l0_start;
            wbuf.get_iter_at_line (out l0_start, 0);
            wbuf.insert (ref l0_start, "EDITED-", -1);
            Gtk.TextIter r0_iter;
            wbuf.get_iter_at_line (out r0_iter, 1);
            wbuf.insert (ref r0_iter, "X", -1);
            wbuf.insert (ref r0_iter, "Y", -1);
            drain_pending ();
            // Now type inside unresolved region 1 while markers remain -> badge stays "1 Conflict"
            int r1_line = cs_view.view_model.document.get_working_spans ().get (1).start_line + 1;
            Gtk.TextIter r1_ins;
            wbuf.get_iter_at_line (out r1_ins, r1_line);
            wbuf.insert (ref r1_ins, "U", -1);
            drain_pending ();
            assert (cs_view.view_model.document.unresolved_count == 1);
            assert ("1 Conflict" in cs_view.view_model.conflict_badge_text);
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.undo", null));
            drain_pending ();

            // Now take Incoming on region 1, type in common line 0 -> Undo undoes typing FIRST, then region 1
            cs_view.view_model.take_region (1, NoGit.ViewModels.ConflictChoice.INCOMING);
            drain_pending ();
            Gtk.TextIter z_it;
            wbuf.get_iter_at_line (out z_it, 0);
            wbuf.insert (ref z_it, "Z", -1);
            drain_pending ();
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.undo", null));
            drain_pending ();
            Gtk.TextIter l0s, l0e;
            wbuf.get_iter_at_line (out l0s, 0);
            l0e = l0s;
            l0e.forward_to_line_end ();
            string l0_txt = wbuf.get_text (l0s, l0e, false);
            assert (!("Z" in l0_txt) && "EDITED-common1" in l0_txt);
            assert (cs_view.view_model.document.unresolved_count == 0);
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.undo", null));
            drain_pending ();
            assert (cs_view.view_model.document.unresolved_count == 1);
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.redo", null));
            drain_pending ();
            assert (cs_view.view_model.document.unresolved_count == 0);
            save_btn.clicked ();
            wait_window_cond ("lf saved",
                () => !session.operations.busy && !session.is_refreshing
                   && session.operation.conflicted_paths.size == 0);
            string lf_disk;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (dir, "lf.txt"), out lf_disk);
            assert ("EDITED-common1\n" in lf_disk);
            assert ("XY" in lf_disk);
            assert ("inc-r1\n" in lf_disk);
            assert (!("\r" in lf_disk));

            cs_view = null;
            cs_b = null;
            base_btn = null;
            tl_btn = null;
            save_btn = null;
            work_tv = null;
            wbuf = null;
            cs_win.close ();
            cs_win = null;
            drain_pending ();
            cs_tracker.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict solver typing window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    /* Presses the primary-button GestureClick of `w` at (x, y). */
    private static void press_primary (Gtk.Widget w, double x, double y) {
        var ctrls = w.observe_controllers ();
        for (uint i = 0; i < ctrls.get_n_items (); i++) {
            var gc = ctrls.get_item (i) as Gtk.GestureClick;
            if (gc != null && gc.get_button () == Gdk.BUTTON_PRIMARY) {
                gc.pressed (1, x, y);
                return;
            }
        }
        assert_not_reached ();
    }

    /* Clicks down both edges of a ribbon (where markers sit) until `done` holds. */
    private static bool click_ribbon_marker (Gtk.DrawingArea da, WindowCond done) {
        foreach (double x in new double[] { 7.0, da.get_width () - 7.0 }) {
            for (int y = 1; y < da.get_height (); y += 2) {
                press_primary (da, x, (double) y);
                if (done ()) {
                    return true;
                }
            }
        }
        return false;
    }

    /*
     * Double-click on a conflicted file opens the Conflict Solver; the ribbon markers apply
     * Current / Incoming to the merged result and then append the other side ("both"); a press
     * in a side pane makes that region the target of the Take actions.
     */
    private static void test_conflict_solver_ribbon_markers_and_double_click () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            string dir = rb.build_empty ();
            string body = "c1\nc2\nc3\nc4\nc5\nc6\nc7\nc8\n";
            rb.commit_file (dir, "f.txt", "orig-r0\n" + body + "orig-r1\nend\n", "Base");
            rb.git (dir, { "checkout", "-b", "topic" });
            rb.write_text (dir, "f.txt", "inc-r0\n" + body + "inc-r1\nend\n");
            rb.git (dir, { "commit", "-am", "Topic" });
            rb.git (dir, { "checkout", "main" });
            rb.write_text (dir, "f.txt", "cur-r0\n" + body + "cur-r1\nend\n");
            rb.git (dir, { "commit", "-am", "Main" });
            rb.git (dir, { "merge", "topic" }, null, null, true);

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("ribbon markers session ready",
                () => session != null && session.state == NoGit.Core.RepoState.MERGING);

            // Double-click on the conflicted row opens the Conflict Solver, not Compare.
            var wt_win = Navigator.get_default ().build_window_for (
                "working_tree_window", null, new ViewContext (services, session, false)
            );
            wt_win.present ();
            var files_list = View.builder_of (wt_win).get_object ("wt_files_list") as Gtk.ListView;
            assert (files_list != null);
            wait_window_cond ("conflicted row listed", () => {
                var m = files_list.get_model ();
                return m != null && m.get_n_items () > 0;
            });
            drain_window (wt_win);
            Gtk.GestureClick? dbl = null;
            var ctrls = files_list.observe_controllers ();
            for (uint i = 0; i < ctrls.get_n_items (); i++) {
                var gc = ctrls.get_item (i) as Gtk.GestureClick;
                if (gc != null && gc.get_propagation_phase () == Gtk.PropagationPhase.CAPTURE) {
                    dbl = gc;
                    break;
                }
            }
            assert (dbl != null);
            dbl.pressed (2, 20.0, 12.0);
            Gtk.Window? cs_win = null;
            ConflictSolverView? cs_view = null;
            wait_window_cond ("conflict solver opened by double-click", () => {
                var tops = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < tops.get_n_items (); i++) {
                    var w = tops.get_item (i) as Gtk.Window;
                    assert (w == null || !(View.for_window (w) is CompareEditorView));
                    var v = (w != null && w != wt_win) ? View.for_window (w) as ConflictSolverView : null;
                    if (v != null) {
                        cs_win = w;
                        cs_view = v;
                        return true;
                    }
                }
                return false;
            });
            var vm = cs_view.view_model;
            wait_window_cond ("f.txt loaded", () => !vm.loading && vm.current_path == "f.txt" && vm.document != null);
            assert (vm.document.region_count == 2);
            drain_window (cs_win);

            var cs_b = View.builder_of (cs_win);
            var rib_l = cs_b.get_object ("conflict_ribbon_left") as Gtk.DrawingArea;
            var rib_r = cs_b.get_object ("conflict_ribbon_right") as Gtk.DrawingArea;
            var theirs_tv = cs_b.get_object ("conflict_theirs_view") as Gtk.TextView;
            var work_tv = cs_b.get_object ("conflict_working_view") as Gtk.TextView;
            assert (rib_l != null && rib_r != null && theirs_tv != null && work_tv != null);

            // Left marker of region 0: take Current.
            wait_window_cond ("left marker takes Current", () => click_ribbon_marker (rib_l,
                () => vm.document.regions.get (0).choice == NoGit.ViewModels.ConflictChoice.CURRENT));
            // Right marker of region 0 now appends Incoming after it: both.
            wait_window_cond ("right marker appends Incoming", () => click_ribbon_marker (rib_r,
                () => vm.document.regions.get (0).choice == NoGit.ViewModels.ConflictChoice.CURRENT_THEN_INCOMING));
            Gtk.TextIter ws, we;
            work_tv.get_buffer ().get_bounds (out ws, out we);
            assert (work_tv.get_buffer ().get_text (ws, we, false).has_prefix ("cur-r0\ninc-r0\nc1\n"));
            assert (vm.document.unresolved_count == 1);

            // A press on region 1 in the Incoming pane makes it the target of Take Right, even
            // though the merged pane's cursor is elsewhere.
            Gtk.TextIter top;
            work_tv.get_buffer ().get_start_iter (out top);
            work_tv.get_buffer ().place_cursor (top);
            int r1_line = vm.theirs_spans.get (1).start_line;
            Gtk.TextIter r1_it;
            theirs_tv.get_buffer ().get_iter_at_line (out r1_it, r1_line);
            int ly, lh;
            theirs_tv.get_line_yrange (r1_it, out ly, out lh);
            int wx, wy;
            theirs_tv.buffer_to_window_coords (Gtk.TextWindowType.WIDGET, 0, ly + lh / 2, out wx, out wy);
            var t_ctrls = theirs_tv.observe_controllers ();
            bool pressed = false;
            for (uint i = 0; i < t_ctrls.get_n_items (); i++) {
                var gc = t_ctrls.get_item (i) as Gtk.GestureClick;
                if (gc != null && gc.get_propagation_phase () == Gtk.PropagationPhase.CAPTURE && gc.get_button () == 0) {
                    gc.pressed (1, 10.0, (double) wy);
                    pressed = true;
                }
            }
            assert (pressed);
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.take_right", null));
            drain_pending ();
            assert (vm.document.regions.get (1).choice == NoGit.ViewModels.ConflictChoice.INCOMING);
            assert (vm.document.regions.get (0).choice == NoGit.ViewModels.ConflictChoice.CURRENT_THEN_INCOMING);
            assert (vm.document.unresolved_count == 0);

            // Ctrl+Z takes the last marker back.
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.undo", null));
            drain_pending ();
            assert (vm.document.regions.get (1).choice == NoGit.ViewModels.ConflictChoice.UNRESOLVED);
            // Region 0 is re-read unchanged: still both sides, not "edited".
            assert (vm.document.regions.get (0).choice == NoGit.ViewModels.ConflictChoice.CURRENT_THEN_INCOMING);

            vm = null;
            cs_view = null;
            cs_b = null;
            rib_l = null;
            rib_r = null;
            theirs_tv = null;
            work_tv = null;
            cs_win.destroy ();
            cs_win = null;
            wt_win.close ();
            drain_pending ();
            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict solver ribbon markers test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static string tv_text (Gtk.TextView tv) {
        Gtk.TextIter s, e;
        tv.get_buffer ().get_bounds (out s, out e);
        return tv.get_buffer ().get_text (s, e, false);
    }

    /*
     * The side panes show the real Current / Incoming files (index stages 2 and 3): changes
     * git merged on its own are regions too, with markers that apply either side, and saving
     * keeps them as chosen.
     */
    private static void test_conflict_solver_auto_merged_blocks () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            string dir = rb.build_empty ();
            rb.commit_file (dir, "f.txt", "head\norig\nm1\nm2\nlog\nm3\nm4\nspawn\nm5\nm6\nflush\nend\n", "Base");
            rb.git (dir, { "checkout", "-b", "topic" });
            rb.write_text (dir, "f.txt", "head\ninc\nm1\nm2\nlog\nm3\nm4\nspawn_pool\nm5\nm6\nend\n");
            rb.git (dir, { "commit", "-am", "Topic" });
            rb.git (dir, { "checkout", "main" });
            rb.write_text (dir, "f.txt", "head\ncur\nm1\nm2\nlog\nadded\nm3\nm4\nspawn\nm5\nm6\nflush\nend\n");
            rb.git (dir, { "commit", "-am", "Main" });
            rb.git (dir, { "merge", "topic" }, null, null, true);

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("auto-merged session ready",
                () => session != null && session.state == NoGit.Core.RepoState.MERGING);

            var cs_win = Navigator.get_default ().build_window_for (
                "conflict_solver", null,
                (new ViewContext (services, session, false)).for_child (new NoGit.ViewModels.FileTarget ("f.txt"))
            );
            cs_win.present ();
            var cs_view = View.for_window (cs_win) as ConflictSolverView;
            assert (cs_view != null);
            var vm = cs_view.view_model;
            wait_window_cond ("auto-merged file loaded", () => !vm.loading && vm.document != null);
            drain_window (cs_win);

            // One conflict plus three auto-merged blocks: Current's added line, Incoming's
            // changed line and Incoming's deleted line.
            assert (vm.document.conflict_region_count == 1 && vm.document.region_count == 4);
            assert (vm.document.unresolved_count == 1);
            assert ("1 conflict · 4 changes" in vm.summary_text);
            var cs_b = View.builder_of (cs_win);
            var ours_tv = cs_b.get_object ("conflict_ours_view") as Gtk.TextView;
            var theirs_tv = cs_b.get_object ("conflict_theirs_view") as Gtk.TextView;
            var work_tv = cs_b.get_object ("conflict_working_view") as Gtk.TextView;
            assert (tv_text (ours_tv) == "head\ncur\nm1\nm2\nlog\nadded\nm3\nm4\nspawn\nm5\nm6\nflush\nend");
            assert (tv_text (theirs_tv) == "head\ninc\nm1\nm2\nlog\nm3\nm4\nspawn_pool\nm5\nm6\nend");

            // Markers: drop Current's added line (take the empty Incoming side), bring back
            // Current's spawn, keep Incoming's deletion; then take Current on the conflict.
            assert (vm.side_take_choice (1, true) == NoGit.ViewModels.ConflictChoice.UNRESOLVED);
            assert (vm.take_side (1, false));
            assert (vm.take_side (2, true));
            assert (vm.side_take_choice (3, false) == NoGit.ViewModels.ConflictChoice.UNRESOLVED);
            assert (vm.take_side (0, true));
            drain_pending ();
            assert (tv_text (work_tv) == "head\ncur\nm1\nm2\nlog\nm3\nm4\nspawn\nm5\nm6\nend");

            var save_btn = cs_b.get_object ("conflict_save_btn") as Gtk.Button;
            save_btn.clicked ();
            wait_window_cond ("auto-merged saved and staged",
                () => !session.operations.busy && !session.is_refreshing
                   && session.operation.conflicted_paths.size == 0);
            string disk;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (dir, "f.txt"), out disk);
            assert (disk == "head\ncur\nm1\nm2\nlog\nm3\nm4\nspawn\nm5\nm6\nend\n");

            vm = null;
            cs_view = null;
            cs_b = null;
            ours_tv = null;
            theirs_tv = null;
            work_tv = null;
            save_btn = null;
            cs_win.destroy ();
            cs_win = null;
            drain_pending ();
            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict solver auto-merged test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_interactive_rebase_window_workflow () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = rb.build_empty ();
            rb.commit_file (tmp, "base.txt", "b\n", "Base");
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (tmp, "f1.txt", "1\n", "First");
            rb.commit_file (tmp, "f2.txt", "2\n", "Second");
            rb.commit_file (tmp, "f3.txt", "3\n", "Third");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            var tracker = run_interactive_rebase_window_workflow (rb, tmp, base_oid, services);
            services.shutdown ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in interactive rebase window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_merge_rebase_cherrypick_workflows () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = rb.new_dir ("s7_mrc_win");
            rb.git (tmp, { "init", "-b", "main" });
            rb.commit_file (tmp, "shared.txt", "base\n", "Base commit");
            rb.commit_file (tmp, "rev_a.txt", "ra\n", "Add rev_a");
            rb.git (tmp, { "tag", "rev_a" });
            rb.commit_file (tmp, "rev_b.txt", "rb\n", "Add rev_b");
            rb.git (tmp, { "tag", "rev_b" });

            rb.git (tmp, { "checkout", "-b", "topic", "HEAD~2" });
            rb.commit_file (tmp, "topic.txt", "topic\n", "Topic work");

            rb.git (tmp, { "checkout", "-b", "clean_topic", "main" });
            rb.commit_file (tmp, "clean_topic.txt", "clean\n", "Clean topic work");

            rb.git (tmp, { "checkout", "-b", "cp_branch", "main~2" });
            rb.commit_file (tmp, "cp1.txt", "cp1\n", "Clean pick");
            rb.commit_file (tmp, "shared.txt", "cp conflict\n", "Conflicting pick");

            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "shared.txt", "main line\n", "Main shared update");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            var tracker = run_merge_rebase_cherrypick_workflows (rb, tmp, services);
            services.shutdown ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in MRC window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_status_cancel_abort_live_rebase () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            // Status-bar Cancel button on live rebase -> Confirm "Abort the rebase?" -> restored CLEAN
            string rb_repo = rb.build_empty ();
            rb.commit_file (rb_repo, "seed.txt", "s\n", "Seed");
            string root_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();
            import_test_commits (rb_repo, "main", 1, 5, root_oid);
            rb.git (rb_repo, { "branch", "topic-cancel", root_oid });
            import_test_commits (rb_repo, "topic-cancel", 1000, 1200, root_oid);
            rb.git (rb_repo, { "checkout", "topic-cancel" });
            string orig_tip = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            NoGit.Services.RepositorySession? csess = null;
            services.open_repository.begin (File.new_for_path (rb_repo), null, (o, r) => {
                try { csess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("cancel rebase session ready", () => csess != null && csess.head != null);

            var c_win = Navigator.get_default ().build_window_for (
                "log_window", null, new ViewContext (services, csess, false)
            );
            var c_tracker = new WeakWindowTracker (c_win, View.builder_of (c_win));
            c_win.present ();
            drain_pending ();

            var cancel_btn = find_widget_by_name (c_win, "status_cancel_btn") as Gtk.Button;
            assert (cancel_btn != null);
            bool abort_confirmed = false;
            Confirm.set_test_handler ((title, body, destr, opt, ref chk) => {
                if ("Abort the rebase?" in title) {
                    abort_confirmed = true;
                }
                return true;
            });

            NoGit.Services.OpOutcome? live_rb = null;
            csess.operations.rebase.begin (new NoGit.Git.RebaseRequest () { upstream = "main" }, (o, r) => {
                live_rb = csess.operations.rebase.end (r);
            });
            wait_window_cond ("status cancel button visible during rebase", () => cancel_btn.get_visible ());
            cancel_btn.clicked ();
            wait_window_cond ("live rebase aborted cleanly via status cancel",
                () => live_rb != null && !csess.operations.busy && !csess.is_refreshing
                   && csess.state == NoGit.Core.RepoState.CLEAN);
            Confirm.set_test_handler (null);
            assert (abort_confirmed);
            assert (rb.git (rb_repo, { "rev-parse", "HEAD" }).strip () == orig_tip);

            cancel_btn = null;
            c_win.close ();
            c_win = null;
            drain_pending ();
            c_tracker.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in status cancel live rebase test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_investigate_window_triggers_and_perspectives () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string dir = rb.new_dir ("inv-win");
        rb.git (dir, { "init", "-b", "main" });
        rb.commit_file (dir, "origin.txt", "alpha_inv_line_one ();\nalpha_inv_line_two ();\n", "First commit");
        rb.commit_file (dir, "origin.txt", "alpha_inv_line_one ();\nalpha_inv_line_two (2);\n", "Second commit");

        var settings = new NoGit.Services.SettingsService (
            null, GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new NoGit.Services.AppServices (
            new NoGit.Git.CliBackend (), settings, null, 0, false, false
        );
        NoGit.Services.RepositorySession? sess = null;
        services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
            try { sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("investigate session ready", () => sess != null);

        // Launch Blame window on origin.txt, then click blame_investigate_btn -> InvestigateView opens live!
        var blame_win = Navigator.get_default ().build_window_for (
            "blame_window", null,
            (new ViewContext (services, sess, false)).for_child (
                new NoGit.ViewModels.FileTarget ("origin.txt")
            )
        );
        assert (blame_win != null);
        blame_win.present ();
        drain_pending ();
        var blame_view = View.for_window (blame_win) as BlameView;
        var blame_b = View.builder_of (blame_win);
        assert (blame_view != null && blame_view.view_model != null && blame_b != null);
        wait_window_cond ("blame loaded lines", () => blame_view.view_model.lines.get_n_items () == 2);

        var inv_btn = blame_b.get_object ("blame_investigate_btn") as Gtk.Button;
        assert (inv_btn != null);
        inv_btn.clicked ();
        drain_pending ();

        // Find the opened Investigate window
        Gtk.Window? inv_win = null;
        var tops = Gtk.Window.get_toplevels ();
        for (uint i = 0; i < tops.get_n_items (); i++) {
            var w = tops.get_item (i) as Gtk.Window;
            if (w != null && View.for_window (w) is InvestigateView) {
                inv_win = w;
                break;
            }
        }
        assert (inv_win != null);
        var tracker = new WeakWindowTracker (inv_win, View.builder_of (inv_win));
        inv_win.present ();
        drain_pending ();
        var inv_view = View.for_window (inv_win) as InvestigateView;
        var inv_b = View.builder_of (inv_win);
        assert (inv_view != null && inv_view.view_model != null && inv_b != null);
        var ivm = inv_view.view_model;
        wait_window_cond ("investigate loaded hits", () => !ivm.loading && ivm.hits.get_n_items () > 0);

        // Perspective switching toggles visibility cleanly
        var p_origins = inv_b.get_object ("investigate_persp_origins") as Gtk.ToggleButton;
        var p_diff = inv_b.get_object ("investigate_persp_diff") as Gtk.ToggleButton;
        var p_blame_orig = inv_b.get_object ("investigate_persp_blame_origins") as Gtk.ToggleButton;
        assert (p_origins != null && p_diff != null && p_blame_orig != null);
        p_origins.set_active (true);
        drain_pending ();
        assert (ivm.perspective == NoGit.ViewModels.InvestigatePerspective.ORIGINS);
        p_diff.set_active (true);
        drain_pending ();
        assert (ivm.perspective == NoGit.ViewModels.InvestigatePerspective.DIFF);
        p_blame_orig.set_active (true);
        drain_pending ();
        assert (ivm.perspective == NoGit.ViewModels.InvestigatePerspective.BLAME_ORIGINS);

        // Deeper + Back buttons
        var deeper = inv_b.get_object ("investigate_deeper_btn") as Gtk.Button;
        var back = inv_b.get_object ("investigate_back_btn") as Gtk.Button;
        assert (deeper != null && back != null && deeper.get_sensitive ());
        deeper.clicked ();
        wait_window_cond ("investigate went deeper", () => !ivm.loading && ivm.frame_count () == 2);
        assert (back.get_sensitive ());
        back.clicked ();
        drain_pending ();
        assert (ivm.frame_count () == 1);

        ivm = null;
        inv_view = null;
        inv_b = null;
        inv_btn = null;
        deeper = null;
        back = null;
        p_origins = null;
        p_diff = null;
        p_blame_orig = null;
        inv_win.close ();
        inv_win = null;
        blame_view = null;
        blame_b = null;
        blame_win.close ();
        blame_win = null;
        drain_pending ();
        tracker.assert_all_finalized ();

        services.shutdown ();
        drain_pending ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_reflog_restore_and_scoped_window () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string dir = rb.new_dir ("reflog-win");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "a.txt", "1\n", "Keep");
            string keep_oid = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir, "a.txt", "2\n", "Dropped feature");
            string dropped_oid = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.git (dir, { "reset", "--hard", keep_oid });

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            NoGit.Services.RepositorySession? sess = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("reflog window session ready", () => sess != null);

            var tracker = run_reflog_scoped_step (services, sess, rb, dir, keep_oid, dropped_oid);
            drain_pending ();
            tracker.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_agent_window_and_commit_generate () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string dir = rb.new_dir ("agent-ui-repo");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "a.txt", "1\n", "Initial");
            GLib.FileUtils.set_contents (GLib.Path.build_filename (dir, "a.txt"), "2\n");
            rb.git (dir, { "add", "a.txt" });

            string xdg = rb.new_dir ("agent-ui-xdg");
            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, xdg, 0, false, false
            );
            services.agents.use_fake_provider = true;

            NoGit.Services.RepositorySession? sess = null;
            services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                try { sess = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("agent ui repo ready", () => sess != null);

            WeakWindowTracker agent_t;
            WeakWindowTracker std_t;
            WeakWindowTracker commit_t;
            run_agent_and_commit_generate_step (
                services, sess, settings, out agent_t, out std_t, out commit_t
            );
            drain_pending ();
            commit_t.assert_all_finalized ();
            std_t.assert_all_finalized ();
            agent_t.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            Confirm.set_test_handler (null);
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }

    private static void test_files_list_activate_opens_compare_full_mode () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-cmp-open-XXXXXX");
            int st;
            string out_s, err_s;
            Process.spawn_command_line_sync ("git -C %s init -q -b main".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.name 'Win Test'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.email 'win@example.com'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            FileUtils.set_contents (Path.build_filename (tmp, "a.txt"), "line1\nline2\n");
            Process.spawn_command_line_sync ("git -C %s add a.txt".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s commit -q -m 'initial'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            FileUtils.set_contents (Path.build_filename (tmp, "a.txt"), "line1\nchanged\n");
            Process.spawn_command_line_sync ("git -C %s add a.txt".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s commit -q -m 'second'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            assert (settings.diff_compact == true);
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("session ready", () => session != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("log_window", null, ctx);
            win.present ();
            var b = View.builder_of (win);
            var files_list = b.get_object ("log_files_list") as Gtk.ListView;
            assert (files_list != null);
            wait_window_cond ("files loaded", () => {
                var m = files_list.get_model ();
                return m != null && m.get_n_items () > 0;
            });

            // Activate row 0 in commit Files list -> opens Compare in full (unfolded) mode
            files_list.activate (0);
            CompareEditorView? cmp_view = null;
            Gtk.Window? cmp_win = null;
            wait_window_cond ("compare opened", () => {
                var toplevels = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < toplevels.get_n_items (); i++) {
                    var w = toplevels.get_item (i) as Gtk.Window;
                    if (w != null && w != win) {
                        var v = View.for_window (w) as CompareEditorView;
                        if (v != null) {
                            cmp_win = w;
                            cmp_view = v;
                            return true;
                        }
                    }
                }
                return false;
            });
            assert (cmp_view != null && cmp_view.view_model != null);
            assert (!cmp_view.view_model.changes.compact);
            assert (settings.diff_compact == true);

            cmp_win.close ();
            win.close ();
            drain_pending ();

            // 2. Working tree window: double-click on empty area does NOT open Compare;
            //    double-click on a row opens Compare for that file with compact == false.
            var wt_ctx = new ViewContext (services, session, false);
            var wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null, wt_ctx);
            wt_win.present ();
            var wt_b = View.builder_of (wt_win);
            var unstaged_list = wt_b.get_object ("wt_files_list") as Gtk.ListView;
            assert (unstaged_list != null);
            FileUtils.set_contents (Path.build_filename (tmp, "a.txt"), "line1\nchanged-wt\n");
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("unstaged loaded", () => {
                var m = unstaged_list.get_model ();
                return m != null && m.get_n_items () > 0;
            });
            drain_window (wt_win);

            // Find the CAPTURE GestureClick attached by StatusLists
            Gtk.GestureClick? dbl_gesture = null;
            var ctrls = unstaged_list.observe_controllers ();
            for (uint i = 0; i < ctrls.get_n_items (); i++) {
                var gc = ctrls.get_item (i) as Gtk.GestureClick;
                if (gc != null && gc.get_propagation_phase () == Gtk.PropagationPhase.CAPTURE) {
                    dbl_gesture = gc;
                    break;
                }
            }
            assert (dbl_gesture != null);

            // Empty area below rows -> no Compare window
            dbl_gesture.pressed (2, 20.0, 500.0);
            drain_pending ();
            for (uint i = 0; i < Gtk.Window.get_toplevels ().get_n_items (); i++) {
                var w = Gtk.Window.get_toplevels ().get_item (i) as Gtk.Window;
                if (w != null && w != wt_win) {
                    assert (!(View.for_window (w) is CompareEditorView));
                }
            }

            // Double-click on row 0 -> opens Compare for a.txt in full mode
            dbl_gesture.pressed (2, 20.0, 12.0);
            CompareEditorView? wt_cmp_view = null;
            Gtk.Window? wt_cmp_win = null;
            wait_window_cond ("wt compare opened", () => {
                var toplevels = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < toplevels.get_n_items (); i++) {
                    var w = toplevels.get_item (i) as Gtk.Window;
                    if (w != null && w != wt_win) {
                        var v = View.for_window (w) as CompareEditorView;
                        if (v != null) {
                            wt_cmp_win = w;
                            wt_cmp_view = v;
                            return true;
                        }
                    }
                }
                return false;
            });
            assert (wt_cmp_view != null && wt_cmp_view.view_model != null);
            assert (!wt_cmp_view.view_model.changes.compact);
            assert (wt_cmp_view.view_model.path_text == "a.txt");

            wt_cmp_win.close ();
            wt_win.close ();
            drain_pending ();
            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (tmp != null) {
                try {
                    string o, e;
                    int s;
                    Process.spawn_command_line_sync ("rm -rf %s".printf (Shell.quote (tmp)), out o, out e, out s);
                } catch (GLib.Error e) {
                }
            }
        }
    }


    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        // Set by tests/meson.build to the built nogit executable.
        _cli_bin_path = Environment.get_variable ("NOGIT_CLI");


        Test.add_func ("/windows/index_and_compare_editor_round_trip",
            test_index_and_compare_editor_round_trip);
        Test.add_func ("/windows/conflict_solver_merge_below", test_conflict_solver_merge_below);
        Test.add_func ("/windows/conflict_solver_workflow_and_perf",
            test_conflict_solver_workflow_and_perf);
        Test.add_func ("/windows/conflict_solver_base_changes_typing_and_undo",
            test_conflict_solver_base_changes_typing_and_undo);
        Test.add_func ("/windows/conflict_solver_ribbon_markers_and_double_click",
            test_conflict_solver_ribbon_markers_and_double_click);
        Test.add_func ("/windows/conflict_solver_auto_merged_blocks",
            test_conflict_solver_auto_merged_blocks);
        Test.add_func ("/windows/interactive_rebase_window_workflow",
            test_interactive_rebase_window_workflow);
        Test.add_func ("/windows/merge_rebase_cherrypick_workflows",
            test_merge_rebase_cherrypick_workflows);
        Test.add_func ("/windows/status_cancel_abort_live_rebase",
            test_status_cancel_abort_live_rebase);
        Test.add_func ("/windows/investigate_triggers_and_perspectives",
            test_investigate_window_triggers_and_perspectives);
        Test.add_func ("/windows/reflog_restore_and_scoped_window",
            test_reflog_restore_and_scoped_window);
        Test.add_func ("/windows/files_list_activate_opens_compare_full_mode",
            test_files_list_activate_opens_compare_full_mode);
        Test.add_func ("/windows/agent_window_and_commit_generate",
            test_agent_window_and_commit_generate);

        return Test.run ();
    }
}
