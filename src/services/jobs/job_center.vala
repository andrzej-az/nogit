namespace NoGit.Services {
    /**
     * Tracks active and recently completed jobs across all repositories for status
     * UIs and error notification handling.
     */
    public class JobCenter : GLib.Object {
        public const uint DEFAULT_MAX_HISTORY = 50;

        public JobQueue queue { get; construct; }
        public uint max_history { get; construct; }

        public GLib.ListStore running { get; private set; }
        public GLib.ListStore history { get; private set; }
        public uint active_visible_count { get; private set; default = 0; }

        private Gee.HashMap<Job, ulong> visibility_handlers = new Gee.HashMap<Job, ulong> ();

        public signal void job_failed (Job job, GLib.Error error);

        public JobCenter (JobQueue? queue = null, uint max_history = DEFAULT_MAX_HISTORY) {
            Object (
                queue: queue ?? new JobQueue (),
                max_history: max_history > 0 ? max_history : DEFAULT_MAX_HISTORY
            );
        }

        construct {
            running = new GLib.ListStore (typeof (Job));
            history = new GLib.ListStore (typeof (Job));
            queue.job_enqueued.connect (on_job_enqueued);
            queue.job_finished.connect (on_job_finished);
        }

        public void submit (Job job, RepositorySession? session = null) {
            queue.submit (job, session);
        }

        public async JobState submit_and_wait (Job job, RepositorySession? session = null) throws GLib.Error {
            return yield queue.submit_and_wait (job, session);
        }

        private void on_job_enqueued (Job job) {
            running.append (job);
            ulong h = job.notify["user-visible"].connect (() => {
                recompute_visible_count ();
            });
            visibility_handlers.set (job, h);
            recompute_visible_count ();
        }

        private void on_job_finished (Job job, JobState state) {
            ulong h = 0;
            if (visibility_handlers.has_key (job)) {
                h = visibility_handlers.get (job);
                visibility_handlers.unset (job);
                if (h != 0) {
                    job.disconnect (h);
                }
            }

            uint idx = 0;
            if (running.find (job, out idx)) {
                running.remove (idx);
            }
            recompute_visible_count ();

            if (job.user_visible || state == JobState.FAILED) {
                history.insert (0, job);
                while (history.get_n_items () > max_history) {
                    history.remove (history.get_n_items () - 1);
                }
            }

            if (state == JobState.FAILED && job.error != null) {
                job_failed (job, job.error);
            }
        }

        private void recompute_visible_count () {
            uint count = 0;
            uint n = running.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var job = (Job) running.get_item (i);
                if (job.user_visible) {
                    count++;
                }
            }
            if (active_visible_count != count) {
                active_visible_count = count;
            }
        }
    }
}
