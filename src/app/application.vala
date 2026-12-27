using NoGit.UI;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGit.App {

    /**
     * The NoGit application. Applies theme and icons once at startup, owns app-level actions
     * ("app." prefix: quit, ...) and opens the start screen on activate.
     *
     * Repository commands live in each window's "repo" action group (see View.repo_actions),
     * not here, because several repositories can be open in several windows.
     */
    public class Application : Gtk.Application {
        /** Screen to open on activate; null runs the start-up flow (see activate). */
        public string? start_screen { get; construct; }
        /** Repository given on the command line; opened in the configured main window. */
        public string? repository_path { get; construct; }
        public bool demo_mode { get; construct; default = false; }
        public AppServices? services { get; private set; default = null; }
        private PerfMonitor? perf = null;

        /** Non-zero when the start screen failed to build. */
        public int launch_rc { get; private set; default = 0; }

        public Application (string? start_screen = null,
                            bool demo_mode = false,
                            string? repository_path = null,
                            bool new_instance = false) {
            var app_flags = GLib.ApplicationFlags.HANDLES_OPEN;
            if (new_instance) {
                app_flags |= GLib.ApplicationFlags.NON_UNIQUE;
            }
            unowned string? test_id = GLib.Environment.get_variable ("NOGIT_TEST_APP_ID");
            string app_id = (test_id != null && test_id != "") ? test_id : NoGit.Core.APP_ID;
            Object (
                application_id: app_id,
                flags: app_flags,
                start_screen: start_screen,
                demo_mode: demo_mode,
                repository_path: repository_path
            );
        }

        protected override void startup () {
            Theme.ensure_resources ();
            try {
                Theme.ensure_applied ();
            } catch (GLib.Error e) {
                warning ("Theme setup failed: %s", e.message);
            }
            base.startup ();
            var navigator = Navigator.get_default ();
            services = demo_mode ? navigator.demo_services () : new AppServices (new CliBackend ());
            navigator.services = services;
            Theme.bind_fonts (services.settings);
            services.credentials.set_prompt_handler (new AppPromptHandler (this));
            if (PerfMonitor.enabled_by_env ()) {
                perf = new PerfMonitor ();
                perf.start ();
            }
            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (on_quit);
            add_action (quit_action);

            var shortcuts_action = new GLib.SimpleAction ("shortcuts", null);
            shortcuts_action.activate.connect (() => {
                foreach (var w in get_windows ()) {
                    var existing = w as NoGit.UI.ShortcutsWindow;
                    if (existing != null) {
                        existing.present ();
                        return;
                    }
                }
                var sw = new NoGit.UI.ShortcutsWindow (get_active_window ());
                sw.set_application (this);
                sw.present ();
            });
            add_action (shortcuts_action);

            var about_action = new GLib.SimpleAction ("about", null);
            about_action.activate.connect (() => {
                var dlg = new Gtk.AboutDialog ();
                dlg.set_transient_for (get_active_window ());
                dlg.set_modal (true);
                dlg.set_program_name (NoGit.Core.APP_NAME);
                dlg.set_version (NoGit.Core.BuildConfig.version_display ());
                dlg.set_logo_icon_name (NoGit.Core.APP_ID);
                dlg.set_comments (_("Fast native GTK 4 Git client with commit graph, 3-way conflict solver, and AI coding agents."));
                dlg.set_website ("https://github.com/nogit-dev/nogit");
                dlg.set_license_type (Gtk.License.GPL_3_0);
                dlg.present ();
            });
            add_action (about_action);

            NoGit.UI.ShortcutRegistry.install_app_accels (this);

            // Repository menu entries: shared across all main windows (including empty mode).
            var init_action = new GLib.SimpleAction ("repo_init", null);
            init_action.activate.connect (() => {
                NoGit.UI.RepositoryActions.init_folder (window_for_repository_action (), services);
            });
            add_action (init_action);

            var open_action = new GLib.SimpleAction ("repo_open", null);
            open_action.activate.connect (() => {
                NoGit.UI.RepositoryActions.open_folder (window_for_repository_action (), services);
            });
            add_action (open_action);

            var clone_action = new GLib.SimpleAction ("repo_clone", null);
            clone_action.activate.connect (() => {
                NoGit.UI.RepositoryActions.clone (window_for_repository_action ());
            });
            add_action (clone_action);

            var add_group_action = new GLib.SimpleAction ("add_group", null);
            add_group_action.activate.connect (() => {
                NoGit.UI.RepositoryActions.add_group (window_for_repository_action (), services);
            });
            add_action (add_group_action);

            // After the setup wizard: the normal start-up path (last repository or empty main window).
            var startup_action = new GLib.SimpleAction ("startup", null);
            startup_action.activate.connect (() => {
                start_normally (null);
            });
            add_action (startup_action);

            var agent_action = new GLib.SimpleAction ("agent_window", null);
            agent_action.activate.connect (() => {
                open_or_focus_screen ("agent_window");
            });
            add_action (agent_action);

            var setup_action = new GLib.SimpleAction ("setup", null);
            setup_action.activate.connect (() => {
                open_setup_wizard ();
            });
            add_action (setup_action);

            var prefs_action = new GLib.SimpleAction ("preferences", null);
            prefs_action.activate.connect (() => {
                open_or_focus_screen ("prefs_window");
            });
            add_action (prefs_action);

            // Window → New Window: a second main window of the active window's type on its repository.
            var new_window_action = new GLib.SimpleAction ("new_window", null);
            new_window_action.activate.connect (() => {
                open_new_window_of_active_type ();
            });
            add_action (new_window_action);

            foreach (unowned string name_pair in new string[] {
                "open_standard:standard_history",
                "open_log:log_window",
                "open_wt:working_tree_window"
            }) {
                string[] parts = name_pair.split (":");
                string act_name = parts[0];
                string sid = parts[1];
                var act = new GLib.SimpleAction (act_name, null);
                act.activate.connect (() => {
                    open_or_focus_screen (sid);
                });
                add_action (act);
            }
        }

        public override void window_added (Gtk.Window win) {
            base.window_added (win);
            var app_ref = new WeakObjectRef (this);
            var win_ref = new WeakWindowRef (win);
            win.notify["is-active"].connect (() => {
                var self = app_ref.get_obj () as Application;
                var w = win_ref.get_window ();
                if (self != null && w != null && w.is_active) {
                    self.sync_bare_window_actions (w);
                }
            });
            if (win.is_active) {
                sync_bare_window_actions (win);
            }
            win.close_request.connect (() => {
                var self = app_ref.get_obj () as Application;
                var w = win_ref.get_window ();
                if (self == null || w == null || self.services == null) {
                    return false;
                }
                if (self.get_windows ().length () <= 1 && self.services.agents.active_sessions_count () > 0) {
                    confirm_stop_agents_and_quit.begin (w);
                    return true;
                }
                Navigator.get_default ().remember_main_window (w);
                return false;
            });
        }

        private void sync_bare_window_actions (Gtk.Window win) {
            var v = NoGit.UI.View.for_window (win);
            bool has_session = (v != null && v.context != null && v.context.session != null);
            bool bare = has_session
                && (v.context.session.info.is_bare || v.context.session.info.work_tree == null);
            var act_std = lookup_action ("open_standard") as GLib.SimpleAction;
            if (act_std != null) {
                act_std.set_enabled (!bare);
            }
            var act_wt = lookup_action ("open_wt") as GLib.SimpleAction;
            if (act_wt != null) {
                act_wt.set_enabled (!bare);
            }
            foreach (unowned string repo_only in new string[] { "new_window", "agent_window" }) {
                var act = lookup_action (repo_only) as GLib.SimpleAction;
                if (act != null) {
                    act.set_enabled (has_session);
                }
            }
        }

        /* The window a Repository menu action acts for: the active one, or any open window. */
        private Gtk.Window? window_for_repository_action () {
            return get_active_window () ?? ((get_windows () != null) ? get_windows ().data : null);
        }

        /** Runs the setup wizard again (Preferences → Run Setup Again…). Closing it only closes it. */
        public void open_setup_wizard () {
            try {
                var win = Navigator.build_window ("welcome_wizard_revisit", this);
                win.present ();
            } catch (GLib.Error e) {
                warning ("Unable to open setup wizard: %s", e.message);
            }
        }

        /** Window → New Window: opens another window of the active main window's type on its repository. */
        private void open_new_window_of_active_type () {
            var active = get_active_window ();
            var view = (active != null) ? NoGit.UI.View.for_window (active) : null;
            if (active == null || view == null || !Navigator.is_main_screen (view.screen_id)
                || view.context == null || view.context.session == null) {
                return;
            }
            NoGit.UI.View.open_from (active, view.screen_id, false, false);
        }

        private void open_or_focus_screen (string screen_id) {
            var active = get_active_window ();
            var active_view = (active != null) ? NoGit.UI.View.for_window (active) : null;
            var session = (active_view != null && active_view.context != null) ? active_view.context.session : null;
            // Any main window (even empty) changes its type in place; no second window opens.
            if (active_view != null && Navigator.is_main_screen (active_view.screen_id)
                && Navigator.is_main_screen (screen_id)) {
                NoGit.UI.RepositorySwitch.request_screen.begin (active, screen_id);
                return;
            }
            // Otherwise focus the window of that type for the same repository (any window when the
            // active one has no repository).
            foreach (var w in get_windows ()) {
                var v = NoGit.UI.View.for_window (w);
                if (v != null && v.screen_id == screen_id
                    && (session == null || (v.context != null && v.context.session == session))) {
                    w.present ();
                    return;
                }
            }
            if (active != null && screen_id != "prefs_window") {
                View.open_from (active, screen_id, false);
                return;
            }
            try {
                var win = Navigator.build_window (screen_id, this);
                win.present ();
            } catch (GLib.Error e) {
                warning ("Unable to open screen '%s': %s", screen_id, e.message);
            }
        }

        protected override void shutdown () {
            if (perf != null) {
                perf.stop ();
            }
            if (services != null) {
                // Quit closes no window first: remember the one in front.
                var active = get_active_window ();
                if (active != null) {
                    Navigator.get_default ().remember_main_window (active);
                }
                services.shutdown ();
                services.settings.sync ();
            }
            base.shutdown ();
        }

        /*
         * - a repository path: open it in the main window chosen in the welcome wizard;
         * - an explicit screen (--screen): that screen;
         * - otherwise: the welcome wizard on first run, else the last repository, else the empty main window.
         */
        protected override void activate () {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            var timing = profiler.is_enabled () ? profiler.begin_window () : null;
            if (repository_path != null) {
                hold ();
                open_repository_file.begin (GLib.File.new_for_commandline_arg (repository_path), timing);
                return;
            }
            if (start_screen == null && get_windows () != null) {
                var existing = get_active_window () ?? get_windows ().data;
                if (existing != null) {
                    existing.present ();
                    return;
                }
            }
            if (start_screen != null) {
                show_screen (start_screen, timing);
                return;
            }
            start_normally (timing);
        }

        /*
         * The start-up decision (StartupPlan): the setup wizard on first run, else the last
         * repository, else the empty main window.
         */
        private void start_normally (NoGit.Core.StartupWindowTiming? timing) {
            var last = services.registry.recent (1);
            var action = NoGit.ViewModels.StartupPlan.decide (
                services.settings.first_run_completed,
                last.size > 0
            );
            switch (action) {
                case NoGit.ViewModels.StartupAction.WIZARD:
                    show_screen ("welcome_wizard", timing);
                    break;
                case NoGit.ViewModels.StartupAction.OPEN_LAST:
                    open_last_repository.begin (last.get (0).path, timing);
                    break;
                default:
                    show_empty_main_window (null, timing);
                    break;
            }
        }

        private void show_screen (string screen, NoGit.Core.StartupWindowTiming? timing) {
            try {
                var win = Navigator.build_window (screen, this);
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                stderr.printf ("nogit: failed to build screen '%s': %s\n", screen, e.message);
                launch_rc = 1;
                if (get_windows () == null) {
                    quit ();
                }
            }
        }

        protected override void open (GLib.File[] files, string hint) {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            foreach (unowned GLib.File file in files) {
                var timing = profiler.is_enabled () ? profiler.begin_window () : null;
                hold ();
                open_repository_file.begin (file, timing);
            }
        }

        private async void open_repository_file (GLib.File file, NoGit.Core.StartupWindowTiming? timing = null) {
            string screen = services.settings.main_screen_id ();
            try {
                var win = yield Navigator.get_default ().open_repository (
                    screen, file, this
                );
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                string label = file.get_path () ?? file.get_uri ();
                stderr.printf ("nogit: cannot open '%s': %s\n", label, e.message);
                show_empty_main_window (e);
            }
            release ();
        }

        /*
         * Start-up with a last repository: it opens in the main window style. If it can't be opened,
         * an empty main window opens and an error dialog explains why.
         */
        private async void open_last_repository (string path, NoGit.Core.StartupWindowTiming? timing) {
            hold ();
            string screen = services.settings.main_screen_id ();
            try {
                var win = yield Navigator.get_default ().open_repository (
                    screen, GLib.File.new_for_path (path), this
                );
                View.track_first_frame (win, timing);
                win.present ();
            } catch (GLib.Error e) {
                show_empty_main_window (e);
            }
            release ();
        }

        /* An empty main window in the preferred style (reused when open), with an error dialog if given. */
        private void show_empty_main_window (
            GLib.Error? err,
            NoGit.Core.StartupWindowTiming? timing = null
        ) {
            Gtk.Window? win = null;
            foreach (var w in get_windows ()) {
                var v = NoGit.UI.View.for_window (w);
                if (v is NoGit.UI.MainWindowView && v.context != null && v.context.session == null) {
                    win = w;
                    break;
                }
            }
            if (win == null) {
                string screen = services.settings.main_screen_id ();
                try {
                    win = Navigator.get_default ().build_window_for (
                        screen, this, new NoGit.UI.ViewContext (services, null, false)
                    );
                    NoGit.UI.View.track_first_frame (win, timing);
                } catch (GLib.Error build_err) {
                    stderr.printf ("nogit: failed to build empty main window: %s\n", build_err.message);
                    launch_rc = 1;
                    return;
                }
            }
            win.present ();
            if (err != null) {
                NoGit.UI.ErrorPresenter.present_dialog (
                    win,
                    err,
                    NoGit.UI.ErrorContext.REPO_OPEN,
                    services.cached_git_version,
                    _("Open Repository")
                );
            }
        }

        private void on_quit () {
            if (services != null && services.agents.active_sessions_count () > 0) {
                confirm_stop_agents_and_quit.begin (get_active_window ());
                return;
            }
            quit ();
        }

        private async void confirm_stop_agents_and_quit (Gtk.Window? parent) {
            if (services == null) {
                quit ();
                return;
            }
            int active = services.agents.active_sessions_count ();
            if (active <= 0) {
                quit ();
                return;
            }
            bool ok = yield Confirm.ask (
                parent,
                _("Stop %d running agent session%s?").printf (active, active == 1 ? "" : "s"),
                _("Active agent subprocesses cannot run after NoGit exits."),
                _("Stop all & Quit"),
                _("Cancel")
            );
            if (!ok) {
                return;
            }
            hold ();
            yield services.agents.stop_all_async ();
            release ();
            quit ();
        }

        private class AppPromptHandler : GLib.Object, AskpassPromptHandler {
            private GLib.WeakRef app_ref;

            public AppPromptHandler (Application app) {
                app_ref = GLib.WeakRef (app);
            }

            public async CredentialAnswer? prompt (
                CredentialPromptInfo info,
                JobAuthContext ctx,
                GLib.Cancellable? cancellable
            ) {
                var parent = pick_prompt_parent (ctx.repo_key);
                return yield NoGit.UI.CredentialDialogView.ask (parent, info, ctx, cancellable);
            }

            private Gtk.Window? pick_prompt_parent (string? repo_key) {
                var self = app_ref.get () as Application;
                if (self == null) {
                    return null;
                }
                Gtk.Window? active = self.get_active_window ();
                if (repo_key != null && repo_key != "") {
                    if (window_matches_repo (active, repo_key)) {
                        return active;
                    }
                    foreach (var w in self.get_windows ()) {
                        if (window_matches_repo (w, repo_key)) {
                            return w;
                        }
                    }
                } else {
                    if (is_clone_or_setup_window (active)) {
                        return active;
                    }
                    foreach (var w in self.get_windows ()) {
                        if (is_clone_or_setup_window (w)) {
                            return w;
                        }
                    }
                }
                return active;
            }

            private static bool window_matches_repo (Gtk.Window? w, string repo_key) {
                var v = (w != null) ? NoGit.UI.View.for_window (w) : null;
                return v != null && v.context != null && v.context.session != null
                    && v.context.session.repo_key == repo_key;
            }

            private static bool is_clone_or_setup_window (Gtk.Window? w) {
                var v = (w != null) ? NoGit.UI.View.for_window (w) : null;
                return v is NoGit.UI.CloneDialogView
                    || v is NoGit.UI.WelcomeWizardView
                    || (v is NoGit.UI.MainWindowView && v.context != null && v.context.session == null);
            }
        }
    }
}
