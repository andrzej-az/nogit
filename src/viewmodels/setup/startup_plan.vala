namespace NoGit.ViewModels {

    /** What NoGit shows when started without a repository path or an explicit screen. */
    public enum StartupAction {
        /** The first-run setup wizard. */
        WIZARD,
        /** The Select Repository window. */
        REPO_SELECTION,
        /** Opens the last used repository directly in the main window style. */
        OPEN_LAST
    }

    /** Pure start-up decision (no I/O), so the rules can be tested without a window. */
    public class StartupPlan : GLib.Object {

        /**
         * `first_run_completed` wins over everything. Otherwise the last repository opens directly
         * unless "Show on startup" is on, or there is no last repository to open.
         */
        public static StartupAction decide (bool first_run_completed,
                                            bool show_repo_selection_on_startup,
                                            bool has_last_repository) {
            if (!first_run_completed) {
                return StartupAction.WIZARD;
            }
            if (show_repo_selection_on_startup || !has_last_repository) {
                return StartupAction.REPO_SELECTION;
            }
            return StartupAction.OPEN_LAST;
        }
    }
}
