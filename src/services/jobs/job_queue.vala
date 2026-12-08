namespace NoGit.Services {
    /**
     * Per-repository job scheduler: WRITE jobs run strictly serially per repo
     * (suspending the watcher across the write and triggering one refresh afterward);
     * READ jobs run concurrently up to {@link max_parallel_reads} while waiting
     * behind any queued or active WRITE job on the same repository.
     */
    public class JobQueue : GLib.Object {
        private class RepoLane : GLib.Object {
            public Gee.ArrayList<Job> pending = new Gee.ArrayList<Job> ();
            public Gee.ArrayList<Job> pending_network = new Gee.ArrayList<Job> ();
            public Gee.ArrayList<Job> running_reads = new Gee.ArrayList<Job> ();
            public Job? running_write = null;
            public Job? running_network = null;
            public bool draining = false;
        }

        private class JobEntry : GLib.Object {
            public Job job;
            public RepositorySession? session;
            public ulong cancel_handler = 0;

            public JobEntry (Job job, RepositorySession? session) {
                this.job = job;
                this.session = session;
            }
        }

        public uint max_parallel_reads { get; construct; }

        private Gee.HashMap<string, RepoLane> lanes = new Gee.HashMap<string, RepoLane> ();
        private Gee.HashMap<Job, JobEntry> entries = new Gee.HashMap<Job, JobEntry> ();
        private unowned SessionResolver? session_resolver = null;

        /** Optional delegate used to locate a session when submit() omits one. */
        public delegate RepositorySession? SessionResolver (string repo_key);

        private SessionResolver? owned_resolver = null;

        public signal void job_enqueued (Job job);
        public signal void job_started (Job job);
        public signal void job_finished (Job job, JobState state);

        public JobQueue (uint max_parallel_reads = 4) {
            Object (max_parallel_reads: max_parallel_reads > 0 ? max_parallel_reads : 1);
        }

        /**
         * Registers a callback that resolves {@link Job.repo_key} to an active
         * {@link RepositorySession} when {@link submit} is called without an explicit session.
         */
        public void set_session_resolver (owned SessionResolver? resolver) {
            owned_resolver = (owned) resolver;
            session_resolver = owned_resolver;
        }

        /**
         * Enqueues {@link job} and starts dispatch if its lane permits.
         */
        public void submit (Job job, RepositorySession? session = null) {
            var lane_key = lane_for (job.repo_key);
            var lane = get_or_create_lane (lane_key);
            var resolved_session = session;
            if (resolved_session == null && job.repo_key != null && session_resolver != null) {
                resolved_session = session_resolver (job.repo_key);
            }

            var entry = new JobEntry (job, resolved_session);
            entries.set (job, entry);

            if (job.is_cancelled) {
                complete_job (job, lane_key, lane, JobState.CANCELLED, null);
                return;
            }

            entry.cancel_handler = job.get_cancellable ().cancelled.connect (() => {
                GLib.Idle.add (() => {
                    on_queued_cancel (job, lane_key);
                    return GLib.Source.REMOVE;
                });
            });

            if (job.kind == JobKind.NETWORK) {
                lane.pending_network.add (job);
            } else {
                lane.pending.add (job);
            }
            job_enqueued (job);
            pump_lane (lane_key, lane);
        }

        public bool has_network_job (string? repo_key) {
            var lane = lanes.get (lane_for (repo_key));
            if (lane == null) {
                return false;
            }
            return lane.running_network != null || lane.pending_network.size > 0;
        }

        public Job? active_network_job (string? repo_key) {
            var lane = lanes.get (lane_for (repo_key));
            if (lane == null) {
                return null;
            }
            return lane.running_network;
        }

        /**
         * Submits {@link job} and awaits its completion, rethrowing any failure.
         */
        public async JobState submit_and_wait (
            Job job,
            RepositorySession? session = null,
            GLib.Cancellable? cancellable = null
        ) throws GLib.Error {
            if (cancellable != null && cancellable.is_cancelled ()) {
                job.cancel ();
                throw new GLib.IOError.CANCELLED ("Cancelled");
            }
            if (job.state == JobState.COMPLETED ||
                job.state == JobState.FAILED ||
                job.state == JobState.CANCELLED) {
                if (job.error != null) {
                    throw job.error;
                }
                return job.state;
            }

            ulong cancel_id = 0;
            if (cancellable != null) {
                cancel_id = cancellable.cancelled.connect (() => {
                    job.cancel ();
                });
            }
            try {
                var waiter = new JobWaiter (this, job, session);
                return yield waiter.wait_async ();
            } finally {
                if (cancellable != null && cancel_id != 0) {
                    cancellable.disconnect (cancel_id);
                }
            }
        }

        /**
         * Cancels all queued and running jobs across all repositories.
         */
        public void cancel_all () {
            var snapshot = new Gee.ArrayList<Job> ();
            foreach (var job in entries.keys) {
                snapshot.add (job);
            }
            foreach (var job in snapshot) {
                job.cancel ();
            }
        }

        private class JobWaiter : GLib.Object {
            private JobQueue queue;
            private Job job;
            private RepositorySession? session;
            private GLib.SourceFunc? resume = null;
            private JobState done_state = JobState.QUEUED;
            private bool done = false;
            private ulong sig_id = 0;

            public JobWaiter (JobQueue queue, Job job, RepositorySession? session) {
                this.queue = queue;
                this.job = job;
                this.session = session;
            }

            public async JobState wait_async () throws GLib.Error {
                sig_id = job.finished.connect ((state) => {
                    done_state = state;
                    done = true;
                    if (resume != null) {
                        var cb = (owned) resume;
                        resume = null;
                        cb ();
                    }
                });
                queue.submit (job, session);
                if (!done) {
                    resume = wait_async.callback;
                    yield;
                }
                if (sig_id != 0) {
                    job.disconnect (sig_id);
                    sig_id = 0;
                }
                if (job.error != null && done_state == JobState.FAILED) {
                    throw job.error;
                }
                if (done_state == JobState.CANCELLED) {
                    throw new GLib.IOError.CANCELLED ("Job '%s' cancelled", job.title);
                }
                return done_state;
            }
        }

        private void on_queued_cancel (Job job, string lane_key) {
            var lane = lanes.get (lane_key);
            if (lane == null || job.state != JobState.QUEUED) {
                return;
            }
            if (lane.pending.remove (job) || lane.pending_network.remove (job)) {
                complete_job (job, lane_key, lane, JobState.CANCELLED, null);
                pump_lane (lane_key, lane);
            }
        }

        private void pump_lane (string lane_key, RepoLane lane) {
            if (lane.draining) {
                return;
            }
            lane.draining = true;

            if (lane.running_network == null && lane.pending_network.size > 0) {
                var net_job = lane.pending_network.get (0);
                lane.pending_network.remove_at (0);
                start_job (net_job, lane_key, lane);
            }

            while (lane.pending.size > 0) {
                if (lane.running_write != null) {
                    break;
                }

                var head = lane.pending.get (0);
                if (head.kind == JobKind.WRITE) {
                    if (lane.running_reads.size > 0) {
                        break;
                    }
                    lane.pending.remove_at (0);
                    start_job (head, lane_key, lane);
                    break;
                } else {
                    if ((uint) lane.running_reads.size >= max_parallel_reads) {
                        break;
                    }
                    lane.pending.remove_at (0);
                    start_job (head, lane_key, lane);
                }
            }

            lane.draining = false;
        }

        private void start_job (Job job, string lane_key, RepoLane lane) {
            var entry = entries.get (job);
            if (entry != null && entry.cancel_handler != 0) {
                job.get_cancellable ().disconnect (entry.cancel_handler);
                entry.cancel_handler = 0;
            }

            if (job.is_cancelled) {
                complete_job (job, lane_key, lane, JobState.CANCELLED, null);
                return;
            }

            job.state = JobState.RUNNING;
            job.started_at = new GLib.DateTime.now_utc ();

            if (job.kind == JobKind.WRITE) {
                lane.running_write = job;
            } else if (job.kind == JobKind.NETWORK) {
                lane.running_network = job;
            } else {
                lane.running_reads.add (job);
            }

            job_started (job);

            var runner = new JobRunner (this, job, entry != null ? entry.session : null, lane_key, lane);
            runner.execute.begin ();
        }

        private class JobRunner : GLib.Object {
            private JobQueue queue;
            private Job job;
            private RepositorySession? session;
            private string lane_key;
            private RepoLane lane;

            public JobRunner (JobQueue queue, Job job, RepositorySession? session,
                              string lane_key, RepoLane lane) {
                this.queue = queue;
                this.job = job;
                this.session = session;
                this.lane_key = lane_key;
                this.lane = lane;
            }

            public async void execute () {
                var ctx = new JobContext (job.get_cancellable (), session);
                ulong prog_sig = ctx.progress_reported.connect ((frac, msg) => {
                    job.apply_progress (frac, msg);
                });

                bool suspended = false;
                if (job.kind == JobKind.WRITE && session != null) {
                    session.suspend_watcher ();
                    suspended = true;
                }

                JobState final_state = JobState.COMPLETED;
                GLib.Error? err = null;
                try {
                    yield job.run (ctx);
                    if (job.is_cancelled) {
                        final_state = JobState.CANCELLED;
                    }
                } catch (GLib.IOError.CANCELLED e) {
                    final_state = JobState.CANCELLED;
                } catch (GLib.Error e) {
                    if (job.is_cancelled) {
                        final_state = JobState.CANCELLED;
                    } else {
                        final_state = JobState.FAILED;
                        err = e;
                    }
                }

                if (suspended && session != null) {
                    session.resume_watcher (job.refresh_after);
                } else if (job.kind == JobKind.NETWORK && session != null && !session.closed
                           && job.refresh_after != RefreshScope.NONE && final_state == JobState.COMPLETED) {
                    session.request_refresh (job.refresh_after);
                }

                ctx.disconnect (prog_sig);

                if (job.kind == JobKind.WRITE) {
                    if (lane.running_write == job) {
                        lane.running_write = null;
                    }
                } else if (job.kind == JobKind.NETWORK) {
                    if (lane.running_network == job) {
                        lane.running_network = null;
                    }
                } else {
                    lane.running_reads.remove (job);
                }

                queue.complete_job (job, lane_key, lane, final_state, err);
                queue.pump_lane (lane_key, lane);
            }
        }

        private void complete_job (Job job, string lane_key, RepoLane lane,
                                   JobState final_state, GLib.Error? err) {
            var entry = entries.get (job);
            if (entry != null && entry.cancel_handler != 0) {
                job.get_cancellable ().disconnect (entry.cancel_handler);
                entry.cancel_handler = 0;
            }
            entries.unset (job);

            job.error = err;
            job.finished_at = new GLib.DateTime.now_utc ();
            job.state = final_state;

            if (lane.pending.size == 0 && lane.pending_network.size == 0
                && lane.running_reads.size == 0 && lane.running_write == null && lane.running_network == null) {
                lanes.unset (lane_key);
            }

            job.finished (final_state);
            job_finished (job, final_state);
        }

        private static string lane_for (string? repo_key) {
            return (repo_key != null && repo_key != "") ? repo_key : "__global__";
        }

        private RepoLane get_or_create_lane (string lane_key) {
            var lane = lanes.get (lane_key);
            if (lane == null) {
                lane = new RepoLane ();
                lanes.set (lane_key, lane);
            }
            return lane;
        }
    }
}
