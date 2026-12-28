using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {


    private struct ExpectedWidgetSpec {
        public string id;
        public GLib.Type gtype;

        public ExpectedWidgetSpec (string id, GLib.Type gtype) {
            this.id = id;
            this.gtype = gtype;
        }
    }


    /* A view whose configure () fails the way a missing panel template does. */
    private class FailingConfigureView : View {
        protected override void configure () {
            configure_error = new GLib.IOError.FAILED ("scripted configure failure");
        }
    }


    private static void assert_non_blank_png (string path, int min_width = 500, int min_height = 350) {
        assert (FileUtils.test (path, FileTest.IS_REGULAR));
        try {
            FileInfo info = File.new_for_path (path).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            assert (info.get_size () > 4096);
        } catch (GLib.Error e) {
            error ("Failed to stat PNG '%s': %s", path, e.message);
        }

        var surface = new Cairo.ImageSurface.from_png (path);
        assert (surface.status () == Cairo.Status.SUCCESS);
        int width = surface.get_width ();
        int height = surface.get_height ();
        int stride = surface.get_stride ();
        assert (width >= min_width && height >= min_height);

        unowned uint8[] data = surface.get_data ();
        var samples = new Gee.HashSet<uint32> ();
        int step_y = int.max (1, height / 12);
        int step_x = int.max (1, width / 12);
        for (int y = 0; y < height; y += step_y) {
            int row_off = y * stride;
            for (int x = 0; x < width; x += step_x) {
                int idx = row_off + x * 4;
                uint32 b = data[idx];
                uint32 g = data[idx + 1];
                uint32 r = data[idx + 2];
                samples.add ((r << 16) | (g << 8) | b);
            }
        }
        assert (samples.size >= 8);
    }


    private static void check_ui_specs (string filename, ExpectedWidgetSpec[] specs) {
        var builder = new Gtk.Builder ();
        try {
            builder.add_from_resource ("/dev/nogit/NoGit/ui/" + filename);
        } catch (GLib.Error e) {
            error ("Failed to load UI resource '%s': %s", filename, e.message);
        }

        foreach (var spec in specs) {
            var obj = builder.get_object (spec.id);
            if (obj == null) {
                error ("%s: missing required object ID '%s'", filename, spec.id);
            }
            if (!obj.get_type ().is_a (spec.gtype)) {
                error (
                    "%s: '%s' expected %s, got %s",
                    filename,
                    spec.id,
                    spec.gtype.name (),
                    obj.get_type ().name ()
                );
            }
        }

        if (filename == "main_chrome_standard.ui") {
            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            assert (stack != null);
            string[] pages = { "page_history", "page_local_files", "page_agents" };
            foreach (string page_name in pages) {
                var child = stack.get_child_by_name (page_name);
                assert (child != null);
                assert (child == builder.get_object (page_name));
            }
        }

        var windows = new Gee.ArrayList<Gtk.Window> ();
        foreach (unowned GLib.Object obj in builder.get_objects ()) {
            var w = obj as Gtk.Window;
            if (w != null) {
                windows.add (w);
            }
        }
        foreach (var w in windows) {
            w.destroy ();
        }
    }


    private static void check_panel_specs (
        string filename,
        string prefix,
        ExpectedWidgetSpec[] specs
    ) {
        var builder = new Gtk.Builder ();
        try {
            PanelTemplate.load (builder, "/dev/nogit/NoGit/ui/panels/" + filename, prefix);
        } catch (GLib.Error e) {
            error ("Failed to load panel template '%s' (prefix '%s'): %s", filename, prefix, e.message);
        }
        foreach (var spec in specs) {
            var obj = builder.get_object (spec.id);
            if (obj == null) {
                error ("%s (%s): missing required object ID '%s'", filename, prefix, spec.id);
            }
            if (!obj.get_type ().is_a (spec.gtype)) {
                error (
                    "%s (%s): '%s' expected %s, got %s",
                    filename,
                    prefix,
                    spec.id,
                    spec.gtype.name (),
                    obj.get_type ().name ()
                );
            }
        }
    }


    private static Gtk.Widget req_widget (Gtk.Builder builder, string id) {
        var w = builder.get_object (id) as Gtk.Widget;
        assert (w != null);
        return w;
    }


    private static Gtk.Paned? find_vertical_paned_containing (Gtk.Widget widget) {
        Gtk.Widget? cur = widget.get_parent ();
        while (cur != null) {
            var paned = cur as Gtk.Paned;
            if (paned != null && paned.get_orientation () == Gtk.Orientation.VERTICAL) {
                return paned;
            }
            cur = cur.get_parent ();
        }
        return null;
    }


    private static void check_drawing_areas (string screen_id, string[] area_ids, ref int total, ref int expected) throws GLib.Error {
        expected += area_ids.length;
        var win = Navigator.build_window (screen_id, make_test_app ());
        var builder = View.builder_of (win);
        assert (builder != null);
        foreach (string area_id in area_ids) {
            var da = builder.get_object (area_id) as Gtk.DrawingArea;
            assert (da != null);
            assert (da.get_content_width () > 0 && da.get_content_height () > 0);
            total++;
        }
        win.close ();
        drain_pending ();
    }


    private static int selected_listview_index (Gtk.ListView lv) {
        var sel = lv.get_model () as Gtk.SingleSelection;
        if (sel != null) {
            uint pos = sel.get_selected ();
            return pos == Gtk.INVALID_LIST_POSITION ? -1 : (int) pos;
        }
        var m = lv.get_model ();
        if (m == null) {
            return -1;
        }
        var bs = m.get_selection ();
        if (bs.is_empty ()) {
            return -1;
        }
        return (int) bs.get_minimum ();
    }


    private static Gtk.Widget? find_widget (Gtk.Widget root, Type type, string? button_label) {
        if (root.get_type ().is_a (type)) {
            var b = root as Gtk.Button;
            if (button_label == null || (b != null && b.get_label () == button_label)) {
                return root;
            }
        }
        for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
            var found = find_widget (c, type, button_label);
            if (found != null) {
                return found;
            }
        }
        return null;
    }


    private class TestActionFlagVm : GLib.Object {
        public bool allowed { get; set; default = true; }
    }


    private static bool menu_has_action (GLib.MenuModel? model, string action_name) {
        if (model == null) {
            return false;
        }
        int n = model.get_n_items ();
        for (int i = 0; i < n; i++) {
            string? act = null;
            if (model.get_item_attribute (i, GLib.Menu.ATTRIBUTE_ACTION, "s", out act) && act == action_name) {
                return true;
            }
            var sub = model.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null && menu_has_action (sub, action_name)) {
                return true;
            }
            var sec = model.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null && menu_has_action (sec, action_name)) {
                return true;
            }
        }
        return false;
    }


    private static bool resolve_menu_action_installed (Gtk.Window win, GLib.Application? app, string full_action) {
        int dot = full_action.index_of_char ('.');
        if (dot <= 0) {
            return false;
        }
        string prefix = full_action.substring (0, dot);
        string name = full_action.substring (dot + 1);
        var view = View.for_window (win);
        switch (prefix) {
            case "app":
                return (app != null) && ((GLib.ActionMap) app).lookup_action (name) != null;
            case "win":
                return ((GLib.ActionMap) win).lookup_action (name) != null;
            case "repo":
                return (view != null && view.repo_actions != null) && view.repo_actions.lookup_action (name) != null;
            case "view":
                return (view != null && view.view_actions != null) && view.view_actions.lookup_action (name) != null;
            default:
                return false;
        }
    }


    private static Gee.Set<string> collect_visible_menu_actions (
        GLib.MenuModel? model,
        Gtk.Window win,
        GLib.Application? app,
        Gee.Set<string>? out_actions = null
    ) {
        Gee.Set<string> result = out_actions ?? new Gee.HashSet<string> ();
        if (model == null) {
            return result;
        }
        int n = model.get_n_items ();
        for (int i = 0; i < n; i++) {
            var sub = model.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null) {
                collect_visible_menu_actions (sub, win, app, result);
            }
            var sec = model.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null) {
                collect_visible_menu_actions (sec, win, app, result);
            }
            string? act = null;
            if (!model.get_item_attribute (i, GLib.Menu.ATTRIBUTE_ACTION, "s", out act) || act == null) {
                continue;
            }
            string? hidden_when = null;
            model.get_item_attribute (i, "hidden-when", "s", out hidden_when);
            bool installed = resolve_menu_action_installed (win, app, act);
            if (hidden_when == "action-missing" && !installed) {
                continue;
            }
            if (!installed) {
                error ("Visible menu action '%s' (hidden_when='%s') is not installed", act, hidden_when ?? "");
            }
            result.add (act);
        }
        return result;
    }


    private static void assert_visible_action_set (
        Gee.Set<string> actual,
        Gee.Collection<string> expected,
        string label
    ) {
        var exp_set = new Gee.HashSet<string> ();
        foreach (string e in expected) {
            exp_set.add (e);
            if (!actual.contains (e)) {
                error ("%s: missing expected visible menu action '%s'", label, e);
            }
        }
        foreach (string a in actual) {
            if (!exp_set.contains (a)) {
                error ("%s: unexpected visible menu action '%s'", label, a);
            }
        }
    }


    private static WeakWindowTracker run_standard_local_hunk_view_action_step (
        RepoBuilder rb,
        string repo,
        NoGit.Services.AppServices services
    ) {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("session ready", () =>
            session != null && session.status != null && !session.is_refreshing
        );

        Gtk.Window? std_win;
        try {
            std_win = Navigator.get_default ().build_window_for (
                "standard_local_files", null, new ViewContext (services, session, false)
            );
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as MainWindowView;
        assert (std_view != null);
        var tracker = new WeakWindowTracker (std_win, std_b);
        tracker.track (std_view);
        tracker.track (std_view.local_changes_vm);
        tracker.track (std_view.history_changes_vm);
        assert (std_view.local_edit_vm != null);
        tracker.track (std_view.local_edit_vm);

        std_win.present ();
        drain_pending ();

        var unstaged_list = std_b.get_object ("std_local_files_list") as Gtk.ListView;
        assert (unstaged_list != null);
        wait_window_cond ("unstaged file listed", () =>
            std_view.working_tree_vm.unstaged.get_n_items () == 1
            && count_listview_items (unstaged_list) == 1
        );
        Widgets.select_listview_item (unstaged_list, 0);
        wait_window_cond ("diff block loaded", () =>
            !std_view.local_changes_vm.busy
            && std_view.local_changes_vm.blocks.size == 1
            && std_view.local_changes_vm.can_stage_hunk
        );

        assert (std_view.view_actions.get_action_enabled ("stage_hunk"));
        std_view.local_changes_vm.next_change ();
        assert (((Gtk.Widget) std_win).activate_action ("view.stage_hunk", null));
        wait_window_cond ("hunk staged via view.stage_hunk", () =>
            !session.operations.busy
            && std_view.working_tree_vm.staged.get_n_items () == 1
            && std_view.working_tree_vm.unstaged.get_n_items () == 0
        );
        string cached = rb.git (repo, { "diff", "--cached" });
        assert ("+line-1-edited" in cached);

        std_win.close ();
        drain_pending ();
        return tracker;
    }


    private static WeakWindowTracker run_graph_wt_context_menu_step (out Gtk.Window? opened_commit_dlg) throws GLib.Error {
        opened_commit_dlg = null;
        var log_win = Navigator.build_window ("log_window", make_test_app ());
        drain_window (log_win, 1500, 1600);
        var log_view = View.for_window (log_win) as MainWindowView;
        assert (log_view != null && log_view.graph_vm != null);
        wait_window_cond ("log graph loaded", () => !log_view.graph_vm.loading && log_view.graph_vm.row_count > 0);
        assert (log_view.graph_vm.has_working_tree_row);
        assert (log_view.repo_actions.get_action_enabled ("commit"));

        var menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, menu, 0));
        assert (menu_contains_label (menu, "Commit…"));
        assert (menu_contains_label (menu, "Save Stash…"));
        assert (menu_contains_label (menu, "Working Tree Window"));
        assert (!menu_contains_label (menu, "Check Out…"));
        assert (!menu_contains_label (menu, "Reset…"));

        var head_menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, head_menu, log_view.graph_vm.head_row ()));
        assert (menu_contains_label (head_menu, "Check Out…"));
        assert (menu_contains_label (head_menu, "Reset…"));

        Gtk.Window? dlg_win = null;
        View.set_open_window_hook (log_win, (child) => { dlg_win = child; });
        assert (log_win.activate_action ("repo.commit", null));
        wait_window_cond ("commit dialog opened from log window", () => dlg_win != null);
        assert (View.for_window (dlg_win) is CommitDialogView);
        opened_commit_dlg = dlg_win;
        View.set_open_window_hook (log_win, null);

        var tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
        tracker.track (log_view);
        log_win.close ();
        drain_pending ();
        return tracker;
    }


    private static WeakWindowTracker run_graph_uncommitted_changes_step (
        RepoBuilder rb,
        string repo,
        NoGit.Services.AppServices services
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("uncommitted session ready", () =>
            session != null && session.status != null && session.head != null && !session.is_refreshing
        );

        var log_win = Navigator.get_default ().build_window_for (
            "log_window", null, new ViewContext (services, session, false)
        );
        var log_b = View.builder_of (log_win);
        var log_view = View.for_window (log_win) as MainWindowView;
        assert (log_view != null && log_view.graph_vm != null);

        var tracker = new WeakWindowTracker (log_win, log_b);
        tracker.track (log_view);
        tracker.track (log_view.graph_vm);
        tracker.track (log_view.details_vm);
        tracker.track (log_view.files_vm);
        tracker.track (log_view.changes_vm);

        log_win.present ();
        drain_pending ();

        wait_window_cond ("dirty log graph ready", () =>
            !log_view.graph_vm.loading && log_view.graph_vm.has_working_tree_row && log_view.graph_vm.row_count >= 2
        );
        assert (log_view.graph_vm.working_tree_label == "Working Tree/Index (3 changed)");
        assert (log_view.graph_vm.head_row () == 1);
        var graph_canvas = log_b.get_object ("log_graph_canvas") as Gtk.DrawingArea;
        assert (graph_canvas != null && GraphCanvas.of (graph_canvas).adjustment.get_value () == 0.0);

        // Select Working Tree row 0: details, live files, diff, context menu, and disabled repo.revert.
        log_view.graph_vm.selected_index = 0;
        wait_window_cond ("WT details + files + diff ready", () =>
            log_view.details_vm.is_working_tree
            && log_view.files_vm.is_working_tree
            && log_view.files_vm.total_count >= 3
            && !log_view.changes_vm.busy
            && log_view.changes_vm.has_file
            && (("Index vs. Working Tree" in log_view.changes_vm.title)
                || ("HEAD vs. Index" in log_view.changes_vm.title)
                || ("Untracked" in log_view.changes_vm.title))
        );
        assert (!log_view.repo_actions.get_action_enabled ("revert"));
        assert (log_view.repo_actions.get_action_enabled ("commit"));

        // The working tree's files come in two lists, each scrolling on its own: the working-tree
        // rows, then the staged ones (Index (Staged) pane, hidden for a commit's files).
        var files_lv = log_b.get_object ("log_files_list") as Gtk.ListView;
        var staged_lv = log_b.get_object ("log_files_staged_list") as Gtk.ListView;
        var staged_pane = log_b.get_object ("log_files_staged_pane") as Gtk.Widget;
        assert (files_lv != null && staged_lv != null && staged_pane != null);
        // Only the staged list has a header; the working-tree list sits right under the toolbar.
        assert (log_b.get_object ("log_files_unstaged_header") == null);
        var staged_header = log_b.get_object ("log_files_staged_header") as Gtk.Widget;
        var files_split = log_b.get_object ("log_files_split") as Gtk.Paned;
        assert (staged_header != null && files_split != null);
        assert (staged_pane.get_visible () && staged_header.get_visible ());
        // The two lists share the height evenly.
        wait_window_cond ("files split laid out", () => files_split.max_position > 0);
        drain_pending ();
        assert ((files_split.position - files_split.max_position / 2).abs () <= 1);
        uint n_unstaged = files_lv.get_model ().get_n_items ();
        uint n_staged = staged_lv.get_model ().get_n_items ();
        assert (n_unstaged > 0 && n_staged > 0 && n_unstaged + n_staged == log_view.files_vm.files.get_n_items ());
        for (uint i = 0; i < n_unstaged; i++) {
            assert (!((NoGit.ViewModels.FileRow) files_lv.get_model ().get_item (i)).working_row.staged);
        }
        for (uint i = 0; i < n_staged; i++) {
            assert (((NoGit.ViewModels.FileRow) staged_lv.get_model ().get_item (i)).working_row.staged);
        }
        // No staged files to show (here: filtered out): no staged pane, the working-tree list
        // takes the whole height. It comes back with them.
        log_view.files_vm.filter_text = "mod.txt";
        drain_pending ();
        assert (staged_lv.get_model ().get_n_items () == 0 && files_lv.get_model ().get_n_items () > 0);
        assert (!staged_pane.get_visible ());
        log_view.files_vm.filter_text = "";
        drain_pending ();
        assert (staged_pane.get_visible () && staged_lv.get_model ().get_n_items () == n_staged);
        // Likewise with no working-tree files to show: the staged list alone.
        var only_staged = (NoGit.ViewModels.FileRow) staged_lv.get_model ().get_item (0);
        bool staged_only_file = true;
        for (uint i = 0; i < n_unstaged; i++) {
            if (((NoGit.ViewModels.FileRow) files_lv.get_model ().get_item (i)).path == only_staged.path) {
                staged_only_file = false;
            }
        }
        assert (staged_only_file);   // staged.txt
        log_view.files_vm.filter_text = only_staged.name;
        drain_pending ();
        assert (files_lv.get_model ().get_n_items () == 0 && staged_pane.get_visible ());
        assert (!files_split.get_start_child ().get_visible ());
        log_view.files_vm.filter_text = "";
        drain_pending ();
        assert (files_split.get_start_child ().get_visible () && staged_pane.get_visible ());
        // One selection over both lists: picking a staged file clears the working-tree list.
        var staged_sel = (Gtk.SelectionModel) staged_lv.get_model ();
        var unstaged_sel = (Gtk.SelectionModel) files_lv.get_model ();
        staged_sel.select_item (0, true);
        assert (log_view.files_vm.selected == staged_sel.get_item (0));
        assert (unstaged_sel.get_selection ().is_empty ());
        unstaged_sel.select_item (0, true);
        assert (log_view.files_vm.selected == unstaged_sel.get_item (0));
        assert (staged_sel.get_selection ().is_empty ());

        // Selecting modified unstaged row enables view.stage_hunk in Log window.
        NoGit.ViewModels.FileRow? mod_row = null;
        for (uint i = 0; i < log_view.files_vm.files.get_n_items (); i++) {
            var r = (NoGit.ViewModels.FileRow) log_view.files_vm.files.get_item (i);
            if (r.path == "mod.txt" && r.working_row != null && !r.working_row.staged) {
                mod_row = r;
                break;
            }
        }
        assert (mod_row != null);
        log_view.files_vm.selected = mod_row;
        wait_window_cond ("mod.txt working diff loaded in Log", () =>
            !log_view.changes_vm.busy && log_view.changes_vm.can_stage_hunk
        );
        assert (log_view.view_actions.get_action_enabled ("stage_hunk"));

        var menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, menu, 0));
        assert (menu_contains_label (menu, "Commit…"));
        assert (menu_contains_label (menu, "Save Stash…"));
        assert (menu_contains_label (menu, "Working Tree Window"));

        // Stage mod.txt (partially staged -> row 0 still present and updates count live)
        var to_stage = new Gee.ArrayList<string> ();
        to_stage.add ("mod.txt");
        bool stage_done = false;
        session.operations.stage.begin (to_stage, (o, r) => {
            var res = session.operations.stage.end (r);
            assert (res.ok);
            stage_done = true;
        });
        wait_window_cond ("stage mod.txt reflected in row 0", () =>
            stage_done && !session.operations.busy && log_view.graph_vm.working_tree_staged_count == 2
        );
        assert (log_view.graph_vm.selected_index == 0);
        assert (log_view.graph_vm.has_working_tree_row);

        // Stage remaining untracked file and commit all via CommitDialog -> row 0 disappears, HEAD becomes row 0.
        Gtk.Window? opened_dlg = null;
        View.set_open_window_hook (log_win, (child) => { opened_dlg = child; });
        assert (log_win.activate_action ("repo.commit", null));
        wait_window_cond ("commit dialog opened from Log", () => opened_dlg != null);
        View.set_open_window_hook (log_win, null);

        var dlg_b = View.builder_of (opened_dlg);
        var dlg_view = View.for_window (opened_dlg) as CommitDialogView;
        assert (dlg_b != null && dlg_view != null && dlg_view.view_model != null);
        var msg_tv = dlg_b.get_object ("commit_message_view") as Gtk.TextView;
        var ok_btn = dlg_b.get_object ("commit_ok_btn") as Gtk.Button;
        assert (msg_tv != null && ok_btn != null);
        msg_tv.get_buffer ().set_text ("Commit all changes from graph", -1);
        // Something is staged: only the staged files start checked. Check them all.
        assert (dlg_view.view_model.checks_match_index ());
        assert (dlg_view.view_model.checked_count < dlg_view.view_model.total_count);
        assert (opened_dlg.activate_action ("dialog.select_all", null));
        assert (dlg_view.view_model.checked_count == dlg_view.view_model.total_count);
        assert (ok_btn.get_sensitive ());
        bool dlg_closed = false;
        opened_dlg.close_request.connect (() => { dlg_closed = true; return false; });
        ok_btn.clicked ();

        wait_window_cond ("commit clears WT row and lands on new HEAD", () =>
            dlg_closed
            && !session.operations.busy
            && !log_view.graph_vm.loading
            && !log_view.graph_vm.has_working_tree_row
            && log_view.graph_vm.selected_index == 0
            && log_view.graph_vm.commit_at (0) != null
            && log_view.graph_vm.commit_at (0).subject == "Commit all changes from graph"
            && log_view.details_vm.has_commit
            && !log_view.details_vm.is_working_tree
            && log_view.details_vm.subject == "Commit all changes from graph"
        );
        opened_dlg = null;
        dlg_view = null;
        dlg_b = null;
        mod_row = null;

        log_win.close ();
        drain_pending ();
        return tracker;
    }


    private static void run_operation_banner_two_windows_and_watcher (
        RepoBuilder rb,
        string tmp,
        NoGit.Services.AppServices services,
        out WeakWindowTracker log_tracker,
        out WeakWindowTracker wt_tracker
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("s7 banner session ready",
            () => session != null && session.status != null && !session.is_refreshing);

        var ctx = new ViewContext (services, session, false);
        var log_win = Navigator.get_default ().build_window_for ("log_window", null, ctx);
        var wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null, ctx);
        log_tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
        wt_tracker = new WeakWindowTracker (wt_win, View.builder_of (wt_win));
        var log_view = View.for_window (log_win) as MainWindowView;
        var wt_view = View.for_window (wt_win) as MainWindowView;
        assert (log_view != null && log_view.banner_vm != null);
        assert (wt_view != null && wt_view.banner_vm != null);
        var log_banner = log_win.get_data<OperationBanner> ("nogit-op-banner");
        var wt_banner = wt_win.get_data<OperationBanner> ("nogit-op-banner");
        assert (log_banner != null && wt_banner != null);
        assert (!log_banner.revealer.get_reveal_child () && !wt_banner.revealer.get_reveal_child ());
        log_win.present ();
        wt_win.present ();
        drain_pending ();

        // External merge started in terminal -> watcher triggers banner in both windows
        rb.git (tmp, { "merge", "topic" }, null, null, true);
        wait_window_cond ("watcher detects external merge in both windows",
            () => session.state == NoGit.Core.RepoState.MERGING
               && log_banner.revealer.get_reveal_child ()
               && wt_banner.revealer.get_reveal_child ()
               && log_view.banner_vm.conflict_count == 1
               && !log_banner.commit_button.get_sensitive ()
               && log_banner.solver_button.get_visible ());

        // Resolve conflict via repo.resolve_conflict action -> Commit becomes enabled in both windows
        Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
            return true;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
            new GLib.Variant ("(ss)", "f.txt", "use_incoming")));
        wait_window_cond ("resolved conflict updates both banners",
            () => session.operation.conflict_count == 0
               && log_banner.commit_button.get_sensitive ()
               && wt_banner.commit_button.get_sensitive ());
        Confirm.set_test_handler (null);

        // Abort from banner action -> returns to CLEAN and hides both banners
        Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
            return true;
        });
        assert (((Gtk.Widget) wt_win).activate_action_variant ("repo.abort_operation", null));
        wait_window_cond ("abort clears banner in both windows",
            () => session.state == NoGit.Core.RepoState.CLEAN
               && !log_banner.revealer.get_reveal_child ()
               && !wt_banner.revealer.get_reveal_child ());
        Confirm.set_test_handler (null);

        log_win.close ();
        wt_win.close ();
        drain_pending ();
    }


    private static WeakWindowTracker verify_and_close_empty_main_window (
        Navigator nav,
        NoGit.Services.AppServices services,
        string sid
    ) throws GLib.Error {
        var win = nav.build_window_for (
            sid, make_test_app (), new ViewContext (services, null, false)
        );
        drain_window (win);
        var mwv = View.for_window (win) as NoGit.UI.MainWindowView;
        assert (mwv != null);
        assert (mwv.context != null && mwv.context.session == null);
        assert (win.get_title () == "NoGit");

        var ws = View.workspace_of (win);
        assert (ws != null);
        assert (ws.empty_state.get_visible ());
        var empty_lbl = ws.empty_state.get_first_child () as Gtk.Label;
        assert (empty_lbl != null);
        assert ("No repository open" in empty_lbl.get_label ());

        assert (mwv.repositories_vm == null);
        var repo_actions = View.repo_actions_of (win);
        assert (repo_actions != null && repo_actions.list_actions ().length == 0);

        var tracker = new WeakWindowTracker (win, View.builder_of (win));
        tracker.track (mwv);
        tracker.track (ws);
        win.close ();
        return tracker;
    }


    private static void test_registry_covers_all_screens () {
        string[] expected_ids = {
            "standard_history",
            "standard_local_files",
            "standard_agents",
            "log_window",
            "working_tree_window",
            "conflict_solver",
            "compare_editor",
            "index_editor",
            "blame_window",
            "investigate",
            "agent_window",
            "scoped_git_log",
            "prefs_window",
            "welcome_wizard",
            "clone_wizard",
            "repo_settings",
            "stage_view",
            "interactive_rebase",
            "merge_rebase_cherrypick",
            "credential_helper",
            "commit_dialog",
            "add_branch_dialog",
            "input_dialog",
            "push_dialog",
            "pull_dialog",
            "git_flow",
            "add_submodule_dialog",
            "configure_toolbar",
            "new_worktree_dialog",
            "remove_worktree_dialog"
        };

        var reg = ScreenRegistry.SPECS;
        assert (ScreenRegistry.SCREEN_ORDER.length == expected_ids.length);
        assert (reg.size == expected_ids.length + 1); // SCREEN_ORDER + welcome_wizard_revisit

        var seen = new Gee.HashSet<string> ();
        foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
            seen.add (sid);
        }
        assert (seen.size == ScreenRegistry.SCREEN_ORDER.length);

        foreach (string sid in expected_ids) {
            assert (reg.has_key (sid));
            assert (sid in seen);
            var spec = reg.get (sid);
            assert (spec != null);
            assert (spec.ui_file.has_suffix (".ui"));
            assert (spec.root_id != "");
            assert (spec.title != "");
            if (sid.has_prefix ("standard_")) {
                assert (
                    spec.mode_page == "page_history" ||
                    spec.mode_page == "page_local_files" ||
                    spec.mode_page == "page_agents"
                );
            } else {
                assert (spec.mode_page == null);
            }
        }
    }


    private static void test_ui_resources_gtk4_and_no_gtk3_classes () {
        Theme.ensure_resources ();
        try {
            Theme.apply_dark_theme ();
        } catch (GLib.Error e) {
            error ("Failed to apply dark theme: %s", e.message);
        }
        var icon_theme = Theme.register_icon_theme ();

        try {
            string[] children = GLib.resources_enumerate_children (
                "/dev/nogit/NoGit/ui",
                GLib.ResourceLookupFlags.NONE
            );
            int ui_count = 0;
            string[] forbidden_classes = {
                "GtkMenuBar",
                "GtkToolbar",
                "GtkTreeView",
                "GtkRadioButton"
            };
            var icon_re = new GLib.Regex (
                "<property[^>]*name=[\"']icon-name[\"'][^>]*>([^<]+)</property>"
            );
            var ui_seen = new Gee.HashSet<string> ();
            int checked_icons = 0;

            foreach (string filename in children) {
                if (!filename.has_suffix (".ui")) {
                    continue;
                }
                ui_count++;
                ui_seen.add (filename);
                var bytes = GLib.resources_lookup_data (
                    "/dev/nogit/NoGit/ui/" + filename,
                    GLib.ResourceLookupFlags.NONE
                );
                unowned uint8[] data = bytes.get_data ();
                var buf = new uint8[data.length + 1];
                Memory.copy (buf, data, data.length);
                buf[data.length] = 0;
                string xml = (string) buf;

                assert ("lib=\"gtk\"" in xml);
                assert ("version=\"4.0\"" in xml);

                foreach (string cls in forbidden_classes) {
                    if (cls in xml) {
                        error ("%s: contains forbidden GTK 3 class '%s'", filename, cls);
                    }
                }

                GLib.MatchInfo match_info;
                if (icon_re.match (xml, 0, out match_info)) {
                    do {
                        string icon_name = match_info.fetch (1).strip ();
                        if (icon_name.has_prefix ("sg-")) {
                            if (!icon_theme.has_icon (icon_name)) {
                                error ("%s: icon-name '%s' does not resolve in Gtk.IconTheme", filename, icon_name);
                            }
                            checked_icons++;
                        }
                    } while (match_info.next ());
                }
            }

            var expected_ui_files = new Gee.HashSet<string> ();
            foreach (var spec in ScreenRegistry.SPECS.values) {
                expected_ui_files.add (spec.ui_file);
                assert (spec.ui_file in ui_seen);
            }
            assert (ui_count >= expected_ui_files.size);
            assert (checked_icons > 0);
        } catch (GLib.Error e) {
            error ("Failed to scan GResource .ui files: %s", e.message);
        }
    }


    private static void test_all_ui_ids_and_types_present () {
        Theme.ensure_resources ();
        try {
            Theme.apply_dark_theme ();
        } catch (GLib.Error e) {
            error ("Failed to apply dark theme: %s", e.message);
        }
        Theme.register_icon_theme ();

        check_ui_specs ("main_chrome_standard.ui", {
            ExpectedWidgetSpec ("main_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("standard_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("standard_mode_local_files_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("standard_mode_history_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("standard_mode_agents_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("std_history_toolbar_box", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_pull_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("std_history_push_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_btn_add_branch", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_history_btn_tag", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_btn_merge", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_btn_rebase", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_btn_cherry_pick", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_history_revert_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_history_btn_discover", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_toolbar_box", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_pull_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("std_local_push_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_start", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_stage", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_index_editor", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_unstage", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_discard", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_delete", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_stash", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_local_btn_discover", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("main_mode_stack", typeof (Gtk.Stack)),
            ExpectedWidgetSpec ("page_history", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("page_local_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("page_agents", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_workspace_paned", typeof (Gtk.Paned))
        });

        check_ui_specs ("main_chrome_classic.ui", {
            ExpectedWidgetSpec ("main_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("chrome_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("chrome_toolbar_box", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("chrome_pull_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_sync_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_push_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_btn_stage", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_index_editor", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_unstage", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_discard", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_stash_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_apply_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_log_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_btn_blame", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_investigate", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_gitflow_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_btn_merge", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_rebase", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_btn_discover", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("chrome_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("chrome_status_activity_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("chrome_status_counts_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("chrome_status_right_label", typeof (Gtk.Label))
        });

        check_ui_specs ("main_menu.ui", {
            ExpectedWidgetSpec ("main_menu_model", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("panels_menu_section", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("window_switch_section", typeof (GLib.Menu))
        });
        check_ui_specs ("menus/toolbar_menus.ui", {
            ExpectedWidgetSpec ("pull_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("sync_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("push_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("stash_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("apply_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("wt_log_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("gitflow_menu", typeof (GLib.Menu))
        });

        foreach (string prefix in new string[] { "log", "wt" }) {
            check_panel_specs ("repositories.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_repositories".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_repos_filter".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_repos_top_drop_revealer".printf (prefix), typeof (Gtk.Revealer)),
                ExpectedWidgetSpec ("%s_repos_top_drop".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_repos_list".printf (prefix), typeof (Gtk.ListView))
            });
        }
        // One Branches panel in every window that shows branches.
        foreach (string prefix in new string[] { "log", "wt", "std_history" }) {
            check_panel_specs ("branches.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_branches".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_branches_filter".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_branches_list".printf (prefix), typeof (Gtk.ListView))
            });
        }

        // And a Worktrees panel beside it.
        foreach (string prefix in new string[] { "log", "wt", "std_history" }) {
            check_panel_specs ("worktrees.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_worktrees".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_worktrees_new".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_worktrees_prune".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_worktrees_prune_bar".printf (prefix), typeof (Gtk.Revealer)),
                ExpectedWidgetSpec ("%s_worktrees_prune_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_worktrees_filter".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_worktrees_stack".printf (prefix), typeof (Gtk.Stack)),
                ExpectedWidgetSpec ("%s_worktrees_list".printf (prefix), typeof (Gtk.ListView))
            });
        }

        check_panel_specs ("comments.ui", "log", {
            ExpectedWidgetSpec ("log_panel_comments", typeof (Gtk.ScrolledWindow)),
            ExpectedWidgetSpec ("log_comments_list", typeof (Gtk.ListBox))
        });

        foreach (string prefix in new string[] { "log", "std_history" }) {
            check_panel_specs ("commit_details.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_commit".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_commit_header".printf (prefix), typeof (Gtk.Box))
            });
        }

        foreach (string prefix in new string[] { "log", "wt", "std_history", "std_local" }) {
            check_panel_specs ("changes.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_changes".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_changes_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_changes_title_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_changes_stats_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_hunk_stage_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_hunk_unstage_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_hunk_discard_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_diff_mode_unified".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_diff_mode_side".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_diff_compact".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_diff_ignore_ws".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_diff_word_wrap".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_diff_prev_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_diff_next_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_diff_left".printf (prefix), typeof (Gtk.TextView)),
                ExpectedWidgetSpec ("%s_diff_right".printf (prefix), typeof (Gtk.TextView)),
                ExpectedWidgetSpec ("%s_diff_ribbon".printf (prefix), typeof (Gtk.DrawingArea))
            });
        }

        foreach (string prefix in new string[] { "wt", "std_local" }) {
            check_panel_specs ("commit_box.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_commit".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_commit_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_commit_branch_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_commit_text".printf (prefix), typeof (Gtk.TextView)),
                ExpectedWidgetSpec ("%s_commit_amend_check".printf (prefix), typeof (Gtk.CheckButton)),
                ExpectedWidgetSpec ("%s_commit_push_check".printf (prefix), typeof (Gtk.CheckButton)),
                ExpectedWidgetSpec ("%s_commit_btn".printf (prefix), typeof (Gtk.Button))
            });
        }

        foreach (string prefix in new string[] { "wt", "std_local" }) {
            check_panel_specs ("journal.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_journal".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_journal_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_journal_title_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_journal_branch_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_journal_tracking_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_journal_canvas".printf (prefix), typeof (Gtk.DrawingArea))
            });
        }

        foreach (string prefix in new string[] { "wt", "std_local" }) {
            check_panel_specs ("working_files.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_files".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_files_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_files_title_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_files_count_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_files_hidden_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_file_filter_entry".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_files_regex_btn".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_modified".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_added".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_removed".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_untracked".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_conflicts".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_list".printf (prefix), typeof (Gtk.ListView)),
                ExpectedWidgetSpec ("%s_staged_list".printf (prefix), typeof (Gtk.ListView))
            });
        }

        foreach (string prefix in new string[] { "log", "std_history" }) {
            check_panel_specs ("commit_files.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_files".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_files_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_files_title_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_files_count_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_files_filter_entry".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_files_filter_modified".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_added".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_removed".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_filter_untracked".printf (prefix), typeof (Gtk.ToggleButton)),
                ExpectedWidgetSpec ("%s_files_list".printf (prefix), typeof (Gtk.ListView)),
                ExpectedWidgetSpec ("%s_files_hidden_label".printf (prefix), typeof (Gtk.Label))
            });
            check_panel_specs ("graph.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_graph".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_graph_toolbar".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_graph_title_label".printf (prefix), typeof (Gtk.Label)),
                ExpectedWidgetSpec ("%s_graph_filter_entry".printf (prefix), typeof (Gtk.SearchEntry)),
                ExpectedWidgetSpec ("%s_graph_head_btn".printf (prefix), typeof (Gtk.Button)),
                ExpectedWidgetSpec ("%s_graph_canvas".printf (prefix), typeof (Gtk.DrawingArea))
            });
        }

        check_panel_specs ("history_sidebar.ui", "std_history", {
            ExpectedWidgetSpec ("std_history_panel_sidebar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_expander_reflog", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_reflog_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("std_history_reflog_show_all_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_history_expander_agents", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_agents_list", typeof (Gtk.ListBox))
        });

        check_panel_specs ("directories.ui", "std_local", {
            ExpectedWidgetSpec ("std_local_panel_directories", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_dirs_list", typeof (Gtk.ListBox))
        });

        check_panel_specs ("agent_sessions.ui", "std_agents", {
            ExpectedWidgetSpec ("std_agents_panel_sessions", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_new_codex_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_new_claude_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_sessions_header_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_agents_sessions_list", typeof (Gtk.ListBox))
        });

        check_panel_specs ("agent_conversation.ui", "std_agents", {
            ExpectedWidgetSpec ("std_agents_panel_conversation", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_conversation_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_agents_branch_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_agents_status_badge", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_agents_compare_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_merge_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_open_wt_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_stop_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_log_scroll", typeof (Gtk.ScrolledWindow)),
            ExpectedWidgetSpec ("std_agents_log_box", typeof (Gtk.Box))
        });

        check_panel_specs ("agent_composer.ui", "std_agents", {
            ExpectedWidgetSpec ("std_agents_panel_composer", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_model_drop", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("std_agents_effort_drop", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("std_agents_sandbox_drop", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("std_agents_prompt_scroll", typeof (Gtk.ScrolledWindow)),
            ExpectedWidgetSpec ("std_agents_prompt_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("std_agents_mic_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_steer_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_agents_resume_btn", typeof (Gtk.Button))
        });

        // PanelTemplate must reject ids that lack the @P@_ prefix.
        {
            var bad_builder = new Gtk.Builder ();
            bool threw = false;
            try {
                PanelTemplate.load_string (
                    bad_builder,
                    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><interface><object class=\"GtkBox\" id=\"unprefixed_box\"/></interface>",
                    "bad.ui",
                    "log"
                );
            } catch (GLib.Error e) {
                threw = e is PanelTemplateError.INVALID_ID;
            }
            assert (threw);
        }

        check_ui_specs ("tool_conflict_solver.ui", {
            ExpectedWidgetSpec ("conflict_solver_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("conflict_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("conflict_ours_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("conflict_working_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("conflict_theirs_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("conflict_ribbon_left", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("conflict_ribbon_right", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("conflict_overview_stripe", typeof (Gtk.DrawingArea))
        });

        check_ui_specs ("tool_compare_editor.ui", {
            ExpectedWidgetSpec ("compare_editor_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("compare_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("compare_left_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("compare_right_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("compare_stripe_left", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("compare_stripe_right", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("compare_ribbon_center", typeof (Gtk.DrawingArea))
        });

        check_ui_specs ("tool_index_editor.ui", {
            ExpectedWidgetSpec ("index_editor_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("index_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("index_head_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("index_staged_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("index_wt_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("index_ribbon_left", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("index_ribbon_right", typeof (Gtk.DrawingArea))
        });

        check_ui_specs ("tool_blame_window.ui", {
            ExpectedWidgetSpec ("blame_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("blame_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("blame_info_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("blame_code_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("blame_line_history_list", typeof (Gtk.ListBox))
        });

        check_ui_specs ("tool_investigate.ui", {
            ExpectedWidgetSpec ("investigate_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("investigate_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("investigate_nav_canvas", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("investigate_blame_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("investigate_candidates_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("investigate_diff_view", typeof (Gtk.TextView))
        });

        check_ui_specs ("tool_agent_window.ui", {
            ExpectedWidgetSpec ("agent_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("agent_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("agent_repo_tabs", typeof (Gtk.Notebook)),
            ExpectedWidgetSpec ("agent_sessions_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("agent_log_box", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("agent_prompt_view", typeof (Gtk.TextView))
        });

        check_ui_specs ("tool_scoped_git_log.ui", {
            ExpectedWidgetSpec ("scoped_log_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("scoped_log_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("scoped_log_branches_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("scoped_log_graph_canvas", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("scoped_log_commit_header", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("scoped_log_files_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("scoped_log_diff_left", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("scoped_log_diff_right", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("scoped_log_diff_ribbon", typeof (Gtk.DrawingArea))
        });

        check_ui_specs ("prefs_window.ui", {
            ExpectedWidgetSpec ("preferences_window", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("prefs_search_entry", typeof (Gtk.SearchEntry)),
            ExpectedWidgetSpec ("prefs_category_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("prefs_language_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("prefs_theme_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("prefs_main_window_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("prefs_run_setup_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("prefs_dblclick_changes_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_dblclick_open_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_dblclick_stage_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_match_case_insensitive_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_match_case_sensitive_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_match_smart_radio", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("prefs_date_format_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("prefs_time_format_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("prefs_restore_confirm_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("prefs_cancel_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("prefs_ok_btn", typeof (Gtk.Button))
        });

        check_ui_specs ("welcome_wizard.ui", {
            ExpectedWidgetSpec ("welcome_wizard_window", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("welcome_card_standard", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("welcome_card_log", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("welcome_card_working_tree", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("welcome_theme_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("welcome_back_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("welcome_next_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("welcome_finish_btn", typeof (Gtk.Button))
        });

        check_ui_specs ("dialogs_workflow.ui", {
            ExpectedWidgetSpec ("dialog_clone_wizard", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("clone_repos_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("clone_submodules_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("clone_fetch_all_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("clone_cred_helper_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("dialog_repo_settings", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("repo_settings_tabs_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("repo_settings_tag_release_pattern", typeof (Gtk.Entry)),
            ExpectedWidgetSpec ("repo_settings_cred_helper_toggle", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("dialog_stage_view", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("stage_view_files_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("stage_view_diff_preview", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("dialog_interactive_rebase", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("rebase_commits_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("rebase_message_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("rebase_credit_contributors_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("dialog_merge_rebase_cherrypick", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("mrc_radio_merge_commit", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("mrc_radio_fast_forward", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("mrc_radio_ff_only", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("mrc_merge_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("mrc_continue_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("mrc_skip_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("mrc_abort_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("mrc_conflict_solver_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("dialog_credential_helper", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("cred_url_entry", typeof (Gtk.Entry)),
            ExpectedWidgetSpec ("cred_provider_dropdown", typeof (Gtk.DropDown)),
            ExpectedWidgetSpec ("cred_password_entry", typeof (Gtk.Entry)),
            ExpectedWidgetSpec ("cred_remember_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("cred_auth_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("commit_select_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("add_branch_suggest_menu", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("dialog_commit", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("commit_radio_staged", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_radio_local", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_count_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("commit_info_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("commit_files_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("commit_select_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("commit_message_view", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("commit_amend_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_more_options_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_more_options_revealer", typeof (Gtk.Revealer)),
            ExpectedWidgetSpec ("commit_signoff_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_noverify_check", typeof (Gtk.CheckButton)),
            ExpectedWidgetSpec ("commit_author_entry", typeof (Gtk.Entry)),
            ExpectedWidgetSpec ("commit_cancel_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("commit_ok_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("commit_push_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("dialog_add_branch", typeof (Gtk.Window)),
            ExpectedWidgetSpec ("add_branch_entry", typeof (Gtk.Entry)),
            ExpectedWidgetSpec ("add_branch_suggestions_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("add_branch_cancel_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("add_branch_create_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("add_branch_checkout_btn", typeof (Gtk.Button))
        });

        // Realized Gtk.Paned split checks matching main-window proportions
        var paned_sandbox = new WindowTestSandbox ();
        try {
            var std_win = Navigator.build_window ("standard_history", make_test_app ());
            drain_window (std_win, 1500, 1600);
            var std_b = View.builder_of (std_win);
            var hist_paned = find_vertical_paned_containing (req_widget (std_b, "std_history_graph_canvas"));
            assert (hist_paned != null);
            assert (hist_paned.get_start_child ().get_height () >= 320);
            assert (req_widget (std_b, "std_history_graph_canvas").get_height () >= 240);
            assert (hist_paned.get_end_child ().get_height () >= 180);
            assert (hist_paned.get_start_child ().get_height () > hist_paned.get_end_child ().get_height ());
            std_win.close ();
            drain_pending ();

            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var log_b = View.builder_of (log_win);
            var log_paned = find_vertical_paned_containing (req_widget (log_b, "log_graph_canvas"));
            assert (log_paned != null);
            // The graph half keeps most of the height left by the menubar, toolbar and banner.
            assert (log_paned.get_start_child ().get_height () >= 370);
            assert (req_widget (log_b, "log_graph_canvas").get_height () >= 300);
            assert (log_paned.get_end_child ().get_height () >= 180);
            log_win.close ();
            drain_pending ();

            var wt_win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (wt_win, 1500, 1600);
            var wt_b = View.builder_of (wt_win);
            var wt_paned = find_vertical_paned_containing (req_widget (wt_b, "wt_panel_commit"));
            assert (wt_paned != null);
            assert (wt_paned.get_start_child ().get_height () >= 220);
            assert (req_widget (wt_b, "wt_panel_files").get_height () >= 160);
            assert (wt_paned.get_end_child ().get_height () >= 135);
            assert (req_widget (wt_b, "wt_panel_journal").get_height () >= 160);
            wt_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in realized Paned layout check: %s", e.message);
        } finally {
            paned_sandbox.cleanup ();
        }
    }


    private static void test_all_screens_build_and_render () {
        var sandbox = new WindowTestSandbox ();
        try {
            var all_ids = new Gee.ArrayList<string> ();
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                all_ids.add (sid);
            }
            assert (all_ids.size == ScreenRegistry.SCREEN_ORDER.length);

            foreach (string sid in all_ids) {
                var win = Navigator.build_window (sid, make_test_app ());
                assert (win != null);
                drain_window (win);
                assert (win.get_display () != null);
                win.close ();
                drain_pending ();
            }

            string[] render_keys = {
                "standard_history",
                "log_window",
                "working_tree_window",
                "conflict_solver",
                "prefs_window",
                "commit_dialog",
                "add_branch_dialog",
                "input_dialog"
            };
            foreach (string key in render_keys) {
                var win = Navigator.build_window (key, make_test_app ());
                string out_path = Path.build_filename (sandbox.tmp_dir, "%s.png".printf (key));
                Widgets.render_widget_to_png (win, out_path);
                if (key == "add_branch_dialog" || key == "input_dialog") {
                    assert_non_blank_png (out_path, 380, 180);
                } else {
                    assert_non_blank_png (out_path, 500, 350);
                }
                win.close ();
                drain_pending ();
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in screen build/render test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_all_drawing_areas_attached () {
        var sandbox = new WindowTestSandbox ();
        try {
            int total = 0;
            int expected = 0;
            check_drawing_areas ("standard_history", {
                "std_history_graph_canvas",
                "std_history_diff_ribbon",
                "std_local_journal_canvas",
                "std_local_diff_ribbon"
            }, ref total, ref expected);
            check_drawing_areas ("log_window", { "log_graph_canvas", "log_diff_ribbon" }, ref total, ref expected);
            check_drawing_areas ("working_tree_window", { "wt_journal_canvas", "wt_diff_ribbon" }, ref total, ref expected);
            check_drawing_areas ("conflict_solver", {
                "conflict_ribbon_left",
                "conflict_ribbon_right",
                "conflict_overview_stripe"
            }, ref total, ref expected);
            check_drawing_areas ("compare_editor", {
                "compare_stripe_left",
                "compare_stripe_right",
                "compare_ribbon_center"
            }, ref total, ref expected);
            check_drawing_areas ("index_editor", { "index_ribbon_left", "index_ribbon_right" }, ref total, ref expected);
            check_drawing_areas ("investigate", { "investigate_nav_canvas" }, ref total, ref expected);
            check_drawing_areas ("scoped_git_log", { "scoped_log_graph_canvas", "scoped_log_diff_ribbon" }, ref total, ref expected);
            assert (total == expected);
        } catch (GLib.Error e) {
            error ("Unexpected error in drawing areas test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_standard_mode_switcher () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("standard_history", make_test_app ());
            var builder = View.builder_of (win);
            assert (builder != null);

            var stack = builder.get_object ("main_mode_stack") as Gtk.Stack;
            var btn_local = builder.get_object ("standard_mode_local_files_btn") as Gtk.ToggleButton;
            var btn_history = builder.get_object ("standard_mode_history_btn") as Gtk.ToggleButton;
            var btn_agents = builder.get_object ("standard_mode_agents_btn") as Gtk.ToggleButton;
            assert (stack != null && btn_local != null && btn_history != null && btn_agents != null);

            assert (stack.get_visible_child_name () == "page_history");
            assert (btn_history.get_active ());

            btn_local.set_active (true);
            assert (stack.get_visible_child_name () == "page_local_files");

            btn_agents.set_active (true);
            assert (stack.get_visible_child_name () == "page_agents");

            btn_history.set_active (true);
            assert (stack.get_visible_child_name () == "page_history");

            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in standard mode switcher test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_cli_list_and_render_all () {
        assert (_cli_bin_path != null && FileUtils.test (_cli_bin_path, FileTest.IS_EXECUTABLE));
        var sandbox = new WindowTestSandbox ();
        try {
            string[] child_env = Environ.get ();
            child_env = Environ.set_variable (child_env, "NOGIT_LAYOUT_DIR", sandbox.tmp_dir, true);
            child_env = Environ.set_variable (
                child_env,
                "NOGIT_LOG_LAYOUT_PATH",
                Path.build_filename (sandbox.tmp_dir, "log_layout.json"),
                true
            );

            // 1. --list
            string list_stdout;
            string list_stderr;
            int list_status;
            Process.spawn_sync (
                null,
                { _cli_bin_path, "--list" },
                child_env,
                (GLib.SpawnFlags) 0,
                null,
                out list_stdout,
                out list_stderr,
                out list_status
            );
            assert (Process.check_wait_status (list_status));
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                assert (sid in list_stdout);
            }

            // 2. --screen <invalid> exits non-zero with clear error
            string bad_stdout;
            string bad_stderr;
            int bad_status;
            Process.spawn_sync (
                null,
                { _cli_bin_path, "--screen", "nonexistent_screen_id" },
                child_env,
                (GLib.SpawnFlags) 0,
                null,
                out bad_stdout,
                out bad_stderr,
                out bad_status
            );
            // check_wait_status, not exit_status (POSIX WEXITSTATUS): false for any failure.
            bool bad_ok = true;
            try {
                bad_ok = Process.check_wait_status (bad_status);
            } catch (GLib.Error e) {
                bad_ok = false;
            }
            assert (!bad_ok);
            assert ("Unknown screen ID" in bad_stderr);

            // 3. --render-all produces all 24 PNGs
            string render_dir = Path.build_filename (sandbox.tmp_dir, "renders");
            string render_stdout;
            string render_stderr;
            int render_status;
            Process.spawn_sync (
                null,
                { _cli_bin_path, "--render-all", render_dir },
                child_env,
                (GLib.SpawnFlags) 0,
                null,
                out render_stdout,
                out render_stderr,
                out render_status
            );
            assert (Process.check_wait_status (render_status));

            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                string png = Path.build_filename (render_dir, "%s.png".printf (sid));
                // Small dialogs; Remove Worktree on its own shows the main worktree, which it cannot remove.
                if (sid == "add_branch_dialog" || sid == "input_dialog" || sid == "add_submodule_dialog"
                    || sid == "remove_worktree_dialog") {
                    assert_non_blank_png (png, 380, 180);
                } else {
                    assert_non_blank_png (png, 500, 350);
                }
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in CLI test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    /* Stage 4 start-up flow: the welcome wizard stores its choice, then closes. What follows it (the
       last repository or the start window) is the application's start-up path, tested in
       repository_switching (startup_decisions). */
    private static void test_startup_flow_screens () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var wizard = Navigator.build_window ("welcome_wizard", app);
            drain_window (wizard);
            var builder = View.builder_of (wizard);
            var log_card = builder.get_object ("welcome_card_log") as Gtk.ToggleButton;
            var finish = builder.get_object ("welcome_finish_btn") as Gtk.Button;
            assert (log_card != null && finish != null);
            log_card.set_active (true);
            finish.clicked ();
            drain_pending ();
            var settings = Navigator.get_default ().current_services ().settings;
            assert (settings.first_run_completed);
            assert (settings.main_window_style == NoGit.Services.MainWindowStyle.LOG);
            assert (!wizard.get_visible ());
            settings.first_run_completed = false;
            settings.main_window_style = NoGit.Services.MainWindowStyle.STANDARD;
        } catch (GLib.Error e) {
            error ("start-up flow test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    /* Stage 4.4: the Log window graph is a virtualised canvas over GraphPanelViewModel. */
    private static void test_log_graph_canvas () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.graph_vm != null);
            var vm = view.graph_vm;
            assert (vm.row_count > 0 && vm.selected_index == vm.head_row ());
            var log_b = View.builder_of (win);
            var log_stats = log_b.get_object ("log_changes_stats_label") as Gtk.Label;
            assert (log_stats != null && log_stats.get_visible () && log_stats.get_label () != "");
            var log_files_cnt = log_b.get_object ("log_files_count_label") as Gtk.Label;
            assert (log_files_cnt != null && log_files_cnt.get_visible () && log_files_cnt.get_label () != "");
            var log_head_btn = log_b.get_object ("log_graph_head_btn") as Gtk.Button;
            assert (log_head_btn != null && log_head_btn.get_visible ());
            var log_wrap = log_b.get_object ("log_diff_word_wrap") as Gtk.ToggleButton;
            var log_diff_left = log_b.get_object ("log_diff_left") as Gtk.TextView;
            var log_diff_right = log_b.get_object ("log_diff_right") as Gtk.TextView;
            assert (log_wrap != null && log_diff_left != null && log_diff_right != null);
            assert (!log_wrap.get_active ());
            assert (log_diff_left.get_wrap_mode () == Gtk.WrapMode.NONE);
            log_wrap.set_active (true);
            drain_pending ();
            assert (log_diff_left.get_wrap_mode () == Gtk.WrapMode.WORD_CHAR);
            assert (log_diff_right.get_wrap_mode () == Gtk.WrapMode.WORD_CHAR);
            log_wrap.set_active (false);
            drain_pending ();
            var settings = Navigator.get_default ().current_services ().settings;
            var log_compact = log_b.get_object ("log_diff_compact") as Gtk.ToggleButton;
            assert (log_compact != null && log_compact.get_active ());
            assert (settings.diff_compact == true);
            log_compact.set_active (false);
            drain_pending ();
            assert (settings.diff_compact == false);
            assert (!view.history_changes_vm.compact);
            log_compact.set_active (true);
            drain_pending ();
            assert (settings.diff_compact == true);
            assert (view.history_changes_vm.compact);
            var canvas = log_b.get_object ("log_graph_canvas") as Gtk.DrawingArea;
            var gc = GraphCanvas.of (canvas);
            assert (gc != null);
            assert (gc.adjustment.get_upper () >= vm.row_count * Renderers.GRAPH_ROW_HEIGHT - 0.5
                    || gc.adjustment.get_upper () >= gc.adjustment.get_page_size ());
            // Shrink the visible area so the last row is off-screen, then select it.
            gc.adjustment.set_page_size (Renderers.GRAPH_ROW_HEIGHT * 3);
            vm.selected_index = vm.row_count - 1;
            assert (gc.adjustment.get_value () + gc.adjustment.get_page_size ()
                    >= vm.row_count * Renderers.GRAPH_ROW_HEIGHT - 0.5);
            // The filter entry narrows the rows.
            var filter = View.builder_of (win).get_object ("log_graph_filter_entry") as Gtk.SearchEntry;
            int total = vm.row_count;
            filter.set_text ("release");
            filter.search_changed ();
            assert (vm.filter_active && vm.row_count < total);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("log graph canvas test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    /* Stage 4.6: Working Tree window bound to its view models (demo data). */
    /* The Branches panel: slash-separated names as folders, the filter field, and open folders kept across a refresh. */
    private static void test_branches_panel_tree_and_filter () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.branches_vm != null);
            var b = View.builder_of (win);
            var list = b.get_object ("wt_branches_list") as Gtk.ListView;
            var filter = b.get_object ("wt_branches_filter") as Gtk.SearchEntry;
            assert (list != null && filter != null);
            var tree = PanelRows.branch_tree_of (list);
            assert (tree != null);
            var model = list.get_model ();
            var sel = (Gtk.SingleSelection) model;
            // Local Branches (open): docs/, feature/ (open), ▶ 2284-…, develop, release/; then origin (5),
            // Tags (5), Stashes (2); the checked-out branch selected.
            assert (model.get_n_items () == 9);
            var local_row = (Gtk.TreeListRow) model.get_item (0);
            assert (((NoGit.ViewModels.BranchGroupRow) local_row.get_item ()).kind == NoGit.ViewModels.BranchGroupKind.LOCAL);
            assert (local_row.get_expanded ());
            var docs_row = (Gtk.TreeListRow) model.get_item (1);
            assert (((NoGit.ViewModels.BranchFolderRow) docs_row.get_item ()).label == "docs" && !docs_row.get_expanded ());
            var head_row = (Gtk.TreeListRow) model.get_item (3);
            var head = (NoGit.ViewModels.BranchRow) head_row.get_item ();
            assert (head.is_head && head.tree_display_name == "▶ 2284-keyboard-command-shortcuts");
            assert (head_row.get_depth () == 2 && sel.get_selected () == 3);

            // Opening a folder is remembered when the rows are rebuilt (a refresh with changed refs).
            docs_row.set_expanded (true);
            drain_pending ();
            assert (tree.is_expanded ("local:docs") && model.get_n_items () == 10);
            view.branches_vm.lists_rebuilt ();
            drain_pending ();
            assert (model.get_n_items () == 10);
            assert (((Gtk.TreeListRow) model.get_item (1)).get_expanded ());
            assert (((Gtk.TreeListRow) model.get_item (3)).get_expanded ());

            // The filter: matches only, their folders open, the first match selected.
            filter.set_text ("release");
            wait_window_cond ("branches filtered", () => tree.filter_active);
            drain_pending ();
            // Local Branches → release/ → 4.2.0, origin → release/ → 4.2.0
            assert (model.get_n_items () == 6);
            var sel_item = ((Gtk.TreeListRow) model.get_item (sel.get_selected ())).get_item ();
            assert (((NoGit.ViewModels.BranchRow) sel_item).name == "release/4.2.0");
            // Escape clears it and the tree is back as it was.
            filter.stop_search ();
            wait_window_cond ("filter cleared", () => !tree.filter_active);
            drain_pending ();
            assert (model.get_n_items () == 10 && sel.get_selected () == 4);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("branches panel tree test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    /* "action|target" for every item of `menu`, sections and submenus included. */
    private static void collect_menu_targets (GLib.MenuModel menu, Gee.List<string> out_list) {
        for (int i = 0; i < menu.get_n_items (); i++) {
            var section = menu.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (section != null) {
                collect_menu_targets (section, out_list);
                continue;
            }
            var sub = menu.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null) {
                collect_menu_targets (sub, out_list);
                continue;
            }
            var action = menu.get_item_attribute_value (i, GLib.Menu.ATTRIBUTE_ACTION, GLib.VariantType.STRING);
            var target = menu.get_item_attribute_value (i, GLib.Menu.ATTRIBUTE_TARGET, GLib.VariantType.STRING);
            out_list.add ("%s|%s".printf (action != null ? action.get_string () : "",
                                         target != null ? target.get_string () : ""));
        }
    }

    private static Gee.ArrayList<string> worktree_menu_of (NoGit.ViewModels.WorktreeRow row) {
        var menu = new GLib.Menu ();
        WorktreesPanel.populate_menu (menu, row);
        var items = new Gee.ArrayList<string> ();
        collect_menu_targets (menu, items);
        return items;
    }

    /* Leaves the demo repository with only its main worktree again (the fake backend is shared by tests). */
    private static void forget_extra_worktrees (NoGit.Services.AppServices services) {
        var fake = services.raw_backend as NoGit.Fixtures.FakeGitBackend;
        if (fake == null) {
            return;
        }
        var keep = new Gee.ArrayList<NoGit.Core.WorktreeInfo> ();
        foreach (var w in fake.primary_state.worktrees) {
            if (w.is_main) {
                keep.add (w);
            }
        }
        fake.primary_state.worktrees.clear ();
        fake.primary_state.worktrees.add_all (keep);
    }

    /* The Worktrees panel: rows, Prune (n), filter, menus, activation and a switch to another worktree. */
    private static void test_worktrees_panel () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.worktrees_vm != null);
            var session = view.context.session;
            string main_path = session.info.work_tree.get_path ();
            string main_folder = GLib.Path.get_basename (main_path);
            var b = View.builder_of (win);
            var list = b.get_object ("wt_worktrees_list") as Gtk.ListView;
            var filter = b.get_object ("wt_worktrees_filter") as Gtk.SearchEntry;
            var prune = b.get_object ("wt_worktrees_prune") as Gtk.Button;
            var stack = b.get_object ("wt_worktrees_stack") as Gtk.Stack;
            var newb = b.get_object ("wt_worktrees_new") as Gtk.Button;
            var prune_bar = b.get_object ("wt_worktrees_prune_bar") as Gtk.Revealer;
            var prune_label = b.get_object ("wt_worktrees_prune_label") as Gtk.Label;
            wait_window_cond ("main worktree listed", () => count_listview_items (list) == 1);
            assert (!prune_bar.reveal_child);
            assert (newb.action_name == "repo.new_worktree");
            // Branches no longer has a Worktrees group: Local Branches, origin, Tags, Stashes.
            assert (count_listview_items (b.get_object ("wt_branches_list") as Gtk.ListView) == 9);

            // Another worktree on develop (orange) and one whose folder is gone.
            NoGit.Services.OpOutcome? added = null;
            string alpha = GLib.Path.build_filename (GLib.Path.get_dirname (main_path), main_folder + "-alpha");
            session.operations.worktree_add.begin (
                new NoGit.Git.WorktreeAddRequest.existing_branch (File.new_for_path (alpha), "develop"), null, "orange", false,
                (o, r) => { added = session.operations.worktree_add.end (r); });
            wait_window_cond ("worktree added", () => added != null);
            assert (added.ok);
            var st = ((FakeGitBackend) view.context.services.raw_backend).primary_state;
            st.worktrees.add (new NoGit.Core.WorktreeInfo (File.new_for_path ("/demo/gone"), st.head.oid, "gone-branch",
                                                false, false, false, false, null, true, "gitdir points nowhere", "gone"));
            session.worktrees.schedule_refresh ();
            wait_window_cond ("three worktrees", () => count_listview_items (list) == 3);

            var rows = view.worktrees_vm.rows;
            var cur = (NoGit.ViewModels.WorktreeRow) rows.get_item (0);
            var other = (NoGit.ViewModels.WorktreeRow) rows.get_item (1);
            var gone = (NoGit.ViewModels.WorktreeRow) rows.get_item (2);
            assert (cur.is_current && cur.path == main_path);
            assert (other.path == alpha && other.color == "orange" && other.branch_label == "develop");
            assert (gone.is_missing);
            wait_window_cond ("prune bar shown", () => prune_bar.reveal_child);
            assert (prune.label == "Prune (1)" && prune.action_name == "repo.prune_worktrees");
            assert (prune_label.label == "1 folder is gone.");
            assert (WorktreeRowWidget.accessible_text (other) == "%s-alpha, branch develop".printf (main_folder));
            assert (WorktreeRowWidget.accessible_text (cur).has_prefix ("%s, branch ".printf (main_folder)));
            assert (WorktreeRowWidget.accessible_text (cur).contains ("current"));

            // Menus: only what applies to the row; every action resolves on the window.
            var m_other = worktree_menu_of (other);
            assert (("repo.worktree_switch|" + alpha) in m_other);
            assert (("repo.worktree_new_window|" + alpha) in m_other);
            assert (("repo.reveal_worktree|" + alpha) in m_other);
            assert (("repo.worktree_move|" + alpha) in m_other);
            assert (("repo.worktree_set_color|" + alpha + "|teal") in m_other);
            assert (("repo.worktree_lock|" + alpha) in m_other);
            assert (("repo.remove_worktree|" + alpha) in m_other);
            var m_cur = worktree_menu_of (cur);
            assert (!(("repo.worktree_switch|" + main_path) in m_cur));
            assert (!(("repo.remove_worktree|" + main_path) in m_cur));
            assert (!(("repo.worktree_move|" + main_path) in m_cur));
            assert (("repo.worktree_set_color|" + main_path + "|green") in m_cur);
            var m_gone = worktree_menu_of (gone);
            assert (m_gone.size == 1 && m_gone.get (0) == "repo.prune_worktrees|");
            m_other.add_all (m_gone);
            foreach (var entry in m_other) {
                string name = entry.split ("|")[0].substring ("repo.".length);
                assert (view.repo_actions.lookup_action (name) != null);
            }
            assert (view.repo_actions.get_action_enabled ("new_worktree"));

            // Filter: matches only; nothing matching shows a message instead of an empty list.
            filter.set_text ("alpha");
            wait_window_cond ("filtered", () => count_listview_items (list) == 1);
            filter.set_text ("no-such-worktree");
            wait_window_cond ("empty", () => stack.visible_child_name == "empty");
            filter.set_text ("");
            wait_window_cond ("unfiltered", () => count_listview_items (list) == 3 && stack.visible_child_name == "list");

            // Activation: the current worktree does nothing; others switch, or with Ctrl open a window.
            var recorded = new Gee.ArrayList<string> ();
            var probe = new GLib.SimpleActionGroup ();
            foreach (unowned string name in new string[] { "worktree_switch", "worktree_new_window" }) {
                var a = new GLib.SimpleAction (name, GLib.VariantType.STRING);
                string n = name;
                a.activate.connect ((p) => recorded.add ("%s|%s".printf (n, p.get_string ())));
                probe.add_action (a);
            }
            list.insert_action_group ("repo", probe);
            list.activate (0);
            list.activate (1);
            WorktreesPanel.activate_row (list, other, true);
            WorktreesPanel.activate_row (list, gone, false);
            assert (recorded.size == 2);
            assert (recorded.get (0) == "worktree_switch|" + alpha);
            assert (recorded.get (1) == "worktree_new_window|" + alpha);
            list.insert_action_group ("repo", null);

            // Switch Here: the same window now shows the other worktree, and marks it current.
            assert (((Gtk.Widget) win).activate_action_variant ("repo.worktree_switch", new GLib.Variant.string (alpha)));
            wait_window_cond ("switched", () => {
                var v = View.for_window (win) as MainWindowView;
                return v != null && v.context.session != null && v.context.session.info.work_tree != null
                    && v.context.session.info.work_tree.get_path () == alpha;
            }, 10000000);
            var view2 = View.for_window (win) as MainWindowView;
            wait_window_cond ("current moved", () => {
                var r0 = view2.worktrees_vm != null && view2.worktrees_vm.rows.get_n_items () > 0
                    ? (NoGit.ViewModels.WorktreeRow) view2.worktrees_vm.rows.get_item (0) : null;
                return r0 != null && r0.is_current && r0.path == alpha;
            }, 10000000);
            forget_extra_worktrees (view2.context.services);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("worktrees panel test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static T? find_child_of_type<T> (Gtk.Widget root) {
        if (root.get_type ().is_a (typeof (T))) {
            return (T) root;
        }
        for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
            T? hit = find_child_of_type<T> (c);
            if (hit != null) {
                return hit;
            }
        }
        return null;
    }

    private static int listbox_rows (Gtk.ListBox l) {
        int n = 0;
        while (l.get_row_at_index (n) != null) {
            n++;
        }
        return n;
    }

    /* Sends Return (with `ctrl`) to the switcher's filter entry, as typing it would. */
    private static void press_return (Gtk.SearchEntry entry, bool ctrl) {
        var controllers = entry.observe_controllers ();
        for (uint i = 0; i < controllers.get_n_items (); i++) {
            var k = controllers.get_item (i) as Gtk.EventControllerKey;
            if (k != null) {
                bool handled = false;
                GLib.Signal.emit_by_name (k, "key-pressed", (uint) Gdk.Key.Return, (uint) 36,
                                          ctrl ? Gdk.ModifierType.CONTROL_MASK : (Gdk.ModifierType) 0, out handled);
                if (handled) {
                    return;
                }
            }
        }
        assert_not_reached ();
    }

    private static string? shown_worktree (Gtk.Window w) {
        var v = View.for_window (w) as MainWindowView;
        return (v != null && v.context.session != null && v.context.session.info.work_tree != null)
            ? v.context.session.info.work_tree.get_path () : null;
    }

    /* The worktree switcher: button, title, chip, Ctrl+Alt+W, filter, Enter, the busy guard, Ctrl+Enter. */
    private static void test_worktree_switcher () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var win = Navigator.build_window ("standard_history", app);
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var vm = view.worktree_switcher_vm;
            assert (vm != null);
            var session = view.context.session;
            string main_path = session.info.work_tree.get_path ();
            string main_folder = GLib.Path.get_basename (main_path);
            var b = View.builder_of (win);
            var btn = b.get_object ("standard_worktree_switcher_btn") as Gtk.MenuButton;
            var btn_label = b.get_object ("standard_worktree_switcher_label") as Gtk.Label;
            var repo_label = b.get_object ("standard_repo_switcher_label") as Gtk.Label;
            var chip = b.get_object ("standard_worktree_chip") as Gtk.MenuButton;
            var chip_label = b.get_object ("standard_worktree_chip_label") as Gtk.Label;
            forget_extra_worktrees (view.context.services);
            bool reloaded = false;
            session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); reloaded = true; });
            wait_window_cond ("worktrees loaded", () => reloaded && session.worktrees.summaries.get_n_items () == 1);

            // One worktree: the button shows the branch; no chip; the usual title.
            string branch = session.head.branch;
            assert (btn_label.label == branch && repo_label.label == main_folder);
            assert (!chip.visible);
            assert (win.title == "%s - NoGit (History)".printf (main_folder));

            // A second worktree: "<branch> in <folder>", the chip in the main color.
            NoGit.Services.OpOutcome? added = null;
            string alpha = GLib.Path.build_filename (GLib.Path.get_dirname (main_path), main_folder + "-alpha");
            session.operations.worktree_add.begin (
                new NoGit.Git.WorktreeAddRequest.existing_branch (File.new_for_path (alpha), "develop"), null, "orange", false,
                (o, r) => { added = session.operations.worktree_add.end (r); });
            wait_window_cond ("worktree added", () => added != null && session.worktrees.summaries.get_n_items () == 2);
            assert (added.ok);
            wait_window_cond ("label updated", () => btn_label.label == "%s in %s".printf (branch, main_folder));
            assert (chip.visible && chip_label.label == "Worktree: " + main_folder);
            assert (chip.has_css_class ("sg-wt-chip-blue"));
            assert (win.title == "%s - NoGit (History)".printf (main_folder));

            // Ctrl+Alt+W opens the popover with the filter focused and the other worktree selected.
            // (Headless Weston has no seat: an autohide popover's grab cannot be released there.)
            btn.popover.autohide = false;
            assert (((Gtk.Widget) win).activate_action ("repo.worktree_switcher", null));
            var pop = btn.popover;
            wait_window_cond ("switcher open", () => pop.visible);
            var filter = find_child_of_type<Gtk.SearchEntry> (pop.child);
            var list = find_child_of_type<Gtk.ListBox> (pop.child);
            assert (filter != null && list != null && listbox_rows (list) == 2);
            var sel = list.get_selected_row ();
            assert (sel != null && sel.get_data<NoGit.ViewModels.WorktreeRow> ("nogit-wt-row").path == alpha);
            filter.text = "no-such";
            wait_window_cond ("filtered", () => listbox_rows (list) == 0);
            filter.text = "alpha";
            wait_window_cond ("one match", () => listbox_rows (list) == 1 && list.get_selected_row () != null);

            // A running job blocks the switch (the existing guard); Cancel keeps the window.
            var fake = (NoGit.Fixtures.FakeGitBackend) view.context.services.raw_backend;
            fake.set_delay ("worktree_lock", 800);
            bool job_done = false;
            session.operations.worktree_lock.begin (alpha, null, (o, r) => {
                session.operations.worktree_lock.end (r);
                job_done = true;
            });
            assert (session.operations.busy);
            int offered = 0;
            Confirm.set_choose_test_handler ((title, body, buttons, def, cancel) => { offered++; return 1; });
            press_return (filter, false);
            wait_window_cond ("guard asked", () => offered == 1);
            Confirm.set_choose_test_handler (null);
            assert (!pop.visible && shown_worktree (win) == main_path);
            wait_window_cond ("job finished", () => job_done && !session.operations.busy);
            fake.set_delay ("worktree_lock", 0);

            // Enter switches this window: same window, the title and chip follow.
            assert (((Gtk.Widget) win).activate_action ("repo.worktree_switcher", null));
            wait_window_cond ("switcher open again", () => pop.visible && list.get_selected_row () != null);
            press_return (filter, false);
            wait_window_cond ("switched in place", () => shown_worktree (win) == alpha, 10000000);
            var view2 = View.for_window (win) as MainWindowView;
            var b2 = View.builder_of (win);
            wait_window_cond ("title follows", () =>
                win.title == "%s — %s-alpha - NoGit (History)".printf (main_folder, main_folder), 10000000);
            var chip2 = b2.get_object ("standard_worktree_chip") as Gtk.MenuButton;
            var chip2_label = b2.get_object ("standard_worktree_chip_label") as Gtk.Label;
            wait_window_cond ("chip follows", () => chip2.visible && chip2_label.label == "Worktree: %s-alpha".printf (main_folder)
                                                   && chip2.has_css_class ("sg-wt-chip-orange"));
            assert (((Gtk.Label) b2.get_object ("standard_repo_switcher_label")).label == main_folder);
            assert (((Gtk.Label) b2.get_object ("standard_worktree_switcher_label")).label == "develop in %s-alpha".printf (main_folder));

            // Ctrl+Enter opens the main worktree in a second window; this one stays.
            var btn2 = b2.get_object ("standard_worktree_switcher_btn") as Gtk.MenuButton;
            btn2.popover.autohide = false;
            assert (((Gtk.Widget) win).activate_action ("repo.worktree_switcher", null));
            var pop2 = btn2.popover;
            wait_window_cond ("switcher open in new view", () => pop2.visible);
            var filter2 = find_child_of_type<Gtk.SearchEntry> (pop2.child);
            press_return (filter2, true);
            Gtk.Window? second = null;
            wait_window_cond ("second window", () => {
                var tops = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < tops.get_n_items (); i++) {
                    var w = (Gtk.Window) tops.get_item (i);
                    if (w != win && shown_worktree (w) == main_path) {
                        second = w;
                        return true;
                    }
                }
                return false;
            }, 10000000);
            assert (shown_worktree (win) == alpha && view2 == View.for_window (win));
            forget_extra_worktrees (view2.context.services);
            second.close ();
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("worktree switcher test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    /* Log and Working Tree windows: the switcher opens from the status chip, also with one worktree. */
    private static void test_worktree_switcher_classic_chip () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var b = View.builder_of (win);
            var chip = b.get_object ("chrome_worktree_chip") as Gtk.MenuButton;
            wait_window_cond ("worktrees loaded", () => view.context.session.worktrees.loaded);
            assert (chip != null && !chip.visible);
            chip.popover.autohide = false;      // headless Weston has no seat for the grab
            assert (win.title.has_suffix (" - NoGit (Log)"));
            assert (((Gtk.Widget) win).activate_action ("repo.worktree_switcher", null));
            wait_window_cond ("chip popover open", () => chip.visible && chip.popover.visible);
            var list = find_child_of_type<Gtk.ListBox> (chip.popover.child);
            assert (list != null && listbox_rows (list) == 1);
            chip.popover.popdown ();
            wait_window_cond ("chip hides again", () => !chip.visible);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("classic worktree chip test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    /* Task 7: checking out a branch that another worktree has offers that worktree instead. */
    private static void test_checkout_handoff () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var win = Navigator.build_window ("standard_history", app);
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var session = view.context.session;
            var services = view.context.services;
            var settings = services.settings;
            settings.reset_suppressed_confirmations ();
            forget_extra_worktrees (services);
            bool reloaded = false;
            session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); reloaded = true; });
            wait_window_cond ("worktrees loaded", () => reloaded && session.worktrees.summaries.get_n_items () == 1);
            string main_path = session.info.work_tree.get_path ();
            string main_folder = GLib.Path.get_basename (main_path);
            string head_branch = session.head.branch;
            string beta = GLib.Path.build_filename (GLib.Path.get_dirname (main_path), main_folder + "-beta");

            NoGit.Services.OpOutcome? added = null;
            session.operations.worktree_add.begin (
                new NoGit.Git.WorktreeAddRequest.existing_branch (File.new_for_path (beta), "develop"), null, "teal", false,
                (o, r) => { added = session.operations.worktree_add.end (r); });
            wait_window_cond ("worktree added", () => added != null && session.worktrees.find_by_branch ("develop") != null);
            assert (added.ok);
            var plan = NoGit.ViewModels.BranchCommands.plan_handoff (session, "develop");
            assert (plan != null && !plan.folder_missing && plan.tip != null);
            assert (NoGit.ViewModels.BranchCommands.plan_handoff (session, head_branch) == null);

            // The dialog: Cancel / Check Out Detached Here / Open in New Window / Switch to <folder>, with the check.
            int asked = 0;
            string[] seen = {};
            string? seen_option = null;
            string seen_body = "";
            int answer = 0;
            bool tick = false;
            Confirm.set_choose_option_test_handler ((title, body, buttons, def, cancel, option, ref opt) => {
                asked++;
                seen = buttons;
                seen_option = option;
                assert (title == "Branch Open in Another Worktree");
                assert (def == buttons.length - 1 && cancel == 0);
                seen_body = body;
                opt = tick;
                return answer;
            });
            var w = (Gtk.Widget) win;

            // Cancel (a branch-row double-click runs the same action): nothing changes.
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("develop"));
            wait_window_cond ("asked", () => asked == 1);
            assert (seen.length == 4 && seen[0] == "Cancel" && seen[1] == "Check Out Detached Here"
                    && seen[2] == "Open in New Window" && seen[3] == "Switch to %s-beta".printf (main_folder));
            assert (seen_option == "Always switch without asking");
            assert (seen_body.contains ("'develop'") && seen_body.contains (main_folder + "-beta"));
            drain_window (win, 1500, 1600);
            assert (shown_worktree (win) == main_path && session.head.branch == head_branch);

            // Open in New Window: a second window on the other worktree; this one stays.
            answer = 2;
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("develop"));
            Gtk.Window? second = null;
            wait_window_cond ("second window", () => {
                var tops = Gtk.Window.get_toplevels ();
                for (uint i = 0; i < tops.get_n_items (); i++) {
                    var t = (Gtk.Window) tops.get_item (i);
                    if (t != win && shown_worktree (t) == beta) {
                        second = t;
                        return true;
                    }
                }
                return false;
            }, 10000000);
            assert (asked == 2 && shown_worktree (win) == main_path);
            second.close ();
            drain_window (win, 1500, 1600);

            // A commit's Check Out… on the tip of a branch open elsewhere offers the handoff too.
            bool only_develop = true;
            foreach (var r in session.refs) {
                if (r.kind == NoGit.Core.RefKind.LOCAL_BRANCH && !r.is_head && r.short_name != "develop"
                    && NoGit.Core.Oid.equal (r.peeled, plan.tip)) {
                    only_develop = false;
                }
            }
            if (only_develop) {
                answer = 0;
                w.activate_action_variant ("repo.checkout_commit", new GLib.Variant.string (plan.tip.hex));
                wait_window_cond ("commit handoff", () => asked == 3);
            }

            // Switch to <folder> with the check ticked: this window moves; the choice is remembered.
            int before = asked;
            answer = 3;
            tick = true;
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("develop"));
            wait_window_cond ("switched in place", () => shown_worktree (win) == beta, 10000000);
            assert (asked == before + 1);
            assert (settings.is_confirmation_suppressed (NoGit.ViewModels.WorktreeHandoffPlan.SUPPRESS_ID));
            drain_window (win, 1500, 1600);

            // Remembered: the main worktree's branch now switches back without asking.
            var view2 = View.for_window (win) as MainWindowView;
            wait_window_cond ("beta worktrees loaded", () => view2.context.session.worktrees.find_by_branch (head_branch) != null);
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string (head_branch));
            wait_window_cond ("switched back without asking", () => shown_worktree (win) == main_path, 10000000);
            assert (asked == before + 1);
            settings.reset_suppressed_confirmations ();
            tick = false;
            drain_window (win, 1500, 1600);

            // Asking again once reset; Switch without the check leaves it off.
            var view3 = View.for_window (win) as MainWindowView;
            wait_window_cond ("main worktrees loaded", () => view3.context.session.worktrees.find_by_branch ("develop") != null);
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("develop"));
            wait_window_cond ("switched to beta again", () => shown_worktree (win) == beta, 10000000);
            assert (asked == before + 2);
            assert (!settings.is_confirmation_suppressed (NoGit.ViewModels.WorktreeHandoffPlan.SUPPRESS_ID));
            drain_window (win, 1500, 1600);

            // Check Out Detached Here (in beta, which has no conflicts): the branch tip, detached.
            var view4 = View.for_window (win) as MainWindowView;
            var s4 = view4.context.session;
            wait_window_cond ("beta worktrees loaded again", () => s4.worktrees.find_by_branch (head_branch) != null);
            var main_plan = NoGit.ViewModels.BranchCommands.plan_handoff (s4, head_branch);
            assert (main_plan != null && main_plan.tip != null && main_plan.worktree.is_main);
            answer = 1;
            w.activate_action_variant ("repo.switch_branch", new GLib.Variant.string (head_branch));
            wait_window_cond ("detached", () => asked == before + 3 && s4.head != null && s4.head.detached
                                                && NoGit.Core.Oid.equal (s4.head.oid, main_plan.tip), 10000000);
            assert (shown_worktree (win) == beta);
            Confirm.set_choose_option_test_handler (null);
            drain_window (win, 1500, 1600);

            // A stale list: git refuses and the handoff comes from the error (the worktree is found again).
            var s3 = s4;
            var fake = (NoGit.Fixtures.FakeGitBackend) view4.context.services.raw_backend;
            string gamma = GLib.Path.build_filename (GLib.Path.get_dirname (main_path), main_folder + "-gamma");
            string free_branch = "";
            foreach (var r in s3.refs) {
                if (r.kind == NoGit.Core.RefKind.LOCAL_BRANCH && !r.is_head && s3.worktrees.find_by_branch (r.short_name) == null) {
                    free_branch = r.short_name;
                    break;
                }
            }
            assert (free_branch != "");
            fake.primary_state.worktrees.add (new NoGit.Core.WorktreeInfo (
                File.new_for_path (gamma), plan.tip, free_branch, false, false, false, false, null, false, null, main_folder + "-gamma"));
            int asked_err = 0;
            int alerts = 0;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => { alerts++; });
            Confirm.set_choose_option_test_handler ((title, body, buttons, def, cancel, option, ref opt) => {
                asked_err++;
                assert (body.contains (main_folder + "-gamma"));
                return 0;
            });
            ((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string (free_branch));
            wait_window_cond ("handoff from the error", () => asked_err == 1, 10000000);
            Confirm.set_choose_option_test_handler (null);
            drain_window (win, 1500, 1600);
            assert (alerts == 0);   // the handoff replaces git's alert
            OperationFeedback.set_test_hook (null);

            // No worktree to offer after all: git's error, as before.
            string? alert_title = null;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => { alert_title = title; });
            fake.fail_next (new NoGit.Core.GitError.CHECKED_OUT_ELSEWHERE ("Branch 'x' is checked out in another worktree (/elsewhere)."), "switch_to");
            string other_free = "";
            foreach (var r in s3.refs) {
                if (r.kind == NoGit.Core.RefKind.LOCAL_BRANCH && !r.is_head && r.short_name != free_branch
                    && s3.worktrees.find_by_branch (r.short_name) == null) {
                    other_free = r.short_name;
                    break;
                }
            }
            assert (other_free != "");
            ((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string (other_free));
            wait_window_cond ("error shown", () => alert_title != null, 10000000);
            OperationFeedback.set_test_hook (null);
            assert (alert_title == "Branch Open in Another Worktree");
            assert (s3.head.detached && shown_worktree (win) == beta);

            forget_extra_worktrees (view4.context.services);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("checkout handoff test failed: %s", e.message);
        } finally {
            Confirm.set_choose_option_test_handler (null);
            OperationFeedback.set_test_hook (null);
            sandbox.cleanup ();
        }
    }

    private static Gtk.Window? find_screen_window (string screen_id) {
        var tops = Gtk.Window.get_toplevels ();
        for (uint i = 0; i < tops.get_n_items (); i++) {
            var t = (Gtk.Window) tops.get_item (i);
            var v = View.for_window (t);
            if (v != null && v.screen_id == screen_id && t.visible) {
                return t;
            }
        }
        return null;
    }

    private static NoGit.Fixtures.FakeRepoState rw_state (NoGit.Fixtures.FakeGitBackend fake, string path) {
        NoGit.Core.RepoInfo? info = null;
        fake.open.begin (File.new_for_path (path), null, (o, r) => {
            try { info = fake.open.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("fake open", () => info != null);
        return fake.state_for (info);
    }

    private static void rw_dirty (NoGit.Fixtures.FakeGitBackend fake, string path, int n) {
        var st = rw_state (fake, path);
        for (int i = 0; i < n; i++) {
            st.worktree_files.set ("wip-%d.txt".printf (i), new GLib.Bytes ("x\n".data));
        }
        st.rebuild_status ();
    }

    private static void rw_add (NoGit.Services.RepositorySession session, string path, string branch) {
        NoGit.Services.OpOutcome? added = null;
        session.operations.worktree_add.begin (
            new NoGit.Git.WorktreeAddRequest.new_branch (File.new_for_path (path), branch), null, null, false,
            (o, r) => { added = session.operations.worktree_add.end (r); });
        wait_window_cond ("worktree added", () => added != null && session.worktrees.find_by_path (path) != null);
        assert (added.ok);
    }

    /* Opens the Remove Worktree dialog for `path` from `win` and waits until it has read the worktree. */
    private static Gtk.Window rw_open (Gtk.Window win, string path, out RemoveWorktreeDialogView view) {
        ((Gtk.Widget) win).activate_action_variant ("repo.remove_worktree", new GLib.Variant.string (path));
        Gtk.Window? dlg = null;
        wait_window_cond ("remove dialog", () => (dlg = find_screen_window ("remove_worktree_dialog")) != null);
        var v = View.for_window (dlg) as RemoveWorktreeDialogView;
        assert (v != null && v.view_model != null && v.view_model.target.path == path);
        wait_window_cond ("dialog loaded", () => v.view_model.loaded);
        drain_window (dlg, 600, 500);
        view = v;
        return dlg;
    }

    private static bool rw_has_ref (NoGit.Fixtures.FakeGitBackend fake, string full) {
        foreach (var r in fake.primary_state.refs) {
            if (r.full_name == full) {
                return true;
            }
        }
        return false;
    }

    /* Task 8: the Remove Worktree dialog in its cases, prune's list and the agent route. */
    private static void test_remove_worktree_dialog () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var win = Navigator.build_window ("standard_history", app);
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var session = view.context.session;
            var services = view.context.services;
            var fake = (NoGit.Fixtures.FakeGitBackend) services.raw_backend;
            forget_extra_worktrees (services);
            bool reloaded = false;
            session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); reloaded = true; });
            wait_window_cond ("worktrees loaded", () => reloaded && session.worktrees.summaries.get_n_items () == 1);
            string main_path = session.info.work_tree.get_path ();
            string base_dir = GLib.Path.get_dirname (main_path);
            string mf = GLib.Path.get_basename (main_path);
            RemoveWorktreeDialogView dv;
            // The shared demo's branches as they are: the remote delete below recomputes every
            // branch's ahead/behind, so they are put back at the end.
            var saved_refs = new Gee.ArrayList<NoGit.Core.Ref> ();
            saved_refs.add_all (fake.primary_state.refs);
            var saved_status = fake.primary_state.status;

            // Clean: plain Remove, the unpushed line, the branch kept.
            string p1 = GLib.Path.build_filename (base_dir, mf + "-rm1");
            rw_add (session, p1, "rm-one");
            var dlg = rw_open (win, p1, out dv);
            var b = View.builder_of (dlg);
            assert (((Gtk.Label) b.get_object ("rw_title_label")).label == "%s-rm1 · rm-one".printf (mf));
            var remove_btn = (Gtk.Button) b.get_object ("rw_remove_btn");
            assert (remove_btn.label == "Remove" && remove_btn.sensitive);
            assert (!((Gtk.Widget) b.get_object ("rw_changes_box")).visible);
            assert (((Gtk.Widget) b.get_object ("rw_unpushed_box")).visible);
            assert (((Gtk.Label) b.get_object ("rw_unpushed_icon")).label == "⚠");
            assert (!((Gtk.Widget) b.get_object ("rw_window_note")).visible);
            assert (!((Gtk.Widget) b.get_object ("rw_locked_label")).visible);
            assert (!((Gtk.Widget) b.get_object ("rw_delete_remote_check")).visible);
            var branch_check = (Gtk.CheckButton) b.get_object ("rw_delete_branch_check");
            assert (branch_check.visible && branch_check.label == "Also delete branch rm-one");
            branch_check.active = true;
            assert (dv.view_model.delete_branch && ((Gtk.Widget) b.get_object ("rw_branch_warning")).visible);
            branch_check.active = false;
            remove_btn.clicked ();
            wait_window_cond ("clean removed", () => find_screen_window ("remove_worktree_dialog") == null
                                                    && session.worktrees.find_by_path (p1) == null);
            assert (rw_has_ref (fake, "refs/heads/rm-one"));

            // Dirty: the files and count; Discard n Changes and Remove forces it.
            string p2 = GLib.Path.build_filename (base_dir, mf + "-rm2");
            rw_add (session, p2, "rm-two");
            rw_dirty (fake, p2, 3);
            dlg = rw_open (win, p2, out dv);
            b = View.builder_of (dlg);
            assert (((Gtk.Widget) b.get_object ("rw_changes_box")).visible);
            assert (((Gtk.Label) b.get_object ("rw_changes_label")).label == "3 uncommitted changes");
            int file_rows = 0;
            for (var c = ((Gtk.Widget) b.get_object ("rw_files_box")).get_first_child (); c != null; c = c.get_next_sibling ()) {
                file_rows++;
            }
            assert (file_rows == 3);
            remove_btn = (Gtk.Button) b.get_object ("rw_remove_btn");
            assert (remove_btn.label == "Discard 3 Changes and Remove");
            remove_btn.clicked ();
            wait_window_cond ("dirty removed", () => find_screen_window ("remove_worktree_dialog") == null
                                                    && session.worktrees.find_by_path (p2) == null);

            // Stash them first, then the branch (unmerged: asked, forced) and its remote branch, in order.
            string p3 = GLib.Path.build_filename (base_dir, mf + "-rm3");
            rw_add (session, p3, "rm-three");
            rw_dirty (fake, p3, 2);
            NoGit.Services.OpOutcome? c1 = null;
            NoGit.Services.OpOutcome? c2 = null;
            session.operations.set_config.begin ("branch.rm-three.remote", "origin", (o, r) => { c1 = session.operations.set_config.end (r); });
            wait_window_cond ("config 1", () => c1 != null);
            session.operations.set_config.begin ("branch.rm-three.merge", "refs/heads/rm-three", (o, r) => { c2 = session.operations.set_config.end (r); });
            wait_window_cond ("config 2", () => c2 != null && session.config.get_string ("branch.rm-three.merge") != null);
            var tip = session.head.oid;
            fake.primary_state.refs.add (new NoGit.Core.Ref ("refs/remotes/origin/rm-three", "origin/rm-three",
                                                             NoGit.Core.RefKind.REMOTE_BRANCH, tip, tip, false, null, null));
            dlg = rw_open (win, p3, out dv);
            b = View.builder_of (dlg);
            int stashes_before = fake.primary_state.stashes.size;
            ((Gtk.Button) b.get_object ("rw_stash_btn")).clicked ();
            wait_window_cond ("stashed", () => dv.view_model.change_count == 0 && !((Gtk.Widget) b.get_object ("rw_changes_box")).visible);
            assert (fake.primary_state.stashes.size == stashes_before + 1);
            remove_btn = (Gtk.Button) b.get_object ("rw_remove_btn");
            assert (remove_btn.label == "Remove");
            var remote_check = (Gtk.CheckButton) b.get_object ("rw_delete_remote_check");
            assert (remote_check.visible && !remote_check.sensitive);
            ((Gtk.CheckButton) b.get_object ("rw_delete_branch_check")).active = true;
            assert (remote_check.sensitive && remote_check.label == "Also delete origin/rm-three");
            remote_check.active = true;
            var steps = new Gee.ArrayList<string> ();
            var sig = session.operations.operation_finished.connect ((o) => { steps.add ("%s:%s".printf (o.title, o.ok ? "ok" : "fail")); });
            string? asked_title = null;
            Confirm.set_test_handler ((title, body, ok_label, opt_label, ref opt) => { asked_title = title; return true; });
            fake.fail_next (new NoGit.Core.GitError.NOT_FULLY_MERGED ("error: the branch 'rm-three' is not fully merged"), "delete_branch");
            remove_btn.clicked ();
            wait_window_cond ("rm3 removed", () => find_screen_window ("remove_worktree_dialog") == null
                                                  && !rw_has_ref (fake, "refs/remotes/origin/rm-three"), 10000000);
            Confirm.set_test_handler (null);
            session.operations.disconnect (sig);
            assert (asked_title == "Delete Unmerged Branch?");
            assert (string.joinv (",", steps.to_array ())
                    == "Removing worktree:ok,Deleting branch:fail,Deleting branch:ok,Deleting rm-three on origin:ok");
            assert (!rw_has_ref (fake, "refs/heads/rm-three"));

            // Locked: why, Unlock and Remove.
            string p4 = GLib.Path.build_filename (base_dir, mf + "-rm4");
            rw_add (session, p4, "rm-four");
            NoGit.Services.OpOutcome? lk = null;
            session.operations.worktree_lock.begin (p4, "on a USB disk", (o, r) => { lk = session.operations.worktree_lock.end (r); });
            wait_window_cond ("locked", () => lk != null && session.worktrees.find_by_path (p4) != null
                                              && session.worktrees.find_by_path (p4).is_locked);
            dlg = rw_open (win, p4, out dv);
            b = View.builder_of (dlg);
            var locked_label = (Gtk.Label) b.get_object ("rw_locked_label");
            assert (locked_label.visible && locked_label.label == "This worktree is locked: on a USB disk");
            remove_btn = (Gtk.Button) b.get_object ("rw_remove_btn");
            assert (remove_btn.label == "Unlock and Remove");
            remove_btn.clicked ();
            wait_window_cond ("locked removed", () => find_screen_window ("remove_worktree_dialog") == null
                                                     && session.worktrees.find_by_path (p4) == null);

            // The window's own worktree: it moves to main first, then the worktree goes.
            string p5 = GLib.Path.build_filename (base_dir, mf + "-rm5");
            rw_add (session, p5, "rm-five");
            bool moved = false;
            RepositorySwitch.request.begin (win, File.new_for_path (p5), false, (o, r) => { moved = RepositorySwitch.request.end (r); });
            wait_window_cond ("in rm5", () => moved && shown_worktree (win) == p5, 10000000);
            var v5 = View.for_window (win) as MainWindowView;
            wait_window_cond ("rm5 worktrees", () => v5.context.session.worktrees.find_by_path (p5) != null);
            drain_window (win, 1500, 1600);
            dlg = rw_open (win, p5, out dv);
            b = View.builder_of (dlg);
            var note = (Gtk.Label) b.get_object ("rw_window_note");
            assert (note.visible && note.label == "This window shows this worktree, so it switches to %s (main) first.".printf (mf));
            ((Gtk.Button) b.get_object ("rw_remove_btn")).clicked ();
            wait_window_cond ("own removed", () => find_screen_window ("remove_worktree_dialog") == null
                                                  && shown_worktree (win) == main_path, 10000000);
            var v6 = View.for_window (win) as MainWindowView;
            session = v6.context.session;
            wait_window_cond ("rm5 gone", () => session.worktrees.find_by_path (p5) == null, 10000000);
            drain_window (win, 1500, 1600);

            // Prune stale (n) lists what it forgets.
            string gone = GLib.Path.build_filename (base_dir, mf + "-gone");
            fake.primary_state.worktrees.add (new NoGit.Core.WorktreeInfo (
                File.new_for_path (gone), tip, "gone-b", false, false, false, false, null, true, "gitdir file points to non-existent location", mf + "-gone"));
            reloaded = false;
            session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); reloaded = true; });
            wait_window_cond ("stale listed", () => reloaded && session.worktrees.find_by_path (gone) != null);
            string? prune_title = null;
            string prune_body = "";
            Confirm.set_test_handler ((title, body, ok_label, opt_label, ref opt) => { prune_title = title; prune_body = body; return true; });
            ((Gtk.Widget) win).activate_action ("repo.prune_worktrees", null);
            wait_window_cond ("pruned", () => prune_title != null && session.worktrees.find_by_path (gone) == null, 10000000);
            Confirm.set_test_handler (null);
            assert (prune_title == "Prune 1 Stale Worktree?");
            assert (prune_body.contains (mf + "-gone") && prune_body.contains (gone));

            // An agent's worktree goes through its session's delete flow (Cancel here: nothing changes).
            // The session is only in memory: nothing is written to the data folder.
            string prev_root = services.settings.ai_worktree_root;
            services.settings.ai_worktree_root = "/nogit-test-agents";
            string ap = services.agents.planned_worktree_path (session.repo_key, "s9");
            rw_add (session, ap, "agent-s9");
            wait_window_cond ("agent row", () => session.worktrees.find_by_path (ap) != null && session.worktrees.find_by_path (ap).is_agent);
            var agent = new NoGit.Core.AgentSession ("s9");
            agent.title = "Fix the parser";
            agent.worktree_path = ap;
            agent.branch_name = "agent-s9";
            var store = services.agents.sessions_for (session.repo_key);
            store.insert (0, agent);
            string? agent_title = null;
            Confirm.set_choose_test_handler ((title, body, buttons, def, cancel) => { agent_title = title; return 0; });
            ((Gtk.Widget) win).activate_action_variant ("repo.remove_worktree", new GLib.Variant.string (ap));
            wait_window_cond ("agent flow", () => agent_title != null, 10000000);
            Confirm.set_choose_test_handler (null);
            assert (agent_title == "Delete session 'Fix the parser'?");
            drain_window (win, 600, 500);
            assert (find_screen_window ("remove_worktree_dialog") == null);
            assert (session.worktrees.find_by_path (ap) != null);
            uint pos;
            if (store.find (agent, out pos)) {
                store.remove (pos);
            }
            services.settings.ai_worktree_root = prev_root;

            forget_extra_worktrees (services);
            fake.primary_state.refs.clear ();
            fake.primary_state.refs.add_all (saved_refs);
            fake.primary_state.status = saved_status;
            bool refreshed = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); refreshed = true; });
            wait_window_cond ("demo refs restored", () => refreshed);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("remove worktree dialog test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            sandbox.cleanup ();
        }
    }

    private static void test_working_tree_bindings () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.working_tree_vm != null && view.journal_vm != null);
            var b = View.builder_of (win);
            var unstaged = b.get_object ("wt_files_list") as Gtk.ListView;
            var staged = b.get_object ("wt_staged_list") as Gtk.ListView;
            assert (count_listview_items (unstaged) == 6 && count_listview_items (staged) == 4);
            assert (((Gtk.Label) b.get_object ("wt_files_count_label")).get_label () == "6 Working Tree · 4 Staged");
            assert (selected_listview_index (unstaged) == 0);
            assert (selected_listview_index (staged) == -1);
            assert (((Gtk.Label) b.get_object ("chrome_status_counts_label")).get_label () == "10 changed files");
            assert (((Gtk.Label) b.get_object ("wt_journal_tracking_label")).get_label () == "+5 ahead · 1 incoming");
            assert (((Gtk.Label) b.get_object ("wt_changes_title_label")).get_label ()
                    == "Index vs. Working Tree — console/web/templates/propulsion.html");
            // Branches by category: Local Branches (open: docs/, feature/ open on the checked-out
            // branch, develop, release/), then "origin (5)", "Tags (5)" and "Stashes (2)". No HEAD or
            // Recyclable Commits rows: this window has no graph.
            assert (count_listview_items (b.get_object ("wt_branches_list") as Gtk.ListView) == 9);

            // Selecting a staged file moves the single selection and the diff.
            Widgets.select_listview_item (staged, 0);
            assert (view.working_tree_vm.selected != null && view.working_tree_vm.selected.staged);
            assert (selected_listview_index (unstaged) == -1);
            assert (view.changes_vm.title.has_prefix ("HEAD vs. Index — "));

            var canvas = b.get_object ("wt_journal_canvas") as Gtk.DrawingArea;
            assert (canvas.get_content_height () >= 180);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("working tree bindings test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    /* Stage 4.7: Standard window modes bound to their view models (demo data). */
    private static void collect_link_labels (Gtk.Widget w, Gee.List<Gtk.Label> out_list) {
        var lbl = w as Gtk.Label;
        if (lbl != null && lbl.has_css_class ("sg-link-label")) {
            out_list.add (lbl);
        }
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
            collect_link_labels (c, out_list);
        }
    }

    /* Center of the byte at `index` in a label's text, in widget coordinates. */
    private static void label_point_at (Gtk.Label lbl, int index, out double x, out double y) {
        int ox;
        int oy;
        lbl.get_layout_offsets (out ox, out oy);
        Pango.Rectangle r = lbl.get_layout ().index_to_pos (index);
        x = ox + (r.x + r.width / 2.0) / Pango.SCALE;
        y = oy + (r.y + r.height / 2.0) / Pango.SCALE;
    }

    private static void test_commit_header_links () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("standard_history", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.details_vm.has_commit && view.details_vm.parent_oids.size >= 1);
            var header = View.builder_of (win).get_object ("std_history_commit_header") as Gtk.Box;
            var labels = new Gee.ArrayList<Gtk.Label> ();
            collect_link_labels (header, labels);
            Gtk.Label? title = null;
            Gtk.Label? parents = null;
            foreach (var l in labels) {
                if (l.get_text ().has_prefix ("Commit ")) {
                    title = l;
                } else if (l.get_text ().has_prefix ("parent")) {
                    parents = l;
                }
            }
            assert (title != null && title.get_text () == "Commit " + view.details_vm.short_id);
            assert (parents != null);

            // Right-click hit test: the SHA is a commit link, the "parent" prefix is not.
            var parent = view.details_vm.parent_oids.get (0);
            int at = parents.get_text ().index_of (parent.short_hex ());
            assert (at > 0);
            double x;
            double y;
            label_point_at (parents, at + 1, out x, out y);
            string? uri = CommitHeader.link_uri_at (parents, x, y);
            assert (uri == "commit:" + parent.hex);
            label_point_at (parents, 0, out x, out y);
            assert (CommitHeader.link_uri_at (parents, x, y) == null);

            // Its menu copies the short or the full SHA.
            var menu = CommitHeader.menu_for (uri);
            assert (menu != null && menu.get_n_items () == 2);
            string? label0 = null;
            string? label1 = null;
            menu.get_item_attribute (0, "label", "s", out label0);
            menu.get_item_attribute (1, "label", "s", out label1);
            assert (label0 == "Copy SHA" && label1 == "Copy Full SHA");
            var t0 = menu.get_item_attribute_value (0, "target", GLib.VariantType.STRING);
            var t1 = menu.get_item_attribute_value (1, "target", GLib.VariantType.STRING);
            assert (t0.get_string () == parent.short_hex () && t1.get_string () == parent.hex);
            assert (CommitHeader.menu_for ("ref:refs/heads/develop") == null);

            assert (header.activate_action_variant ("commitheader.copy_text", new GLib.Variant.string (parent.hex)));
            string? copied = null;
            header.get_clipboard ().read_text_async.begin (null, (o, r) => {
                try {
                    copied = header.get_clipboard ().read_text_async.end (r);
                } catch (GLib.Error e) {
                    copied = "";
                }
            });
            int64 deadline = GLib.get_monotonic_time () + 3000000;
            while (copied == null && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
            }
            assert (copied == parent.hex);

            // The branch line is selectable text: Ctrl+C copies the selection.
            Gtk.Label? branch_line = null;
            for (var c = header.get_last_child (); c != null && branch_line == null; c = c.get_prev_sibling ()) {
                for (var l = c.get_first_child (); l != null; l = l.get_next_sibling ()) {
                    var lbl = l as Gtk.Label;
                    if (lbl != null && lbl.get_text ().has_prefix ("branch ")) {
                        branch_line = lbl;
                        break;
                    }
                }
            }
            assert (branch_line != null && branch_line.get_selectable ());
            string branch_name = branch_line.get_text ().substring ("branch ".length);
            branch_line.select_region ("branch ".length, -1);
            branch_line.copy_clipboard ();
            copied = null;
            header.get_clipboard ().read_text_async.begin (null, (o, r) => {
                try {
                    copied = header.get_clipboard ().read_text_async.end (r);
                } catch (GLib.Error e) {
                    copied = "";
                }
            });
            deadline = GLib.get_monotonic_time () + 3000000;
            while (copied == null && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
            }
            assert (copied == branch_name);

            // Following the link selects the parent in the graph.
            parents.activate_link (uri);
            drain_pending ();
            assert (view.graph_vm.selected_commit != null && NoGit.Core.Oid.equal (view.graph_vm.selected_commit.oid, parent));
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("commit header links test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_standard_window_bindings () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("standard_history", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.graph_vm != null && view.working_tree_vm != null);
            var b = View.builder_of (win);
            assert (((Gtk.Label) b.get_object ("standard_head_ahead_behind")).get_label () == "+5-1");
            assert (((Gtk.Label) b.get_object ("standard_status_label")).get_label () == "Ready · History mode");
            assert (win.get_title () == "features-odyssey - NoGit (History)");
            assert (((Gtk.Label) b.get_object ("standard_mode_local_files_badge")).get_label () == "10");
            assert (((Gtk.Label) b.get_object ("std_history_push_badge")).get_label () == "5");
            assert (((Gtk.Label) b.get_object ("standard_status_right_label")).get_label ()
                    .has_suffix ("HEAD 4e1167f1 · 5 ahead, 1 behind"));
            // History: the Branches panel, reflog, graph, files. The branches tree: HEAD, Local Branches
            // (open: docs/, feature/ open on the checked-out branch, release/, develop), origin, Tags,
            // Stashes, Recyclable Commits.
            assert (count_listview_items (b.get_object ("std_history_branches_list") as Gtk.ListView) == 11);
            assert (count_listview_items (b.get_object ("std_history_reflog_list") as Gtk.ListView) == 3);
            assert (view.graph_vm.row_count > 0 && view.details_vm.has_commit);
            var files = b.get_object ("std_history_files_list") as Gtk.ListView;
            assert (count_listview_items (files) == (int) view.files_vm.total_count && view.files_vm.total_count > 0);
            assert (((Gtk.Label) b.get_object ("std_history_changes_title_label")).get_label ().has_suffix ("(Modified)"));
            var hist_head_btn = b.get_object ("std_history_graph_head_btn") as Gtk.Button;
            assert (hist_head_btn != null && hist_head_btn.get_visible ());
            if (view.graph_vm.row_count > 1) {
                int non_head = (view.graph_vm.head_row () == view.graph_vm.row_count - 1) ? 0 : view.graph_vm.row_count - 1;
                view.graph_vm.selected_index = non_head;
                assert (view.graph_vm.selected_index != view.graph_vm.head_row ());
                hist_head_btn.clicked ();
                assert (view.graph_vm.selected_index == view.graph_vm.head_row ());
                drain_pending ();
            }
            var hist_wrap = b.get_object ("std_history_diff_word_wrap") as Gtk.ToggleButton;
            var hist_left = b.get_object ("std_history_diff_left") as Gtk.TextView;
            assert (hist_wrap != null && hist_left != null && !hist_wrap.get_active ());
            hist_wrap.set_active (true);
            drain_pending ();
            assert (hist_left.get_wrap_mode () == Gtk.WrapMode.WORD_CHAR);
            hist_wrap.set_active (false);
            drain_pending ();
            var hist_mod = b.get_object ("std_history_files_filter_modified") as Gtk.ToggleButton;
            var hist_add = b.get_object ("std_history_files_filter_added") as Gtk.ToggleButton;
            var hist_rem = b.get_object ("std_history_files_filter_removed") as Gtk.ToggleButton;
            var hist_unt = b.get_object ("std_history_files_filter_untracked") as Gtk.ToggleButton;
            assert (hist_mod != null && hist_add != null && hist_rem != null && hist_unt != null);
            int total_hist_files = (int) view.files_vm.total_count;
            assert (count_listview_items (files) == total_hist_files);
            hist_mod.set_active (false);
            hist_add.set_active (false);
            hist_rem.set_active (false);
            hist_unt.set_active (false);
            drain_pending ();
            assert (count_listview_items (files) == 0);
            hist_mod.set_active (true);
            hist_add.set_active (true);
            hist_rem.set_active (true);
            hist_unt.set_active (true);
            drain_pending ();
            assert (count_listview_items (files) == total_hist_files);
            // Local Files: directories, lists, counts, commit branch.
            assert (count_listbox_rows (b.get_object ("std_local_dirs_list") as Gtk.ListBox) == 5);
            assert (count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView) == 6);
            assert (count_listview_items (b.get_object ("std_local_staged_list") as Gtk.ListView) == 4);
            assert (((Gtk.Label) b.get_object ("std_local_files_count_label")).get_label () == "6 Working Tree · 4 Staged");
            var std_regex = b.get_object ("std_local_files_regex_btn") as Gtk.ToggleButton;
            var std_mod = b.get_object ("std_local_files_filter_modified") as Gtk.ToggleButton;
            var std_file_filter = b.get_object ("std_local_file_filter_entry") as Gtk.SearchEntry;
            var std_hidden_lbl = b.get_object ("std_local_files_hidden_label") as Gtk.Label;
            assert (std_regex != null && std_mod != null && std_file_filter != null);
            assert (std_hidden_lbl != null && !std_hidden_lbl.get_visible ());
            std_mod.set_active (false);
            drain_pending ();
            assert (!view.working_tree_vm.show_modified);
            int without_mod = count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView);
            assert (without_mod < 6);
            std_mod.set_active (true);
            drain_pending ();
            assert (view.working_tree_vm.show_modified);
            assert (count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView) == 6);
            std_regex.set_active (true);
            std_file_filter.set_text ("^[^/]+$");
            std_file_filter.search_changed ();
            drain_pending ();
            assert (view.working_tree_vm.regex_filter);
            int root_only = count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView);
            assert (root_only > 0 && root_only < 6);
            assert (!view.working_tree_vm.filter_regex_invalid && !std_file_filter.has_css_class ("error"));
            // A pattern still being typed does not compile: the entry shows the error style until it
            // does (the plain-text fallback itself is covered in test_viewmodels).
            std_file_filter.set_text ("propulsion[");
            std_file_filter.search_changed ();
            drain_pending ();
            assert (view.working_tree_vm.filter_regex_invalid);
            assert (std_file_filter.has_css_class ("error"));
            std_file_filter.set_text ("propulsion");
            std_file_filter.search_changed ();
            drain_pending ();
            assert (!view.working_tree_vm.filter_regex_invalid && !std_file_filter.has_css_class ("error"));
            assert (count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView) == 1);
            std_file_filter.set_text ("");
            std_file_filter.search_changed ();
            std_regex.set_active (false);
            drain_pending ();
            assert (count_listview_items (b.get_object ("std_local_files_list") as Gtk.ListView) == 6);
            var std_local_wrap = b.get_object ("std_local_diff_word_wrap") as Gtk.ToggleButton;
            var std_local_left = b.get_object ("std_local_diff_left") as Gtk.TextView;
            assert (std_local_wrap != null && std_local_left != null && !std_local_wrap.get_active ());
            std_local_wrap.set_active (true);
            drain_pending ();
            assert (std_local_left.get_wrap_mode () == Gtk.WrapMode.WORD_CHAR);
            std_local_wrap.set_active (false);
            drain_pending ();
            // view.word_wrap (the shortcut) reaches both Changes panels, not only History's.
            var std_hist_wrap = b.get_object ("std_history_diff_word_wrap") as Gtk.ToggleButton;
            assert (std_hist_wrap != null && !std_hist_wrap.get_active () && !std_local_wrap.get_active ());
            view.view_actions.activate_action ("word_wrap", null);
            drain_pending ();
            assert (std_hist_wrap.get_active () && std_local_wrap.get_active ());
            assert (std_local_left.get_wrap_mode () == Gtk.WrapMode.WORD_CHAR);
            view.view_actions.activate_action ("word_wrap", null);
            drain_pending ();
            assert (!std_hist_wrap.get_active () && !std_local_wrap.get_active ());
            assert (((Gtk.Label) b.get_object ("std_local_commit_branch_label")).get_label ()
                    == "feature/2284-keyboard-command-shortcuts");
            var j_branch = b.get_object ("std_local_journal_branch_label") as Gtk.Label;
            var j_track = b.get_object ("std_local_journal_tracking_label") as Gtk.Label;
            assert (j_branch != null && j_branch.get_label () != "");
            assert (j_track != null && j_track.get_visible () && j_track.get_label () == "+5 ahead · 1 incoming");
            // Selecting a directory narrows the lists.
            var dirs = b.get_object ("std_local_dirs_list") as Gtk.ListBox;
            Widgets.select_row (dirs, 4);   // sim
            assert (view.working_tree_vm.directory == "sim");
            assert (((Gtk.Label) b.get_object ("std_local_files_count_label")).get_label () == "2 Working Tree · 0 Staged");
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("standard window bindings test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    /* Stage 4.8: tool windows open from the main windows for the selected file. */
    private static void test_tool_windows_open_for_selection () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var log = Navigator.build_window ("log_window", app);
            drain_window (log, 1500, 1600);
            var log_view = View.for_window (log) as MainWindowView;
            assert (log_view.files_vm.selected != null && log_view.files_vm.commit_oid != null);
            // Stage 4.9: title and status bar from the view models.
            var lb = View.builder_of (log);
            assert (log.get_title () == "features-odyssey - NoGit (Log)");
            assert (((Gtk.Label) lb.get_object ("chrome_status_activity_label")).get_label () == "Ready");
            assert (((Gtk.Label) lb.get_object ("chrome_status_counts_label")).get_label ()
                    == "%u files".printf (log_view.files_vm.total_count));
            assert (((Gtk.Label) lb.get_object ("chrome_status_right_label")).get_label ()
                    == "features-odyssey · %d commits shown".printf (log_view.graph_vm.commit_count));
            Gtk.Window? opened = null;
            View.set_open_window_hook (log, (child) => { opened = child; });
            log.activate_action ("repo.blame", null);
            assert (opened != null);
            var blame = View.for_window (opened) as BlameView;
            assert (blame != null && blame.view_model.target.path == log_view.files_vm.selected.path);
            assert (NoGit.Core.Oid.equal (blame.view_model.target.commit, log_view.files_vm.commit_oid));
            drain_window (opened);
            assert (blame.view_model.lines.get_n_items () > 0);
            opened.close ();
            // The Index Editor works on the working tree even when opened from a commit's file.
            opened = null;
            log.activate_action ("repo.index_editor", null);
            var index = View.for_window (opened) as IndexEditorView;
            assert (index != null && index.view_model.target.commit == null);
            opened.close ();
            View.set_open_window_hook (log, null);
            log.close ();
            drain_pending ();

            var wt = Navigator.build_window ("working_tree_window", app);
            drain_window (wt, 1500, 1600);
            var wt_view = View.for_window (wt) as MainWindowView;
            assert (wt.get_title () == "features-odyssey - NoGit (Working Tree)");
            opened = null;
            View.set_open_window_hook (wt, (child) => { opened = child; });
            wt.activate_action ("repo.compare", null);
            var compare = View.for_window (opened) as CompareEditorView;
            assert (compare != null && compare.view_model.target.path == wt_view.working_tree_vm.selected.path);
            drain_window (opened);
            assert (compare.view_model.summary_text.has_suffix (")"));
            var title = View.builder_of (opened).get_object ("compare_title_label") as Gtk.Label;
            // Tool titles name the file and the repository (Stage 11.5).
            assert (title.get_label () == "Compare — propulsion.html — features-odyssey");
            opened.close ();
            opened = null;
            wt.activate_action ("repo.scoped_log", null);
            var scoped = View.for_window (opened) as ScopedLogView;
            assert (scoped != null && scoped.graph_vm.scope_path == wt_view.working_tree_vm.selected.path);
            opened.close ();
            View.set_open_window_hook (wt, null);
            wt.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("tool windows test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_operation_feedback_confirm_and_action_state () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();

        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (session == null || session.status == null || session.is_refreshing) {
            ctx.iteration (true);
        }

        Gtk.Window win;
        Gtk.Window second_win;
        try {
            var vctx1 = new ViewContext (services, session, false);
            win = Navigator.get_default ().build_window_for ("working_tree_window", null, vctx1);
            var vctx2 = new ViewContext (services, session, false);
            second_win = Navigator.get_default ().build_window_for ("log_window", null, vctx2);
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        var view = View.for_window (win) as MainWindowView;
        assert (view != null);
        assert (session.operations != null);

        // ActionState binds a boolean property and disables while operations are busy.
        var flag_vm = new TestActionFlagVm ();
        var act = new GLib.SimpleAction ("test_stage", null);
        ActionState.bind_enabled (act, flag_vm, "allowed", session.operations);
        assert (act.get_enabled ());
        flag_vm.allowed = false;
        assert (!act.get_enabled ());
        flag_vm.allowed = true;
        assert (act.get_enabled ());

        // OperationFeedback fires once per failure even with two windows attached to the session.
        int alerts = 0;
        string? seen_title = null;
        string? seen_details = null;
        OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
            alerts++;
            seen_title = title;
            seen_details = details;
        });

        fake.set_delay ("refresh_index", 30);
        fake.fail_next (new NoGit.Core.GitError.INDEX_LOCKED ("fatal: Unable to create 'index.lock': File exists."), "refresh_index");
        bool saw_disabled_while_busy = false;
        bool done = false;
        session.operations.refresh_index.begin ((o, r) => {
            var outcome = session.operations.refresh_index.end (r);
            assert (outcome.failed);
            done = true;
        });
        while (!done) {
            if (session.operations.busy && !act.get_enabled ()) {
                saw_disabled_while_busy = true;
            }
            ctx.iteration (true);
        }
        OperationFeedback.set_test_hook (null);
        assert (alerts == 1);
        assert (seen_title == "Refreshing index Failed");
        assert ("index.lock" in seen_details);
        assert (saw_disabled_while_busy);
        assert (act.get_enabled ());

        // Confirm.ask + ask_with_option work cleanly via test handler.
        Confirm.set_test_handler ((title, body, destructive_label, option_label, ref opt) => {
            if (option_label != null) {
                opt = true;
            }
            return destructive_label == "Discard";
        });
        bool c1 = false;
        ConfirmResult? c2 = null;
        bool c1_done = false;
        bool c2_done = false;
        Confirm.ask.begin (win, "Discard?", "a.txt", "Discard", "Cancel", (o, r) => {
            c1 = Confirm.ask.end (r);
            c1_done = true;
        });
        Confirm.ask_with_option.begin (win, "Discard?", "a.txt", "Also staged", false, "Discard", "Cancel", true, (o, r) => {
            c2 = Confirm.ask_with_option.end (r);
            c2_done = true;
        });
        while (!(c1_done && c2_done)) {
            ctx.iteration (true);
        }
        Confirm.set_test_handler (null);
        assert (c1);
        assert (c2 != null && c2.confirmed && c2.option_checked);

        fake.set_delay ("refresh_index", 0);
        second_win.destroy ();
        win.destroy ();
        services.shutdown ();
        drain_pending ();
    }


    /* Review fixes: the real option dialog reports its check box; alerts reach the right window. */
    private static void test_confirm_dialog_and_feedback_routing () {
        var ctx = GLib.MainContext.default ();
        // The real dialog (no test handler).
        ConfirmResult? res = null;
        Confirm.ask_with_option.begin (null, "Discard changes?", "2 files", "Also discard staged changes", false,
                                       "Discard", "Cancel", true, (o, r) => { res = Confirm.ask_with_option.end (r); });
        drain_pending ();
        Gtk.Window? dlg = null;
        var tops = Gtk.Window.get_toplevels ();
        for (uint i = 0; i < tops.get_n_items (); i++) {
            var w = (Gtk.Window) tops.get_item (i);
            if (w.get_title () == "Discard changes?") {
                dlg = w;
            }
        }
        assert (dlg != null);
        ((Gtk.CheckButton) find_widget (dlg, typeof (Gtk.CheckButton), null)).set_active (true);
        ((Gtk.Button) find_widget (dlg, typeof (Gtk.Button), "Discard")).clicked ();
        while (res == null) {
            ctx.iteration (true);
        }
        assert (res.confirmed && res.option_checked);

        // Two repositories, the other one's window active: repository A's failure still alerts once.
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        NoGit.Services.RepositorySession? a = null;
        NoGit.Services.RepositorySession? b = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { a = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        services.open_repository.begin (File.new_for_path ("/demo/odyssey"), null, (o, r) => {
            try { b = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (a == null || b == null || a.is_refreshing || b.is_refreshing) {
            ctx.iteration (true);
        }
        assert (a.operations != b.operations);
        var app = make_test_app ();
        Gtk.Window win_a;
        Gtk.Window win_b;
        try {
            win_a = Navigator.get_default ().build_window_for ("working_tree_window", app, new ViewContext (services, a, false));
            win_b = Navigator.get_default ().build_window_for ("working_tree_window", app, new ViewContext (services, b, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        win_b.present ();
        drain_window (win_b);
        int alerts = 0;
        OperationFeedback.set_test_hook ((outcome, title, summary, details) => { alerts++; });
        fake.fail_next (new NoGit.Core.GitError.FAILED ("boom"), "refresh_index");
        bool done = false;
        a.operations.refresh_index.begin ((o, r) => { a.operations.refresh_index.end (r); done = true; });
        while (!done) {
            ctx.iteration (true);
        }
        OperationFeedback.set_test_hook (null);
        assert (alerts == 1);
        win_a.destroy ();
        win_b.destroy ();
        services.shutdown ();
        drain_pending ();
    }


    /* Review fix (5.2): a refresh that replaces the rows keeps the selection (no reset, no diff reload). */
    private static void test_status_lists_keep_selection_across_refresh () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();
        NoGit.Services.RepositorySession? s = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { s = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (s == null || s.status == null || s.is_refreshing) {
            ctx.iteration (true);
        }
        var vm = new NoGit.ViewModels.WorkingTreeViewModel (s);
        var changes = new NoGit.ViewModels.ChangesPanelViewModel (s, settings);
        var unstaged = new Gtk.ListView (null, null);
        var staged = new Gtk.ListView (null, null);
        StatusLists.bind (unstaged, staged, null, vm, changes);
        var target = (NoGit.ViewModels.WorkingFileRow) vm.unstaged.get_item (2);
        var sel = new Gee.ArrayList<NoGit.ViewModels.WorkingFileRow> ();
        sel.add (target);
        vm.select_rows (sel, target);
        string kept = target.path;
        var other = (NoGit.ViewModels.WorkingFileRow) vm.unstaged.get_item (0);
        int empty_selections = 0;
        vm.notify["selected"].connect (() => {
            if (vm.selected == null) {
                empty_selections++;
            }
        });
        var paths = new Gee.ArrayList<string> ();
        paths.add (other.path);
        bool done = false;
        s.operations.stage.begin (paths, (o, r) => { s.operations.stage.end (r); done = true; });
        while (!done) {
            ctx.iteration (true);
        }
        drain_pending ();
        assert (empty_selections == 0);
        assert (vm.selected != null && vm.selected.path == kept);
        assert (unstaged.get_model ().get_selection ().get_size () == 1);
        assert (changes.file_path == kept);
        vm.dispose_vm ();
        changes.dispose_vm ();
        services.shutdown ();
    }


    /* Selecting several files shows no diff; going back to one file shows its diff again. */
    private static void test_status_lists_multi_select_shows_no_diff () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();
        NoGit.Services.RepositorySession? s = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { s = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (s == null || s.status == null || s.is_refreshing) {
            ctx.iteration (true);
        }
        var vm = new NoGit.ViewModels.WorkingTreeViewModel (s);
        var changes = new NoGit.ViewModels.ChangesPanelViewModel (s, settings);
        var unstaged = new Gtk.ListView (null, null);
        var staged = new Gtk.ListView (null, null);
        StatusLists.bind (unstaged, staged, null, vm, changes);
        var a = (NoGit.ViewModels.WorkingFileRow) vm.unstaged.get_item (0);

        // Select all in the unstaged list, as Ctrl+A does.
        unstaged.get_model ().select_all ();
        drain_pending ();
        assert (vm.selection.size == vm.unstaged.get_n_items ());
        assert (!changes.has_file && changes.rows.size == 0);
        assert (staged.get_model ().get_selection ().is_empty ());

        unstaged.get_model ().select_item (0, true);
        drain_pending ();
        assert (vm.selection.size == 1 && changes.file_path == a.path);
        vm.dispose_vm ();
        changes.dispose_vm ();
        services.shutdown ();
    }

    /* The Log window's Files list selects several files; the Changes panel then shows none. */
    private static void test_log_files_multi_select () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.graph_vm != null && view.files_vm != null && view.history_changes_vm != null);
            var files = view.files_vm;
            var changes = view.history_changes_vm;
            var list = View.builder_of (win).get_object ("log_files_list") as Gtk.ListView;
            assert (list != null && list.get_model () is Gtk.MultiSelection);
            var sel = list.get_model ();

            // The working tree row lists every changed file of the demo repository.
            view.graph_vm.selected_index = 0;
            wait_window_cond ("working tree files", () => files.is_working_tree && files.files.get_n_items () >= 2);
            drain_pending ();
            var first = (NoGit.ViewModels.FileRow) files.files.get_item (0);
            var second = (NoGit.ViewModels.FileRow) files.files.get_item (1);
            assert (files.selected == first && sel.is_selected (0) && !files.multi_selected);
            assert (changes.has_file);

            // Ctrl+click on the second file: both stay selected, the diff goes blank.
            sel.select_item (1, false);
            drain_pending ();
            assert (sel.is_selected (0) && sel.is_selected (1));
            assert (files.multi_selected && files.selected == first);
            assert (!changes.has_file);

            // Ctrl+click on the focused file again: the other one becomes the focused file.
            sel.unselect_item (0);
            drain_pending ();
            assert (!files.multi_selected && files.selected == second && changes.has_file);
            assert (changes.file_path == second.path);

            // Reloading the rows (a filter change) returns to one focused file.
            sel.select_all ();
            drain_pending ();
            assert (files.multi_selected);

            // Right-click: the Working Tree's file menu, run on these files by the list's own actions.
            var wt = list.get_data<NoGit.ViewModels.WorkingTreeViewModel> ("nogit-files-wt");
            var group = list.get_data<GLib.SimpleActionGroup> ("nogit-files-actions");
            assert (wt != null && group != null);
            var menu = new GLib.Menu ();
            CommitPanels.populate_files_menu (menu, files, wt, group, true);
            // Select all covers the list it is in (the working-tree files), as in the Working Tree window.
            assert (wt.selected_rows ().size == (int) sel.get_n_items ());
            assert (sel.get_n_items () > 0 && sel.get_n_items () < files.files.get_n_items ());
            foreach (unowned string act in new string[] {
                "files.stage", "files.unstage", "files.discard", "files.delete_files", "files.copy_name",
                "files.copy_path", "repo.commit"
            }) {
                assert (menu_has_action (menu, act));
            }
            assert (group.lookup_action ("stage") != null && group.lookup_action ("open_commit_file") != null);
            files.filter_text = second.name;
            drain_pending ();
            assert (!files.multi_selected && files.selected != null && files.selected.path == second.path);
            assert ((uint) sel.get_selection ().get_size () == 1);
            files.filter_text = "";

            // A commit's files: the same menu; open and copy act on their paths, the rest is greyed.
            view.graph_vm.selected_index = view.graph_vm.head_row ();
            wait_window_cond ("commit files", () => !files.is_working_tree && files.files.get_n_items () > 0);
            drain_pending ();
            menu.remove_all ();
            CommitPanels.populate_files_menu (menu, files, wt, group, true);
            assert (menu_has_action (menu, "files.open_commit_file") && menu_has_action (menu, "files.copy_commit_name"));
            assert (menu_has_action (menu, "repo.compare") && menu_has_action (menu, "files.files_menu_disabled"));
            assert (!menu_has_action (menu, "files.stage") && !menu_has_action (menu, "files.discard"));
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("log files multi-select: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    /* Review fixes (5.3): moving to a change clears an old selection; hunk commands exist as view.* actions. */
    private static void test_diff_navigation_clears_selection_and_hunk_actions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as MainWindowView;
            var changes = view.changes_vm;
            var ctx = GLib.MainContext.default ();
            int64 end = GLib.get_monotonic_time () + 3000 * 1000;
            while ((changes.busy || changes.blocks.size < 2) && GLib.get_monotonic_time () < end) {
                ctx.iteration (false);
            }
            assert (changes.blocks.size >= 2);
            foreach (unowned string name in new string[] { "stage_hunk", "unstage_hunk", "revert_hunk" }) {
                assert (view.view_actions.lookup_action (name) != null);
            }
            assert (view.view_actions.get_action_enabled ("stage_hunk") == changes.can_stage_hunk);
            var left = View.builder_of (win).get_object ("wt_diff_left") as Gtk.TextView;
            var buf = left.get_buffer ();
            Gtk.TextIter a;
            Gtk.TextIter b;
            buf.get_iter_at_line (out a, 0);
            buf.get_iter_at_line (out b, 2);
            buf.select_range (a, b);
            assert (buf.get_has_selection ());
            changes.next_change ();
            assert (!buf.get_has_selection ());
            Gtk.TextIter cursor;
            buf.get_iter_at_mark (out cursor, buf.get_insert ());
            assert (cursor.get_line () == changes.blocks.get (changes.current_block).first_row);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("diff navigation test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_working_tree_actions_menus_double_click_and_stage_dialog () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();

        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (session == null || session.status == null || session.is_refreshing) {
            ctx.iteration (true);
        }

        Gtk.Window wt_win;
        Gtk.Window log_win;
        Gtk.Window std_win;
        try {
            wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null,
                new ViewContext (services, session, false));
            log_win = Navigator.get_default ().build_window_for ("log_window", null,
                new ViewContext (services, session, false));
            std_win = Navigator.get_default ().build_window_for ("standard_local_files", null,
                new ViewContext (services, session, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }

        var wt_view = View.for_window (wt_win) as MainWindowView;
        var wt_b = View.builder_of (wt_win);
        var unstaged = wt_b.get_object ("wt_files_list") as Gtk.ListView;
        var staged = wt_b.get_object ("wt_staged_list") as Gtk.ListView;
        assert (unstaged.get_model () is Gtk.MultiSelection);
        assert (staged.get_model () is Gtk.MultiSelection);

        // The file menu is built for the selection; every action it names exists on the window.
        var wt_menu = new GLib.Menu ();
        var first_row = wt_view.working_tree_vm.unstaged.get_item (0) as NoGit.ViewModels.WorkingFileRow;
        var first_rows = new Gee.ArrayList<NoGit.ViewModels.WorkingFileRow> ();
        first_rows.add (first_row);
        wt_view.working_tree_vm.select_rows (first_rows, first_row);
        StatusLists.populate_files_menu (wt_menu, wt_view.working_tree_vm);
        foreach (unowned string act in new string[] {
            "repo.stage", "repo.unstage", "repo.discard", "repo.compare", "repo.scoped_log",
            "repo.copy_path", "repo.copy_name", "repo.copy_absolute_path", "repo.open_file",
            "repo.reveal_file", "repo.edit_file", "repo.rename_file", "repo.delete_files",
            "repo.stash_selection", "repo.commit"
        }) {
            assert (menu_has_action (wt_menu, act));
            assert (View.repo_actions_of (wt_win).lookup_action (act.substring (5)) != null);
        }
        foreach (unowned string act in new string[] {
            "remove_files", "ignore_files", "file_conflict_solver", "index_editor", "blame", "investigate"
        }) {
            assert (View.repo_actions_of (wt_win).lookup_action (act) != null);
        }

        // Log window has no working tree: stage/unstage/discard exist but are disabled, because the
        // classic toolbar buttons bind to them (greyed out, as before Phase 2).
        var log_actions = View.repo_actions_of (log_win);
        foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
            var act = log_actions.lookup_action (name);
            assert (act != null && !act.get_enabled ());
        }

        // Standard window gates stage/unstage/discard on page_local_files
        var std_actions = View.repo_actions_of (std_win);
        assert (((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());
        var std_stack = View.builder_of (std_win).get_object ("main_mode_stack") as Gtk.Stack;
        std_stack.set_visible_child_name ("page_history");
        assert (!((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());
        std_stack.set_visible_child_name ("page_local_files");
        assert (((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());

        // Double-click (activate) on unstaged row 0 stages propulsion.html
        assert (count_listview_items (unstaged) == 6 && count_listview_items (staged) == 4);
        unstaged.activate (0);
        while (session.operations.busy || wt_view.working_tree_vm.staged_count == 4) {
            ctx.iteration (true);
        }
        assert (count_listview_items (unstaged) == 5 && count_listview_items (staged) == 5);

        // StageDialogView binds to StageDialogViewModel and stages checked files
        Gtk.Window stage_win;
        try {
            stage_win = Navigator.get_default ().build_window_for ("stage_view", null,
                new ViewContext (services, session, false));
        } catch (GLib.Error e) {
            error ("build stage_view failed: %s", e.message);
        }
        var stage_view = View.for_window (stage_win) as StageDialogView;
        var sb = View.builder_of (stage_win);
        assert (stage_view != null && stage_view.view_model != null);
        var stage_list = sb.get_object ("stage_view_files_list") as Gtk.ListView;
        assert (count_listview_items (stage_list) == 5);
        var count_lbl = sb.get_object ("stage_view_count_label") as Gtk.Label;
        assert ("of 5 files selected" in count_lbl.get_label ());
        var stage_btn = sb.get_object ("stage_view_stage_btn") as Gtk.Button;
        assert (stage_btn.get_sensitive ());
        stage_btn.clicked ();
        while (session.operations.busy || wt_view.working_tree_vm.staged_count == 5) {
            ctx.iteration (true);
        }
        assert (wt_view.working_tree_vm.staged_count > 5);

        stage_win.destroy ();
        std_win.destroy ();
        log_win.destroy ();
        wt_win.destroy ();
        services.shutdown ();
        drain_pending ();
    }


    private static void test_diff_panes_hunk_buttons_selection_and_ribbon () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();

        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        while (session == null || session.status == null || session.is_refreshing) {
            ctx.iteration (true);
        }

        Gtk.Window wt_win;
        Gtk.Window std_win;
        try {
            wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null,
                new ViewContext (services, session, false));
            std_win = Navigator.get_default ().build_window_for ("standard_local_files", null,
                new ViewContext (services, session, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }

        var wt_view = View.for_window (wt_win) as MainWindowView;
        var wt_b = View.builder_of (wt_win);
        while (wt_view.changes_vm.busy || wt_view.changes_vm.blocks.size < 2) {
            ctx.iteration (true);
        }

        var h_stage = wt_b.get_object ("wt_hunk_stage_btn") as Gtk.Button;
        var h_unstage = wt_b.get_object ("wt_hunk_unstage_btn") as Gtk.Button;
        var h_discard = wt_b.get_object ("wt_hunk_discard_btn") as Gtk.Button;
        assert (h_stage != null && h_stage.get_sensitive ());
        assert (h_unstage != null && !h_unstage.get_sensitive ());
        assert (h_discard != null && h_discard.get_visible () && h_discard.get_sensitive ());

        // Shown like in the app (and closed at the end): windows that were never shown are not
        // released by GTK on destroy (), which the finalization check below would flag.
        std_win.present ();
        wt_win.present ();
        drain_pending ();
        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as MainWindowView;
        while (std_view.local_changes_vm.busy) {
            ctx.iteration (true);
        }
        var s_stage = std_b.get_object ("std_local_hunk_stage_btn") as Gtk.Button;
        var s_unstage = std_b.get_object ("std_local_hunk_unstage_btn") as Gtk.Button;
        var s_discard = std_b.get_object ("std_local_hunk_discard_btn") as Gtk.Button;
        assert (s_stage != null && s_stage.get_sensitive ());
        assert (s_unstage != null && !s_unstage.get_sensitive ());
        assert (s_discard != null && s_discard.get_sensitive ());

        // Select text on block 0 in wt_diff_left -> DiffPanes.selected_rows () maps to row range -> >> Stage stages only block 0
        var left = wt_b.get_object ("wt_diff_left") as Gtk.TextView;
        var dp = DiffPanes.of (left);
        assert (dp != null);
        int orig_blocks = wt_view.changes_vm.blocks.size;
        var b0 = wt_view.changes_vm.blocks.get (0);
        Gtk.TextIter s_it, e_it;
        left.get_buffer ().get_iter_at_line (out s_it, b0.first_row);
        left.get_buffer ().get_iter_at_line (out e_it, b0.last_row);
        e_it.forward_to_line_end ();
        left.get_buffer ().select_range (s_it, e_it);
        int sel_f, sel_l;
        assert (dp.selected_rows (out sel_f, out sel_l));
        assert (sel_f == b0.first_row && sel_l == b0.last_row);

        h_stage.clicked ();
        while (session.operations.busy || wt_view.changes_vm.busy || wt_view.changes_vm.blocks.size == orig_blocks) {
            ctx.iteration (true);
        }
        assert (wt_view.changes_vm.blocks.size == orig_blocks - 1);
        assert (wt_view.working_tree_vm.staged_count == 5);

        // Unified mode selection mapping works too
        wt_view.changes_vm.unified = true;
        drain_pending ();
        var ub0 = wt_view.changes_vm.blocks.get (0);
        // Find a diff line in unified buffer (skip line 0 '@@ ...')
        left.get_buffer ().get_iter_at_line (out s_it, ub0.first_row + 1);
        e_it = s_it;
        e_it.forward_to_line_end ();
        left.get_buffer ().select_range (s_it, e_it);
        assert (dp.selected_rows (out sel_f, out sel_l));
        left.get_buffer ().select_range (s_it, s_it);   // clear selection
        wt_view.changes_vm.unified = false;
        drain_pending ();

        // Without selection, next_change sets current_block -> << Unstage after selecting staged propulsion.html
        var staged_list = wt_b.get_object ("wt_staged_list") as Gtk.ListView;
        int prop_idx = -1;
        for (int i = 0; i < (int) wt_view.working_tree_vm.staged.get_n_items (); i++) {
            var r = (NoGit.ViewModels.WorkingFileRow) wt_view.working_tree_vm.staged.get_item ((uint) i);
            if (r.path == "console/web/templates/propulsion.html") {
                prop_idx = i;
                break;
            }
        }
        assert (prop_idx >= 0);
        Widgets.select_listview_item (staged_list, prop_idx);
        while (wt_view.changes_vm.busy || !h_unstage.get_sensitive ()) {
            ctx.iteration (true);
        }
        wt_view.changes_vm.next_change ();
        assert (wt_view.changes_vm.current_block == 0);
        h_unstage.clicked ();
        while (session.operations.busy || wt_view.working_tree_vm.staged_count == 5) {
            ctx.iteration (true);
        }
        assert (wt_view.working_tree_vm.staged_count == 4);

        // Standard window × Discard asks confirmation first, then reverts current block
        while (std_view.local_changes_vm.busy || !s_discard.get_sensitive ()) {
            ctx.iteration (true);
        }
        int std_orig = std_view.local_changes_vm.blocks.size;
        std_view.local_changes_vm.next_change ();
        int ask_calls = 0;
        Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
            // Worded by the block's kind: rolled back (changed), deleted (added) or discarded.
            assert ((title == "Roll Back Changes?" && destructive == "Roll Back")
                    || (title == "Delete Added Lines?" && destructive == "Delete")
                    || (title == "Discard Changes?" && destructive == "Discard"));
            assert (opt_label == null);
            ask_calls++;
            return true;
        });
        s_discard.clicked ();
        drain_pending ();
        assert (ask_calls == 1);
        Confirm.set_test_handler (null);
        while (session.operations.busy || std_view.local_changes_vm.busy || std_view.local_changes_vm.blocks.size == std_orig) {
            ctx.iteration (true);
        }
        assert (std_view.local_changes_vm.blocks.size == std_orig - 1);

        std_win.destroy ();
        wt_win.destroy ();
        services.shutdown ();
        drain_pending ();
    }


    private static void test_commit_ui_box_dialog_hook_retry_and_graph_refresh () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new NoGit.Services.AppServices (fake, settings, null, 0, false, false);
        var ctx = GLib.MainContext.default ();

        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("session ready", () => session != null && session.status != null && !session.is_refreshing);
        // The demo repository has a conflicted README.md; git refuses commits until it is resolved.
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        bool resolved = false;
        ulong rid = session.refreshed.connect (() => { resolved = true; });
        session.request_refresh (NoGit.Services.RefreshScope.STATUS);
        wait_window_cond ("conflict resolved in the demo", () => resolved);
        session.disconnect (rid);

        Gtk.Window? std_win;
        Gtk.Window? wt_win;
        Gtk.Window? dlg_win;
        try {
            std_win = Navigator.get_default ().build_window_for ("standard_local_files", null,
                new ViewContext (services, session, false));
            wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null,
                new ViewContext (services, session, false));
            dlg_win = Navigator.get_default ().build_window_for ("commit_dialog", null,
                new ViewContext (services, session, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        // Shown like in the app: GTK4 frees a window on close () only once it was realized.
        std_win.present ();
        wt_win.present ();

        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as MainWindowView;
        var wt_b = View.builder_of (wt_win);
        var wt_view = View.for_window (wt_win) as MainWindowView;
        var dlg_b = View.builder_of (dlg_win);
        var dlg_view = View.for_window (dlg_win) as CommitDialogView;
        assert (std_view != null && wt_view != null && dlg_view != null);

        var std_tracker = new WeakWindowTracker (std_win, std_b);
        std_tracker.track (std_view);
        std_tracker.track (std_view.commit_box_vm);
        var wt_tracker = new WeakWindowTracker (wt_win, wt_b);
        wt_tracker.track (wt_view);
        wt_tracker.track (wt_view.commit_box_vm);
        var dlg_tracker = new WeakWindowTracker (dlg_win, dlg_b);
        dlg_tracker.track (dlg_view);
        dlg_tracker.track (dlg_view.view_model);

        wait_window_cond ("graph + history ready",
            () => !std_view.graph_vm.loading && dlg_view.view_model.message_history.size > 0);

        // 1. Standard window commit box: Commit to branch label, Push check enabled (Stage 6.4), Amend prefill, Commit + graph update
        var push_chk = std_b.get_object ("std_local_commit_push_check") as Gtk.CheckButton;
        assert (push_chk != null && push_chk.get_sensitive ());

        var std_tv = std_b.get_object ("std_local_commit_text") as Gtk.TextView;
        var std_amend = std_b.get_object ("std_local_commit_amend_check") as Gtk.CheckButton;
        var std_btn = std_b.get_object ("std_local_commit_btn") as Gtk.Button;
        std_tv.get_buffer ().set_text ("Standard box commit", -1);
        assert (std_btn.get_sensitive ());

        std_amend.set_active (true);
        wait_window_cond ("std amend prefill", () => std_view.commit_box_vm.message != "Standard box commit");
        std_amend.set_active (false);
        assert (std_view.commit_box_vm.message == "Standard box commit");

        NoGit.Core.Oid? oid_before = session.head.oid;
        std_btn.clicked ();
        wait_window_cond ("std commit finishes",
            () => !session.operations.busy && !NoGit.Core.Oid.equal (session.head.oid, oid_before));
        wait_window_cond ("graph reloads new commit",
            () => !std_view.graph_vm.loading && std_view.graph_vm.head_row () >= 0 &&
                  std_view.graph_vm.commit_at (std_view.graph_vm.head_row ()).subject == "Standard box commit");
        assert (std_view.commit_box_vm.message == "");

        // 2. Working Tree commit box with pre-commit HOOK_FAILED -> "Commit Without Hooks" retry succeeds
        OperationFeedback.set_test_hook (null);
        var stage_one = new Gee.ArrayList<string> ();
        stage_one.add ("console/web/templates/propulsion.html");
        bool staged_done = false;
        session.operations.stage.begin (stage_one, (o, r) => {
            session.operations.stage.end (r);
            staged_done = true;
        });
        wait_window_cond ("wt stage finishes", () => staged_done);

        fake.fail_next (new NoGit.Core.GitError.HOOK_FAILED ("pre-commit failed in test"), "commit");
        var wt_tv = wt_b.get_object ("wt_commit_text") as Gtk.TextView;
        var wt_btn = wt_b.get_object ("wt_commit_btn") as Gtk.Button;
        var wt_branch_lbl = wt_b.get_object ("wt_commit_branch_label") as Gtk.Label;
        var wt_push_chk = wt_b.get_object ("wt_commit_push_check") as Gtk.CheckButton;
        assert (wt_branch_lbl != null && wt_branch_lbl.get_label () != "");
        assert (wt_push_chk != null && wt_push_chk.get_visible ());
        wt_tv.get_buffer ().set_text ("WT retry commit", -1);
        assert (wt_btn.get_sensitive ());

        wt_btn.clicked ();
        Gtk.Button? retry_btn = null;
        int64 deadline = GLib.get_monotonic_time () + 3000000;
        while (retry_btn == null && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
            var toplevels = Gtk.Window.get_toplevels ();
            for (uint i = 0; i < toplevels.get_n_items (); i++) {
                var w = toplevels.get_item (i) as Gtk.Widget;
                if (w != null) {
                    retry_btn = find_button_by_name (w, "op_feedback_no_verify_btn");
                    if (retry_btn != null) {
                        break;
                    }
                }
            }
        }
        assert (retry_btn != null);
        oid_before = session.head.oid;
        retry_btn.clicked ();
        wait_window_cond ("hook retry commit finishes",
            () => !session.operations.busy && !NoGit.Core.Oid.equal (session.head.oid, oid_before));
        assert (wt_view.commit_box_vm.message == "");

        // 3. CommitDialogView with session: history button visible, push button sensitive once message filled, commit closes window
        var hist_btn = dlg_b.get_object ("commit_history_btn") as Gtk.MenuButton;
        var dlg_push_btn = dlg_b.get_object ("commit_push_btn") as Gtk.Button;
        var dlg_ok_btn = dlg_b.get_object ("commit_ok_btn") as Gtk.Button;
        var dlg_tv = dlg_b.get_object ("commit_message_view") as Gtk.TextView;
        assert (hist_btn != null && hist_btn.get_visible ());
        assert (dlg_push_btn != null && !dlg_push_btn.get_sensitive ());

        // Shown like in the app: GTK4 ignores close () on a window that was never realized.
        dlg_win.present ();
        drain_pending ();
        dlg_tv.get_buffer ().set_text ("Dialog session commit", -1);
        assert (dlg_ok_btn.get_sensitive ());
        assert (dlg_push_btn.get_sensitive ());
        bool dlg_closed = false;
        dlg_win.close_request.connect (() => {
            dlg_closed = true;
            return false;
        });
        bool vm_succeeded = false;
        dlg_view.view_model.commit_succeeded.connect (() => {
            vm_succeeded = true;
        });
        oid_before = session.head.oid;
        dlg_ok_btn.clicked ();
        wait_window_cond ("dialog commit finishes",
            () => !session.operations.busy && (dlg_view.view_model == null || !dlg_view.view_model.committing));
        if (dlg_view.view_model != null && dlg_view.view_model.commit_error != null) {
            error ("dialog commit error: %s", dlg_view.view_model.commit_error);
        }
        assert (!NoGit.Core.Oid.equal (session.head.oid, oid_before));
        assert (vm_succeeded);
        wait_window_cond ("dialog closed", () => dlg_closed);

        std_win.close ();
        wt_win.close ();
        if (!dlg_closed) {
            dlg_win.close ();
        }
        services.shutdown ();
        // The test's own references would keep the windows alive: drop them before checking.
        std_win = null;
        wt_win = null;
        dlg_win = null;
        std_b = null;
        wt_b = null;
        dlg_b = null;
        std_view = null;
        wt_view = null;
        dlg_view = null;
        push_chk = null;
        std_tv = null;
        std_amend = null;
        std_btn = null;
        wt_tv = null;
        wt_btn = null;
        retry_btn = null;
        hist_btn = null;
        dlg_push_btn = null;
        dlg_ok_btn = null;
        dlg_tv = null;
        drain_pending ();

        std_tracker.assert_all_finalized ();
        wt_tracker.assert_all_finalized ();
        dlg_tracker.assert_all_finalized ();
    }


    /* Review Finding 1: commit file lists with >200 files show an overflow hint and filter finds #250. */
    private static void test_commit_file_list_overflow_hint () {
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = Path.build_filename (sandbox.tmp_dir, "overflow_files_repo");
            DirUtils.create_with_parents (tmp, 0755);
            run_git (tmp, "init -q -b main");
            run_git (tmp, "config user.name 'Test User'");
            run_git (tmp, "config user.email 'test@example.com'");
            for (int i = 1; i <= 250; i++) {
                FileUtils.set_contents (Path.build_filename (tmp, "file_%03d.txt".printf (i)), "n=%d\n".printf (i));
            }
            run_git (tmp, "add -A");
            run_git (tmp, "commit -q -m '250 files'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("overflow session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var log_win = Navigator.get_default ().build_window_for ("log_window", null, ctx);
            var log_b = View.builder_of (log_win);
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (log_view != null && log_view.files_vm != null);
            var files_list = log_b.get_object ("log_files_list") as Gtk.ListView;
            var hidden_lbl = log_b.get_object ("log_files_hidden_label") as Gtk.Label;
            var filter_entry = log_b.get_object ("log_files_filter_entry") as Gtk.SearchEntry;
            assert (files_list != null && hidden_lbl != null && filter_entry != null);

            wait_window_cond ("log files loaded all 250 virtualised rows without overflow hint",
                () => log_view.files_vm.total_count == 250 && count_listview_items (files_list) == 250);
            assert (log_view.files_vm.hidden_count == 0);
            assert (!hidden_lbl.get_visible ());

            filter_entry.set_text ("file_250");
            wait_window_cond ("filter narrows virtualised list to file_250",
                () => count_listview_items (files_list) == 1 && !hidden_lbl.get_visible ());
            assert (log_view.files_vm.selected != null && log_view.files_vm.selected.path == "file_250.txt");
            log_win.close ();

            // Also verify Standard History renders all 250 files without overflow hint.
            var std_win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var std_b = View.builder_of (std_win);
            var std_view = View.for_window (std_win) as MainWindowView;
            var std_files = std_b.get_object ("std_history_files_list") as Gtk.ListView;
            var std_hidden = std_b.get_object ("std_history_files_hidden_label") as Gtk.Label;
            var std_filter = std_b.get_object ("std_history_files_filter_entry") as Gtk.SearchEntry;
            assert (std_view != null && std_files != null && std_hidden != null && std_filter != null);
            wait_window_cond ("standard history files loaded all 250 rows",
                () => std_view.files_vm != null && std_view.files_vm.total_count == 250 && count_listview_items (std_files) == 250);
            assert (!std_hidden.get_visible ());
            std_filter.set_text ("file_250");
            wait_window_cond ("standard history filter narrows list to file_250",
                () => count_listview_items (std_files) == 1 && !std_hidden.get_visible ());
            std_win.close ();

            drain_pending ();
            services.shutdown ();
        } catch (Error e) {
            error ("Unexpected error in overflow hint test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }



    private static void test_graph_working_tree_context_menu_and_commit_action () {
        var sandbox = new WindowTestSandbox ();
        try {
            Gtk.Window? dlg_win = null;
            var tracker = run_graph_wt_context_menu_step (out dlg_win);
            if (dlg_win != null) {
                dlg_win.close ();
                dlg_win = null;
                drain_pending ();
            }
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in graph WT context menu test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }


    private static void test_graph_uncommitted_changes_step () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            string repo = rb.new_dir ("graph-wt-step");
            rb.git (repo, { "init" });
            rb.commit_file (repo, "mod.txt", "a1\n", "Initial mod");
            rb.commit_file (repo, "staged.txt", "s1\n", "Initial staged");

            rb.write_text (repo, "mod.txt", "a2\n");
            rb.write_text (repo, "staged.txt", "s2\n");
            rb.git (repo, { "add", "staged.txt" });
            rb.write_text (repo, "untracked.txt", "u1\n");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, true, false
            );
            var tracker = run_graph_uncommitted_changes_step (rb, repo, services);
            services.shutdown ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in graph uncommitted changes test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static WeakWindowTracker run_standard_local_edit_in_changes_step (
        RepoBuilder rb,
        string repo,
        NoGit.Services.AppServices services
    ) {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("session ready", () =>
            session != null && session.status != null && !session.is_refreshing
        );
        Gtk.Window? std_win;
        try {
            std_win = Navigator.get_default ().build_window_for (
                "standard_local_files", null, new ViewContext (services, session, false)
            );
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as MainWindowView;
        assert (std_view != null && std_view.local_edit_vm != null);
        var tracker = new WeakWindowTracker (std_win, std_b);
        tracker.track (std_view);
        tracker.track (std_view.local_changes_vm);
        tracker.track (std_view.local_edit_vm);
        std_win.present ();
        drain_pending ();

        var edit_toggle = std_b.get_object ("std_local_diff_edit_toggle") as Gtk.ToggleButton;
        var save_btn = std_b.get_object ("std_local_diff_save_btn") as Gtk.Button;
        var stage_btn = std_b.get_object ("std_local_hunk_stage_btn") as Gtk.Button;
        var right = std_b.get_object ("std_local_diff_right") as Gtk.TextView;
        assert (edit_toggle != null && save_btn != null && stage_btn != null && right != null);
        assert (edit_toggle.get_visible () && !save_btn.get_visible ());

        var unstaged_list = std_b.get_object ("std_local_files_list") as Gtk.ListView;
        wait_window_cond ("unstaged file listed", () => count_listview_items (unstaged_list) == 1);
        Widgets.select_listview_item (unstaged_list, 0);
        wait_window_cond ("diff loaded, editable", () =>
            !std_view.local_changes_vm.busy && std_view.local_changes_vm.can_stage_hunk
            && edit_toggle.get_sensitive ()
        );

        edit_toggle.set_active (true);
        wait_window_cond ("editing", () => std_view.local_edit_vm.editing);
        assert (right.get_editable () && save_btn.get_visible () && !save_btn.get_sensitive ());
        assert (!stage_btn.get_sensitive ());
        var buf = right.get_buffer ();
        Gtk.TextIter s_it, e_it;
        buf.get_bounds (out s_it, out e_it);
        assert (buf.get_text (s_it, e_it, false) == "line-1-edited\nline-2\nline-3\n");

        buf.insert (ref e_it, "line-4\n", -1);
        wait_window_cond ("dirty", () => std_view.local_edit_vm.dirty && save_btn.get_sensitive ());
        save_btn.clicked ();
        wait_window_cond ("saved", () =>
            !std_view.local_edit_vm.dirty && !std_view.local_edit_vm.saving && !std_view.local_changes_vm.busy
        );
        string disk;
        try {
            FileUtils.get_contents (Path.build_filename (repo, "notes.txt"), out disk);
        } catch (GLib.FileError e) {
            error (e.message);
        }
        assert (disk == "line-1-edited\nline-2\nline-3\nline-4\n");

        edit_toggle.set_active (false);
        wait_window_cond ("left edit mode", () => !std_view.local_edit_vm.editing);
        assert (!right.get_editable () && !save_btn.get_visible ());
        wait_window_cond ("patching back on", () =>
            !std_view.local_changes_vm.busy && stage_btn.get_sensitive ()
        );

        // Editing again: each change can be taken from the left (index) side into the editor.
        // The file now differs from the index by a changed first line and an added fourth line.
        var left = std_b.get_object ("std_local_diff_left") as Gtk.TextView;
        var dp = DiffPanes.of (left);
        assert (dp != null);
        edit_toggle.set_active (true);
        wait_window_cond ("editing again", () => std_view.local_edit_vm.editing);
        wait_window_cond ("both changes anchored", () => dp.pending_take_count () == 2);
        buf = right.get_buffer ();
        assert (dp.take_left (dp.first_pending_take ()));
        buf.get_bounds (out s_it, out e_it);
        assert (buf.get_text (s_it, e_it, false) == "line-1\nline-2\nline-3\nline-4\n");
        wait_window_cond ("take marks dirty", () => std_view.local_edit_vm.dirty);
        assert (dp.pending_take_count () == 1);
        buf.undo ();
        buf.get_bounds (out s_it, out e_it);
        assert (buf.get_text (s_it, e_it, false) == "line-1-edited\nline-2\nline-3\nline-4\n");
        assert (dp.pending_take_count () == 2);
        assert (dp.take_left (dp.first_pending_take ()));
        assert (dp.take_left (dp.first_pending_take ()));
        buf.get_bounds (out s_it, out e_it);
        assert (buf.get_text (s_it, e_it, false) == "line-1\nline-2\nline-3\n");
        assert (dp.pending_take_count () == 0);
        save_btn.clicked ();
        // Back to the index content: the file leaves the unstaged list and editing ends.
        wait_window_cond ("saved and editing ended", () =>
            !std_view.local_edit_vm.editing && !std_view.local_edit_vm.saving
        );
        try {
            FileUtils.get_contents (Path.build_filename (repo, "notes.txt"), out disk);
        } catch (GLib.FileError e) {
            error (e.message);
        }
        assert (disk == "line-1\nline-2\nline-3\n");

        std_win.close ();
        drain_pending ();
        return tracker;
    }

    private static void test_standard_local_edit_in_changes () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            string repo = rb.new_dir ("std-edit");
            rb.git (repo, { "init" });
            rb.commit_file (repo, "notes.txt", "line-1\nline-2\nline-3\n", "Initial");
            rb.write_text (repo, "notes.txt", "line-1-edited\nline-2\nline-3\n");
            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, true, false
            );
            var tracker = run_standard_local_edit_in_changes_step (rb, repo, services);
            services.shutdown ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_standard_local_hunk_view_action () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            string repo = rb.new_dir ("std-hunk");
            rb.git (repo, { "init" });
            rb.commit_file (repo, "notes.txt", "line-1\nline-2\nline-3\n", "Initial");
            rb.write_text (repo, "notes.txt", "line-1-edited\nline-2\nline-3\n");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, true, false
            );
            var tracker = run_standard_local_hunk_view_action_step (rb, repo, services);
            services.shutdown ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_operation_banner_two_windows_and_watcher () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = rb.new_dir ("s7_banner_win");
            rb.git (tmp, { "init", "-b", "main" });
            rb.commit_file (tmp, "f.txt", "base\n", "Base");
            rb.git (tmp, { "checkout", "-b", "topic" });
            rb.commit_file (tmp, "f.txt", "topic\n", "Topic");
            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "f.txt", "main\n", "Main");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, true, false
            );
            WeakWindowTracker log_tracker;
            WeakWindowTracker wt_tracker;
            run_operation_banner_two_windows_and_watcher (rb, tmp, services, out log_tracker, out wt_tracker);
            services.shutdown ();
            drain_pending ();
            log_tracker.assert_all_finalized ();
            wt_tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in banner window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_prefs_welcome_and_repo_settings () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        string? prev_global_cfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        try {
            string cfg_dir = rb.new_dir ("win-prefs-cfg");
            string global_cfg = Path.build_filename (cfg_dir, "gitconfig");
            GLib.FileUtils.set_contents (global_cfg, "");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", global_cfg, true);

            string repo = rb.new_dir ("win-prefs-repo");
            rb.git (repo, { "init", "-b", "main" });
            rb.commit_file (repo, "a.txt", "hello\n", "init");
            rb.git (repo, { "tag", "v1.0.0" });
            rb.git (repo, { "tag", "milestone-1" });
            rb.git (repo, { "tag", "snap-1" });

            string xdg = rb.new_dir ("win-prefs-xdg");
            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, xdg, 0, false, false
            );

            // 1. Preferences window: Cancel discards, bad email disables OK, OK saves
            var prefs_win = Navigator.get_default ().build_window_for (
                "prefs_window", null, new ViewContext (services, null, false)
            );
            var pb = View.builder_of (prefs_win);
            var pview = View.for_window (prefs_win) as PrefsView;
            assert (pview != null && pview.view_model != null);
            var p_t = new WeakWindowTracker (prefs_win, pb);
            p_t.track (pview);
            p_t.track (pview.view_model);
            prefs_win.present ();
            drain_pending ();

            wait_window_cond ("prefs external state loaded", () => !pview.view_model.loading_external && !pview.view_model.applying && pview.view_model.categories.get_n_items () == 9);
            var search_entry = pb.get_object ("prefs_search_entry") as Gtk.SearchEntry;
            var cat_list = pb.get_object ("prefs_category_list") as Gtk.ListBox;
            var ok_btn = pb.get_object ("prefs_ok_btn") as Gtk.Button;
            var cancel_btn = pb.get_object ("prefs_cancel_btn") as Gtk.Button;
            assert (search_entry != null && cat_list != null && ok_btn != null && cancel_btn != null);

            search_entry.set_text ("Codex");
            drain_pending ();
            assert (pview.view_model.categories.get_n_items () == 1);
            search_entry.set_text ("");
            drain_pending ();
            assert (pview.view_model.categories.get_n_items () == 9);

            pview.view_model.tab_width = 8;
            pview.view_model.global_user_email = "bad-email";
            drain_pending ();
            assert (!ok_btn.get_sensitive ());
            cancel_btn.clicked ();
            wait_window_cond ("prefs cancelled", () => !prefs_win.get_visible ());
            prefs_win = null;
            search_entry = null; cat_list = null; ok_btn = null; cancel_btn = null; pview = null; pb = null;
            drain_pending ();
            p_t.assert_all_finalized ();
            assert (services.settings.tab_width == 4);

            // Re-open Preferences and apply valid values via OK
            var prefs_win2 = Navigator.get_default ().build_window_for (
                "prefs_window", null, new ViewContext (services, null, false)
            );
            var pb2 = View.builder_of (prefs_win2);
            var pview2 = View.for_window (prefs_win2) as PrefsView;
            var p_t2 = new WeakWindowTracker (prefs_win2, pb2);
            p_t2.track (pview2);
            p_t2.track (pview2.view_model);
            prefs_win2.present ();
            drain_pending ();
            wait_window_cond ("prefs2 loaded", () => !pview2.view_model.loading_external);
            pview2.view_model.tab_width = 6;
            pview2.view_model.global_user_name = "Pref Test";
            pview2.view_model.global_user_email = "pref@example.com";
            var ok_btn2 = pb2.get_object ("prefs_ok_btn") as Gtk.Button;
            assert (ok_btn2 != null && ok_btn2.get_sensitive ());
            ok_btn2.clicked ();
            wait_window_cond ("prefs apply finished", () => services.settings.tab_width == 6 && !prefs_win2.get_visible ());
            prefs_win2 = null; ok_btn2 = null; pview2 = null; pb2 = null;
            drain_pending ();
            p_t2.assert_all_finalized ();

            string cfg_txt = "";
            GLib.FileUtils.get_contents (global_cfg, out cfg_txt);
            assert ("Pref Test" in cfg_txt && "pref@example.com" in cfg_txt);

            // 2. Welcome wizard Steps 1 & 3 + global identity confirmation prompt
            GLib.FileUtils.set_contents (global_cfg, "");
            var wiz_win = Navigator.get_default ().build_window_for (
                "welcome_wizard", null, new ViewContext (services, null, false)
            );
            View.set_open_window_hook (wiz_win, (child) => {
                if (child != null) child.close ();
            });
            var wb = View.builder_of (wiz_win);
            var wview = View.for_window (wiz_win) as WelcomeWizardView;
            assert (wview != null && wview.view_model != null);
            var w_t = new WeakWindowTracker (wiz_win, wb);
            w_t.track (wview);
            w_t.track (wview.view_model);
            wiz_win.present ();
            drain_pending ();
            wait_window_cond ("welcome wizard probed", () => wview.view_model.git_valid && wview.view_model.needs_identity_step);

            wview.show_step (1);
            drain_pending ();
            wview.show_step (3);
            drain_pending ();
            wview.view_model.global_user_name = "Wiz Test";
            wview.view_model.global_user_email = "wiztest@example.com";
            wview.view_model.save_global_identity = true;

            int confirm_hits = 0;
            Confirm.set_test_handler ((t, b, dl, opt, ref opt_chk) => {
                confirm_hits++;
                assert ("Identity" in t && "Wiz Test" in b);
                return true;
            });
            var fin_btn = wb.get_object ("welcome_finish_btn") as Gtk.Button;
            assert (fin_btn != null);
            fin_btn.clicked ();
            wait_window_cond ("wizard finished and wrote config", () => confirm_hits == 1 && !wiz_win.get_visible ());
            Confirm.set_test_handler (null);
            wiz_win = null; fin_btn = null; wview = null; wb = null;
            drain_pending ();
            w_t.assert_all_finalized ();

            string wiz_cfg_txt = "";
            GLib.FileUtils.get_contents (global_cfg, out wiz_cfg_txt);
            assert ("Wiz Test" in wiz_cfg_txt);

            // 3. Repo Settings: Credential Helper, Tag-Grouping, Git LFS + Branches Panel live update
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("repo settings session ready", () => session != null && session.status != null && !session.is_refreshing);

            var rs_win = Navigator.get_default ().build_window_for (
                "repo_settings", null, new ViewContext (services, session, false)
            );
            var rsb = View.builder_of (rs_win);
            var rsview = View.for_window (rs_win) as RepoSettingsView;
            assert (rsview != null && rsview.view_model != null);
            var rs_t = new WeakWindowTracker (rs_win, rsb);
            rs_t.track (rsview);
            rs_t.track (rsview.view_model);
            rs_win.present ();
            drain_pending ();

            var cred_drop = rsb.get_object ("repo_settings_cred_mode_dropdown") as Gtk.DropDown;
            var tag_chk = rsb.get_object ("repo_settings_tag_group_enable") as Gtk.CheckButton;
            var lfs_lbl = rsb.get_object ("repo_settings_lfs_status_label") as Gtk.Label;
            var rs_ok = rsb.get_object ("repo_settings_ok_btn") as Gtk.Button;
            assert (cred_drop != null && tag_chk != null && lfs_lbl != null && rs_ok != null);

            cred_drop.set_selected (1); // NoGit built-in helper
            tag_chk.set_active (true);
            drain_pending ();
            assert ("3 tags into 3 groups" in rsview.view_model.tag_preview_text);
            rs_ok.clicked ();
            wait_window_cond ("repo settings saved", () => !rs_win.get_visible ());
            rs_win = null; cred_drop = null; tag_chk = null; lfs_lbl = null; rs_ok = null; rsview = null; rsb = null;
            drain_pending ();
            rs_t.assert_all_finalized ();

            string local_cfg = "";
            GLib.FileUtils.get_contents (Path.build_filename (repo, ".git", "config"), out local_cfg);
            assert ("enabled = true" in local_cfg);

            // Standard window Branches panel reflects tag grouping live
            var std_win = Navigator.get_default ().build_window_for (
                "standard_history", null, new ViewContext (services, session, false)
            );
            var stdb = View.builder_of (std_win);
            var std_view = View.for_window (std_win) as MainWindowView;
            var std_t = new WeakWindowTracker (std_win, stdb);
            std_t.track (std_view);
            std_win.present ();
            wait_window_cond ("tag grouping active in branches panel", () =>
                std_view.branches_vm != null && std_view.branches_vm.tag_grouping_enabled && std_view.branches_vm.tag_groups.get_n_items () == 3
            );
            std_win.close ();
            std_win = null; std_view = null; stdb = null;
            drain_pending ();
            std_t.assert_all_finalized ();

            services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            Confirm.set_test_handler (null);
            if (prev_global_cfg != null) {
                Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_global_cfg, true);
            } else {
                Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            }
            rb.cleanup ();
            sandbox.cleanup ();
        }
    }


    private static void test_unified_main_menu_parity () {
        var sandbox = new WindowTestSandbox ();
        NoGit.App.Application? app = null;
        try {
            app = new NoGit.App.Application (null, true, null, true);
            ((GLib.Application) app).register (null);
            var log_win = Navigator.build_window ("log_window", app);
            var wt_win = Navigator.build_window ("working_tree_window", app);
            var std_win = Navigator.build_window ("standard_history", app);
            drain_window (log_win, 1500, 1600);
            drain_window (wt_win, 1500, 1600);
            drain_window (std_win, 1500, 1600);

            var log_b = View.builder_of (log_win);
            var wt_b = View.builder_of (wt_win);
            var std_b = View.builder_of (std_win);
            var log_menu = log_b.get_object ("main_menu_model") as GLib.MenuModel;
            var wt_menu = wt_b.get_object ("main_menu_model") as GLib.MenuModel;
            var std_menu = std_b.get_object ("main_menu_model") as GLib.MenuModel;
            assert (log_menu != null && wt_menu != null && std_menu != null);

            string[] common_app = {
                "app.repo_open", "app.repo_clone", "app.repo_init", "app.add_group",
                "app.preferences", "app.open_log", "app.agent_window",
                "app.new_window", "app.shortcuts", "app.about"
            };
            string[] common_repo = {
                "repo.repo_settings", "repo.refresh", "repo.worktree_switcher", "repo.new_worktree",
                "repo.submodule_add", "repo.submodule_init_all", "repo.submodule_update_all",
                "repo.submodule_update_remote", "repo.submodule_sync", "repo.manage_submodules",
                "repo.undo_commit",
                "win.reset_layout",
                "repo.pull", "repo.sync", "repo.push", "repo.fetch",
                "repo.index_editor", "repo.commit",
                "repo.add_branch", "repo.add_tag", "repo.save_stash", "repo.apply_stash",
                "repo.merge", "repo.rebase", "repo.interactive_rebase", "repo.git_flow", "repo.abort_operation",
                "repo.scoped_log", "repo.blame", "repo.investigate",
                "repo.compare", "repo.conflict_solver"
            };

            var expected_log = new Gee.HashSet<string> ();
            foreach (unowned string a in common_app) { expected_log.add (a); }
            foreach (unowned string a in common_repo) { expected_log.add (a); }
            expected_log.add ("view.show_recyclable");
            // Disabled (no working tree), as before Phase 2: the classic toolbar binds to them.
            foreach (unowned string a in new string[] { "repo.stage", "repo.unstage", "repo.discard" }) {
                expected_log.add (a);
            }
            expected_log.add ("app.open_standard");
            expected_log.add ("app.open_wt");
            foreach (unowned string pid in Docking.LOG_PROFILE.panel_order) {
                expected_log.add ("win.panel_%s".printf (pid));
            }
            assert_visible_action_set (
                collect_visible_menu_actions (log_menu, log_win, app), expected_log, "log_window"
            );

            var expected_wt = new Gee.HashSet<string> ();
            foreach (unowned string a in common_app) { expected_wt.add (a); }
            foreach (unowned string a in common_repo) { expected_wt.add (a); }
            foreach (unowned string a in new string[] { "repo.stage", "repo.stage_all", "repo.unstage", "repo.discard" }) {
                expected_wt.add (a);
            }
            expected_wt.add ("app.open_standard");
            expected_wt.add ("app.open_log");
            foreach (unowned string pid in Docking.WORKING_TREE_PROFILE.panel_order) {
                expected_wt.add ("win.panel_%s".printf (pid));
            }
            assert_visible_action_set (
                collect_visible_menu_actions (wt_menu, wt_win, app), expected_wt, "working_tree_window"
            );

            var expected_std = new Gee.HashSet<string> ();
            foreach (unowned string a in common_app) { expected_std.add (a); }
            foreach (unowned string a in common_repo) { expected_std.add (a); }
            foreach (unowned string a in new string[] {
                "win.mode_local_files", "win.mode_history", "win.mode_agents",
                "view.show_recyclable",
                "repo.stage", "repo.stage_all", "repo.unstage", "repo.discard",
                "app.open_log", "app.open_wt"
            }) {
                expected_std.add (a);
            }
            foreach (unowned string pid in Docking.STANDARD_HISTORY_PROFILE.panel_order) {
                expected_std.add ("win.panel_%s".printf (pid));
            }
            assert_visible_action_set (
                collect_visible_menu_actions (std_menu, std_win, app), expected_std, "standard_history"
            );

            // Empty window (session == null): repo actions hidden via action-missing; only app + standard mode actions stay visible
            var empty_services = new NoGit.Services.AppServices (
                new NoGit.Fixtures.FakeGitBackend (),
                new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ()),
                null, 0, false, false
            );
            var empty_std_win = Navigator.get_default ().build_window_for (
                "standard_history", app, new ViewContext (empty_services, null, false)
            );
            drain_pending ();
            var empty_menu = View.builder_of (empty_std_win).get_object ("main_menu_model") as GLib.MenuModel;
            var expected_empty = new Gee.HashSet<string> ();
            foreach (unowned string a in common_app) { expected_empty.add (a); }
            foreach (unowned string a in new string[] {
                "win.mode_local_files", "win.mode_history", "win.mode_agents",
                "win.reset_layout", "app.open_log", "app.open_wt"
            }) {
                expected_empty.add (a);
            }
            assert_visible_action_set (
                collect_visible_menu_actions (empty_menu, empty_std_win, app), expected_empty, "empty_standard_window"
            );
            empty_std_win.close ();
            empty_services.shutdown ();
            drain_pending ();

            // win.mode_* switches mode stack in Standard window AND updates Panels section
            var std_stack = std_b.get_object ("main_mode_stack") as Gtk.Stack;
            var std_panels_sec = std_b.get_object ("panels_menu_section") as GLib.MenuModel;
            assert (std_stack.get_visible_child_name () == "page_history");
            assert (((Gtk.Widget) std_win).activate_action_variant ("win.mode_local_files", null));
            assert (std_stack.get_visible_child_name () == "page_local_files");
            assert (std_panels_sec.get_n_items () == Docking.STANDARD_LOCAL_FILES_PROFILE.panel_order.length);
            foreach (unowned string pid in Docking.STANDARD_LOCAL_FILES_PROFILE.panel_order) {
                assert (menu_has_action (std_panels_sec, "win.panel_%s".printf (pid)));
            }
            assert (((Gtk.Widget) std_win).activate_action_variant ("win.mode_agents", null));
            assert (std_stack.get_visible_child_name () == "page_agents");
            assert (std_panels_sec.get_n_items () == Docking.STANDARD_AGENTS_PROFILE.panel_order.length);
            foreach (unowned string pid in Docking.STANDARD_AGENTS_PROFILE.panel_order) {
                assert (menu_has_action (std_panels_sec, "win.panel_%s".printf (pid)));
            }
            assert (((Gtk.Widget) std_win).activate_action_variant ("win.mode_history", null));
            assert (std_stack.get_visible_child_name () == "page_history");

            // Window switch section populated per window type
            var log_win_sec = log_b.get_object ("window_switch_section") as GLib.MenuModel;
            assert (menu_has_action (log_win_sec, "app.open_standard"));
            assert (menu_has_action (log_win_sec, "app.open_wt"));
            assert (!menu_has_action (log_win_sec, "app.open_log"));

            var wt_win_sec = wt_b.get_object ("window_switch_section") as GLib.MenuModel;
            assert (menu_has_action (wt_win_sec, "app.open_standard"));
            assert (menu_has_action (wt_win_sec, "app.open_log"));
            assert (!menu_has_action (wt_win_sec, "app.open_wt"));

            var std_win_sec = std_b.get_object ("window_switch_section") as GLib.MenuModel;
            assert (std_win_sec != null && menu_has_action (std_win_sec, "app.open_log"));
            assert (menu_has_action (std_win_sec, "app.open_wt"));
            assert (!menu_has_action (std_win_sec, "app.open_standard"));

            // View -> Panels populated from the active profile in every window type (and on mode switches)
            var log_panels_sec = log_b.get_object ("panels_menu_section") as GLib.MenuModel;
            assert (log_panels_sec != null && log_panels_sec.get_n_items () == Docking.LOG_PROFILE.panel_order.length);
            foreach (unowned string pid in Docking.LOG_PROFILE.panel_order) {
                assert (menu_has_action (log_panels_sec, "win.panel_%s".printf (pid)));
            }
            var wt_panels_sec = wt_b.get_object ("panels_menu_section") as GLib.MenuModel;
            assert (wt_panels_sec != null && wt_panels_sec.get_n_items () == Docking.WORKING_TREE_PROFILE.panel_order.length);
            foreach (unowned string pid in Docking.WORKING_TREE_PROFILE.panel_order) {
                assert (menu_has_action (wt_panels_sec, "win.panel_%s".printf (pid)));
            }
            assert (std_panels_sec != null && std_panels_sec.get_n_items () == Docking.STANDARD_HISTORY_PROFILE.panel_order.length);
            foreach (unowned string pid in Docking.STANDARD_HISTORY_PROFILE.panel_order) {
                assert (menu_has_action (std_panels_sec, "win.panel_%s".printf (pid)));
            }

            // Peek-only VM properties do not allocate VMs unused by the current layout
            var log_view = View.for_window (log_win) as MainWindowView;
            var wt_view = View.for_window (wt_win) as MainWindowView;
            assert (log_view != null && !log_view.has_unsaved_edits ());
            assert (log_view.working_tree_vm == null && log_view.commit_box_vm == null && log_view.journal_vm == null);
            assert (wt_view != null && wt_view.graph_vm == null && wt_view.details_vm == null && wt_view.files_vm == null);

            // Toolbar dropdown menu buttons bound across all 3 windows
            foreach (unowned string btn_id in new string[] {
                "chrome_pull_btn", "chrome_sync_btn", "chrome_push_btn", "chrome_stash_btn", "chrome_apply_btn", "chrome_gitflow_btn"
            }) {
                var mb = log_b.get_object (btn_id) as Gtk.MenuButton;
                assert (mb != null && mb.get_menu_model () != null);
            }
            var log_only_log_btn = log_b.get_object ("chrome_log_btn") as Gtk.MenuButton;
            assert (log_only_log_btn != null && !log_only_log_btn.get_visible ());
            foreach (unowned string btn_id in new string[] {
                "chrome_pull_btn", "chrome_sync_btn", "chrome_push_btn", "chrome_stash_btn", "chrome_apply_btn", "chrome_log_btn", "chrome_gitflow_btn"
            }) {
                var mb = wt_b.get_object (btn_id) as Gtk.MenuButton;
                assert (mb != null && mb.get_menu_model () != null);
            }
            // Split buttons: the "▾" strip opens the menu, the rest runs the main command.
            // Git-Flow has no main command: the whole button opens its menu.
            foreach (var b in new Gtk.Builder[] { log_b, wt_b, std_b }) {
                foreach (unowned string btn_id in new string[] {
                    "chrome_pull_btn", "chrome_sync_btn", "chrome_push_btn", "chrome_stash_btn",
                    "chrome_apply_btn", "chrome_log_btn", "std_history_pull_btn", "std_local_pull_btn"
                }) {
                    var mb = b.get_object (btn_id) as Gtk.MenuButton;
                    if (mb == null) {
                        continue;
                    }
                    var arrow = SplitMenuButton.arrow_of (mb);
                    assert (arrow != null && ((Gtk.Label) arrow).get_label () == " ▾");
                    assert (!mb.get_tooltip_text ().has_suffix ("▾"));
                    if (mb.get_width () > 0 && arrow.get_visible ()) {
                        Graphene.Point at = Graphene.Point () { x = 0.0f, y = 0.0f };
                        assert (arrow.compute_point (mb, Graphene.Point () { x = 0.0f, y = 0.0f }, out at));
                        assert (SplitMenuButton.in_arrow (mb, arrow, at.x + 1.0));
                        assert (SplitMenuButton.in_arrow (mb, arrow, mb.get_width () - 1.0));
                        assert (!SplitMenuButton.in_arrow (mb, arrow, 2.0));
                    }
                }
                var gf = b.get_object ("chrome_gitflow_btn") as Gtk.MenuButton;
                assert (gf == null || SplitMenuButton.arrow_of (gf) == null);
            }
            foreach (unowned string btn_id in new string[] { "std_history_push_btn", "std_local_push_btn" }) {
                var pb = std_b.get_object (btn_id) as Gtk.Button;
                assert (pb != null && pb.get_action_name () == "repo.push_confirm");
            }
            var wt_log_btn = wt_b.get_object ("chrome_log_btn") as Gtk.MenuButton;
            assert (wt_log_btn != null && wt_log_btn.get_visible ());
            foreach (unowned string btn_id in new string[] { "std_history_pull_btn", "std_local_pull_btn" }) {
                var mb = std_b.get_object (btn_id) as Gtk.MenuButton;
                assert (mb != null && mb.get_menu_model () != null);
            }

            std_win.close ();
            wt_win.close ();
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("unified main menu parity test failed: %s", e.message);
        } finally {
            // Demo-mode services are the navigator's shared singleton: shutting them down here would
            // leave every later test with a closed SessionManager. Only tear down services we own.
            if (app != null && app.services != null && app.services != Navigator.get_default ().demo_services ()) {
                app.services.shutdown ();
            }
            Navigator.get_default ().services = null;
            sandbox.cleanup ();
        }
    }


    private static void test_empty_main_window () {
        var sandbox = new WindowTestSandbox ();
        try {
            var nav = Navigator.get_default ();
            var services = nav.current_services ();
            foreach (unowned string sid in new string[] { "standard_history", "log_window" }) {
                var tracker = verify_and_close_empty_main_window (nav, services, sid);
                drain_pending ();
                tracker.assert_all_finalized ();
            }
        } catch (GLib.Error e) {
            error ("empty main window test failed: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }


    /* A configure () failure reaches the caller: load throws and leaves no half-built window behind. */
    private static void test_configure_error_propagates () {
        var sandbox = new WindowTestSandbox ();
        var app = make_test_app ();
        uint windows_before = app.get_windows ().length ();
        var view = new FailingConfigureView ();
        view.context = new ViewContext (Navigator.get_default ().demo_services ());
        string? message = null;
        try {
            view.load ("input_dialog", NoGit.App.ScreenRegistry.spec_for ("input_dialog"), app);
        } catch (GLib.Error e) {
            message = e.message;
        }
        drain_pending ();
        assert (message == "scripted configure failure");
        assert (app.get_windows ().length () == windows_before);
        sandbox.cleanup ();
    }


    private static Gee.ArrayList<Gtk.Widget> toolbar_children (Gtk.Box box) {
        var list = new Gee.ArrayList<Gtk.Widget> ();
        for (var ch = box.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
            list.add (ch);
        }
        return list;
    }

    private static Gtk.Label? find_toolbar_text_label (Gtk.Widget w) {
        var lbl = w as Gtk.Label;
        if (lbl != null && !lbl.has_css_class ("sg-badge-ahead")) {
            return lbl;
        }
        for (var ch = w.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
            var found = find_toolbar_text_label (ch);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private static void assert_toolbar_matches_default (
        Gtk.Builder b,
        Gtk.Box box,
        string[] expected_layout,
        Gee.HashMap<string, string> slots
    ) {
        var children = toolbar_children (box);
        assert (children.size == expected_layout.length);
        for (int i = 0; i < expected_layout.length; i++) {
            string id = expected_layout[i];
            var w = children.get (i);
            if (NoGit.ViewModels.ToolbarLayout.is_separator_id (id)) {
                assert (w is Gtk.Separator);
            } else if (NoGit.ViewModels.ToolbarLayout.is_spacer_id (id)) {
                assert (w is Gtk.Box && w.get_hexpand ());
            } else {
                var item = NoGit.ViewModels.ToolbarCatalog.find (id);
                assert (item != null);
                if (slots.has_key (id)) {
                    assert (w == b.get_object (slots.get (id)));
                } else if (item.kind == NoGit.ViewModels.ToolbarItemKind.MENU) {
                    assert (w is Gtk.MenuButton);
                } else if (item.kind == NoGit.ViewModels.ToolbarItemKind.SPLIT) {
                    assert (w is Gtk.MenuButton && ((Gtk.MenuButton) w).get_menu_model () != null);
                } else {
                    assert (w is Gtk.Button);
                }
            }
        }
    }

    private static void test_configurable_toolbar_behavior () {
        var sandbox = new WindowTestSandbox ("sg-tb-test-");
        var app = make_test_app ();
        var demo = Navigator.get_default ().demo_services ();
        var settings = demo.settings;
        string[] orig_classic = settings.get_toolbar_layout ("classic");
        string[] orig_hist = settings.get_toolbar_layout ("standard-history");
        string[] orig_local = settings.get_toolbar_layout ("standard-local-files");
        bool orig_show_text = settings.toolbar_show_text;

        try {
            // Step 0: Defaults equal the current toolbars item for item.
            settings.set_toolbar_layout ("classic", {});
            settings.set_toolbar_layout ("standard-history", {});
            settings.set_toolbar_layout ("standard-local-files", {});
            settings.toolbar_show_text = true;

            var log_win = Navigator.build_window ("log_window", app);
            drain_window (log_win);
            var log_b = View.builder_of (log_win);
            var classic_box = log_b.get_object ("chrome_toolbar_box") as Gtk.Box;
            assert (classic_box != null);
            assert_toolbar_matches_default (
                log_b, classic_box, NoGit.ViewModels.ToolbarDefaults.CLASSIC, ToolbarBuilder.classic_slots ()
            );

            // Step 6 (classic): win.configure_toolbar exists and menu model has "Configure Toolbar…".
            assert (((GLib.ActionMap) log_win).lookup_action ("configure_toolbar") != null);
            var classic_menu = classic_box.get_data<GLib.Menu> ("nogit-toolbar-menu");
            assert (classic_menu != null && menu_contains_label (classic_menu, "Configure Toolbar…"));

            // Step 1 & 3: Saved layout with separator and flexible spacer.
            settings.set_toolbar_layout ("classic", { "pull", "sep:x", "stage", "gap:x", "commit" });
            drain_pending ();
            var kids = toolbar_children (classic_box);
            assert (kids.size == 5);
            assert (kids.get (0) == log_b.get_object ("chrome_pull_btn"));
            assert (kids.get (1) is Gtk.Separator);
            assert (kids.get (2) == log_b.get_object ("chrome_btn_stage"));
            assert (kids.get (3) is Gtk.Box && kids.get (3).get_hexpand ());
            assert (kids.get (4) is Gtk.Button);

            // Step 2: Missing / disabled actions stay in layout and button is insensitive in bare/log mode.
            // In log_window (no working tree), repo.stage is disabled; stage stays in layout and settings.
            assert (!kids.get (2).get_sensitive ());
            assert (settings.get_toolbar_layout ("classic").length == 5);
            assert (settings.get_toolbar_layout ("classic")[2] == "stage");

            // Step 4: Show-text toggle hides labels and keeps tooltips.
            settings.toolbar_show_text = false;
            drain_pending ();
            var pull_lbl = find_toolbar_text_label (kids.get (0));
            assert (pull_lbl != null && !pull_lbl.get_visible ());
            assert (kids.get (0).get_tooltip_text () == "Pull");
            var commit_lbl = find_toolbar_text_label (kids.get (4));
            assert (commit_lbl != null && !commit_lbl.get_visible ());
            assert (kids.get (4).get_tooltip_text () == "Commit");

            // Intentionally emptied custom layout stays empty (does not reset to defaults).
            settings.set_toolbar_layout ("classic", NoGit.ViewModels.ToolbarLayout.encode_saved ({}));
            drain_pending ();
            assert (toolbar_children (classic_box).size == 0);

            log_win.close ();
            drain_pending ();

            // Step 0 & 5 & 6 (standard): defaults match, then separate layouts for history vs local-files.
            settings.toolbar_show_text = true;
            var std_win = Navigator.build_window ("standard_history", app);
            drain_window (std_win);
            var std_b = View.builder_of (std_win);
            var hist_box = std_b.get_object ("std_history_toolbar_box") as Gtk.Box;
            var local_box = std_b.get_object ("std_local_toolbar_box") as Gtk.Box;
            assert (hist_box != null && local_box != null);
            assert_toolbar_matches_default (
                std_b, hist_box, NoGit.ViewModels.ToolbarDefaults.STANDARD_HISTORY, ToolbarBuilder.history_slots ()
            );
            assert_toolbar_matches_default (
                std_b, local_box, NoGit.ViewModels.ToolbarDefaults.STANDARD_LOCAL_FILES, ToolbarBuilder.local_slots ()
            );
            assert (((GLib.ActionMap) std_win).lookup_action ("configure_toolbar") != null);
            var hist_menu = hist_box.get_data<GLib.Menu> ("nogit-toolbar-menu");
            var local_menu = local_box.get_data<GLib.Menu> ("nogit-toolbar-menu");
            assert (hist_menu != null && menu_contains_label (hist_menu, "Configure Toolbar…"));
            assert (local_menu != null && menu_contains_label (local_menu, "Configure Toolbar…"));

            settings.set_toolbar_layout ("standard-history", { "pull", "branch" });
            settings.set_toolbar_layout ("standard-local-files", { "stage", "sep:l", "discard" });
            drain_pending ();
            var h_kids = toolbar_children (hist_box);
            var l_kids = toolbar_children (local_box);
            assert (h_kids.size == 2);
            assert (h_kids.get (0) == std_b.get_object ("std_history_pull_btn"));
            assert (h_kids.get (1) == std_b.get_object ("std_btn_add_branch"));
            assert (l_kids.size == 3);
            assert (l_kids.get (0) == std_b.get_object ("std_local_btn_stage"));
            assert (l_kids.get (1) is Gtk.Separator);
            assert (l_kids.get (2) == std_b.get_object ("std_local_btn_discard"));

            std_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in configurable toolbar test: %s", e.message);
        } finally {
            settings.set_toolbar_layout ("classic", orig_classic);
            settings.set_toolbar_layout ("standard-history", orig_hist);
            settings.set_toolbar_layout ("standard-local-files", orig_local);
            settings.toolbar_show_text = orig_show_text;
            sandbox.cleanup ();
        }
    }

    private static void collect_fold_bars (Gtk.Widget w, Gee.List<DiffFoldBar> out_bars) {
        if (w is DiffFoldBar) {
            if (w.get_visible ()) {
                out_bars.add ((DiffFoldBar) w);
            }
            return;
        }
        for (var child = w.get_first_child (); child != null; child = child.get_next_sibling ()) {
            collect_fold_bars (child, out_bars);
        }
    }

    private static int count_fold_bars (Gtk.TextView tv) {
        var list = new Gee.ArrayList<DiffFoldBar> ();
        collect_fold_bars (tv, list);
        return list.size;
    }

    private static DiffFoldBar? first_fold_bar (Gtk.TextView tv) {
        var list = new Gee.ArrayList<DiffFoldBar> ();
        collect_fold_bars (tv, list);
        return list.size > 0 ? list.get (0) : null;
    }

    private static bool has_fold_hidden_tag (Gtk.TextView tv) {
        var buf = tv.get_buffer ();
        var tag = buf.get_tag_table ().lookup ("fold-hidden");
        if (tag == null) {
            return false;
        }
        Gtk.TextIter s, e;
        buf.get_bounds (out s, out e);
        if (s.has_tag (tag)) {
            return true;
        }
        return s.forward_to_tag_toggle (tag);
    }

    private static void test_diff_fold_rendering_and_show_button () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-folds-XXXXXX");
            int st;
            string out_s, err_s;
            Process.spawn_command_line_sync ("git -C %s init -q -b main".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.name 'Win Test'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s config user.email 'win@example.com'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);

            var sb1 = new GLib.StringBuilder ();
            var sb2 = new GLib.StringBuilder ();
            for (int i = 0; i < 60; i++) {
                sb1.append ("line %d\n".printf (i));
                if (i == 1 || i == 58) {
                    sb2.append ("changed %d\n".printf (i));
                } else {
                    sb2.append ("line %d\n".printf (i));
                }
            }
            FileUtils.set_contents (Path.build_filename (tmp, "long.txt"), sb1.str);
            Process.spawn_command_line_sync ("git -C %s add long.txt".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            Process.spawn_command_line_sync ("git -C %s commit -q -m 'base'".printf (Shell.quote (tmp)), out out_s, out err_s, out st);
            FileUtils.set_contents (Path.build_filename (tmp, "long.txt"), sb2.str);

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            assert (settings.diff_compact == true);
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("session ready", () => session != null && session.status != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("working_tree_window", null, ctx);
            win.present ();
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.local_changes_vm != null);
            var b = View.builder_of (win);
            var wt_compact = b.get_object ("wt_diff_compact") as Gtk.ToggleButton;
            var left = b.get_object ("wt_diff_left") as Gtk.TextView;
            var right = b.get_object ("wt_diff_right") as Gtk.TextView;
            assert (wt_compact != null && wt_compact.get_active ());
            assert (left != null && right != null);

            wait_window_cond ("unstaged selected", () => view.working_tree_vm != null && view.working_tree_vm.unstaged.get_n_items () > 0);
            var row0 = view.working_tree_vm.unstaged.get_item (0) as NoGit.ViewModels.WorkingFileRow;
            assert (row0 != null);
            view.local_changes_vm.show_working_file (row0);
            wait_window_cond ("folds computed", () => view.local_changes_vm.folds.size == 1);
            wait_window_cond ("folds rendered", () => count_fold_bars (left) == 1);
            drain_window (win);

            assert (count_fold_bars (left) == 1);
            assert (count_fold_bars (right) == 1);
            assert (has_fold_hidden_tag (left));
            assert (has_fold_hidden_tag (right));

            // Click "show" button inside the fold bar -> clears fold in both panes
            var bar = first_fold_bar (left);
            assert (bar != null);
            Gtk.Button? show_btn = null;
            for (var ch = bar.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
                var btn = ch as Gtk.Button;
                if (btn != null && btn.get_label () == _("show")) {
                    show_btn = btn;
                    break;
                }
            }
            assert (show_btn != null);
            show_btn.clicked ();
            drain_window (win);

            assert (count_fold_bars (left) == 0);
            assert (count_fold_bars (right) == 0);
            assert (!has_fold_hidden_tag (left));
            assert (!has_fold_hidden_tag (right));

            // Toggle wt_diff_compact off and back on -> updates settings and re-renders folds
            wt_compact.set_active (false);
            drain_pending ();
            assert (!settings.diff_compact);
            wt_compact.set_active (true);
            drain_pending ();
            assert (settings.diff_compact);

            win.close ();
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


        Test.add_func ("/windows/registry_covers_all_screens", test_registry_covers_all_screens);
        Test.add_func ("/windows/ui_resources_gtk4_and_no_gtk3_classes", test_ui_resources_gtk4_and_no_gtk3_classes);
        Test.add_func ("/windows/all_ui_ids_and_types_present", test_all_ui_ids_and_types_present);
        Test.add_func ("/windows/all_screens_build_and_render", test_all_screens_build_and_render);
        Test.add_func ("/windows/all_drawing_areas_attached", test_all_drawing_areas_attached);
        Test.add_func ("/windows/standard_mode_switcher", test_standard_mode_switcher);
        Test.add_func ("/windows/cli_list_and_render_all", test_cli_list_and_render_all);
        Test.add_func ("/windows/startup_flow_screens", test_startup_flow_screens);
        Test.add_func ("/windows/log_graph_canvas", test_log_graph_canvas);
        Test.add_func ("/windows/working_tree_bindings", test_working_tree_bindings);
        Test.add_func ("/windows/branches_panel_tree_and_filter", test_branches_panel_tree_and_filter);
        Test.add_func ("/windows/worktrees_panel", test_worktrees_panel);
        Test.add_func ("/windows/worktree_switcher", test_worktree_switcher);
        Test.add_func ("/windows/worktree_switcher_classic_chip", test_worktree_switcher_classic_chip);
        Test.add_func ("/windows/checkout_handoff", test_checkout_handoff);
        Test.add_func ("/windows/remove_worktree_dialog", test_remove_worktree_dialog);
        Test.add_func ("/windows/standard_window_bindings", test_standard_window_bindings);
        Test.add_func ("/windows/commit_header_links", test_commit_header_links);
        Test.add_func ("/windows/tool_windows_open_for_selection", test_tool_windows_open_for_selection);
        Test.add_func ("/windows/operation_feedback_confirm_and_action_state",
            test_operation_feedback_confirm_and_action_state);
        Test.add_func ("/windows/confirm_dialog_and_feedback_routing", test_confirm_dialog_and_feedback_routing);
        Test.add_func ("/windows/status_lists_keep_selection_across_refresh", test_status_lists_keep_selection_across_refresh);
        Test.add_func ("/windows/status_lists_multi_select_shows_no_diff", test_status_lists_multi_select_shows_no_diff);
        Test.add_func ("/windows/log_files_multi_select", test_log_files_multi_select);
        Test.add_func ("/windows/diff_navigation_clears_selection_and_hunk_actions", test_diff_navigation_clears_selection_and_hunk_actions);
        Test.add_func ("/windows/working_tree_actions_menus_double_click_and_stage_dialog",
            test_working_tree_actions_menus_double_click_and_stage_dialog);
        Test.add_func ("/windows/diff_panes_hunk_buttons_selection_and_ribbon",
            test_diff_panes_hunk_buttons_selection_and_ribbon);
        Test.add_func ("/windows/commit_ui_box_dialog_hook_retry_and_graph_refresh",
            test_commit_ui_box_dialog_hook_retry_and_graph_refresh);
        Test.add_func ("/windows/commit_file_list_overflow_hint", test_commit_file_list_overflow_hint);
        Test.add_func ("/windows/graph_working_tree_context_menu_and_commit_action",
            test_graph_working_tree_context_menu_and_commit_action);
        Test.add_func ("/windows/graph_uncommitted_changes_step", test_graph_uncommitted_changes_step);
        Test.add_func ("/windows/standard_local_hunk_view_action", test_standard_local_hunk_view_action);
        Test.add_func ("/windows/standard_local_edit_in_changes", test_standard_local_edit_in_changes);
        Test.add_func ("/windows/operation_banner_two_windows_and_watcher",
            test_operation_banner_two_windows_and_watcher);
        Test.add_func ("/windows/prefs_welcome_and_repo_settings",
            test_prefs_welcome_and_repo_settings);
        Test.add_func ("/windows/unified_main_menu_parity", test_unified_main_menu_parity);
        Test.add_func ("/windows/empty_main_window", test_empty_main_window);
        Test.add_func ("/windows/configure_error_propagates", test_configure_error_propagates);
        Test.add_func ("/windows/configurable_toolbar_behavior", test_configurable_toolbar_behavior);
        Test.add_func ("/windows/diff_fold_rendering_and_show_button", test_diff_fold_rendering_and_show_button);

        return Test.run ();
    }
}
