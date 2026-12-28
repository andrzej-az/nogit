namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Root application services container wiring {@link SettingsService},
     * {@link CachedGitBackend}, {@link JobQueue}, {@link JobCenter},
     * {@link SessionManager}, and {@link RepositoryRegistry}.
     */
    public class AppServices : GLib.Object {
        public SettingsService settings { get; private set; }
        public GitBackend raw_backend { get; private set; }
        public bool in_memory { get { return raw_backend is InMemoryBackend; } }
        public GitOperations operations { get; private set; }
        public TrashService trash { get; private set; }
        public WorktreeWriter worktree_writer { get; private set; }
        public CachedGitBackend backend { get; private set; }
        public JobQueue jobs { get; private set; }
        public JobCenter job_center { get; private set; }
        public CredentialService credentials { get; private set; }
        public AutoFetchService auto_fetch { get; private set; }
        public AgentService agents { get; private set; }
        public SessionManager sessions { get; private set; }
        public RepositoryRegistry registry { get; private set; }
        /** Which refs each repository's graph shows (the Branches panel's check boxes). */
        public GraphFilterStore graph_filters { get; private set; }
        public RepositorySummaryCache summary_cache { get; private set; }
        public string? cached_git_version { get; private set; default = null; }

        private ulong git_path_sig = 0;

        public AppServices (GitBackend? raw_backend = null,
                            SettingsService? settings = null,
                            string? config_dir = null,
                            uint release_grace_ms = 5000,
                            bool watch_enabled = true,
                            bool persistent_registry = true,
                            GitOperations? operations = null,
                            TrashService? trash = null,
                            WorktreeWriter? worktree_writer = null) {
            this.settings = settings ?? new SettingsService ();
            this.raw_backend = raw_backend ?? new CliBackend ();
            this.backend = new CachedGitBackend (this.raw_backend);
            this.jobs = new JobQueue ();
            this.job_center = new JobCenter (this.jobs);

            GitRunner? cli_runner = null;
            if (this.raw_backend is CliBackend) {
                var cli = (CliBackend) this.raw_backend;
                // Only a configured git path replaces the backend's runner, so a backend passed in
                // with its own runner keeps it while the setting is empty.
                if (this.settings.git_path.strip () != "") {
                    apply_git_path (cli);
                }
                cli_runner = cli.runner;
                git_path_sig = this.settings.notify["git-path"].connect (() => {
                    apply_git_path (cli);
                    sessions.runner = cli.runner;
                });
            }

            if (operations != null) {
                this.operations = operations;
            } else if (this.raw_backend is GitOperations) {
                this.operations = (GitOperations) this.raw_backend;
            } else if (this.raw_backend is CliBackend) {
                this.operations = new CliOperations ((CliBackend) this.raw_backend);
            } else {
                this.operations = new CliOperations (new CliBackend ());
            }

            this.trash = trash ?? new GioTrashService ();
            this.worktree_writer = worktree_writer ?? new GioWorktreeWriter ();
            this.credentials = new CredentialService ();
            this.auto_fetch = new AutoFetchService (this.settings, this.jobs);
            this.agents = new AgentService (this.settings, this.jobs, config_dir);
            if (this.raw_backend is InMemoryBackend) {
                this.agents.use_fake_provider = true;
            }

            this.sessions = new SessionManager (
                this.backend,
                this.jobs,
                cli_runner,
                release_grace_ms,
                watch_enabled,
                this.operations,
                this.trash,
                this.worktree_writer,
                this.credentials
            );
            this.registry = new RepositoryRegistry (
                config_dir,
                RepositoryRegistry.DEFAULT_SAVE_DEBOUNCE_MS,
                !persistent_registry
            );
            this.graph_filters = new GraphFilterStore (config_dir, !persistent_registry);
            this.summary_cache = new RepositorySummaryCache (this.backend);
            this.summary_cache.agents = this.agents;
        }

        /**
         * Opens a session for {@link directory}, records it in {@link registry} (unless it is a
         * submodule), and returns the acquired session after kicking off an initial refresh.
         */
        public async RepositorySession open_repository (GLib.File directory,
                                                         GLib.Cancellable? cancellable = null) throws GLib.Error {
            var session = yield sessions.acquire (directory, cancellable);
            if (raw_backend is CliBackend) {
                var cv = ((CliBackend) raw_backend).runner.cached_version;
                if (cv != null) {
                    cached_git_version = cv.to_string ();
                }
            }
            var root = session.info.work_tree ?? session.info.git_dir;
            string? path = root.get_path ();
            // A submodule is not added to the repository list: it belongs to its parent, and the
            // same submodule (e.g. meta-yocto) appears in many parents. It shows under its parent,
            // unless the user opened it on its own with Repository → Open… (explicit_submodule).
            var existing = (path != null) ? registry.find_by_path (path) : null;
            // A linked worktree is not listed either: its repository is, and the panel shows the
            // worktree under it.
            string? main_root = session.info.main_worktree_root;
            if (path != null && main_root != null && !session.info.is_submodule) {
                if (GLib.FileUtils.test (main_root, GLib.FileTest.IS_DIR)) {
                    var entry = registry.fold_linked_worktree (path, main_root);
                    registry.touch_opened (entry);
                } else if (existing != null) {
                    registry.remove (path);
                }
            } else if (path != null && !session.info.is_submodule && GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                var entry = registry.add (path);
                registry.touch_opened (entry, session.head != null ? session.head.branch : null);
            } else if (session.info.is_submodule && existing != null && existing.explicit_submodule) {
                registry.touch_opened (existing, session.head != null ? session.head.branch : null);
            } else if (session.info.is_submodule && existing != null) {
                // Other entries for submodules were only ever added by mistake (older builds
                // registered every opened repository); remove this one now that it is opened again.
                registry.remove (path);
            }
            if (session.worktrees.summary_cache == null) {
                session.worktrees.summary_cache = summary_cache;
                session.worktrees.agents = agents;
                session.worktrees.settings = settings;
            }
            session.request_refresh (RefreshScope.ALL);
            agents.reconcile_repository_async.begin (session);
            return session;
        }

        /**
         * Flushes pending state, cancels active jobs, closes all open repository sessions,
         * and tears down persistent git batch helpers.
         */
        public void shutdown () {
            if (git_path_sig != 0) {
                settings.disconnect (git_path_sig);
                git_path_sig = 0;
            }
            agents.stop_all_async.begin ();
            registry.flush_save ();
            graph_filters.flush ();
            auto_fetch.shutdown ();
            summary_cache.dispose_cache ();
            jobs.cancel_all ();
            credentials.shutdown ();
            sessions.close_all ();
            if (raw_backend is CliBackend) {
                ((CliBackend) raw_backend).close_all_batches ();
            }
        }

        private void apply_git_path (CliBackend cli) {
            cached_git_version = null;
            string p = settings.git_path.strip ();
            cli.set_git_path (p != "" ? p : null);
        }

        private class GlobalConfigWriteJob : Job {
            private GitOperations ops;
            private string key;
            private string? val;

            public GlobalConfigWriteJob (GitOperations ops, string key, string? val) {
                base ("Update global setting: %s".printf (key), JobKind.WRITE, "__global__");
                this.refresh_after = RefreshScope.NONE;
                this.ops = ops;
                this.key = key;
                this.val = val;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                yield ops.set_global_config (key, val, ctx.cancellable);
            }
        }

        /**
         * Queues a global git config update (`git config --global`) on the `"__global__"`
         * write lane without requiring an open RepositorySession.
         */
        public async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            var job = new GlobalConfigWriteJob (operations, key, value);
            JobState st = yield jobs.submit_and_wait (job, null, c);
            if (st == JobState.CANCELLED) {
                throw new GLib.IOError.CANCELLED ("Cancelled");
            }
        }
    }
}
