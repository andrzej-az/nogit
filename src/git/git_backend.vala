using NoGit.Core;

namespace NoGit.Git {

    public interface CommitSink : GLib.Object {
        public abstract void commits (Gee.List<Commit> batch);
    }

    public interface GitBackend : GLib.Object {
        public abstract async RepoInfo open (GLib.File path, GLib.Cancellable? c = null) throws Error;
        public abstract async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error;
        public abstract async CommitDetails commit_details (RepoInfo r, Oid id, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws Error;
        public abstract async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<ReflogEntry> reflog (RepoInfo r, string refname, int max, GLib.Cancellable? c = null) throws Error;
        public abstract async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract void close (RepoInfo r);
    }

    /* Declared now so Stage 5 does not reshape GitBackend; no implementation in Stage 2. */
    public interface GitOperations : GLib.Object {
    }
}
