using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGitTests {

    private class SleepJob : Job {
        public uint delay_ms { get; set; }
        public Gee.ArrayList<string>? trace_log;
        public string? trace_tag;
        public int started_count = 0;
        public int finished_count = 0;
        public bool throw_error = false;
        private static int _active_reads = 0;
        private static int _max_active_reads = 0;
        private static int _active_writes = 0;
        private static int _max_active_writes = 0;
        private static int _active_networks = 0;

        public static void reset_concurrency_metrics () {
            _active_reads = 0;
            _max_active_reads = 0;
            _active_writes = 0;
            _max_active_writes = 0;
            _active_networks = 0;
        }

        public static int max_active_reads () { return _max_active_reads; }
        public static int max_active_writes () { return _max_active_writes; }

        public SleepJob (string title,
                         JobKind kind,
                         string? repo_key,
                         uint delay_ms = 30,
                         bool user_visible = true,
                         Gee.ArrayList<string>? trace_log = null,
                         string? trace_tag = null) {
            base (title, kind, repo_key, user_visible);
            this.delay_ms = delay_ms;
            this.trace_log = trace_log;
            this.trace_tag = trace_tag ?? title;
        }

        public override async void run (JobContext ctx) throws GLib.Error {
            started_count++;
            if (trace_log != null) {
                trace_log.add ("start:" + trace_tag);
            }
            if (kind == JobKind.READ) {
                _active_reads++;
                if (_active_reads > _max_active_reads) _max_active_reads = _active_reads;
            } else if (kind == JobKind.NETWORK) {
                assert (_active_networks == 0);
                _active_networks++;
            } else {
                assert (_active_reads == 0);
                assert (_active_writes == 0);
                _active_writes++;
                if (_active_writes > _max_active_writes) _max_active_writes = _active_writes;
            }

            try {
                if (delay_ms > 0) {
                    var waiter = new DelayWaiter (delay_ms, ctx.cancellable);
                    yield waiter.wait_async ();
                }
                if (throw_error) {
                    throw new GitError.FAILED ("synthetic job failure");
                }
                ctx.report_progress (1.0, "done");
                finished_count++;
                if (trace_log != null) {
                    trace_log.add ("end:" + trace_tag);
                }
            } finally {
                if (kind == JobKind.READ) {
                    _active_reads--;
                } else if (kind == JobKind.NETWORK) {
                    _active_networks--;
                } else {
                    _active_writes--;
                }
            }
        }

        private class DelayWaiter : GLib.Object {
            private uint ms;
            private GLib.Cancellable c;
            private GLib.SourceFunc? cb = null;
            private uint timer_id = 0;
            private ulong cancel_id = 0;
            private bool done = false;

            public DelayWaiter (uint ms, GLib.Cancellable c) {
                this.ms = ms;
                this.c = c;
            }

            public async void wait_async () throws GLib.Error {
                if (c.is_cancelled ()) {
                    throw new GLib.IOError.CANCELLED ("cancelled");
                }
                cancel_id = c.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        finish ();
                        return GLib.Source.REMOVE;
                    });
                });
                timer_id = GLib.Timeout.add (ms, () => {
                    timer_id = 0;
                    finish ();
                    return GLib.Source.REMOVE;
                });
                if (!done) {
                    cb = wait_async.callback;
                    yield;
                }
                if (timer_id != 0) {
                    GLib.Source.remove (timer_id);
                    timer_id = 0;
                }
                if (cancel_id != 0) {
                    c.disconnect (cancel_id);
                    cancel_id = 0;
                }
                if (c.is_cancelled ()) {
                    throw new GLib.IOError.CANCELLED ("cancelled");
                }
            }

            private void finish () {
                if (done) return;
                done = true;
                if (cb != null) {
                    var fn = (owned) cb;
                    cb = null;
                    fn ();
                }
            }
        }
    }

    private static void test_write_serialization_and_barrier () {
        SleepJob.reset_concurrency_metrics ();
        var queue = new JobQueue (2);
        var trace = new Gee.ArrayList<string> ();

        var w1 = new SleepJob ("w1", JobKind.WRITE, "repoA", 40, true, trace);
        var r1 = new SleepJob ("r1", JobKind.READ, "repoA", 30, true, trace);
        var w2 = new SleepJob ("w2", JobKind.WRITE, "repoA", 40, true, trace);
        var r_other = new SleepJob ("r_other", JobKind.READ, "repoB", 20, true, trace);

        queue.submit (w1);
        queue.submit (r1);
        queue.submit (w2);
        queue.submit (r_other);

        assert (WatchHelpers.wait_until (() => {
            return w1.state == JobState.COMPLETED &&
                   r1.state == JobState.COMPLETED &&
                   w2.state == JobState.COMPLETED &&
                   r_other.state == JobState.COMPLETED;
        }, 3000));

        assert (SleepJob.max_active_writes () == 1);
        int w1_end = trace.index_of ("end:w1");
        int r1_start = trace.index_of ("start:r1");
        int r1_end = trace.index_of ("end:r1");
        int w2_start = trace.index_of ("start:w2");
        assert (w1_end >= 0 && r1_start > w1_end);
        assert (r1_end >= 0 && w2_start > r1_end);
    }

    private static void test_bounded_parallel_reads () {
        SleepJob.reset_concurrency_metrics ();
        var queue = new JobQueue (2);
        var jobs = new Gee.ArrayList<SleepJob> ();
        for (int i = 0; i < 5; i++) {
            var j = new SleepJob ("r%d".printf (i), JobKind.READ, "repoP", 50);
            jobs.add (j);
            queue.submit (j);
        }

        assert (WatchHelpers.wait_until (() => {
            foreach (var j in jobs) {
                if (j.state != JobState.COMPLETED) return false;
            }
            return true;
        }, 3000));

        assert (SleepJob.max_active_reads () == 2);
    }

    private static void test_cancel_queued_and_running () {
        var queue = new JobQueue (1);
        var blocker = new SleepJob ("blocker", JobKind.WRITE, "repoC", 150);
        var queued_victim = new SleepJob ("queued", JobKind.WRITE, "repoC", 20);
        var running_victim = new SleepJob ("runner", JobKind.READ, "repoD", 500);

        queue.submit (blocker);
        queue.submit (queued_victim);
        queue.submit (running_victim);

        assert (WatchHelpers.wait_until (() => {
            return blocker.state == JobState.RUNNING && running_victim.state == JobState.RUNNING;
        }, 1000));

        queued_victim.cancel ();
        running_victim.cancel ();

        assert (WatchHelpers.wait_until (() => {
            return queued_victim.state == JobState.CANCELLED &&
                   running_victim.state == JobState.CANCELLED &&
                   blocker.state == JobState.COMPLETED;
        }, 2000));

        assert (queued_victim.started_count == 0);
        assert (blocker.finished_count == 1);
    }

    private static void test_job_center_history_and_failures () {
        var queue = new JobQueue (2);
        var center = new JobCenter (queue, 5);

        int fail_signals = 0;
        center.job_failed.connect ((job, err) => {
            fail_signals++;
            assert (err.message == "synthetic job failure");
        });

        var done_jobs = new Gee.ArrayList<Job> ();
        for (int i = 0; i < 8; i++) {
            var j = new SleepJob ("hist-%d".printf (i), JobKind.READ, "repoH", 5, true);
            if (i == 2) j.throw_error = true;
            done_jobs.add (j);
            center.submit (j);
        }

        assert (WatchHelpers.wait_until (() => {
            foreach (var j in done_jobs) {
                if (j.state == JobState.QUEUED || j.state == JobState.RUNNING) return false;
            }
            return true;
        }, 3000));

        assert (fail_signals == 1);
        assert (center.running.get_n_items () == 0);
        assert (center.history.get_n_items () == 5);
        assert (center.active_visible_count == 0);
    }

    private static void test_refresh_job_visibility_threshold () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/fast"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var queue = new JobQueue (2);
        var center = new JobCenter (queue);
        var session = new RepositorySession (info, fake, queue);

        var fast_job = new RefreshJob (session, RefreshScope.HEAD);
        assert (!fast_job.user_visible);
        center.submit (fast_job, session);
        assert (WatchHelpers.wait_until (() => fast_job.state == JobState.COMPLETED, 2000));
        assert (!fast_job.user_visible);

        fake.set_delay ("status", 1150);
        var slow_job = new RefreshJob (session, RefreshScope.STATUS);
        bool saw_visible = false;
        slow_job.notify["user-visible"].connect (() => {
            if (slow_job.user_visible) saw_visible = true;
        });
        center.submit (slow_job, session);
        assert (WatchHelpers.wait_until (() => slow_job.state == JobState.COMPLETED, 4000));
        assert (saw_visible);
        assert (center.active_visible_count == 0);
    }

    private static void test_network_lane_parallelism () {
        var fake = new FakeGitBackend ();
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            fake.open.begin (GLib.File.new_for_path ("/demo/net"), null, (o, r) => {
                try { info = fake.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });

        var queue = new JobQueue (2);
        var session = new RepositorySession (info, fake, queue);
        var order = new Gee.ArrayList<string> ();

        // Long NETWORK job (120 ms)
        var net1 = new SleepJob ("net1", JobKind.NETWORK, session.repo_key, 120);
        net1.refresh_after = RefreshScope.REFS;
        var net2 = new SleepJob ("net2", JobKind.NETWORK, session.repo_key, 10);
        var read1 = new SleepJob ("read1", JobKind.READ, session.repo_key, 10);
        var write1 = new SleepJob ("write1", JobKind.WRITE, session.repo_key, 10);

        net1.finished.connect (() => { order.add ("net1"); });
        net2.finished.connect (() => { order.add ("net2"); });
        read1.finished.connect (() => { order.add ("read1"); });
        write1.finished.connect (() => { order.add ("write1"); });

        queue.submit (net1, session);
        assert (WatchHelpers.wait_until (() => net1.state == JobState.RUNNING, 500));

        // Submit second NETWORK, a READ, and a WRITE while net1 is running.
        queue.submit (net2, session);
        queue.submit (read1, session);
        queue.submit (write1, session);

        // read1 and write1 finish BEFORE net1; net2 stays QUEUED until net1 finishes.
        assert (WatchHelpers.wait_until (() => {
            return read1.state == JobState.COMPLETED && write1.state == JobState.COMPLETED;
        }, 500));
        assert (net1.state == JobState.RUNNING);
        assert (net2.state == JobState.QUEUED);

        assert (WatchHelpers.wait_until (() => {
            return net1.state == JobState.COMPLETED && net2.state == JobState.COMPLETED;
        }, 2000));
        assert (order.index_of ("read1") < order.index_of ("net1"));
        assert (order.index_of ("write1") < order.index_of ("net1"));
        assert (order.index_of ("net1") < order.index_of ("net2"));
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/services/jobs/write_serialization_and_barrier", test_write_serialization_and_barrier);
        Test.add_func ("/services/jobs/bounded_parallel_reads", test_bounded_parallel_reads);
        Test.add_func ("/services/jobs/cancel_queued_and_running", test_cancel_queued_and_running);
        Test.add_func ("/services/jobs/job_center_history_and_failures", test_job_center_history_and_failures);
        Test.add_func ("/services/jobs/refresh_job_visibility_threshold", test_refresh_job_visibility_threshold);
        Test.add_func ("/services/jobs/network_lane_parallelism", test_network_lane_parallelism);
        return Test.run ();
    }
}
