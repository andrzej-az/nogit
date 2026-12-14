using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class WriteCommitGraphOp : RepoOp {
        public WriteCommitGraphOp () {
            title = "Writing commit-graph";
            refresh_after = RefreshScope.NONE;
            ok_summary = "Commit-graph written";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            yield backend.write_commit_graph (session.info, sink, ctx.cancellable);
        }
    }

    internal class StartMaintenanceOp : RepoOp {
        public StartMaintenanceOp () {
            title = "Starting git maintenance";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Background git maintenance enabled";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.start_maintenance (session.info, ctx.cancellable);
        }
    }

    internal class RebuildIndexOp : RepoOp {
        public RebuildIndexOp () {
            title = "Rebuilding index";
            refresh_after = RefreshScope.STATUS;
            ok_summary = "Index rebuilt from HEAD";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.rebuild_index (session.info, ctx.cancellable);
        }
    }

    internal class WorktreeRemoveOp : RepoOp {
        private string path;
        private bool force;

        public WorktreeRemoveOp (string path, bool force) {
            this.path = path;
            this.force = force;
            title = "Removing worktree";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Removed worktree";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.worktree_remove (
                session.info,
                GLib.File.new_for_path (path),
                force,
                ctx.cancellable
            );
        }
    }

    internal class WorktreePruneOp : RepoOp {
        public WorktreePruneOp () {
            title = "Pruning worktrees";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Pruned stale worktrees";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.worktree_prune (session.info, null, ctx.cancellable);
        }
    }
}
