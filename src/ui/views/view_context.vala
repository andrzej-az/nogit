using NoGit.Services;

namespace NoGit.UI {

    /**
     * What a view needs to build its view model: the app's services and, for repository
     * screens, the repository session. Set by the navigator before View.configure ().
     */
    public class ViewContext : GLib.Object {
        public AppServices services { get; construct; }
        public RepositorySession? session { get; construct; }
        /** Demo data (FakeGitBackend): tests, --render-all, --demo. */
        public bool demo { get; construct; }
        /**
         * True when this context owns one reference on `session` (taken by the navigator);
         * the view releases it when its window closes.
         */
        public bool holds_session_ref { get; construct; }
        /** The file a tool window opens for (Compare, Blame, Index Editor, scoped log). */
        public NoGit.ViewModels.FileTarget? target { get; set; }

        public ViewContext (AppServices services,
                            RepositorySession? session = null,
                            bool demo = false,
                            bool holds_session_ref = false) {
            Object (
                services: services,
                session: session,
                demo: demo,
                holds_session_ref: holds_session_ref
            );
        }

        /** Context for a window opened from this one: same session, with its own reference. */
        public ViewContext for_child (NoGit.ViewModels.FileTarget? child_target = null) {
            bool retained = session != null && services.sessions.retain (session);
            var child = new ViewContext (services, session, demo, retained);
            child.target = child_target;
            return child;
        }

        public void release () {
            if (holds_session_ref && session != null) {
                services.sessions.release (session);
            }
        }
    }
}
