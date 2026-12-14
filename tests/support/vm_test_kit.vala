using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    public delegate bool LoopCondition ();

    public static void pump (int max_ms = 200) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) max_ms * 1000;
        while (GLib.get_monotonic_time () < deadline) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (5000);
        }
    }

    public static void pump_until (owned LoopCondition cond, uint timeout_ms = 3000) {
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        var ctx = GLib.MainContext.default ();
        uint tick_id = GLib.Timeout.add (20, () => GLib.Source.CONTINUE);
        while (!cond () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        GLib.Source.remove (tick_id);
    }

    public static AppServices demo_like_services () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new FakeGitBackend (), settings, null, 0, false, false);
        var orbital = services.registry.create_group ("Orbital Systems");
        var e1 = services.registry.add ("/demo/features-odyssey", "features-odyssey", orbital.id);
        services.registry.set_favorite (e1, true);
        services.registry.add ("/demo/odyssey", "odyssey", orbital.id);
        services.registry.add ("/demo/ground-control-ui", "ground-control-ui", null);
        return services;
    }

    public static RepositorySession open_demo_session (AppServices services) {
        RepositorySession? session = null;
        bool done = false;
        services.open_repository.begin (GLib.File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try {
                session = services.open_repository.end (r);
            } catch (GLib.Error e) {
                error (e.message);
            }
            done = true;
        });
        pump_until (() => done);
        bool loaded = false;
        session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
            session.refresh_now.end (r);
            loaded = true;
        });
        pump_until (() => loaded);
        return session;
    }

    public static RepositorySession open_fake_session (AppServices services, string path = "/demo/features-odyssey") {
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (path), null, (o, r) => {
            try {
                session = services.open_repository.end (r);
            } catch (GLib.Error e) {
                error (e.message);
            }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);
        return session;
    }

    public static WorkingFileRow? find_row (GLib.ListModel store, string path) {
        for (uint i = 0; i < store.get_n_items (); i++) {
            var r = (WorkingFileRow) store.get_object (i);
            if (r.path == path) {
                return r;
            }
        }
        return null;
    }
}
