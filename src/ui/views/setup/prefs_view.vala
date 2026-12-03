using NoGit.Fixtures;

namespace NoGit.UI {

    /** Preferences window. */
    public class PrefsView : View {

        protected override void configure () {
            configure_prefs_window (builder, window);
        }

        internal static void configure_prefs_window (Gtk.Builder builder, Gtk.Window window) {
            Widgets.select_row (builder.get_object ("prefs_category_list") as Gtk.ListBox, 5);
            ViewHelpers.wire_close_button (builder, "prefs_cancel_btn", window);
            ViewHelpers.wire_close_button (builder, "prefs_ok_btn", window);
        }
    }
}
