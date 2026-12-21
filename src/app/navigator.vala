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
            bool attached_demo = false;
            if (ctx == null && ScreenRegistry.needs_repository (screen_id)) {
                // A repository screen opened without a repository (tests, --render-all, the
                // gallery or another app-level window): show the demo repository.
                ctx = new ViewContext (demo_services (), demo_session_sync ());
                attached_demo = true;
            }
            view.context = ctx ?? new ViewContext (current_services ());
            if (attached_demo && view.context.target == null && ScreenRegistry.is_file_tool (screen_id)) {
                // Demo tool windows (tests, --render-all) show the sample's modified file.
                view.context.target = (screen_id == "investigate")
                    ? new NoGit.ViewModels.FileTarget (DemoServices.TOOL_FILE_PATH, null, null, false, false, 11, 15)
                    : new NoGit.ViewModels.FileTarget (DemoServices.TOOL_FILE_PATH);
            }
            var loaded = view.load (screen_id, spec, app);
            apply_tool_title (screen_id, spec, view.context, loaded);
            if (is_main_screen (screen_id) && services != null && view.context.services == services) {
                apply_main_window_state (loaded, services.settings);
            }
            return view;
        }

        /* Size and maximized state of the main window closed last (the demo services never get here). */
        private static void apply_main_window_state (Gtk.Window win, SettingsService settings) {
            if (settings.main_window_width > 0 && settings.main_window_height > 0) {
                win.set_default_size (settings.main_window_width, settings.main_window_height);
            }
            if (settings.main_window_maximized) {
                win.maximize ();
            }
        }

        /**
         * Records `window`'s type, size and maximized state when it shows a main screen, so the next
         * main window opens the same way. Called when a main window closes and when the app quits.
         */
        public void remember_main_window (Gtk.Window window) {
            var view = View.for_window (window);
            if (services == null || view == null || view.context == null
                || view.context.services != services || !is_main_screen (view.screen_id)) {
                return;
            }
            // The type the user chose: a bare repository shows Log but keeps the chosen type, and
            // Standard is remembered on the page it shows.
            string screen = window.get_data<string> ("nogit-preferred-screen") ?? view.screen_id;
            if (screen == view.screen_id && screen.has_prefix ("standard_")) {
                string? page = view.carried_mode_page ();
                screen = (page != null) ? (standard_screen_for_page (page) ?? screen) : screen;
            }
            var settings = services.settings;
            settings.last_main_window = screen;
            settings.main_window_maximized = window.maximized;
            if (!window.maximized && !window.fullscreened) {
                int w, h;
                window.get_default_size (out w, out h);
                if (w > 0 && h > 0) {
                    settings.main_window_width = w;
                    settings.main_window_height = h;
                }
            }
        }

        /*
         * File tool windows (Compare, Index Editor, Blame, Investigate) name the file and the
         * repository they show, so two of them from different repositories can be told apart:
         * "Blame — file.txt — odyssey". Other windows keep the registry title.
         */
        private static void apply_tool_title (string screen_id, ScreenSpec spec, ViewContext? ctx, Gtk.Window win) {
            // The scoped log sets its own title (Log / Reflog for a ref), so it is left alone.
            if (!ScreenRegistry.is_file_tool (screen_id) || screen_id == "scoped_git_log"
                || ctx == null || ctx.target == null || ctx.session == null) {
                return;
            }
            var root = ctx.session.info.work_tree ?? ctx.session.info.git_dir;
            string repo = GLib.Path.get_basename (root.get_path () ?? "");
            string tool = spec.title.split (" — ")[0];
            string file = GLib.Path.get_basename (ctx.target.path);
            /* TRANSLATORS: window title of a file tool: tool name, file name, repository name. */
            win.set_title (_("%s — %s — %s").printf (tool, file, repo));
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
            var context = new ViewContext (svc, session, true);
            string effective_screen = screen_id;
            if ((session.info.is_bare || session.info.work_tree == null)
                && (screen_id == "working_tree_window" || screen_id.has_prefix ("standard_"))) {
                effective_screen = "log_window";
            }
            try {
                var win = build_window_for (effective_screen, app, context);
                // The screen the user chose; a switch to a bare repository shows Log, and a later
                // switch back returns to this one.
                win.set_data<string> ("nogit-preferred-screen", screen_id);
                return win;
            } catch (GLib.Error e) {
                context.release ();
                throw e;
            }
        }

        /**
         * Test seam: the next switch_repository fails while loading the new view, after the old
         * view was detached, so the rollback path can be exercised. Reset by the switch itself.
         */
        public static bool test_fail_next_load = false;

        private const string SWITCH_GENERATION_KEY = "nogit-switch-generation";

        public static bool is_main_screen (string screen_id) {
            return screen_id == "log_window" || screen_id == "working_tree_window"
                || screen_id.has_prefix ("standard_");
        }

        public async void switch_repository (Gtk.Window window,
                                             GLib.File repository,
                                             Gtk.Application? app) throws GLib.Error {
            var old_view = View.for_window (window);
            if (old_view == null || old_view.context == null || !is_main_screen (old_view.screen_id)) {
                throw new GLib.IOError.INVALID_ARGUMENT ("This window does not show a repository");
            }
            foreach (var other in Gtk.Window.list_toplevels ()) {
                if (other != window && other.transient_for == window && other.modal) {
                    throw new GLib.IOError.BUSY ("A dialog is open on this window");
                }
            }

            var svc = current_services ();
            var old_session = old_view.context.session;
            // Each call takes a new generation; a call whose open finishes after a newer switch
            // (or after the window was closed) must not show its repository.
            int generation = window.get_data<int> (SWITCH_GENERATION_KEY) + 1;
            window.set_data<int> (SWITCH_GENERATION_KEY, generation);
            var session = yield svc.open_repository (repository);
            if (window.get_data<int> (SWITCH_GENERATION_KEY) != generation
                || View.for_window (window) != old_view) {
                // Superseded, or the window closed (its view was detached): release and keep what is shown.
                svc.sessions.release (session);
                return;
            }
            if (old_session != null && session == old_session) {
                // Same repository: drop the reference just taken and keep the window as it is.
                svc.sessions.release (session);
                return;
            }

            string preferred = window.get_data<string> ("nogit-preferred-screen") ?? old_view.screen_id;
            string target_screen = preferred;
            if ((session.info.is_bare || session.info.work_tree == null)
                && (preferred == "working_tree_window" || preferred.has_prefix ("standard_"))) {
                target_screen = "log_window";
            }
            string old_screen = old_view.screen_id;
            string? carried_page = old_view.carried_mode_page ();
            string? carried_filter = old_view.carried_repos_filter ();
            GLib.File? old_file = null;
            if (old_session != null) {
                var old_root = old_session.info.work_tree ?? old_session.info.git_dir;
                old_file = GLib.File.new_for_path (old_root.get_path ());
            }
            string new_path = repository.get_path () ?? repository.get_uri ();

            var context = new ViewContext (svc, session, true);
            var new_view = ScreenRegistry.create_view (target_screen);
            new_view.navigator = this;
            new_view.context = context;

            // The new session is open before the old view lets go of its own reference.
            View.detach (window);
            try {
                if (test_fail_next_load) {
                    test_fail_next_load = false;
                    throw new GLib.IOError.FAILED ("scripted load failure");
                }
                new_view.load_into (window, target_screen, ScreenRegistry.spec_for (target_screen));
            } catch (GLib.Error e) {
                context.release ();
                try {
                    if (old_file != null) {
                        yield restore_screen (window, old_screen, old_file, svc, app);
                    } else {
                        restore_empty_screen (window, old_screen, svc);
                    }
                } catch (GLib.Error restore_err) {
                    warning ("Could not restore the previous repository: %s", restore_err.message);
                    window.close ();
                }
                throw e;
            }

            if (carried_page != null) {
                new_view.restore_mode_page (carried_page);
            }
            if (carried_filter != null) {
                new_view.restore_repos_filter (carried_filter);
            }
            window.set_data<string> ("nogit-preferred-screen", preferred);
            foreach (var rec in open_windows) {
                var w = rec.win_ref.get () as Gtk.Window;
                if (w == window) {
                    rec.canon_path = NoGit.Core.PathUtil.canonical_path (new_path);
                    rec.screen_id = target_screen;
                }
            }
        }

        /** The Standard screen that shows `page` (its stack page name), or null. */
        public static string? standard_screen_for_page (string page) {
            switch (page) {
                case "page_history": return "standard_history";
                case "page_local_files": return "standard_local_files";
                case "page_agents": return "standard_agents";
                default: return null;
            }
        }

        private const string MODE_PAGE_KEY = "nogit-mode-page";
        private const string REPOS_FILTER_KEY = "nogit-repos-filter";

        /** The screen a session shows for `screen_id`: a bare repository has no work tree, so Log. */
        public static string screen_for_session (RepositorySession session, string screen_id) {
            if ((session.info.is_bare || session.info.work_tree == null)
                && (screen_id == "working_tree_window" || screen_id.has_prefix ("standard_"))) {
                return "log_window";
            }
            return screen_id;
        }

        /**
         * Shows `screen_id` (Standard, Log or Working Tree) in `window`, for the repository
         * it already shows. The session is not reopened: the new view takes its own reference before
         * the old view releases its one. Carried state: the Standard mode page and the repositories
         * filter, kept on the window while a view that has no such control is shown.
         */
        public void switch_screen (Gtk.Window window, string screen_id) throws GLib.Error {
            var old_view = View.for_window (window);
            if (old_view == null || old_view.context == null
                || !is_main_screen (old_view.screen_id) || !is_main_screen (screen_id)) {
                throw new GLib.IOError.INVALID_ARGUMENT ("This window does not show a main screen");
            }
            foreach (var other in Gtk.Window.list_toplevels ()) {
                if (other != window && other.transient_for == window && other.modal) {
                    throw new GLib.IOError.BUSY ("A dialog is open on this window");
                }
            }

            var session = old_view.context.session;
            var svc = old_view.context.services;
            string target = (session != null) ? screen_for_session (session, screen_id) : screen_id;
            if (old_view.screen_id == target) {
                return;
            }

            // Carried state. Entering Standard from another type returns to the page the user left
            // (and the screen that names it, so the title matches); moving between two Standard
            // screens selects the page the target screen names.
            bool from_standard = old_view.screen_id.has_prefix ("standard_");
            string? page = old_view.carried_mode_page () ?? window.get_data<string> (MODE_PAGE_KEY);
            string? filter = old_view.carried_repos_filter () ?? window.get_data<string> (REPOS_FILTER_KEY);
            if (from_standard && target.has_prefix ("standard_")) {
                page = ScreenRegistry.spec_for (target).mode_page;
            } else if (!from_standard && target.has_prefix ("standard_") && page != null) {
                target = standard_screen_for_page (page) ?? target;
            }
            string old_screen = old_view.screen_id;

            // Two references are taken before the old view lets go when a session is open: one for
            // the new view, one for a rollback if the new screen fails to load.
            var context = (session != null)
                ? new ViewContext (svc, session, svc.sessions.retain (session))
                : new ViewContext (svc, null, false);
            var rollback = (session != null)
                ? new ViewContext (svc, session, svc.sessions.retain (session))
                : new ViewContext (svc, null, false);
            var new_view = ScreenRegistry.create_view (target);
            new_view.navigator = this;
            new_view.context = context;

            View.detach (window);
            try {
                if (test_fail_next_load) {
                    test_fail_next_load = false;
                    throw new GLib.IOError.FAILED ("scripted load failure");
                }
                new_view.load_into (window, target, ScreenRegistry.spec_for (target));
            } catch (GLib.Error e) {
                context.release ();
                var old_again = ScreenRegistry.create_view (old_screen);
                old_again.navigator = this;
                old_again.context = rollback;
                try {
                    old_again.load_into (window, old_screen, ScreenRegistry.spec_for (old_screen));
                } catch (GLib.Error restore_err) {
                    rollback.release ();
                    warning ("Could not restore the previous window type: %s", restore_err.message);
                    window.close ();
                }
                throw e;
            }
            rollback.release ();

            if (page != null) {
                new_view.restore_mode_page (page);
                window.set_data<string> (MODE_PAGE_KEY, page);
            }
            if (filter != null) {
                new_view.restore_repos_filter (filter);
                window.set_data<string> (REPOS_FILTER_KEY, filter);
            }
            window.set_data<string> ("nogit-preferred-screen", screen_id);
            foreach (var rec in open_windows) {
                var w = rec.win_ref.get () as Gtk.Window;
                if (w == window) {
                    rec.screen_id = target;
                }
            }
        }

        /* Re-opens `file` in `window` with `screen_id` after a failed switch. */
        private async void restore_screen (Gtk.Window window, string screen_id, GLib.File file,
                                           AppServices svc, Gtk.Application? app) throws GLib.Error {
            var session = yield svc.open_repository (file);
            var context = new ViewContext (svc, session, true);
            var view = ScreenRegistry.create_view (screen_id);
            view.navigator = this;
            view.context = context;
            try {
                view.load_into (window, screen_id, ScreenRegistry.spec_for (screen_id));
            } catch (GLib.Error e) {
                context.release ();
                throw e;
            }
        }

        private void restore_empty_screen (Gtk.Window window, string screen_id, AppServices svc) throws GLib.Error {
            var context = new ViewContext (svc, null, false);
            var view = ScreenRegistry.create_view (screen_id);
            view.navigator = this;
            view.context = context;
            try {
                view.load_into (window, screen_id, ScreenRegistry.spec_for (screen_id));
            } catch (GLib.Error e) {
                context.release ();
                throw e;
            }
        }
    }
}
