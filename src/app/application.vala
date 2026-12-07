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

        public Application (string? start_screen = null, bool demo_mode = false, string? repository_path = null) {
            Object (
                application_id: NoGit.Core.APP_ID,
                flags: GLib.ApplicationFlags.NON_UNIQUE,
                start_screen: start_screen,
                demo_mode: demo_mode,
                repository_path: repository_path
            );
        }

        protected override void startup () {
            base.startup ();
            var navigator = Navigator.get_default ();
            services = demo_mode ? navigator.demo_services () : new AppServices (new CliBackend ());
            navigator.services = services;
            services.credentials.set_prompt_handler (new AppPromptHandler (this));
            if (PerfMonitor.enabled_by_env ()) {
                perf = new PerfMonitor ();
                perf.start ();
            }

            Theme.ensure_resources ();
            try {
                Theme.ensure_applied ();
            } catch (GLib.Error e) {
                warning ("Theme setup failed: %s", e.message);
            }
            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (on_quit);
            add_action (quit_action);
            set_accels_for_action ("app.quit", { "<Control>q" });

            var init_action = new GLib.SimpleAction ("repo_init", null);
            init_action.activate.connect (() => {
                NoGit.UI.RepoSelectionView.open_init_from_app (get_active_window (), services);
            });
            add_action (init_action);

            var clone_action = new GLib.SimpleAction ("repo_clone", null);
            clone_action.activate.connect (() => {
                NoGit.UI.RepoSelectionView.open_clone_from_app (get_active_window (), services);
            });
            add_action (clone_action);
        }

        protected override void shutdown () {
            if (perf != null) {
                perf.stop ();
            }
            if (services != null) {
                services.shutdown ();
            }
            base.shutdown ();
        }

        /*
         * - a repository path: open it in the main window chosen in the welcome wizard;
         * - an explicit screen (--screen / --gallery): that screen;
         * - otherwise: the welcome wizard on first run, else repository selection.
         */
        protected override void activate () {
            if (repository_path != null) {
                hold ();
                open_repository_at_start.begin ();
                return;
            }
            string screen = start_screen ?? (services.settings.first_run_completed ? "repo_selection_view" : "welcome_wizard");
            try {
                Navigator.build_window (screen, this).present ();
            } catch (GLib.Error e) {
                stderr.printf ("nogit: failed to build screen '%s': %s\n", screen, e.message);
                launch_rc = 1;
                quit ();
            }
        }

        private async void open_repository_at_start () {
            string screen = services.settings.main_window_style.screen_id ();
            try {
                var win = yield Navigator.get_default ().open_repository (
                    screen, GLib.File.new_for_commandline_arg (repository_path), this
                );
                win.present ();
            } catch (GLib.Error e) {
                stderr.printf ("nogit: cannot open '%s': %s\n", repository_path, e.message);
                launch_rc = 2;
            }
            release ();
        }

        private void on_quit () {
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
                return v is NoGit.UI.CloneDialogView || v is NoGit.UI.RepoSelectionView
                    || v is NoGit.UI.WelcomeWizardView;
            }
        }
    }
}
