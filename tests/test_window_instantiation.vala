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

    /* A view whose configure () fails the way a missing panel template does. */
    private class FailingConfigureView : View {
        protected override void configure () {
            configure_error = new GLib.IOError.FAILED ("scripted configure failure");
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
            "add_submodule_dialog"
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
            ExpectedWidgetSpec ("std_btn_add_branch", typeof (Gtk.Button)),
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
            ExpectedWidgetSpec ("chrome_pull_btn", typeof (Gtk.MenuButton)),
            ExpectedWidgetSpec ("chrome_log_btn", typeof (Gtk.MenuButton)),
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
        check_ui_specs ("menus/files_context.ui", {
            ExpectedWidgetSpec ("files_context_menu", typeof (GLib.Menu))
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
                ExpectedWidgetSpec ("%s_repos_list".printf (prefix), typeof (Gtk.ListView))
            });
            check_panel_specs ("branches.ui", prefix, {
                ExpectedWidgetSpec ("%s_panel_branches".printf (prefix), typeof (Gtk.Box)),
                ExpectedWidgetSpec ("%s_branches_list".printf (prefix), typeof (Gtk.ListView))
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
            ExpectedWidgetSpec ("std_history_expander_my_history", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_branches_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("std_history_expander_all_refs", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_all_refs_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("std_history_expander_stashes", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_stashes_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("std_history_expander_reflog", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_reflog_list", typeof (Gtk.ListView)),
            ExpectedWidgetSpec ("std_history_reflog_show_all_btn", typeof (Gtk.Button)),
            ExpectedWidgetSpec ("std_history_expander_recyclable", typeof (Gtk.Expander)),
            ExpectedWidgetSpec ("std_history_recyclable_list", typeof (Gtk.ListView)),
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
            assert (log_paned.get_start_child ().get_height () >= 380);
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
            var diff_right = std_b.get_object ("std_history_diff_right") as Gtk.TextView;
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
            assert (cs_tags.lookup ("conflict_unresolved") != null);
            assert (cs_tags.lookup ("conflict_resolved") != null);
            assert (cs_tags.lookup ("conflict_base") != null);
            cs_win.close ();
            drain_pending ();

            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win);
            var log_b = View.builder_of (log_win);
            assert (log_b != null);
            var branches_list = log_b.get_object ("log_branches_list") as Gtk.ListView;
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

            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                string png = Path.build_filename (render_dir, "%s.png".printf (sid));
                if (sid == "add_branch_dialog" || sid == "input_dialog" || sid == "add_submodule_dialog") {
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

    private static int count_listview_items (Gtk.ListView lv) {
        var m = lv.get_model ();
        return m != null ? (int) m.get_n_items () : 0;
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

    private static Gee.ArrayList<Gtk.Widget> collect_row_widgets (Gtk.Widget root) {
        var widgets = new Gee.ArrayList<Gtk.Widget> ();
        var stack = new Gee.ArrayList<Gtk.Widget> ();
        var ch = root.get_first_child ();
        while (ch != null) {
            stack.add (ch);
            ch = ch.get_next_sibling ();
        }
        while (stack.size > 0) {
            var w = stack.remove_at (stack.size - 1);
            widgets.add (w);
            var sub = w.get_first_child ();
            while (sub != null) {
                stack.add (sub);
                sub = sub.get_next_sibling ();
            }
        }
        return widgets;
    }

    private static Gee.ArrayList<Gtk.CheckButton> collect_row_checkbuttons (Gtk.Widget list) {
        var checks = new Gee.ArrayList<Gtk.CheckButton> ();
        foreach (var w in collect_row_widgets (list)) {
            var chk = w as Gtk.CheckButton;
            if (chk != null) {
                checks.add (chk);
            }
        }
        return checks;
    }

    private static int count_commit_file_icons (Gtk.Widget list) {
        int icons = 0;
        foreach (var w in collect_row_widgets (list)) {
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
            drain_window (win);
            var builder = View.builder_of (win);
            assert (builder != null);

            var radio_local = builder.get_object ("commit_radio_local") as Gtk.CheckButton;
            var radio_staged = builder.get_object ("commit_radio_staged") as Gtk.CheckButton;
            var count_lbl = builder.get_object ("commit_count_label") as Gtk.Label;
            var files_list = builder.get_object ("commit_files_list") as Gtk.ListView;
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
            drain_pending ();
            assert (count_listview_items (files_list) == 10);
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
            drain_pending ();
            int staged_n = count_listview_items (files_list);
            assert (staged_n > 0 && staged_n < 10);
            assert (count_commit_file_icons (files_list) == staged_n);
            assert (count_lbl.get_text () == "%d files (~%d)".printf (staged_n, staged_n));

            // Toggle back to Local Changes -> 10 files
            radio_local.set_active (true);
            drain_pending ();
            assert (count_listview_items (files_list) == 10);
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

            // Select All -> all 10 selected + non-empty message -> Commit and Commit & Push sensitive (Stage 6.4)
            assert (win.activate_action_variant ("dialog.select_all", null));
            assert (count_lbl.get_text () == "10 files (~10)");
            assert (ok_btn.get_sensitive ());
            assert (push_btn.get_sensitive ());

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
            var ab_view = View.for_window (win) as AddBranchDialogView;
            assert (builder != null && ab_view != null && ab_view.view_model != null);

            var session = ab_view.view_model.session;
            string? orig_branch = (session.head != null) ? session.head.branch : null;
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn") as Gtk.Button;
            var checkout_btn = builder.get_object ("add_branch_checkout_btn") as Gtk.Button;
            var err_lbl = builder.get_object ("add_branch_error_label") as Gtk.Label;
            assert (entry != null && create_btn != null && checkout_btn != null && err_lbl != null);

            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());
            assert (!err_lbl.get_visible ());

            entry.set_text ("feature/vala-rewrite");
            assert (create_btn.get_sensitive ());
            assert (checkout_btn.get_sensitive ());
            assert (!err_lbl.get_visible ());

            entry.set_text ("bad branch");
            assert (!create_btn.get_sensitive ());
            assert (!checkout_btn.get_sensitive ());
            assert (err_lbl.get_visible ());

            entry.set_text ("develop");
            assert (!create_btn.get_sensitive ());
            assert ("already exists" in err_lbl.get_text ());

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
            drain_pending ();
            assert (!closed);
            var fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            var saved_conflicts = new Gee.HashMap<string, NoGit.Core.ConflictKind> ();
            if (fake != null && fake.primary_state.conflict_by_path.size > 0) {
                saved_conflicts.set_all (fake.primary_state.conflict_by_path);
                fake.primary_state.conflict_by_path.clear ();
                fake.primary_state.rebuild_status ();
            }
            OperationFeedback.set_test_hook ((o, t, s, d) => {
                // Keep feedback alerts non-blocking if any error occurs.
            });
            entry.set_text ("feature/enter-submit");
            GLib.Signal.emit_by_name (entry, "activate");
            wait_window_cond ("add_branch_dialog closed after submit", () => closed);
            OperationFeedback.set_test_hook (null);
            drain_pending ();

            // Restore demo repo state cleanly for subsequent tests
            if (fake != null && orig_branch != null) {
                bool done = false;
                fake.switch_to.begin (session.info, new NoGit.Git.SwitchTarget.local (orig_branch), null, (o, r) => {
                    try { fake.switch_to.end (r); } catch (GLib.Error _e) {}
                    fake.delete_branch.begin (session.info, "feature/enter-submit", true, null, (o2, r2) => {
                        try { fake.delete_branch.end (r2); } catch (GLib.Error _e2) {}
                        done = true;
                    });
                });
                wait_window_cond ("demo branch restored", () => done);
                if (saved_conflicts.size > 0) {
                    fake.primary_state.conflict_by_path.set_all (saved_conflicts);
                    fake.primary_state.rebuild_status ();
                }
                bool refreshed = false;
                session.refresh_now.begin (
                    NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                    (o, r) => {
                        session.refresh_now.end (r);
                        refreshed = true;
                    }
                );
                wait_window_cond ("demo session refreshed", () => refreshed);
            }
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
            var ab_view = View.for_window (win) as AddBranchDialogView;
            var entry = builder.get_object ("add_branch_entry") as Gtk.Entry;
            var create_btn = builder.get_object ("add_branch_create_btn");
            assert (ab_view != null && ab_view.view_model != null && entry != null && create_btn != null);
            tracker.track (ab_view);
            tracker.track (ab_view.view_model);
            tracker.track (entry);
            tracker.track (create_btn);
            win.activate_action_variant ("dialog.suggest_branch", new GLib.Variant.string ("feature/"));
            if (click_button_id != null) {
                entry.set_text ("feature/weakref-close");
            }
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
        NoGit.Services.RepositorySession? branch_session = null;
        NoGit.Fixtures.FakeGitBackend? branch_fake = null;
        if (screen_id == "add_branch_dialog" && click_button_id == "add_branch_create_btn") {
            var ab = View.for_window (win) as AddBranchDialogView;
            if (ab != null && ab.view_model != null) {
                branch_session = ab.view_model.session;
                branch_fake = Navigator.get_default ().demo_services ().raw_backend as NoGit.Fixtures.FakeGitBackend;
            }
        }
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

        if (branch_fake != null && branch_session != null) {
            bool deleted = false;
            branch_fake.delete_branch.begin (branch_session.info, "feature/weakref-close", true, null, (o, r) => {
                try { branch_fake.delete_branch.end (r); } catch (GLib.Error _e) {}
                deleted = true;
            });
            wait_window_cond ("demo branch cleanup", () => deleted);
            bool refreshed = false;
            branch_session.refresh_now.begin (NoGit.Services.RefreshScope.REFS, (o, r) => {
                branch_session.refresh_now.end (r);
                refreshed = true;
            });
            wait_window_cond ("demo branch refs refreshed", () => refreshed);
            branch_session = null;
            branch_fake = null;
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

    /* A Working Tree window showing the repository at `path`, or null. */
    private static Gtk.Window? find_main_window_for (string path) {
        string want = NoGit.Core.PathUtil.canonical_path (path);
        foreach (var w in Gtk.Window.list_toplevels ()) {
            var v = View.for_window (w);
            if (v == null || v.screen_id != "working_tree_window" || v.context == null || v.context.session == null) {
                continue;
            }
            var root = v.context.session.info.work_tree ?? v.context.session.info.git_dir;
            if (root.get_path () != null && NoGit.Core.PathUtil.canonical_path (root.get_path ()) == want) {
                return w;
            }
        }
        return null;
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
            // Branches: 4 local branches, then "origin (5)" and "Tags (5)".
            assert (count_listview_items (b.get_object ("wt_branches_list") as Gtk.ListView) == 6);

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
            // History: branches, all refs (4 local + 5 remote + 5 tags), stashes, reflog, graph, files.
            assert (count_listview_items (b.get_object ("std_history_branches_list") as Gtk.ListView) == 4);
            assert (count_listview_items (b.get_object ("std_history_all_refs_list") as Gtk.ListView) == 14);
            assert (count_listview_items (b.get_object ("std_history_stashes_list") as Gtk.ListView) == 2);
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
            var t_log_commit = trigger_modal_and_close (log_win, "Commit", false, "repo.commit");
            drain_pending ();
            t_log_commit.assert_all_finalized ();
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

        // Context menu actions exist in .ui
        var wt_menu = wt_b.get_object ("files_context_menu") as GLib.MenuModel;
        foreach (unowned string act in new string[] {
            "repo.stage", "repo.unstage", "repo.discard",
            "repo.compare", "repo.blame", "repo.index_editor", "repo.scoped_log", "repo.copy_path"
        }) {
            assert (menu_has_action (wt_menu, act));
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

    private static void run_git_step56 (string dir, string subcmd) throws GLib.Error {
        int st;
        string out_s, err_s;
        Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), subcmd), out out_s, out err_s, out st);
        if (st != 0) {
            error ("git %s failed: %s", subcmd, err_s);
        }
    }

    private static string git_out_step56 (string dir, string subcmd) throws GLib.Error {
        int st;
        string out_s, err_s;
        Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), subcmd), out out_s, out err_s, out st);
        if (st != 0) {
            error ("git %s failed: %s", subcmd, err_s);
        }
        return out_s.strip ();
    }

    private static void test_branches_step56_dialog_menus_switch_rename_delete_and_stash () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-branch56-XXXXXX");
            run_git_step56 (tmp, "init -q -b main");
            run_git_step56 (tmp, "config user.name 'Win Test'");
            run_git_step56 (tmp, "config user.email 'win@example.com'");
            string data_path = Path.build_filename (tmp, "data.txt");
            FileUtils.set_contents (data_path, "v1\n");
            run_git_step56 (tmp, "add data.txt");
            run_git_step56 (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out_step56 (tmp, "rev-parse HEAD");

            // Unmerged topic branch from c1
            run_git_step56 (tmp, "checkout -q -b unmerged");
            FileUtils.set_contents (Path.build_filename (tmp, "topic.txt"), "topic\n");
            run_git_step56 (tmp, "add topic.txt");
            run_git_step56 (tmp, "commit -q -m 'c3 unmerged'");

            // Back to main with c2 changing data.txt
            run_git_step56 (tmp, "checkout -q main");
            FileUtils.set_contents (data_path, "v2\n");
            run_git_step56 (tmp, "commit -q -am 'c2 main'");

            // Configured remote ref for tracking branch switch
            run_git_step56 (tmp, "config remote.origin.url https://example.invalid/repo.git");
            run_git_step56 (tmp, "config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'");
            run_git_step56 (tmp, "update-ref refs/remotes/origin/srv-fix " + c1_hex);

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("branch56 session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.branches_vm != null);
            wait_window_cond ("graph & branches loaded",
                () => std_view.graph_vm.row_count >= 2 && std_view.branches_vm.local_branches.get_n_items () >= 2);
            drain_window (win);

            // 1. Select c1 in graph & open Add Branch via repo.add_branch -> creates at c1 without checkout
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;

            Gtk.Window? opened_ab = null;
            View.set_open_window_hook (win, (child) => {
                opened_ab = child;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_branch", null));
            wait_window_cond ("add_branch_dialog opened", () => opened_ab != null);
            var ab_view = View.for_window (opened_ab) as AddBranchDialogView;
            var ab_b = View.builder_of (opened_ab);
            assert (ab_view != null && ab_view.view_model != null && ab_b != null);
            assert (ab_view.view_model.start_point == c1_hex);
            var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
            var ab_create = ab_b.get_object ("add_branch_create_btn") as Gtk.Button;
            var ab_err = ab_b.get_object ("add_branch_error_label") as Gtk.Label;
            assert (ab_entry != null && ab_create != null && ab_err != null);
            ab_entry.set_text ("bad branch");
            assert (!ab_create.get_sensitive () && ab_err.get_visible ());
            ab_entry.set_text ("created/at-c1");
            assert (ab_create.get_sensitive () && !ab_err.get_visible ());
            bool ab_closed = false;
            opened_ab.close_request.connect (() => { ab_closed = true; return false; });
            ab_create.clicked ();
            wait_window_cond ("add_branch_dialog closed after create", () => ab_closed);
            wait_window_cond ("created/at-c1 visible in branches", () => std_view.branches_vm.has_local_branch ("created/at-c1"));
            assert (git_out_step56 (tmp, "rev-parse created/at-c1") == c1_hex);
            assert (git_out_step56 (tmp, "rev-parse --abbrev-ref HEAD") == "main");
            opened_ab = null;
            ab_view = null;
            ab_b = null;
            View.set_open_window_hook (win, null);

            // 2. Double-click branch row in Branches list to switch
            var br_list = b.get_object ("std_history_branches_list") as Gtk.ListView;
            assert (br_list != null);
            int target_pos = -1;
            for (uint i = 0; i < std_view.branches_vm.local_branches.get_n_items (); i++) {
                var br = std_view.branches_vm.local_branches.get_item (i) as NoGit.ViewModels.BranchRow;
                if (br != null && br.name == "created/at-c1") {
                    target_pos = (int) i;
                    break;
                }
            }
            assert (target_pos >= 0);
            br_list.activate ((uint) target_pos);
            wait_window_cond ("switched via double-click", () => session.head != null && session.head.branch == "created/at-c1");

            // Current branch delete disabled action check + unmerged branch delete with confirmation
            var repo_grp = View.repo_actions_of (win);
            assert (repo_grp != null);
            var del_cur_act = repo_grp.lookup_action ("delete_current_branch");
            assert (del_cur_act != null && !del_cur_act.get_enabled ());

            int del_asks = 0;
            bool saw_force = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                del_asks++;
                if (destructive == "Force Delete") {
                    saw_force = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.delete_branch", new GLib.Variant.string ("unmerged")));
            wait_window_cond ("unmerged branch force-deleted",
                () => !std_view.branches_vm.has_local_branch ("unmerged") && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (del_asks == 2 && saw_force);

            // 3. Rename branch via InputDialogView (Finding 8 nit)
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "created/renamed";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.rename_branch", new GLib.Variant.string ("created/at-c1")));
            wait_window_cond ("branch renamed",
                () => session.head.branch == "created/renamed" && !std_view.branches_vm.has_local_branch ("created/at-c1"));
            InputDialogView.set_test_handler (null);

            // 4. Switch remote branch via All Refs list double-click, then prompt when local exists
            var exp_all = b.get_object ("std_history_expander_all_refs") as Gtk.Expander;
            if (exp_all != null) {
                exp_all.set_expanded (true);
                drain_window (win);
            }
            var all_refs = b.get_object ("std_history_all_refs_list") as Gtk.ListView;
            assert (all_refs != null);
            uint n_local = std_view.branches_vm.local_branches.get_n_items ();
            int rem_pos = -1;
            for (uint i = 0; i < std_view.branches_vm.remote_branches.get_n_items (); i++) {
                var br = std_view.branches_vm.remote_branches.get_item (i) as NoGit.ViewModels.BranchRow;
                if (br != null && br.name == "origin/srv-fix") {
                    rem_pos = (int) (n_local + i);
                    break;
                }
            }
            assert (rem_pos >= 0);
            all_refs.activate ((uint) rem_pos);
            wait_window_cond ("remote tracking branch created & switched",
                () => session.head.branch == "srv-fix" && !session.operations.busy);

            // Nit 8: when local 'srv-fix' already tracks 'origin/srv-fix', switching from main offers
            // "Switch to 'srv-fix'" as default or "Create With Another Name…".
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched to main before remote re-check",
                () => session.head.branch == "main" && !session.operations.busy);

            bool saw_existing_choice = false;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                saw_existing_choice = (def_btn == 2 && ("Switch to 'srv-fix'" in buttons[2]));
                return def_btn;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_remote", new GLib.Variant.string ("origin/srv-fix")));
            wait_window_cond ("switched to existing tracking branch srv-fix",
                () => session.head.branch == "srv-fix" && !session.operations.busy && saw_existing_choice);
            Confirm.set_choose_test_handler (null);

            int rem_prompts = 0;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                return 1;   // "Create With Another Name…"
            });
            InputDialogView.set_test_handler ((ivm) => {
                rem_prompts++;
                assert ("srv-fix" in ivm.banner_subtitle);
                ivm.value = "srv-fix-2";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_remote", new GLib.Variant.string ("origin/srv-fix")));
            wait_window_cond ("alternate local tracking branch switched",
                () => session.head.branch == "srv-fix-2" && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            assert (rem_prompts == 1);

            // 5. Dirty file triggers WOULD_OVERWRITE -> confirm Stash and Switch -> switches and saves stash
            FileUtils.set_contents (data_path, "dirty local modification\n");
            bool saw_stash_offer = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch" && "data.txt" in body) {
                    saw_stash_offer = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("stash and switch completed",
                () => session.head.branch == "main" && !session.operations.busy && saw_stash_offer);
            Confirm.set_test_handler (null);
            assert (git_out_step56 (tmp, "stash list") != "");

            // 6. Graph detached checkout with warning confirmation
            bool saw_detach = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                saw_detach = ("detached" in body && destructive == "Check Out");
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.checkout_commit", new GLib.Variant.string (c1_hex)));
            wait_window_cond ("detached checkout completed",
                () => session.head.detached && NoGit.Core.Oid.equal (session.head.oid, NoGit.Core.Oid.parse (c1_hex)) && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (saw_detach);

            win.close ();
            services.shutdown ();
            win = null;
            b = null;
            std_view = null;
            br_list = null;
            all_refs = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.6 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_branches_step56_review_stash_and_errors () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-branch56rev-XXXXXX");
            run_git_step56 (tmp, "init -q -b main");
            run_git_step56 (tmp, "config user.name 'Win Rev Test'");
            run_git_step56 (tmp, "config user.email 'rev@example.com'");
            string data_path = Path.build_filename (tmp, "data.txt");
            FileUtils.set_contents (data_path, "v1\n");
            run_git_step56 (tmp, "add data.txt");
            run_git_step56 (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out_step56 (tmp, "rev-parse HEAD");

            // Branch with untracked-conflict file
            run_git_step56 (tmp, "checkout -q -b has-untr");
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "from-branch\n");
            run_git_step56 (tmp, "add untr.txt");
            run_git_step56 (tmp, "commit -q -m 'add untr'");

            // Back to main with c2 modifying data.txt
            run_git_step56 (tmp, "checkout -q main");
            FileUtils.set_contents (data_path, "v2\n");
            run_git_step56 (tmp, "commit -q -am 'c2 main'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("rev56 cli session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null);
            wait_window_cond ("rev56 graph loaded", () => std_view.graph_vm.row_count >= 2);
            drain_window (win);

            // Finding 1: Add Branch at older commit (c1) -> Create and switch -> Stash and Switch
            FileUtils.set_contents (data_path, "dirty-for-create\n");
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;

            Gtk.Window? opened_ab = null;
            View.set_open_window_hook (win, (child) => { opened_ab = child; });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_branch", null));
            wait_window_cond ("rev56 add_branch_dialog opened", () => opened_ab != null);
            var ab_b = View.builder_of (opened_ab);
            var ab_entry = ab_b.get_object ("add_branch_entry") as Gtk.Entry;
            var ab_chk_btn = ab_b.get_object ("add_branch_checkout_btn") as Gtk.Button;
            assert (ab_entry != null && ab_chk_btn != null);
            ab_entry.set_text ("created/stash-switch");
            bool ab_closed = false;
            opened_ab.close_request.connect (() => { ab_closed = true; return false; });

            bool saw_create_stash = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch" && "data.txt" in body) {
                    saw_create_stash = true;
                }
                return true;
            });
            ab_chk_btn.clicked ();
            wait_window_cond ("create-and-switch stashed and closed dialog",
                () => ab_closed && saw_create_stash && session.head.branch == "created/stash-switch" && !session.operations.busy);
            Confirm.set_test_handler (null);
            View.set_open_window_hook (win, null);
            assert (git_out_step56 (tmp, "rev-parse created/stash-switch") == c1_hex);
            assert ("Before switching" in git_out_step56 (tmp, "stash list"));

            // Finding 2 (untracked blocker): untracked untr.txt blocks switch to has-untr -> stash -u -> in stash@{0}^3
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched back to main", () => session.head.branch == "main" && !session.operations.busy);
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "local-untracked\n");
            bool saw_untracked_note = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch"
                    && "untr.txt" in body
                    && "Untracked files untr.txt will be stashed too" in body) {
                    saw_untracked_note = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("has-untr")));
            wait_window_cond ("untracked stash and switch completed",
                () => session.head.branch == "has-untr" && !session.operations.busy && saw_untracked_note);
            Confirm.set_test_handler (null);
            assert (git_out_step56 (tmp, "show stash@{0}^3:untr.txt") == "local-untracked");

            // Finding 3: Unsuppressed direct ops.switch_to still triggers OperationFeedback alert on WOULD_OVERWRITE
            assert (((Gtk.Widget) win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("main")));
            wait_window_cond ("switched back to main for finding 3",
                () => session.head.branch == "main" && !session.operations.busy);
            FileUtils.set_contents (Path.build_filename (tmp, "untr.txt"), "unsuppressed-untracked\n");
            int ow_alerts = 0;
            bool saw_ow_error = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                ow_alerts++;
                if (outcome.error is NoGit.Core.GitError.WOULD_OVERWRITE) {
                    saw_ow_error = true;
                }
            });
            NoGit.Services.OpOutcome? direct_out = null;
            session.operations.switch_to.begin (new NoGit.Git.SwitchTarget.local ("has-untr"), false, false, (o, r) => {
                direct_out = session.operations.switch_to.end (r);
            });
            wait_window_cond ("unsuppressed switch_to triggered feedback alert",
                () => direct_out != null && ow_alerts == 1 && saw_ow_error);
            OperationFeedback.set_test_hook (null);

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            drain_pending ();

            // Finding 2 (post-stash forced failure alert): fake-backed window shows "Your changes were stashed..."
            var fake = new NoGit.Fixtures.FakeGitBackend ();
            var f_settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var f_services = new NoGit.Services.AppServices (fake, f_settings, null, 0, false, false);
            NoGit.Services.RepositorySession? f_sess = null;
            f_services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { f_sess = f_services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("fake rev56 session ready",
                () => f_sess != null && f_sess.refs != null && f_sess.head != null && !f_sess.is_refreshing);
            var st = fake.primary_state;
            st.conflict_by_path.clear ();
            st.rebuild_status ();
            var f_ctx = new ViewContext (f_services, f_sess, false);
            var f_win = Navigator.get_default ().build_window_for ("standard_history", null, f_ctx);

            // Commit a file on a new branch, switch back to orig, dirty that file, and fail post-stash switch_to
            string orig_br = st.head.branch;
            bool prep_done = false;
            fake.create_branch.begin (f_sess.info, "fail-target", orig_br, true, null, (o, r) => {
                try { fake.create_branch.end (r); } catch (GLib.Error e) { error (e.message); }
                st.worktree_files.set ("stash_fail.txt", new GLib.Bytes ("v2\n".data));
                st.index_files.set ("stash_fail.txt", new GLib.Bytes ("v2\n".data));
                st.rebuild_status ();
                fake.commit.begin (f_sess.info, new NoGit.Git.CommitRequest () { message = "add stash_fail" }, null, (o2, r2) => {
                    try { fake.commit.end (r2); } catch (GLib.Error e) { error (e.message); }
                    fake.switch_to.begin (f_sess.info, new NoGit.Git.SwitchTarget.local (orig_br), null, (o3, r3) => {
                        try { fake.switch_to.end (r3); } catch (GLib.Error e) { error (e.message); }
                        prep_done = true;
                    });
                });
            });
            wait_window_cond ("fake branch prep done", () => prep_done);
            st.worktree_files.set ("stash_fail.txt", new GLib.Bytes ("dirty\n".data));
            st.rebuild_status ();
            bool f_ref = false;
            f_sess.refresh_now.begin (NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS, (o, r) => {
                f_sess.refresh_now.end (r);
                f_ref = true;
            });
            wait_window_cond ("fake session refreshed", () => f_ref);

            bool saw_stashed_fail_alert = false;
            int stashes_before = st.stashes.size;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if ("Your changes were stashed as 'Before switching' (stash@{0}); the switch failed:" in summary) {
                    saw_stashed_fail_alert = true;
                }
            });
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch") {
                    fake.fail_next (new NoGit.Core.GitError.FAILED ("forced post-stash switch error"), "switch_to");
                    return true;
                }
                return false;
            });
            assert (((Gtk.Widget) f_win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("fail-target")));
            wait_window_cond ("post-stash forced failure alert shown",
                () => saw_stashed_fail_alert && st.stashes.size == stashes_before + 1 && !f_sess.operations.busy);
            OperationFeedback.set_test_hook (null);
            Confirm.set_test_handler (null);

            // R2: When stash_push saved nothing (clean worktree), failed retry must NOT claim stash@{0} was saved
            bool f_ref2 = false;
            f_sess.refresh_now.begin (NoGit.Services.RefreshScope.STATUS | NoGit.Services.RefreshScope.STASHES, (o, r) => {
                f_sess.refresh_now.end (r);
                f_ref2 = true;
            });
            wait_window_cond ("fake clean refresh done", () => f_ref2);

            int stashes_before_noop = st.stashes.size;
            bool saw_clean_fail_alert = false;
            bool wrongly_claimed_stash = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if ("stash@{0}" in summary || "Your changes were stashed" in summary) {
                    wrongly_claimed_stash = true;
                }
                if ("forced clean post-stash error" in summary && title == "Switching branch Failed") {
                    saw_clean_fail_alert = true;
                }
            });
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Stash and Switch") {
                    fake.fail_next (new NoGit.Core.GitError.FAILED ("forced clean post-stash error"), "switch_to");
                    return true;
                }
                return false;
            });
            fake.fail_next (
                new NoGit.Core.GitError.WOULD_OVERWRITE (
                    "error: Your local changes to the following files would be overwritten by checkout:\n\tstash_fail.txt\nAborting"
                ),
                "switch_to"
            );
            assert (((Gtk.Widget) f_win).activate_action_variant ("repo.switch_branch", new GLib.Variant.string ("fail-target")));
            wait_window_cond ("clean post-stash forced failure alert shown",
                () => saw_clean_fail_alert && st.stashes.size == stashes_before_noop && !f_sess.operations.busy);
            assert (!wrongly_claimed_stash);
            OperationFeedback.set_test_hook (null);
            Confirm.set_test_handler (null);

            f_win.close ();
            f_services.shutdown ();
            f_win = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.6 review test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            OperationFeedback.set_test_hook (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_tags_and_stashes_step57_dialogs_menus_and_show_changes () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-tagstash57-XXXXXX");
            run_git_step56 (tmp, "init -q -b main");
            run_git_step56 (tmp, "config user.name 'Tag Stash Test'");
            run_git_step56 (tmp, "config user.email 'tagstash@example.com'");
            string f_path = Path.build_filename (tmp, "app.txt");
            FileUtils.set_contents (f_path, "v1\n");
            run_git_step56 (tmp, "add app.txt");
            run_git_step56 (tmp, "commit -q -m 'c1 initial'");
            string c1_hex = git_out_step56 (tmp, "rev-parse HEAD");

            FileUtils.set_contents (f_path, "v2\n");
            run_git_step56 (tmp, "commit -q -am 'c2 update'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step57 cli session ready",
                () => session != null && session.refs != null && session.head != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.branches_vm != null);
            wait_window_cond ("step57 graph loaded", () => std_view.graph_vm.row_count >= 2);
            drain_window (win);

            var repo_grp = View.repo_actions_of (win);
            var apply_act = repo_grp.lookup_action ("apply_stash");
            var save_act = repo_grp.lookup_action ("save_stash");
            assert (apply_act != null && !apply_act.get_enabled ());
            assert (save_act != null && !save_act.get_enabled ());   // Finding 3: disabled on clean tree

            // 1. Add annotated tag at selected graph commit (c1) via repo.add_tag
            int c1_row = std_view.graph_vm.row_of_oid (c1_hex);
            assert (c1_row >= 0);
            std_view.graph_vm.selected_index = c1_row;
            InputDialogView.set_test_handler ((ivm) => {
                assert (c1_hex.substring (0, 8) in ivm.banner_subtitle);
                ivm.value = "v1.0-graph";
                ivm.message = "Tagged from graph";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.add_tag", null));
            wait_window_cond ("v1.0-graph tag visible", () => std_view.branches_vm.tags.get_n_items () == 1 && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            assert (git_out_step56 (tmp, "cat-file -t v1.0-graph") == "tag");
            assert (git_out_step56 (tmp, "rev-parse v1.0-graph^{commit}") == c1_hex);

            // Create lightweight tag via repo.create_tag_at and delete with Confirm via repo.delete_tag
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "v0.1-lw";
                assert (ivm.can_accept);
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.create_tag_at", new GLib.Variant.string (c1_hex)));
            wait_window_cond ("v0.1-lw created", () => std_view.branches_vm.tags.get_n_items () == 2 && !session.operations.busy);
            InputDialogView.set_test_handler (null);

            bool saw_del_tag_confirm = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if ("v0.1-lw" in title && destructive == "Delete") {
                    saw_del_tag_confirm = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.delete_tag", new GLib.Variant.string ("v0.1-lw")));
            wait_window_cond ("v0.1-lw deleted",
                () => std_view.branches_vm.tags.get_n_items () == 1 && !session.operations.busy && saw_del_tag_confirm);
            Confirm.set_test_handler (null);

            // 2. Save Stash with untracked file via repo.save_stash -> enables repo.apply_stash
            FileUtils.set_contents (f_path, "v2-stashed-edit\n");
            FileUtils.set_contents (Path.build_filename (tmp, "untr57.txt"), "untracked57\n");
            bool dirty_sync = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                dirty_sync = true;
            });
            wait_window_cond ("dirty status enables save_stash", () => dirty_sync && save_act.get_enabled ());
            InputDialogView.set_test_handler ((ivm) => {
                assert (ivm.show_check1 && ivm.show_check2 && ivm.allow_empty_entry);
                ivm.value = "Step 5.7 stash";
                ivm.check1_active = true;   // Include untracked files
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.save_stash", null));
            wait_window_cond ("stash saved", () => std_view.branches_vm.has_stashes && !session.operations.busy);
            InputDialogView.set_test_handler (null);
            assert (apply_act.get_enabled ());
            assert (!save_act.get_enabled ());
            assert (!FileUtils.test (Path.build_filename (tmp, "untr57.txt"), FileTest.EXISTS));

            // 3. Stashes list double-click / "Show Changes" loads real commit & includes -u untracked files (Findings 5 & 6)
            var exp_st = b.get_object ("std_history_expander_stashes") as Gtk.Expander;
            if (exp_st != null) {
                exp_st.set_expanded (true);
                drain_window (win);
            }
            var stash_list = b.get_object ("std_history_stashes_list") as Gtk.ListView;
            assert (stash_list != null && count_listview_items (stash_list) >= 1);
            Gtk.Window? opened_log = null;
            View.set_open_window_hook (win, (child) => {
                opened_log = child;
            });
            stash_list.activate (0);
            wait_window_cond ("log window opened for stash changes", () => opened_log != null);
            var log_v = View.for_window (opened_log) as MainWindowView;
            assert (log_v != null && log_v.details_vm != null && log_v.files_vm != null);
            wait_window_cond ("stash commit details loaded in log window",
                () => log_v.details_vm.details != null && log_v.files_vm.total_count >= 2);
            assert (log_v.details_vm.author == "Tag Stash Test");
            assert (log_v.details_vm.details.commit.parents.size == 3);
            assert ("parents " in log_v.details_vm.parents_text);
            bool saw_tracked_in_stash = false;
            bool saw_untr_in_stash = false;
            for (uint fi = 0; fi < log_v.files_vm.files.get_n_items (); fi++) {
                var fr = log_v.files_vm.files.get_item (fi) as NoGit.ViewModels.FileRow;
                if (fr != null && fr.path == "app.txt") saw_tracked_in_stash = true;
                if (fr != null && fr.path == "untr57.txt") saw_untr_in_stash = true;
            }
            assert (saw_tracked_in_stash && saw_untr_in_stash);
            View.set_open_window_hook (win, null);
            opened_log.close ();
            opened_log = null;
            log_v = null;
            drain_pending ();

            // 4. Stash untracked collision via pop alerts STASH_UNTRACKED_EXISTS without Conflict Solver, then Apply & Drop (Findings 2 & 4)
            FileUtils.set_contents (Path.build_filename (tmp, "untr57.txt"), "local-existing\n");
            string stash0_target = "0|%s".printf (std_view.branches_vm.stash_at (0).oid.hex);
            bool saw_untr_alert = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if (outcome.error is NoGit.Core.GitError.STASH_UNTRACKED_EXISTS
                    && title == "Untracked Files Not Restored"
                    && "untr57.txt" in summary
                    && !("Conflict Solver" in summary)) {
                    saw_untr_alert = true;
                }
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.pop_stash_index", new GLib.Variant.string (stash0_target)));
            wait_window_cond ("stash untracked exists alerted cleanly",
                () => saw_untr_alert && std_view.branches_vm.has_stashes && !session.operations.busy);
            OperationFeedback.set_test_hook (null);
            string app_after_uerr = "";
            FileUtils.get_contents (f_path, out app_after_uerr);
            assert (app_after_uerr == "v2-stashed-edit\n");
            run_git_step56 (tmp, "checkout -- app.txt");
            FileUtils.remove (Path.build_filename (tmp, "untr57.txt"));

            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, can_btn) => {
                assert ("Step 5.7 stash" in body);
                return 1;   // "Apply"
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.apply_stash", null));
            wait_window_cond ("stash applied without drop",
                () => FileUtils.test (Path.build_filename (tmp, "untr57.txt"), FileTest.EXISTS)
                   && std_view.branches_vm.has_stashes && !session.operations.busy);
            Confirm.set_choose_test_handler (null);

            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                return ("Step 5.7 stash" in body && destructive == "Drop");
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.drop_stash_index", new GLib.Variant.string (stash0_target)));
            wait_window_cond ("stash dropped cleanly", () => !std_view.branches_vm.has_stashes && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (!apply_act.get_enabled ());

            // 5. Pop conflicting stash -> leaves conflict, keeps stash, alert points at Conflict Solver
            FileUtils.remove (Path.build_filename (tmp, "untr57.txt"));
            FileUtils.set_contents (f_path, "stash-conflict-side\n");
            InputDialogView.set_test_handler ((ivm) => {
                ivm.value = "Conflicting stash";
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.save_stash", null));
            wait_window_cond ("second stash saved", () => std_view.branches_vm.has_stashes && !session.operations.busy);
            InputDialogView.set_test_handler (null);

            FileUtils.set_contents (f_path, "head-conflict-side\n");
            run_git_step56 (tmp, "commit -q -am 'c3 conflict'");
            bool refreshed_c3 = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                refreshed_c3 = true;
            });
            wait_window_cond ("c3 refreshed", () => refreshed_c3);

            string conflict_target = "0|%s".printf (std_view.branches_vm.stash_at (0).oid.hex);
            bool saw_conflict_alert = false;
            OperationFeedback.set_test_hook ((outcome, title, summary, details) => {
                if (outcome.error is NoGit.Core.GitError.STASH_CONFLICT
                    && "Conflict Solver" in summary) {
                    saw_conflict_alert = true;
                }
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.pop_stash_index", new GLib.Variant.string (conflict_target)));
            wait_window_cond ("stash pop conflict alerted with Conflict Solver",
                () => saw_conflict_alert && std_view.branches_vm.has_stashes && !session.operations.busy);
            OperationFeedback.set_test_hook (null);
            assert ("UU app.txt" in git_out_step56 (tmp, "status --short"));

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            b = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.7 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            InputDialogView.set_test_handler (null);
            OperationFeedback.set_test_hook (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void collect_menu_actions (
        GLib.MenuModel m,
        Gee.HashMap<string, string?> actions,
        Gee.ArrayList<string> labels
    ) {
        for (int i = 0; i < m.get_n_items (); i++) {
            string? lbl = null;
            if (m.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl) && lbl != null) {
                labels.add (lbl);
                string? act = null;
                m.get_item_attribute (i, GLib.Menu.ATTRIBUTE_ACTION, "s", out act);
                actions.set (lbl, act);
            }
            var sub = m.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null) {
                collect_menu_actions (sub, actions, labels);
            }
            var sec = m.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null) {
                collect_menu_actions (sec, actions, labels);
            }
        }
    }

    private static void test_history_step58_context_menu_reset_revert_abort_undo_and_recyclable () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-step58-XXXXXX");
            run_git_step56 (tmp, "init -q -b main");
            run_git_step56 (tmp, "config user.name 'Step 5.8 User'");
            run_git_step56 (tmp, "config user.email 'step58@example.com'");
            string f_path = Path.build_filename (tmp, "app.txt");
            FileUtils.set_contents (f_path, "base\n");
            run_git_step56 (tmp, "add app.txt");
            run_git_step56 (tmp, "commit -q -m 'c1 base'");
            string c1_hex = git_out_step56 (tmp, "rev-parse HEAD");

            // Configure origin/main pointing to c1 so ahead == 0 disables repo.undo_commit
            run_git_step56 (tmp, "update-ref refs/remotes/origin/main HEAD");
            run_git_step56 (tmp, "config branch.main.remote origin");
            run_git_step56 (tmp, "config branch.main.merge refs/heads/main");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new NoGit.Services.AppServices (cli, settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step58 cli session ready",
                () => session != null && session.status != null && !session.is_refreshing);

            var ctx = new ViewContext (services, session, false);
            var win = Navigator.get_default ().build_window_for ("standard_history", null, ctx);
            var b = View.builder_of (win);
            var std_view = View.for_window (win) as MainWindowView;
            assert (std_view != null && std_view.graph_vm != null && std_view.window_vm != null);
            wait_window_cond ("step58 initial graph loaded", () => std_view.graph_vm.row_count >= 1);
            drain_window (win);

            var repo_grp = View.repo_actions_of (win);
            var undo_act = repo_grp.lookup_action ("undo_commit");
            var cherry_act = repo_grp.lookup_action ("cherry_pick_commit");
            var abort_act = repo_grp.lookup_action ("abort_operation");
            var revert_act = repo_grp.lookup_action ("revert");
            var reset_act = repo_grp.lookup_action ("reset_commit");
            var view_grp = std_view.view_actions;
            var rec_act = view_grp != null ? view_grp.lookup_action ("show_recyclable") : null;
            var abort_btn = b.get_object ("standard_abort_btn") as Gtk.Button;
            assert (undo_act != null && cherry_act != null && abort_act != null && revert_act != null && reset_act != null && rec_act != null);
            assert (abort_btn != null && !abort_btn.get_visible ());
            assert (cherry_act.get_enabled ());
            assert (!undo_act.get_enabled ());   // ahead == 0 on origin/main

            // Add commit c2 and c3 (divergent edits) so ahead > 0 enables undo_commit
            FileUtils.set_contents (f_path, "side-a\n");
            run_git_step56 (tmp, "commit -q -am 'c2 side a'");
            string c2_hex = git_out_step56 (tmp, "rev-parse HEAD");
            FileUtils.set_contents (f_path, "side-b\n");
            run_git_step56 (tmp, "commit -q -am 'c3 side b'");
            bool synced_c3 = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_c3 = true; }
            );
            wait_window_cond ("step58 c3 synced and undo enabled",
                () => synced_c3 && undo_act.get_enabled () && std_view.graph_vm.row_count == 3);

            // 1. Inspect GraphCanvas context menu items (selects row first; normal vs HEAD row differ)
            var canvas = b.get_object ("std_history_graph_canvas") as Gtk.DrawingArea;
            assert (canvas != null);
            var g_menu = canvas.get_data<GLib.Menu> ("nogit-graph-menu");
            assert (g_menu != null);
            int c2_row_init = std_view.graph_vm.row_of_oid (c2_hex);
            assert (c2_row_init >= 0);
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, c2_row_init));
            assert (std_view.graph_vm.selected_index == c2_row_init);
            var menu_labels = new Gee.ArrayList<string> ();
            var menu_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, menu_actions, menu_labels);
            foreach (string expected in new string[] {
                "Check Out…", "Create Branch Here…", "Create Tag Here…",
                "Reset Current Branch Here", "Soft", "Mixed", "Hard…",
                "Revert Commit", "Cherry-Pick", "Copy Commit ID", "Copy Message"
            }) {
                assert (expected in menu_labels);
            }
            assert (menu_labels.index_of ("Check Out…") < menu_labels.index_of ("Create Branch Here…"));
            assert (menu_actions.get ("Soft") == "repo.reset_commit");
            assert (menu_actions.get ("Mixed") == "repo.reset_commit");
            assert (menu_actions.get ("Hard…") == "repo.reset_commit");
            assert (menu_actions.get ("Revert Commit") == "repo.revert_commit");

            // HEAD row keeps Soft / Mixed insensitive (no action) and Hard… enabled
            int head_r = std_view.graph_vm.head_row ();
            assert (head_r >= 0 && GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, head_r));
            var head_labels = new Gee.ArrayList<string> ();
            var head_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, head_actions, head_labels);
            assert (head_actions.get ("Soft") == null);
            assert (head_actions.get ("Mixed") == null);
            assert (head_actions.get ("Hard…") == "repo.reset_commit");
            assert (head_actions.get ("Revert Commit") == "repo.revert_commit");

            // 2. Undo Last Commit preserves existing typed draft and reports commit box placement in summary
            assert (std_view.commit_box_vm != null);
            std_view.commit_box_vm.message = "Next WIP draft";
            assert (((Gtk.Widget) win).activate_action_variant ("repo.undo_commit", null));
            wait_window_cond ("undo soft-reset completed",
                () => session.head.oid != null && session.head.oid.hex == c2_hex && !session.operations.busy);
            assert (git_out_step56 (tmp, "rev-parse HEAD") == c2_hex);
            assert ("M  app.txt" in git_out_step56 (tmp, "status --short"));
            assert (std_view.commit_box_vm.message == "c3 side b\n\nNext WIP draft");
            assert ("commit box" in std_view.window_vm.activity_text);
            std_view.commit_box_vm.message = "";

            // Commit c3 back cleanly so c3 can be discarded & checked via hard reset
            run_git_step56 (tmp, "commit -q -m 'c3 re-added'");
            string c3_new_hex = git_out_step56 (tmp, "rev-parse HEAD");
            FileUtils.set_contents (f_path, "dirty-uncommitted\n");
            bool synced_dirty = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_dirty = true; }
            );
            wait_window_cond ("dirty before hard reset",
                () => synced_dirty && std_view.graph_vm.has_working_tree_row && std_view.graph_vm.commit_count == 3);

            // 3. Hard reset via repo.reset_commit names uncommitted change count & leaving commits, logs head_before
            int rec_before = session.operations.log.records.size;
            bool saw_hard_confirm = false;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                if (destructive == "Hard Reset"
                    && "1 uncommitted change" in body
                    && "2 commits will leave branch 'main'" in body) {
                    saw_hard_confirm = true;
                }
                return true;
            });
            assert (((Gtk.Widget) win).activate_action_variant (
                "repo.reset_commit", new GLib.Variant.string ("hard|" + c1_hex)
            ));
            wait_window_cond ("hard reset finished",
                () => session.head.oid != null && session.head.oid.hex == c1_hex
                   && !session.operations.busy && saw_hard_confirm);
            assert (git_out_step56 (tmp, "rev-parse HEAD") == c1_hex);
            Confirm.set_test_handler (null);
            assert (session.operations.log.records.size > rec_before);
            var last_rec = session.operations.log.records.get (session.operations.log.records.size - 1);
            assert (last_rec.head_before != null && last_rec.head_before.hex == c3_new_hex);
            assert (last_rec.head_after != null && last_rec.head_after.hex == c1_hex);

            // 4. Show Recyclable Commits (view.show_recyclable) reveals & dims reset commits, recovers via branch
            wait_window_cond ("graph hides reset commits by default",
                () => !std_view.graph_vm.loading && std_view.graph_vm.row_of_oid (c3_new_hex) < 0);
            assert (((Gtk.Widget) win).activate_action_variant ("view.show_recyclable", null));
            wait_window_cond ("show_recyclable reveals orphaned commit",
                () => std_view.graph_vm.show_recyclable
                   && !std_view.graph_vm.loading
                   && std_view.graph_vm.row_of_oid (c3_new_hex) >= 0);
            int rec_row = std_view.graph_vm.row_of_oid (c3_new_hex);
            assert (std_view.graph_vm.is_recyclable_at (rec_row));
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, rec_row));
            var rec_labels = new Gee.ArrayList<string> ();
            var rec_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, rec_actions, rec_labels);
            assert (rec_labels.index_of ("Restore as Branch…") < rec_labels.index_of ("Check Out Detached"));

            // 5. Conflicting revert via repo.revert turns REVERTING (disables reset_commit), offers Abort Revert, restores CLEAN
            run_git_step56 (tmp, "reset --hard " + c3_new_hex);
            bool synced_reapply = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.STATUS | NoGit.Services.RefreshScope.REFS,
                (o, r) => { session.refresh_now.end (r); synced_reapply = true; }
            );
            wait_window_cond ("reapplied c3_new before conflicting revert",
                () => synced_reapply && std_view.graph_vm.row_of_oid (c2_hex) >= 0);

            int c2_row = std_view.graph_vm.row_of_oid (c2_hex);
            std_view.graph_vm.selected_index = c2_row;
            assert (revert_act.get_enabled ());
            assert (((Gtk.Widget) win).activate_action_variant ("repo.revert", null));
            wait_window_cond ("conflicting revert enters REVERTING and shows Abort Revert",
                () => session.state == NoGit.Core.RepoState.REVERTING
                   && std_view.window_vm.activity_text == "Revert in progress"
                   && abort_btn.get_visible ()
                   && abort_btn.get_label () == "Abort Revert"
                   && !undo_act.get_enabled ()
                   && !reset_act.get_enabled ());

            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                return "Abort Revert" in title;
            });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.abort_operation", null));
            wait_window_cond ("abort_operation restores CLEAN state",
                () => session.state == NoGit.Core.RepoState.CLEAN
                   && !abort_btn.get_visible ()
                   && std_view.window_vm.activity_text != "Revert in progress"
                   && reset_act.get_enabled ()
                   && !session.operations.busy);
            Confirm.set_test_handler (null);

            // 6. Merge commit row disables Revert Commit in context menu and repo.revert action (Finding 4 & 5)
            run_git_step56 (tmp, "checkout -q -b side58 " + c1_hex);
            FileUtils.set_contents (Path.build_filename (tmp, "side58.txt"), "side\n");
            run_git_step56 (tmp, "add side58.txt");
            run_git_step56 (tmp, "commit -q -m 'side branch commit'");
            run_git_step56 (tmp, "checkout -q main");
            run_git_step56 (tmp, "merge -q --no-ff side58 -m 'Merge side58'");
            string merge_hex = git_out_step56 (tmp, "rev-parse HEAD");
            bool synced_merge = false;
            session.refresh_now.begin (
                NoGit.Services.RefreshScope.HEAD | NoGit.Services.RefreshScope.REFS | NoGit.Services.RefreshScope.STATUS,
                (o, r) => { session.refresh_now.end (r); synced_merge = true; }
            );
            wait_window_cond ("merge commit loaded in graph",
                () => synced_merge && !std_view.graph_vm.loading && std_view.graph_vm.row_of_oid (merge_hex) >= 0);
            int merge_row = std_view.graph_vm.row_of_oid (merge_hex);
            assert (GraphCanvas.populate_menu_for_row (std_view.graph_vm, g_menu, merge_row));
            var merge_labels = new Gee.ArrayList<string> ();
            var merge_actions = new Gee.HashMap<string, string?> ();
            collect_menu_actions (g_menu, merge_actions, merge_labels);
            assert (merge_actions.get ("Revert Commit") == null);
            assert (!revert_act.get_enabled ());

            win.close ();
            services.shutdown ();
            win = null;
            std_view = null;
            b = null;
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.8 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_repo_settings_and_init_window () {
        string? tmp = null;
        var nav = Navigator.get_default ();
        var orig_nav_services = nav.services;
        try {
            tmp = DirUtils.make_tmp ("nogit-win-step59-XXXXXX");
            string repo = Path.build_filename (tmp, "main-repo");
            DirUtils.create_with_parents (repo, 0755);
            run_git_step56 (repo, "init -q -b main");
            run_git_step56 (repo, "config user.name 'Seed'");
            run_git_step56 (repo, "config user.email 'seed@example.com'");
            FileUtils.set_contents (Path.build_filename (repo, "a.txt"), "hi\n");
            run_git_step56 (repo, "add a.txt");
            run_git_step56 (repo, "commit -q -m 'initial'");

            var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), settings, null, 0, false, false);
            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            wait_window_cond ("step59 cli session ready",
                () => session != null && session.config != null && !session.is_refreshing);

            // Part A: repo_settings dialog opened from repo.repo_settings action saves Identity + Remotes
            var ctx = new ViewContext (services, session, false);
            var win = nav.build_window_for ("standard_history", null, ctx);
            drain_window (win);

            Gtk.Window? settings_win = null;
            View.set_open_window_hook (win, (child) => { settings_win = child; });
            assert (((Gtk.Widget) win).activate_action_variant ("repo.repo_settings", null));
            drain_pending ();
            assert (settings_win != null);
            var sv = View.for_window (settings_win) as RepoSettingsView;
            assert (sv != null && sv.view_model != null);
            drain_window (settings_win);

            var sb = View.builder_of (settings_win);
            assert (sb != null);
            // Tag-group and credential-helper widgets are live in Stage 8
            var cred_w = sb.get_object ("repo_settings_cred_helper_toggle") as Gtk.Widget;
            var tag_en_w = sb.get_object ("repo_settings_tag_group_enable") as Gtk.Widget;
            var tag_rel_w = sb.get_object ("repo_settings_tag_release_pattern") as Gtk.Widget;
            assert (cred_w != null && cred_w.get_sensitive ());
            assert (tag_en_w != null && tag_en_w.get_sensitive ());
            assert (tag_rel_w != null && tag_rel_w.get_sensitive ());

            // Identity tab: save user.name + user.email -> persists to .git/config and closes dialog
            var name_entry = sb.get_object ("repo_settings_user_name_entry") as Gtk.Entry;
            var email_entry = sb.get_object ("repo_settings_user_email_entry") as Gtk.Entry;
            var ok_btn = sb.get_object ("repo_settings_ok_btn") as Gtk.Button;
            name_entry.set_text ("Step59 Window");
            email_entry.set_text ("win59@example.com");
            ok_btn.clicked ();
            wait_window_cond ("repo_settings identity saved and closed",
                () => session.config.get_string ("user.name") == "Step59 Window"
                   && session.config.get_string ("user.email") == "win59@example.com"
                   && !settings_win.get_visible ());
            assert (git_out_step56 (repo, "config --local --get user.name") == "Step59 Window");

            // Re-open repo_settings -> Remotes tab: Add -> Rename & Set URL -> Remove
            settings_win = null;
            assert (((Gtk.Widget) win).activate_action_variant ("repo.repo_settings", null));
            drain_pending ();
            assert (settings_win != null);
            drain_window (settings_win);
            sb = View.builder_of (settings_win);
            var tabs_list = sb.get_object ("repo_settings_tabs_list") as Gtk.ListBox;
            tabs_list.select_row (tabs_list.get_row_at_index (3));
            drain_pending ();

            var r_add_btn = sb.get_object ("repo_settings_remote_add_btn") as Gtk.Button;
            var r_rem_btn = sb.get_object ("repo_settings_remote_remove_btn") as Gtk.Button;
            var r_name_entry = sb.get_object ("repo_settings_remote_name_entry") as Gtk.Entry;
            var r_url_entry = sb.get_object ("repo_settings_remote_url_entry") as Gtk.Entry;
            var r_apply_btn = sb.get_object ("repo_settings_remote_apply_btn") as Gtk.Button;

            r_add_btn.clicked ();
            r_name_entry.set_text ("origin");
            r_url_entry.set_text ("not a valid url");
            assert (!r_apply_btn.get_sensitive ());
            r_url_entry.set_text ("https://example.com/app59.git");
            assert (r_apply_btn.get_sensitive ());
            r_apply_btn.clicked ();
            wait_window_cond ("remote origin added",
                () => session.config.get_string ("remote.origin.url") == "https://example.com/app59.git"
                   && !session.operations.busy);
            assert ("https://example.com/app59.git" in git_out_step56 (repo, "remote -v"));

            r_name_entry.set_text ("mirror");
            r_url_entry.set_text ("git@example.com:team/app59.git");
            assert (r_apply_btn.get_sensitive ());
            r_apply_btn.clicked ();
            wait_window_cond ("remote renamed and url updated",
                () => session.config.get_string ("remote.mirror.url") == "git@example.com:team/app59.git"
                   && !session.operations.busy);

            string? remove_confirm_body = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                remove_confirm_body = body;
                return true;
            });
            assert (r_rem_btn.get_sensitive ());
            r_rem_btn.clicked ();
            wait_window_cond ("remote mirror removed",
                () => session.config.get_string ("remote.mirror.url") == null && !session.operations.busy);
            Confirm.set_test_handler (null);
            assert (remove_confirm_body != null && "upstream configuration" in remove_confirm_body);

            // Finding 4: unapplied remote edits warn on OK, Cancel keeps open, Apply & Close applies and closes
            var r_ok_btn = sb.get_object ("repo_settings_ok_btn") as Gtk.Button;
            r_name_entry.set_text ("unapplied");
            r_url_entry.set_text ("https://example.com/unapplied.git");
            string? unapplied_title = null;
            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, cancel_btn) => {
                unapplied_title = title;
                return cancel_btn;
            });
            r_ok_btn.clicked ();
            wait_window_cond ("unapplied remote prompt canceled", () => unapplied_title != null);
            Confirm.set_choose_test_handler (null);
            assert (unapplied_title == "Unapplied Remote Edits");
            assert (settings_win.get_visible ());
            assert (session.config.get_string ("remote.unapplied.url") == null);

            Confirm.set_choose_test_handler ((title, body, buttons, def_btn, cancel_btn) => 0);
            r_ok_btn.clicked ();
            wait_window_cond ("unapplied remote applied and dialog closed",
                () => session.config.get_string ("remote.unapplied.url") == "https://example.com/unapplied.git"
                   && !settings_win.get_visible ());
            Confirm.set_choose_test_handler (null);
            drain_pending ();

            win.close ();
            services.shutdown ();
            drain_pending ();

            // Part B: Repository → Init… refuses a nested folder unless confirmed, offers Open for a
            // repository root, and creates & opens a fresh folder in the configured main window style.
            string nested_dir = Path.build_filename (repo, "nested-sub");
            DirUtils.create_with_parents (nested_dir, 0755);
            var init_settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            init_settings.main_window_style = NoGit.Services.MainWindowStyle.WORKING_TREE;
            var init_services = new NoGit.Services.AppServices (new NoGit.Git.CliBackend (), init_settings, null, 0, false, false);
            nav.services = init_services;

            string? seen_init_title = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                seen_init_title = title;
                return false;
            });
            bool nested_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, nested_dir, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                nested_done = true;
            });
            wait_window_cond ("nested init refused", () => nested_done);
            Confirm.set_test_handler (null);
            assert (seen_init_title == "Folder Already Inside a Repository");
            assert (!FileUtils.test (Path.build_filename (nested_dir, ".git"), FileTest.EXISTS));

            // An existing repository root: Cancel changes nothing.
            seen_init_title = null;
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                seen_init_title = title;
                return false;
            });
            bool root_cancel_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, repo + "/", init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                root_cancel_done = true;
            });
            wait_window_cond ("existing root init prompt shown", () => root_cancel_done);
            Confirm.set_test_handler (null);
            assert (seen_init_title == "Folder Is Already a Repository");
            assert (init_services.registry.entries.get_n_items () == 0);

            // Confirming "Open Repository" opens the existing repository in a Working Tree window.
            Confirm.set_test_handler ((title, body, destructive, opt_label, ref opt_checked) => {
                assert (title == "Folder Is Already a Repository");
                return true;
            });
            NoGit.UI.RepositoryActions.init_path.begin (null, repo, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
            });
            wait_window_cond ("existing root opens in a Working Tree window", () => find_main_window_for (repo) != null);
            Confirm.set_test_handler (null);
            assert (init_services.registry.entries.get_n_items () == 1);
            drain_pending ();
            foreach (var w in Gtk.Window.list_toplevels ()) {
                if (w is Gtk.ApplicationWindow && w.get_visible ()) {
                    w.close ();
                }
            }
            drain_pending ();

            // A fresh folder outside any repository: created, registered, and opened in the main window.
            string fresh_dir = Path.build_filename (tmp, "fresh-step59");
            DirUtils.create_with_parents (fresh_dir, 0755);
            bool init_done = false;
            NoGit.UI.RepositoryActions.init_path.begin (null, fresh_dir, init_services, (o, r) => {
                NoGit.UI.RepositoryActions.init_path.end (r);
                init_done = true;
            });
            wait_window_cond ("init opens the fresh repository in a Working Tree window", () => {
                return init_done && find_main_window_for (fresh_dir) != null;
            });
            assert (FileUtils.test (Path.build_filename (fresh_dir, ".git"), FileTest.EXISTS));
            assert (init_services.registry.entries.get_n_items () == 2);

            var opened_main = find_main_window_for (fresh_dir);
            opened_main.close ();
            init_services.shutdown ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Step 5.9 window test failed: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            nav.services = orig_nav_services;
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    /* Review Finding 1: commit file lists with >200 files show an overflow hint and filter finds #250. */
    private static void test_commit_file_list_overflow_hint () {
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = Path.build_filename (sandbox.tmp_dir, "overflow_files_repo");
            DirUtils.create_with_parents (tmp, 0755);
            run_git_step56 (tmp, "init -q -b main");
            run_git_step56 (tmp, "config user.name 'Test User'");
            run_git_step56 (tmp, "config user.email 'test@example.com'");
            for (int i = 1; i <= 250; i++) {
                FileUtils.set_contents (Path.build_filename (tmp, "file_%03d.txt".printf (i)), "n=%d\n".printf (i));
            }
            run_git_step56 (tmp, "add -A");
            run_git_step56 (tmp, "commit -q -m '250 files'");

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


    private static WeakWindowTracker run_credential_dialog_layouts_step () throws GLib.Error {
        var win = Navigator.build_window ("credential_helper", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as CredentialDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var url_lbl = b.get_object ("cred_url_label") as Gtk.Label;
        var url_entry = b.get_object ("cred_url_entry") as Gtk.Entry;
        var prov_dd = b.get_object ("cred_provider_dropdown") as Gtk.DropDown;
        var user_entry = b.get_object ("cred_username_entry") as Gtk.Entry;
        var pass_lbl = b.get_object ("cred_password_label") as Gtk.Label;
        var pass_entry = b.get_object ("cred_password_entry") as Gtk.Entry;
        var rem_check = b.get_object ("cred_remember_check") as Gtk.CheckButton;
        var host_box = b.get_object ("cred_host_key_box") as Gtk.Box;
        var fp_lbl = b.get_object ("cred_fingerprint_label") as Gtk.Label;
        var auth_btn = b.get_object ("cred_auth_btn") as Gtk.Button;

        // 1. Default credentials layout
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.CREDENTIALS);
        assert (url_lbl.get_visible () && url_entry.get_visible ());
        assert (prov_dd.get_visible () && user_entry.get_visible ());
        assert (pass_entry.get_visible () && rem_check.get_visible ());
        assert (!host_box.get_visible ());

        // 2. SSH key passphrase layout
        var ssh_info = NoGit.Git.CredentialPrompt.classify (
            "Enter passphrase for key '/home/user/.ssh/id_ed25519': ");
        view.view_model.apply_prompt (ssh_info);
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.SSH_PASSPHRASE);
        assert (url_lbl.get_label () == "SSH Key:");
        assert (url_entry.get_text () == "/home/user/.ssh/id_ed25519");
        assert (!prov_dd.get_visible () && !user_entry.get_visible ());
        assert (!rem_check.get_visible ());
        assert (pass_lbl.get_label () == "Passphrase:");

        // 3. SSH host-key confirmation layout (first connection vs changed host key)
        var hk_info = NoGit.Git.CredentialPrompt.classify (
            "The authenticity of host 'example.org (1.2.3.4)' can't be established.\n" +
            "ED25519 key fingerprint is SHA256:AbCdEf123456.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])?");
        view.view_model.apply_prompt (hk_info);
        assert (view.view_model.layout == NoGit.ViewModels.CredentialDialogLayout.HOST_KEY_CONFIRM);
        assert (host_box.get_visible ());
        assert ("example.org" in fp_lbl.get_label ());
        assert ("SHA256:AbCdEf123456" in fp_lbl.get_label ());
        assert (!url_entry.get_visible ());
        assert (!pass_entry.get_visible () && !rem_check.get_visible ());
        assert (auth_btn.get_label () == "Accept");
        var cancel_btn = b.get_object ("cred_cancel_btn") as Gtk.Button;
        assert (cancel_btn != null && cancel_btn.get_label () == "Reject");
        assert (!view.view_model.host_key_changed);

        var changed_hk = NoGit.Git.CredentialPrompt.classify (
            "REMOTE HOST IDENTIFICATION HAS CHANGED! " +
            "The fingerprint for the ED25519 key sent by host 'example.org' is SHA256:DeadBeef.\n" +
            "Are you sure you want to continue connecting (yes/no/[fingerprint])?");
        view.view_model.apply_prompt (changed_hk);
        assert (view.view_model.host_key_changed);

        win.close ();
        return tracker;
    }

    private static void test_credential_dialog_layouts () {
        var sandbox = new WindowTestSandbox ();
        try {
            var tracker = run_credential_dialog_layouts_step ();
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in credential dialog test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }


    private static WeakWindowTracker exercise_push_dialog_once () throws GLib.Error {
        var win = Navigator.build_window ("push_dialog", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as PushDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var lease_chk = b.get_object ("push_force_lease_check") as Gtk.CheckButton;
        var lease_box = b.get_object ("push_lease_warning_box") as Gtk.Widget;
        var ok_btn = b.get_object ("push_ok_btn") as Gtk.Button;
        var remote_dd = b.get_object ("push_remote_dropdown") as Gtk.DropDown;
        assert (lease_chk != null && lease_box != null && ok_btn != null && remote_dd != null);
        assert (!lease_chk.get_active ());
        assert (!lease_box.get_visible ());
        lease_chk.set_active (true);
        assert (lease_box.get_visible ());
        assert (ok_btn.get_sensitive ());

        win.close ();
        return tracker;
    }

    private static void test_push_dialog_and_commit_push_window () {
        var sandbox = new WindowTestSandbox ();
        try {
            // 1. Push dialog opens, toggles warning, finalizes cleanly
            var tracker = exercise_push_dialog_once ();
            drain_pending ();
            tracker.assert_all_finalized ();

            // 2. Standard Local push checkbox enabled + Commit & Push dialog button works & keeps commit on push error
            var std_win = Navigator.build_window ("standard_local_files", make_test_app ());
            drain_window (std_win, 1500, 1600);
            var std_b = View.builder_of (std_win);
            var std_view = View.for_window (std_win) as MainWindowView;
            assert (std_view != null && std_view.commit_box_vm != null);
            var std_push_chk = std_b.get_object ("std_local_commit_push_check") as Gtk.CheckButton;
            assert (std_push_chk != null && std_push_chk.get_sensitive ());

            // Check remote actions registered & delete_remote_head_branch disabled
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var repo_grp = View.repo_actions_of (log_win);
            assert (repo_grp != null);
            assert (repo_grp.has_action ("push") && repo_grp.has_action ("push_to"));
            assert (repo_grp.has_action ("push_tag") && repo_grp.has_action ("delete_remote_tag"));
            assert (repo_grp.has_action ("delete_remote_branch"));
            assert (repo_grp.has_action ("delete_remote_head_branch"));
            assert (!repo_grp.get_action_enabled ("delete_remote_head_branch"));

            // Resolve conflict and open commit_dialog; reject push on remote to verify commit stays saved
            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            assert (fake != null);
            var session = std_view.commit_box_vm.session;
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
            fake.primary_state.push_rejection_reason = "protected branch";
            fake.reset_counts ();

            bool refreshed = false;
            ulong rid = session.refreshed.connect (() => { refreshed = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("conflict cleared", () => refreshed && !session.is_refreshing);
            session.disconnect (rid);

            string? hook_summary = null;
            OperationFeedback.set_test_hook ((outc, title, sum, det) => {
                hook_summary = sum;
            });

            var commit_dlg = View.open_from (std_win, "commit_dialog", true);
            assert (commit_dlg != null);
            drain_window (commit_dlg);
            var cb = View.builder_of (commit_dlg);
            var msg_view = cb.get_object ("commit_message_view") as Gtk.TextView;
            var push_btn = cb.get_object ("commit_push_btn") as Gtk.Button;
            assert (msg_view != null && push_btn != null);
            msg_view.get_buffer ().set_text ("Commit before rejected push", -1);
            assert (push_btn.get_sensitive ());
            NoGit.Core.Oid head_before_commit = session.head.oid;

            push_btn.clicked ();
            wait_window_cond ("push failure alert after commit", () => hook_summary != null);
            assert (!NoGit.Core.Oid.equal (session.head.oid, head_before_commit)); // commit stayed!
            assert ("saved locally" in hook_summary);
            assert (fake.push_calls == 1);

            OperationFeedback.set_test_hook (null);
            wait_window_cond ("push op finished", () => !session.operations.busy);
            log_win.close ();
            std_win.close ();
            drain_pending ();

            // 3. Working Tree push-after-commit checkbox + branch pill
            fake.reset_state ();
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
            fake.reset_counts ();
            bool reset_refreshed = false;
            ulong rrid = session.refreshed.connect (() => { reset_refreshed = true; });
            session.request_refresh (NoGit.Services.RefreshScope.STATUS);
            wait_window_cond ("wt push status ready", () => reset_refreshed && !session.is_refreshing);
            session.disconnect (rrid);

            var wt_win = Navigator.get_default ().build_window_for (
                "working_tree_window",
                make_test_app (),
                new ViewContext (demo_services, session, false)
            );
            drain_window (wt_win, 1500, 1600);
            var wt_b = View.builder_of (wt_win);
            var wt_view = View.for_window (wt_win) as MainWindowView;
            assert (wt_view != null && wt_view.commit_box_vm != null);
            var wt_branch_lbl = wt_b.get_object ("wt_commit_branch_label") as Gtk.Label;
            var wt_push_chk = wt_b.get_object ("wt_commit_push_check") as Gtk.CheckButton;
            var wt_msg = wt_b.get_object ("wt_commit_text") as Gtk.TextView;
            var wt_commit_btn = wt_b.get_object ("wt_commit_btn") as Gtk.Button;
            assert (wt_branch_lbl != null && wt_branch_lbl.get_label () != "");
            assert (wt_push_chk != null && wt_push_chk.get_sensitive ());
            wt_push_chk.set_active (true);
            wt_msg.get_buffer ().set_text ("WT commit and push", -1);
            wait_window_cond ("wt commit button sensitive", () => wt_commit_btn.get_sensitive ());
            wt_commit_btn.clicked ();
            wait_window_cond ("wt push-after-commit completes", () => fake.push_calls == 1 && !session.operations.busy);
            wt_win.close ();

            fake.reset_state ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in push dialog & commit+push test: %s", e.message);
        } finally {
            OperationFeedback.set_test_hook (null);
            var ds = Navigator.get_default ().demo_services ();
            var fb = ds.raw_backend as NoGit.Fixtures.FakeGitBackend;
            if (fb != null) {
                fb.reset_state ();
                fb.reset_counts ();
            }
            sandbox.cleanup ();
        }
    }

    private static WeakWindowTracker exercise_pull_dialog_once () throws GLib.Error {
        var win = Navigator.build_window ("pull_dialog", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as PullDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        var mode_dd = b.get_object ("pull_mode_dropdown") as Gtk.DropDown;
        var auto_chk = b.get_object ("pull_autostash_check") as Gtk.CheckButton;
        var ok_btn = b.get_object ("pull_ok_btn") as Gtk.Button;
        assert (mode_dd != null && auto_chk != null && ok_btn != null);
        assert (ok_btn.get_sensitive ());
        mode_dd.set_selected (2);
        assert (view.view_model.selected_mode () == NoGit.Git.PullMode.FF_ONLY);
        auto_chk.set_active (true);
        assert (view.view_model.autostash);

        win.close ();
        return tracker;
    }

    private static void reset_demo_session (
        NoGit.Fixtures.FakeGitBackend fake,
        NoGit.Services.RepositorySession session,
        bool clear_conflicts = true
    ) {
        fake.reset_state ();
        fake.reset_counts ();
        if (clear_conflicts) {
            fake.primary_state.conflict_by_path.clear ();
            fake.primary_state.rebuild_status ();
        }
        bool refreshed = false;
        session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        wait_window_cond ("reset demo session refreshed", () => refreshed && !session.is_refreshing);
    }

    private static void test_pull_dialog_toolbar_and_sync_window () {
        var sandbox = new WindowTestSandbox ();
        try {
            // 1. Pull dialog opens, toggles options, finalizes cleanly
            var tracker = exercise_pull_dialog_once ();
            drain_pending ();
            tracker.assert_all_finalized ();

            // 2. Log window toolbar Pull (ff-only diverged -> Merge/Rebase choice -> Merge) + Sync
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var repo_grp = View.repo_actions_of (log_win);
            assert (repo_grp != null && repo_grp.has_action ("pull") && repo_grp.has_action ("pull_dialog") && repo_grp.has_action ("sync"));

            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (fake != null && log_view != null && log_view.branches_vm != null);
            var session = log_view.branches_vm.session;
            demo_services.settings.pull_strategy = NoGit.Services.PullStrategy.FF_ONLY;
            reset_demo_session (fake, session);

            // Confirm autostash for dirty tree, and pick "Merge" in the diverged choice dialog!
            bool saw_autostash_prompt = false;
            bool saw_diverged_choice = false;
            Confirm.set_test_handler ((title, body, destr, opt_lbl, ref opt) => {
                if ("Uncommitted Changes" in title) {
                    saw_autostash_prompt = true;
                    return true;
                }
                return true;
            });
            Confirm.set_choose_test_handler ((title, body, buttons, def_b, can_b) => {
                if ("Cannot Fast-Forward" in title) {
                    saw_diverged_choice = true;
                    assert ("Merge" in buttons && "Rebase" in buttons);
                    return 1; // Merge
                }
                return def_b;
            });

            fake.reset_counts ();
            NoGit.Core.Oid head_before_pull = session.head.oid;
            log_win.activate_action ("repo.pull", null);
            wait_window_cond ("ff-only diverged resolved via merge choice", () =>
                saw_autostash_prompt && saw_diverged_choice && !NoGit.Core.Oid.equal (session.head.oid, head_before_pull)
                && !session.operations.network_busy && !session.operations.busy
            );

            // Sync pulls and pushes
            demo_services.settings.pull_strategy = NoGit.Services.PullStrategy.MERGE;
            fake.reset_counts ();
            log_win.activate_action ("repo.sync", null);
            wait_window_cond ("sync completed pull + push", () =>
                fake.fetch_calls >= 1 && fake.push_calls >= 1 && !session.operations.network_busy && !session.operations.busy
            );

            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            reset_demo_session (fake, session, false);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in pull dialog & sync window test: %s", e.message);
        } finally {
            Confirm.set_test_handler (null);
            Confirm.set_choose_test_handler (null);
            sandbox.cleanup ();
        }
    }

    private static WeakWindowTracker build_clone_wizard_step (out Gtk.Window? opened_repo_win, string target_dir) throws GLib.Error {
        var win = Navigator.build_window ("clone_wizard", make_test_app ());
        var b = View.builder_of (win);
        var tracker = new WeakWindowTracker (win, b);
        drain_window (win);
        var view = View.for_window (win) as CloneDialogView;
        assert (view != null && view.view_model != null);
        tracker.track (view);
        tracker.track (view.view_model);

        // Provider tabs and repo list disabled with honest tooltip; URL provider active
        var url_tab = b.get_object ("clone_provider_url") as Gtk.ToggleButton;
        var gh_tab = b.get_object ("clone_provider_github") as Gtk.ToggleButton;
        var repos_list = b.get_object ("clone_repos_list") as Gtk.ListBox;
        var filter_entry = b.get_object ("clone_filter_entry") as Gtk.SearchEntry;
        var clone_btn = b.get_object ("clone_next_btn") as Gtk.Button;
        assert (url_tab != null && url_tab.get_active ());
        assert (gh_tab != null && !gh_tab.get_sensitive () && gh_tab.get_tooltip_text () == "Hosting accounts arrive later");
        assert (repos_list != null && !repos_list.get_sensitive () && repos_list.get_tooltip_text () == "Hosting accounts arrive later");
        assert (filter_entry != null && !filter_entry.get_sensitive ());
        assert (clone_btn != null && !clone_btn.get_sensitive ());

        Gtk.Window? main_win = null;
        View.set_open_window_hook (win, (child) => { main_win = child; });
        var vm = view.view_model;
        vm.url = "https://git.orbital.example/team/cloned-app.git";
        vm.set_target_dir_from_browse (target_dir);
        assert (clone_btn.get_sensitive ());
        clone_btn.clicked ();
        wait_window_cond ("cloned repo main window opened", () => main_win != null && !vm.cloning);
        opened_repo_win = main_win;
        return tracker;
    }

    private static void test_clone_wizard_providers_and_open_repo () {
        var sandbox = new WindowTestSandbox ();
        try {
            string dest = Path.build_filename (sandbox.tmp_dir, "cloned-app");
            Gtk.Window? opened_repo_win = null;
            var tracker = build_clone_wizard_step (out opened_repo_win, dest);
            assert (opened_repo_win != null);
            assert (View.for_window (opened_repo_win) is MainWindowView);
            opened_repo_win.close ();
            opened_repo_win = null;
            drain_pending ();
            tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in clone wizard UI test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }


    private static void test_remote_error_ux_actions () {
        var sandbox = new WindowTestSandbox ();
        OperationFeedback.set_test_hook (null);
        try {
            var log_win = Navigator.build_window ("log_window", make_test_app ());
            drain_window (log_win, 1500, 1600);
            var demo_services = Navigator.get_default ().demo_services ();
            var fake = demo_services.raw_backend as NoGit.Fixtures.FakeGitBackend;
            var log_view = View.for_window (log_win) as MainWindowView;
            assert (fake != null && log_view != null && log_view.branches_vm != null);
            var session = log_view.branches_vm.session;
            reset_demo_session (fake, session, false);

            // 1. REMOTE_NOT_FOUND -> Edit Remote... opens repo_settings directly on remotes tab
            Gtk.Window? opened_settings = null;
            View.set_open_window_hook (log_win, (child) => { opened_settings = child; });
            fake.fail_next (
                new NoGit.Core.GitError.REMOTE_NOT_FOUND ("fatal: repository 'https://example.org/org/missing.git/' not found"),
                "fetch"
            );
            log_win.activate_action ("repo.fetch", null);
            wait_window_cond ("remote not found error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var err_dlg = OperationFeedback.active_error_dialog_of (log_win);
            assert (err_dlg != null);
            var edit_btn = find_button_by_name (err_dlg, "op_feedback_remote_btn_edit_remote");
            assert (edit_btn != null);
            edit_btn.clicked ();
            wait_window_cond ("repo_settings opened on remotes tab", () => opened_settings != null);
            var rs_stack = View.builder_of (opened_settings).get_object ("repo_settings_stack") as Gtk.Stack;
            assert (rs_stack != null && rs_stack.get_visible_child_name () == "remotes");
            opened_settings.close ();
            opened_settings = null;
            drain_pending ();

            // 2. AUTH_FAILED -> Try Again replays the fetch cleanly
            fake.reset_counts ();
            fake.fail_next (
                new NoGit.Core.GitError.AUTH_FAILED ("Authentication failed for 'https://github.com/org/app.git/'"),
                "fetch"
            );
            log_win.activate_action ("repo.fetch", null);
            wait_window_cond ("auth error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var auth_dlg = OperationFeedback.active_error_dialog_of (log_win);
            var try_btn = find_button_by_name (auth_dlg, "op_feedback_remote_btn_try_again");
            assert (try_btn != null);
            int before_retry_fetches = fake.fetch_calls;
            try_btn.clicked ();
            wait_window_cond ("retried fetch incremented", () => fake.fetch_calls > before_retry_fetches);
            wait_window_cond ("error dialog dismissed", () => OperationFeedback.active_error_dialog_of (log_win) == null);
            wait_window_cond ("network idle after retry", () => !session.operations.network_busy);

            // 3. REJECTED_NON_FF -> offers Pull and Push + Force Push...
            fake.fail_next (
                new NoGit.Core.GitError.REJECTED_NON_FF ("! [rejected] feature/2284-keyboard-command-shortcuts -> feature/2284-keyboard-command-shortcuts (fetch first)"),
                "push"
            );
            log_win.activate_action ("repo.push", null);
            wait_window_cond ("non-ff push error dialog shown", () =>
                OperationFeedback.active_error_dialog_of (log_win) != null && !session.operations.network_busy
            );
            var nff_dlg = OperationFeedback.active_error_dialog_of (log_win);
            assert (find_button_by_name (nff_dlg, "op_feedback_remote_btn_pull_and_push") != null);
            assert (find_button_by_name (nff_dlg, "op_feedback_remote_btn_force_push") != null);
            nff_dlg.destroy ();
            drain_pending ();

            View.set_open_window_hook (log_win, null);
            reset_demo_session (fake, session, false);
            log_win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in remote error UX test: %s", e.message);
        } finally {
            OperationFeedback.set_test_hook (null);
            sandbox.cleanup ();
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

    private static bool menu_contains_label (GLib.MenuModel menu, string label) {
        for (int i = 0; i < menu.get_n_items (); i++) {
            string? item_label = null;
            menu.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out item_label);
            if (item_label == label) {
                return true;
            }
            var sec = menu.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null && menu_contains_label (sec, label)) {
                return true;
            }
            var sub = menu.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null && menu_contains_label (sub, label)) {
                return true;
            }
        }
        return false;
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
        assert (!menu_contains_label (menu, "Reset Current Branch Here"));

        var head_menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, head_menu, log_view.graph_vm.head_row ()));
        assert (menu_contains_label (head_menu, "Check Out…"));
        assert (menu_contains_label (head_menu, "Reset Current Branch Here"));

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

        // 2. Branch context menu direct merge ("Merge into main…")
        assert (((Gtk.Widget) log_win).activate_action_variant (
            "repo.merge_branch", new GLib.Variant.string ("clean_topic")));
        wait_window_cond ("branch context menu direct merge finishes",
            () => !session.operations.busy && FileUtils.test (Path.build_filename (tmp, "clean_topic.txt"), FileTest.EXISTS));
        Confirm.set_test_handler (null);

        // 3. Graph multi-select cherry-pick of 2 commits where one conflicts -> banner appears -> resolve -> Continue
        bool synced_cp = false;
        session.refresh_now.begin (
            NoGit.Services.RefreshScope.ALL,
            (o, r) => { session.refresh_now.end (r); synced_cp = true; }
        );
        wait_window_cond ("graph refreshed before multi cherry-pick",
            () => synced_cp && !log_view.graph_vm.loading);
        string cp1_hex = git_out_step56 (tmp, "rev-parse cp_branch~1");
        string cp2_hex = git_out_step56 (tmp, "rev-parse cp_branch");
        int row1 = log_view.graph_vm.row_of_oid (cp1_hex);
        int row2 = log_view.graph_vm.row_of_oid (cp2_hex);
        assert (row1 >= 0 && row2 >= 0);
        log_view.graph_vm.select_single (row2);
        log_view.graph_vm.toggle_select (row1);
        assert (log_view.graph_vm.selected_oids.size == 2);

        var cp_menu = new GLib.Menu ();
        assert (GraphCanvas.populate_menu_for_row (log_view.graph_vm, cp_menu, row1));
        assert (menu_contains_label (cp_menu, "Cherry-Pick 2 Commits"));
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
        string r1_hex = git_out_step56 (tmp, "rev-parse rev_a");
        string r2_hex = git_out_step56 (tmp, "rev-parse rev_b");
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
        assert (open_us < 300000);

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

    private static void run_git_flow_dialog_and_menu_workflow (
        RepoBuilder rb,
        string tmp,
        NoGit.Services.AppServices services,
        out WeakWindowTracker log_tracker,
        out WeakWindowTracker gf_tracker
    ) throws GLib.Error {
        NoGit.Services.RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        wait_window_cond ("s7 git-flow session ready",
            () => session != null && session.refs != null && session.config != null);

        var log_win = Navigator.get_default ().build_window_for (
            "log_window", null, new ViewContext (services, session, false)
        );
        log_tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
        log_win.present ();
        drain_pending ();

        // 1. Open Git-Flow setup dialog via repo.git_flow & save -> creates develop branch
        Gtk.Window? gf_dlg = null;
        View.set_open_window_hook (log_win, (child) => { gf_dlg = child; });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.git_flow", null));
        wait_window_cond ("git-flow dialog opens", () => gf_dlg != null);
        View.set_open_window_hook (log_win, null);
        gf_tracker = new WeakWindowTracker (gf_dlg, View.builder_of (gf_dlg));

        var gf_b = View.builder_of (gf_dlg);
        var gf_view = View.for_window (gf_dlg) as WorkflowDialogView;
        assert (gf_b != null && gf_view != null && gf_view.git_flow_vm != null);
        var save_btn = gf_b.get_object ("gf_save_btn") as Gtk.Button;
        assert (save_btn != null);
        save_btn.clicked ();
        wait_window_cond ("git-flow saved & closed",
            () => !gf_dlg.get_visible () && NoGit.ViewModels.GitFlowConfig.load (session).is_initialized);

        // 2. Start Feature from Log toolbar menu action (repo.gf_feature)
        InputDialogView.set_test_handler ((vm) => {
            vm.value = "ui-feature";
            return vm.can_accept;
        });
        assert (((Gtk.Widget) log_win).activate_action_variant ("repo.gf_feature", null));
        wait_window_cond ("git-flow feature/ui-feature checked out",
            () => session.head != null && session.head.branch == "feature/ui-feature");
        InputDialogView.set_test_handler (null);

        save_btn = null;
        gf_b = null;
        gf_view = null;
        gf_dlg = null;
        log_win.close ();
        log_win = null;
        drain_pending ();
    }

    private static void test_git_flow_dialog_and_menu_workflow () {
        var rb = new RepoBuilder ();
        var sandbox = new WindowTestSandbox ();
        try {
            string tmp = rb.build_empty ();
            rb.commit_file (tmp, "main.txt", "m\n", "Initial");

            var settings = new NoGit.Services.SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new NoGit.Services.AppServices (
                new NoGit.Git.CliBackend (), settings, null, 0, false, false
            );
            WeakWindowTracker log_tracker;
            WeakWindowTracker gf_tracker;
            run_git_flow_dialog_and_menu_workflow (rb, tmp, services, out log_tracker, out gf_tracker);
            services.shutdown ();
            drain_pending ();
            gf_tracker.assert_all_finalized ();
            log_tracker.assert_all_finalized ();
        } catch (GLib.Error e) {
            error ("Unexpected error in Git-Flow window test: %s", e.message);
        } finally {
            rb.cleanup ();
            sandbox.cleanup ();
        }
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

    private static void test_stage7_review_fixes_window () {
        var sandbox = new WindowTestSandbox ();
        var rb = new RepoBuilder ();
        try {
            // 1. Findings 1, 2, 3: CRLF + Base Changes ON + typing inside region & common line + region resolve + Save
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
            wait_window_cond ("review window session ready",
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

            // Finding 1 & 2: Enable Base Changes ON -> take left -> save -> CRLF exact, no base lines leaked!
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

            // lf.txt is already loaded: Finding 3 (take region 0, edit common line + type twice into region 0, take region 1, save)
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
            // Now type inside unresolved region 1 while markers remain -> badge stays "1 Conflict" (Item B2)
            int r1_line = cs_view.view_model.document.get_working_spans ().get (1).start_line + 1;
            Gtk.TextIter r1_ins;
            wbuf.get_iter_at_line (out r1_ins, r1_line);
            wbuf.insert (ref r1_ins, "U", -1);
            drain_pending ();
            assert (cs_view.view_model.document.unresolved_count == 1);
            assert ("1 Conflict" in cs_view.view_model.conflict_badge_text);
            assert (((Gtk.Widget) cs_win).activate_action_variant ("view.undo", null));
            drain_pending ();

            // Now take Incoming on region 1, type in common line 0 -> Undo undoes typing FIRST, then region 1 (Item B1)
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

            // 2. Finding 13 & Finding 7: Main LogWindow resolve_conflict confirm + live status Cancel -> Abort rebase
            rb.git (dir, { "merge", "--abort" });
            // Put one conflicted file in merge + test decline vs confirm
            rb.git (dir, { "merge", "topic" }, null, null, true);
            bool ref_done1 = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r); ref_done1 = true;
            });
            wait_window_cond ("merge refresh settled", () => ref_done1);
            var log_win = Navigator.get_default ().build_window_for (
                "log_window", null, new ViewContext (services, session, false)
            );
            var log_tracker = new WeakWindowTracker (log_win, View.builder_of (log_win));
            log_win.present ();
            drain_pending ();

            bool saw_resolve_confirm = false;
            Confirm.set_test_handler ((t, b, d, opt, ref chk) => {
                saw_resolve_confirm = true;
                return false;
            });
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
                new GLib.Variant ("(ss)", "lf.txt", "use_current")));
            wait_window_cond ("resolve declined keeps conflicts", () => saw_resolve_confirm);
            assert (session.operation.conflicted_paths.size == 2);
            Confirm.set_test_handler ((t, b, d, opt, ref chk) => true);
            assert (((Gtk.Widget) log_win).activate_action_variant ("repo.resolve_conflict",
                new GLib.Variant ("(ss)", "lf.txt", "use_current")));
            wait_window_cond ("resolve confirmed clears lf.txt",
                () => session.operation.conflicted_paths.size == 1);
            Confirm.set_test_handler (null);
            rb.git (dir, { "merge", "--abort" });
            bool ref_done2 = false;
            session.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r); ref_done2 = true;
            });
            wait_window_cond ("clean refresh settled", () => ref_done2);
            log_win.close ();
            log_win = null;
            drain_pending ();
            log_tracker.assert_all_finalized ();

            // Finding 7: status-bar Cancel button on live rebase -> Confirm "Abort the rebase?" -> restored CLEAN
            string rb_repo = rb.build_empty ();
            rb.commit_file (rb_repo, "seed.txt", "s\n", "Seed");
            string root_oid = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();
            import_test_commits (rb_repo, "main", 1, 5, root_oid);
            rb.git (rb_repo, { "branch", "topic-cancel", root_oid });
            import_test_commits (rb_repo, "topic-cancel", 1000, 1200, root_oid);
            rb.git (rb_repo, { "checkout", "topic-cancel" });
            string orig_tip = rb.git (rb_repo, { "rev-parse", "HEAD" }).strip ();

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
            error ("Unexpected error in Stage 7 review fixes window test: %s", e.message);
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
            () => !std_view.reflog_vm.loading && std_view.reflog_vm.recyclable_tips.get_n_items () == 1);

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
                "repo.repo_settings", "repo.refresh",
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
        Test.add_func ("/windows/text_tags_and_branch_swatches", test_text_tags_and_branch_swatches);
        Test.add_func ("/windows/conflict_solver_merge_below", test_conflict_solver_merge_below);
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
        Test.add_func ("/windows/branches_step56_dialog_menus_switch_rename_delete_and_stash",
            test_branches_step56_dialog_menus_switch_rename_delete_and_stash);
        Test.add_func ("/windows/branches_step56_review_stash_and_errors",
            test_branches_step56_review_stash_and_errors);
        Test.add_func ("/windows/tags_and_stashes_step57_dialogs_menus_and_show_changes",
            test_tags_and_stashes_step57_dialogs_menus_and_show_changes);
        Test.add_func ("/windows/history_step58_context_menu_reset_revert_abort_undo_and_recyclable",
            test_history_step58_context_menu_reset_revert_abort_undo_and_recyclable);
        Test.add_func ("/windows/repo_settings_and_init_step59", test_repo_settings_and_init_window);
        Test.add_func ("/windows/commit_file_list_overflow_hint", test_commit_file_list_overflow_hint);
        Test.add_func ("/dialogs/credential_dialog_layouts", test_credential_dialog_layouts);
        Test.add_func ("/windows/push_dialog_and_commit_push", test_push_dialog_and_commit_push_window);
        Test.add_func ("/windows/pull_dialog_toolbar_and_sync", test_pull_dialog_toolbar_and_sync_window);
        Test.add_func ("/windows/clone_wizard_providers_and_open_repo", test_clone_wizard_providers_and_open_repo);
        Test.add_func ("/windows/remote_error_ux_actions", test_remote_error_ux_actions);
        Test.add_func ("/windows/standard_local_hunk_view_action", test_standard_local_hunk_view_action);
        Test.add_func ("/windows/graph_working_tree_context_menu_and_commit_action",
            test_graph_working_tree_context_menu_and_commit_action);
        Test.add_func ("/windows/graph_uncommitted_changes_step", test_graph_uncommitted_changes_step);
        Test.add_func ("/windows/operation_banner_two_windows_and_watcher",
            test_operation_banner_two_windows_and_watcher);
        Test.add_func ("/windows/merge_rebase_cherrypick_workflows",
            test_merge_rebase_cherrypick_workflows);
        Test.add_func ("/windows/conflict_solver_workflow_and_perf",
            test_conflict_solver_workflow_and_perf);
        Test.add_func ("/windows/interactive_rebase_window_workflow",
            test_interactive_rebase_window_workflow);
        Test.add_func ("/windows/git_flow_dialog_and_menu_workflow",
            test_git_flow_dialog_and_menu_workflow);
        Test.add_func ("/windows/stage7_review_fixes_window",
            test_stage7_review_fixes_window);
        Test.add_func ("/windows/investigate_triggers_and_perspectives",
            test_investigate_window_triggers_and_perspectives);
        Test.add_func ("/windows/reflog_restore_and_scoped_window",
            test_reflog_restore_and_scoped_window);
        Test.add_func ("/windows/agent_window_and_commit_generate",
            test_agent_window_and_commit_generate);
        Test.add_func ("/windows/prefs_welcome_and_repo_settings",
            test_prefs_welcome_and_repo_settings);
        Test.add_func ("/windows/unified_main_menu_parity", test_unified_main_menu_parity);
        Test.add_func ("/windows/empty_main_window", test_empty_main_window);
        Test.add_func ("/windows/configure_error_propagates", test_configure_error_propagates);

        return Test.run ();
    }
}
