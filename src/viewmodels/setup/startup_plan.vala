namespace NoGit.ViewModels {

    /** What NoGit shows when started without a repository path or an explicit screen. */
    public enum StartupAction {
        /** The first-run setup wizard. */
        WIZARD,
        /** Opens the last used repository in the main window style. */
        OPEN_LAST,
        /** The start window (no repository): the Repository menu and Open / Clone / Init buttons. */
        START_WINDOW
    }

    /** Pure start-up decision (no I/O), so the rules can be tested without a window. */
    public class StartupPlan : GLib.Object {

        /**
         * The first run goes through the wizard. Afterwards the last repository opens; with none to
         * open, the start window shows.
         */
        public static StartupAction decide (bool first_run_completed, bool has_last_repository) {
            if (!first_run_completed) {
                return StartupAction.WIZARD;
            }
            return has_last_repository ? StartupAction.OPEN_LAST : StartupAction.START_WINDOW;
        }
    }
}
