using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class StashPushOp : RepoOp {
        private string? message;
        private bool include_untracked;
        private bool keep_index;

        public StashPushOp (
            string? message,
            bool include_untracked,
            bool keep_index,
            bool suppress_all_errors
        ) {
            this.message = message;
            this.include_untracked = include_untracked;
            this.keep_index = keep_index;
            title = "Saving stash";
            refresh_after = RefreshScope.STASHES | RefreshScope.STATUS;
            ok_summary = "Saved stash";
            this.suppress_all_errors = suppress_all_errors;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.stash_push (session.info, message, include_untracked, keep_index, ctx.cancellable);
        }
    }

    internal class StashPushPathsOp : RepoOp {
        private string? message;
        private Gee.List<string> paths;
        private bool include_untracked;

        public StashPushPathsOp (string? message, Gee.List<string> paths, bool include_untracked) {
            this.message = message;
            this.paths = paths;
            this.include_untracked = include_untracked;
            title = "Saving stash";
            refresh_after = RefreshScope.STASHES | RefreshScope.STATUS;
            ok_summary = paths.size == 1 ? "Stashed 1 file" : "Stashed %d files".printf (paths.size);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.stash_push_paths (session.info, message, paths, include_untracked, ctx.cancellable);
        }
    }

    internal class StashApplyOp : RepoOp {
        private int index;
        private bool pop;
        private Oid? expected_oid;

        public StashApplyOp (int index, bool pop, Oid? expected_oid) {
            this.index = index;
            this.pop = pop;
            this.expected_oid = expected_oid;
            title = pop ? "Popping stash" : "Applying stash";
            refresh_after = RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE;
            refresh_on_conflict_err = true;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            status = yield backend.stash_apply (session.info, index, pop, ctx.cancellable, expected_oid);
        }

        public override string? success_summary (RepositorySession session) {
            return status == OpStatus.CONFLICTS
                ? "Stash applied with conflicts"
                : (pop ? "Popped stash" : "Applied stash");
        }
    }

    internal class StashDropOp : RepoOp {
        private int index;
        private Oid? expected_oid;

        public StashDropOp (int index, Oid? expected_oid) {
            this.index = index;
            this.expected_oid = expected_oid;
            title = "Dropping stash";
            refresh_after = RefreshScope.STASHES | RefreshScope.STATUS;
            ok_summary = "Dropped stash";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.stash_drop (session.info, index, ctx.cancellable, expected_oid);
        }
    }
}
