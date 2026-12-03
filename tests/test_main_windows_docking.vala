using NoGit;

namespace NoGitTests {

    private class MainDockTestSandbox : GLib.Object {
        public string tmp_dir { get; private set; }
        private string? prev_layout_dir;
        private string? prev_log_path;

        public MainDockTestSandbox () {
            try {
                tmp_dir = GLib.DirUtils.make_tmp ("sg-main-dock-test-XXXXXX");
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

    private static Gtk.Application? _main_test_app = null;

    private static Gtk.Application make_test_app () {
        if (_main_test_app == null) {
            _main_test_app = new Gtk.Application ("dev.nogit.NoGit.MainDockTest", ApplicationFlags.NON_UNIQUE);
            try {
                _main_test_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register test Gtk.Application: %s", e.message);
            }
        }
        return _main_test_app;
    }

    private static void drain_pending () {
        var ctx = GLib.MainContext.default ();
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
    }

    private static void drain_window (Gtk.Window win, int max_ms = 1500) {
        var ctx = GLib.MainContext.default ();
        win.present ();
        int default_w;
        int default_h;
        win.get_default_size (out default_w, out default_h);
        int target_w = int.max (0, default_w);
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

    private static Gee.ArrayList<string> collect_visible_ids (DockLayoutState state) {
        var ids = new Gee.ArrayList<string> ();
        foreach (var grp in state.iter_tab_groups ()) {
            foreach (string pid in grp.panel_ids) {
                ids.add (pid);
            }
        }
        return ids;
    }

    private static bool contains_all_sorted (Gee.ArrayList<string> actual, string[] expected) {
        if (actual.size != expected.length) {
            return false;
        }
        var a = new Gee.ArrayList<string> ();
        a.add_all (actual);
        a.sort ((x, y) => strcmp (x, y));

        var b = new Gee.ArrayList<string> ();
        foreach (string s in expected) {
            b.add (s);
        }
        b.sort ((x, y) => strcmp (x, y));

        for (int i = 0; i < a.size; i++) {
            if (a.get (i) != b.get (i)) {
                return false;
            }
        }
        return true;
    }

    private static void check_profile_layout (DockProfile profile, string[] expected_panels) {
        var sandbox = new MainDockTestSandbox ();
        try {
            assert (Docking.MAIN_DOCK_PROFILES.get (profile.screen_id) == profile);
            var state = Docking.default_layout_state (profile);
            assert (state.hidden_ids.size == 0);
            var visible = collect_visible_ids (state);
            assert (contains_all_sorted (visible, expected_panels));

            // Stack first two panels together, then hide and restore the first panel
            string p0 = expected_panels[0];
            string p1 = expected_panels[1];
            assert (state.move_panel (p0, p1, DropZone.CENTER));
            var grp = state.find_tab_group (p1);
            assert (grp != null && (p0 in grp.panel_ids));

            assert (state.hide_panel (p0));
            assert (!state.is_visible (p0));
            assert (state.show_panel (p0));
            assert (state.is_visible (p0));

            // Hide all and verify solo restore uses configured restore_sides / ratios
            foreach (string pid in expected_panels) {
                assert (state.hide_panel (pid));
            }
            assert (state.root == null);
            string plast = expected_panels[expected_panels.length - 1];
            assert (state.show_panel (plast));
            assert (state.show_panel (p1));
            if (profile.screen_id == "standard_history" || profile.screen_id == "standard_local_files") {
                var split = state.root as SplitNode;
                assert (split != null);
                assert (Math.fabs (split.ratio - 0.50) < 1e-6);
            }

            // Persist and reload with explicit profile
            string target = Docking.resolve_layout_path (profile);
            assert (Path.get_dirname (target) == sandbox.tmp_dir);
            assert (Path.get_basename (target) == profile.layout_filename);
            assert (Docking.save_layout (state, target) == target);

            var reloaded = Docking.load_layout (target, profile);
            assert (reloaded.profile == profile);
            var reloaded_visible = collect_visible_ids (reloaded);
            assert (contains_all_sorted (reloaded_visible, { p1, plast }));
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_profiles_default_layouts_moves_hide_restore_and_persistence () {
        check_profile_layout (
            Docking.WORKING_TREE_PROFILE,
            { "repositories", "branches", "files", "commit", "changes", "journal" }
        );
        check_profile_layout (
            Docking.STANDARD_HISTORY_PROFILE,
            { "sidebar", "graph", "commit", "files", "changes" }
        );
        check_profile_layout (
            Docking.STANDARD_LOCAL_FILES_PROFILE,
            { "directories", "files", "commit", "recent_commits", "changes" }
        );
        check_profile_layout (
            Docking.STANDARD_AGENTS_PROFILE,
            { "sessions", "conversation", "composer" }
        );
    }

    private static void test_dock_workspace_install_and_uninstall_window_actions () {
        var sandbox = new MainDockTestSandbox ();
        try {
            var panels_a = new Gee.ArrayList<PanelSpec> ();
            foreach (string pid in Docking.WORKING_TREE_PROFILE.panel_order) {
                panels_a.add (new PanelSpec (pid, Docking.WORKING_TREE_PROFILE.panel_titles.get (pid), new Gtk.Label (pid)));
            }
            var panels_b = new Gee.ArrayList<PanelSpec> ();
            foreach (string pid in Docking.STANDARD_AGENTS_PROFILE.panel_order) {
                panels_b.add (new PanelSpec (pid, Docking.STANDARD_AGENTS_PROFILE.panel_titles.get (pid), new Gtk.Label (pid)));
            }

            var ws_a = new DockWorkspace (
                panels_a,
                Path.build_filename (sandbox.tmp_dir, "wt.json"),
                Docking.WORKING_TREE_PROFILE
            );
            var ws_b = new DockWorkspace (
                panels_b,
                Path.build_filename (sandbox.tmp_dir, "ag.json"),
                Docking.STANDARD_AGENTS_PROFILE
            );

            var win = new Gtk.ApplicationWindow (make_test_app ());
            ws_a.install_window_actions (win);
            assert (win.lookup_action ("panel_journal") != null);
            assert (win.lookup_action ("panel_sessions") == null);

            ws_a.uninstall_window_actions (win);
            assert (win.lookup_action ("panel_journal") == null);
            assert (win.lookup_action ("reset_layout") == null);

            ws_b.install_window_actions (win);
            assert (win.lookup_action ("panel_sessions") != null);
            assert (win.activate_action_variant ("win.panel_sessions", null));
            assert (ws_b.find_frame_for_panel ("sessions") == null);
            assert (ws_a.find_frame_for_panel ("repositories") != null);

            ws_b.flush_save ();
            win.close ();
            drain_pending ();
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_log_window_docking_actions_persistence_and_snapshot () {
        var sandbox = new MainDockTestSandbox ();
        try {
            var win = WindowLoader.build_screen ("log_window", make_test_app ());
            var ws = WindowLoader.get_workspace (win);
            assert (ws != null);
            string layout_file = ws.layout_path;
            assert (Path.get_basename (layout_file) == "log_layout.json");

            var builder = WindowLoader.get_builder (win);
            assert (builder != null);
            var graph_canvas = builder.get_object ("log_graph_canvas") as Gtk.Widget;
            var diff_left = builder.get_object ("log_diff_left") as Gtk.Widget;
            assert (graph_canvas != null && graph_canvas.get_parent () != null);
            assert (diff_left != null && diff_left.get_parent () != null);

            var files_frame = ws.find_frame_for_panel ("files");
            var comments_frame = ws.find_frame_for_panel ("comments");
            assert (files_frame != null && files_frame == comments_frame);

            assert (win.activate_action_variant ("win.panel_branches", null));
            assert (ws.find_frame_for_panel ("branches") == null);
            assert (win.activate_action_variant ("win.panel_branches", null));
            assert (ws.find_frame_for_panel ("branches") != null);

            assert (ws.move_panel ("graph", "changes", DropZone.CENTER));
            assert (ws.find_frame_for_panel ("graph") == ws.find_frame_for_panel ("changes"));

            string png_out = Path.build_filename (sandbox.tmp_dir, "log_window_docked.png");
            Widgets.render_widget_to_png (win, png_out);
            FileInfo info = File.new_for_path (png_out).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            assert (FileUtils.test (png_out, FileTest.IS_REGULAR) && info.get_size () > 4096);

            assert (ws.move_panel ("commit", "changes", DropZone.LEFT));
            assert (ws.has_pending_save);

            win.close ();
            drain_pending ();
            assert (!ws.has_pending_save);
            assert (FileUtils.test (layout_file, FileTest.IS_REGULAR));

            var win2 = WindowLoader.build_screen ("log_window", make_test_app ());
            var ws2 = WindowLoader.get_workspace (win2);
            assert (ws2 != null);
            assert (ws2.find_frame_for_panel ("graph") == ws2.find_frame_for_panel ("changes"));
            var commit_frame = ws2.find_frame_for_panel ("commit");
            var changes_frame = ws2.find_frame_for_panel ("changes");
            assert (commit_frame != null && changes_frame != null);
            assert (commit_frame != changes_frame);
            assert (commit_frame.get_parent () == changes_frame.get_parent ());
            assert (win2.activate_action_variant ("win.reset_layout", null));
            assert (ws2.find_frame_for_panel ("graph") != ws2.find_frame_for_panel ("changes"));
            var visible = collect_visible_ids (ws2.state);
            assert (contains_all_sorted (visible, Docking.LOG_PROFILE.panel_order));

            ws2.flush_save ();
            win2.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in log_window docking test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_log_window_close_without_edits_skips_save_and_pending_edit_flushes () {
        var sandbox = new MainDockTestSandbox ();
        try {
            var win = WindowLoader.build_screen ("log_window", make_test_app ());
            var ws = WindowLoader.get_workspace (win);
            assert (ws != null);
            string layout_file = ws.layout_path;
            assert (!FileUtils.test (layout_file, FileTest.EXISTS));
            drain_window (win);
            assert (!ws.has_pending_save);
            win.close ();
            drain_pending ();
            assert (!FileUtils.test (layout_file, FileTest.EXISTS));

            var win2 = WindowLoader.build_screen ("log_window", make_test_app ());
            var ws2 = WindowLoader.get_workspace (win2);
            assert (ws2 != null);
            drain_window (win2);
            assert (ws2.move_panel ("graph", "changes", DropZone.CENTER));
            assert (ws2.has_pending_save);
            win2.close ();
            drain_pending ();
            assert (!ws2.has_pending_save);
            assert (FileUtils.test (layout_file, FileTest.IS_REGULAR));
        } catch (GLib.Error e) {
            error ("Unexpected error in log_window close flush test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_working_tree_window_docking_actions_persistence_and_snapshot () {
        var sandbox = new MainDockTestSandbox ();
        try {
            string layout_file = Path.build_filename (sandbox.tmp_dir, "working_tree_layout.json");

            // Untouched open + close must NOT write layout_file
            var untouched = WindowLoader.build_screen ("working_tree_window", make_test_app ());
            var ws0 = WindowLoader.get_workspace (untouched);
            assert (ws0 != null);
            assert (ws0.profile == Docking.WORKING_TREE_PROFILE);
            assert (ws0.layout_path == layout_file);
            drain_window (untouched);
            assert (!ws0.has_pending_save);
            untouched.close ();
            drain_pending ();
            assert (!FileUtils.test (layout_file, FileTest.EXISTS));

            var win = WindowLoader.build_screen ("working_tree_window", make_test_app ());
            var ws = WindowLoader.get_workspace (win);
            var builder = WindowLoader.get_builder (win);
            assert (ws != null && builder != null);

            string[] ids = {
                "wt_repos_list",
                "wt_branches_list",
                "wt_unstaged_list",
                "wt_commit_text",
                "wt_diff_left",
                "wt_journal_canvas"
            };
            foreach (string obj_id in ids) {
                var w = builder.get_object (obj_id) as Gtk.Widget;
                assert (w != null && w.get_parent () != null);
            }

            assert (ws.move_panel ("files", "journal", DropZone.CENTER));
            assert (ws.find_frame_for_panel ("files") == ws.find_frame_for_panel ("journal"));
            assert (win.activate_action_variant ("win.panel_branches", null));
            assert (ws.find_frame_for_panel ("branches") == null);
            assert (win.activate_action_variant ("win.panel_branches", null));
            assert (ws.find_frame_for_panel ("branches") != null);

            string png_out = Path.build_filename (sandbox.tmp_dir, "wt_docked.png");
            Widgets.render_widget_to_png (win, png_out);
            FileInfo info = File.new_for_path (png_out).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            assert (FileUtils.test (png_out, FileTest.IS_REGULAR) && info.get_size () > 4096);

            assert (ws.move_panel ("commit", "journal", DropZone.LEFT));
            assert (ws.has_pending_save);
            win.close ();
            drain_pending ();
            assert (FileUtils.test (layout_file, FileTest.IS_REGULAR));

            var win2 = WindowLoader.build_screen ("working_tree_window", make_test_app ());
            var ws2 = WindowLoader.get_workspace (win2);
            assert (ws2 != null);
            assert (ws2.find_frame_for_panel ("files") == ws2.find_frame_for_panel ("journal"));
            assert (ws2.find_frame_for_panel ("commit") != ws2.find_frame_for_panel ("journal"));
            assert (win2.activate_action_variant ("win.reset_layout", null));
            assert (ws2.find_frame_for_panel ("files") != ws2.find_frame_for_panel ("journal"));

            ws2.flush_save ();
            win2.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in working_tree_window docking test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void check_standard_mode_docking (
        string screen_id,
        string page_name,
        DockProfile profile,
        string p_a,
        string p_b,
        string split_panel,
        string hide_panel
    ) {
        var sandbox = new MainDockTestSandbox ();
        try {
            string layout_file = Path.build_filename (sandbox.tmp_dir, profile.layout_filename);
            var win = WindowLoader.build_screen (screen_id, make_test_app ());
            var ws_map = WindowLoader.get_mode_workspaces (win);
            assert (ws_map != null);
            assert (ws_map.size == 3);
            assert (ws_map.has_key ("page_history"));
            assert (ws_map.has_key ("page_local_files"));
            assert (ws_map.has_key ("page_agents"));

            var ws = WindowLoader.get_workspace (win);
            assert (ws == ws_map.get (page_name));
            assert (ws.profile == profile);

            var builder = WindowLoader.get_builder (win);
            assert (builder != null);
            var menu_sec = builder.get_object ("standard_panels_menu_section") as GLib.Menu;
            assert (menu_sec != null);
            assert (menu_sec.get_n_items () == profile.panel_order.length);

            assert (ws.move_panel (p_a, p_b, DropZone.CENTER));
            assert (ws.find_frame_for_panel (p_a) == ws.find_frame_for_panel (p_b));

            assert (win.activate_action_variant ("win.panel_%s".printf (hide_panel), null));
            assert (ws.find_frame_for_panel (hide_panel) == null);
            assert (win.activate_action_variant ("win.panel_%s".printf (hide_panel), null));
            assert (ws.find_frame_for_panel (hide_panel) != null);

            string png_out = Path.build_filename (sandbox.tmp_dir, "%s_docked.png".printf (screen_id));
            Widgets.render_widget_to_png (win, png_out);
            FileInfo info = File.new_for_path (png_out).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            assert (FileUtils.test (png_out, FileTest.IS_REGULAR) && info.get_size () > 4096);

            if (split_panel != p_a && split_panel != p_b) {
                assert (ws.move_panel (split_panel, p_b, DropZone.LEFT));
                assert (ws.has_pending_save);
            }
            win.close ();
            drain_pending ();
            assert (FileUtils.test (layout_file, FileTest.IS_REGULAR));

            var win2 = WindowLoader.build_screen (screen_id, make_test_app ());
            var ws2 = WindowLoader.get_workspace (win2);
            assert (ws2 != null);
            assert (ws2.find_frame_for_panel (p_a) == ws2.find_frame_for_panel (p_b));
            if (split_panel != p_a && split_panel != p_b) {
                assert (ws2.find_frame_for_panel (split_panel) != ws2.find_frame_for_panel (p_b));
            }
            assert (win2.activate_action_variant ("win.reset_layout", null));
            assert (ws2.find_frame_for_panel (p_a) != ws2.find_frame_for_panel (p_b));

            ws2.flush_save ();
            win2.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in standard mode test (%s): %s", screen_id, e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_standard_window_modes_docking_persistence_and_snapshots () {
        check_standard_mode_docking (
            "standard_history",
            "page_history",
            Docking.STANDARD_HISTORY_PROFILE,
            "graph",
            "changes",
            "commit",
            "sidebar"
        );
        check_standard_mode_docking (
            "standard_local_files",
            "page_local_files",
            Docking.STANDARD_LOCAL_FILES_PROFILE,
            "files",
            "changes",
            "commit",
            "directories"
        );
        check_standard_mode_docking (
            "standard_agents",
            "page_agents",
            Docking.STANDARD_AGENTS_PROFILE,
            "sessions",
            "composer",
            "conversation",
            "sessions"
        );
    }

    private static void test_standard_window_mode_switch_swaps_menu_actions_and_flushes_all_modes () {
        var sandbox = new MainDockTestSandbox ();
        try {
            var win = WindowLoader.build_screen ("standard_history", make_test_app ());
            var app_win = win as Gtk.ApplicationWindow;
            assert (app_win != null);
            var b = WindowLoader.get_builder (win);
            var ws_map = WindowLoader.get_mode_workspaces (win);
            assert (b != null && ws_map != null);
            var menu_sec = b.get_object ("standard_panels_menu_section") as GLib.Menu;
            assert (menu_sec != null);

            // Edit History mode
            assert (ws_map.get ("page_history").move_panel ("graph", "changes", DropZone.CENTER));
            assert (app_win.lookup_action ("panel_sidebar") != null);
            assert (app_win.lookup_action ("panel_directories") == null);

            // Switch to Local Files mode -> menu & actions swap cleanly, History remains modified
            var local_btn = b.get_object ("standard_mode_local_files_btn") as Gtk.ToggleButton;
            assert (local_btn != null);
            local_btn.set_active (true);
            assert (WindowLoader.get_workspace (win) == ws_map.get ("page_local_files"));
            assert (app_win.lookup_action ("panel_sidebar") == null);
            assert (app_win.lookup_action ("panel_directories") != null);
            var label_val = menu_sec.get_item_attribute_value (0, "label", GLib.VariantType.STRING);
            assert (label_val != null && label_val.get_string () == "Directories");

            assert (ws_map.get ("page_local_files").move_panel ("directories", "files", DropZone.CENTER));
            assert (win.activate_action_variant ("win.panel_directories", null));
            assert (ws_map.get ("page_local_files").find_frame_for_panel ("directories") == null);
            assert (win.activate_action_variant ("win.panel_directories", null));
            assert (ws_map.get ("page_local_files").find_frame_for_panel ("directories") != null);
            assert (win.activate_action_variant ("win.reset_layout", null));
            assert (
                ws_map.get ("page_local_files").find_frame_for_panel ("directories")
                != ws_map.get ("page_local_files").find_frame_for_panel ("files")
            );
            assert (
                ws_map.get ("page_history").find_frame_for_panel ("graph")
                == ws_map.get ("page_history").find_frame_for_panel ("changes")
            );

            // Switch to Agents mode -> no stale Local Files actions, untouched Agents shouldn't save
            var agents_btn = b.get_object ("standard_mode_agents_btn") as Gtk.ToggleButton;
            assert (agents_btn != null);
            agents_btn.set_active (true);
            assert (WindowLoader.get_workspace (win) == ws_map.get ("page_agents"));
            assert (app_win.lookup_action ("panel_directories") == null);
            assert (app_win.lookup_action ("panel_sessions") != null);
            assert (menu_sec.get_n_items () == 3);

            drain_window (win);
            win.close ();
            drain_pending ();

            assert (FileUtils.test (
                Path.build_filename (sandbox.tmp_dir, Docking.STANDARD_HISTORY_PROFILE.layout_filename),
                FileTest.IS_REGULAR
            ));
            assert (FileUtils.test (
                Path.build_filename (sandbox.tmp_dir, Docking.STANDARD_LOCAL_FILES_PROFILE.layout_filename),
                FileTest.IS_REGULAR
            ));
            assert (!FileUtils.test (
                Path.build_filename (sandbox.tmp_dir, Docking.STANDARD_AGENTS_PROFILE.layout_filename),
                FileTest.EXISTS
            ));
        } catch (GLib.Error e) {
            error ("Unexpected error in mode switch test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_default_main_window_dock_frames_fit_within_paned_bounds () {
        var sandbox = new MainDockTestSandbox ();
        try {
            string[] screen_ids = {
                "log_window",
                "working_tree_window",
                "standard_history",
                "standard_local_files",
                "standard_agents"
            };
            Graphene.Point origin = Graphene.Point.zero ();

            foreach (string screen_id in screen_ids) {
                var win = WindowLoader.build_screen (screen_id, make_test_app ());
                win.set_default_size (1600, 900);
                drain_window (win);

                var ws = WindowLoader.get_workspace (win);
                assert (ws != null);
                foreach (string pid in ws.panel_specs.keys) {
                    var frame = ws.find_frame_for_panel (pid);
                    assert (frame != null);
                    var parent = frame.get_parent () as Gtk.Paned;
                    if (parent != null) {
                        Graphene.Point pt;
                        assert (frame.compute_point (parent, origin, out pt));
                        assert (pt.x >= -0.5f && pt.y >= -0.5f);
                        assert (pt.x + (float) frame.get_width () <= (float) parent.get_width () + 0.5f);
                        assert (pt.y + (float) frame.get_height () <= (float) parent.get_height () + 0.5f);
                    }
                }

                if (screen_id == "standard_local_files") {
                    var builder = WindowLoader.get_builder (win);
                    assert (builder != null);
                    var toolbar = builder.get_object ("std_local_commit_toolbar") as Gtk.Widget;
                    var commit_panel = builder.get_object ("std_local_panel_commit") as Gtk.Widget;
                    assert (toolbar != null && commit_panel != null);
                    Graphene.Point pt;
                    assert (toolbar.compute_point (commit_panel, origin, out pt));
                    assert (pt.y >= 0.0f && toolbar.get_height () > 20);
                }

                win.close ();
                drain_pending ();
            }
        } catch (GLib.Error e) {
            error ("Unexpected error in paned bounds test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_registry_and_launcher_hook () {
        var sandbox = new MainDockTestSandbox ();
        try {
            assert (WindowLoader.LAUNCHER_SPEC.root_id == "launcher_window");
            assert (WindowLoader.SCREEN_REGISTRY.size >= 21);

            var launcher = WindowLoader.build_screen ("launcher", make_test_app ());
            var builder = WindowLoader.get_builder (launcher);
            assert (builder != null);

            Gtk.Window? opened = null;
            WindowLoader.set_open_window_hook (launcher, (child) => {
                opened = child;
            });

            var btn = builder.get_object ("btn_open_prefs_window") as Gtk.Button;
            assert (btn != null);
            btn.clicked ();
            assert (opened != null);
            assert (opened.get_title () == "Preferences");
            opened.close ();
            launcher.close ();
            drain_pending ();

            foreach (string sid in WindowLoader.SCREEN_ORDER) {
                var w = WindowLoader.build_screen (sid, make_test_app ());
                assert (WindowLoader.get_screen_id (w) == sid);
                assert (WindowLoader.get_builder (w) != null);
                w.close ();
                drain_pending ();
            }

            int rc = WindowLoader.main_cli ({ "nogit", "--list" });
            assert (rc == 0);
        } catch (GLib.Error e) {
            error ("Unexpected error in registry/launcher test: %s", e.message);
        } finally {
            sandbox.cleanup ();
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

        public void track (GLib.Object obj) {
            extra_refs.add (new TrackedWeakRef (obj));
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

    private static WeakWindowTracker build_present_and_close_for_weak_check (
        string screen_id
    ) throws GLib.Error {
        var win = WindowLoader.build_screen (screen_id, make_test_app ());
        var builder = WindowLoader.get_builder (win);
        assert (builder != null);
        var tracker = new WeakWindowTracker (win, builder);
        var ws = WindowLoader.get_workspace (win);
        if (ws != null) {
            tracker.track (ws);
            assert (ws.frames.size > 0);
            tracker.track (ws.frames.get (0));
        }
        var ws_map = WindowLoader.get_mode_workspaces (win);
        if (ws_map != null) {
            foreach (var mws in ws_map.values) {
                tracker.track (mws);
                assert (mws.frames.size > 0);
                tracker.track (mws.frames.get (0));
            }
            string[] mode_btns = {
                "standard_mode_local_files_btn",
                "standard_mode_history_btn",
                "standard_mode_agents_btn"
            };
            foreach (string btn_id in mode_btns) {
                var btn = builder.get_object (btn_id);
                assert (btn != null);
                tracker.track (btn);
            }
        }
        drain_window (win);
        win.close ();
        return tracker;
    }

    private static void test_closed_windows_and_builders_finalize () {
        var sandbox = new MainDockTestSandbox ();
        try {
            var t_prefs = build_present_and_close_for_weak_check ("prefs_window");
            drain_pending ();
            t_prefs.assert_all_finalized ();

            var t_log = build_present_and_close_for_weak_check ("log_window");
            drain_pending ();
            t_log.assert_all_finalized ();

            var t_wt = build_present_and_close_for_weak_check ("working_tree_window");
            drain_pending ();
            t_wt.assert_all_finalized ();

            var t_std = build_present_and_close_for_weak_check ("standard_history");
            drain_pending ();
            t_std.assert_all_finalized ();

            // Verify DockFrame replaced during rebuild() also finalizes promptly
            var win = WindowLoader.build_screen ("log_window", make_test_app ());
            var ws = WindowLoader.get_workspace (win);
            assert (ws != null);
            var old_graph_frame = ws.find_frame_for_panel ("graph");
            assert (old_graph_frame != null);
            var old_frame_ref = GLib.WeakRef (old_graph_frame);
            old_graph_frame = null;
            assert (ws.move_panel ("graph", "changes", DropZone.CENTER));
            drain_pending ();
            assert (old_frame_ref.get () == null);
            ws.cancel_pending_save ();
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Unexpected error in window finalization test: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        Test.add_func (
            "/main_windows/profiles_default_layouts_moves_hide_restore_and_persistence",
            test_profiles_default_layouts_moves_hide_restore_and_persistence
        );
        Test.add_func (
            "/main_windows/dock_workspace_install_and_uninstall_window_actions",
            test_dock_workspace_install_and_uninstall_window_actions
        );
        Test.add_func (
            "/main_windows/log_window_docking_actions_persistence_and_snapshot",
            test_log_window_docking_actions_persistence_and_snapshot
        );
        Test.add_func (
            "/main_windows/log_window_close_without_edits_skips_save_and_pending_edit_flushes",
            test_log_window_close_without_edits_skips_save_and_pending_edit_flushes
        );
        Test.add_func (
            "/main_windows/working_tree_window_docking_actions_persistence_and_snapshot",
            test_working_tree_window_docking_actions_persistence_and_snapshot
        );
        Test.add_func (
            "/main_windows/standard_window_modes_docking_persistence_and_snapshots",
            test_standard_window_modes_docking_persistence_and_snapshots
        );
        Test.add_func (
            "/main_windows/standard_window_mode_switch_swaps_menu_actions_and_flushes_all_modes",
            test_standard_window_mode_switch_swaps_menu_actions_and_flushes_all_modes
        );
        Test.add_func (
            "/main_windows/default_main_window_dock_frames_fit_within_paned_bounds",
            test_default_main_window_dock_frames_fit_within_paned_bounds
        );
        Test.add_func (
            "/main_windows/registry_and_launcher_hook",
            test_registry_and_launcher_hook
        );
        Test.add_func (
            "/main_windows/closed_windows_and_builders_finalize",
            test_closed_windows_and_builders_finalize
        );

        return Test.run ();
    }
}
