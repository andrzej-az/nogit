namespace NoGit.ViewModels {

    /**
     * Base class of all view models. View models expose state as GObject properties and
     * GLib.ListModels, and commands as actions in `actions`. They never reference GTK.
     *
     * Ownership: the View owns its view model. Handlers a view model connects to its own
     * actions or items must be methods (Vala passes `this` unowned), never lambdas capturing
     * `this`, so the view model does not keep itself alive.
     */
    public abstract class ViewModel : GLib.Object {
        public bool busy { get; protected set; default = false; }
        public string? error_message { get; protected set; }
        public GLib.SimpleActionGroup actions { get; private set; }

        /** Cancelled by dispose_vm(); pass it to every async operation started by the view model. */
        protected GLib.Cancellable lifetime { get; private set; }

        construct {
            actions = new GLib.SimpleActionGroup ();
            lifetime = new GLib.Cancellable ();
        }

        /** Called by the view when its window closes. */
        public virtual void dispose_vm () {
            lifetime.cancel ();
        }

        /** Lets the view report a failure of something it did for this view model (e.g. opening a window). */
        public void report_error (string message) {
            error_message = message;
        }

        protected GLib.SimpleAction add_command (string name, GLib.VariantType? parameter_type = null) {
            var action = new GLib.SimpleAction (name, parameter_type);
            actions.add_action (action);
            return action;
        }
    }
}
