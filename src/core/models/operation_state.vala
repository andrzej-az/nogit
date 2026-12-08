namespace NoGit.Core {

    public enum OperationStopReason {
        NONE,
        CONFLICTS,
        EDIT,
        EMPTY,
        EXEC_FAILED,
        COMMITTED_AWAITING_CONTINUE
    }

    /**
     * Snapshot of any in-progress git sequence or unmerged state, derived from `.git` state
     * files and the working tree's {@link StatusSnapshot}.
     */
    public class OperationState : GLib.Object {
        public const int MAX_CONFLICTED_PATHS = 50;

        public RepoState kind { get; construct; }
        public uint conflict_count { get; construct; default = 0; }
        public Gee.List<string> conflicted_paths { get; private set; }
        public string? head_name { get; construct; default = null; }
        public Oid? onto_oid { get; private set; default = null; }
        public Oid? stopped_oid { get; private set; default = null; }
        public int step { get; construct; default = 0; }
        public int total { get; construct; default = 0; }
        public OperationStopReason stop_reason { get; construct; default = OperationStopReason.NONE; }
        public string? merge_source { get; construct; default = null; }
        public string? autostash_ref { get; construct; default = null; }
        public string? autostash_op { get; construct; default = null; }
        public bool can_continue { get; construct; default = false; }
        public bool can_skip { get; construct; default = false; }
        public bool can_abort { get; construct; default = false; }
        public bool needs_commit { get; construct; default = false; }

        public OperationState (
            RepoState kind = RepoState.CLEAN,
            uint conflict_count = 0,
            Gee.List<string>? conflicted_paths = null,
            string? head_name = null,
            Oid? onto_oid = null,
            Oid? stopped_oid = null,
            int step = 0,
            int total = 0,
            OperationStopReason stop_reason = OperationStopReason.NONE,
            string? merge_source = null,
            string? autostash_ref = null,
            bool can_continue = false,
            bool can_skip = false,
            bool can_abort = false,
            bool needs_commit = false,
            string? autostash_op = null
        ) {
            Object (
                kind: kind,
                conflict_count: conflict_count,
                head_name: head_name,
                step: step,
                total: total,
                stop_reason: stop_reason,
                merge_source: merge_source,
                autostash_ref: autostash_ref,
                autostash_op: autostash_op,
                can_continue: can_continue,
                can_skip: can_skip,
                can_abort: can_abort,
                needs_commit: needs_commit
            );
            this.onto_oid = onto_oid;
            this.stopped_oid = stopped_oid;
            var paths = new Gee.ArrayList<string> ();
            if (conflicted_paths != null) {
                int limit = int.min (conflicted_paths.size, MAX_CONFLICTED_PATHS);
                for (int i = 0; i < limit; i++) {
                    paths.add (conflicted_paths.get (i));
                }
            }
            this.conflicted_paths = paths.read_only_view;
        }

        public static OperationState clean () {
            return new OperationState (RepoState.CLEAN);
        }

        public bool equal_to (OperationState? other) {
            if (other == null) {
                return false;
            }
            if (kind != other.kind
                || conflict_count != other.conflict_count
                || head_name != other.head_name
                || !Oid.equal (onto_oid, other.onto_oid)
                || !Oid.equal (stopped_oid, other.stopped_oid)
                || step != other.step
                || total != other.total
                || stop_reason != other.stop_reason
                || merge_source != other.merge_source
                || autostash_ref != other.autostash_ref
                || autostash_op != other.autostash_op
                || can_continue != other.can_continue
                || can_skip != other.can_skip
                || can_abort != other.can_abort
                || needs_commit != other.needs_commit
                || conflicted_paths.size != other.conflicted_paths.size) {
                return false;
            }
            for (int i = 0; i < conflicted_paths.size; i++) {
                if (conflicted_paths.get (i) != other.conflicted_paths.get (i)) {
                    return false;
                }
            }
            return true;
        }
    }
}
