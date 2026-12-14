using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class FetchOp : RepoOp {
        private FetchRequest req;
        private Gee.List<Ref>? refs_before = null;

        public FetchOp (
            FetchRequest req,
            string? summary_override = null,
            bool interactive = true,
            bool suppress_all_errors = false,
            bool user_visible = true
        ) {
            this.req = req;
            string target = (req.remote != null && req.remote.strip () != "") ? req.remote.strip () : "all remotes";
            title = "Fetching %s".printf (target);
            refresh_after = RefreshScope.REFS | RefreshScope.STATUS;
            ok_summary = summary_override ?? "Fetched %s".printf (target);
            this.suppress_all_errors = suppress_all_errors;
            job_kind = JobKind.NETWORK;
            this.user_visible = user_visible;
            retryable_remote = true;
            network_env = new NetworkEnv () { interactive = interactive };
        }

        public override void before_run (RepositorySession session) {
            refs_before = session.refs;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            try {
                yield backend.fetch (session.info, req, sink, ctx.cancellable, network_env);
            } finally {
                server_messages = sink.server_messages;
            }
        }

        public override string? success_summary (RepositorySession session) {
            string summary = RemoteSummaries.summarize_fetch (refs_before, session.refs, req.remote);
            refs_before = null;
            session.background_note = null;
            return summary;
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            refs_before = null;
            attach_remote_metadata (outcome, session, req.remote, null);
        }

        public override RepoOp? retry_copy () {
            return new FetchOp (req, null, true, false, true);
        }
    }

    internal class PushOp : RepoOp {
        private PushRequest req;
        private int commit_count;

        public PushOp (
            PushRequest req,
            string? summary_override = null,
            bool suppress_all_errors = false,
            int commit_count = -1,
            string? context_note = null
        ) {
            this.req = req;
            this.commit_count = commit_count;
            string target = (req.remote.strip () != "") ? req.remote.strip () : "origin";
            RefreshScope scope = RefreshScope.REFS | RefreshScope.STATUS;
            if (req.set_upstream) {
                scope |= RefreshScope.CONFIG;
            }
            title = "Pushing to %s".printf (target);
            refresh_after = scope;
            ok_summary = summary_override;
            this.suppress_all_errors = suppress_all_errors;
            job_kind = JobKind.NETWORK;
            retryable_remote = true;
            this.context_note = context_note;
            network_env = new NetworkEnv () { interactive = true };
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            try {
                push_result = yield backend.push (session.info, req, sink, ctx.cancellable, network_env);
            } finally {
                server_messages = sink.server_messages;
            }
        }

        public override string? success_summary (RepositorySession session) {
            if (ok_summary == null && push_result != null) {
                string target = (req.remote.strip () != "") ? req.remote.strip () : "origin";
                return RemoteSummaries.summarize_push (push_result, target, commit_count);
            }
            return ok_summary;
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            string? bname = null;
            if (req.dst_ref != null && req.dst_ref.strip () != "") {
                bname = RemoteSummaries.short_ref_name (req.dst_ref);
            } else if (req.src_ref != null && req.src_ref.strip () != "" && req.src_ref.strip () != "HEAD") {
                bname = RemoteSummaries.short_ref_name (req.src_ref);
            }
            attach_remote_metadata (outcome, session, req.remote, bname, req.force_with_lease_oid != null);
        }

        public override RepoOp? retry_copy () {
            return new PushOp (req, null, false, commit_count, context_note);
        }
    }

    internal class PushDeleteOp : RepoOp {
        private string remote;
        private string ref_name;

        public PushDeleteOp (
            string remote,
            string ref_name,
            string? summary_override = null,
            bool suppress_all_errors = false
        ) {
            this.remote = remote;
            this.ref_name = ref_name;
            title = "Deleting %s on %s".printf (RemoteSummaries.short_ref_name (ref_name), remote);
            refresh_after = RefreshScope.REFS | RefreshScope.STATUS;
            ok_summary = summary_override;
            this.suppress_all_errors = suppress_all_errors;
            job_kind = JobKind.NETWORK;
            retryable_remote = true;
            network_env = new NetworkEnv () { interactive = true };
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            try {
                push_result = yield backend.push_delete (session.info, remote, ref_name, sink, ctx.cancellable, network_env);
            } finally {
                server_messages = sink.server_messages;
            }
        }

        public override string? success_summary (RepositorySession session) {
            if (ok_summary == null && push_result != null) {
                return RemoteSummaries.summarize_push (push_result, remote, -1);
            }
            return ok_summary;
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            attach_remote_metadata (outcome, session, remote, RemoteSummaries.short_ref_name (ref_name));
        }

        public override RepoOp? retry_copy () {
            return new PushDeleteOp (remote, ref_name, null, false);
        }
    }

    internal class PullIntegrateOp : RepoOp {
        public PullRequest req { get; private set; }

        public PullIntegrateOp (
            PullRequest req,
            bool suppress_all_errors = false,
            bool suppress_not_ff = false
        ) {
            this.req = req;
            title = "Pulling %s/%s".printf (req.remote, req.branch);
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES;
            refresh_on_conflict_err = true;
            suppress_git_code = suppress_not_ff ? (int) GitError.NOT_FAST_FORWARD : -1;
            this.suppress_all_errors = suppress_all_errors;
            retry_pull_request = req;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            pull_result = yield backend.pull_integrate (session.info, req, ctx.cancellable);
            if (pull_result != null) {
                if (pull_result.status == PullStatus.CONFLICTS) {
                    status = OpStatus.CONFLICTS;
                } else if (pull_result.status == PullStatus.AUTOSTASH_CONFLICT) {
                    status = OpStatus.CONFLICTS;
                    throw new GitError.STASH_CONFLICT ("%s", pull_result.summary);
                } else if (pull_result.status == PullStatus.UP_TO_DATE) {
                    status = OpStatus.NOTHING_TO_DO;
                }
            }
        }

        public override string? success_summary (RepositorySession session) {
            return (pull_result != null) ? pull_result.summary : ok_summary;
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            attach_remote_metadata (outcome, session, req.remote, req.branch);
        }
    }
}
