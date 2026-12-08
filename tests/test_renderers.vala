using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    private static uint8[] render_to_bytes (
        Cairo.ImageSurface surface
    ) {
        surface.flush ();
        unowned uint8[] raw = surface.get_data ();
        int len = surface.get_stride () * surface.get_height ();
        var copy = new uint8[len];
        GLib.Memory.copy (copy, raw, (size_t) len);
        return copy;
    }

    private static bool has_non_zero_bytes (uint8[] buf) {
        foreach (uint8 b in buf) {
            if (b != 0) {
                return true;
            }
        }
        return false;
    }

    private static int count_unique_sampled_colors (Cairo.ImageSurface surface, int step = 4) {
        surface.flush ();
        unowned uint8[] data = surface.get_data ();
        int w = surface.get_width ();
        int h = surface.get_height ();
        int stride = surface.get_stride ();
        var seen = new Gee.HashSet<uint32> ();
        for (int y = 0; y < h; y += step) {
            for (int x = 0; x < w; x += step) {
                int idx = y * stride + x * 4;
                uint32 b = data[idx];
                uint32 g = data[idx + 1];
                uint32 r = data[idx + 2];
                uint32 a = data[idx + 3];
                uint32 packed = (a << 24) | (r << 16) | (g << 8) | b;
                seen.add (packed);
            }
        }
        return seen.size;
    }

    private static void pixel_rgb (
        uint8[] buf,
        int stride,
        int x,
        int y,
        out uint8 r,
        out uint8 g,
        out uint8 b
    ) {
        int idx = y * stride + x * 4;
        b = buf[idx];
        g = buf[idx + 1];
        r = buf[idx + 2];
    }

    private static void test_palette_and_16_lane_colors () {
        assert (Renderers.GRAPH_LANE_COLORS.length == 16);
        var distinct = new Gee.HashSet<string> ();
        try {
            var hex_re = new GLib.Regex ("^#[0-9a-fA-F]{6}$");
            foreach (string c in Renderers.GRAPH_LANE_COLORS) {
                assert (hex_re.match (c));
                distinct.add (c.ascii_up ());
            }
        } catch (GLib.RegexError e) {
            assert_not_reached ();
        }
        assert (distinct.size == 16);

        var palette = Theme.load_palette ();
        assert (palette.get ("bg_app").ascii_down () == "#1e1e21");
        assert (palette.get ("bg_selection").ascii_down () == "#434e90");
        assert (palette.get ("accent_primary").ascii_down () == "#2b72d6");
        assert (palette.get ("diff_added_bg").ascii_down () == "#364736");
        assert (palette.get ("diff_modified_bg").ascii_down () == "#3a3428");
        assert (palette.get ("diff_conflict_bg").ascii_down () == "#80200d");
        assert (palette.get ("status_ahead").ascii_down () == "#e07b39");
        assert (palette.get ("status_incoming").ascii_down () == "#4ea854");
    }

    private static void test_draw_non_empty_pixels () {
        int w = 320;
        int h = 240;

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_commit_graph (null, cr, w, h, SampleData.graph_commits ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 2) >= 8);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_journal_graph (null, cr, w, h, SampleData.journal_commits ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 2) >= 8);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_diff_ribbons (null, cr, w, h, SampleData.default_diff_ribbons ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 4) >= 2);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_conflict_ribbons (null, cr, w, h, SampleData.conflict_left_ribbons ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 4) >= 2);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_conflict_ribbons (null, cr, w, h, SampleData.conflict_right_ribbons ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 4) >= 2);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_overview_stripe (null, cr, w, h, SampleData.default_overview_markers ());
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 4) >= 2);
        }

        {
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, 16, 16);
            var cr = new Cairo.Context (surf);
            Renderers.draw_lane_swatch (cr, 16, 16, "#D98245", true);
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
            assert (count_unique_sampled_colors (surf, 1) >= 2);
        }
    }

    private static void test_wide_narrow_and_empty_inputs () {
        int[,] sizes = { { 90, 240 }, { 1100, 440 }, { 24, 300 } };
        for (int i = 0; i < sizes.length[0]; i++) {
            int w = sizes[i, 0];
            int h = sizes[i, 1];

            var s1 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            Renderers.draw_commit_graph (null, new Cairo.Context (s1), w, h, SampleData.graph_commits ());
            assert (has_non_zero_bytes (render_to_bytes (s1)));

            var s2 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            Renderers.draw_journal_graph (null, new Cairo.Context (s2), w, h, SampleData.journal_commits ());
            assert (has_non_zero_bytes (render_to_bytes (s2)));

            var s3 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            Renderers.draw_diff_ribbons (null, new Cairo.Context (s3), w, h, SampleData.default_diff_ribbons ());
            assert (has_non_zero_bytes (render_to_bytes (s3)));

            var s4 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            Renderers.draw_conflict_ribbons (null, new Cairo.Context (s4), w, h, SampleData.conflict_left_ribbons ());
            assert (has_non_zero_bytes (render_to_bytes (s4)));

            var s5 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            Renderers.draw_overview_stripe (null, new Cairo.Context (s5), w, h, SampleData.default_overview_markers ());
            assert (has_non_zero_bytes (render_to_bytes (s5)));
        }

        // Empty lists still paint clean background without errors
        var empty_commits = new Gee.ArrayList<GraphCommit> ();
        var e1 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 240, 200);
        Renderers.draw_commit_graph (null, new Cairo.Context (e1), 240, 200, empty_commits);
        assert (has_non_zero_bytes (render_to_bytes (e1)));

        var empty_journal = new Gee.ArrayList<JournalCommit> ();
        var e2 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 240, 200);
        Renderers.draw_journal_graph (null, new Cairo.Context (e2), 240, 200, empty_journal);
        assert (has_non_zero_bytes (render_to_bytes (e2)));

        var empty_ribbons = new Gee.ArrayList<RibbonSpec> ();
        var e3 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 40, 200);
        Renderers.draw_diff_ribbons (null, new Cairo.Context (e3), 40, 200, empty_ribbons);
        assert (has_non_zero_bytes (render_to_bytes (e3)));

        var e4 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 14, 200);
        Renderers.draw_overview_stripe (null, new Cairo.Context (e4), 14, 200, empty_ribbons);
        assert (has_non_zero_bytes (render_to_bytes (e4)));
    }

    private static void test_guard_zero_and_negative_dimensions () {
        var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, 10, 10);
        var cr = new Cairo.Context (surface);

        int[,] bad_dims = {
            { 0, 0 },
            { 0, 100 },
            { 100, 0 },
            { -10, -5 },
            { 50, -4 }
        };

        var gc = SampleData.graph_commits ();
        var jc = SampleData.journal_commits ();
        var dr = SampleData.default_diff_ribbons ();
        var cl = SampleData.conflict_left_ribbons ();
        var om = SampleData.default_overview_markers ();

        for (int i = 0; i < bad_dims.length[0]; i++) {
            int bw = bad_dims[i, 0];
            int bh = bad_dims[i, 1];
            Renderers.draw_commit_graph (null, cr, bw, bh, gc);
            Renderers.draw_journal_graph (null, cr, bw, bh, jc);
            Renderers.draw_diff_ribbons (null, cr, bw, bh, dr);
            Renderers.draw_conflict_ribbons (null, cr, bw, bh, cl);
            Renderers.draw_overview_stripe (null, cr, bw, bh, om);
            Renderers.draw_lane_swatch (cr, bw, bh, "#D98245", true);
            assert (surface.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
        }

        uint8[] data = render_to_bytes (surface);
        assert (!has_non_zero_bytes (data));
    }

    private static void test_journal_multi_incoming_and_zero_ahead () {
        var multi_incoming = new Gee.ArrayList<JournalCommit> ();
        multi_incoming.add (new JournalCommit ("a1", "ahead", true, false, "Stuart Corrans", "SC", "Today", "Ahead commit", {}));
        multi_incoming.add (new JournalCommit ("i1", "incoming", false, true, "Clara Lindqvist", "CL", "Today", "Incoming 1", {}));
        multi_incoming.add (new JournalCommit ("i2", "incoming", false, false, "Clara Lindqvist", "CL", "Today", "Incoming 2", {}));
        multi_incoming.add (new JournalCommit ("i3", "incoming", false, false, "Clara Lindqvist", "CL", "Today", "Incoming 3", {}));
        multi_incoming.add (new JournalCommit ("c1", "common", false, false, "Henrik Lind", "HR", "Yesterday", "Common base", {}));

        int w = 320;
        int h = 150;
        var s1 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
        Renderers.draw_journal_graph (null, new Cairo.Context (s1), w, h, multi_incoming);
        uint8[] buf1 = render_to_bytes (s1);
        int stride1 = s1.get_stride ();

        uint8 r, g, b;
        // Ahead orange trunk runs vertically down x=20 passing row 2 at y=65
        pixel_rgb (buf1, stride1, 20, 65, out r, out g, out b);
        assert (r > g && g > b);

        // Incoming green rail runs vertically down x=38 at y=52
        pixel_rgb (buf1, stride1, 38, 52, out r, out g, out b);
        assert (g > r && g > b);

        // S-curve connects last incoming row (row 3, cy=91, x=38) to common row (row 4, cy=117, x=20)
        pixel_rgb (buf1, stride1, 29, 104, out r, out g, out b);
        assert (g > r && g > b);

        // Zero-ahead case: starts directly with >= 2 incoming commits above common ancestor
        var zero_ahead = new Gee.ArrayList<JournalCommit> ();
        zero_ahead.add (new JournalCommit ("i1", "incoming", false, true, "Clara Lindqvist", "CL", "Today", "Incoming 1", {}));
        zero_ahead.add (new JournalCommit ("i2", "incoming", false, false, "Clara Lindqvist", "CL", "Today", "Incoming 2", {}));
        zero_ahead.add (new JournalCommit ("c1", "common", false, false, "Henrik Lind", "HR", "Yesterday", "Common base", {}));

        var s2 = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, 120);
        Renderers.draw_journal_graph (null, new Cairo.Context (s2), w, 120, zero_ahead);
        uint8[] buf2 = render_to_bytes (s2);
        int stride2 = s2.get_stride ();

        pixel_rgb (buf2, stride2, 38, 26, out r, out g, out b);
        assert (g > r && g > b);

        pixel_rgb (buf2, stride2, 29, 52, out r, out g, out b);
        assert (g > r && g > b);
    }

    private static void test_commit_graph_many_lanes_avoids_metadata_overlap () {
        var commits = new Gee.ArrayList<GraphCommit> ();
        commits.add (new GraphCommit (
            "4e1167f1",
            { "c1" },
            11,
            true,
            false,
            {},
            "Pass",
            "Stuart Corrans",
            "SC",
            "Today 14:22",
            "Implement multi-lane Cairo commit graph rendering with safe truncation for very long commit subjects",
            "Long message",
            {}
        ));
        commits.add (new GraphCommit (
            "c1",
            {},
            0,
            false,
            false,
            {},
            "Pass",
            "Clara Lindqvist",
            "CL",
            "2d ago",
            "Base",
            "Base message",
            {}
        ));

        // At 360px width with lane 11: cursor_x = 16 + 12*15 + 14 + 6 = 216
        var s360 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 360, 80);
        var cr360 = new Cairo.Context (s360);
        Renderers.draw_commit_graph (null, cr360, 360, 80, commits);
        assert (s360.status () == Cairo.Status.SUCCESS);
        assert (cr360.status () == Cairo.Status.SUCCESS);
        uint8[] buf360 = render_to_bytes (s360);
        int stride360 = s360.get_stride ();

        // Node at lane 11 (x = 16 + 11 * 15 = 181, y = 13) must be painted (not bg_app 30,30,33)
        uint8 r, g, b;
        pixel_rgb (buf360, stride360, 181, 13, out r, out g, out b);
        assert (!(r == 30 && g == 30 && b == 33));

        // Gap between truncated subject and right-aligned metadata stays clean (bg_app)
        pixel_rgb (buf360, stride360, 276, 13, out r, out g, out b);
        assert (r == 30 && g == 30 && b == 33);

        // UTF-8 multi-byte ref pill and subject truncation must not emit Pango/GLib warnings
        var utf8_commits = new Gee.ArrayList<GraphCommit> ();
        utf8_commits.add (new GraphCommit (
            "u8000001",
            {},
            11,
            true,
            false,
            { new RefPill ("origin = ▶ feature/café—résumé—very-long-branch-name-for-truncation", "head") },
            "Pass",
            "Stuart Corrans",
            "SC",
            "Today 14:22",
            "Café — résumé 🚀 multi-byte UTF-8 commit subject truncation check",
            "Msg",
            {}
        ));
        var su8 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 360, 40);
        Renderers.draw_commit_graph (null, new Cairo.Context (su8), 360, 40, utf8_commits);
        assert (su8.status () == Cairo.Status.SUCCESS);

        // Gap before right-aligned metadata (between x=216 and right metadata) remains clean
        // At 340px with lane 14 (cursor_x = 261), right metadata must be suppressed cleanly
        var commits14 = new Gee.ArrayList<GraphCommit> ();
        commits14.add (new GraphCommit (
            "4e1167f1",
            { "c1" },
            14,
            true,
            false,
            {},
            "Pass",
            "Stuart Corrans",
            "SC",
            "Today 14:22",
            "Short",
            "Msg",
            {}
        ));
        commits14.add (commits.get (1));

        var s340 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 340, 80);
        Renderers.draw_commit_graph (null, new Cairo.Context (s340), 340, 80, commits14);
        uint8[] buf340 = render_to_bytes (s340);
        int stride340 = s340.get_stride ();
        int[] check_xs = { 16, 250, 295, 320 };
        foreach (int cx in check_xs) {
            pixel_rgb (buf340, stride340, cx, 13, out r, out g, out b);
            assert (r == 30 && g == 30 && b == 33);
        }

        // At 640px width, right metadata (Pass pill / SC badge / timestamp) renders cleanly
        var s640 = new Cairo.ImageSurface (Cairo.Format.ARGB32, 640, 80);
        Renderers.draw_commit_graph (null, new Cairo.Context (s640), 640, 80, commits);
        uint8[] buf640 = render_to_bytes (s640);
        int stride640 = s640.get_stride ();
        bool any_painted = false;
        for (int x = 520; x < 628; x++) {
            pixel_rgb (buf640, stride640, x, 13, out r, out g, out b);
            if (!(r == 30 && g == 30 && b == 33)) {
                any_painted = true;
                break;
            }
        }
        assert (any_painted);
    }

    private static void test_overview_stripe_tiny_height_clamps_thumb () {
        int[,] tiny_dims = {
            { 1, 1 },
            { 2, 2 },
            { 3, 3 },
            { 4, 2 },
            { 12, 3 },
            { 14, 6 },
            { 12, 6 },
            { 14, 16 }
        };
        var markers = SampleData.default_overview_markers ();
        for (int i = 0; i < tiny_dims.length[0]; i++) {
            int w = tiny_dims[i, 0];
            int h = tiny_dims[i, 1];
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_overview_stripe (null, cr, w, h, markers);
            assert (surf.status () == Cairo.Status.SUCCESS);
            assert (cr.status () == Cairo.Status.SUCCESS);
            assert (has_non_zero_bytes (render_to_bytes (surf)));
        }
    }

    private static bool has_conflict_red_pixel_near (
        uint8[] buf,
        int stride,
        int x,
        int y,
        uint8 tr,
        uint8 tg,
        uint8 tb
    ) {
        for (int dx = -1; dx <= 1; dx++) {
            uint8 r, g, b;
            pixel_rgb (buf, stride, x + dx, y, out r, out g, out b);
            if (((int) r - (int) tr).abs () <= 25 && ((int) g - (int) tg).abs () <= 25 && ((int) b - (int) tb).abs () <= 25 && r > g + 60) {
                return true;
            }
        }
        return false;
    }

    private static void test_graph_working_tree_red_edge_and_node () {
        var rb = new RepoBuilder ();
        var settings = new NoGit.Services.SettingsService (
            null, GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new NoGit.Services.AppServices (
            new NoGit.Git.CliBackend (), settings, null, 0, false, false
        );
        try {
            string repo = rb.build_linear ();
            rb.git (repo, { "checkout", "-b", "other" });
            rb.commit_file (repo, "other.txt", "x\n", "Newer on other branch");
            rb.git (repo, { "checkout", "main" });
            rb.write_text (repo, "file.txt", "dirty\n");

            NoGit.Services.RepositorySession? session = null;
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            var ctx = GLib.MainContext.default ();
            int64 end = GLib.get_monotonic_time () + 5000000;
            while ((session == null || session.status == null || session.refs == null) && GLib.get_monotonic_time () < end) {
                ctx.iteration (true);
            }
            assert (session != null && session.status != null);

            var graph = new NoGit.ViewModels.GraphPanelViewModel (session, settings);
            end = GLib.get_monotonic_time () + 5000000;
            while ((graph.loading || graph.row_count < 3) && GLib.get_monotonic_time () < end) {
                ctx.iteration (true);
            }
            assert (graph.has_working_tree_row && graph.head_row () == 2);

            int w = 520;
            int h = 110;
            var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var cr = new Cairo.Context (surf);
            Renderers.draw_graph_rows (cr, w, h, graph, 0.0);
            uint8[] buf = render_to_bytes (surf);
            int stride = surf.get_stride ();

            string hex = Theme.load_palette ().get ("status_conflict") ?? "#d94a38";
            Gdk.RGBA rgba = {};
            rgba.parse (hex);
            uint8 tr = (uint8) (rgba.red * 255.0 + 0.5);
            uint8 tg = (uint8) (rgba.green * 255.0 + 0.5);
            uint8 tb = (uint8) (rgba.blue * 255.0 + 0.5);

            int lane_x = (int) Math.round (16.0 + graph.working_tree_lane * 15.0);
            // Row 0 hollow red ring (left side of circle)
            assert (has_conflict_red_pixel_near (buf, stride, lane_x - 4, 13, tr, tg, tb));
            // Row 0->1 FROM_NODE red edge
            assert (has_conflict_red_pixel_near (buf, stride, lane_x, 22, tr, tg, tb));
            // Row 1 PASS_THROUGH red edge across newer branch commit
            assert (has_conflict_red_pixel_near (buf, stride, lane_x, 39, tr, tg, tb));
            // Row 2 INTO_NODE red edge into HEAD at y=65
            assert (has_conflict_red_pixel_near (buf, stride, lane_x, 54, tr, tg, tb));

            graph.dispose_vm ();

            // Scoped log where HEAD didn't touch file.txt: commits stay in lane 0 and red edge connects row 0 -> row 1.
            rb.commit_file (repo, "unrelated_head.txt", "u\n", "HEAD unrelated commit");
            NoGit.Services.RepositorySession? s2 = null;
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { s2 = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            end = GLib.get_monotonic_time () + 5000000;
            while ((s2 == null || s2.status == null || s2.refs == null) && GLib.get_monotonic_time () < end) {
                ctx.iteration (true);
            }
            bool ref_done = false;
            s2.refresh_now.begin (NoGit.Services.RefreshScope.ALL, (o, r) => {
                s2.refresh_now.end (r);
                ref_done = true;
            });
            end = GLib.get_monotonic_time () + 5000000;
            while (!ref_done && GLib.get_monotonic_time () < end) {
                ctx.iteration (true);
            }
            assert (ref_done);
            var scoped = new NoGit.ViewModels.GraphPanelViewModel (s2, settings, "file.txt");
            end = GLib.get_monotonic_time () + 5000000;
            while ((scoped.loading || scoped.row_count < 2) && GLib.get_monotonic_time () < end) {
                ctx.iteration (true);
            }
            assert (scoped.has_working_tree_row && scoped.head_row () == -1);
            assert (scoped.working_tree_target_row () == 1);
            assert (scoped.graph_at (1).lane == 0 && scoped.max_lanes == 1);

            var s_surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
            var s_cr = new Cairo.Context (s_surf);
            Renderers.draw_graph_rows (s_cr, w, h, scoped, 0.0);
            uint8[] s_buf = render_to_bytes (s_surf);
            int s_stride = s_surf.get_stride ();
            assert (has_conflict_red_pixel_near (s_buf, s_stride, 16, 22, tr, tg, tb));
            assert (has_conflict_red_pixel_near (s_buf, s_stride, 16, 30, tr, tg, tb));

            scoped.dispose_vm ();
        } finally {
            services.shutdown ();
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/renderers/palette_and_16_lane_colors", test_palette_and_16_lane_colors);
        Test.add_func ("/renderers/draw_non_empty_pixels", test_draw_non_empty_pixels);
        Test.add_func ("/renderers/wide_narrow_and_empty_inputs", test_wide_narrow_and_empty_inputs);
        Test.add_func ("/renderers/guard_zero_and_negative_dimensions", test_guard_zero_and_negative_dimensions);
        Test.add_func ("/renderers/journal_multi_incoming_and_zero_ahead", test_journal_multi_incoming_and_zero_ahead);
        Test.add_func ("/renderers/commit_graph_many_lanes_avoids_metadata_overlap", test_commit_graph_many_lanes_avoids_metadata_overlap);
        Test.add_func ("/renderers/overview_stripe_tiny_height_clamps_thumb", test_overview_stripe_tiny_height_clamps_thumb);
        Test.add_func ("/renderers/graph_working_tree_red_edge_and_node", test_graph_working_tree_red_edge_and_node);

        return Test.run ();
    }
}
