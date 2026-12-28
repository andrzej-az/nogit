using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * Progress and server-message sink bridging {@link GitOperations} callbacks to {@link JobContext}.
     */
    internal class JobProgressSink : GLib.Object, ProgressSink {
        private JobContext ctx;
        public Gee.ArrayList<string> server_messages { get; private set; }

        public JobProgressSink (JobContext ctx) {
            this.ctx = ctx;
            this.server_messages = new Gee.ArrayList<string> ();
        }

        public void report (string phase, double fraction, string detail) {
            string msg = phase;
            if (fraction >= 0.0) {
                int pct = ((int) (fraction * 100.0 + 0.5)).clamp (0, 100);
                msg = (detail != "")
                    ? "%s %d%% (%s)".printf (phase, pct, detail)
                    : "%s %d%%".printf (phase, pct);
            } else if (detail != "") {
                msg = "%s (%s)".printf (phase, detail);
            }
            ctx.report_progress (fraction, msg);
        }

        public void server_message (string line) {
            server_messages.add (line);
        }
    }

    /**
     * Base class for typed repository write and network operations executed by {@link RepositoryOperations}.
     * Subclasses hold only request parameters, job settings, and typed results (never the session or owner).
     */
    internal abstract class RepoOp : GLib.Object {
        public string title { get; protected set; }
        public RefreshScope refresh_after { get; protected set; default = RefreshScope.NONE; }
        public JobKind job_kind { get; protected set; default = JobKind.WRITE; }
        public bool user_visible { get; protected set; default = true; }
        public bool retryable_remote { get; protected set; default = false; }
        public PullRequest? retry_pull_request { get; protected set; default = null; }
        public virtual string? cancel_noun { get { return null; } }
        public bool refresh_on_conflict_err { get; protected set; default = false; }
        public int suppress_git_code { get; protected set; default = -1; }
        /** A second expected GitError code (see {@link suppress_git_code}); -1 for none. */
        public int also_suppress_git_code { get; protected set; default = -1; }
        public bool suppress_all_errors { get; protected set; default = false; }
        public string? ok_summary { get; protected set; default = null; }
        public string? context_note { get; protected set; default = null; }

        public NetworkEnv? network_env { get; set; default = null; }

        public OpStatus status { get; protected set; default = OpStatus.OK; }
        public Oid? commit_oid { get; protected set; default = null; }
        public PushResult? push_result { get; protected set; default = null; }
        public PullResult? pull_result { get; protected set; default = null; }
        public SequenceResult? sequence_result { get; protected set; default = null; }
        public Gee.ArrayList<string>? server_messages { get; protected set; default = null; }

        public abstract async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error;

        public virtual void before_run (RepositorySession session) {}

        public virtual string? success_summary (RepositorySession session) {
            if (sequence_result != null && sequence_result.summary != "") {
                return sequence_result.summary;
            }
            return ok_summary;
        }

        public virtual void annotate (OpOutcome outcome, RepositorySession session) {}

        public virtual RepoOp? retry_copy () {
            return null;
        }

        public virtual CommitRequest? next_commit_retry (
            CommitRequest? current,
            OpOutcomeKind outcome_kind,
            GLib.Error? err
        ) {
            return (outcome_kind == OpOutcomeKind.OK) ? null : current;
        }

        protected static OpStatus status_from_sequence (SequenceResult? res) {
            if (res == null) {
                return OpStatus.OK;
            }
            switch (res.status) {
                case SequenceStatus.CONFLICTS:
                    return OpStatus.CONFLICTS;
                case SequenceStatus.UP_TO_DATE:
                case SequenceStatus.EMPTY:
                    return OpStatus.NOTHING_TO_DO;
                default:
                    return OpStatus.OK;
            }
        }

        protected static void attach_remote_metadata (
            OpOutcome outcome,
            RepositorySession session,
            string? remote_name,
            string? branch_name,
            bool force_with_lease_used = false
        ) {
            outcome.force_with_lease_used = force_with_lease_used;
            string? bname = branch_name;
            if ((bname == null || bname == "") && session.head != null && !session.head.detached) {
                bname = session.head.branch;
            }
            if (remote_name != null && remote_name.strip () != "") {
                string rname = remote_name.strip ();
                outcome.remote_name = rname;
                if (session.config != null) {
                    string key = "remote.%s.url".printf (rname);
                    foreach (var entry in session.config.entries) {
                        if (entry.key == key && entry.value != null && entry.value.strip () != "") {
                            outcome.remote_url = entry.value.strip ();
                            break;
                        }
                    }
                }
            }
            if (bname != null && bname != "") {
                outcome.branch_name = bname;
            }
        }
    }
}
