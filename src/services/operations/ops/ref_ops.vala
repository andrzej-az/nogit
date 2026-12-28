using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class CreateBranchOp : RepoOp {
        private string name;
        private string start;
        private bool checkout;

        public CreateBranchOp (
            string name,
            string start,
            bool checkout,
            bool suppress_would_overwrite,
            bool suppress_all_errors
        ) {
            this.name = name;
            this.start = start;
            this.checkout = checkout;
            title = "Creating branch";
            refresh_after = checkout
                ? (RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS)
                : RefreshScope.REFS;
            ok_summary = checkout ? "Switched to %s".printf (name) : "Created branch %s".printf (name);
            suppress_git_code = suppress_would_overwrite ? (int) GitError.WOULD_OVERWRITE : -1;
            this.suppress_all_errors = suppress_all_errors;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.create_branch (session.info, name, start, checkout, ctx.cancellable);
        }
    }

    internal class SwitchToOp : RepoOp {
        private SwitchTarget target;

        public SwitchToOp (
            SwitchTarget target,
            bool suppress_would_overwrite,
            bool suppress_all_errors
        ) {
            this.target = target;
            title = "Switching branch";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE;
            ok_summary = "Switched";
            suppress_git_code = suppress_would_overwrite ? (int) GitError.WOULD_OVERWRITE : -1;
            // The interactive callers (the ones handling WOULD_OVERWRITE) offer the checkout
            // handoff for a branch that a race left open in another worktree.
            also_suppress_git_code = suppress_would_overwrite ? (int) GitError.CHECKED_OUT_ELSEWHERE : -1;
            this.suppress_all_errors = suppress_all_errors;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.switch_to (session.info, target, ctx.cancellable);
        }
    }

    internal class RenameBranchOp : RepoOp {
        private string old_name;
        private string new_name;

        public RenameBranchOp (string old_name, string new_name) {
            this.old_name = old_name;
            this.new_name = new_name;
            title = "Renaming branch";
            refresh_after = RefreshScope.HEAD | RefreshScope.REFS;
            ok_summary = "Renamed %s to %s".printf (old_name, new_name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.rename_branch (session.info, old_name, new_name, ctx.cancellable);
        }
    }

    internal class DeleteBranchOp : RepoOp {
        private string name;
        private bool force;

        public DeleteBranchOp (string name, bool force, bool suppress_not_fully_merged) {
            this.name = name;
            this.force = force;
            title = "Deleting branch";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Deleted branch %s".printf (name);
            suppress_git_code = suppress_not_fully_merged ? (int) GitError.NOT_FULLY_MERGED : -1;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.delete_branch (session.info, name, force, ctx.cancellable);
        }
    }

    internal class CreateTagOp : RepoOp {
        private string name;
        private string target;
        private string? message;

        public CreateTagOp (string name, string target, string? message) {
            this.name = name;
            this.target = target;
            this.message = message;
            title = "Creating tag";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Created tag %s".printf (name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.create_tag (session.info, name, target, message, ctx.cancellable);
        }
    }

    internal class RenameTagOp : RepoOp {
        private string old_name;
        private string new_name;

        public RenameTagOp (string old_name, string new_name) {
            this.old_name = old_name;
            this.new_name = new_name;
            title = "Renaming tag";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Renamed tag %s to %s".printf (old_name, new_name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.rename_tag (session.info, old_name, new_name, ctx.cancellable);
        }
    }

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
