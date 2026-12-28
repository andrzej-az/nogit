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

    internal class FormatPatchOp : RepoOp {
        private Gee.List<Oid?> commits;
        private GLib.File out_dir;
        public Gee.List<string> written { get; private set; default = new Gee.ArrayList<string> (); }

        public FormatPatchOp (Gee.List<Oid?> commits, GLib.File out_dir) {
            this.commits = commits;
            this.out_dir = out_dir;
            title = "Writing patches";
            job_kind = JobKind.READ;
            refresh_after = RefreshScope.NONE;
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            written = yield backend.format_patch (session.info, commits, out_dir, ctx.cancellable);
            ok_summary = (written.size == 1)
                ? "Wrote 1 patch to %s".printf (out_dir.get_parse_name ())
                : "Wrote %d patches to %s".printf (written.size, out_dir.get_parse_name ());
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

    internal class WorktreeAddOp : RepoOp {
        private WorktreeAddRequest req;
        private Gee.List<string>? copy_patterns;
        private string? color;

        public WorktreeAddOp (WorktreeAddRequest req, Gee.List<string>? copy_patterns, string? color) {
            this.req = req;
            this.copy_patterns = copy_patterns;
            this.color = color;
            title = "Creating worktree";
            refresh_after = RefreshScope.REFS | RefreshScope.CONFIG;
            ok_summary = "Created worktree";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            // The backend makes any missing parent folders (the fake one keeps folders in memory).
            yield backend.worktree_add (session.info, req, ctx.cancellable);
            if (copy_patterns != null && copy_patterns.size > 0 && session.info.work_tree != null) {
                var copier = new WorktreeFileCopier ();
                copier.copy (session.info.work_tree, req.path, copy_patterns, ctx.cancellable);
                if (copier.copied > 0) {
                    context_note = copier.copied == 1 ? "Copied 1 local file" : "Copied %d local files".printf (copier.copied);
                }
            }
            if (color != null && WorktreeColors.is_valid (color)) {
                // the admin name git gave the new worktree
                var ids = WorktreeParser.admin_ids_from (session.info.common_dir);
                string? id = ids.get (req.path.get_path () ?? "");
                if (id == null) {
                    foreach (var wt in yield backend_worktrees (session, ctx)) {
                        if ((wt.path.get_path () ?? "") == (req.path.get_path () ?? "")) {
                            id = wt.admin_id;
                        }
                    }
                }
                if (id != null && id != "") {
                    yield backend.set_config (session.info, WorktreeColors.config_key (id), color, ctx.cancellable);
                }
            }
        }

        private static async Gee.List<WorktreeInfo> backend_worktrees (RepositorySession session, JobContext ctx) throws GLib.Error {
            return yield session.backend.worktrees (session.info, ctx.cancellable);
        }
    }

    /** Initialises the submodules of another worktree of this repository (recursive, recorded commits). */
    internal class WorktreeSubmoduleInitOp : RepoOp {
        private string path;

        public WorktreeSubmoduleInitOp (string path, bool interactive) {
            this.path = path;
            title = "Initialising submodules in worktree";
            refresh_after = RefreshScope.NONE;
            ok_summary = "Initialised submodules in worktree";
            job_kind = JobKind.NETWORK;
            network_env = new NetworkEnv () { interactive = interactive };
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield WorktreeSubmodules.init_update (session.backend, backend, GLib.File.new_for_path (path),
                                                  network_env, new JobProgressSink (ctx), ctx.cancellable);
        }
    }

    /**
     * `git stash push --include-untracked` inside another worktree (D8: "Stash them first" in
     * the Remove Worktree dialog). The stash list is shared by all worktrees, so it shows up
     * in this window's stashes straight away.
     */
    internal class WorktreeStashOp : RepoOp {
        private string path;
        private string? message;

        public WorktreeStashOp (string path, string? message) {
            this.path = path;
            this.message = message;
            title = "Stashing changes in worktree";
            refresh_after = RefreshScope.STASHES;
            ok_summary = "Stashed changes in worktree";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var info = yield session.backend.open (GLib.File.new_for_path (path), ctx.cancellable);
            try {
                yield backend.stash_push (info, message, true, false, ctx.cancellable);
            } finally {
                session.backend.close (info);
            }
        }
    }

    internal class WorktreeMoveOp : RepoOp {
        private string from;
        private string to;

        public WorktreeMoveOp (string from, string to) {
            this.from = from;
            this.to = to;
            title = "Moving worktree";
            refresh_after = RefreshScope.REFS;
            ok_summary = "Moved worktree";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.worktree_move (
                session.info,
                GLib.File.new_for_path (from),
                GLib.File.new_for_path (to),
                ctx.cancellable
            );
        }
    }

    internal class WorktreeLockOp : RepoOp {
        private string path;
        private bool lock;
        private string? reason;

        public WorktreeLockOp (string path, bool lock, string? reason) {
            this.path = path;
            this.lock = lock;
            this.reason = reason;
            title = lock ? "Locking worktree" : "Unlocking worktree";
            refresh_after = RefreshScope.REFS;
            ok_summary = lock ? "Locked worktree" : "Unlocked worktree";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var file = GLib.File.new_for_path (path);
            if (lock) {
                yield backend.worktree_lock (session.info, file, reason, ctx.cancellable);
            } else {
                yield backend.worktree_unlock (session.info, file, ctx.cancellable);
            }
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
