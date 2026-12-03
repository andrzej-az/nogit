using NoGit.UI;

namespace NoGit.App {

    /** Developer gallery (--gallery): one button per registered screen. */
    public class LauncherView : View {

        protected override void configure () {
            wire_buttons (builder, window);
        }

        /* Static: closures must not capture the view (see View). */
        private static void wire_buttons (Gtk.Builder builder, Gtk.Window window) {
            var status_lbl = builder.get_object ("launcher_status_label") as Gtk.Label;
            var status_ref = (status_lbl != null) ? new WeakObjectRef (status_lbl) : null;
            var win_ref = new WeakWindowRef (window);
            foreach (string target_sid in ScreenRegistry.SCREEN_ORDER) {
                var spec = ScreenRegistry.spec_for (target_sid);
                var btn = builder.get_object ("btn_open_%s".printf (target_sid)) as Gtk.Button;
                if (btn == null || spec == null) {
                    continue;
                }
                btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w == null) {
                        return;
                    }
                    var child = View.open_from (w, target_sid, false);
                    var lbl = (status_ref != null) ? (status_ref.get_obj () as Gtk.Label) : null;
                    if (child != null && lbl != null) {
                        lbl.set_text ("Opened %s".printf (spec.title));
                    }
                });
            }
        }
    }
}
