namespace NoGit.App {

    /**
     * Main-loop stall detector, enabled with `NOGIT_DEBUG=perf`: a 16 ms timer that logs every
     * gap longer than 50 ms (Stage 4 exit criterion: no stall > 50 ms while browsing).
     */
    public class PerfMonitor : GLib.Object {
        public const int64 STALL_THRESHOLD_US = 50 * 1000;

        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 longest_stall_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public static bool enabled_by_env () {
            unowned string? dbg = GLib.Environment.get_variable ("NOGIT_DEBUG");
            return dbg != null && "perf" in dbg;
        }

        public void start () {
            if (timer_id != 0) {
                return;
            }
            last_tick = GLib.get_monotonic_time ();
            timer_id = GLib.Timeout.add (16, on_tick);
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }

        private bool on_tick () {
            int64 now = GLib.get_monotonic_time ();
            int64 gap = now - last_tick - 16 * 1000;
            last_tick = now;
            if (gap > STALL_THRESHOLD_US) {
                stall_count++;
                if (gap > longest_stall_us) {
                    longest_stall_us = gap;
                }
                GLib.message ("perf: main loop stalled %lld ms", gap / 1000);
            }
            return GLib.Source.CONTINUE;
        }
    }
}
