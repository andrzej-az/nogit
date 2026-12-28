using NoGit.Core;

namespace NoGit.Services {

    /**
     * The fixed worktree color palette and where a worktree's color is kept: the repository's
     * shared git config, as `nogit.worktree.<id>.color` (`<id>` is the admin name, `main` for
     * the main worktree). Names only; the UI maps each name to a theme token.
     */
    public class WorktreeColors : GLib.Object {
        public const string[] PALETTE = { "blue", "teal", "orange", "purple", "yellow", "pink", "green", "red" };
        public const string MAIN_COLOR = "blue";
        public const string MAIN_ID = "main";

        public static bool is_valid (string? name) {
            if (name == null) {
                return false;
            }
            foreach (unowned string p in PALETTE) {
                if (p == name) {
                    return true;
                }
            }
            return false;
        }

        /** The git config key for the worktree with admin name `admin_id` ("" = main worktree). */
        public static string config_key (string admin_id) {
            return "nogit.worktree.%s.color".printf (admin_id != "" ? admin_id : MAIN_ID);
        }

        /** The stored color for `admin_id`, or null when none (or not a palette name) is stored. */
        public static string? stored (ConfigSnapshot? config, string admin_id) {
            if (config == null) {
                return null;
            }
            string? v = config.get_string (config_key (admin_id));
            if (v == null) {
                return null;
            }
            string name = v.strip ().ascii_down ();
            return is_valid (name) ? name : null;
        }

        /** The first palette color not in `used`, skipping blue (the main worktree's); cycles when all are used. */
        public static string first_unused (Gee.Collection<string> used, int fallback_index = 0) {
            foreach (unowned string p in PALETTE) {
                if (p != MAIN_COLOR && !used.contains (p)) {
                    return p;
                }
            }
            int n = PALETTE.length - 1;
            return PALETTE[1 + (fallback_index.abs () % n)];
        }
    }
}
