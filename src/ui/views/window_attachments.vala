namespace NoGit.UI {

    /**
     * Everything a view attaches to its window itself: signal handlers on the window, shortcut
     * controllers, window actions and window data. A window keeps its identity when it is
     * re-hosted for another repository (see View.detach / View.load_into), so these must be
     * removed first, or the old view's handlers and actions would stay alive on the new contents.
     *
     * Attach through the helpers below instead of calling the window directly; `clear ()` removes
     * all of them.
     */
    public class WindowAttachments : GLib.Object {
        private const string KEY = "nogit-window-attachments";

        private class HandlerRec : GLib.Object {
            public WeakObjectRef source;
            public ulong id;

            public HandlerRec (GLib.Object source, ulong id) {
                this.source = new WeakObjectRef (source);
                this.id = id;
            }
        }

        private WeakWindowRef win_ref;
        private Gee.ArrayList<HandlerRec> handlers = new Gee.ArrayList<HandlerRec> ();
        private Gee.ArrayList<WeakObjectRef> controllers = new Gee.ArrayList<WeakObjectRef> ();
        private Gee.ArrayList<string> actions = new Gee.ArrayList<string> ();
        private Gee.ArrayList<string> data_keys = new Gee.ArrayList<string> ();

        private WindowAttachments (Gtk.Window win) {
            win_ref = new WeakWindowRef (win);
        }

        /** The attachments of `win`, created on first use. */
        public static unowned WindowAttachments of (Gtk.Window win) {
            unowned WindowAttachments? existing = win.get_data<WindowAttachments> (KEY);
            if (existing == null) {
                win.set_data<WindowAttachments> (KEY, new WindowAttachments (win));
                existing = win.get_data<WindowAttachments> (KEY);
            }
            return existing;
        }

        /** Records a handler connected by a view to `source` (often the window itself). */
        public void track_handler (GLib.Object source, ulong handler_id) {
            handlers.add (new HandlerRec (source, handler_id));
        }

        public void track_controller (Gtk.ShortcutController controller) {
            controllers.add (new WeakObjectRef (controller));
        }

        /** Records a window action (`win.` namespace) added by a view. */
        public void track_action (string name) {
            actions.add (name);
        }

        /** Records window data set by a view; cleared to null on `clear ()`. */
        public void track_data (string key) {
            data_keys.add (key);
        }

        public int handler_count { get { return handlers.size; } }
        public int controller_count { get { return controllers.size; } }
        public int action_count { get { return actions.size; } }
        public int data_count { get { return data_keys.size; } }

        /** Removes everything recorded so far. Safe to call twice. */
        public void clear () {
            var win = win_ref.get_window ();
            foreach (var rec in handlers) {
                var src = rec.source.get_obj ();
                if (src != null && rec.id != 0) {
                    GLib.SignalHandler.disconnect (src, rec.id);
                }
            }
            handlers.clear ();
            foreach (var ref_c in controllers) {
                var c = ref_c.get_obj () as Gtk.ShortcutController;
                if (win != null && c != null) {
                    ((Gtk.Widget) win).remove_controller (c);
                }
            }
            controllers.clear ();
            var map = (win != null) ? win as GLib.ActionMap : null;
            foreach (string name in actions) {
                if (map != null) {
                    map.remove_action (name);
                }
            }
            actions.clear ();
            foreach (string key in data_keys) {
                if (win != null) {
                    win.set_data<GLib.Object?> (key, null);
                }
            }
            data_keys.clear ();
        }
    }
}
