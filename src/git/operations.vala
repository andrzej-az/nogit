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

    /**
     * Progress & server-message sink for network operations (fetch, pull, push, clone).
     */
    public interface ProgressSink : GLib.Object {
        /** Reports progress phase, normalized fraction [0.0, 1.0] (or < 0 when indeterminate), and detail text. */
        public abstract void report (string phase, double fraction, string detail);
        /** Reports a non-progress `remote:` or server informational line. */
        public abstract void server_message (string line);
    }

    /**
     * Askpass / credential environment for a single network git invocation.
     */
    public class NetworkEnv : GLib.Object {
        public bool interactive { get; set; default = false; }
        public string? socket_path { get; set; default = null; }
        public string? token { get; set; default = null; }
        public string? askpass_path { get; set; default = null; }
        public bool append_credential_helper { get; set; default = true; }
    }

    public class FetchRequest : GLib.Object {
        /** Remote name, or null to fetch all remotes (`--all`). */
        public string? remote { get; set; default = null; }
        public bool prune { get; set; default = false; }
        public bool tags { get; set; default = false; }
    }

    public enum PushRefFlag {
        NEW,
        FAST_FORWARD,
        FORCED,
        DELETED,
        UP_TO_DATE,
        REJECTED,
        OTHER
    }

    public class PushRefResult : GLib.Object {
        public PushRefFlag flag { get; construct; }
        public string src { get; construct; }
        public string dst { get; construct; }
        public string summary { get; construct; }
        public string? reason { get; construct; }

        public bool is_rejected {
            get { return flag == PushRefFlag.REJECTED; }
        }

        public bool is_non_ff {
            get {
                if (flag != PushRefFlag.REJECTED) {
                    return false;
                }
                string low = summary.ascii_down ();
                return "(fetch first)" in low || "(non-fast-forward)" in low || "(stale info)" in low;
            }
        }

        public bool is_remote_rejected {
            get {
                if (flag != PushRefFlag.REJECTED) {
                    return false;
                }
                return "[remote rejected]" in summary.ascii_down ();
            }
        }

        public PushRefResult (
            PushRefFlag flag,
            string src,
            string dst,
            string summary,
            string? reason = null
        ) {
            Object (flag: flag, src: src, dst: dst, summary: summary, reason: reason);
        }
    }

    public class PushResult : GLib.Object {
        public Gee.List<PushRefResult> refs { get; private set; }
        public Gee.List<string> server_messages { get; private set; }

        public PushResult (
            Gee.List<PushRefResult>? refs = null,
            Gee.List<string>? server_messages = null
        ) {
            this.refs = refs ?? new Gee.ArrayList<PushRefResult> ();
            this.server_messages = server_messages ?? new Gee.ArrayList<string> ();
        }

        public bool has_rejected () {
            foreach (var r in refs) {
                if (r.is_rejected) {
                    return true;
                }
            }
            return false;
        }

        public PushRefResult? first_rejected () {
            foreach (var r in refs) {
                if (r.is_rejected) {
                    return r;
                }
            }
            return null;
        }
    }

    public class PushRequest : GLib.Object {
        public string remote { get; set; default = "origin"; }
        public string? src_ref { get; set; default = null; }
        public string? dst_ref { get; set; default = null; }
        public bool set_upstream { get; set; default = false; }
        /** When non-null, passes `--force-with-lease=<dst>:<oid>` (or `--force-with-lease=<dst>` if empty). */
        public string? force_with_lease_oid { get; set; default = null; }
        public bool follow_tags { get; set; default = false; }
        public bool tags { get; set; default = false; }
        public bool delete { get; set; default = false; }
    }

    public enum PullMode {
        MERGE,
        REBASE,
        FF_ONLY
    }

    public enum PullStatus {
        OK,
        UP_TO_DATE,
        CONFLICTS,
        AUTOSTASH_CONFLICT
    }

    public class PullRequest : GLib.Object {
        public string remote { get; set; default = "origin"; }
        public string branch { get; set; default = ""; }
        public PullMode mode { get; set; default = PullMode.MERGE; }
        public bool autostash { get; set; default = false; }
    }

    public class PullResult : GLib.Object {
        public PullStatus status { get; construct; }
        public bool fast_forward { get; construct; }
        public int commits_applied { get; construct; }
        public string summary { get; construct; }
        public Gee.List<string> server_messages { get; private set; }

        public PullResult (
            PullStatus status,
            bool fast_forward = false,
            int commits_applied = 0,
            string summary = "",
            Gee.List<string>? server_messages = null
        ) {
            Object (
                status: status,
                fast_forward: fast_forward,
                commits_applied: commits_applied,
                summary: summary
            );
            this.server_messages = server_messages ?? new Gee.ArrayList<string> ();
        }
    }

    public class CloneRequest : GLib.Object {
        public string url { get; set; default = ""; }
        public GLib.File directory { get; set; }
        public string? branch { get; set; default = null; }
        public int depth { get; set; default = 0; }
        public bool recurse_submodules { get; set; default = false; }
        public bool single_branch { get; set; default = false; }
        public bool no_tags { get; set; default = false; }
    }
}
