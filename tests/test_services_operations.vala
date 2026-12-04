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

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/services/operations_busy_refresh_log_failure", test_services_operations_busy_refresh_log_and_failure);
        Test.add_func ("/services/session_freed_after_operations", test_session_freed_after_operations);

        return Test.run ();
    }
}
