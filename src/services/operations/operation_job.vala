namespace NoGit.Services {
    /**
     * Async work unit executed inside an {@link OperationJob}.
     */
    public interface OperationWork : GLib.Object {
        public abstract async void execute (JobContext ctx) throws GLib.Error;
    }

    /**
     * Serialized repository write job executed on {@link JobQueue}.
     */
    public class OperationJob : Job {
        public OperationWork? work { get; set; default = null; }

        public OperationJob (string title,
                             string? repo_key,
                             RefreshScope refresh_after,
                             OperationWork? work = null,
                             bool user_visible = true,
                             JobKind kind = JobKind.WRITE) {
            base (title, kind, repo_key, user_visible);
            this.refresh_after = refresh_after;
            this.work = work;
        }

        public override async void run (JobContext ctx) throws GLib.Error {
            if (work != null) {
                yield work.execute (ctx);
            }
        }
    }
}
