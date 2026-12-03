namespace NoGit.Services {
    /**
     * READ job driving a single {@link RepositorySession} refresh pass.
     * Stays hidden in the status indicator unless it takes longer than 1 second.
     */
    public class RefreshJob : Job {
        public RefreshScope scope { get; construct; }
        public RepositorySession session { get; construct; }

        public RefreshJob (RepositorySession session, RefreshScope scope = RefreshScope.ALL) {
            var root = session.info.work_tree ?? session.info.git_dir;
            string name = root.get_basename () ?? session.info.git_dir.get_path () ?? "repository";
            Object (
                title: "Refreshing %s".printf (name),
                kind: JobKind.READ,
                repo_key: session.repo_key,
                user_visible: false,
                session: session,
                scope: scope,
                created_at: new GLib.DateTime.now_utc ()
            );
        }

        public override async void run (JobContext ctx) throws GLib.Error {
            uint timer_id = 0;
            timer_id = GLib.Timeout.add (1000, () => {
                timer_id = 0;
                if (state == JobState.RUNNING) {
                    user_visible = true;
                }
                return GLib.Source.REMOVE;
            });

            try {
                yield session.perform_refresh_pass (scope, ctx.cancellable);
            } finally {
                if (timer_id != 0) {
                    GLib.Source.remove (timer_id);
                    timer_id = 0;
                }
            }
        }
    }
}
