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
        HARD,
        /** `--keep`: like HARD, but refuses when a locally changed file differs between HEAD and the target. */
        KEEP,
        /** `--merge`: resets the index; keeps unstaged changes, refusing where they would be lost. */
        MERGE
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
        /**
         * While a merge is in progress: forget the merge (MERGE_HEAD, MERGE_MODE) first, so the
         * staged result is committed as a normal single-parent commit. Restored if the commit fails.
         */
        public bool drop_merge_head { get; set; default = false; }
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
        public bool recurse_submodules { get; set; default = false; }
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
        public bool recurse_submodules { get; set; default = false; }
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

    public enum MergeMode {
        DEFAULT,
        NO_FF,
        FF_ONLY,
        SQUASH,
        /**
         * `--no-commit --no-ff`: merge into the index and working tree and stop with the merge
         * in progress (MERGE_HEAD kept), so the user commits it later as a merge commit or, with
         * {@link CommitRequest.drop_merge_head}, as a normal commit.
         */
        NO_COMMIT
    }

    public enum MergeStrategyOption {
        NONE,
        OURS,
        THEIRS
    }

    public enum WorktreeAddMode {
        /** `-b <branch> [<start point>]`: a new branch, checked out in the new worktree. */
        NEW_BRANCH,
        /** An existing local branch that is not checked out in any worktree. */
        EXISTING_BRANCH,
        /** `--detach`: no branch, HEAD at `start_point`. */
        DETACHED
    }

    /**
     * Parameters for `git worktree add`.
     */
    public class WorktreeAddRequest : GLib.Object {
        public GLib.File path { get; set; }
        public WorktreeAddMode mode { get; set; default = WorktreeAddMode.NEW_BRANCH; }
        /** NEW_BRANCH: the branch to create. EXISTING_BRANCH: the branch to check out. */
        public string? branch { get; set; default = null; }
        /** NEW_BRANCH: where the branch starts (HEAD when null). DETACHED: the commit-ish (required). */
        public string? start_point { get; set; default = null; }
        /** NEW_BRANCH only: `--track`, for a branch started from a remote-tracking branch. */
        public bool track { get; set; default = false; }

        public WorktreeAddRequest.new_branch (GLib.File path, string branch, string? start_point = null, bool track = false) {
            Object (path: path, mode: WorktreeAddMode.NEW_BRANCH, branch: branch, start_point: start_point, track: track);
        }

        public WorktreeAddRequest.existing_branch (GLib.File path, string branch) {
            Object (path: path, mode: WorktreeAddMode.EXISTING_BRANCH, branch: branch);
        }

        public WorktreeAddRequest.detached (GLib.File path, string commitish) {
            Object (path: path, mode: WorktreeAddMode.DETACHED, start_point: commitish);
        }
    }

    public class MergeRequest : GLib.Object {
        public string target { get; set; default = ""; }
        public MergeMode mode { get; set; default = MergeMode.DEFAULT; }
        public MergeStrategyOption bias { get; set; default = MergeStrategyOption.NONE; }
        public string? message { get; set; default = null; }
        public bool autostash { get; set; default = false; }
        public bool allow_unrelated_histories { get; set; default = false; }
    }

    public class RebaseRequest : GLib.Object {
        public string upstream { get; set; default = ""; }
        public string? onto { get; set; default = null; }
        public bool autostash { get; set; default = false; }
        public string? interactive_dir { get; set; default = null; }
        /** In-memory plan files materialized inside the write job right before git runs. */
        public Gee.HashMap<string, string>? interactive_plan_files { get; set; default = null; }
    }

    public class CherryPickRequest : GLib.Object {
        public Gee.ArrayList<Oid?> commits { get; private set; }
        public int mainline_parent { get; set; default = 0; }
        public bool append_origin { get; set; default = false; }
        public bool autostash { get; set; default = false; }
        public bool allow_empty { get; set; default = false; }

        public CherryPickRequest () {
            commits = new Gee.ArrayList<Oid?> ();
        }
    }

    public class RevertRequest : GLib.Object {
        public Gee.ArrayList<Oid?> commits { get; private set; }
        public int mainline_parent { get; set; default = 0; }
        public bool autostash { get; set; default = false; }

        public RevertRequest () {
            commits = new Gee.ArrayList<Oid?> ();
        }
    }

    public enum SequenceStatus {
        OK,
        UP_TO_DATE,
        FAST_FORWARD,
        CONFLICTS,
        STOPPED,
        EMPTY
    }

    public class SequenceResult : GLib.Object {
        public SequenceStatus status { get; construct; }
        public Oid? stopped_at { get; private set; default = null; }
        public int step { get; construct; default = 0; }
        public int total { get; construct; default = 0; }
        public string summary { get; construct; default = ""; }
        public OperationStopReason stop_reason { get; construct; default = OperationStopReason.NONE; }
        /** The merge result is staged and waits for the user's commit (`--squash`, `--no-commit`). */
        public bool ready_to_commit { get; construct; default = false; }

        public SequenceResult (
            SequenceStatus status,
            Oid? stopped_at = null,
            int step = 0,
            int total = 0,
            string summary = "",
            OperationStopReason stop_reason = OperationStopReason.NONE,
            bool ready_to_commit = false
        ) {
            Object (
                status: status,
                step: step,
                total: total,
                summary: summary,
                stop_reason: stop_reason,
                ready_to_commit: ready_to_commit
            );
            this.stopped_at = stopped_at;
        }
    }

    public class SubmoduleUpdateRequest : GLib.Object {
        public string[]? paths { get; set; default = null; }
        public bool init { get; set; default = true; }
        public bool recursive { get; set; default = true; }
        public SubmoduleUpdateMode mode { get; set; default = SubmoduleUpdateMode.RECORDED; }
        public int jobs { get; set; default = 0; }
        public bool interactive { get; set; default = true; }
    }

    public enum ConflictResolutionKind {
        USE_CURRENT,
        USE_INCOMING,
        DELETE,
        CONTENT
    }

    public class ConflictResolution : GLib.Object {
        public ConflictResolutionKind kind { get; construct; }
        public GLib.Bytes? content { get; construct; default = null; }

        public ConflictResolution (ConflictResolutionKind kind, GLib.Bytes? content = null) {
            Object (kind: kind, content: content);
        }

        public static ConflictResolution use_current () {
            return new ConflictResolution (ConflictResolutionKind.USE_CURRENT);
        }

        public static ConflictResolution use_incoming () {
            return new ConflictResolution (ConflictResolutionKind.USE_INCOMING);
        }

        public static ConflictResolution delete_file () {
            return new ConflictResolution (ConflictResolutionKind.DELETE);
        }

        public static ConflictResolution with_content (GLib.Bytes content) {
            return new ConflictResolution (ConflictResolutionKind.CONTENT, content);
        }
    }
}
