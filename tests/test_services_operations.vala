using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGitTests {

    private static void test_services_operations_busy_refresh_log_and_failure () {
        var fake = new FakeGitBackend ();
        fake.set_delay ("refresh_index", 30);
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (session != null);

        // Wait for initial open refresh to settle.
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });

        fake.reset_counts ();
        var ops = session.operations;
        assert (ops != null);
        assert (!ops.busy);

        bool saw_busy = false;
        ops.notify["busy"].connect (() => {
            if (ops.busy) {
                saw_busy = true;
            }
        });

        OpOutcome? last_signal_outcome = null;
        int signal_count = 0;
        ops.operation_finished.connect ((outcome) => {
            last_signal_outcome = outcome;
            signal_count++;
        });

        OpOutcome? outcome = null;
        TestAsync.run ((done) => {
            ops.refresh_index.begin ((o, r) => {
                outcome = ops.refresh_index.end (r);
                done ();
            });
        });

        assert (saw_busy);
        assert (!ops.busy);
        assert (outcome != null && outcome.ok);
        assert (signal_count == 1);
        assert (last_signal_outcome == outcome);
        assert (fake.refresh_index_calls == 1);
        // RefreshScope.STATUS -> exactly one status read (no head/refs/stashes/config reads).
        assert (fake.status_calls == 1);
        assert (fake.head_calls == 0);
        assert (fake.refs_calls == 0);

        assert (ops.log.records.size == 1);
        var rec = ops.log.latest ();
        assert (rec != null && rec.title == "Refreshing index");
        assert (rec.outcome == OpOutcomeKind.OK);
        assert (Oid.equal (rec.head_before, fake.current_head.oid));
        assert (Oid.equal (rec.head_after, fake.current_head.oid));

        // Failure outcome
        fake.fail_next (new GitError.INDEX_LOCKED ("index.lock exists"), "refresh_index");
        OpOutcome? fail_outcome = null;
        TestAsync.run ((done) => {
            ops.refresh_index.begin ((o, r) => {
                fail_outcome = ops.refresh_index.end (r);
                done ();
            });
        });
        assert (fail_outcome != null && fail_outcome.failed);
        assert (fail_outcome.error is GitError.INDEX_LOCKED);
        assert (!ops.busy);
        assert (signal_count == 2);
        assert (ops.log.records.size == 2);
        assert (ops.log.latest ().outcome == OpOutcomeKind.FAILED);

        services.shutdown ();
    }

    /* Review fix: a session whose operations were used is freed after its last release. */
    private static void test_session_freed_after_operations () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path ("/demo/odyssey"), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var ops = session.operations;
        OpOutcome? outcome = null;
        TestAsync.run ((done) => {
            ops.refresh_index.begin ((o, r) => { outcome = ops.refresh_index.end (r); done (); });
        });
        assert (outcome.ok);
        var weak_session = GLib.WeakRef (session);
        services.sessions.release (session);
        session = null;
        var ctx = GLib.MainContext.default ();
        int64 end = GLib.get_monotonic_time () + 2000 * 1000;
        while (weak_session.get () != null && GLib.get_monotonic_time () < end) {
            ctx.iteration (false);
        }
        assert (weak_session.get () == null);
        // The operations object outlives it safely: a new call fails cleanly.
        OpOutcome? late = null;
        TestAsync.run ((done) => {
            ops.refresh_index.begin ((o, r) => { late = ops.refresh_index.end (r); done (); });
        });
        assert (late.failed && "closed" in late.error.message);
        services.shutdown ();
    }

    private class MockNetworkAvailability : GLib.Object, NetworkAvailability {
        private bool _avail = true;
        private bool _metered = false;
        public bool network_available { get { return _avail; } }
        public bool network_metered { get { return _metered; } }

        public void set_state (bool avail, bool metered) {
            _avail = avail;
            _metered = metered;
            network_changed ();
        }
    }

    private class CallbackBox : GLib.Object {
        public GLib.SourceFunc cb;
        public CallbackBox (owned GLib.SourceFunc cb) {
            this.cb = (owned) cb;
        }
    }

    private class ManualTimerFactory : GLib.Object, AutoFetchTimerFactory {
        public Gee.HashMap<uint, CallbackBox> callbacks = new Gee.HashMap<uint, CallbackBox> ();
        private uint next_id = 1;
        public uint last_interval_ms = 0;

        public uint schedule (uint interval_ms, owned GLib.SourceFunc callback) {
            last_interval_ms = interval_ms;
            uint id = next_id++;
            callbacks.set (id, new CallbackBox ((owned) callback));
            return id;
        }

        public void cancel (uint id) {
            callbacks.unset (id);
        }

        public void fire_all () {
            var ids = new Gee.ArrayList<uint> ();
            ids.add_all (callbacks.keys);
            foreach (uint id in ids) {
                var box = callbacks.get (id);
                if (box != null) {
                    box.cb ();
                }
            }
        }
    }

    private class CountingPromptHandler : GLib.Object, AskpassPromptHandler {
        public int calls = 0;
        public async CredentialAnswer? prompt (CredentialPromptInfo i, JobAuthContext c, GLib.Cancellable? can) {
            calls++;
            return null;
        }
    }

    private static void test_auto_fetch_service_and_auth_failure () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        settings.auto_fetch_minutes = 5;
        var services = new AppServices (fake, settings, null, 0, false, false);
        var prompt_counter = new CountingPromptHandler ();
        services.credentials.set_prompt_handler (prompt_counter);

        var net = new MockNetworkAvailability ();
        var timer = new ManualTimerFactory ();
        var auto = new AutoFetchService (settings, services.jobs, net, timer);

        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        assert (session.config != null);

        // No window open yet -> no timer scheduled
        assert (timer.callbacks.size == 0);
        auto.window_opened (session);
        assert (timer.callbacks.size == 1);
        assert (timer.last_interval_ms == 5 * 60 * 1000);

        // Offline -> skipped
        fake.reset_counts ();
        net.set_state (false, false);
        bool ran = true;
        TestAsync.run ((done) => {
            auto.trigger_now.begin (session, (o, r) => { ran = auto.trigger_now.end (r); done (); });
        });
        assert (!ran);

        // Metered -> skipped
        net.set_state (true, true);
        TestAsync.run ((done) => {
            auto.trigger_now.begin (session, (o, r) => { ran = auto.trigger_now.end (r); done (); });
        });
        assert (!ran);

        // Online & unmetered -> timer tick fetches non-interactively
        net.set_state (true, false);
        fake.primary_state.add_remote_commit ("origin", "main", "Upstream auto commit");
        timer.fire_all ();
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + 2000 * 1000;
        while ((fake.fetch_calls == 0 || session.operations.network_busy ||
                services.jobs.has_network_job (session.repo_key)) &&
               GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
        }
        assert (fake.fetch_calls == 1);
        assert (!session.operations.network_busy);
        assert (!services.jobs.has_network_job (session.repo_key));
        assert (prompt_counter.calls == 0);
        assert (session.background_note == null);

        // Auth failure in auto-fetch never prompts and sets background_note
        fake.primary_state.require_auth = true;
        TestAsync.run ((done) => {
            auto.trigger_now.begin (session, (o, r) => { ran = auto.trigger_now.end (r); done (); });
        });
        assert (!ran);
        assert (prompt_counter.calls == 0);
        assert (session.background_note != null && "authentication required" in session.background_note);

        // Next successful fetch clears background_note
        fake.primary_state.require_auth = false;
        TestAsync.run ((done) => {
            auto.trigger_now.begin (session, (o, r) => { ran = auto.trigger_now.end (r); done (); });
        });
        assert (ran);
        assert (session.background_note == null);

        // Closing window cancels timer
        auto.window_closed (session);
        assert (timer.callbacks.size == 0);
        auto.shutdown ();
        services.shutdown ();
    }

    private static void test_auto_fetch_cli_never_prompts_on_unreachable_ssh () {
        string? dir = null;
        try {
            dir = GLib.DirUtils.make_tmp ("nogit-autofetch-cli-XXXXXX");
            var dir_file = File.new_for_path (dir);
            var runner = new GitRunner ();
            // Initialize a real git repo pointing origin at an unreachable SSH endpoint.
            var init_opts = new RunOptions ();
            TestAsync.run ((done) => {
                runner.run.begin (dir_file, { "init", "-b", "main" }, init_opts, null, (o, r) => {
                    try {
                        var res = runner.run.end (r);
                        assert (res.exit_status == 0);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });
            TestAsync.run ((done) => {
                runner.run.begin (dir_file, { "remote", "add", "origin", "ssh://127.0.0.1:1/repo.git" },
                    init_opts, null, (o, r) => {
                        try {
                            var res = runner.run.end (r);
                            assert (res.exit_status == 0);
                            done ();
                        } catch (GLib.Error e) {
                            done (e);
                        }
                    });
            });

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            settings.auto_fetch_minutes = 5;
            var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
            var prompt_counter = new CountingPromptHandler ();
            services.credentials.set_prompt_handler (prompt_counter);
            var net = new MockNetworkAvailability ();
            var timer = new ManualTimerFactory ();
            var auto = new AutoFetchService (settings, services.jobs, net, timer);

            RepositorySession? session = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (dir_file, null, (o, r) => {
                    try {
                        session = services.open_repository.end (r);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });
            assert (session != null);
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            auto.window_opened (session);

            bool ok = true;
            TestAsync.run ((done) => {
                auto.trigger_now.begin (session, (o, r) => {
                    ok = auto.trigger_now.end (r);
                    done ();
                });
            });
            assert (!ok);
            assert (prompt_counter.calls == 0);
            assert (session.background_note != null && session.background_note.has_prefix ("Auto-fetch failed:"));

            auto.shutdown ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Unexpected error in auto-fetch CLI test: %s", e.message);
        } finally {
            if (dir != null) {
                remove_tree (dir);
            }
        }
    }

    private static void remove_tree (string path) {
        try {
            var d = GLib.Dir.open (path);
            string? name;
            while ((name = d.read_name ()) != null) {
                var child = GLib.Path.build_filename (path, name);
                if (GLib.FileUtils.test (child, GLib.FileTest.IS_DIR) &&
                    !GLib.FileUtils.test (child, GLib.FileTest.IS_SYMLINK)) {
                    remove_tree (child);
                } else {
                    GLib.FileUtils.unlink (child);
                }
            }
            GLib.DirUtils.remove (path);
        } catch (GLib.FileError e) {
        }
    }

    /* Stage 10 maintenance, recovery and submodule operations reach the fake backend (no silent no-ops). */
    private static void test_maintenance_ops_on_fake () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        var ops = session.operations;
        OpOutcome? last = null;
        TestAsync.run ((done) => { ops.write_commit_graph.begin ((o, r) => { last = ops.write_commit_graph.end (r); done (); }); });
        assert (last.ok);
        TestAsync.run ((done) => { ops.start_maintenance.begin ((o, r) => { last = ops.start_maintenance.end (r); done (); }); });
        assert (last.ok);
        TestAsync.run ((done) => { ops.rebuild_index.begin ((o, r) => { last = ops.rebuild_index.end (r); done (); }); });
        assert (last.ok);
        TestAsync.run ((done) => { ops.submodule_update.begin ("libB", true, true, (o, r) => { last = ops.submodule_update.end (r); done (); }); });
        assert (last.ok);
        TestAsync.run ((done) => { ops.submodule_sync.begin (null, true, (o, r) => { last = ops.submodule_sync.end (r); done (); }); });
        assert (last.ok);
        fake.untracked_cache_supported = false;
        bool uc = true;
        TestAsync.run ((done) => { ops.test_untracked_cache.begin ((o, r) => { uc = ops.test_untracked_cache.end (r); done (); }); });
        assert (!uc);
        string calls = string.joinv (",", fake.maintenance_calls.to_array ());
        assert (calls == "write_commit_graph,start_maintenance,rebuild_index,submodule_update:libB,submodule_sync:*,test_untracked_cache");
        services.shutdown ();
    }

    private static void test_stage9_submodule_fake_ops () {
        var fake = new FakeGitBackend ();
        fake.primary_state.seed_demo_submodules ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (session != null);
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        assert (session.submodules != null && session.submodules.size == 3);
        assert (session.submodules.get (0).children.size == 1); // total 4 submodules, 1 nested

        var ops = session.operations;
        OpOutcome? res = null;
        TestAsync.run ((done) => {
            ops.submodule_add.begin ("https://example.invalid/new.git", "libs/new", "main", true, true, (o, r) => {
                res = ops.submodule_add.end (r); done ();
            });
        });
        assert (res.ok && session.submodules.size == 4);

        TestAsync.run ((done) => {
            ops.submodule_set_branch.begin ("libs/new", "next", (o, r) => {
                res = ops.submodule_set_branch.end (r); done ();
            });
        });
        assert (res.ok);

        TestAsync.run ((done) => {
            var req = new SubmoduleUpdateRequest () {
                paths = { "vendor/sdk" },
                init = true,
                recursive = true,
                mode = SubmoduleUpdateMode.RECORDED,
                jobs = 4,
                interactive = true
            };
            ops.submodule_init_update.begin (req, (o, r) => {
                res = ops.submodule_init_update.end (r); done ();
            });
        });
        assert (res.ok);
        TestAsync.run ((done) => {
            ops.submodule_deinit.begin ("libs/new", false, (o, r) => {
                res = ops.submodule_deinit.end (r); done ();
            });
        });
        assert (res.ok);
        TestAsync.run ((done) => {
            ops.submodule_remove.begin ("libs/new", true, true, (o, r) => {
                res = ops.submodule_remove.end (r); done ();
            });
        });
        assert (res.ok && session.submodules.size == 3);
        TestAsync.run ((done) => {
            ops.resolve_submodule_conflict.begin ("libs/ui", session.submodules.get (1).recorded_oid, true, (o, r) => {
                res = ops.resolve_submodule_conflict.end (r); done ();
            });
        });
        assert (res.ok);
        string calls = string.joinv (",", fake.maintenance_calls.to_array ());
        assert ("submodule_add:libs/new" in calls);
        assert ("submodule_set_branch:libs/new" in calls);
        assert ("submodule_init_update:vendor/sdk" in calls);
        assert ("submodule_deinit:libs/new" in calls);
        assert ("submodule_remove:libs/new" in calls);
        assert ("resolve_submodule_conflict:libs/ui" in calls);
        services.shutdown ();
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/services/operations_busy_refresh_log_failure", test_services_operations_busy_refresh_log_and_failure);
        Test.add_func ("/services/session_freed_after_operations", test_session_freed_after_operations);
        Test.add_func ("/services/auto_fetch_and_auth_note", test_auto_fetch_service_and_auth_failure);
        Test.add_func ("/services/maintenance_ops_on_fake", test_maintenance_ops_on_fake);
        Test.add_func ("/services/auto_fetch_cli_never_prompts", test_auto_fetch_cli_never_prompts_on_unreachable_ssh);
        Test.add_func ("/services/stage9_submodule_fake_ops", test_stage9_submodule_fake_ops);

        return Test.run ();
    }
}
