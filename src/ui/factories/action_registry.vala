using NoGit.Services;

namespace NoGit.UI {

    public delegate void ActionHandler (GLib.Variant? param);

    internal class ActionHandlerBox : GLib.Object {
        public ActionHandler handler;

        public ActionHandlerBox (owned ActionHandler handler) {
            this.handler = (owned) handler;
        }
    }

    /**
     * Registers actions on a group. Replaces the hand-written
     * `if (group.lookup_action (name) == null)` guard, the weak-reference setup and the
     * `bind_not_busy` call that every installer repeats.
     */
    public class ActionRegistry : GLib.Object {

        public static bool has (GLib.SimpleActionGroup group, string name) {
            return group.lookup_action (name) != null;
        }

        /**
         * Adds `name` to `group` unless it already exists (the existing guard's behavior).
         * Returns the new action, or null if it already existed.
         */
        public static GLib.SimpleAction? add_get (
            GLib.SimpleActionGroup group,
            string name,
            GLib.VariantType? param_type,
            owned ActionHandler handler,
            RepositoryOperations? busy_ops = null
        ) {
            if (!add_to_map (group, name, param_type, (owned) handler)) {
                return null;
            }
            var act = group.lookup_action (name) as GLib.SimpleAction;
            if (act != null && busy_ops != null) {
                ActionState.bind_not_busy (act, busy_ops);
            }
            return act;
        }

        /**
         * Adds `name` to `group` unless it already exists (the existing guard's behavior).
         * Returns true when the action was added.
         */
        public static bool add (
            GLib.SimpleActionGroup group,
            string name,
            GLib.VariantType? param_type,
            owned ActionHandler handler,
            RepositoryOperations? busy_ops = null
        ) {
            return add_get (group, name, param_type, (owned) handler, busy_ops) != null;
        }

        /**
         * Adds `name` to `group` unless it already exists, and binds its enabled state
         * to `vm`'s `property_name` (and optionally `ops` busy state).
         */
        public static bool add_bound (
            GLib.SimpleActionGroup group,
            string name,
            GLib.VariantType? param_type,
            owned ActionHandler handler,
            GLib.Object vm,
            string property_name,
            RepositoryOperations? ops = null
        ) {
            if (!add (group, name, param_type, (owned) handler, null)) {
                return false;
            }
            var act = group.lookup_action (name) as GLib.SimpleAction;
            if (act != null) {
                ActionState.bind_enabled (act, vm, property_name, ops);
            }
            return true;
        }

        /**
         * Adds a permanently disabled action `name` to `group` unless it already exists.
         */
        public static bool add_disabled (
            GLib.SimpleActionGroup group,
            string name,
            GLib.VariantType? param_type
        ) {
            if (group.lookup_action (name) != null) {
                return false;
            }
            var act = new GLib.SimpleAction (name, param_type);
            act.set_enabled (false);
            group.add_action (act);
            return true;
        }

        /**
         * Adds `name` to `map` (e.g. a `Gtk.Window`) unless it already exists.
         * Returns true when the action was added.
         */
        public static bool add_to_map (
            GLib.ActionMap map,
            string name,
            GLib.VariantType? param_type,
            owned ActionHandler handler
        ) {
            if (map.lookup_action (name) != null) {
                return false;
            }
            var act = new GLib.SimpleAction (name, param_type);
            var box = new ActionHandlerBox ((owned) handler);
            act.activate.connect ((param) => {
                box.handler (param);
            });
            map.add_action (act);
            return true;
        }
    }
}
