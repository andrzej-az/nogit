using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class SubmoduleUpdateOp : RepoOp {
        private string? path;
        private bool init;
        private bool recursive;

        public SubmoduleUpdateOp (string? path, bool init, bool recursive) {
            this.path = path;
            this.init = init;
            this.recursive = recursive;
            title = (path != null && path != "")
                ? "Updating submodule %s".printf (path)
                : "Updating submodules";
            refresh_after = RefreshScope.ALL;
            ok_summary = "Updated submodules";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_update (session.info, path, init, recursive, ctx.cancellable);
        }
    }

    internal class SubmoduleSyncOp : RepoOp {
        private string? path;
        private bool recursive;

        public SubmoduleSyncOp (string? path, bool recursive) {
            this.path = path;
            this.recursive = recursive;
            title = "Syncing submodule URLs";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Synced submodule URLs";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_sync (session.info, path, recursive, ctx.cancellable);
        }
    }

    internal class SubmoduleAbsorbOp : RepoOp {
        private string? path;

        public SubmoduleAbsorbOp (string? path) {
            this.path = path;
            title = "Absorbing embedded submodule .git directories";
            refresh_after = RefreshScope.ALL;
            ok_summary = "Absorbed submodule .git directories";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_absorbgitdirs (session.info, path, ctx.cancellable);
        }
    }

    internal class SubmoduleSetUrlOp : RepoOp {
        private string path;
        private string url;

        public SubmoduleSetUrlOp (string path, string url) {
            this.path = path;
            this.url = url;
            title = "Updating submodule URL";
            refresh_after = RefreshScope.ALL;
            ok_summary = "Updated submodule URL";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_set_url (session.info, path, url, ctx.cancellable);
        }
    }

    internal class SubmoduleInitUpdateOp : RepoOp {
        private SubmoduleUpdateRequest req;

        public SubmoduleInitUpdateOp (SubmoduleUpdateRequest req) {
            this.req = req;
            title = (req.paths != null && req.paths.length == 1)
                ? "Updating submodule %s".printf (req.paths[0])
                : "Updating submodules";
            refresh_after = RefreshScope.ALL;
            ok_summary = "Updated submodules";
            job_kind = JobKind.NETWORK;
            network_env = new NetworkEnv () { interactive = req.interactive };
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            yield backend.submodule_init_update (
                session.info, req.paths, req.init, req.recursive,
                req.mode, req.jobs, sink, ctx.cancellable, network_env
            );
        }
    }

    internal class SubmoduleAddOp : RepoOp {
        private string url;
        private string path;
        private string? branch;
        private bool recursive;

        public SubmoduleAddOp (
            string url,
            string path,
            string? branch,
            bool recursive,
            bool interactive
        ) {
            this.url = url;
            this.path = path;
            this.branch = branch;
            this.recursive = recursive;
            title = "Adding submodule %s".printf (path);
            refresh_after = RefreshScope.ALL;
            ok_summary = "Added submodule %s".printf (path);
            job_kind = JobKind.NETWORK;
            network_env = new NetworkEnv () { interactive = interactive };
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            var sink = new JobProgressSink (ctx);
            yield backend.submodule_add (
                session.info, url, path, branch, null,
                recursive, sink, ctx.cancellable, network_env
            );
        }
    }

    internal class SubmoduleDeinitOp : RepoOp {
        private string path;
        private bool force;

        public SubmoduleDeinitOp (string path, bool force) {
            this.path = path;
            this.force = force;
            title = "Deinitialising submodule %s".printf (path);
            refresh_after = RefreshScope.ALL;
            ok_summary = "Deinitialised submodule %s".printf (path);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_deinit (session.info, path, force, ctx.cancellable);
        }
    }

    internal class SubmoduleRemoveOp : RepoOp {
        private string path;
        private bool force;
        private bool delete_module_dir;

        public SubmoduleRemoveOp (string path, bool force, bool delete_module_dir) {
            this.path = path;
            this.force = force;
            this.delete_module_dir = delete_module_dir;
            title = "Removing submodule %s".printf (path);
            refresh_after = RefreshScope.ALL;
            ok_summary = "Removed submodule %s".printf (path);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_remove (session.info, path, force, delete_module_dir, ctx.cancellable);
        }
    }

    internal class SubmoduleSetBranchOp : RepoOp {
        private string path;
        private string? branch;

        public SubmoduleSetBranchOp (string path, string? branch) {
            this.path = path;
            this.branch = branch;
            title = "Updating submodule branch";
            refresh_after = RefreshScope.ALL;
            ok_summary = "Updated submodule branch";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.submodule_set_branch (session.info, path, branch, ctx.cancellable);
        }
    }

    internal class DeleteSubmoduleModulesDirOp : RepoOp {
        private string modules_dir_path;
        private bool allow_permanent;

        public DeleteSubmoduleModulesDirOp (string modules_dir_path, bool allow_permanent) {
            this.modules_dir_path = modules_dir_path;
            this.allow_permanent = allow_permanent;
            title = "Deleting submodule cache";
            refresh_after = RefreshScope.SUBMODULES;
            ok_summary = allow_permanent
                ? "Deleted .git/modules cache"
                : "Moved .git/modules cache to Trash";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            string? common_path = session.info.common_dir.get_path ();
            if (common_path == null || modules_dir_path.strip () == "") {
                throw new GitError.VALIDATION ("Invalid .git/modules path.");
            }
            string canon_root = PathUtil.canonical_path (GLib.Path.build_filename (common_path, "modules"));
            string canon_target = PathUtil.canonical_path (modules_dir_path);
            string root_prefix = canon_root.has_suffix ("/") ? canon_root : canon_root + "/";
            if (!canon_target.has_prefix (root_prefix) || canon_target == canon_root) {
                throw new GitError.VALIDATION ("Refusing to delete path outside .git/modules/: %s", canon_target);
            }
            var mod_file = GLib.File.new_for_path (canon_target);
            var trash = session.trash_service ?? new GioTrashService ();
            if (allow_permanent) {
                yield trash.delete_permanently (mod_file, ctx.cancellable);
            } else {
                yield trash.trash (mod_file, ctx.cancellable);
            }
        }
    }

    internal class ResolveSubmoduleConflictOp : RepoOp {
        private string path;
        private Oid oid;
        private bool checkout_in_submodule;

        public ResolveSubmoduleConflictOp (string path, Oid oid, bool checkout_in_submodule) {
            this.path = path;
            this.oid = oid;
            this.checkout_in_submodule = checkout_in_submodule;
            title = "Resolving submodule %s".printf (path);
            refresh_after = RefreshScope.ALL;
            ok_summary = "Resolved submodule %s".printf (path);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.resolve_submodule_conflict (session.info, path, oid, checkout_in_submodule, ctx.cancellable);
        }
    }
}
