using NoGit.UI;

namespace NoGit.App {

    /** Command line entry point: --list, --screen, --render-all. */
    public class Cli : GLib.Object {

        internal static void print_usage () {
            stdout.printf (_("Usage: nogit [PATH... | --list | --screen ID | --render-all OUT_DIR | --version | --help] [--demo] [--new-instance]\n\n"));
            stdout.printf (_("NoGit Dark Theme GTK 4 UI Suite\n\n"));
            stdout.printf (_("Options:\n"));
            stdout.printf (_("  --list                 List all NoGit screen IDs, then exit.\n"));
            stdout.printf (_("  PATH                   Open the repository at PATH in the main window chosen in the welcome wizard.\n"));
            stdout.printf (_("  --screen ID            Open a specific screen ID (default: the start-up flow: setup on first run, else the last repository or an empty main window).\n"));
            stdout.printf (_(""));
            stdout.printf (_("  --demo                 Use in-memory FakeGitBackend with sample data instead of git CLI.\n"));
            stdout.printf (_("  --new-instance         Run as a standalone process instead of forwarding to a running instance.\n"));
            stdout.printf (_("  --render-all OUT_DIR   Render all screens to PNG files inside OUT_DIR.\n"));
            stdout.printf (_("  -V, --version          Print version information and exit.\n"));
            stdout.printf (_("  -h, --help             Show this help message and exit.\n"));
        }

        internal static void print_screen_list () {
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                var spec = ScreenRegistry.SPECS.get (sid);
                if (spec != null) {
                    stdout.printf ("%-26s %s\n", sid, spec.title);
                }
            }
        }

        internal static int render_all_screens (string out_dir) {
            if (!Gtk.is_initialized ()) {
                Gtk.init ();
            }
            if (DirUtils.create_with_parents (out_dir, 0755) != 0) {
                stderr.printf ("nogit: failed to create output directory '%s'\n", out_dir);
                return 1;
            }

            var all_ids = new Gee.ArrayList<string> ();
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                all_ids.add (sid);
            }

            foreach (string sid in all_ids) {
                Gtk.Window? win = null;
                try {
                    win = Navigator.build_window (sid);
                    string out_path = Path.build_filename (out_dir, "%s.png".printf (sid));
                    Widgets.render_widget_to_png (win, out_path);
                    FileInfo info = File.new_for_path (out_path).query_info (
                        FileAttribute.STANDARD_SIZE,
                        FileQueryInfoFlags.NONE
                    );
                    stdout.printf ("%s: %s (%s bytes)\n", sid, out_path, info.get_size ().to_string ());
                } catch (GLib.Error e) {
                    stderr.printf ("nogit: failed to render '%s': %s\n", sid, e.message);
                    if (win != null) {
                        win.close ();
                    }
                    return 1;
                }
                win.close ();
            }
            return 0;
        }

#if WINDOWS
        /* win32_console.c: show command-line output in the console nogit.exe was started from. */
        [CCode (cname = "nogit_win32_attach_console")]
        private static extern void win32_attach_console ();
#endif

        public static int main_cli (string[] args) {
#if WINDOWS
            if (args.length > 1) {
                win32_attach_console ();
            }
#endif
            Intl.setlocale (LocaleCategory.ALL, "");
            string locale_dir = GLib.Environment.get_variable ("NOGIT_LOCALE_DIR") ?? NoGit.Core.InstallPaths.locale_dir ();
            Intl.bindtextdomain (NoGit.Core.GETTEXT_DOMAIN, locale_dir);
            Intl.bind_textdomain_codeset (NoGit.Core.GETTEXT_DOMAIN, "UTF-8");
            Intl.textdomain (NoGit.Core.GETTEXT_DOMAIN);

            bool do_list = false;
            bool demo_mode = false;
            bool new_instance = false;
            string? screen_arg = null;
            string? render_dir = null;
            var repo_args = new Gee.ArrayList<string> ();

            for (int i = 1; i < args.length; i++) {
                string arg = args[i];
                if (arg == "-h" || arg == "--help") {
                    print_usage ();
                    return 0;
                } else if (arg == "-V" || arg == "--version") {
                    stdout.printf ("NoGit %s\n", NoGit.Core.BuildConfig.version_display ());
                    return 0;
                } else if (arg == "--list") {
                    do_list = true;
                } else if (arg == "--demo") {
                    demo_mode = true;
                } else if (arg == "--new-instance") {
                    new_instance = true;
                } else if (arg == "--screen") {
                    if (i + 1 >= args.length) {
                        stderr.printf ("nogit: --screen requires an argument\n");
                        return 2;
                    }
                    screen_arg = args[++i];
                } else if (arg.has_prefix ("--screen=")) {
                    screen_arg = arg.substring ("--screen=".length);
                } else if (arg == "--render-all") {
                    if (i + 1 >= args.length) {
                        stderr.printf ("nogit: --render-all requires a directory argument\n");
                        return 2;
                    }
                    render_dir = args[++i];
                } else if (arg.has_prefix ("--render-all=")) {
                    render_dir = arg.substring ("--render-all=".length);
                } else if (!arg.has_prefix ("-")) {
                    repo_args.add (arg);
                } else {
                    stderr.printf ("nogit: unrecognized argument '%s'\n", arg);
                    return 2;
                }
            }

            int mode_count = (do_list ? 1 : 0) + ((screen_arg != null) ? 1 : 0)
                + ((render_dir != null) ? 1 : 0) + (repo_args.size > 0 ? 1 : 0);
            if (mode_count > 1) {
                stderr.printf ("nogit: a repository path, --list, --screen, and --render-all are mutually exclusive\n");
                return 2;
            }

            if (do_list) {
                print_screen_list ();
                return 0;
            }

            if (render_dir != null) {
                return render_all_screens (render_dir);
            }

            if (repo_args.size > 0) {
                var repo_app = new Application (null, demo_mode, null, new_instance || demo_mode);
                string[] run_args = new string[1 + repo_args.size];
                run_args[0] = args.length > 0 ? args[0] : "nogit";
                for (int j = 0; j < repo_args.size; j++) {
                    run_args[j + 1] = repo_args.get (j);
                }
                int repo_rc = repo_app.run (run_args);
                return (repo_app.launch_rc != 0) ? repo_app.launch_rc : repo_rc;
            }

            // No screen given: the start-up flow (setup on first run, else the last repository or an empty main window).
            if (screen_arg == null) {
                var flow_app = new Application (null, demo_mode, null, new_instance || demo_mode);
                int flow_rc = flow_app.run ({});
                return (flow_app.launch_rc != 0) ? flow_app.launch_rc : flow_rc;
            }

            string screen_id = screen_arg;
            if (!ScreenRegistry.has_screen (screen_id)) {
                var valid = new StringBuilder ();
                bool first = true;
                foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                    if (!first) {
                        valid.append (", ");
                    }
                    valid.append (sid);
                    first = false;
                }
                stderr.printf ("nogit: Unknown screen ID '%s'. Valid IDs: %s\n", screen_id, valid.str);
                return 2;
            }

            var app = new Application (screen_id, demo_mode, null, true);
            int app_rc = app.run ({});
            return (app.launch_rc != 0) ? app.launch_rc : app_rc;
        }
    }
}
