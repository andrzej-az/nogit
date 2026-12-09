using NoGit.Services;

namespace NoGit.UI {

    /**
     * The start window (Stage 12): shown when no repository can be opened at startup, or when a
     * start-up open fails. It has the Repository menu and Open / Clone / Init buttons; those use the
     * app actions, so this view only shows the reason when there is one.
     */
    public class StartView : View {

        protected override void configure () {
        }

        /* Shows why the last repository could not be opened (or why an action failed). */
        public void show_error (GLib.Error err) {
            string? git_version = (context != null && context.services != null)
                ? context.services.cached_git_version : null;
            var pres = ErrorPresenter.describe (err, ErrorContext.REPO_OPEN, git_version);
            var title = builder.get_object ("start_error_title") as Gtk.Label;
            var message = builder.get_object ("start_error_message") as Gtk.Label;
            var box = builder.get_object ("start_error_box") as Gtk.Widget;
            if (title != null) {
                title.set_label (pres.title);
            }
            if (message != null) {
                message.set_label (pres.message);
            }
            if (box != null) {
                box.set_visible (true);
            }
        }
    }
}
