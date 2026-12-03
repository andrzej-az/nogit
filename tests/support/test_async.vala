namespace NoGitTests {

    public delegate void AsyncDone (GLib.Error? err = null);
    public delegate void AsyncStarter (owned AsyncDone done);

    /**
     * Runs an async operation to completion inside a GLib.MainLoop with a safety timeout.
     */
    public class TestAsync : GLib.Object {
        public static void run (owned AsyncStarter start, uint timeout_ms = 30000) {
            var loop = new GLib.MainLoop ();
            GLib.Error? captured = null;
            bool done = false;

            uint timer_id = GLib.Timeout.add (timeout_ms, () => {
                if (!done) {
                    error ("TestAsync timed out after %u ms", timeout_ms);
                }
                return GLib.Source.REMOVE;
            });

            start ((err) => {
                captured = err;
                done = true;
                loop.quit ();
            });

            if (!done) {
                loop.run ();
            }
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
            }
            if (captured != null) {
                error ("Unexpected error in async test: %s", captured.message);
            }
        }
    }
}
