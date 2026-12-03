using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

/*
 * Visual regression test: renders every registered screen (plus the launcher) to PNG and
 * compares it with the committed baseline in tests/baseline/.
 *
 * Environment (set by tests/meson.build):
 *   NOGIT_BASELINE_DIR       directory holding <screen_id>.png baselines (source tree)
 *   NOGIT_VISUAL_OUT         where actual renders and diff images of failing screens are written
 *   NOGIT_UPDATE_BASELINE=1  overwrite the baselines with the current renders instead of comparing
 *   NOGIT_VISUAL_MAX_DIFF    max fraction of differing pixels per screen (default 0.002 = 0.2 %)
 *   NOGIT_VISUAL_CHANNEL_TOL max per-channel difference (0-255) still counted as equal (default 24)
 */
namespace NoGitTests {

    private string baseline_dir;
    private string out_dir;
    private bool update_mode;
    private double max_diff_fraction;
    private int channel_tolerance;

    private string require_env (string name) {
        string? v = Environment.get_variable (name);
        if (v == null || v == "") {
            error ("%s is not set (run this test through `meson test`)", name);
        }
        return v;
    }

    private Cairo.ImageSurface load_png (string path) {
        var surface = new Cairo.ImageSurface.from_png (path);
        if (surface.status () != Cairo.Status.SUCCESS) {
            error ("Cannot read PNG %s: %s", path, surface.status ().to_string ());
        }
        surface.flush ();
        return surface;
    }

    private void copy_file (string from, string to) {
        try {
            File.new_for_path (from).copy (File.new_for_path (to), FileCopyFlags.OVERWRITE);
        } catch (GLib.Error e) {
            error ("Cannot copy %s to %s: %s", from, to, e.message);
        }
    }

    private void render_screen (string sid, string path) {
        Gtk.Window? win = null;
        try {
            win = Navigator.build_window (sid);
            Widgets.render_widget_to_png (win, path);
        } catch (GLib.Error e) {
            error ("Rendering %s failed: %s", sid, e.message);
        } finally {
            if (win != null) {
                win.close ();
            }
        }
    }

    /* Returns the number of differing pixels and writes a diff image when any differ. */
    private int compare_surfaces (Cairo.ImageSurface expected, Cairo.ImageSurface actual, string diff_path) {
        int w = expected.get_width ();
        int h = expected.get_height ();
        var diff = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
        diff.flush ();

        unowned uchar[] e = expected.get_data ();
        unowned uchar[] a = actual.get_data ();
        unowned uchar[] d = diff.get_data ();
        int es = expected.get_stride ();
        int as_ = actual.get_stride ();
        int ds = diff.get_stride ();

        int differing = 0;
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                int ei = y * es + x * 4;
                int ai = y * as_ + x * 4;
                int di = y * ds + x * 4;
                bool same = true;
                for (int c = 0; c < 4; c++) {
                    int dv = (int) e[ei + c] - (int) a[ai + c];
                    if (dv < 0) {
                        dv = -dv;
                    }
                    if (dv > channel_tolerance) {
                        same = false;
                        break;
                    }
                }
                if (same) {
                    // dimmed copy of the expected pixel (ARGB32 = B,G,R,A in memory on little endian)
                    d[di + 0] = e[ei + 0] / 4;
                    d[di + 1] = e[ei + 1] / 4;
                    d[di + 2] = e[ei + 2] / 4;
                    d[di + 3] = 255;
                } else {
                    differing++;
                    d[di + 0] = 0;
                    d[di + 1] = 0;
                    d[di + 2] = 255;
                    d[di + 3] = 255;
                }
            }
        }
        if (differing > 0) {
            diff.mark_dirty ();
            diff.write_to_png (diff_path);
        }
        return differing;
    }

    private string? check_screen (string sid) {
        string actual_path = Path.build_filename (out_dir, "%s.png".printf (sid));
        string baseline_path = Path.build_filename (baseline_dir, "%s.png".printf (sid));
        render_screen (sid, actual_path);

        if (update_mode) {
            copy_file (actual_path, baseline_path);
            Test.message ("updated baseline %s", baseline_path);
            return null;
        }

        if (!FileUtils.test (baseline_path, FileTest.EXISTS)) {
            return "No baseline for '%s' (%s). Create it with: meson compile -C build update-baseline".printf (
                sid, baseline_path
            );
        }

        var expected = load_png (baseline_path);
        var actual = load_png (actual_path);
        if (expected.get_width () != actual.get_width () || expected.get_height () != actual.get_height ()) {
            return "'%s' size changed: baseline %dx%d, actual %dx%d (actual render: %s)".printf (
                sid, expected.get_width (), expected.get_height (),
                actual.get_width (), actual.get_height (), actual_path
            );
        }

        string diff_path = Path.build_filename (out_dir, "%s.diff.png".printf (sid));
        int differing = compare_surfaces (expected, actual, diff_path);
        double fraction = (double) differing / (double) (expected.get_width () * expected.get_height ());
        if (fraction > max_diff_fraction) {
            return "'%s' differs from baseline: %d pixels (%.3f %%, limit %.3f %%). Diff: %s  Actual: %s".printf (
                sid, differing, fraction * 100.0, max_diff_fraction * 100.0, diff_path, actual_path
            );
        }
        return null;
    }

    /* One test case covering every screen, so a run reports all failing screens at once. */
    private void test_all_screens () {
        var ids = new Gee.ArrayList<string> ();
        ids.add ("launcher");
        foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
            ids.add (sid);
        }
        int failed = 0;
        var report = new StringBuilder ();
        foreach (string sid in ids) {
            string? failure = check_screen (sid);
            if (failure != null) {
                Test.message ("%s", failure);
                report.append ("\n  ").append (failure);
                failed++;
            }
        }
        if (failed > 0) {
            Test.fail_printf ("%d of %d screens differ from baseline:%s", failed, ids.size, report.str);
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        baseline_dir = require_env ("NOGIT_BASELINE_DIR");
        out_dir = require_env ("NOGIT_VISUAL_OUT");
        update_mode = Environment.get_variable ("NOGIT_UPDATE_BASELINE") == "1";
        string? max_env = Environment.get_variable ("NOGIT_VISUAL_MAX_DIFF");
        max_diff_fraction = (max_env != null && max_env != "") ? double.parse (max_env) : 0.002;
        string? tol_env = Environment.get_variable ("NOGIT_VISUAL_CHANNEL_TOL");
        channel_tolerance = (tol_env != null && tol_env != "") ? int.parse (tol_env) : 24;

        DirUtils.create_with_parents (out_dir, 0755);
        if (update_mode) {
            DirUtils.create_with_parents (baseline_dir, 0755);
        }

        // Render with default dock layouts, never the user's saved ones.
        string layout_dir = "";
        try {
            layout_dir = DirUtils.make_tmp ("nogit-visual-XXXXXX");
            Environment.set_variable ("NOGIT_LAYOUT_DIR", layout_dir, true);
            Environment.set_variable (
                "NOGIT_LOG_LAYOUT_PATH", Path.build_filename (layout_dir, "log_layout.json"), true
            );
        } catch (GLib.FileError e) {
            error ("Cannot create temp layout dir: %s", e.message);
        }

        Test.add_func ("/visual/all_screens", test_all_screens);
        int rc = Test.run ();

        try {
            var dir = Dir.open (layout_dir);
            string? name;
            while ((name = dir.read_name ()) != null) {
                FileUtils.unlink (Path.build_filename (layout_dir, name));
            }
        } catch (GLib.FileError e) {
            // best effort
        }
        DirUtils.remove (layout_dir);
        return rc;
    }
}
