using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * Base class for view models of one repository. Forwards the session's change signals to
     * virtual methods; subclasses override the ones they need. Handlers are methods (connected
     * with `this` unowned) and are disconnected in dispose_vm (), so a view model never keeps
     * itself or its session alive.
     */
    public abstract class RepositoryViewModel : ViewModel {
        public RepositorySession session { get; construct; }

        /** Display name of the repository (work-tree folder name, or git dir for bare repos). */
        public string repository_name {
            owned get {
                var root = session.info.work_tree ?? session.info.git_dir;
                return root.get_basename () ?? "";
            }
        }

        private bool connected = false;

        construct {
            session.head_changed.connect (on_head_changed_handler);
            session.refs_changed.connect (on_refs_changed_handler);
            session.status_changed.connect (on_status_changed_handler);
            session.state_changed.connect (on_state_changed_handler);
            session.operation_changed.connect (on_operation_changed_handler);
            session.stashes_changed.connect (on_stashes_changed_handler);
            session.config_changed.connect (on_config_changed_handler);
            session.refresh_failed.connect (on_refresh_failed_handler);
            connected = true;
        }

        public override void dispose_vm () {
            if (connected) {
                session.head_changed.disconnect (on_head_changed_handler);
                session.refs_changed.disconnect (on_refs_changed_handler);
                session.status_changed.disconnect (on_status_changed_handler);
                session.state_changed.disconnect (on_state_changed_handler);
                session.operation_changed.disconnect (on_operation_changed_handler);
                session.stashes_changed.disconnect (on_stashes_changed_handler);
                session.config_changed.disconnect (on_config_changed_handler);
                session.refresh_failed.disconnect (on_refresh_failed_handler);
                connected = false;
            }
            base.dispose_vm ();
        }

        /** Called once after construction with whatever the session already holds. */
        protected void sync_from_session () {
            if (session.head != null) on_head_changed ();
            if (session.refs != null) on_refs_changed ();
            if (session.status != null) on_status_changed ();
            if (session.stashes != null) on_stashes_changed ();
            if (session.config != null) on_config_changed ();
            on_state_changed ();
            on_operation_changed ();
        }

        protected virtual void on_head_changed () {}
        protected virtual void on_refs_changed () {}
        protected virtual void on_status_changed () {}
        protected virtual void on_state_changed () {}
        protected virtual void on_operation_changed () {}
        protected virtual void on_stashes_changed () {}
        protected virtual void on_config_changed () {}

        protected virtual void on_refresh_failed (GLib.Error error) {
            error_message = error.message;
        }

        private void on_head_changed_handler () { on_head_changed (); }
        private void on_refs_changed_handler () { on_refs_changed (); }
        private void on_status_changed_handler () { on_status_changed (); }
        private void on_state_changed_handler () { on_state_changed (); }
        private void on_operation_changed_handler () { on_operation_changed (); }
        private void on_stashes_changed_handler () { on_stashes_changed (); }
        private void on_config_changed_handler () { on_config_changed (); }
        private void on_refresh_failed_handler (GLib.Error error) { on_refresh_failed (error); }
    }
}
