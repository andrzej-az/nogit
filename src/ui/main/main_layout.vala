namespace NoGit.UI {

    public enum MainChromeKind {
        CLASSIC,
        STANDARD
    }

    /**
     * Static layout specification mapping each main window screen_id to its chrome kind,
     * element IDs, and initial mode page.
     */
    public class MainLayout : GLib.Object {
        public string screen_id { get; construct; }
        public MainChromeKind chrome { get; construct; }
        public string window_kind { get; construct; }
        public string? initial_mode_page { get; construct; }
        public string menubar_id { get; construct; }
        public string abort_btn_id { get; construct; }
        public string status_label_id { get; construct; }

        private MainLayout (
            string screen_id,
            MainChromeKind chrome,
            string window_kind,
            string? initial_mode_page
        ) {
            string prefix = (chrome == MainChromeKind.CLASSIC) ? "chrome" : "standard";
            Object (
                screen_id: screen_id,
                chrome: chrome,
                window_kind: window_kind,
                initial_mode_page: initial_mode_page,
                menubar_id: "%s_menubar".printf (prefix),
                abort_btn_id: "%s_abort_btn".printf (prefix),
                status_label_id: (chrome == MainChromeKind.CLASSIC)
                    ? "chrome_status_activity_label"
                    : "standard_status_label"
            );
        }

        public static MainLayout for_screen (string screen_id) throws GLib.Error {
            switch (screen_id) {
                case "log_window":
                    return new MainLayout ("log_window", MainChromeKind.CLASSIC, "log", null);
                case "working_tree_window":
                    return new MainLayout ("working_tree_window", MainChromeKind.CLASSIC, "wt", null);
                case "standard_history":
                    return new MainLayout ("standard_history", MainChromeKind.STANDARD, "standard", "page_history");
                case "standard_local_files":
                    return new MainLayout ("standard_local_files", MainChromeKind.STANDARD, "standard", "page_local_files");
                case "standard_agents":
                    return new MainLayout ("standard_agents", MainChromeKind.STANDARD, "standard", "page_agents");
                default:
                    throw new GLib.IOError.NOT_FOUND ("Unknown main window screen_id: '%s'", screen_id);
            }
        }
    }
}
