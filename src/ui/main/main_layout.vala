namespace NoGit.UI {

    public enum MainChromeKind {
        CLASSIC,
        STANDARD
    }

    /**
     * Static layout specification mapping each main window screen_id to its chrome kind,
     * DockProfile, and initial mode page.
     */
    public class MainLayout : GLib.Object {
        public string screen_id { get; construct; }
        public MainChromeKind chrome { get; construct; }
        public string window_kind { get; construct; }
        public string? initial_mode_page { get; construct; }
        public bool show_log_toolbar_menu { get; construct; }

        private MainLayout (
            string screen_id,
            MainChromeKind chrome,
            string window_kind,
            string? initial_mode_page,
            bool show_log_toolbar_menu
        ) {
            Object (
                screen_id: screen_id,
                chrome: chrome,
                window_kind: window_kind,
                initial_mode_page: initial_mode_page,
                show_log_toolbar_menu: show_log_toolbar_menu
            );
        }

        public static MainLayout for_screen (string screen_id) {
            switch (screen_id) {
                case "log_window":
                    return new MainLayout ("log_window", MainChromeKind.CLASSIC, "log", null, false);
                case "working_tree_window":
                    return new MainLayout ("working_tree_window", MainChromeKind.CLASSIC, "wt", null, true);
                case "standard_local_files":
                    return new MainLayout ("standard_local_files", MainChromeKind.STANDARD, "standard", "page_local_files", false);
                case "standard_agents":
                    return new MainLayout ("standard_agents", MainChromeKind.STANDARD, "standard", "page_agents", false);
                default:
                    return new MainLayout ("standard_history", MainChromeKind.STANDARD, "standard", "page_history", false);
            }
        }
    }
}
