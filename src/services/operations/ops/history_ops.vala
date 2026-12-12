using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class ResetOp : RepoOp {
        private Oid target;
        private ResetMode mode;

        public ResetOp (Oid target, ResetMode mode, string? summary_override) {
            this.target = target;
            this.mode = mode;
            title = "Resetting";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE;
            ok_summary = (summary_override != null && summary_override != "")
                ? summary_override
                : "Reset to %s".printf (target.short_hex ());
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.reset (session.info, target, mode, ctx.cancellable);
        }
    }

    internal class RevertOp : RepoOp {
        private Oid commit;

        public RevertOp (Oid commit) {
            this.commit = commit;
            title = "Reverting commit";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            status = yield backend.revert (session.info, commit, ctx.cancellable);
        }

        public override string? success_summary (RepositorySession session) {
            return status == OpStatus.CONFLICTS
                ? "Revert stopped with conflicts"
                : "Reverted %s".printf (commit.short_hex ());
        }
    }

    internal class MergeOp : RepoOp {
        private MergeRequest req;

        public MergeOp (MergeRequest req) {
            this.req = req;
            title = "Merging %s".printf (req.target);
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            sequence_result = yield backend.merge (session.info, req, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }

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

    internal class CherryPickOp : RepoOp {
        private CherryPickRequest req;

        public override string? cancel_noun { get { return "cherry-pick"; } }

        public CherryPickOp (CherryPickRequest req) {
            this.req = req;
            title = req.commits.size == 1
                ? "Cherry-picking"
                : "Cherry-picking %d commits".printf (req.commits.size);
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            sequence_result = yield backend.cherry_pick (session.info, req, sink, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }

    internal class RevertManyOp : RepoOp {
        private RevertRequest req;

        public override string? cancel_noun { get { return "revert"; } }

        public RevertManyOp (RevertRequest req) {
            this.req = req;
            title = req.commits.size == 1
                ? "Reverting"
                : "Reverting %d commits".printf (req.commits.size);
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            sequence_result = yield backend.revert_many (session.info, req, sink, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }

    internal class ContinueOp : RepoOp {
        public ContinueOp () {
            title = "Continuing operation";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            sequence_result = yield backend.continue_operation (session.info, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }

    internal class SkipOp : RepoOp {
        public SkipOp () {
            title = "Skipping commit";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            sequence_result = yield backend.skip_operation (session.info, ctx.cancellable);
            status = status_from_sequence (sequence_result);
        }
    }

    internal class AbortOp : RepoOp {
        public AbortOp () {
            title = "Aborting";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE;
            ok_summary = "Aborted";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.abort_operation (session.info, ctx.cancellable);
        }
    }

    internal class ResolveConflictOp : RepoOp {
        private string path;
        private ConflictResolution resolution;

        public ResolveConflictOp (string path, ConflictResolution resolution) {
            this.path = path;
            this.resolution = resolution;
            string base_name = GLib.Path.get_basename (path);
            title = "Resolving %s".printf (base_name);
            refresh_after = RefreshScope.STATUS | RefreshScope.STATE;
            ok_summary = "Resolved %s".printf (base_name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.resolve_conflict (session.info, path, resolution, ctx.cancellable);
        }
    }

    internal class RestoreConflictOp : RepoOp {
        private string path;

        public RestoreConflictOp (string path) {
            this.path = path;
            string base_name = GLib.Path.get_basename (path);
            title = "Restoring conflict in %s".printf (base_name);
            refresh_after = RefreshScope.STATUS | RefreshScope.STATE;
            ok_summary = "Restored conflict markers in %s".printf (base_name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.restore_conflict (session.info, path, ctx.cancellable);
        }
    }
}
