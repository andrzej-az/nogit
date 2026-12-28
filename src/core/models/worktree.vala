namespace NoGit.Core {

    /**
     * Metadata parsed from `git worktree list --porcelain -z`.
     */
    public class WorktreeInfo : GLib.Object {
        public GLib.File path { get; construct; }
        public Oid? head { get; private set; }
        public string? branch { get; construct; }
        public bool is_main { get; construct; }
        public bool is_bare { get; construct; }
        public bool is_detached { get; construct; }
        public bool is_locked { get; construct; }
        public string? lock_reason { get; construct; }
        public bool is_prunable { get; construct; }
        public string? prune_reason { get; construct; }
        /**
         * The worktree's admin name, the folder under `<common dir>/worktrees/`. Empty for the
         * main worktree, and when it could not be found.
         */
        public string admin_id { get; construct; default = ""; }

        public bool is_missing {
            get {
                return !path.query_exists ();
            }
        }

        public WorktreeInfo (
            GLib.File path,
            Oid? head = null,
            string? branch = null,
            bool is_main = false,
            bool is_bare = false,
            bool is_detached = false,
            bool is_locked = false,
            string? lock_reason = null,
            bool is_prunable = false,
            string? prune_reason = null,
            string admin_id = ""
        ) {
            Object (
                path: path,
                branch: branch,
                is_main: is_main,
                is_bare: is_bare,
                is_detached: is_detached,
                is_locked: is_locked,
                lock_reason: lock_reason,
                is_prunable: is_prunable,
                prune_reason: prune_reason,
                admin_id: admin_id
            );
            this.head = head;
        }
    }
}
