using NoGit.UI;

namespace NoGit.App {

    /**
     * Opens screens by id: looks up the ScreenSpec, creates the matching View, loads it and
     * returns the window. Replaces the old static WindowLoader.build_screen switch.
     */
    public class Navigator : GLib.Object, ScreenNavigator {
        private static Navigator? _default = null;

        /** The shared navigator; also installed as View.default_navigator. */
        public static Navigator get_default () {
            if (_default == null) {
                _default = new Navigator ();
                View.default_navigator = _default;
            }
            return _default;
        }

        /** Builds the view (and its window) for screen_id; the window is not presented. */
        public View build (string screen_id, Gtk.Application? app = null) throws GLib.Error {
            var spec = ScreenRegistry.spec_for (screen_id);
            if (spec == null) {
                throw new GLib.IOError.NOT_FOUND ("Unknown NoGit screen_id: '%s'", screen_id);
            }
            Theme.ensure_resources ();
            Theme.ensure_applied ();

            var view = ScreenRegistry.create_view (screen_id);
            view.navigator = this;
            view.load (screen_id, spec, app);
            return view;
        }

        public Gtk.Window build_window_for (string screen_id, Gtk.Application? app) throws GLib.Error {
            var view = build (screen_id, app);
            return view.window;
        }

        /** Convenience for the CLI and tests. */
        public static Gtk.Window build_window (string screen_id, Gtk.Application? app = null) throws GLib.Error {
            return get_default ().build_window_for (screen_id, app);
        }
    }
}
