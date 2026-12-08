namespace NoGit.Core {

    public class StartupWindowTiming : GLib.Object {
        public int window_index { get; set; }
        public string screen_id { get; set; default = ""; }
        public int64 activate_us { get; set; default = 0; }
        public int64 present_us { get; set; default = 0; }
        public int64 theme_us { get; set; default = 0; }
        public int64 open_repo_us { get; set; default = 0; }
        public int64 builder_us { get; set; default = 0; }
        public int64 docking_us { get; set; default = 0; }
        public int64 view_models_us { get; set; default = 0; }
        public int64 first_refresh_us { get; set; default = 0; }
        public int64 layout_paint_us { get; set; default = 0; }
        public int64 total_us { get; set; default = 0; }
        public bool completed { get; set; default = false; }

        public string format_summary () {
            return "window #%d (%s): total=%.1f ms [theme=%.1f, open_repo=%.1f, builder=%.1f, docking=%.1f, view_models=%.1f, layout_paint=%.1f, first_refresh=%.1f]".printf (
                window_index,
                screen_id != "" ? screen_id : "unknown",
                total_us / 1000.0,
                theme_us / 1000.0,
                open_repo_us / 1000.0,
                builder_us / 1000.0,
                docking_us / 1000.0,
                view_models_us / 1000.0,
                layout_paint_us / 1000.0,
                first_refresh_us / 1000.0
            );
        }
    }

    /**
     * Phase timing helper for `NOGIT_DEBUG=startup` (and programmatic startup tests).
     * Lives in NoGit.Core (no GTK) so every layer can record phase durations.
     */
    public class StartupProfiler : GLib.Object {
        private static StartupProfiler? _default = null;

        public bool force_enabled { get; set; default = false; }
        public StartupWindowTiming? current { get; private set; default = null; }
        public Gee.ArrayList<StartupWindowTiming> history { get; private set; default = new Gee.ArrayList<StartupWindowTiming> (); }
        private int window_counter = 0;
        private int64 pending_theme_us = 0;

        public signal void window_completed (StartupWindowTiming timing);

        public static StartupProfiler get_default () {
            if (_default == null) {
                _default = new StartupProfiler ();
            }
            return _default;
        }

        public bool is_enabled () {
            if (force_enabled) {
                return true;
            }
            unowned string? dbg = GLib.Environment.get_variable ("NOGIT_DEBUG");
            return dbg != null && "startup" in dbg;
        }

        public static bool enabled_by_env () {
            unowned string? dbg = GLib.Environment.get_variable ("NOGIT_DEBUG");
            return dbg != null && "startup" in dbg;
        }

        public void reset () {
            current = null;
            history.clear ();
            window_counter = 0;
            pending_theme_us = 0;
        }

        public StartupWindowTiming begin_window (string? screen_id = null) {
            window_counter++;
            var t = new StartupWindowTiming ();
            t.window_index = window_counter;
            t.screen_id = screen_id ?? "";
            t.activate_us = GLib.get_monotonic_time ();
            t.theme_us = pending_theme_us;
            pending_theme_us = 0;
            current = t;
            return t;
        }

        public void set_screen_id (string screen_id) {
            if (current != null) {
                current.screen_id = screen_id;
            }
        }

        public void add_phase_us (string phase, int64 duration_us) {
            if (!is_enabled () || duration_us < 0) {
                return;
            }
            if (current == null) {
                if (phase == "theme") {
                    pending_theme_us += duration_us;
                }
                return;
            }
            switch (phase) {
                case "theme":
                    current.theme_us += duration_us;
                    break;
                case "open_repo":
                    current.open_repo_us += duration_us;
                    break;
                case "builder":
                    current.builder_us += duration_us;
                    break;
                case "docking":
                    current.docking_us += duration_us;
                    break;
                case "view_models":
                    current.view_models_us += duration_us;
                    break;
                case "first_refresh":
                    current.first_refresh_us += duration_us;
                    break;
                default:
                    break;
            }
        }

        public void mark_present (StartupWindowTiming? target = null) {
            var t = target ?? current;
            if (t != null && t.present_us == 0) {
                t.present_us = GLib.get_monotonic_time ();
            }
        }

        public void finish_first_frame (StartupWindowTiming? target = null) {
            var t = target ?? current;
            if (t == null || t.completed) {
                return;
            }
            int64 now = GLib.get_monotonic_time ();
            t.total_us = now - t.activate_us;
            if (t.present_us > 0) {
                t.layout_paint_us = now - t.present_us;
            }
            t.completed = true;
            history.add (t);
            if (current == t) {
                current = null;
            }
            if (enabled_by_env ()) {
                GLib.message ("startup: %s", t.format_summary ());
            }
            window_completed (t);
        }
    }
}
