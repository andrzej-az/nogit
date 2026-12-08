namespace NoGit.Services {
    /**
     * Concurrency classification for queued jobs.
     */
    public enum JobKind {
        READ,
        WRITE,
        NETWORK
    }

    /**
     * Lifecycle states of a {@link Job}.
     */
    public enum JobState {
        QUEUED,
        RUNNING,
        COMPLETED,
        FAILED,
        CANCELLED
    }

    /**
     * Progress snapshot exposed by a running {@link Job}.
     * Negative {@link fraction} indicates indeterminate progress.
     */
    public class JobProgress : GLib.Object {
        public double fraction { get; set; default = -1.0; }
        public string message { get; set; default = ""; }

        public JobProgress (double fraction = -1.0, string message = "") {
            this.fraction = fraction;
            this.message = message;
        }
    }

    /**
     * Execution context passed to {@link Job.run}.
     */
    public class JobContext : GLib.Object {
        public GLib.Cancellable cancellable { get; construct; }
        public RepositorySession? session { get; construct; }

        public signal void progress_reported (double fraction, string message);

        public JobContext (GLib.Cancellable cancellable, RepositorySession? session = null) {
            Object (cancellable: cancellable, session: session);
        }

        /**
         * Reports progress safely from any thread; observers are notified on the
         * default main loop.
         */
        public void report_progress (double fraction, string message = "") {
            var ctx = GLib.MainContext.default ();
            if (ctx.is_owner ()) {
                progress_reported (fraction, message);
            } else {
                string msg_copy = message;
                ctx.invoke (() => {
                    progress_reported (fraction, msg_copy);
                    return GLib.Source.REMOVE;
                });
            }
        }
    }

    /**
     * Unit of asynchronous work scheduled on {@link JobQueue}.
     */
    public abstract class Job : GLib.Object {
        private static int next_seq = 0;

        public string id { get; construct; }
        public string title { get; set; }
        public JobKind kind { get; construct; }
        public string? repo_key { get; construct; }
        public JobState state { get; internal set; default = JobState.QUEUED; }
        public JobProgress progress { get; protected set; }
        public GLib.Error? error { get; internal set; default = null; }
        public bool user_visible { get; set; default = true; }
        public string? write_cancel_noun { get; set; default = null; }
        public RefreshScope refresh_after { get; set; default = RefreshScope.ALL; }
        public GLib.DateTime created_at { get; construct; }
        public GLib.DateTime? started_at { get; internal set; default = null; }
        public GLib.DateTime? finished_at { get; internal set; default = null; }

        private GLib.Cancellable cancellable;

        public bool is_cancelled {
            get { return cancellable.is_cancelled (); }
        }

        public signal void finished (JobState final_state);

        protected Job (string title,
                       JobKind kind,
                       string? repo_key = null,
                       bool user_visible = true,
                       string? id = null) {
            int seq = GLib.AtomicInt.add (ref next_seq, 1) + 1;
            string effective_id = (id != null && id != "") ? id : "job-%d".printf (seq);
            Object (
                id: effective_id,
                title: title,
                kind: kind,
                repo_key: repo_key,
                user_visible: user_visible,
                created_at: new GLib.DateTime.now_utc ()
            );
        }

        construct {
            cancellable = new GLib.Cancellable ();
            progress = new JobProgress ();
        }

        public GLib.Cancellable get_cancellable () {
            return cancellable;
        }

        /**
         * Requests cancellation. Queued jobs transition to {@link JobState.CANCELLED}
         * immediately when scheduled on a {@link JobQueue}.
         */
        public void cancel () {
            cancellable.cancel ();
        }

        internal void apply_progress (double fraction, string message) {
            progress.fraction = fraction;
            progress.message = message;
        }

        public abstract async void run (JobContext ctx) throws GLib.Error;
    }
}
