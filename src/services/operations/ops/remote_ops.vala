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
            attach_remote_metadata (outcome, session, req.remote, null);
        }

        public override RepoOp? retry_copy () {
            return new FetchOp (req, null, true, false, true);
        }
    }
}
