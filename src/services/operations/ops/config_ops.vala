using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    internal class SetConfigOp : RepoOp {
        private string key;
        private string? val;

        public SetConfigOp (string key, string? val) {
            this.key = key;
            this.val = val;
            title = "Saving setting";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Saved settings";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.set_config (session.info, key, val, ctx.cancellable);
        }
    }

    internal class SetConfigValuesOp : RepoOp {
        private string key;
        private string[] values;

        public SetConfigValuesOp (string key, string[] values) {
            this.key = key;
            this.values = values;
            title = "Saving setting";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Saved settings";
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.set_config_values (session.info, key, values, ctx.cancellable);
        }
    }

    internal class RemoteAddOp : RepoOp {
        private string name;
        private string url;

        public RemoteAddOp (string name, string url) {
            this.name = name;
            this.url = url;
            title = "Adding remote";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Added remote %s".printf (name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.remote_add (session.info, name, url, ctx.cancellable);
        }
    }

    internal class RemoteRenameOp : RepoOp {
        private string old_name;
        private string new_name;

        public RemoteRenameOp (string old_name, string new_name) {
            this.old_name = old_name;
            this.new_name = new_name;
            title = "Renaming remote";
            refresh_after = RefreshScope.CONFIG | RefreshScope.REFS;
            ok_summary = "Renamed remote %s".printf (old_name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.remote_rename (session.info, old_name, new_name, ctx.cancellable);
        }
    }

    internal class RemoteRemoveOp : RepoOp {
        private string name;

        public RemoteRemoveOp (string name) {
            this.name = name;
            title = "Removing remote";
            refresh_after = RefreshScope.CONFIG | RefreshScope.REFS;
            ok_summary = "Removed remote %s".printf (name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.remote_remove (session.info, name, ctx.cancellable);
        }
    }

    internal class RemoteSetUrlOp : RepoOp {
        private string name;
        private string url;

        public RemoteSetUrlOp (string name, string url) {
            this.name = name;
            this.url = url;
            title = "Updating remote";
            refresh_after = RefreshScope.CONFIG;
            ok_summary = "Updated remote %s".printf (name);
        }

        public override async void execute (
            GitOperations backend,
            RepositorySession session,
            JobContext ctx
        ) throws GLib.Error {
            yield backend.remote_set_url (session.info, name, url, ctx.cancellable);
        }
    }
}
