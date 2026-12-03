using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    private class TestSandbox : GLib.Object {
        public string tmp_dir { get; private set; }
        private string? prev_layout_dir;
        private string? prev_log_path;

        public TestSandbox () {
            try {
                tmp_dir = GLib.DirUtils.make_tmp ("sg-dock-test-XXXXXX");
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

    private static SplitNode? find_parent_split (DockNode? node, TabGroupNode target_group) {
        var split = node as SplitNode;
        if (split == null) {
            return null;
        }
        if (split.first == target_group || split.second == target_group) {
            return split;
        }
        var left = find_parent_split (split.first, target_group);
        if (left != null) {
            return left;
        }
        return find_parent_split (split.second, target_group);
    }

    private static Gee.ArrayList<PanelSpec> make_dummy_panels () {
        var specs = new Gee.ArrayList<PanelSpec> ();
        foreach (string pid in Docking.LOG_PROFILE.panel_order) {
            string title = Docking.LOG_PROFILE.panel_titles.get (pid);
            specs.add (new PanelSpec (pid, title, new Gtk.Label (pid)));
        }
        return specs;
    }

    private static void drain_window (Gtk.Window win) {
        var ctx = GLib.MainContext.default ();
        win.present ();
        int64 deadline = GLib.get_monotonic_time () + 1500000;
        while (GLib.get_monotonic_time () < deadline) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            var child = win.get_child ();
            bool ready = win.get_mapped () && win.get_width () > 0;
            var ws = child as DockWorkspace;
            if (ready && ws != null) {
                foreach (var frame in ws.frames) {
                    if (frame.stack.get_width () <= 0) {
                        ready = false;
                        break;
                    }
                }
            }
            if (ready) {
                break;
            }
            Thread.usleep (10000);
        }
        for (int i = 0; i < 6; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (5000);
        }
    }

    private static void drain_pending () {
        var ctx = GLib.MainContext.default ();
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
    }

    private static void test_default_layout_and_profiles () {
        var sandbox = new TestSandbox ();
        try {
            var state = Docking.default_layout_state (Docking.LOG_PROFILE);
            assert (state.hidden_ids.size == 0);
            var visible_ids = collect_visible_ids (state);
            assert (contains_all_sorted (visible_ids, Docking.LOG_PROFILE.panel_order));
            assert (visible_ids.size == 7);

            var files_group = state.find_tab_group ("files");
            assert (files_group != null);
            assert (files_group.panel_ids.size == 2);
            assert (files_group.panel_ids.get (0) == "files");
            assert (files_group.panel_ids.get (1) == "comments");
            assert (files_group.active_id == "files");

            // Check log_window exact split ratios from spec
            var root = state.root as SplitNode;
            assert (root != null);
            assert (root.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (root.ratio - 0.56) < 1e-6);
            var changes_leaf = root.second as TabGroupNode;
            assert (changes_leaf != null);
            assert (changes_leaf.panel_ids.size == 1);
            assert (changes_leaf.panel_ids.get (0) == "changes");

            var top_split = root.first as SplitNode;
            assert (top_split != null);
            assert (top_split.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (top_split.ratio - 0.17) < 1e-6);

            var left_split = top_split.first as SplitNode;
            assert (left_split != null);
            assert (left_split.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (left_split.ratio - 0.34) < 1e-6);

            var right_split = top_split.second as SplitNode;
            assert (right_split != null);
            assert (right_split.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (right_split.ratio - 0.67) < 1e-6);

            var right_inner = right_split.second as SplitNode;
            assert (right_inner != null);
            assert (right_inner.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (right_inner.ratio - 0.38) < 1e-6);

            // Check all 5 profiles exist in MAIN_DOCK_PROFILES and match exact ratios
            assert (Docking.MAIN_DOCK_PROFILES.size == 5);
            assert (Docking.MAIN_DOCK_PROFILES.has_key ("log_window"));
            assert (Docking.MAIN_DOCK_PROFILES.has_key ("working_tree_window"));
            assert (Docking.MAIN_DOCK_PROFILES.has_key ("standard_history"));
            assert (Docking.MAIN_DOCK_PROFILES.has_key ("standard_local_files"));
            assert (Docking.MAIN_DOCK_PROFILES.has_key ("standard_agents"));

            // working_tree_window: horizontal 0.16, left vertical 0.33, right outer vertical 0.65,
            // right inner vertical 0.56, top files/commit horizontal 0.62
            var wt_root = Docking.WORKING_TREE_PROFILE.default_root_factory () as SplitNode;
            assert (wt_root != null);
            assert (wt_root.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (wt_root.ratio - 0.16) < 1e-6);
            var wt_left = wt_root.first as SplitNode;
            assert (wt_left != null && wt_left.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (wt_left.ratio - 0.33) < 1e-6);
            var wt_right = wt_root.second as SplitNode;
            assert (wt_right != null && wt_right.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (wt_right.ratio - 0.65) < 1e-6);
            var wt_inner = wt_right.first as SplitNode;
            assert (wt_inner != null && wt_inner.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (wt_inner.ratio - 0.56) < 1e-6);
            var wt_top = wt_inner.first as SplitNode;
            assert (wt_top != null && wt_top.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (wt_top.ratio - 0.62) < 1e-6);

            // standard_local_files: vertical 0.56, left horizontal 0.15, mid horizontal 0.64,
            // right vertical 0.56
            var lf_root = Docking.STANDARD_LOCAL_FILES_PROFILE.default_root_factory () as SplitNode;
            assert (lf_root != null && lf_root.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (lf_root.ratio - 0.56) < 1e-6);
            var lf_top = lf_root.first as SplitNode;
            assert (lf_top != null && lf_top.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (lf_top.ratio - 0.15) < 1e-6);
            var lf_mid = lf_top.second as SplitNode;
            assert (lf_mid != null && lf_mid.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (lf_mid.ratio - 0.64) < 1e-6);
            var lf_right = lf_mid.second as SplitNode;
            assert (lf_right != null && lf_right.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (lf_right.ratio - 0.56) < 1e-6);

            // standard_history: vertical 0.56, left horizontal 0.15, mid horizontal 0.67,
            // right vertical 0.42
            var sh_root = Docking.STANDARD_HISTORY_PROFILE.default_root_factory () as SplitNode;
            assert (sh_root != null && sh_root.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (sh_root.ratio - 0.56) < 1e-6);
            var sh_top = sh_root.first as SplitNode;
            assert (sh_top != null && sh_top.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (sh_top.ratio - 0.15) < 1e-6);
            var sh_mid = sh_top.second as SplitNode;
            assert (sh_mid != null && sh_mid.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (sh_mid.ratio - 0.67) < 1e-6);
            var sh_right = sh_mid.second as SplitNode;
            assert (sh_right != null && sh_right.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (sh_right.ratio - 0.42) < 1e-6);

            // standard_agents: horizontal 0.22, vertical 0.78
            var sa_root = Docking.STANDARD_AGENTS_PROFILE.default_root_factory () as SplitNode;
            assert (sa_root != null && sa_root.orientation == Gtk.Orientation.HORIZONTAL);
            assert (Math.fabs (sa_root.ratio - 0.22) < 1e-6);
            var sa_right = sa_root.second as SplitNode;
            assert (sa_right != null && sa_right.orientation == Gtk.Orientation.VERTICAL);
            assert (Math.fabs (sa_right.ratio - 0.78) < 1e-6);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_move_panel_stacks_and_collapses () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        bool moved = state.move_panel ("graph", "changes", DropZone.CENTER);
        assert (moved);

        var changes_grp = state.find_tab_group ("changes");
        assert (changes_grp != null);
        assert (changes_grp.panel_ids.size == 2);
        assert (changes_grp.panel_ids.get (0) == "changes");
        assert (changes_grp.panel_ids.get (1) == "graph");
        assert (changes_grp.active_id == "graph");
        assert (state.find_tab_group ("graph") == changes_grp);

        var visible_ids = collect_visible_ids (state);
        assert (contains_all_sorted (visible_ids, Docking.LOG_PROFILE.panel_order));
        foreach (var grp in state.iter_tab_groups ()) {
            assert (grp.panel_ids.size >= 1);
        }
    }

    private static void test_move_panel_splits_four_directions () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state.move_panel ("comments", "graph", DropZone.LEFT));

        var files_grp = state.find_tab_group ("files");
        var comments_grp = state.find_tab_group ("comments");
        var graph_grp = state.find_tab_group ("graph");
        assert (files_grp != null && files_grp.panel_ids.size == 1 && files_grp.panel_ids.get (0) == "files");
        assert (comments_grp != null && comments_grp.panel_ids.size == 1 && comments_grp.panel_ids.get (0) == "comments");
        assert (graph_grp != null && graph_grp.panel_ids.size == 1 && graph_grp.panel_ids.get (0) == "graph");
        assert (comments_grp != graph_grp);

        var left_split = find_parent_split (state.root, comments_grp);
        assert (left_split != null);
        assert (left_split.orientation == Gtk.Orientation.HORIZONTAL);
        assert (left_split.first == comments_grp);
        assert (left_split.second == graph_grp);

        DropZone[] zones = { DropZone.RIGHT, DropZone.TOP, DropZone.BOTTOM };
        Gtk.Orientation[] orients = {
            Gtk.Orientation.HORIZONTAL,
            Gtk.Orientation.VERTICAL,
            Gtk.Orientation.VERTICAL
        };
        bool[] moved_is_first = { false, true, false };

        for (int i = 0; i < zones.length; i++) {
            var s = Docking.default_layout_state (Docking.LOG_PROFILE);
            assert (s.move_panel ("comments", "graph", zones[i]));
            var f_grp = s.find_tab_group ("files");
            var c_grp = s.find_tab_group ("comments");
            var g_grp = s.find_tab_group ("graph");
            assert (f_grp != null && f_grp.panel_ids.size == 1 && f_grp.panel_ids.get (0) == "files");
            assert (c_grp != null && c_grp.panel_ids.size == 1 && c_grp.panel_ids.get (0) == "comments");
            assert (g_grp != null && g_grp.panel_ids.size == 1 && g_grp.panel_ids.get (0) == "graph");
            var split = find_parent_split (s.root, c_grp);
            assert (split != null);
            assert (split.orientation == orients[i]);
            if (moved_is_first[i]) {
                assert (split.first == c_grp && split.second == g_grp);
            } else {
                assert (split.first == g_grp && split.second == c_grp);
            }
        }
    }

    private static void test_reorder_tab_within_same_frame () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state.move_panel ("comments", "files", DropZone.CENTER, 0));
        var grp = state.find_tab_group ("files");
        assert (grp != null);
        assert (grp.panel_ids.size == 2);
        assert (grp.panel_ids.get (0) == "comments");
        assert (grp.panel_ids.get (1) == "files");
        assert (grp.active_id == "comments");

        assert (state.reorder_tab ("comments", 1));
        assert (grp.panel_ids.get (0) == "files");
        assert (grp.panel_ids.get (1) == "comments");
        assert (grp.active_id == "comments");
    }

    private static void test_hide_show_all_panels_and_reset () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state.hide_panel ("comments"));
        assert ("comments" in state.hidden_ids);
        assert (state.find_tab_group ("comments") == null);

        assert (state.show_panel ("comments"));
        assert (!("comments" in state.hidden_ids));
        var grp = state.find_tab_group ("comments");
        assert (grp != null && ("files" in grp.panel_ids));

        foreach (string pid in Docking.LOG_PROFILE.panel_order) {
            assert (state.hide_panel (pid));
        }
        assert (state.root == null);
        assert (contains_all_sorted (state.hidden_ids, Docking.LOG_PROFILE.panel_order));

        assert (state.show_panel ("graph"));
        var leaf = state.root as TabGroupNode;
        assert (leaf != null);
        assert (leaf.panel_ids.size == 1 && leaf.panel_ids.get (0) == "graph");

        state.reset ();
        assert (state.hidden_ids.size == 0);
        assert (collect_visible_ids (state).size == 7);
    }

    private static void test_last_known_group_and_graph_restore_ratio () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state.hide_panel ("comments"));
        var lkg = state.last_known_group.get ("comments");
        assert (lkg != null && lkg.size == 1 && lkg.get (0) == "files");

        assert (state.show_panel ("comments"));
        assert (state.move_panel ("comments", "graph", DropZone.LEFT));
        assert (!state.last_known_group.has_key ("comments"));
        assert (state.hide_panel ("comments"));
        assert (!state.last_known_group.has_key ("comments"));
        assert (state.show_panel ("comments"));

        var files_grp = state.find_tab_group ("files");
        var comments_grp = state.find_tab_group ("comments");
        assert (files_grp != null && comments_grp != null);
        assert (comments_grp != files_grp);
        assert (comments_grp.panel_ids.size == 1 && comments_grp.panel_ids.get (0) == "comments");

        var state2 = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state2.hide_panel ("comments"));
        assert (state2.hide_panel ("files"));
        assert (state2.show_panel ("comments"));
        assert (state2.show_panel ("files"));
        assert (state2.hide_panel ("comments"));
        assert (!state2.last_known_group.has_key ("comments"));
        assert (state2.show_panel ("comments"));
        assert (state2.find_tab_group ("comments") != state2.find_tab_group ("files"));

        var state3 = Docking.default_layout_state (Docking.LOG_PROFILE);
        assert (state3.hide_panel ("graph"));
        assert (state3.show_panel ("graph"));
        var r = state3.root as SplitNode;
        assert (r != null);
        assert (r.orientation == Gtk.Orientation.HORIZONTAL);
        assert (Math.fabs (r.ratio - 0.50) < 1e-6);
        var f = r.first as TabGroupNode;
        assert (f != null && f.panel_ids.size == 1 && f.panel_ids.get (0) == "graph");
    }

    private static void test_compute_drop_zone_edges_and_center () {
        assert (Docking.compute_drop_zone (400, 400, 200, 200) == DropZone.CENTER);
        assert (Docking.compute_drop_zone (400, 400, 20, 200) == DropZone.LEFT);
        assert (Docking.compute_drop_zone (400, 400, 380, 200) == DropZone.RIGHT);
        assert (Docking.compute_drop_zone (400, 400, 200, 20) == DropZone.TOP);
        assert (Docking.compute_drop_zone (400, 400, 200, 380) == DropZone.BOTTOM);
        assert (Docking.compute_drop_zone (0, 0, 0, 0) == DropZone.CENTER);
    }

    private static void test_layout_json_round_trip_and_atomic_save () {
        var sandbox = new TestSandbox ();
        try {
            string nested_dir = Path.build_filename (sandbox.tmp_dir, "nested");
            string target = Path.build_filename (nested_dir, "log_layout.json");
            var state = Docking.default_layout_state (Docking.LOG_PROFILE);
            state.move_panel ("graph", "changes", DropZone.CENTER);
            state.hide_panel ("comments");
            var split = state.root as SplitNode;
            if (split != null) {
                split.ratio = 0.71;
            }

            string? saved = Docking.save_layout (state, target);
            assert (saved == target);
            assert (FileUtils.test (target, FileTest.IS_REGULAR));

            // Verify zero leftover .tmp or goutputstream files in nested_dir
            var entries = new Gee.ArrayList<string> ();
            try {
                var d = Dir.open (nested_dir);
                string? name;
                while ((name = d.read_name ()) != null) {
                    entries.add (name);
                }
            } catch (GLib.FileError e) {
                assert_not_reached ();
            }
            assert (entries.size == 1);
            assert (entries.get (0) == "log_layout.json");

            // Parse written JSON and verify version/root/hidden_ids
            var parser = new Json.Parser ();
            try {
                parser.load_from_file (target);
            } catch (GLib.Error e) {
                error ("Failed to parse saved JSON: %s", e.message);
            }
            var root_node = parser.get_root ();
            assert (root_node != null && root_node.get_node_type () == Json.NodeType.OBJECT);
            var obj = root_node.get_object ();
            assert (obj.get_int_member ("version") == 1);

            var gen1 = new Json.Generator ();
            gen1.pretty = true;
            gen1.set_root (root_node);
            var gen2 = new Json.Generator ();
            gen2.pretty = true;
            gen2.set_root (Docking.layout_to_json (state));
            assert (gen1.to_data (null) == gen2.to_data (null));

            var loaded = Docking.load_layout (target, Docking.LOG_PROFILE);
            assert (loaded.hidden_ids.size == 1 && loaded.hidden_ids.get (0) == "comments");
            var loaded_root = loaded.root as SplitNode;
            assert (loaded_root != null);
            assert (Math.fabs (loaded_root.ratio - 0.71) < 1e-6);
            var changes_grp = loaded.find_tab_group ("changes");
            assert (changes_grp != null);
            assert (changes_grp.panel_ids.size == 2);
            assert (changes_grp.panel_ids.get (0) == "changes");
            assert (changes_grp.panel_ids.get (1) == "graph");
            assert (changes_grp.active_id == "graph");
        } finally {
            sandbox.cleanup ();
        }
    }

    private static Json.Node parse_json_str (string json_text) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (json_text, -1);
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
        return parser.get_root ();
    }

    private static void test_load_layout_recovers_from_invalid_json () {
        var sandbox = new TestSandbox ();
        try {
            // Missing file -> default
            var missing = Docking.load_layout (
                Path.build_filename (sandbox.tmp_dir, "does_not_exist.json"),
                Docking.LOG_PROFILE
            );
            assert (missing.hidden_ids.size == 0);
            assert (collect_visible_ids (missing).size == 7);

            // Corrupt JSON -> default
            string corrupt_path = Path.build_filename (sandbox.tmp_dir, "corrupt.json");
            try {
                FileUtils.set_contents (corrupt_path, "{not valid json");
            } catch (GLib.FileError e) {
                assert_not_reached ();
            }
            var recovered = Docking.load_layout (corrupt_path, Docking.LOG_PROFILE);
            assert (recovered.hidden_ids.size == 0);
            assert (collect_visible_ids (recovered).size == 7);

            // Non-object JSON -> default
            var non_obj = Docking.layout_from_json (parse_json_str ("[1, 2, 3]"), Docking.LOG_PROFILE);
            assert (non_obj.hidden_ids.size == 0);
            assert (collect_visible_ids (non_obj).size == 7);

            // Null root node -> default
            var null_node = Docking.layout_from_json (null, Docking.LOG_PROFILE);
            assert (null_node.hidden_ids.size == 0);
            assert (collect_visible_ids (null_node).size == 7);

            // Wrong version -> default
            var wrong_ver = Docking.layout_from_json (
                parse_json_str ("{\"version\": 99, \"root\": null, \"hidden_ids\": []}"),
                Docking.LOG_PROFILE
            );
            assert (wrong_ver.hidden_ids.size == 0);
            assert (collect_visible_ids (wrong_ver).size == 7);

            // Boolean version -> default
            var bool_ver = Docking.layout_from_json (
                parse_json_str ("{\"version\": true, \"root\": null, \"hidden_ids\": [\"graph\"]}"),
                Docking.LOG_PROFILE
            );
            assert (bool_ver.hidden_ids.size == 0);
            assert (collect_visible_ids (bool_ver).size == 7);

            // Missing root member -> default
            var missing_root = Docking.layout_from_json (
                parse_json_str ("{\"version\": 1}"),
                Docking.LOG_PROFILE
            );
            assert (missing_root.hidden_ids.size == 0);
            assert (collect_visible_ids (missing_root).size == 7);

            // Explicit root: null -> all panels hidden
            var explicit_null_root = Docking.layout_from_json (
                parse_json_str (
                    "{\"version\": 1, \"root\": null, \"hidden_ids\": [\"repositories\", \"branches\", \"graph\", \"commit\", \"files\", \"comments\", \"changes\"]}"
                ),
                Docking.LOG_PROFILE
            );
            assert (explicit_null_root.root == null);
            assert (collect_visible_ids (explicit_null_root).size == 0);
            assert (explicit_null_root.hidden_ids.size == 7);

            // Unknown, duplicate, and omitted panels -> normalized cleanly
            string partial_json = """
            {
              "version": 1,
              "root": {
                "type": "split",
                "orientation": "horizontal",
                "ratio": 0.4,
                "first": {
                  "type": "tabs",
                  "panel_ids": ["bogus", "graph", "graph"],
                  "active_id": "bogus"
                },
                "second": {
                  "type": "tabs",
                  "panel_ids": ["only_unknown"],
                  "active_id": "only_unknown"
                }
              },
              "hidden_ids": ["graph", "changes", "unknown_hidden"]
            }
            """;
            var partial = Docking.layout_from_json (parse_json_str (partial_json), Docking.LOG_PROFILE);
            assert (partial.find_tab_group ("graph") != null);
            assert ("changes" in partial.hidden_ids);
            var visible = collect_visible_ids (partial);
            assert (visible.size == 1 && visible.get (0) == "graph");
            var expected_hidden = new string[] {
                "repositories", "branches", "commit", "files", "comments", "changes"
            };
            assert (contains_all_sorted (partial.hidden_ids, expected_hidden));
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_load_and_save_permission_and_directory_fallback () {
        var sandbox = new TestSandbox ();
        try {
            // Directory in place of target file -> load recovers cleanly, save returns null
            string dir_target = Path.build_filename (sandbox.tmp_dir, "as_dir.json");
            assert (DirUtils.create (dir_target, 0755) == 0);

            var recovered = Docking.load_layout (dir_target, Docking.LOG_PROFILE);
            assert (recovered.hidden_ids.size == 0);
            assert (collect_visible_ids (recovered).size == 7);

            var state = Docking.default_layout_state (Docking.LOG_PROFILE);
            string? saved = Docking.save_layout (state, dir_target);
            assert (saved == null);

            // Read-only parent directory (if non-root) -> save returns null and leaves zero .tmp files
            if (Environment.get_user_name () != "root") {
                string ro_dir = Path.build_filename (sandbox.tmp_dir, "readonly");
                assert (DirUtils.create (ro_dir, 0755) == 0);
                FileUtils.chmod (ro_dir, 0555);
                string ro_target = Path.build_filename (ro_dir, "log_layout.json");
                string? saved_ro = Docking.save_layout (state, ro_target);
                assert (saved_ro == null);

                FileUtils.chmod (ro_dir, 0755);
                var dir = Dir.open (ro_dir);
                assert (dir.read_name () == null);
            }
        } catch (GLib.FileError e) {
            assert_not_reached ();
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_resolve_layout_path_env_override () {
        var sandbox = new TestSandbox ();
        try {
            // With both set in sandbox, resolves to sandbox/log_layout.json
            string resolved = Docking.resolve_layout_path (Docking.LOG_PROFILE);
            assert (Path.get_dirname (resolved) == sandbox.tmp_dir);
            assert (Path.get_basename (resolved) == "log_layout.json");

            // Other profiles honor NOGIT_LAYOUT_DIR
            string wt_resolved = Docking.resolve_layout_path (Docking.WORKING_TREE_PROFILE);
            assert (Path.get_dirname (wt_resolved) == sandbox.tmp_dir);
            assert (Path.get_basename (wt_resolved) == "working_tree_layout.json");

            // When NOGIT_LAYOUT_DIR unset, LOG_PROFILE honors NOGIT_LOG_LAYOUT_PATH
            Environment.unset_variable ("NOGIT_LAYOUT_DIR");
            string custom_log = Path.build_filename (sandbox.tmp_dir, "override_log.json");
            Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", custom_log, true);
            assert (Docking.resolve_layout_path (Docking.LOG_PROFILE) == custom_log);

            // Explicit path always wins
            string explicit_path = Path.build_filename (sandbox.tmp_dir, "custom.json");
            assert (Docking.resolve_layout_path (Docking.LOG_PROFILE, explicit_path) == explicit_path);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static void test_dock_workspace_reparents_and_persists () {
        var sandbox = new TestSandbox ();
        string layout_file = Path.build_filename (sandbox.tmp_dir, "ws_layout.json");
        var ws = new DockWorkspace (make_dummy_panels (), layout_file, Docking.LOG_PROFILE);
        var win = new Gtk.Window ();
        win.set_default_size (1200, 800);
        win.set_child (ws);
        drain_window (win);

        var files_frame = ws.find_frame_for_panel ("files");
        var comments_frame = ws.find_frame_for_panel ("comments");
        assert (files_frame != null && files_frame == comments_frame);
        assert (ws.find_frame_for_panel ("graph") != files_frame);

        assert (ws.move_panel ("graph", "changes", DropZone.CENTER));
        assert (ws.find_frame_for_panel ("graph") == ws.find_frame_for_panel ("changes"));
        assert (ws.move_panel ("commit", "changes", DropZone.LEFT));
        assert (ws.find_frame_for_panel ("commit") != ws.find_frame_for_panel ("changes"));

        foreach (string pid in Docking.LOG_PROFILE.panel_order) {
            assert (ws.hide_panel (pid));
        }
        assert (ws.empty_state.get_visible ());
        ws.reset_layout ();
        assert (!ws.empty_state.get_visible ());

        assert (ws.hide_panel ("branches"));
        assert (ws.move_panel ("commit", "files", DropZone.CENTER));
        ws.flush_save ();
        win.close ();
        drain_pending ();

        var ws2 = new DockWorkspace (make_dummy_panels (), layout_file, Docking.LOG_PROFILE);
        assert (ws2.find_frame_for_panel ("branches") == null);
        assert (ws2.find_frame_for_panel ("commit") == ws2.find_frame_for_panel ("files"));

        sandbox.cleanup ();
    }

    private static Gtk.Application? _test_app = null;

    private static Gtk.Application make_test_app () {
        if (_test_app == null) {
            _test_app = new Gtk.Application ("dev.nogit.NoGit.DockTest", ApplicationFlags.NON_UNIQUE);
            try {
                _test_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register test Gtk.Application: %s", e.message);
            }
        }
        return _test_app;
    }

    private static void test_dock_workspace_actions_tabs_and_paned_ratios () {
        var sandbox = new TestSandbox ();
        string layout_file = Path.build_filename (sandbox.tmp_dir, "actions_layout.json");
        var vis_events = new Gee.ArrayList<string> ();
        var ws = new DockWorkspace (
            make_dummy_panels (),
            layout_file,
            Docking.LOG_PROFILE,
            (pid, vis) => {
                vis_events.add ("%s:%s".printf (pid, vis ? "1" : "0"));
            }
        );

        var app = make_test_app ();
        var win = new Gtk.ApplicationWindow (app);
        win.set_default_size (1200, 800);
        win.set_child (ws);
        var actions = ws.install_window_actions (win);
        drain_window (win);

        // Root vertical paned applies initial 0.56 ratio on allocation
        var root_paned = ws.container.get_first_child () as Gtk.Paned;
        assert (root_paned != null);
        assert (root_paned.get_height () > 100);
        double actual_ratio = (double) root_paned.get_position () / (double) root_paned.get_height ();
        assert (Math.fabs (actual_ratio - 0.56) < 0.05);

        // Tab activation updates stack visible child and active CSS class
        var files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.stack.get_visible_child_name () == "files");
        assert (ws.activate_tab ("comments"));
        assert (files_frame.stack.get_visible_child_name () == "comments");
        assert (files_frame.tab_widgets.get ("comments").has_css_class ("active"));
        assert (!files_frame.tab_widgets.get ("files").has_css_class ("active"));

        // Window action toggles panel visibility and syncs state + callback
        actions.get ("graph").activate (null);
        assert (ws.find_frame_for_panel ("graph") == null);
        assert (!actions.get ("graph").get_state ().get_boolean ());
        assert ("graph:0" in vis_events);

        actions.get ("graph").activate (null);
        assert (ws.find_frame_for_panel ("graph") != null);
        assert (actions.get ("graph").get_state ().get_boolean ());
        assert ("graph:1" in vis_events);

        // set_panel_visible & uninstall_window_actions
        assert (ws.set_panel_visible ("branches", false));
        assert (ws.find_frame_for_panel ("branches") == null);
        assert (ws.set_panel_visible ("branches", true));
        assert (ws.find_frame_for_panel ("branches") != null);

        ws.uninstall_window_actions (win);
        assert (win.lookup_action ("panel_graph") == null);
        assert (win.lookup_action ("reset_layout") == null);

        win.close ();
        drain_pending ();
        sandbox.cleanup ();
    }

    private static void test_tab_reorder_both_directions_and_three_tabs () {
        var state = Docking.default_layout_state (Docking.LOG_PROFILE);
        // 0 -> 1
        assert (state.move_panel ("files", "comments", DropZone.CENTER, 1));
        var grp = state.find_tab_group ("files");
        assert (grp != null);
        assert (grp.panel_ids.get (0) == "comments" && grp.panel_ids.get (1) == "files");
        assert (grp.active_id == "files");

        // 1 -> 0
        assert (state.move_panel ("files", "comments", DropZone.CENTER, 0));
        assert (grp.panel_ids.get (0) == "files" && grp.panel_ids.get (1) == "comments");

        // 3-tab group: add 'changes', then reorder 0->1, 0->2, 2->0, 2->1
        assert (state.move_panel ("changes", "files", DropZone.CENTER));
        grp = state.find_tab_group ("files");
        assert (grp != null && grp.panel_ids.size == 3);
        assert (grp.panel_ids.get (0) == "files");
        assert (grp.panel_ids.get (1) == "comments");
        assert (grp.panel_ids.get (2) == "changes");

        assert (state.move_panel ("files", "comments", DropZone.CENTER, 1));
        assert (grp.panel_ids.get (0) == "comments");
        assert (grp.panel_ids.get (1) == "files");
        assert (grp.panel_ids.get (2) == "changes");

        assert (state.move_panel ("comments", "changes", DropZone.CENTER, 2));
        assert (grp.panel_ids.get (0) == "files");
        assert (grp.panel_ids.get (1) == "changes");
        assert (grp.panel_ids.get (2) == "comments");

        assert (state.move_panel ("comments", "files", DropZone.CENTER, 0));
        assert (grp.panel_ids.get (0) == "comments");
        assert (grp.panel_ids.get (1) == "files");
        assert (grp.panel_ids.get (2) == "changes");

        assert (state.move_panel ("changes", "files", DropZone.CENTER, 1));
        assert (grp.panel_ids.get (0) == "comments");
        assert (grp.panel_ids.get (1) == "changes");
        assert (grp.panel_ids.get (2) == "files");
    }

    private static void test_startup_no_spurious_save_and_dnd_behaviors () {
        var sandbox = new TestSandbox ();
        string layout_file = Path.build_filename (sandbox.tmp_dir, "startup_and_dnd.json");
        var ws = new DockWorkspace (make_dummy_panels (), layout_file, Docking.LOG_PROFILE);
        var win = new Gtk.Window ();
        win.set_default_size (1200, 800);
        win.set_child (ws);
        drain_window (win);

        // Startup paned allocation must not mutate nested ratios or schedule a save
        assert (!ws.is_settling);
        assert (!ws.has_pending_save);
        assert (!FileUtils.test (layout_file, FileTest.EXISTS));

        var root = ws.state.root as SplitNode;
        assert (root != null && Math.fabs (root.ratio - 0.56) < 1e-6);
        var top_split = root.first as SplitNode;
        assert (top_split != null && Math.fabs (top_split.ratio - 0.17) < 1e-6);
        var right_split = top_split.second as SplitNode;
        assert (right_split != null && Math.fabs (right_split.ratio - 0.67) < 1e-6);

        // User divider drag after settling DOES update ratio and schedule save
        var root_paned = ws.container.get_first_child () as Gtk.Paned;
        assert (root_paned != null);
        int span = root_paned.get_height ();
        root_paned.set_position ((int) Math.round ((double) span * 0.45));
        assert (Math.fabs (root.ratio - 0.45) < 0.03);
        assert (ws.has_pending_save);
        ws.cancel_pending_save ();
        assert (!ws.has_pending_save);

        // Left-to-right and right-to-left on_tab_drop
        var files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.get (0) == "files");
        assert (files_frame.node.panel_ids.get (1) == "comments");

        ws.prepare_drag ("files");
        assert (files_frame.on_tab_drop ("files", "comments"));
        assert (ws.active_drag_panel_id == null);
        files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.get (0) == "comments");
        assert (files_frame.node.panel_ids.get (1) == "files");

        ws.prepare_drag ("files");
        assert (files_frame.on_tab_drop ("files", "comments"));
        assert (ws.active_drag_panel_id == null);
        files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.get (0) == "files");
        assert (files_frame.node.panel_ids.get (1) == "comments");

        // Dragging active tab onto its own multi-tab frame body
        drain_window (win);
        files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        double stack_w = (double) files_frame.stack.get_width ();
        double stack_h = (double) files_frame.stack.get_height ();
        assert (stack_w > 40.0 && stack_h > 40.0);

        ws.prepare_drag ("files");
        assert (files_frame.on_body_hover (stack_w * 0.5, stack_h * 0.5) == (Gdk.DragAction) 0);
        assert (!ws.preview_box.get_visible ());
        assert (!files_frame.on_body_drop ("files", stack_w * 0.5, stack_h * 0.5));
        assert (ws.active_drag_panel_id == null);

        // Right-edge hover shows drop preview; clear_drop_preview hides it
        ws.prepare_drag ("files");
        assert (files_frame.on_body_hover (stack_w - 4.0, stack_h * 0.5) == Gdk.DragAction.MOVE);
        assert (ws.preview_box.get_visible ());
        ws.clear_drop_preview ();
        assert (!ws.preview_box.get_visible ());

        // Right-edge drop splits 'files' out of ['files', 'comments']
        assert (files_frame.on_body_drop ("files", stack_w - 4.0, stack_h * 0.5));
        assert (ws.active_drag_panel_id == null);
        assert (!ws.preview_box.get_visible ());
        assert (ws.find_frame_for_panel ("files") != ws.find_frame_for_panel ("comments"));

        // Single-panel self-hover suppression
        drain_window (win);
        var single_frame = ws.find_frame_for_panel ("files");
        assert (single_frame != null);
        ws.prepare_drag ("files");
        assert (single_frame.on_tab_hover ("files") == (Gdk.DragAction) 0);
        assert (single_frame.on_bar_hover () == (Gdk.DragAction) 0);
        assert (single_frame.on_body_hover (20.0, 20.0) == (Gdk.DragAction) 0);
        assert (!ws.preview_box.get_visible ());
        ws.end_drag ();

        ws.cancel_pending_save ();
        win.close ();
        drain_pending ();
        sandbox.cleanup ();
    }

    private static bool has_drop_target (GLib.ListModel controllers) {
        uint n = controllers.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var obj = controllers.get_object (i);
            if (obj is Gtk.DropTarget) {
                return true;
            }
        }
        return false;
    }

    private static void test_multi_tab_self_hover_and_spacer_bar_drop () {
        var sandbox = new TestSandbox ();
        string layout_file = Path.build_filename (sandbox.tmp_dir, "spacer_dnd.json");
        var ws = new DockWorkspace (make_dummy_panels (), layout_file, Docking.LOG_PROFILE);
        var win = new Gtk.Window ();
        win.set_default_size (1200, 800);
        win.set_child (ws);
        drain_window (win);

        var files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.get (0) == "files");
        assert (files_frame.node.panel_ids.get (1) == "comments");

        assert (files_frame.tab_bar_spacer.get_parent () == files_frame.tab_bar);
        assert (!has_drop_target (files_frame.tab_bar.observe_controllers ()));
        assert (has_drop_target (files_frame.tab_bar_spacer.observe_controllers ()));

        ws.prepare_drag ("files");
        assert (files_frame.on_tab_hover ("files") == (Gdk.DragAction) 0);
        assert (!ws.preview_box.get_visible ());
        assert (!files_frame.on_tab_drop ("files", "files"));
        assert (ws.active_drag_panel_id == null);
        files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.size == 2);
        assert (files_frame.node.panel_ids.get (0) == "files");
        assert (files_frame.node.panel_ids.get (1) == "comments");

        ws.prepare_drag ("commit");
        assert (files_frame.on_bar_hover () == Gdk.DragAction.MOVE);
        assert (ws.preview_box.get_visible ());
        assert (files_frame.on_bar_drop ("commit"));
        assert (ws.active_drag_panel_id == null);
        assert (!ws.preview_box.get_visible ());
        files_frame = ws.find_frame_for_panel ("files");
        assert (files_frame != null);
        assert (files_frame.node.panel_ids.size == 3);
        assert (files_frame.node.panel_ids.get (0) == "files");
        assert (files_frame.node.panel_ids.get (1) == "comments");
        assert (files_frame.node.panel_ids.get (2) == "commit");
        assert (files_frame.node.active_id == "commit");

        ws.cancel_pending_save ();
        win.close ();
        drain_pending ();
        sandbox.cleanup ();
    }

    private static void test_close_without_edits_skips_save_and_pending_edit_flushes () {
        var sandbox = new TestSandbox ();
        string layout_file = Path.build_filename (sandbox.tmp_dir, "log_layout.json");

        // Untouched open + close must NOT write layout_file
        var ws = new DockWorkspace (make_dummy_panels (), null, Docking.LOG_PROFILE);
        assert (ws.layout_path == layout_file);
        assert (!FileUtils.test (layout_file, FileTest.EXISTS));

        var app = make_test_app ();
        var win = new Gtk.ApplicationWindow (app);
        win.set_default_size (1200, 800);
        win.set_child (ws);
        ws.connect_close_flush (win);
        drain_window (win);
        assert (!ws.has_pending_save);
        win.close ();
        drain_pending ();
        assert (!FileUtils.test (layout_file, FileTest.EXISTS));

        // Pending edit before close MUST flush to disk on close-request
        var ws2 = new DockWorkspace (make_dummy_panels (), null, Docking.LOG_PROFILE);
        var win2 = new Gtk.ApplicationWindow (app);
        win2.set_default_size (1200, 800);
        win2.set_child (ws2);
        ws2.connect_close_flush (win2);
        drain_window (win2);
        assert (ws2.move_panel ("graph", "changes", DropZone.CENTER));
        assert (ws2.has_pending_save);
        win2.close ();
        drain_pending ();
        assert (!ws2.has_pending_save);
        assert (FileUtils.test (layout_file, FileTest.IS_REGULAR));

        // Reload and verify persisted layout
        var ws3 = new DockWorkspace (make_dummy_panels (), null, Docking.LOG_PROFILE);
        assert (ws3.find_frame_for_panel ("graph") == ws3.find_frame_for_panel ("changes"));

        sandbox.cleanup ();
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        try {
            Theme.apply_dark_theme ();
        } catch (GLib.Error e) {
            error ("Failed to apply dark theme: %s", e.message);
        }

        Test.add_func ("/docking/default_layout_and_profiles", test_default_layout_and_profiles);
        Test.add_func ("/docking/move_panel_stacks_and_collapses", test_move_panel_stacks_and_collapses);
        Test.add_func ("/docking/move_panel_splits_four_directions", test_move_panel_splits_four_directions);
        Test.add_func ("/docking/reorder_tab_within_same_frame", test_reorder_tab_within_same_frame);
        Test.add_func ("/docking/hide_show_all_panels_and_reset", test_hide_show_all_panels_and_reset);
        Test.add_func ("/docking/last_known_group_and_graph_restore_ratio", test_last_known_group_and_graph_restore_ratio);
        Test.add_func ("/docking/compute_drop_zone_edges_and_center", test_compute_drop_zone_edges_and_center);
        Test.add_func ("/docking/layout_json_round_trip_and_atomic_save", test_layout_json_round_trip_and_atomic_save);
        Test.add_func ("/docking/load_layout_recovers_from_invalid_json", test_load_layout_recovers_from_invalid_json);
        Test.add_func ("/docking/load_and_save_permission_and_directory_fallback", test_load_and_save_permission_and_directory_fallback);
        Test.add_func ("/docking/resolve_layout_path_env_override", test_resolve_layout_path_env_override);
        Test.add_func ("/docking/dock_workspace_reparents_and_persists", test_dock_workspace_reparents_and_persists);
        Test.add_func ("/docking/dock_workspace_actions_tabs_and_paned_ratios", test_dock_workspace_actions_tabs_and_paned_ratios);
        Test.add_func ("/docking/tab_reorder_both_directions_and_three_tabs", test_tab_reorder_both_directions_and_three_tabs);
        Test.add_func ("/docking/startup_no_spurious_save_and_dnd_behaviors", test_startup_no_spurious_save_and_dnd_behaviors);
        Test.add_func ("/docking/multi_tab_self_hover_and_spacer_bar_drop", test_multi_tab_self_hover_and_spacer_bar_drop);
        Test.add_func ("/docking/close_without_edits_skips_save_and_pending_edit_flushes", test_close_without_edits_skips_save_and_pending_edit_flushes);

        return Test.run ();
    }
}
