using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class RebaseOp : RepoOp {
        private RebaseRequest req;

        public override string? cancel_noun { get { return "rebase"; } }

        public RebaseOp (RebaseRequest req) {
            this.req = req;
            string target = (req.onto != null && req.onto != "") ? req.onto : req.upstream;
            title = "Rebasing onto %s".printf (target);
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            sequence_result = yield backend.rebase (session.info, req, sink, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }
}
