using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * Initialises the submodules of a newly made worktree (recursive, at the recorded commits).
     * Shared by the New Worktree operation and agent worktrees.
     */
    internal class WorktreeSubmodules : GLib.Object {
        public static async void init_update (
            GitBackend backend,
            GitOperations ops,
            GLib.File worktree_dir,
            NetworkEnv? env,
            ProgressSink? sink,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var wt_info = yield backend.open (worktree_dir, c);
            try {
                yield ops.submodule_init_update (
                    wt_info, null, true, true, SubmoduleUpdateMode.RECORDED, 0, sink, c, env
                );
            } finally {
                backend.close (wt_info);
            }
        }
    }

    /** A queued job running {@link WorktreeSubmodules.init_update}, with its own credentials prompt token. */
    internal class SubmoduleInitWorktreeJob : Job {
        private RepositorySession repo;
        private GLib.File worktree_dir;

        public SubmoduleInitWorktreeJob (RepositorySession repo, GLib.File worktree_dir,
                                         string title = "Initialising submodules in worktree") {
            base (title, JobKind.NETWORK, repo.repo_key, true);
            this.repo = repo;
            this.worktree_dir = worktree_dir;
        }

        public override async void run (JobContext ctx) throws GLib.Error {
            string? issued_tok = null;
            NetworkEnv? env = repo.credentials != null
                ? repo.credentials.prepare_network_env (true, repo.repo_key, ctx.cancellable, out issued_tok)
                : new NetworkEnv () { interactive = true };
            try {
                yield WorktreeSubmodules.init_update (repo.backend, repo.git_operations, worktree_dir,
                                                      env, new JobProgressSink (ctx), ctx.cancellable);
            } finally {
                if (issued_tok != null && repo.credentials != null) {
                    repo.credentials.askpass.revoke_token (issued_tok);
                }
            }
        }
    }
}
