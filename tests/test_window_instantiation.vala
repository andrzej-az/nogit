using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    private class WindowTestSandbox : GLib.Object {
        public string tmp_dir { get; private set; }
        private string? prev_layout_dir;
        private string? prev_log_path;

        public WindowTestSandbox () {
            try {
                tmp_dir = GLib.DirUtils.make_tmp ("sg-win-test-XXXXXX");
            } catch (GLib.FileError e) {
                error ("Failed to create temp dir: %s", e.message);
            }
            prev_layout_dir = Environment.get_variable ("NOGIT_LAYOUT_DIR");
            prev_log_path = Environment.get_variable ("NOGIT_LOG_LAYOUT_PATH");
            Environment.set_variable ("NOGIT_LAYOUT_DIR", tmp_dir, true);
            Environment.set_variable (
                "NOGIT_LOG_LAYOUT_PATH",
                Path.build_filename (tmp_dir, "log_layout.json"),
                true
            );
        }

        private static void remove_recursive (string path) {
            if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
                FileUtils.chmod (path, 0755);
                try {
                    var dir = Dir.open (path);
                    string? name;
                    while ((name = dir.read_name ()) != null) {
                        remove_recursive (Path.build_filename (path, name));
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

        public void cleanup () {
            if (prev_layout_dir != null) {
                Environment.set_variable ("NOGIT_LAYOUT_DIR", prev_layout_dir, true);
            } else {
                Environment.unset_variable ("NOGIT_LAYOUT_DIR");
            }
            if (prev_log_path != null) {
                Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", prev_log_path, true);
            } else {
                Environment.unset_variable ("NOGIT_LOG_LAYOUT_PATH");
            }
            remove_recursive (tmp_dir);
        }
    }

    private struct ExpectedWidgetSpec {
        public string id;
        public GLib.Type gtype;

        public ExpectedWidgetSpec (string id, GLib.Type gtype) {
            this.id = id;
            this.gtype = gtype;
        }
    }

    private class TrackedWeakRef : GLib.Object {
        public GLib.WeakRef wref;

        public TrackedWeakRef (GLib.Object obj) {
            wref = GLib.WeakRef (obj);
        }
    }

    private class WeakWindowTracker : GLib.Object {
        public GLib.WeakRef win_ref;
        public GLib.WeakRef builder_ref;
        public Gee.ArrayList<TrackedWeakRef> extra_refs;

        public WeakWindowTracker (Gtk.Window win, Gtk.Builder builder) {
            win_ref = GLib.WeakRef (win);
            builder_ref = GLib.WeakRef (builder);
            extra_refs = new Gee.ArrayList<TrackedWeakRef> ();
        }

        public void track (GLib.Object? obj) {
            if (obj != null) {
                extra_refs.add (new TrackedWeakRef (obj));
            }
        }

        public void assert_all_finalized () {
            assert (builder_ref.get () == null);
            assert (win_ref.get () == null);
            foreach (var item in extra_refs) {
                var obj = item.wref.get ();
                if (obj != null) {
                    error ("Tracked object not finalized: %s (ref_count=%u)", obj.get_type ().name (), obj.ref_count);
                }
            }
        }
    }

    private static string? _cli_bin_path = null;
    private static Gtk.Application? _test_app = null;

    private static Gtk.Application make_test_app () {
        if (_test_app == null) {
            _test_app = new Gtk.Application ("dev.nogit.NoGit.WindowSuiteTest", ApplicationFlags.NON_UNIQUE);
            try {
                _test_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register test Gtk.Application: %s", e.message);
            }
        }
        return _test_app;
    }

    private static void drain_pending () {
        var ctx = GLib.MainContext.default ();
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
    }

    private static void drain_window (Gtk.Window win, int max_ms = 1500, int min_width = 0) {
        var ctx = GLib.MainContext.default ();
        win.present ();
        int default_w;
        int default_h;
        win.get_default_size (out default_w, out default_h);
        int target_w = int.max (min_width, int.max (0, default_w));
        int64 deadline = GLib.get_monotonic_time () + (int64) max_ms * 1000;
        while (GLib.get_monotonic_time () < deadline) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            if (win.get_mapped () && win.get_width () > 0 && win.get_height () > 0 &&
                (target_w == 0 || win.get_width () >= target_w)) {
                break;
            }
            Thread.usleep (10000);
        }
        for (int i = 0; i < 12; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (5000);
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

    private static void test_registry_covers_all_23_screens () {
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
            "repo_selection_view",
            "welcome_wizard",
            "clone_wizard",
            "repo_settings",
            "stage_view",
            "interactive_rebase",
            "merge_rebase_cherrypick",
            "credential_helper",
            "commit_dialog",
            "add_branch_dialog"
        };

        var reg = ScreenRegistry.SPECS;
        assert (reg.size == 23);
        assert (ScreenRegistry.SCREEN_ORDER.length == 23);
        assert (ScreenRegistry.LAUNCHER_SPEC.root_id == "launcher_window");

        var seen = new Gee.HashSet<string> ();
        foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
            seen.add (sid);
        }
        assert (seen.size == 23);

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

        if (filename == "main_standard_window.ui") {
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

    private static void test_all_ui_ids_and_types_present () {
        Theme.ensure_resources ();
        try {
            Theme.apply_dark_theme ();
        } catch (GLib.Error e) {
            error ("Failed to apply dark theme: %s", e.message);
        }
        Theme.register_icon_theme ();

        check_ui_specs ("main_standard_window.ui", {
            ExpectedWidgetSpec ("standard_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("standard_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("standard_panels_menu_section", typeof (GLib.Menu)),
            ExpectedWidgetSpec ("standard_mode_local_files_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("standard_mode_history_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("standard_mode_agents_btn", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("std_btn_add_branch", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("main_mode_stack", typeof (Gtk.Stack)),
            ExpectedWidgetSpec ("page_history", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("std_history_panel_sidebar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_panel_graph", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_graph_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_graph_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_history_panel_commit", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_panel_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_files_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_files_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_history_panel_changes", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_changes_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_history_changes_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("standard_history_branches_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_history_stashes_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_history_reflog_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_history_agents_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_graph_canvas", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("standard_history_commit_header", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("standard_history_files_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_diff_left", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("standard_diff_right", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("standard_diff_ribbon", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("page_local_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("std_local_panel_directories", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_panel_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_files_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_files_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("std_local_panel_commit", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_commit_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_panel_recent_commits", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_panel_changes", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_changes_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_local_changes_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("standard_local_dirs_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_local_files_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_local_staged_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_local_commit_text", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("standard_mini_graph", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("standard_local_diff_left", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("standard_local_diff_right", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("standard_local_diff_ribbon", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("page_agents", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("std_agents_panel_sessions", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_panel_conversation", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_conversation_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_composer_sep", typeof (Gtk.Separator)),
            ExpectedWidgetSpec ("std_agents_panel_composer", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("std_agents_prompt_scroll", typeof (Gtk.ScrolledWindow)),
            ExpectedWidgetSpec ("standard_agents_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("standard_agents_log_box", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("standard_agents_prompt_view", typeof (Gtk.TextView))
        });

        check_ui_specs ("main_log_window.ui", {
            ExpectedWidgetSpec ("log_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("log_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("log_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("log_panel_repositories", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_panel_branches", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_panel_graph", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_graph_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_graph_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("log_panel_commit", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_panel_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_panel_comments", typeof (Gtk.ScrolledWindow)),
            ExpectedWidgetSpec ("log_panel_changes", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_changes_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_changes_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("log_repos_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("log_branches_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("log_graph_filter_entry", typeof (Gtk.SearchEntry)),
            ExpectedWidgetSpec ("log_graph_canvas", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("log_commit_header", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("log_right_notebook", typeof (Gtk.Notebook)),
            ExpectedWidgetSpec ("log_files_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("log_comments_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("log_diff_left", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("log_diff_right", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("log_diff_ribbon", typeof (Gtk.DrawingArea))
        });

        check_ui_specs ("main_working_tree_window.ui", {
            ExpectedWidgetSpec ("working_tree_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("wt_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("wt_workspace_paned", typeof (Gtk.Paned)),
            ExpectedWidgetSpec ("wt_panel_repositories", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_panel_branches", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_panel_files", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_files_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_files_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("wt_panel_commit", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_commit_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_commit_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("wt_panel_changes", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_changes_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_changes_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("wt_panel_journal", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_journal_toolbar", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("wt_journal_title_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("wt_repos_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("wt_branches_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("wt_file_filter_entry", typeof (Gtk.SearchEntry)),
            ExpectedWidgetSpec ("wt_unstaged_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("wt_staged_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("wt_commit_text", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("wt_diff_left", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("wt_diff_right", typeof (Gtk.TextView)),
            ExpectedWidgetSpec ("wt_diff_ribbon", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("wt_journal_canvas", typeof (Gtk.DrawingArea))
        });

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
            ExpectedWidgetSpec ("scoped_log_branches_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("scoped_log_graph_canvas", typeof (Gtk.DrawingArea)),
            ExpectedWidgetSpec ("scoped_log_commit_header", typeof (Gtk.Box)),
            ExpectedWidgetSpec ("scoped_log_files_list", typeof (Gtk.ListBox)),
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
            ExpectedWidgetSpec ("prefs_show_welcome_check", typeof (Gtk.CheckButton)),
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

        check_ui_specs ("repo_selection_view.ui", {
            ExpectedWidgetSpec ("repo_selection_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("repo_selection_menubar", typeof (Gtk.PopoverMenuBar)),
            ExpectedWidgetSpec ("repo_sel_tab_odyssey", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("repo_sel_tab_features", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("repo_sel_tab_add", typeof (Gtk.ToggleButton)),
            ExpectedWidgetSpec ("repo_selection_search", typeof (Gtk.SearchEntry)),
            ExpectedWidgetSpec ("repo_selection_list", typeof (Gtk.ListBox)),
            ExpectedWidgetSpec ("repo_sel_open_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("repo_sel_clone_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("repo_sel_init_btn", typeof (Gtk.Button))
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
            ExpectedWidgetSpec ("stage_view_files_list", typeof (Gtk.ListBox)),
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
            ExpectedWidgetSpec ("commit_files_list", typeof (Gtk.ListBox)),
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

        check_ui_specs ("launcher_window.ui", {
            ExpectedWidgetSpec ("launcher_window", typeof (Gtk.ApplicationWindow)),
            ExpectedWidgetSpec ("launcher_status_label", typeof (Gtk.Label)),
            ExpectedWidgetSpec ("btn_open_standard_history", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_standard_local_files", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_standard_agents", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_log_window", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_working_tree_window", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_conflict_solver", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_compare_editor", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_index_editor", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_blame_window", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_investigate", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_agent_window", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_scoped_git_log", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_prefs_window", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_repo_selection_view", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_welcome_wizard", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_clone_wizard", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_repo_settings", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_stage_view", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_interactive_rebase", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_merge_rebase_cherrypick", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_credential_helper", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_commit_dialog", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("btn_open_add_branch_dialog", typeof (Gtk.Button))
        });

        // Static Gtk.Paned split checks matching realized main-window proportions
        var std_builder = new Gtk.Builder ();
        try {
            std_builder.add_from_resource ("/dev/nogit/NoGit/ui/main_standard_window.ui");
            var std_win = std_builder.get_object ("standard_window") as Gtk.Window;
            assert (std_win != null);
            drain_window (std_win, 1500, 1600);
            var hist_paned = find_vertical_paned_containing (req_widget (std_builder, "standard_diff_left"));
            assert (hist_paned != null);
            assert (hist_paned.get_position () == 425);
            assert (hist_paned.get_start_child ().get_height () >= 420);
            assert (req_widget (std_builder, "standard_graph_canvas").get_height () >= 380);
            assert (req_widget (std_builder, "standard_diff_left").get_height () >= 180);
            std_win.close ();
            drain_pending ();

            var log_builder = new Gtk.Builder ();
            log_builder.add_from_resource ("/dev/nogit/NoGit/ui/main_log_window.ui");
            var log_win = log_builder.get_object ("log_window") as Gtk.Window;
            assert (log_win != null);
            drain_window (log_win, 1500, 1600);
            var log_paned = find_vertical_paned_containing (req_widget (log_builder, "log_diff_left"));
            assert (log_paned != null);
            assert (log_paned.get_position () == 505);
            assert (log_paned.get_start_child ().get_height () >= 500);
            assert (req_widget (log_builder, "log_graph_canvas").get_height () >= 430);
            assert (req_widget (log_builder, "log_diff_left").get_height () >= 180);
            log_win.close ();
            drain_pending ();

            var wt_builder = new Gtk.Builder ();
            wt_builder.add_from_resource ("/dev/nogit/NoGit/ui/main_working_tree_window.ui");
            var wt_win = wt_builder.get_object ("working_tree_window") as Gtk.Window;
            assert (wt_win != null);
            drain_window (wt_win, 1500, 1600);
            var wt_paned = find_vertical_paned_containing (req_widget (wt_builder, "wt_diff_left"));
            assert (wt_paned != null);
            assert (wt_paned.get_position () == 310);
            assert (wt_paned.get_start_child ().get_height () >= 305);
            assert (req_widget (wt_builder, "wt_unstaged_list").get_height () >= 85);
            assert (req_widget (wt_builder, "wt_staged_list").get_height () >= 85);
            assert (req_widget (wt_builder, "wt_diff_left").get_height () >= 135);
            assert (req_widget (wt_builder, "wt_journal_canvas").get_height () >= 180);
            wt_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in static Paned layout check: %s", e.message);
        }
    }

    private static void test_all_23_screens_build_and_render () {
        var sandbox = new WindowTestSandbox ();
        try {
            var all_ids = new Gee.ArrayList<string> ();
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                all_ids.add (sid);
            }
            all_ids.add ("launcher");
            assert (all_ids.size == 24);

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
                "launcher"
            };
            foreach (string key in render_keys) {
                var win = Navigator.build_window (key, make_test_app ());
                string out_path = Path.build_filename (sandbox.tmp_dir, "%s.png".printf (key));
                Widgets.render_widget_to_png (win, out_path);
                if (key == "add_branch_dialog") {
                    assert_non_blank_png (out_path, 380, 180);
                } else {
                    assert_non_blank_png (out_path, 500, 350);
                }
                win.close ();
                drain_pending ();
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in 23-screen build/render test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void check_drawing_areas (string screen_id, string[] area_ids, ref int total) throws GLib.Error {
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

    private static void test_all_19_drawing_areas_attached () {
        var sandbox = new WindowTestSandbox ();
        try {
            int total = 0;
            check_drawing_areas ("standard_history", {
                "standard_graph_canvas",
                "standard_diff_ribbon",
                "standard_mini_graph",
                "standard_local_diff_ribbon"
            }, ref total);
            check_drawing_areas ("log_window", { "log_graph_canvas", "log_diff_ribbon" }, ref total);
            check_drawing_areas ("working_tree_window", { "wt_journal_canvas", "wt_diff_ribbon" }, ref total);
            check_drawing_areas ("conflict_solver", {
                "conflict_ribbon_left",
                "conflict_ribbon_right",
                "conflict_overview_stripe"
            }, ref total);
            check_drawing_areas ("compare_editor", {
                "compare_stripe_left",
                "compare_stripe_right",
                "compare_ribbon_center"
            }, ref total);
            check_drawing_areas ("index_editor", { "index_ribbon_left", "index_ribbon_right" }, ref total);
            check_drawing_areas ("investigate", { "investigate_nav_canvas" }, ref total);
            check_drawing_areas ("scoped_git_log", { "scoped_log_graph_canvas", "scoped_log_diff_ribbon" }, ref total);
            assert (total == 19);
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

    private static int count_drawing_areas_in_widget (Gtk.Widget root) {
        int count = 0;
        var stack = new Gee.ArrayList<Gtk.Widget> ();
        stack.add (root);
        while (stack.size > 0) {
            var w = stack.remove_at (stack.size - 1);
            if (w is Gtk.DrawingArea) {
                count++;
            }
            var ch = w.get_first_child ();
            while (ch != null) {
                stack.add (ch);
                ch = ch.get_next_sibling ();
            }
        }
        return count;
    }

    private static void test_text_tags_and_branch_swatches () {
        var sandbox = new WindowTestSandbox ();
        try {
            var std_win = Navigator.build_window ("standard_history", make_test_app ());
            var std_b = View.builder_of (std_win);
            assert (std_b != null);
            var diff_right = std_b.get_object ("standard_diff_right") as Gtk.TextView;
            assert (diff_right != null);
            var tag_table = diff_right.get_buffer ().get_tag_table ();
            assert (tag_table.lookup ("diff-added") != null);
            assert (tag_table.lookup ("diff-modified") != null);
            assert (tag_table.lookup ("diff-added-inline") != null);
            assert (tag_table.lookup ("diff-modified-inline") != null);
            assert (tag_table.lookup ("line-no") != null);
            std_win.close ();
            drain_pending ();

            var cs_win = Navigator.build_window ("conflict_solver", make_test_app ());
            var cs_b = View.builder_of (cs_win);
            assert (cs_b != null);
            var working_view = cs_b.get_object ("conflict_working_view") as Gtk.TextView;
            assert (working_view != null);
            var cs_tags = working_view.get_buffer ().get_tag_table ();
            assert (cs_tags.lookup ("diff-conflict") != null);
            assert (cs_tags.lookup ("diff-modified") != null);
            cs_win.close ();
            drain_pending ();

            var log_win = Navigator.build_window ("log_window", make_test_app ());
            var log_b = View.builder_of (log_win);
            assert (log_b != null);
            var branches_list = log_b.get_object ("log_branches_list") as Gtk.ListBox;
            assert (branches_list != null);
            int swatches = count_drawing_areas_in_widget (branches_list);
            assert (swatches >= 4);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in text tags / branch swatches test: %s", e.message);
        } finally {
            sandbox.cleanup ();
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

    private static void test_launcher_opens_all_23_screens () {
        var sandbox = new WindowTestSandbox ();
        try {
            var launcher = Navigator.build_window ("launcher", make_test_app ());
            var builder = View.builder_of (launcher);
            assert (builder != null);

            var opened = new Gee.ArrayList<Gtk.Window> ();
            View.set_open_window_hook (launcher, (child) => {
                opened.add (child);
            });

            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                var btn = builder.get_object ("btn_open_%s".printf (sid)) as Gtk.Button;
                assert (btn != null);
                btn.clicked ();
            }

            assert (opened.size == 23);
            foreach (var win in opened) {
                win.close ();
            }
            launcher.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in launcher 23-screen test: %s", e.message);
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
            assert ("launcher" in list_stdout);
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
            int bad_rc = Process.exit_status (bad_status);
            assert (bad_rc != 0);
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

            assert_non_blank_png (Path.build_filename (render_dir, "launcher.png"), 500, 350);
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                string png = Path.build_filename (render_dir, "%s.png".printf (sid));
                if (sid == "add_branch_dialog") {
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

    private static int count_listbox_rows (Gtk.ListBox listbox) {
        int count = 0;
        var row = listbox.get_first_child ();
        while (row != null) {
            if (row is Gtk.ListBoxRow) {
                count++;
            }
            row = row.get_next_sibling ();
        }
        return count;
    }

    private static Gee.ArrayList<Gtk.Widget> collect_row_widgets (Gtk.ListBox listbox) {
        var widgets = new Gee.ArrayList<Gtk.Widget> ();
        var row = listbox.get_first_child ();
        while (row != null) {
            var stack = new Gee.ArrayList<Gtk.Widget> ();
            stack.add (row);
            while (stack.size > 0) {
                var w = stack.remove_at (stack.size - 1);
                widgets.add (w);
                var ch = w.get_first_child ();
                while (ch != null) {
                    stack.add (ch);
                    ch = ch.get_next_sibling ();
                }
            }
            row = row.get_next_sibling ();
        }
        return widgets;
    }

    private static Gee.ArrayList<Gtk.CheckButton> collect_row_checkbuttons (Gtk.ListBox listbox) {
        var checks = new Gee.ArrayList<Gtk.CheckButton> ();
        foreach (var w in collect_row_widgets (listbox)) {
            var chk = w as Gtk.CheckButton;
            if (chk != null) {
                checks.add (chk);
            }
        }
        return checks;
    }

    private static int count_commit_file_icons (Gtk.ListBox listbox) {
        int icons = 0;
        foreach (var w in collect_row_widgets (listbox)) {
            var img = w as Gtk.Image;
            if (img != null && img.has_css_class ("sg-commit-file-icon")) {
                icons++;
            }
        }
        return icons;
    }

    private static void test_commit_dialog_interactions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("commit_dialog", make_test_app ());
            var builder = View.builder_of (win);
            assert (builder != null);

            var radio_local = builder.get_object ("commit_radio_local") as Gtk.CheckButton;
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListBox;
            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            var ok_btn = builder.get_object ("commit_ok_btn") as Gtk.Button;
            var push_btn = builder.get_object ("commit_push_btn") as Gtk.Button;
            var more_chk = builder.get_object ("commit_more_options_check") as Gtk.CheckButton;
            var more_rev = builder.get_object ("commit_more_options_revealer") as Gtk.Revealer;
            var info_btn = builder.get_object ("commit_info_btn") as Gtk.MenuButton;
            assert (radio_local != null && radio_staged != null && count_lbl != null);
            assert (files_list != null && msg_view != null && ok_btn != null && push_btn != null);
            assert (more_chk != null && more_rev != null && info_btn != null && info_btn.get_popover () != null);

            // The shared demo session: its README.md conflict blocks committing, with a note.
            var dlg_view = View.for_window (win) as CommitDialogView;
            var note_lbl = builder.get_object ("commit_amend_note_label") as Gtk.Label;
            assert (dlg_view != null && dlg_view.view_model.session != null && note_lbl != null);
            var session = dlg_view.view_model.session;
            var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            assert (fake != null);
            msg_view.get_buffer ().set_text ("Blocked by the conflict", -1);
            assert (!ok_btn.get_sensitive ());
            assert (note_lbl.get_visible () && "Resolve" in note_lbl.get_label ());
            msg_view.get_buffer ().set_text ("", -1);
            // Resolve it for the selection checks; restored below for the other tests.
            var saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
            saved_conflicts.set_all (fake.primary_state.conflict_by_path);
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
            bool resolved = false;
            ulong rid = session.refreshed.connect (() => { resolved = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict resolved", () => resolved && !session.is_refreshing);
            session.disconnect (rid);
            assert (dlg_view.view_model.conflict_count == 0);

            // Initially Local Changes: 10 files, all checked, message empty -> buttons disabled
            assert (radio_local.get_active ());
            assert (count_lbl.get_text () == "10 files (~10)");
            assert (count_listbox_rows (files_list) == 10);
            assert (count_commit_file_icons (files_list) == 10);
            var checks = collect_row_checkbuttons (files_list);
            assert (checks.size == 10);
            foreach (var c in checks) {
                assert (c.get_active ());
            }
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Toggle to Staged Changes -> 4 files
            radio_staged.set_active (true);
            int staged_n = count_listbox_rows (files_list);
            assert (staged_n > 0 && staged_n < 10);
            assert (count_commit_file_icons (files_list) == staged_n);
            assert (count_lbl.get_text () == "%d files (~%d)".printf (staged_n, staged_n));

            // Toggle back to Local Changes -> 10 files
            radio_local.set_active (true);
            assert (count_listbox_rows (files_list) == 10);
            assert (count_lbl.get_text () == "10 files (~10)");

            // Select menu actions: Deselect All -> 0 selected, buttons insensitive
            assert (win.activate_action_variant ("dialog.deselect_all", null));
            assert (count_lbl.get_text () == "0 of 10 files selected" || count_lbl.get_text () == "0 files (~0)");
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Enter commit message while 0 files selected -> buttons still insensitive
            msg_view.get_buffer ().set_text ("Bind Ctrl+Shift+P shortcut preset", -1);
            assert (!ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());

            // Select All -> all 10 selected + non-empty message -> Commit sensitive, Commit & Push stays disabled
            assert (win.activate_action_variant ("dialog.select_all", null));
            assert (count_lbl.get_text () == "10 files (~10)");
            assert (ok_btn.get_sensitive ());
            assert (!push_btn.get_sensitive ());
            assert (push_btn.get_tooltip_text () == "Push arrives with remotes support");

            // Uncheck one file + Invert Selection -> 1 of 10 selected
            checks = collect_row_checkbuttons (files_list);
            assert (checks.size == 10);
            checks.get (0).set_active (false);
            assert (count_lbl.get_text () == "9 of 10 files selected");
            assert (ok_btn.get_sensitive ());
            assert (win.activate_action_variant ("dialog.invert_selection", null));
            assert (count_lbl.get_text () == "1 of 10 files selected");
            assert (checks.get (0).get_active ());
            assert (!checks.get (1).get_active ());
            assert (ok_btn.get_sensitive ());

            // More Options revealer toggles
            assert (!more_rev.get_reveal_child ());
            more_chk.set_active (true);
            assert (more_rev.get_reveal_child ());
            more_chk.set_active (false);
            assert (!more_rev.get_reveal_child ());

            win.close ();
            drain_pending ();

            fake.primary_state.conflict_by_path.set_all (saved_conflicts);
            fake.primary_state.rebuild_status ();
            resolved = false;
            rid = session.refreshed.connect (() => { resolved = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict restored", () => resolved && !session.is_refreshing);
            session.disconnect (rid);
        } catch (GLib.Error e) {
            error ("Unexpected error in commit dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_add_branch_dialog_interactions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("add_branch_dialog", make_test_app ());
            var builder = View.builder_of (win);
            assert (builder != null);

            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            assert (entry != null && create_btn != null && checkout_btn != null);

            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());

            entry.set_text ("feature/vala-rewrite");
            assert (create_btn.get_sensitive ());
            assert (checkout_btn.get_sensitive ());

            entry.set_text ("   ");
            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());

            assert (win.activate_action_variant ("dialog.suggest_branch", new GLib.Variant.string ("release/4.2.x")));
            assert (entry.get_text () == "release/4.2.x");
            assert (entry.get_position () == "release/4.2.x".length);
            assert (create_btn.get_sensitive ());
            assert (checkout_btn.get_sensitive ());

            bool closed = false;
            win.close_request.connect (() => {
                closed = true;
                return false;
            });
            drain_window (win);
            entry.set_text ("   ");
            GLib.Signal.emit_by_name (entry, "activate");
            assert (!closed);
            entry.set_text ("feature/enter-submit");
            GLib.Signal.emit_by_name (entry, "activate");
            assert (closed);
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in add branch dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static WeakWindowTracker build_exercise_and_close_dialog (
        string screen_id,
        string? click_button_id = null
    ) throws GLib.Error {
        var win = Navigator.build_window (screen_id, make_test_app ());
        var builder = View.builder_of (win);
        assert (builder != null);
        var tracker = new WeakWindowTracker (win, builder);
        drain_window (win);
        if (screen_id == "commit_dialog") {
            var commit_view = View.for_window (win) as CommitDialogView;
            assert (commit_view != null);
            GLib.Object? ctrl = commit_view.view_model;
            tracker.track (commit_view);
            var files_list = builder.get_object ("commit_files_list");
            var more_chk = builder.get_object ("commit_more_options_check");
            var radio_local = builder.get_object ("commit_radio_local");
            assert (ctrl != null && files_list != null && more_chk != null && radio_local != null);
            tracker.track (ctrl);
            tracker.track (files_list);
            tracker.track (more_chk);
            tracker.track (radio_local);

            var msg_view = builder.get_object ("commit_message_view") as Gtk.TextView;
            assert (msg_view != null);
            msg_view.get_buffer ().set_text ("Test finalization", -1);
            win.activate_action_variant ("dialog.deselect_all", null);
            win.activate_action_variant ("dialog.select_all", null);
        } else if (screen_id == "add_branch_dialog") {
            var entry = builder.get_object ("add_branch_entry");
            var create_btn = builder.get_object ("add_branch_create_btn");
            assert (entry != null && create_btn != null);
            tracker.track (entry);
            tracker.track (create_btn);
            win.activate_action_variant ("dialog.suggest_branch", new GLib.Variant.string ("feature/"));
        } else if (screen_id == "standard_history") {
            var ws = View.workspace_of (win);
            assert (ws != null && ws.frames.size > 0);
            tracker.track (ws);
            tracker.track (ws.frames.get (0));
            tracker.track (builder.get_object ("standard_mode_history_btn"));
        } else if (screen_id == "conflict_solver") {
            tracker.track (builder.get_object ("conflict_view_all"));
            tracker.track (builder.get_object ("conflict_view_merge_below"));
        } else if (screen_id == "compare_editor") {
            tracker.track (builder.get_object ("compare_find_toggle"));
        }

        Gee.HashMap<string, NoGit.Core.ConflictKind>? saved_conflicts = null;
        NoGit.Services.RepositorySession? conflict_session = null;
        NoGit.Fixtures.FakeGitBackend? conflict_fake = null;
        if (screen_id == "commit_dialog" && click_button_id == "commit_ok_btn") {
            var cv = View.for_window (win) as CommitDialogView;
            if (cv != null && cv.view_model != null && cv.view_model.session != null) {
                conflict_session = cv.view_model.session;
                conflict_fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
                if (conflict_fake != null) {
                    saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
                    saved_conflicts.set_all (conflict_fake.primary_state.conflict_by_path);
                    conflict_fake.primary_state.conflict_by_path.clear ();
                    conflict_fake.primary_state.rebuild_status ();
                    bool resolved = false;
                    ulong rid = conflict_session.refreshed.connect (() => { resolved = true; });
                    conflict_session.request_refresh (NoGit.Services.RefreshScope.STATUS);
                    wait_window_cond ("demo conflict resolved", () => resolved && !conflict_session.is_refreshing);
                    conflict_session.disconnect (rid);
                }
            }
        }

        if (click_button_id != null) {
            bool closed = false;
            win.close_request.connect (() => {
                closed = true;
                return false;
            });
            var btn = builder.get_object (click_button_id) as Gtk.Button;
            assert (btn != null);
            assert (btn.get_sensitive ());
            btn.clicked ();
            wait_window_cond ("dialog closed", () => closed);
        } else {
            win.close ();
        }

        if (saved_conflicts != null && conflict_fake != null && conflict_session != null) {
            conflict_fake.primary_state.conflict_by_path.set_all (saved_conflicts);
            conflict_fake.primary_state.rebuild_status ();
            bool restored = false;
            ulong rid = conflict_session.refreshed.connect (() => { restored = true; });
            conflict_session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("demo conflict restored", () => restored && !conflict_session.is_refreshing);
            conflict_session.disconnect (rid);
        }
        return tracker;
    }

    private static void test_dialog_weak_ref_finalization () {
        var sandbox = new WindowTestSandbox ();
        try {
            var t_commit = build_exercise_and_close_dialog ("commit_dialog");
            drain_pending ();
            t_commit.assert_all_finalized ();

            var t_commit_cancel = build_exercise_and_close_dialog ("commit_dialog", "commit_cancel_btn");
            drain_pending ();
            t_commit_cancel.assert_all_finalized ();

            var t_commit_ok = build_exercise_and_close_dialog ("commit_dialog", "commit_ok_btn");
            drain_pending ();
            t_commit_ok.assert_all_finalized ();

            var t_branch = build_exercise_and_close_dialog ("add_branch_dialog");
            drain_pending ();
            t_branch.assert_all_finalized ();

            var t_branch_cancel = build_exercise_and_close_dialog ("add_branch_dialog", "add_branch_cancel_btn");
            drain_pending ();
            t_branch_cancel.assert_all_finalized ();

            var t_branch_create = build_exercise_and_close_dialog ("add_branch_dialog", "add_branch_create_btn");
            drain_pending ();
            t_branch_create.assert_all_finalized ();

            var t_std = build_exercise_and_close_dialog ("standard_history");
            drain_pending ();
            t_std.assert_all_finalized ();

            var t_conflict = build_exercise_and_close_dialog ("conflict_solver");
            drain_pending ();
            t_conflict.assert_all_finalized ();

            var t_compare = build_exercise_and_close_dialog ("compare_editor");
            drain_pending ();
            t_compare.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in dialog finalization test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static WeakWindowTracker trigger_modal_and_close (
        Gtk.Window parent,
        string expected_title,
        bool via_button,
        string action_name
    ) {
        Gtk.Window? modal_win = null;
        View.set_open_window_hook (parent, (child) => {
            modal_win = child;
        });

        if (via_button) {
            var b = View.builder_of (parent);
            assert (b != null);
            var btn = b.get_object ("std_btn_add_branch") as Gtk.Button;
            assert (btn != null);
            btn.clicked ();
        } else {
            assert (parent.activate_action_variant (action_name, null));
        }
        drain_pending ();

        assert (modal_win != null);
        assert (modal_win.get_modal ());
        assert (modal_win.get_transient_for () == parent);
        assert (modal_win.get_title () == expected_title);

        var modal_builder = View.builder_of (modal_win);
        assert (modal_builder != null);
        var tracker = new WeakWindowTracker (modal_win, modal_builder);
        modal_win.close ();
        modal_win = null;
        View.set_open_window_hook (parent, null);
        return tracker;
    }

    /* Stage 4 start-up flow: the welcome wizard stores its choice and hands over to repository
       selection, which lists the (demo) registry with lazily loaded summaries. */
    private static void test_startup_flow_screens () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();
            var wizard = Navigator.build_window ("welcome_wizard", app);
            drain_window (wizard);
            Gtk.Window? opened = null;
            View.set_open_window_hook (wizard, (child) => { opened = child; });
            var builder = View.builder_of (wizard);
            var log_card = builder.get_object ("welcome_card_log") as Gtk.ToggleButton;
            var finish = builder.get_object ("welcome_finish_btn") as Gtk.Button;
            assert (log_card != null && finish != null);
            log_card.set_active (true);
            finish.clicked ();
            drain_pending ();
            assert (opened != null);
            assert (opened.get_title () == "Select Repository - NoGit");
            var settings = Navigator.get_default ().current_services ().settings;
            assert (settings.first_run_completed);
            assert (settings.main_window_style == NoGit.Services.MainWindowStyle.LOG);

            drain_window (opened);
            var sel_builder = View.builder_of (opened);
            var list = sel_builder.get_object ("repo_selection_list") as Gtk.ListBox;
            var groups = sel_builder.get_object ("repo_selection_groups_list") as Gtk.ListBox;
            assert (count_listbox_rows (list) == 6);
            assert (count_listbox_rows (groups) == 5);
            var clone = sel_builder.get_object ("repo_sel_clone_btn") as Gtk.Button;
            assert (!clone.get_sensitive ());
            var sel_view = View.for_window (opened) as RepoSelectionView;
            assert (sel_view != null && sel_view.view_model != null);
            var first = (NoGit.ViewModels.RepoRow) sel_view.view_model.repositories.get_item (0);
            assert (first.summary_loaded && first.ahead_behind == "+5-1");
            settings.first_run_completed = false;
            settings.main_window_style = NoGit.Services.MainWindowStyle.STANDARD;
            opened.close ();
            drain_pending ();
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
            var view = View.for_window (win) as LogWindowView;
            assert (view != null && view.graph_vm != null);
            var vm = view.graph_vm;
            assert (vm.row_count > 0 && vm.selected_index == vm.head_row ());
            var canvas = View.builder_of (win).get_object ("log_graph_canvas") as Gtk.DrawingArea;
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
    private static void test_working_tree_bindings () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as WorkingTreeView;
            assert (view != null && view.working_tree_vm != null && view.journal_vm != null);
            var b = View.builder_of (win);
            var unstaged = b.get_object ("wt_unstaged_list") as Gtk.ListBox;
            var staged = b.get_object ("wt_staged_list") as Gtk.ListBox;
            assert (count_listbox_rows (unstaged) == 6 && count_listbox_rows (staged) == 4);
            assert (unstaged.get_selected_row () != null && unstaged.get_selected_row ().get_index () == 0);
            assert (staged.get_selected_row () == null);
            assert (((Gtk.Label) b.get_object ("wt_status_counts_label")).get_label () == "10 changed files");
            assert (((Gtk.Label) b.get_object ("wt_journal_tracking_label")).get_label () == "+5 ahead · 1 incoming");
            assert (((Gtk.Label) b.get_object ("wt_changes_title_label")).get_label ()
                    == "Index vs. Working Tree — console/web/templates/propulsion.html");
            // Branches: 4 local branches, then "origin (5)" and "Tags (5)".
            assert (count_listbox_rows (b.get_object ("wt_branches_list") as Gtk.ListBox) == 6);

            // Selecting a staged file moves the single selection and the diff.
            Widgets.select_row (staged, 0);
            assert (view.working_tree_vm.selected != null && view.working_tree_vm.selected.staged);
            assert (unstaged.get_selected_row () == null);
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
    private static void test_standard_window_bindings () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("standard_history", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as StandardWindowView;
            assert (view != null && view.graph_vm != null && view.working_tree_vm != null);
            var b = View.builder_of (win);
            assert (((Gtk.Label) b.get_object ("standard_head_ahead_behind")).get_label () == "+5-1");
            assert (((Gtk.Label) b.get_object ("standard_status_label")).get_label () == "Ready · History mode");
            assert (win.get_title () == "features-odyssey - NoGit (History)");
            assert (((Gtk.Label) b.get_object ("standard_mode_local_files_badge")).get_label () == "10");
            assert (((Gtk.Label) b.get_object ("std_history_push_badge")).get_label () == "5");
            assert (((Gtk.Label) b.get_object ("standard_status_right_label")).get_label ()
                    .has_suffix ("HEAD 4e1167f1 · 5 ahead, 1 behind"));
            // History: branches, all refs (4 local + 5 remote + 5 tags), stashes, reflog, graph, files.
            assert (count_listbox_rows (b.get_object ("standard_history_branches_list") as Gtk.ListBox) == 4);
            assert (count_listbox_rows (b.get_object ("standard_history_all_refs_list") as Gtk.ListBox) == 14);
            assert (count_listbox_rows (b.get_object ("standard_history_stashes_list") as Gtk.ListBox) == 2);
            assert (count_listbox_rows (b.get_object ("standard_history_reflog_list") as Gtk.ListBox) == 3);
            assert (view.graph_vm.row_count > 0 && view.details_vm.has_commit);
            var files = b.get_object ("standard_history_files_list") as Gtk.ListBox;
            assert (count_listbox_rows (files) == (int) view.files_vm.total_count && view.files_vm.total_count > 0);
            assert (((Gtk.Label) b.get_object ("std_history_changes_title_label")).get_label ().has_suffix ("(Modified)"));
            // Local Files: directories, lists, counts, commit branch.
            assert (count_listbox_rows (b.get_object ("standard_local_dirs_list") as Gtk.ListBox) == 5);
            assert (count_listbox_rows (b.get_object ("standard_local_files_list") as Gtk.ListBox) == 6);
            assert (count_listbox_rows (b.get_object ("standard_local_staged_list") as Gtk.ListBox) == 4);
            assert (((Gtk.Label) b.get_object ("std_local_files_count_label")).get_label () == "6 Working Tree · 4 Staged");
            assert (((Gtk.Label) b.get_object ("std_local_commit_branch_label")).get_label ()
                    == "feature/2284-keyboard-command-shortcuts");
            // Selecting a directory narrows the lists.
            var dirs = b.get_object ("standard_local_dirs_list") as Gtk.ListBox;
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
            var log_view = View.for_window (log) as LogWindowView;
            assert (log_view.files_vm.selected != null && log_view.files_vm.commit_oid != null);
            // Stage 4.9: title and status bar from the view models.
            var lb = View.builder_of (log);
            assert (log.get_title () == "features-odyssey - NoGit (Log)");
            assert (((Gtk.Label) lb.get_object ("log_status_activity_label")).get_label () == "Ready");
            assert (((Gtk.Label) lb.get_object ("log_status_files_label")).get_label ()
                    == "%u files".printf (log_view.files_vm.total_count));
            assert (((Gtk.Label) lb.get_object ("log_status_right_label")).get_label ()
                    == "features-odyssey · %d commits shown".printf (log_view.graph_vm.row_count));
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
            var wt_view = View.for_window (wt) as WorkingTreeView;
            assert (wt.get_title () == "features-odyssey - NoGit (Working Tree)");
            opened = null;
            View.set_open_window_hook (wt, (child) => { opened = child; });
            wt.activate_action ("repo.compare", null);
            var compare = View.for_window (opened) as CompareEditorView;
            assert (compare != null && compare.view_model.target.path == wt_view.working_tree_vm.selected.path);
            drain_window (opened);
            assert (compare.view_model.summary_text.has_suffix (")"));
            var title = View.builder_of (opened).get_object ("compare_title_label") as Gtk.Label;
            assert (title.get_label () == "Compare — propulsion.html");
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

    /* Review fixes: the real option dialog reports its check box; alerts reach the right window. */
    private static void test_confirm_dialog_and_feedback_routing () {
        var ctx = GLib.MainContext.default ();
        // The real dialog (no test handler).
        ConfirmResult? res = null;
        Confirm.ask_with_option.begin (null, "Discard changes?", "2 files", "Also discard staged changes", false,
                                       "Discard", "Cancel", (o, r) => { res = Confirm.ask_with_option.end (r); });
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
            win_a = Navigator.get_default ().build_window_for ("working_tree_window", app, new ViewContext (services, a, true, false));
            win_b = Navigator.get_default ().build_window_for ("working_tree_window", app, new ViewContext (services, b, true, false));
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
        var unstaged = new Gtk.ListBox ();
        var staged = new Gtk.ListBox ();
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
        assert (unstaged.get_selected_rows ().length () == 1);
        assert (changes.file_path == kept);
        vm.dispose_vm ();
        changes.dispose_vm ();
        services.shutdown ();
    }

    /* Review fixes (5.3): moving to a change clears an old selection; hunk commands exist as view.* actions. */
    private static void test_diff_navigation_clears_selection_and_hunk_actions () {
        var sandbox = new WindowTestSandbox ();
        try {
            var win = Navigator.build_window ("working_tree_window", make_test_app ());
            drain_window (win, 1500, 1600);
            var view = View.for_window (win) as WorkingTreeView;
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

    private static void test_main_window_triggers () {
        var sandbox = new WindowTestSandbox ();
        try {
            var app = make_test_app ();

            var wt_win = Navigator.build_window ("working_tree_window", app);
            drain_window (wt_win);
            // Repository commands are window-scoped ("repo." group), not app-wide.
            assert (wt_win.get_application ().lookup_action ("commit") == null);
            var t_wt_win = trigger_modal_and_close (wt_win, "Commit", false, "repo.commit");
            drain_pending ();
            assert (t_wt_win.builder_ref.get () == null);
            assert (t_wt_win.win_ref.get () == null);

            // With another window open, repo.commit still opens the dialog on the window it fired in
            var log_win = Navigator.build_window ("log_window", app);
            drain_window (log_win);
            var t_wt_again = trigger_modal_and_close (wt_win, "Commit", false, "repo.commit");
            drain_pending ();
            t_wt_again.assert_all_finalized ();
            assert (!log_win.activate_action_variant ("repo.commit", null));
            log_win.close ();
            wt_win.close ();
            drain_pending ();

            var std_win = Navigator.build_window ("standard_history", app);
            drain_window (std_win);
            var t_std_btn = trigger_modal_and_close (std_win, "Add Branch", true, "");
            drain_pending ();
            assert (t_std_btn.builder_ref.get () == null);
            assert (t_std_btn.win_ref.get () == null);

            var t_std_win = trigger_modal_and_close (std_win, "Add Branch", false, "repo.add_branch");
            drain_pending ();
            assert (t_std_win.builder_ref.get () == null);
            assert (t_std_win.win_ref.get () == null);
            std_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in main window trigger test: %s", e.message);
        } finally {
            sandbox.cleanup ();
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
            int checked_icons = 0;

            foreach (string filename in children) {
                if (!filename.has_suffix (".ui")) {
                    continue;
                }
                ui_count++;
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

            assert (ui_count == 15);
            assert (checked_icons > 0);
        } catch (GLib.Error e) {
            error ("Failed to scan GResource .ui files: %s", e.message);
        }
    }

    private class TestActionFlagVm : GLib.Object {
        public bool allowed { get; set; default = true; }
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
            var vctx1 = new ViewContext (services, session, true, false);
            win = Navigator.get_default ().build_window_for ("working_tree_window", null, vctx1);
            var vctx2 = new ViewContext (services, session, true, false);
            second_win = Navigator.get_default ().build_window_for ("log_window", null, vctx2);
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        var view = View.for_window (win) as WorkingTreeView;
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
        Confirm.ask_with_option.begin (win, "Discard?", "a.txt", "Also staged", false, "Discard", "Cancel", (o, r) => {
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

    private static void test_working_tree_step52_actions_menus_double_click_and_stage_dialog () {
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
                new ViewContext (services, session, true, false));
            log_win = Navigator.get_default ().build_window_for ("log_window", null,
                new ViewContext (services, session, true, false));
            std_win = Navigator.get_default ().build_window_for ("standard_local_files", null,
                new ViewContext (services, session, true, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }

        var wt_view = View.for_window (wt_win) as WorkingTreeView;
        var wt_b = View.builder_of (wt_win);
        var unstaged = wt_b.get_object ("wt_unstaged_list") as Gtk.ListBox;
        var staged = wt_b.get_object ("wt_staged_list") as Gtk.ListBox;
        assert (unstaged.get_selection_mode () == Gtk.SelectionMode.MULTIPLE);
        assert (staged.get_selection_mode () == Gtk.SelectionMode.MULTIPLE);

        // Context menu actions exist in .ui
        var wt_menu = wt_b.get_object ("wt_files_context_menu") as GLib.MenuModel;
        foreach (unowned string act in new string[] {
            "repo.stage", "repo.unstage", "repo.discard",
            "repo.compare", "repo.blame", "repo.index_editor", "repo.scoped_log", "repo.copy_path"
        }) {
            assert (menu_has_action (wt_menu, act));
        }

        // Log window registers stage/unstage/discard disabled
        var log_actions = View.repo_actions_of (log_win);
        foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
            var a = log_actions.lookup_action (name) as GLib.SimpleAction;
            assert (a != null && !a.get_enabled ());
        }

        // Standard window gates stage/unstage/discard on page_local_files
        var std_actions = View.repo_actions_of (std_win);
        assert (((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());
        var std_stack = View.builder_of (std_win).get_object ("main_mode_stack") as Gtk.Stack;
        std_stack.set_visible_child_name ("page_history");
        assert (!((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());
        std_stack.set_visible_child_name ("page_local_files");
        assert (((GLib.SimpleAction) std_actions.lookup_action ("stage")).get_enabled ());

        // Double-click (row_activated) on unstaged row 0 stages propulsion.html
        assert (count_listbox_rows (unstaged) == 6 && count_listbox_rows (staged) == 4);
        var first_row = unstaged.get_row_at_index (0);
        unstaged.row_activated (first_row);
        while (session.operations.busy || wt_view.working_tree_vm.staged_count == 4) {
            ctx.iteration (true);
        }
        assert (count_listbox_rows (unstaged) == 5 && count_listbox_rows (staged) == 5);

        // StageDialogView binds to StageDialogViewModel and stages checked files
        Gtk.Window stage_win;
        try {
            stage_win = Navigator.get_default ().build_window_for ("stage_view", null,
                new ViewContext (services, session, true, false));
        } catch (GLib.Error e) {
            error ("build stage_view failed: %s", e.message);
        }
        var stage_view = View.for_window (stage_win) as StageDialogView;
        var sb = View.builder_of (stage_win);
        assert (stage_view != null && stage_view.view_model != null);
        var stage_list = sb.get_object ("stage_view_files_list") as Gtk.ListBox;
        assert (count_listbox_rows (stage_list) == 5);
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
                new ViewContext (services, session, true, false));
            std_win = Navigator.get_default ().build_window_for ("standard_local_files", null,
                new ViewContext (services, session, true, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }

        var wt_view = View.for_window (wt_win) as WorkingTreeView;
        var wt_b = View.builder_of (wt_win);
        while (wt_view.changes_vm.busy || wt_view.changes_vm.blocks.size < 2) {
            ctx.iteration (true);
        }

        var h_stage = wt_b.get_object ("wt_hunk_stage_btn") as Gtk.Button;
        var h_unstage = wt_b.get_object ("wt_hunk_unstage_btn") as Gtk.Button;
        assert (h_stage != null && h_stage.get_sensitive ());
        assert (h_unstage != null && !h_unstage.get_sensitive ());

        // Shown like in the app (and closed at the end): windows that were never shown are not
        // released by GTK on destroy (), which the finalization check below would flag.
        std_win.present ();
        wt_win.present ();
        drain_pending ();
        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as StandardWindowView;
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
        var staged_list = wt_b.get_object ("wt_staged_list") as Gtk.ListBox;
        int prop_idx = -1;
        for (int i = 0; i < (int) wt_view.working_tree_vm.staged.get_n_items (); i++) {
            var r = (NoGit.ViewModels.WorkingFileRow) wt_view.working_tree_vm.staged.get_item ((uint) i);
            if (r.path == "console/web/templates/propulsion.html") {
                prop_idx = i;
                break;
            }
        }
        assert (prop_idx >= 0);
        staged_list.select_row (staged_list.get_row_at_index (prop_idx));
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
            assert (title == "Discard Changes?");
            assert (destructive == "Discard");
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

    private static Gtk.Button? find_button_by_name (Gtk.Widget root, string name) {
        if (root is Gtk.Button && root.get_name () == name) {
            return (Gtk.Button) root;
        }
        for (var ch = root.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
            var found = find_button_by_name (ch, name);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private delegate bool WindowCond ();

    private static void wait_window_cond (string label, owned WindowCond cond, int64 timeout_us = 5000000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + timeout_us;
        while (!cond () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        if (!cond ()) {
            error ("Timed out waiting for: %s", label);
        }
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
                new ViewContext (services, session, true, false));
            wt_win = Navigator.get_default ().build_window_for ("working_tree_window", null,
                new ViewContext (services, session, true, false));
            dlg_win = Navigator.get_default ().build_window_for ("commit_dialog", null,
                new ViewContext (services, session, true, false));
        } catch (GLib.Error e) {
            error ("build_window failed: %s", e.message);
        }
        // Shown like in the app: GTK4 frees a window on close () only once it was realized.
        std_win.present ();
        wt_win.present ();

        var std_b = View.builder_of (std_win);
        var std_view = View.for_window (std_win) as StandardWindowView;
        var wt_b = View.builder_of (wt_win);
        var wt_view = View.for_window (wt_win) as WorkingTreeView;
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

        // 1. Standard window commit box: Commit to branch label, Push check disabled, Amend prefill, Commit + graph update
        var push_chk = std_b.get_object ("std_local_commit_push_check") as Gtk.CheckButton;
        assert (push_chk != null && !push_chk.get_sensitive ());
        assert (push_chk.get_tooltip_text () == "Push arrives with remotes support");

        var std_tv = std_b.get_object ("standard_local_commit_text") as Gtk.TextView;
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
            () => !std_view.graph_vm.loading && std_view.graph_vm.row_count > 0 &&
                  std_view.graph_vm.commit_at (0).subject == "Standard box commit");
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

        // 3. CommitDialogView with session: history button visible, push button disabled, commit closes window
        var hist_btn = dlg_b.get_object ("commit_history_btn") as Gtk.MenuButton;
        var dlg_push_btn = dlg_b.get_object ("commit_push_btn") as Gtk.Button;
        var dlg_ok_btn = dlg_b.get_object ("commit_ok_btn") as Gtk.Button;
        var dlg_tv = dlg_b.get_object ("commit_message_view") as Gtk.TextView;
        assert (hist_btn != null && hist_btn.get_visible ());
        assert (dlg_push_btn != null && !dlg_push_btn.get_sensitive ());
        assert (dlg_push_btn.get_tooltip_text () == "Push arrives with remotes support");

        // Shown like in the app: GTK4 ignores close () on a window that was never realized.
        dlg_win.present ();
        drain_pending ();
        dlg_tv.get_buffer ().set_text ("Dialog session commit", -1);
        assert (dlg_ok_btn.get_sensitive ());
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

    private static void test_index_and_compare_editor_step55_round_trip () {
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
            var ie_ctx = new ViewContext (services, session, false, false);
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
            var cmp_ctx = new ViewContext (services, session, false, false);
            cmp_ctx.target = new NoGit.ViewModels.FileTarget ("note.txt");
            var cmp_win = Navigator.get_default ().build_window_for ("compare_editor", null, cmp_ctx);
            var cmp_b = View.builder_of (cmp_win);
            var cmp_view = View.for_window (cmp_win) as CompareEditorView;
            assert (cmp_view != null);
            wait_window_cond ("compare loaded", () => !cmp_view.view_model.changes.busy && cmp_view.view_model.can_edit);
            drain_window (cmp_win);

            var cmp_right = cmp_b.get_object ("compare_right_view") as Gtk.TextView;
            var cmp_edit = cmp_b.get_object ("compare_edit_toggle") as Gtk.ToggleButton;
            var cmp_save = cmp_b.get_object ("compare_save_btn") as Gtk.Button;
            var cmp_unified = cmp_b.get_object ("compare_mode_unified") as Gtk.ToggleButton;
            var cmp_side = cmp_b.get_object ("compare_mode_side") as Gtk.ToggleButton;
            var cmp_ribbon = cmp_b.get_object ("compare_ribbon_center") as Gtk.DrawingArea;
            var cmp_stripe_l = cmp_b.get_object ("compare_stripe_left") as Gtk.DrawingArea;
            var cmp_stripe_r = cmp_b.get_object ("compare_stripe_right") as Gtk.DrawingArea;
            var act_view_unified = cmp_view.view_actions.lookup_action ("view_unified") as GLib.SimpleAction;
            assert (!cmp_right.get_editable ());
            assert (cmp_edit.get_sensitive () && !cmp_save.get_sensitive ());
            assert (cmp_unified.get_sensitive () && cmp_side.get_sensitive () && act_view_unified.get_enabled ());
            assert (widget_drawn_color_count (cmp_ribbon, tmp, "ribbon_before") >= 2);
            assert (widget_drawn_color_count (cmp_stripe_l, tmp, "stripe_l_before") >= 2);

            cmp_edit.set_active (true);
            wait_window_cond ("compare edit active", () => cmp_view.view_model.editing && cmp_right.get_editable ());

            // Finding 8: mode toggle + actions disabled and ribbons/stripes blank while Compare is editing
            assert (!cmp_unified.get_sensitive () && !cmp_side.get_sensitive ());
            assert (!act_view_unified.get_enabled ());
            drain_pending ();
            assert (widget_drawn_color_count (cmp_ribbon, tmp, "ribbon_editing") == 1);
            assert (widget_drawn_color_count (cmp_stripe_l, tmp, "stripe_l_editing") == 1);
            assert (widget_drawn_color_count (cmp_stripe_r, tmp, "stripe_r_editing") == 1);

            cmp_right.get_buffer ().set_text ("line1\nline2-compare-saved\n", -1);
            assert (cmp_view.view_model.dirty && cmp_save.get_sensitive ());
            assert (cmp_win.get_title ().has_prefix ("• "));

            cmp_save.clicked ();
            wait_window_cond ("compare save finishes", () => !cmp_view.view_model.dirty && !cmp_view.view_model.saving);
            assert (!cmp_win.get_title ().has_prefix ("• "));
            assert (!cmp_right.get_buffer ().get_can_undo ());
            string disk_txt;
            FileUtils.get_contents (fpath, out disk_txt);
            assert (disk_txt == "line1\nline2-compare-saved\n");

            // Exit edit mode, then test Finding 7: refused begin_edit (binary file) resets Edit toggle off
            cmp_edit.set_active (false);
            wait_window_cond ("compare edit off",
                () => !cmp_view.view_model.editing && !cmp_view.view_model.changes.busy && cmp_unified.get_sensitive ());
            uint8[] bin_data = { 'b', 'i', 'n', 0, '!' };
            FileUtils.set_data (fpath, bin_data);
            int bin_refused = 0;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                bin_refused++;
                assert ("Binary" in body || "Cannot Edit" in title);
                return true;
            });
            cmp_edit.set_active (true);
            wait_window_cond ("refused binary begin_edit leaves toggle off",
                () => bin_refused == 1 && !cmp_view.view_model.editing && !cmp_edit.get_active ());
            Confirm.set_test_handler (null);
            assert (!cmp_right.get_editable ());

            // Re-enter edit mode cleanly, make dirty again, and confirm Discard closes window
            FileUtils.set_contents (fpath, "line1\nline2-compare-saved\n");
            cmp_view.view_model.changes.show_target (cmp_view.view_model.target);
            wait_window_cond ("compare text restored", () => !cmp_view.view_model.changes.busy && cmp_view.view_model.can_edit);
            cmp_edit.set_active (true);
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
            cmp_edit = null;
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

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        // Set by tests/meson.build to the built nogit executable.
        _cli_bin_path = Environment.get_variable ("NOGIT_CLI");

        Test.add_func ("/windows/registry_covers_all_23_screens", test_registry_covers_all_23_screens);
        Test.add_func ("/windows/ui_resources_gtk4_and_no_gtk3_classes", test_ui_resources_gtk4_and_no_gtk3_classes);
        Test.add_func ("/windows/all_ui_ids_and_types_present", test_all_ui_ids_and_types_present);
        Test.add_func ("/windows/all_23_screens_build_and_render", test_all_23_screens_build_and_render);
        Test.add_func ("/windows/all_19_drawing_areas_attached", test_all_19_drawing_areas_attached);
        Test.add_func ("/windows/standard_mode_switcher", test_standard_mode_switcher);
        Test.add_func ("/windows/text_tags_and_branch_swatches", test_text_tags_and_branch_swatches);
        Test.add_func ("/windows/conflict_solver_merge_below", test_conflict_solver_merge_below);
        Test.add_func ("/windows/launcher_opens_all_23_screens", test_launcher_opens_all_23_screens);
        Test.add_func ("/windows/cli_list_and_render_all", test_cli_list_and_render_all);
        Test.add_func ("/dialogs/commit_dialog_interactions", test_commit_dialog_interactions);
        Test.add_func ("/dialogs/add_branch_dialog_interactions", test_add_branch_dialog_interactions);
        Test.add_func ("/dialogs/dialog_weak_ref_finalization", test_dialog_weak_ref_finalization);
        Test.add_func ("/dialogs/main_window_triggers", test_main_window_triggers);
        Test.add_func ("/windows/startup_flow_screens", test_startup_flow_screens);
        Test.add_func ("/windows/log_graph_canvas", test_log_graph_canvas);
        Test.add_func ("/windows/working_tree_bindings", test_working_tree_bindings);
        Test.add_func ("/windows/standard_window_bindings", test_standard_window_bindings);
        Test.add_func ("/windows/tool_windows_open_for_selection", test_tool_windows_open_for_selection);
        Test.add_func ("/windows/operation_feedback_confirm_and_action_state",
            test_operation_feedback_confirm_and_action_state);
        Test.add_func ("/windows/confirm_dialog_and_feedback_routing", test_confirm_dialog_and_feedback_routing);
        Test.add_func ("/windows/status_lists_keep_selection_across_refresh", test_status_lists_keep_selection_across_refresh);
        Test.add_func ("/windows/diff_navigation_clears_selection_and_hunk_actions", test_diff_navigation_clears_selection_and_hunk_actions);
        Test.add_func ("/windows/working_tree_step52_actions_menus_double_click_and_stage_dialog",
            test_working_tree_step52_actions_menus_double_click_and_stage_dialog);
        Test.add_func ("/windows/diff_panes_hunk_buttons_selection_and_ribbon",
            test_diff_panes_hunk_buttons_selection_and_ribbon);
        Test.add_func ("/windows/commit_ui_box_dialog_hook_retry_and_graph_refresh",
            test_commit_ui_box_dialog_hook_retry_and_graph_refresh);
        Test.add_func ("/windows/index_and_compare_editor_step55_round_trip",
            test_index_and_compare_editor_step55_round_trip);

        return Test.run ();
    }
}
