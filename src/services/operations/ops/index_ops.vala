using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class RefreshIndexOp : RepoOp {
        public RefreshIndexOp () {
            title = "Refreshing index";
            refresh_after = RefreshScope.STATUS;
            ok_summary = "Index refreshed";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.refresh_index (session.info, ctx.cancellable);
        }
    }

    internal class StageOp : RepoOp {
        private Gee.List<string> paths;

        public StageOp (Gee.List<string> paths) {
            this.paths = paths;
            title = "Staging";
            refresh_after = RefreshScope.STATUS;
            ok_summary = paths.size == 1 ? "Staged 1 file" : "Staged %d files".printf (paths.size);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.stage (session.info, paths, ctx.cancellable);
        }
    }

    internal class StageAllOp : RepoOp {
        public StageAllOp () {
            title = "Staging all";
            refresh_after = RefreshScope.STATUS;
            ok_summary = "Staged all changes";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.stage_all (session.info, ctx.cancellable);
        }
    }

    internal class UnstageOp : RepoOp {
        private Gee.List<string> paths;

        public UnstageOp (Gee.List<string> paths) {
            this.paths = paths;
            title = "Unstaging";
            refresh_after = RefreshScope.STATUS;
            ok_summary = paths.size == 1 ? "Unstaged 1 file" : "Unstaged %d files".printf (paths.size);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.unstage (session.info, paths, ctx.cancellable);
        }
    }

    internal class MovePathOp : RepoOp {
        private string from;
        private string to;

        public MovePathOp (string from, string to) {
            this.from = from;
            this.to = to;
            title = "Renaming";
            refresh_after = RefreshScope.STATUS;
            ok_summary = "Renamed %s to %s".printf (GLib.Path.get_basename (from), GLib.Path.get_basename (to));
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.move_path (session.info, from, to, ctx.cancellable);
        }
    }

    internal class RemovePathsOp : RepoOp {
        private Gee.List<string> paths;
        private bool keep_files;

        public RemovePathsOp (Gee.List<string> paths, bool keep_files) {
            this.paths = paths;
            this.keep_files = keep_files;
            title = "Removing";
            refresh_after = RefreshScope.STATUS;
            ok_summary = paths.size == 1 ? "Removed 1 file" : "Removed %d files".printf (paths.size);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.remove_paths (session.info, paths, keep_files, ctx.cancellable);
        }
    }

    internal class DiscardOp : RepoOp {
        private Gee.List<string> paths;
        private bool include_staged;
        private Gee.List<string>? result_paths = null;

        public DiscardOp (Gee.List<string> paths, bool include_staged) {
            this.paths = paths;
            this.include_staged = include_staged;
            title = "Discarding changes";
            refresh_after = RefreshScope.STATUS;
            ok_summary = paths.size == 1 ? "Discarded 1 file" : "Discarded %d files".printf (paths.size);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            result_paths = yield backend.discard (session.info, paths, include_staged, ctx.cancellable);
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            outcome.paths_left_untracked = result_paths;
        }
    }

    internal class ApplyPatchOp : RepoOp {
        private GLib.Bytes patch;
        private ApplyTarget target;
        private bool reverse;

        public ApplyPatchOp (GLib.Bytes patch, ApplyTarget target, bool reverse) {
            this.patch = patch;
            this.target = target;
            this.reverse = reverse;
            title = reverse
                ? (target == ApplyTarget.INDEX ? "Unstaging hunk" : "Reverting hunk")
                : "Staging hunk";
            refresh_after = RefreshScope.STATUS;
            ok_summary = reverse
                ? (target == ApplyTarget.INDEX ? "Unstaged hunk" : "Reverted hunk")
                : "Staged hunk";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.apply_patch (session.info, patch, target, reverse, ctx.cancellable);
        }
    }

    internal class WriteIndexEntryOp : RepoOp {
        private string path;
        private GLib.Bytes content;
        private string? expected_oid;

        public WriteIndexEntryOp (
            string path,
            GLib.Bytes content,
            string? expected_oid,
            bool suppress_conflict
        ) {
            this.path = path;
            this.content = content;
            this.expected_oid = expected_oid;
            title = "Saving index";
            refresh_after = RefreshScope.STATUS;
            ok_summary = "Saved index entry";
            suppress_git_code = suppress_conflict ? (int) GitError.CONFLICT : -1;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.write_index_entry (session.info, path, content, expected_oid, ctx.cancellable);
        }
    }

    internal class CommitOp : RepoOp {
        public CommitRequest req { get; private set; }

        public CommitOp (CommitRequest req) {
            this.req = req;
            title = "Committing";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            commit_oid = yield backend.commit (session.info, req, ctx.cancellable);
        }

        public override string? success_summary (RepositorySession session) {
            return (commit_oid != null) ? "Committed %s".printf (commit_oid.short_hex ()) : null;
        }

        public override void annotate (OpOutcome outcome, RepositorySession session) {
            outcome.is_commit = true;
        }

        public override CommitRequest? next_commit_retry (
            CommitRequest? current,
            OpOutcomeKind outcome_kind,
            GLib.Error? err
        ) {
            if (outcome_kind == OpOutcomeKind.FAILED && err is GitError.HOOK_FAILED && !req.no_verify) {
                return req;
            }
            return null;
        }
    }
}
