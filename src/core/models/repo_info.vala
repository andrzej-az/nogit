namespace NoGit.Core {

    public enum RepoState {
        CLEAN,
        MERGING,
        SQUASH_MERGING,
        REBASING,
        REBASE_INTERACTIVE,
        APPLYING_MAILBOX,
        CHERRY_PICKING,
        REVERTING,
        UNMERGED,
        BISECTING
    }

    public class HeadInfo : GLib.Object {
        public string? branch { get; construct; }
        public Oid? oid { get; private set; }
        public bool detached { get; construct; }
        public bool unborn { get; construct; }

        public HeadInfo (string? branch, Oid? oid, bool detached, bool unborn) {
            Object (branch: branch, detached: detached, unborn: unborn);
            this.oid = oid;
        }

        public bool equal_to (HeadInfo? other) {
            if (other == null) {
                return false;
            }
            return branch == other.branch
                && Oid.equal (oid, other.oid)
                && detached == other.detached
                && unborn == other.unborn;
        }
    }

    public class RepoInfo : GLib.Object {
        public GLib.File? work_tree { get; construct; }
        public GLib.File git_dir { get; construct; }
        public GLib.File common_dir { get; construct; }
        public bool is_bare { get; construct; }
        public string object_format { get; construct; }
        public bool is_worktree { get; construct; }
        public bool has_commit_graph { get; set; default = false; }
        /**
         * Work tree of the repository this one is a submodule of (the immediate parent), or null
         * for an ordinary repository. From `git rev-parse --show-superproject-working-tree`.
         */
        public GLib.File? superproject { get; set; default = null; }

        public bool is_submodule { get { return superproject != null; } }

        /**
         * For a linked worktree: the folder of the repository's main worktree (the folder that
         * holds the common .git; the common dir itself for a bare repository). Null otherwise.
         */
        public string? main_worktree_root {
            owned get {
                if (!is_worktree) {
                    return null;
                }
                if (common_dir.get_basename () == ".git") {
                    var parent = common_dir.get_parent ();
                    return parent != null ? parent.get_path () : null;
                }
                return common_dir.get_path ();
            }
        }

        public RepoInfo (
            GLib.File? work_tree,
            GLib.File git_dir,
            GLib.File common_dir,
            bool is_bare,
            string object_format,
            bool is_worktree,
            bool has_commit_graph = false
        ) {
            Object (
                work_tree: work_tree,
                git_dir: git_dir,
                common_dir: common_dir,
                is_bare: is_bare,
                object_format: object_format,
                is_worktree: is_worktree,
                has_commit_graph: has_commit_graph
            );
        }
    }
}
