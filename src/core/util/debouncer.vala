namespace NoGit.Core {

    /**
     * Restartable timeout debouncer bound to the thread's default MainContext,
     * with an optional maximum delay cap from the first pending trigger.
     */
    public class Debouncer : GLib.Object {
        public uint delay_ms { get; set; }
        public uint max_delay_ms { get; set; }

        private GLib.TimeoutSource? source = null;
        private GLib.MainContext main_ctx;
        private int64 first_trigger_us = 0;

        public signal void triggered ();

        public bool is_pending {
            get { return source != null; }
        }

        public Debouncer (uint delay_ms, uint max_delay_ms = 0) {
            this.delay_ms = delay_ms;
            this.max_delay_ms = max_delay_ms;
            this.main_ctx = GLib.MainContext.ref_thread_default ();
        }

        ~Debouncer () {
            cancel ();
        }

        public void trigger () {
            int64 now = GLib.get_monotonic_time ();
            if (first_trigger_us == 0) {
                first_trigger_us = now;
            }
            clear_source ();

            uint wait = delay_ms;
            if (max_delay_ms > 0) {
                int64 elapsed_ms = (now - first_trigger_us) / 1000;
                if (elapsed_ms >= (int64) max_delay_ms) {
                    fire_now ();
                    return;
                }
                uint remaining = max_delay_ms - (uint) elapsed_ms;
                if (remaining < wait) {
                    wait = remaining;
                }
            }

            var src = new GLib.TimeoutSource (wait);
            src.set_callback (on_timeout);
            source = src;
            src.attach (main_ctx);
        }

        public void cancel () {
            clear_source ();
            first_trigger_us = 0;
        }

        public void flush () {
            if (source != null) {
                fire_now ();
            }
        }

        private bool on_timeout () {
            source = null;
            first_trigger_us = 0;
            triggered ();
            return GLib.Source.REMOVE;
        }

        private void fire_now () {
            clear_source ();
            first_trigger_us = 0;
            triggered ();
        }

        private void clear_source () {
            if (source != null) {
                source.destroy ();
                source = null;
            }
        }
    }
}
