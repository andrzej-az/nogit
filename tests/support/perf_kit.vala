using NoGit.App;

namespace NoGitTests {

    public delegate int64 PerfSampleFunc ();

    public class PerfBudget : GLib.Object {

        public static int configured_runs () {
            string? env = Environment.get_variable ("NOGIT_PERF_RUNS");
            if (env != null && env.strip () != "") {
                int parsed = int.parse (env.strip ());
                if (parsed >= 1) {
                    return parsed;
                }
            }
            return 3;
        }

        public static int64[] measure (int runs, PerfSampleFunc sample) {
            int n = int.max (1, runs);
            var out_samples = new int64[n];
            for (int i = 0; i < n; i++) {
                out_samples[i] = sample ();
            }
            return out_samples;
        }

        public static int64 median_us (int64[] samples) {
            var sorted = new Gee.ArrayList<int64?> ();
            foreach (int64 s in samples) {
                sorted.add (s);
            }
            if (sorted.size == 0) {
                return 0;
            }
            sorted.sort ((a, b) => {
                int64 av = (int64) a;
                int64 bv = (int64) b;
                return (av < bv) ? -1 : (av > bv ? 1 : 0);
            });
            return (int64) sorted.get (sorted.size / 2);
        }

        public static double median_ms (string name, int runs, PerfSampleFunc sample) {
            var samples = measure (runs, sample);
            int64 med = median_us (samples);
            double ms = med / 1000.0;
            GLib.Test.message ("Perf %s: median=%.2f ms (%s)", name, ms, format_samples (samples));
            return ms;
        }

        public static void assert_within (string name, int64 budget_us, int64[] samples) {
            int64 med = median_us (samples);
            string list = format_samples (samples);
            GLib.Test.message (
                "Perf %s: median=%.2f ms, budget=%.2f ms, samples=[%s]",
                name, med / 1000.0, budget_us / 1000.0, list
            );
            if (med > budget_us) {
                error (
                    "Performance budget exceeded for '%s': median %.2f ms > budget %.2f ms (samples=[%s])",
                    name, med / 1000.0, budget_us / 1000.0, list
                );
            }
        }

        public static void check (string name, int64 budget_us, PerfSampleFunc sample, int runs = -1) {
            int n = (runs >= 1) ? runs : configured_runs ();
            var samples = measure (n, sample);
            assert_within (name, budget_us, samples);
        }

        private static string format_samples (int64[] samples) {
            var parts = new string[samples.length];
            for (int i = 0; i < samples.length; i++) {
                parts[i] = "%.2f ms".printf (samples[i] / 1000.0);
            }
            return string.joinv (", ", parts);
        }
    }

    public class PerfStallMeter : GLib.Object {
        private uint timer_id = 0;
        private int64 last_tick = 0;
        public int64 max_gap_us { get; private set; default = 0; }
        public uint stall_count { get; private set; default = 0; }

        public void start () {
            reset ();
            if (timer_id == 0) {
                timer_id = GLib.Timeout.add (16, () => {
                    int64 now = GLib.get_monotonic_time ();
                    int64 gap = now - last_tick - 16 * 1000;
                    if (gap > max_gap_us) {
                        max_gap_us = gap;
                    }
                    if (gap > PerfMonitor.STALL_THRESHOLD_US) {
                        stall_count++;
                    }
                    last_tick = now;
                    return GLib.Source.CONTINUE;
                });
            }
        }

        public void reset () {
            max_gap_us = 0;
            stall_count = 0;
            last_tick = GLib.get_monotonic_time ();
        }

        public void stop () {
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
                timer_id = 0;
            }
        }
    }
}
