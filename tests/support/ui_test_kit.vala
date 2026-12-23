using NoGit.UI;
using NoGit.App;

namespace NoGitTests {

    public class WindowTestSandbox : GLib.Object {
        public string tmp_dir { get; private set; }
        private string? prev_layout_dir;
        private string? prev_log_path;

        public WindowTestSandbox (string prefix = "sg-win-test-") {
            try {
                tmp_dir = GLib.DirUtils.make_tmp (prefix + "XXXXXX");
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

        internal static void remove_recursive (string path) {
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

    public class TrackedWeakRef : GLib.Object {
        public GLib.WeakRef wref;

        public TrackedWeakRef (GLib.Object obj) {
            wref = GLib.WeakRef (obj);
        }
    }

    public class WeakWindowTracker : GLib.Object {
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

    internal static Gtk.Application? _test_app = null;

    public static Gtk.Application make_test_app (string? app_id = null) {
        if (_test_app == null) {
            string id;
            if (app_id != null && app_id != "") {
                id = app_id;
            } else {
                string raw = GLib.Path.get_basename (Environment.get_prgname () ?? "WindowSuiteTest");
                var sb = new GLib.StringBuilder ("dev.nogit.NoGit.Test");
                foreach (uint8 b in raw.data) {
                    char c = (char) b;
                    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) {
                        sb.append_c (c);
                    }
                }
                id = sb.str;
            }
            _test_app = new Gtk.Application (id, ApplicationFlags.NON_UNIQUE);
            try {
                _test_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register test Gtk.Application: %s", e.message);
            }
        }
        return _test_app;
    }

    public static void drain_pending () {
        var ctx = GLib.MainContext.default ();
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
    }

    public static void drain_passes (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    public static void remove_dir_recursive (string path) {
        WindowTestSandbox.remove_recursive (path);
    }

    public static void wait_cond_ms (string what, WindowCond cond, int timeout_ms = 12000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!cond () && GLib.get_monotonic_time () < deadline) {
            while (!cond () && ctx.pending () && GLib.get_monotonic_time () < deadline) {
                ctx.iteration (false);
            }
            if (!cond ()) {
                ctx.iteration (false);
                if (!cond ()) {
                    Thread.usleep (1000);
                }
            }
        }
        if (!cond ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    public static void drain_window (
        Gtk.Window win,
        int max_ms = 1500,
        int min_width = 0,
        bool wait_dock_frames = false
    ) {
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
            bool ready = win.get_mapped () && win.get_width () > 0 && win.get_height () > 0
                && (target_w == 0 || win.get_width () >= target_w);
            if (ready && wait_dock_frames) {
                var ws = win.get_child () as DockWorkspace;
                if (ws != null) {
                    foreach (var frame in ws.frames) {
                        if (frame.stack.get_width () <= 0) {
                            ready = false;
                            break;
                        }
                    }
                }
            }
            if (ready) {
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

    public delegate bool WindowCond ();

    public static void wait_window_cond (string label, owned WindowCond cond, int64 timeout_us = 5000000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + timeout_us;
        while (!cond () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        if (!cond ()) {
            error ("Timed out waiting for: %s", label);
        }
    }

    public static int count_listview_items (Gtk.ListView lv) {
        var m = lv.get_model ();
        return m != null ? (int) m.get_n_items () : 0;
    }

    /**
     * Position of a branch, tag or stash row in a branch tree list (by its full short name, or
     * "stash@{n}"), opening the categories and folders on its way; -1 when it is not in the list.
     */
    public static int branch_list_position (Gtk.ListView lv, string name) {
        var m = lv.get_model ();
        if (m == null) {
            return -1;
        }
        for (uint i = 0; i < m.get_n_items (); i++) {
            var trow = m.get_item (i) as Gtk.TreeListRow;
            var item = trow != null ? trow.get_item () : m.get_item (i);
            if (tree_item_is (item, name)) {
                return (int) i;
            }
            if (trow != null && !trow.get_expanded () && trow.is_expandable () && tree_item_holds (item, name)) {
                trow.set_expanded (true);
            }
        }
        return -1;
    }

    private static bool tree_item_is (GLib.Object? item, string name) {
        var br = item as NoGit.ViewModels.BranchRow;
        if (br != null) {
            return br.name == name;
        }
        var st = item as NoGit.ViewModels.StashRow;
        return st != null && st.label == name;
    }

    private static bool tree_item_holds (GLib.Object? item, string name) {
        GLib.ListModel? children = null;
        if (item is NoGit.ViewModels.BranchFolderRow) {
            children = ((NoGit.ViewModels.BranchFolderRow) item).children;
        } else if (item is NoGit.ViewModels.BranchGroupRow) {
            children = ((NoGit.ViewModels.BranchGroupRow) item).children;
        }
        if (children == null) {
            return false;
        }
        for (uint i = 0; i < children.get_n_items (); i++) {
            var child = children.get_item (i);
            if (tree_item_is (child, name) || tree_item_holds (child, name)) {
                return true;
            }
        }
        return false;
    }
}
