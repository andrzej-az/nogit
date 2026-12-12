using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class DeleteTagOp : RepoOp {
        private string name;

        public DeleteTagOp (string name) {
            this.name = name;
            title = "Deleting tag";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Deleted tag %s".printf (name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.delete_tag (session.info, name, ctx.cancellable);
        }
    }
}
