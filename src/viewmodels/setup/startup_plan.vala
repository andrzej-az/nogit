namespace NoGit.ViewModels {

    /** What NoGit shows when started without a repository path or an explicit screen. */
    public enum StartupAction {
        /** The first-run setup wizard. */
        WIZARD,
        /** Opens the last used repository in the main window style. */
        OPEN_LAST,
        /** The empty main window (no repository open): Open / Clone / Init from menus or switcher. */
        EMPTY_MAIN_WINDOW
    }

    /** Pure start-up decision (no I/O), so the rules can be tested without a window. */
    public class StartupPlan : GLib.Object {

        /**
         * The first run goes through the wizard. Afterwards the last repository opens; with none to
         * open, the empty main window shows.
         */
        public static StartupAction decide (bool first_run_completed, bool has_last_repository) {
            if (!first_run_completed) {
                return StartupAction.WIZARD;
            }
            return has_last_repository ? StartupAction.OPEN_LAST : StartupAction.EMPTY_MAIN_WINDOW;
        }
    }
}
