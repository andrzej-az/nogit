namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Manages shared, reference-counted {@link RepositorySession} instances keyed by
     * canonical git directory path, with debounced grace-period disposal and concurrent
     * open coalescing.
     */
    public class SessionManager : GLib.Object {
        private class SessionEntry : GLib.Object {
            public string key;
            public RepositorySession session;
            public Gee.ArrayList<string> aliases = new Gee.ArrayList<string> ();
            public uint refs = 1;
            public uint grace_timer_id = 0;

            public SessionEntry (string key, RepositorySession session) {
                this.key = key;
                this.session = session;
            }

            public void cancel_grace_timer () {
                if (grace_timer_id != 0) {
                    GLib.Source.remove (grace_timer_id);
                    grace_timer_id = 0;
                }
            }
        }

        private class PendingOpen : GLib.Object {
            public GLib.Cancellable shared_cancellable = new GLib.Cancellable ();
            public Gee.ArrayList<PendingWaiter> waiters = new Gee.ArrayList<PendingWaiter> ();
            public bool completed = false;
            public RepositorySession? result_session = null;
            public GLib.Error? result_error = null;

            public void cancel_if_no_waiters () {
                if (waiters.size == 0 && !completed) {
                    shared_cancellable.cancel ();
                }
            }
        }

        private class PendingWaiter : GLib.Object {
            public PendingOpen pending;
            public GLib.Cancellable? caller_cancellable;
            public ulong cancel_sig = 0;
            private GLib.SourceFunc? cb = null;
            private bool done = false;

            public PendingWaiter (PendingOpen pending, GLib.Cancellable? caller_cancellable) {
                this.pending = pending;
                this.caller_cancellable = caller_cancellable;
            }

            public async RepositorySession wait_async () throws GLib.Error {
                if (caller_cancellable != null) {
                    cancel_sig = caller_cancellable.cancelled.connect (() => {
                        GLib.Idle.add (() => {
                            pending.waiters.remove (this);
                            pending.cancel_if_no_waiters ();
                            resolve ();
                            return GLib.Source.REMOVE;
                        });
                    });
                }
                if (!pending.completed && (caller_cancellable == null || !caller_cancellable.is_cancelled ())) {
                    cb = wait_async.callback;
                    yield;
                }
                if (cancel_sig != 0 && caller_cancellable != null) {
                    caller_cancellable.disconnect (cancel_sig);
                    cancel_sig = 0;
                }
                if (caller_cancellable != null && caller_cancellable.is_cancelled ()) {
                    throw new GLib.IOError.CANCELLED ("Session acquire cancelled");
                }
                if (pending.result_error != null) {
                    throw pending.result_error;
                }
                return pending.result_session;
            }

            public void resolve () {
                if (done) {
                    return;
                }
                done = true;
                if (cb != null) {
                    var fn = (owned) cb;
                    cb = null;
                    fn ();
                }
            }
        }

        public GitBackend backend { get; construct; }
        public JobQueue job_queue { get; construct; }
        public GitOperations? git_operations { get; set; default = null; }
        public TrashService? trash_service { get; set; default = null; }
        public WorktreeWriter? worktree_writer { get; set; default = null; }
        public CredentialService? credentials { get; set; default = null; }
        public GitRunner runner { get; set; }
        public uint release_grace_ms { get; set; default = 5000; }
        public bool watch_enabled { get; set; default = true; }
        public uint watch_debounce_ms { get; set; default = WATCH_DEBOUNCE_MS; }
        public uint watch_max_delay_ms { get; set; default = 2000; }
        public int watch_budget_override { get; set; default = -1; }

        public GLib.ListStore sessions { get; private set; }

        private Gee.HashMap<string, SessionEntry> entries = new Gee.HashMap<string, SessionEntry> ();
        private Gee.HashMap<string, string> aliases = new Gee.HashMap<string, string> ();
        private Gee.HashMap<RepositorySession, SessionEntry> by_session = new Gee.HashMap<RepositorySession, SessionEntry> ();
        private Gee.HashMap<string, PendingOpen> pending_opens = new Gee.HashMap<string, PendingOpen> ();
        private bool closed = false;

        public SessionManager (GitBackend backend,
                               JobQueue job_queue,
                               GitRunner? runner = null,
                               uint release_grace_ms = 5000,
                               bool watch_enabled = true,
                               GitOperations? git_operations = null,
                               TrashService? trash_service = null,
                               WorktreeWriter? worktree_writer = null,
                               CredentialService? credentials = null) {
            Object (
                backend: backend,
                job_queue: job_queue
            );
            this.git_operations = git_operations;
            this.trash_service = trash_service;
            this.worktree_writer = worktree_writer;
            this.credentials = credentials;
            this.runner = runner ?? new GitRunner ();
            this.release_grace_ms = release_grace_ms;
            this.watch_enabled = watch_enabled;
        }

        construct {
            sessions = new GLib.ListStore (typeof (RepositorySession));
            job_queue.set_session_resolver ((key) => {
                return lookup (key);
            });
        }

        /**
         * Opens or reuses a {@link RepositorySession} for {@link directory},
         * incrementing its reference count. Call {@link release} when done.
         */
        public async RepositorySession acquire (GLib.File directory,
                                                 GLib.Cancellable? cancellable = null) throws GLib.Error {
            if (closed) {
                throw new GLib.IOError.CLOSED ("SessionManager is closed");
            }
            if (cancellable != null && cancellable.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Session acquire cancelled");
            }

            string input_key = canonical_key (directory);
            string resolved_key = aliases.has_key (input_key) ? aliases.get (input_key) : input_key;
            var existing_direct = entries.get (resolved_key);
            if (existing_direct != null) {
                existing_direct.cancel_grace_timer ();
                existing_direct.refs++;
                return existing_direct.session;
            }

            var in_flight = pending_opens.get (input_key);
            if (in_flight != null) {
                var waiter = new PendingWaiter (in_flight, cancellable);
                in_flight.waiters.add (waiter);
                return yield waiter.wait_async ();
            }

            var pending = new PendingOpen ();
            pending_opens.set (input_key, pending);
            var primary_waiter = new PendingWaiter (pending, cancellable);
            pending.waiters.add (primary_waiter);

            start_open_task.begin (input_key, directory, pending);
            return yield primary_waiter.wait_async ();
        }

        private async void start_open_task (string input_key, GLib.File directory, PendingOpen pending) {
            try {
                RepoInfo info = yield backend.open (directory, pending.shared_cancellable);
                if (closed) {
                    backend.close (info);
                    throw new GLib.IOError.CLOSED ("SessionManager closed during acquire");
                }

                string repo_key = canonical_key (info.git_dir);
                var existing = entries.get (repo_key);
                if (existing != null) {
                    backend.close (info);
                    existing.cancel_grace_timer ();
                    existing.refs += (uint) int.max (1, pending.waiters.size);
                    register_alias (existing, input_key);
                    pending.result_session = existing.session;
                } else {
                    var session = new RepositorySession (info, backend, job_queue, repo_key, git_operations, trash_service, worktree_writer, credentials);
                    var entry = new SessionEntry (repo_key, session);
                    entry.refs = (uint) int.max (1, pending.waiters.size);
                    entries.set (repo_key, entry);
                    by_session.set (session, entry);
                    register_alias (entry, input_key);
                    if (info.work_tree != null) {
                        register_alias (entry, canonical_key (info.work_tree));
                    }
                    sessions.append (session);

                    // Initial load: every acquired session starts filling in at once (callers
                    // can await refresh_now () if they need the data before continuing).
                    session.request_refresh (RefreshScope.ALL);

                    if (watch_enabled && info.git_dir.query_exists (null)) {
                        var watcher = new RepositoryWatcher (
                            info,
                            runner,
                            watch_debounce_ms,
                            watch_max_delay_ms,
                            watch_budget_override
                        );
                        session.attach_watcher (watcher);
                        watcher.start ();
                    }

                    pending.result_session = session;
                }
            } catch (GLib.Error e) {
                pending.result_error = e;
            }

            pending.completed = true;
            pending_opens.unset (input_key);

            var waiters_copy = new Gee.ArrayList<PendingWaiter> ();
            waiters_copy.add_all (pending.waiters);
            pending.waiters.clear ();
            foreach (var w in waiters_copy) {
                w.resolve ();
            }
        }

        /**
         * Releases one reference to {@link session}. Once the reference count reaches zero,
         * the session closes after {@link release_grace_ms} (or immediately if 0).
         */
        public void release (RepositorySession session) {
            var entry = by_session.get (session);
            if (entry == null) {
                return;
            }
            if (entry.refs > 1) {
                entry.refs--;
                return;
            }
            entry.refs = 0;

            if (release_grace_ms == 0) {
                evict_entry (entry);
                return;
            }

            entry.cancel_grace_timer ();
            entry.grace_timer_id = GLib.Timeout.add (release_grace_ms, () => {
                entry.grace_timer_id = 0;
                if (entry.refs == 0) {
                    evict_entry (entry);
                }
                return GLib.Source.REMOVE;
            });
        }

        /**
         * Adds a reference to an already open session (e.g. a dialog opened from a repository
         * window); balance with release (). Returns false if the session is not managed here.
         */
        public bool retain (RepositorySession session) {
            var entry = by_session.get (session);
            if (entry == null) {
                return false;
            }
            entry.cancel_grace_timer ();
            entry.refs++;
            return true;
        }

        /**
         * Looks up an open session by path or canonical repository key without altering refcounts.
         */
        public RepositorySession? lookup (string key_or_path) {
            var direct = entries.get (key_or_path);
            if (direct != null) {
                return direct.session;
            }
            if (aliases.has_key (key_or_path)) {
                var aliased = entries.get (aliases.get (key_or_path));
                if (aliased != null) {
                    return aliased.session;
                }
            }
            string canon = canonical_key (GLib.File.new_for_path (key_or_path));
            string resolved = aliases.has_key (canon) ? aliases.get (canon) : canon;
            var by_canon = entries.get (resolved);
            if (by_canon != null) {
                return by_canon.session;
            }
            return null;
        }

        /**
         * Immediately closes all open sessions and stops all watchers.
         */
        public void close_all () {
            closed = true;
            foreach (var p in pending_opens.values) {
                p.shared_cancellable.cancel ();
            }
            var list = new Gee.ArrayList<SessionEntry> ();
            list.add_all (entries.values);
            foreach (var entry in list) {
                evict_entry (entry);
            }
        }

        private void register_alias (SessionEntry entry, string alias_key) {
            if (alias_key != entry.key && !aliases.has_key (alias_key)) {
                aliases.set (alias_key, entry.key);
                entry.aliases.add (alias_key);
            }
        }

        private void evict_entry (SessionEntry entry) {
            entry.cancel_grace_timer ();
            entries.unset (entry.key);
            foreach (var alias_key in entry.aliases) {
                aliases.unset (alias_key);
            }
            by_session.unset (entry.session);

            uint idx = 0;
            if (sessions.find (entry.session, out idx)) {
                sessions.remove (idx);
            }

            entry.session.close_session ();
        }

        public static string canonical_key (GLib.File file) {
            string? path = file.get_path ();
            if (path != null && file.is_native ()) {
                return PathUtil.canonical_path (path);
            }
            string raw = path ?? file.get_uri ();
            if (raw.length > 1 && raw.has_suffix ("/")) {
                return raw.substring (0, raw.length - 1);
            }
            return raw;
        }
    }
}
