using NoGit.UI;
using NoGit.Services;

namespace NoGit.App {

    /**
     * Opens screens by id: looks up the ScreenSpec, creates the matching View with a ViewContext,
     * loads it and returns the window.
     *
     * Services: the application sets `services` at startup. Without them (tests, --render-all,
     * a gallery started without an application) the navigator uses demo services over sample
     * data, so every screen still renders through its view model.
     */
    public class Navigator : GLib.Object, ScreenNavigator {
        private static Navigator? _default = null;

        /** The application's services; null until Application.startup sets them. */
        public AppServices? services { get; set; default = null; }

        private AppServices? _demo_services = null;
        private RepositorySession? _demo_session = null;

        private class OpenWindowRecord : GLib.Object {
            public GLib.WeakRef win_ref;
            public string canon_path;
            public string screen_id;

            public OpenWindowRecord (Gtk.Window w, string canon_path, string screen_id) {
                this.win_ref = GLib.WeakRef (w);
                this.canon_path = canon_path;
                this.screen_id = screen_id;
            }
        }

        private Gee.ArrayList<OpenWindowRecord> open_windows = new Gee.ArrayList<OpenWindowRecord> ();

        /** The shared navigator; also installed as View.default_navigator. */
        public static Navigator get_default () {
            if (_default == null) {
                _default = new Navigator ();
                View.default_navigator = _default;
            }
            return _default;
        }

        /** Demo services over sample data, created on first use and shared. */
        public AppServices demo_services () {
            if (_demo_services == null) {
                _demo_services = DemoServices.create ();
            }
            return _demo_services;
        }

        /**
         * The main sample repository's session, opened and loaded on first use. Uses a nested
         * main loop (only on the no-repository path; the fake backend answers within a few idle
         * iterations). The session stays open for the life of the process.
         */
        public RepositorySession demo_session_sync () {
            if (_demo_session != null && !_demo_session.closed) {
                return _demo_session;
            }
            var svc = demo_services ();
            var loop = new GLib.MainLoop (GLib.MainContext.ref_thread_default (), false);
            GLib.Error? failure = null;
            RepositorySession? opened = null;
            open_and_load.begin (svc, (o, res) => {
                try {
                    opened = open_and_load.end (res);
                } catch (GLib.Error e) {
                    failure = e;
                }
                loop.quit ();
            });
            loop.run ();
            if (opened == null) {
                error ("Demo repository failed to open: %s", failure != null ? failure.message : "unknown error");
            }
            _demo_session = opened;
            return _demo_session;
        }

        private static async RepositorySession open_and_load (AppServices svc) throws GLib.Error {
            var session = yield svc.open_repository (GLib.File.new_for_path (DemoServices.main_repository_path ()));
            yield session.refresh_now (RefreshScope.ALL);
            DemoServices.seed_demo_agent_sessions (svc, session);
            return session;
        }

        public AppServices current_services () {
            return services ?? demo_services ();
        }

        public bool demo_mode {
            get { return services == null || services == _demo_services; }
        }

        /** Builds the view (and its window) for screen_id; the window is not presented. */
        public View build (string screen_id, Gtk.Application? app = null, ViewContext? context = null) throws GLib.Error {
            var spec = ScreenRegistry.spec_for (screen_id);
            if (spec == null) {
                throw new GLib.IOError.NOT_FOUND ("Unknown NoGit screen_id: '%s'", screen_id);
            }
            Theme.ensure_resources ();
            Theme.ensure_applied ();

            var view = ScreenRegistry.create_view (screen_id);
            view.navigator = this;
            ViewContext? ctx = context;
            if ((ctx == null || ctx.session == null) && ScreenRegistry.needs_repository (screen_id)) {
                // A repository screen opened without a repository (tests, --render-all, the
                // gallery or another app-level window): show the demo repository.
                ctx = new ViewContext (demo_services (), demo_session_sync (), true);
            }
            view.context = ctx ?? new ViewContext (current_services (), null, demo_mode);
            if (view.context.demo && view.context.target == null && ScreenRegistry.is_file_tool (screen_id)) {
                // Demo tool windows (tests, --render-all) show the sample's modified file.
                view.context.target = (screen_id == "investigate")
                    ? new NoGit.ViewModels.FileTarget (DemoServices.TOOL_FILE_PATH, null, null, false, false, 11, 15)
                    : new NoGit.ViewModels.FileTarget (DemoServices.TOOL_FILE_PATH);
            }
            view.load (screen_id, spec, app);
            return view;
        }

        public Gtk.Window build_window_for (string screen_id,
                                            Gtk.Application? app,
                                            ViewContext? context = null) throws GLib.Error {
            var view = build (screen_id, app, context);
            return view.window;
        }

        /** Convenience for the CLI and tests. */
        public static Gtk.Window build_window (string screen_id, Gtk.Application? app = null) throws GLib.Error {
            return get_default ().build_window_for (screen_id, app);
        }

        public async Gtk.Window open_repository_window (string screen_id,
                                                        GLib.File repository,
                                                        Gtk.Application? app) throws GLib.Error {
            string canon = NoGit.Core.PathUtil.canonical_path (repository.get_path () ?? repository.get_uri ());
            var existing = find_open_window (canon, screen_id, app);
            if (existing != null) {
                existing.present ();
                return existing;
            }
            var win = yield open_repository (screen_id, repository, app);
            track_open_window (win, canon, screen_id);
            return win;
        }

        private Gtk.Window? find_open_window (string canon_path, string screen_id, Gtk.Application? app) {
            for (int i = open_windows.size - 1; i >= 0; i--) {
                var rec = open_windows.get (i);
                var w = rec.win_ref.get () as Gtk.Window;
                if (w == null) {
                    open_windows.remove_at (i);
                    continue;
                }
                if (!w.get_visible ()) {
                    continue;
                }
                if (app != null && w.get_application () != app) {
                    continue;
                }
                if (rec.canon_path == canon_path && rec.screen_id == screen_id) {
                    return w;
                }
            }
            return null;
        }

        private void track_open_window (Gtk.Window win, string canon_path, string screen_id) {
            open_windows.add (new OpenWindowRecord (win, canon_path, screen_id));
        }

        /**
         * Opens `repository` and builds `screen_id` for it. The window's context holds one session
         * reference, released when the window closes.
         */
        public async Gtk.Window open_repository (string screen_id,
                                                 GLib.File repository,
                                                 Gtk.Application? app,
                                                 GLib.Cancellable? cancellable = null) throws GLib.Error {
            var svc = current_services ();
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            int64 open_t0 = profiler.is_enabled () ? GLib.get_monotonic_time () : 0;
            var session = yield svc.open_repository (repository, cancellable);
            if (open_t0 != 0) {
                profiler.add_phase_us ("open_repo", GLib.get_monotonic_time () - open_t0);
            }
            var context = new ViewContext (svc, session, demo_mode, true);
            string effective_screen = screen_id;
            if ((session.info.is_bare || session.info.work_tree == null)
                && (screen_id == "working_tree_window" || screen_id.has_prefix ("standard_"))) {
                effective_screen = "log_window";
            }
            try {
                return build_window_for (effective_screen, app, context);
            } catch (GLib.Error e) {
                context.release ();
                throw e;
            }
        }
    }
}
