namespace NoGit.Core {

    public delegate T ThreadWorkFunc<T> () throws Error;

    /**
     * Async threading helpers (no GTK).
     */
    public class AsyncUtil : GLib.Object {

        /**
         * Run `work` on a worker thread and resume the caller's MainContext via an idle callback.
         */
        public static async T run_in_thread<T> (owned ThreadWorkFunc<T> work, GLib.Cancellable? c = null) throws Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            GLib.SourceFunc callback = run_in_thread.callback;
            T result = null;
            GLib.Error? err = null;
            var main_ctx = GLib.MainContext.ref_thread_default ();
            new GLib.Thread<void*> ("nogit-worker", () => {
                try {
                    result = work ();
                } catch (GLib.Error e) {
                    err = e;
                }
                var src = new GLib.IdleSource ();
                src.set_callback (() => {
                    callback ();
                    return GLib.Source.REMOVE;
                });
                src.attach (main_ctx);
                return null;
            });
            yield;
            if (err != null) {
                throw err;
            }
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            return (owned) result;
        }
    }
}
