namespace NoGitTests {

    /**
     * Condition predicate evaluated when pump_until polls the main loop.
     */
    public delegate bool LoopPredicate ();

    /**
     * Runs the GLib main loop in small steps until {@link pred} returns true or
     * {@link timeout_ms} expires (returning false without aborting, so negative
     * assertions like "signal did NOT fire" work cleanly).
     */
    public class WatchHelpers : GLib.Object {
        public static bool wait_until (LoopPredicate pred, uint timeout_ms = 3000) {
            if (pred ()) {
                return true;
            }
            var ctx = GLib.MainContext.default ();
            int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
            while (!pred ()) {
                if (GLib.get_monotonic_time () >= deadline) {
                    return pred ();
                }
                while (ctx.pending () && !pred ()) {
                    ctx.iteration (false);
                }
                if (pred ()) {
                    return true;
                }
                int64 remaining_us = deadline - GLib.get_monotonic_time ();
                if (remaining_us <= 0) {
                    return pred ();
                }
                uint sleep_ms = (uint) int64.min (20, int64.max (1, remaining_us / 1000));
                var loop = new GLib.MainLoop (ctx, false);
                GLib.Timeout.add (sleep_ms, () => {
                    loop.quit ();
                    return GLib.Source.REMOVE;
                });
                loop.run ();
            }
            return true;
        }

        /**
         * Drains events on the main loop for {@link duration_ms} milliseconds.
         */
        public static void settle (uint duration_ms = 250) {
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (duration_ms, () => {
                loop.quit ();
                return GLib.Source.REMOVE;
            });
            loop.run ();
        }
    }
}
