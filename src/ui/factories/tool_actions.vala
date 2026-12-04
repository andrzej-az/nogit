using NoGit.ViewModels;

namespace NoGit.UI {

    /** The file selected in a window right now (null when none). */
    public delegate FileTarget? CurrentFileFunc ();

    /**
     * Registers the "repo" actions that open tool windows for the selected file: blame,
     * compare, index_editor, scoped_log. The Index Editor always works on the working tree, so a
     * commit's file opens it for the same path.
     */
    public class ToolActions : GLib.Object {
        private const string[] ACTIONS = { "blame", "compare", "index_editor", "scoped_log" };

        public static void install (Gtk.Window window, GLib.SimpleActionGroup group, owned CurrentFileFunc current) {
            var win_ref = new WeakWindowRef (window);
            var func_box = new FuncBox ((owned) current);
            foreach (unowned string name in ACTIONS) {
                if (group.lookup_action (name) != null) {
                    continue;
                }
                var act = new GLib.SimpleAction (name, null);
                string action_name = name;
                act.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        open (w, action_name, func_box.func ());
                    }
                });
                group.add_action (act);
            }
        }

        public static Gtk.Window? open (Gtk.Window from, string action_name, FileTarget? target) {
            switch (action_name) {
                case "blame":
                    return View.open_tool (from, "blame_window", target);
                case "compare":
                    return View.open_tool (from, "compare_editor", target);
                case "index_editor":
                    FileTarget? wt = (target != null && target.commit != null) ? new FileTarget (target.path) : target;
                    return View.open_tool (from, "index_editor", wt);
                case "scoped_log":
                    return View.open_tool (from, "scoped_git_log", target);
                default:
                    return null;
            }
        }

        private class FuncBox : GLib.Object {
            public CurrentFileFunc func;

            public FuncBox (owned CurrentFileFunc f) {
                func = (owned) f;
            }
        }
    }
}
