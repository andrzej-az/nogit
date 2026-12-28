using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * First-run wizard (Steps 1–3):
     * - Step 1: verify git >= 2.38 and allow custom executable path.
     * - Step 2: choose main window style and colour theme.
     * - Step 3: configure global `user.name` / `user.email` if missing (explicit confirmation).
     */
    public class WelcomeWizardViewModel : ViewModel {
        public const string[] THEMES = { "dark", "light", "system" };

        public SettingsService settings { get; construct; }
        /** True when opened from Preferences: finishing does not open repository selection. */
        public bool revisit { get; construct; default = false; }
        /** True once the wizard has saved its choices (finish, skip or dismiss). */
        public bool completed { get; private set; default = false; }
        public int step_index { get; set; default = 1; }

        // Step 1: Git
        public string git_path { get; set; default = ""; }
        public string git_version_text { get; private set; default = ""; }
        public bool git_valid { get; private set; default = true; }
        public string? git_error { get; private set; default = null; }

        // Step 2: Window Style & Theme
        public MainWindowStyle style { get; set; }
        /** Index into THEMES (matches the theme drop-down). */
        public uint theme_index { get; set; }

        // Step 3: Global Identity
        public bool needs_identity_step { get; private set; default = false; }
        public string global_user_name { get; set; default = ""; }
        public string global_user_email { get; set; default = ""; }
        public bool save_global_identity { get; set; default = false; }

        public signal void finished ();

        public WelcomeWizardViewModel (SettingsService settings, bool revisit = false) {
            Object (settings: settings, revisit: revisit);
        }

        construct {
            git_version_text = _("Detected Git >= 2.38");
            git_path = settings.git_path;
            style = settings.main_window_style;
            theme_index = 0;
            for (uint i = 0; i < THEMES.length; i++) {
                if (THEMES[i] == settings.window_theme) {
                    theme_index = i;
                }
            }
            add_command ("finish").activate.connect (on_finish);
        }

        public async void probe_environment_async (AppServices services, GLib.Cancellable? c = null) {
            yield check_git_async (c);
            try {
                var cfg = yield services.backend.global_config (c);
                string gn = (cfg.get_string ("user.name") ?? "").strip ();
                string ge = (cfg.get_string ("user.email") ?? "").strip ();
                global_user_name = gn;
                global_user_email = ge;
                needs_identity_step = (gn == "" || ge == "");
            } catch (GLib.Error e) {
                needs_identity_step = true;
            }
        }

        public async bool check_git_async (GLib.Cancellable? c = null) {
            string bin = git_path.strip () != "" ? git_path.strip () : NoGit.Git.GitRunner.default_git_command ();
            try {
                var launcher = new GLib.SubprocessLauncher (
                    GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
                );
                launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
                var launch = NoGit.Git.GitLaunch.resolve (bin);
                launch.apply (launcher);
                var p = launcher.spawnv ({ launch.exe, "--version" });
                string? out_s = null;
                string? err_s = null;
                yield p.communicate_utf8_async (null, c, out out_s, out err_s);
                if (!p.get_successful ()) {
                    git_valid = false;
                    git_error = "Failed to execute '%s --version'".printf (bin);
                    git_version_text = git_error;
                    return false;
                }
                string raw = (out_s ?? "").strip ();
                var ver = GitVersion.parse (raw);
                if (ver == null || !ver.at_least (2, 38, 0)) {
                    git_valid = false;
                    git_error = "%s — Git 2.38 or later is required".printf (raw);
                    git_version_text = raw;
                    return false;
                }
                git_valid = true;
                git_error = null;
                git_version_text = "%s (%s)".printf (raw, bin);
                return true;
            } catch (GLib.Error e) {
                git_valid = false;
                git_error = "Git not found (%s)".printf (e.message);
                git_version_text = git_error;
                return false;
            }
        }

        public string identity_confirm_message () {
            return "Run git config --global user.name '%s' and user.email '%s'?".printf (
                global_user_name.strip (),
                global_user_email.strip ()
            );
        }

        public async bool write_global_identity_async (AppServices services, GLib.Cancellable? c = null) {
            string n = global_user_name.strip ();
            string em = global_user_email.strip ();
            try {
                if (n != "") {
                    yield services.set_global_config ("user.name", n, c);
                }
                if (em != "") {
                    yield services.set_global_config ("user.email", em, c);
                }
                return true;
            } catch (GLib.Error e) {
                git_error = e.message;
                return false;
            }
        }

        public void finish () {
            if (completed) {
                return;
            }
            save_choices ();
            finished ();
        }

        /**
         * Closing the wizard without finishing (close button, Escape) counts as done: the choices
         * shown are saved, but the global git identity is never written here.
         */
        public void dismiss () {
            if (completed) {
                return;
            }
            save_choices ();
        }

        private void save_choices () {
            // An executable that failed the check is never saved: the wizard would not come back to fix it.
            if (git_valid && git_path.strip () != "") {
                settings.git_path = git_path.strip ();
            }
            settings.main_window_style = style;
            settings.last_main_window = "";
            settings.window_theme = THEMES[theme_index < THEMES.length ? theme_index : 0];
            settings.first_run_completed = true;
            completed = true;
        }

        private void on_finish () {
            finish ();
        }
    }
}
