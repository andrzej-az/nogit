using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public enum OpOutcomeKind {
        OK,
        FAILED,
        CANCELLED
    }

    /**
     * Result of one {@link RepositoryOperations} call.
     */
    public class OpOutcome : GLib.Object {
        public OpOutcomeKind kind { get; construct; }
        public string title { get; construct; }
        public OpStatus status { get; construct; }
        public GLib.Error? error { get; construct; }
        public Oid? commit_oid { get; private set; }
        public Oid? head_before { get; private set; }
        public Oid? head_after { get; private set; }
        public string? summary { get; construct; }
        /** Discard: paths that were staged but not in HEAD, now untracked (the caller trashes them). */
        public Gee.List<string>? paths_left_untracked { get; set; default = null; }
        /** The outcome of a commit (including a retry without hooks). */
        public bool is_commit { get; set; default = false; }
        /** Server informational lines (e.g. merge request links) from fetch/push. */
        public Gee.List<string>? server_messages { get; set; default = null; }
        public PushResult? push_result { get; set; default = null; }
        public PullResult? pull_result { get; set; default = null; }
        public SequenceResult? sequence_result { get; set; default = null; }
        /** Optional context shown on failure (e.g. local commit saved before push failed). */
        public string? context_note { get; set; default = null; }
        /** Optional remote metadata attached to remote ops for failure explanation & retry. */
        public string? remote_name { get; set; default = null; }
        public string? remote_url { get; set; default = null; }
        public string? branch_name { get; set; default = null; }
        public bool force_with_lease_used { get; set; default = false; }

        private bool suppress_all_errors = false;
        private Gee.HashSet<int>? suppressed_git_codes = null;

        public void mark_error_suppressed () {
            suppress_all_errors = true;
        }

        /**
         * Treats a GitError of this code (e.g. (int) GitError.CONFLICT) as expected. An int, not
         * a GitError: Vala passes an errordomain value as a GError pointer.
         */
        public void suppress_git_code (int code) {
            if (suppressed_git_codes == null) {
                suppressed_git_codes = new Gee.HashSet<int> ();
            }
            suppressed_git_codes.add (code);
        }

        public bool is_error_suppressed () {
            if (error == null) {
                return false;
            }
            if (suppress_all_errors) {
                return true;
            }
            return suppressed_git_codes != null
                && (error is GitError)
                && suppressed_git_codes.contains (error.code);
        }

        public bool ok { get { return kind == OpOutcomeKind.OK; } }
        public bool failed { get { return kind == OpOutcomeKind.FAILED; } }
        public bool cancelled { get { return kind == OpOutcomeKind.CANCELLED; } }

        public OpOutcome (OpOutcomeKind kind,
                          string title,
                          OpStatus status = OpStatus.OK,
                          GLib.Error? error = null,
                          Oid? commit_oid = null,
                          Oid? head_before = null,
                          Oid? head_after = null,
                          string? summary = null) {
            Object (
                kind: kind,
                title: title,
                status: status,
                error: error,
                summary: summary
            );
            this.commit_oid = commit_oid;
            this.head_before = head_before;
            this.head_after = head_after;
        }
    }

    /**
     * One recorded operation in {@link OperationLog}.
     */
    public class OperationRecord : GLib.Object {
        public string title { get; construct; }
        public Oid? head_before { get; private set; }
        public Oid? head_after { get; private set; }
        public GLib.DateTime when { get; construct; }
        public OpOutcomeKind outcome { get; construct; }

        public OperationRecord (string title,
                                Oid? head_before,
                                Oid? head_after,
                                OpOutcomeKind outcome = OpOutcomeKind.OK,
                                GLib.DateTime? when = null) {
            Object (
                title: title,
                outcome: outcome,
                when: when ?? new GLib.DateTime.now_utc ()
            );
            this.head_before = head_before;
            this.head_after = head_after;
        }
    }

    /**
     * In-memory log of the last {@link MAX_RECORDS} write operations on a repository session.
     */
    public class OperationLog : GLib.Object {
        public const int MAX_RECORDS = 100;

        private Gee.ArrayList<OperationRecord> _records = new Gee.ArrayList<OperationRecord> ();

        public Gee.List<OperationRecord> records {
            owned get { return _records.read_only_view; }
        }

        public signal void changed ();

        public void record (OperationRecord entry) {
            _records.add (entry);
            while (_records.size > MAX_RECORDS) {
                _records.remove_at (0);
            }
            changed ();
        }

        public OperationRecord? latest () {
            return _records.size > 0 ? _records.get (_records.size - 1) : null;
        }
    }
}
