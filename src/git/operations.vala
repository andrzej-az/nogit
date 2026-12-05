using NoGit.Core;

namespace NoGit.Git {

    public enum OpStatus {
        OK,
        NOTHING_TO_DO,
        CONFLICTS
    }

    public enum ResetMode {
        SOFT,
        MIXED,
        HARD
    }

    public enum ApplyTarget {
        INDEX,
        WORKTREE
    }

    /**
     * Parameters for a local commit operation.
     */
    public class CommitRequest : GLib.Object {
        public string message { get; set; default = ""; }
        public bool amend { get; set; default = false; }
        public bool sign_off { get; set; default = false; }
        public bool no_verify { get; set; default = false; }
        public string? author { get; set; default = null; }
        /**
         * Commit the working-tree content of exactly these paths (`git commit --only`), whatever
         * is staged; untracked ones are added first. With `amend` an empty list amends the
         * message only (nothing from the index).
         */
        public Gee.List<string>? only_paths { get; set; default = null; }
        /**
         * Commit the *staged* content of exactly these paths; other staged changes stay staged.
         * (`--only` would take the working-tree content instead.)
         */
        public Gee.List<string>? index_paths { get; set; default = null; }
    }

    /**
     * What to switch to: a local branch, a remote branch (creates a tracking branch),
     * or a commit (detached HEAD).
     */
    public class SwitchTarget : GLib.Object {
        public string? local_branch { get; construct; }
        public string? remote_branch { get; construct; }
        public string? new_local_name { get; construct; }
        public Oid? commit { get; private set; }

        public SwitchTarget.local (string branch) {
            Object (local_branch: branch);
        }

        public SwitchTarget.remote (string remote_branch, string? new_local_name = null) {
            Object (remote_branch: remote_branch, new_local_name: new_local_name);
        }

        public SwitchTarget.detached (Oid commit) {
            Object ();
            this.commit = commit;
        }
    }
}
