namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Live state holder for one open repository. Coalesces refresh requests,
     * executes the requested backend reads in parallel with generation tracking,
     * and emits typed change signals only when snapshots meaningfully differ.
     */
    public class RepositorySession : GLib.Object {
        public RepoInfo info { get; construct; }
        public GitBackend backend { get; construct; }
        public GitOperations? git_operations { get; construct; }
        public TrashService? trash_service { get; construct; }
        public WorktreeWriter? worktree_writer { get; construct; }
        public CredentialService? credentials { get; construct; }
        public JobQueue? job_queue { get; construct; }
        public string repo_key { get; construct; }

        private RepositoryOperations? _operations = null;
        public RepositoryOperations? operations {
            get {
                if (_operations == null) {
                    GitOperations? ops = resolve_operations ();
                    if (ops != null) {
                        _operations = new RepositoryOperations (this, ops, job_queue, credentials);
                    }
                }
                return _operations;
            }
        }

        public HeadInfo? head { get; private set; default = null; }
        public RepoState state { get; private set; default = RepoState.CLEAN; }
        public OperationState operation { get; private set; default = OperationState.clean (); }
        public StatusSnapshot? status { get; private set; default = null; }
        public Gee.List<Ref>? refs { get; private set; default = null; }
        public Gee.List<StashEntry>? stashes { get; private set; default = null; }
        public ConfigSnapshot? config { get; private set; default = null; }
        private bool has_state = false;
        private bool has_operation = false;

        public bool broken { get; private set; default = false; }
        public GLib.Error? broken_error { get; private set; default = null; }
        /** First error of the last refresh (null when it fully succeeded). Parts that did succeed are applied. */
        public GLib.Error? last_error { get; private set; default = null; }
        public bool is_refreshing { get; private set; default = false; }
        public bool closed { get; private set; default = false; }
        /**
         * "Ignore" choices of the submodule sync banner. Kept on the session, so they survive a
         * window being re-hosted for another repository and are shared by windows on this one.
         */
        public SubmoduleBannerIgnores banner_ignores { get; private set; }
        public bool is_network_polling { get; private set; default = false; }
        public string? background_note { get; set; default = null; }
        public Gee.List<SubmoduleInfo>? submodules { get; private set; default = null; }
        /** The repository's worktrees with colors and status; consumers call `worktrees.start ()`. */
        public WorktreeService worktrees { get; private set; }

        private RefreshScope pending_scope = RefreshScope.NONE;
        private bool scheduled = false;
        private bool pass_active = false;
        private uint64 generation = 0;
        private GLib.Cancellable session_cancellable;
        private GLib.Cancellable? active_pass_cancellable = null;
        private int watcher_suspend_depth = 0;
        private RepositoryWatcher? watcher = null;
        private Gee.ArrayList<Waiter> refresh_waiters = new Gee.ArrayList<Waiter> ();
        private bool last_gitmodules_exists = false;
        private int64 last_gitmodules_mtime_usec = -1;

        public signal void state_changed (RepoState state);
        public signal void operation_changed (OperationState operation);
        public signal void head_changed (HeadInfo head);
        public signal void refs_changed (Gee.List<Ref> refs);
        public signal void stashes_changed (Gee.List<StashEntry> stashes);
        public signal void status_changed (StatusSnapshot status);
        public signal void config_changed (ConfigSnapshot config);
        public signal void submodules_changed ();
        public signal void refreshed (RefreshScope scope);
        public signal void session_broken (GLib.Error error);
        /** A refresh completed with an error in at least one part (see last_error). */
        public signal void refresh_failed (GLib.Error error);

        public RepositorySession (RepoInfo info,
                                  GitBackend backend,
                                  JobQueue? job_queue = null,
                                  string? repo_key = null,
                                  GitOperations? git_operations = null,
                                  TrashService? trash_service = null,
                                  WorktreeWriter? worktree_writer = null,
                                  CredentialService? credentials = null) {
            string key = (repo_key != null && repo_key != "") ? repo_key : info.git_dir.get_path ();
            Object (
                info: info,
                backend: backend,
                git_operations: git_operations,
                trash_service: trash_service,
                worktree_writer: worktree_writer,
                credentials: credentials,
                job_queue: job_queue,
                repo_key: key
            );
        }

        private GitOperations? resolve_operations () {
            if (git_operations != null) {
                return git_operations;
            }
            if (backend is GitOperations) {
                return (GitOperations) backend;
            }
            if (backend is CachedGitBackend) {
                var cached = (CachedGitBackend) backend;
                if (cached.inner is GitOperations) {
                    return (GitOperations) cached.inner;
                }
                if (cached.inner is CliBackend) {
                    return new CliOperations ((CliBackend) cached.inner);
                }
            }
            if (backend is CliBackend) {
                return new CliOperations ((CliBackend) backend);
            }
            return null;
        }

        construct {
            session_cancellable = new GLib.Cancellable ();
            banner_ignores = new SubmoduleBannerIgnores ();
            worktrees = new WorktreeService (this);
        }

        internal void attach_watcher (RepositoryWatcher? w) {
            if (watcher != null) {
                watcher.stop ();
            }
            watcher = w;
            is_network_polling = (watcher != null) && watcher.is_network_polling;
            if (watcher != null) {
                watcher.notify["is-network-polling"].connect (() => {
                    if (watcher != null) {
                        is_network_polling = watcher.is_network_polling;
                    }
                });
                watcher.changed.connect ((scope) => {
                    request_refresh (scope);
                });
                for (int i = 0; i < watcher_suspend_depth; i++) {
                    watcher.suspend ();
                }
            }
        }

        public RepositoryWatcher? get_watcher () {
            return watcher;
        }

        public void suspend_watcher () {
            watcher_suspend_depth++;
            if (watcher != null) {
                watcher.suspend ();
            }
        }

        public void resume_watcher (RefreshScope scope = RefreshScope.ALL) {
            if (watcher_suspend_depth > 0) {
                watcher_suspend_depth--;
            }
            if (watcher != null) {
                watcher.resume (scope);
            } else if (watcher_suspend_depth == 0 && scope != RefreshScope.NONE) {
                request_refresh (scope);
            }
        }

        /**
         * Requests a coalesced asynchronous refresh of {@link scope}.
         */
        public void request_refresh (RefreshScope scope = RefreshScope.ALL) {
            if (closed || scope == RefreshScope.NONE) {
                return;
            }
            pending_scope |= scope;
            if (!scheduled && !pass_active) {
                scheduled = true;
                GLib.Idle.add (() => {
                    scheduled = false;
                    drain_pending ();
                    return GLib.Source.REMOVE;
                });
            }
        }

        /**
         * Requests {@link scope} to be refreshed and suspends until the pass covering it finishes.
         */
        public async void refresh_now (RefreshScope scope = RefreshScope.ALL) {
            if (closed || scope == RefreshScope.NONE) {
                return;
            }
            var waiter = new Waiter ();
            refresh_waiters.add (waiter);
            request_refresh (scope);
            yield waiter.wait_async ();
        }

        private void drain_pending () {
            if (closed || pass_active || pending_scope == RefreshScope.NONE) {
                if (pending_scope == RefreshScope.NONE && !pass_active) {
                    notify_waiters ();
                }
                return;
            }

            var scope = pending_scope;
            pending_scope = RefreshScope.NONE;
            pass_active = true;
            is_refreshing = true;

            if (job_queue != null) {
                var job = new RefreshJob (this, scope);
                var runner = new QueuedRefreshRunner (this, job);
                runner.run.begin ();
            } else {
                var runner = new DirectRefreshRunner (this, scope);
                runner.run.begin ();
            }
        }

        private class QueuedRefreshRunner : GLib.Object {
            private RepositorySession session;
            private RefreshJob job;

            public QueuedRefreshRunner (RepositorySession session, RefreshJob job) {
                this.session = session;
                this.job = job;
            }

            public async void run () {
                try {
                    yield session.job_queue.submit_and_wait (job, session);
                } catch (GLib.Error e) {
                    GLib.debug ("RefreshJob finished with: %s", e.message);
                }
                session.on_pass_completed ();
            }
        }

        private class DirectRefreshRunner : GLib.Object {
            private RepositorySession session;
            private RefreshScope scope;

            public DirectRefreshRunner (RepositorySession session, RefreshScope scope) {
                this.session = session;
                this.scope = scope;
            }

            public async void run () {
                try {
                    yield session.perform_refresh_pass (scope, null);
                } catch (GLib.Error e) {
                    GLib.debug ("Direct refresh finished with: %s", e.message);
                }
                session.on_pass_completed ();
            }
        }

        private void on_pass_completed () {
            pass_active = false;
            if (!closed && pending_scope != RefreshScope.NONE) {
                drain_pending ();
            } else {
                is_refreshing = false;
                notify_waiters ();
            }
        }

        private void notify_waiters () {
            if (refresh_waiters.size == 0) {
                return;
            }
            var copy = new Gee.ArrayList<Waiter> ();
            copy.add_all (refresh_waiters);
            refresh_waiters.clear ();
            foreach (var w in copy) {
                w.resolve ();
            }
        }

        private class Waiter : GLib.Object {
            private GLib.SourceFunc? cb = null;
            private bool resolved = false;

            public async void wait_async () {
                if (resolved) {
                    return;
                }
                cb = wait_async.callback;
                yield;
            }

            public void resolve () {
                resolved = true;
                if (cb != null) {
                    var fn = (owned) cb;
                    cb = null;
                    fn ();
                }
            }
        }

        /**
         * Cancels any in-flight refresh batch and closes the attached watcher and backend handle.
         */
        public void close_session () {
            if (closed) {
                return;
            }
            closed = true;
            pending_scope = RefreshScope.NONE;
            generation++;
            session_cancellable.cancel ();
            worktrees.shutdown ();
            if (active_pass_cancellable != null) {
                active_pass_cancellable.cancel ();
                active_pass_cancellable = null;
            }
            if (watcher != null) {
                watcher.stop ();
                watcher = null;
            }
            backend.close (info);
            notify_waiters ();
        }

        /**
         * Executes one backend read pass for {@link scope}, applying snapshots only if
         * {@link generation} has not been superseded before completion.
         */
        internal async void perform_refresh_pass (RefreshScope scope,
                                                  GLib.Cancellable? job_cancel) throws GLib.Error {
            if (closed || scope == RefreshScope.NONE) {
                return;
            }

            generation++;
            uint64 my_gen = generation;
            var profiler = StartupProfiler.get_default ();
            int64 refresh_t0 = (my_gen == 1 && profiler.is_enabled ()) ? GLib.get_monotonic_time () : 0;

            var linked = new GLib.Cancellable ();
            ulong s1 = session_cancellable.cancelled.connect (() => {
                GLib.Idle.add (() => {
                    linked.cancel ();
                    return GLib.Source.REMOVE;
                });
            });
            ulong s2 = 0;
            if (job_cancel != null) {
                s2 = job_cancel.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        linked.cancel ();
                        return GLib.Source.REMOVE;
                    });
                });
            }
            if (session_cancellable.is_cancelled () || (job_cancel != null && job_cancel.is_cancelled ())) {
                linked.cancel ();
            }
            active_pass_cancellable = linked;

            var batch = new RefreshBatch (this, scope, linked);
            try {
                yield batch.run_all ();
                if (!closed && my_gen == generation && !linked.is_cancelled ()
                    && (scope & (RefreshScope.STATE | RefreshScope.STATUS)) != 0) {
                    StatusSnapshot? eff_status = batch.new_status ?? status;
                    try {
                        batch.new_operation = yield backend.operation_state (info, eff_status, linked);
                        batch.new_state = batch.new_operation.kind;
                    } catch (GLib.Error e) {
                        if (batch.fatal_error == null) {
                            batch.fatal_error = e;
                        }
                    }
                }
            } finally {
                if (refresh_t0 != 0) {
                    profiler.add_phase_us ("first_refresh", GLib.get_monotonic_time () - refresh_t0);
                }
                if (active_pass_cancellable == linked) {
                    active_pass_cancellable = null;
                }
                session_cancellable.disconnect (s1);
                if (s2 != 0 && job_cancel != null) {
                    job_cancel.disconnect (s2);
                }
            }

            if (closed || my_gen != generation || linked.is_cancelled ()) {
                return;
            }

            // A refresh error is session state, not a job failure: the parts that succeeded are
            // applied, last_error / refresh_failed report the rest, and only a vanished repository
            // marks the session broken. (Throwing here made every failed refresh a failed job.)
            last_error = batch.fatal_error;
            if (batch.fatal_error != null && batch.fatal_error is GitError.NOT_A_REPOSITORY) {
                if (!broken) {
                    broken = true;
                    broken_error = batch.fatal_error;
                    session_broken (batch.fatal_error);
                }
                refresh_failed (batch.fatal_error);
                refreshed (scope);
                return;
            }
            if (broken && batch.fatal_error == null) {
                broken = false;
                broken_error = null;
            }

            bool emit_state = batch.new_state != null && (!has_state || state != batch.new_state);
            if (emit_state) {
                has_state = true;
                state = batch.new_state;
            }
            bool emit_op = batch.new_operation != null && (!has_operation || !operation.equal_to (batch.new_operation));
            if (emit_op) {
                has_operation = true;
                operation = batch.new_operation;
            }
            if (batch.new_operation != null && batch.new_operation.kind == RepoState.CLEAN
                && (operations == null || !operations.busy)) {
                cleanup_stale_operation_files ();
            }
            bool emit_head = batch.new_head != null && (head == null || !head.equal_to (batch.new_head));
            if (emit_head) {
                head = batch.new_head;
            }
            bool emit_refs = batch.new_refs != null && (refs == null || !Ref.list_equal (refs, batch.new_refs));
            if (emit_refs) {
                refs = batch.new_refs;
            }
            bool emit_stashes = batch.new_stashes != null &&
                (stashes == null || !StashEntry.list_equal (stashes, batch.new_stashes));
            if (emit_stashes) {
                stashes = batch.new_stashes;
            }
            bool emit_status = batch.new_status != null && (status == null || !status.equal_to (batch.new_status));
            if (emit_status) {
                status = batch.new_status;
            }
            bool emit_config = batch.new_config != null && (config == null || !config.equal_to (batch.new_config));
            if (emit_config) {
                config = batch.new_config;
            }
            bool emit_submodules = batch.new_submodules != null;
            if (emit_submodules) {
                submodules = batch.new_submodules;
                watch_embedded_submodule_git_dirs ();
            } else if (submodules == null && (scope & RefreshScope.SUBMODULES) != 0) {
                submodules = new Gee.ArrayList<SubmoduleInfo> ().read_only_view;
            } else if (batch.new_status != null && submodules != null && (scope & RefreshScope.STATUS) != 0) {
                var flags_by_path = new Gee.HashMap<string, SubmoduleFlags> ();
                foreach (var entry in batch.new_status.entries) {
                    if (entry.is_submodule) {
                        flags_by_path[entry.path] = entry.submodule_flags ?? new SubmoduleFlags ();
                    }
                }
                foreach (var sm in submodules) {
                    var next_flags = flags_by_path.has_key (sm.path)
                        ? flags_by_path[sm.path]
                        : new SubmoduleFlags ();
                    if (!sm.flags.equal_to (next_flags)) {
                        sm.flags = next_flags;
                        emit_submodules = true;
                    }
                }
            }

            if (emit_state) {
                state_changed (state);
            }
            if (emit_op) {
                operation_changed (operation);
            }
            if (emit_head) {
                head_changed (head);
            }
            if (emit_refs) {
                refs_changed (refs);
            }
            if (emit_stashes) {
                stashes_changed (stashes);
            }
            if (emit_status) {
                status_changed (status);
            }
            if (emit_config) {
                config_changed (config);
            }
            if (emit_submodules) {
                submodules_changed ();
            }

            if (batch.fatal_error != null) {
                refresh_failed (batch.fatal_error);
            }
            refreshed (scope);
        }

        private void watch_embedded_submodule_git_dirs () {
            string? wt_path = info.work_tree != null ? info.work_tree.get_path () : null;
            if (watcher == null || submodules == null || wt_path == null) {
                return;
            }
            var all = new Gee.ArrayList<SubmoduleInfo> ();
            foreach (var sm in submodules) {
                sm.collect_recursive (all);
            }
            var dirs = new Gee.ArrayList<string> ();
            foreach (var sm in all) {
                if (sm.has_embedded_git_dir) {
                    dirs.add (Path.build_filename (wt_path, sm.path, ".git"));
                }
            }
            if (dirs.size > 0) {
                watcher.watch_embedded_git_dirs (dirs);
            }
        }

        private bool read_gitmodules_stat (string? wt_path, out bool exists, out int64 mtime_usec) {
            exists = false;
            mtime_usec = -1;
            if (wt_path == null) {
                return false;
            }
            string gm_path = Path.build_filename (wt_path, ".gitmodules");
            try {
                var fi = GLib.File.new_for_path (gm_path).query_info (
                    GLib.FileAttribute.TIME_MODIFIED + "," + GLib.FileAttribute.TIME_MODIFIED_USEC,
                    GLib.FileQueryInfoFlags.NONE,
                    null
                );
                exists = true;
                int64 sec = (int64) fi.get_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED);
                int64 usec = (int64) fi.get_attribute_uint32 (GLib.FileAttribute.TIME_MODIFIED_USEC);
                mtime_usec = sec * 1000000 + usec;
            } catch (GLib.Error e) {
                exists = GLib.FileUtils.test (gm_path, GLib.FileTest.EXISTS);
                mtime_usec = exists ? 0 : -1;
            }
            return (exists != last_gitmodules_exists || mtime_usec != last_gitmodules_mtime_usec);
        }

        private void record_gitmodules_stat (bool exists, int64 mtime_usec) {
            last_gitmodules_exists = exists;
            last_gitmodules_mtime_usec = mtime_usec;
        }

        private void cleanup_stale_operation_files () {
            string? git_path = info.git_dir.get_path ();
            if (git_path == null || !GLib.FileUtils.test (git_path, GLib.FileTest.IS_DIR)) {
                return;
            }
            string rebase_dir = GLib.Path.build_filename (git_path, "nogit-rebase");
            if (GLib.FileUtils.test (rebase_dir, GLib.FileTest.EXISTS)) {
                remove_path_recursive (rebase_dir);
            }
            string seq_total = GLib.Path.build_filename (git_path, "nogit-sequencer-total");
            if (GLib.FileUtils.test (seq_total, GLib.FileTest.EXISTS)) {
                GLib.FileUtils.unlink (seq_total);
            }
        }

        private static void remove_path_recursive (string path) {
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)
                && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                try {
                    var d = GLib.Dir.open (path);
                    string? name;
                    while ((name = d.read_name ()) != null) {
                        remove_path_recursive (GLib.Path.build_filename (path, name));
                    }
                } catch (GLib.FileError e) {
                    // ignore
                }
                GLib.DirUtils.remove (path);
            } else {
                GLib.FileUtils.unlink (path);
            }
        }

        private class RefreshBatch : GLib.Object {
            private RepositorySession session;
            private RefreshScope scope;
            private GLib.Cancellable cancellable;

            public RepoState? new_state = null;
            public OperationState? new_operation = null;
            public HeadInfo? new_head = null;
            public Gee.List<Ref>? new_refs = null;
            public Gee.List<StashEntry>? new_stashes = null;
            public StatusSnapshot? new_status = null;
            public ConfigSnapshot? new_config = null;
            public Gee.List<SubmoduleInfo>? new_submodules = null;
            public GLib.Error? fatal_error = null;

            private int remaining = 0;
            private GLib.SourceFunc? done_cb = null;

            public RefreshBatch (RepositorySession session, RefreshScope scope, GLib.Cancellable cancellable) {
                this.session = session;
                // Bare repositories have no work tree: `git status` and `git stash list` fail
                // there every time. They have no stashes, so report an empty list instead.
                if (session.info.is_bare || session.info.work_tree == null) {
                    if ((scope & RefreshScope.STASHES) != 0) {
                        new_stashes = new Gee.ArrayList<StashEntry> ().read_only_view;
                    }
                    this.scope = scope & ~(RefreshScope.STATUS | RefreshScope.STASHES);
                } else {
                    this.scope = scope;
                }
                this.cancellable = cancellable;
            }

            public async void run_all () {
                string? wt_path = session.info.work_tree != null ? session.info.work_tree.get_path () : null;
                bool has_work_tree = session.info.work_tree != null && !session.info.is_bare;
                bool is_virtual_wt = wt_path == null || !GLib.FileUtils.test (wt_path, GLib.FileTest.IS_DIR);
                bool has_disk_gm = false;
                int64 gm_mtime = -1;
                bool gm_changed = has_work_tree && !is_virtual_wt && session.read_gitmodules_stat (wt_path, out has_disk_gm, out gm_mtime);
                bool had_subs = session.submodules != null && session.submodules.size > 0;
                bool wants_sub_check = gm_changed || ((scope & (RefreshScope.SUBMODULES | RefreshScope.HEAD | RefreshScope.CONFIG)) != 0);
                bool check_submodules = has_work_tree && wants_sub_check && (has_disk_gm || had_subs || is_virtual_wt);
                if (check_submodules && !is_virtual_wt) {
                    session.record_gitmodules_stat (has_disk_gm, gm_mtime);
                }
                if ((scope & RefreshScope.HEAD) != 0) remaining++;
                if ((scope & RefreshScope.REFS) != 0) remaining++;
                if ((scope & RefreshScope.STASHES) != 0) remaining++;
                if ((scope & RefreshScope.STATUS) != 0) remaining++;
                if ((scope & RefreshScope.CONFIG) != 0) remaining++;
                if (check_submodules) remaining++;

                if (remaining == 0) {
                    return;
                }

                done_cb = run_all.callback;

                if ((scope & RefreshScope.HEAD) != 0) fetch_head.begin ();
                if ((scope & RefreshScope.REFS) != 0) fetch_refs.begin ();
                if ((scope & RefreshScope.STASHES) != 0) fetch_stashes.begin ();
                if ((scope & RefreshScope.STATUS) != 0) fetch_status.begin ();
                if ((scope & RefreshScope.CONFIG) != 0) fetch_config.begin ();
                if (check_submodules) fetch_submodules.begin ();

                if (remaining > 0) {
                    yield;
                }
            }

            private void task_finished (GLib.Error? err = null) {
                if (err != null && fatal_error == null) {
                    fatal_error = err;
                }
                remaining--;
                if (remaining == 0 && done_cb != null) {
                    var cb = (owned) done_cb;
                    done_cb = null;
                    cb ();
                }
            }

            private async void fetch_head () {
                GLib.Error? err = null;
                try {
                    new_head = yield session.backend.head (session.info, cancellable);
                } catch (GLib.Error e) {
                    err = e;
                }
                task_finished (err);
            }

            private async void fetch_refs () {
                GLib.Error? err = null;
                try {
                    new_refs = yield session.backend.refs (session.info, cancellable);
                } catch (GLib.Error e) {
                    err = e;
                }
                task_finished (err);
            }

            private async void fetch_stashes () {
                GLib.Error? err = null;
                try {
                    new_stashes = yield session.backend.stashes (session.info, cancellable);
                } catch (GLib.Error e) {
                    err = e;
                }
                task_finished (err);
            }

            private async void fetch_status () {
                GLib.Error? err = null;
                try {
                    var opts = new StatusOptions ();
                    new_status = yield session.backend.status (session.info, opts, cancellable);
                } catch (GLib.Error e) {
                    err = e;
                }
                task_finished (err);
            }

            private async void fetch_config () {
                GLib.Error? err = null;
                try {
                    new_config = yield session.backend.config (session.info, cancellable);
                } catch (GLib.Error e) {
                    err = e;
                }
                task_finished (err);
            }

            private async void fetch_submodules () {
                try {
                    new_submodules = yield session.backend.submodules (session.info, cancellable);
                } catch (GLib.Error e) {
                    GLib.debug ("submodule status skipped: %s", e.message);
                }
                task_finished (null);
            }
        }
    }
}

namespace NoGit.Services {
    /** Submodules the sync banner was told to ignore: "path=recorded-oid" keys and uninitialised paths. */
    public class SubmoduleBannerIgnores : GLib.Object {
        public Gee.HashSet<string> keys { get; private set; default = new Gee.HashSet<string> (); }
        public Gee.HashSet<string> uninit_paths { get; private set; default = new Gee.HashSet<string> (); }
    }
}
