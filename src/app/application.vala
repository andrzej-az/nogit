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
        /** Screen opened when no --screen/--gallery is given (Stage 4 replaces this with the startup flow). */
        public const string DEFAULT_SCREEN = "standard_history";

        public string start_screen { get; construct; }
        public bool demo_mode { get; construct; default = false; }
        public AppServices? services { get; private set; default = null; }

        /** Non-zero when the start screen failed to build. */
        public int launch_rc { get; private set; default = 0; }

        public Application (string start_screen = DEFAULT_SCREEN, bool demo_mode = false) {
            Object (
                application_id: NoGit.Core.APP_ID,
                flags: GLib.ApplicationFlags.NON_UNIQUE,
                start_screen: start_screen,
                demo_mode: demo_mode
            );
        }

        protected override void startup () {
            base.startup ();
            GitBackend raw = demo_mode
                ? (GitBackend) new FakeGitBackend ()
                : (GitBackend) new CliBackend ();
            services = new AppServices (raw);

            Theme.ensure_resources ();
            try {
                Theme.ensure_applied ();
            } catch (GLib.Error e) {
                warning ("Theme setup failed: %s", e.message);
            }
            Navigator.get_default ();

            var quit_action = new GLib.SimpleAction ("quit", null);
            quit_action.activate.connect (on_quit);
            add_action (quit_action);
            set_accels_for_action ("app.quit", { "<Control>q" });
        }

        protected override void shutdown () {
            if (services != null) {
                services.shutdown ();
            }
            base.shutdown ();
        }

        protected override void activate () {
            try {
                Navigator.build_window (start_screen, this).present ();
            } catch (GLib.Error e) {
                stderr.printf ("nogit: failed to build screen '%s': %s\n", start_screen, e.message);
                launch_rc = 1;
                quit ();
            }
        }

        private void on_quit () {
            quit ();
        }
    }
}
