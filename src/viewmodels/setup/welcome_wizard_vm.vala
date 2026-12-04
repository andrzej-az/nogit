using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * First-run wizard: choose the main window style and the colour theme.
     * `finish` stores both, marks the first run as completed and emits finished ().
     */
    public class WelcomeWizardViewModel : ViewModel {
        public const string[] THEMES = { "dark", "light", "system" };

        public SettingsService settings { get; construct; }
        public MainWindowStyle style { get; set; }
        /** Index into THEMES (matches the theme drop-down). */
        public uint theme_index { get; set; }

        public signal void finished ();

        public WelcomeWizardViewModel (SettingsService settings) {
            Object (settings: settings);
        }

        construct {
            style = settings.main_window_style;
            theme_index = 0;
            for (uint i = 0; i < THEMES.length; i++) {
                if (THEMES[i] == settings.window_theme) {
                    theme_index = i;
                }
            }
            add_command ("finish").activate.connect (on_finish);
        }

        public void finish () {
            settings.main_window_style = style;
            settings.window_theme = THEMES[theme_index < THEMES.length ? theme_index : 0];
            settings.first_run_completed = true;
            finished ();
        }

        private void on_finish () {
            finish ();
        }
    }
}
