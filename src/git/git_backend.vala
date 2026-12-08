using NoGit.Core;

namespace NoGit.Git {

    public interface CommitSink : GLib.Object {
        public abstract void commits (Gee.List<Commit> batch);
    }

    public interface GitBackend : GLib.Object {
        public abstract async RepoInfo open (GLib.File path, GLib.Cancellable? c = null) throws Error;
        public abstract async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async OperationState operation_state (RepoInfo r, StatusSnapshot? status, GLib.Cancellable? c = null) throws Error;
        public abstract async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error;
        public abstract async CommitDetails commit_details (RepoInfo r, Oid id, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws Error;
        public abstract async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async string? index_entry_oid (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<ReflogEntry> reflog (RepoInfo r, string refname, int max, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.Set<string> recyclable_commits (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async int conflict_marker_size (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error;
        public abstract async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async ConfigSnapshot global_config (GLib.Cancellable? c = null) throws Error;
        public abstract async string? read_git_file (RepoInfo r, string name, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<WorktreeInfo> worktrees (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<Commit> line_history (RepoInfo r, string revision, string path, int start_line, int end_line, bool follow_renames = true, int max_count = 100, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<CommitDetails> pickaxe (RepoInfo r, PickaxeQuery q, GLib.Cancellable? c = null) throws Error;
        public abstract void close (RepoInfo r);

        public virtual async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws Error {
            var q = new LogQuery ();
            q.revisions.add (range);
            var cnt = new CountCommitSink ();
            yield log (r, q, cnt, c);
            return cnt.count;
        }
    }

    private class CountCommitSink : GLib.Object, CommitSink {
        public int count = 0;
        public void commits (Gee.List<Commit> batch) {
            count += batch.size;
        }
    }

    public interface GitOperations : GLib.Object {
        public abstract async void refresh_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stage_all (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void unstage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error;
        /**
         * Restores `paths` in the work tree from the index (or, with `include_staged`, index and
         * work tree from HEAD). Never deletes a file: paths that are staged but not in HEAD are only
         * unstaged and returned, so the caller can move them to the trash. Untracked paths are not
         * touched (the caller trashes those too).
         */
        public abstract async Gee.List<string> discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error;
        /** `patch` is raw bytes: file content need not be UTF-8. */
        public abstract async void apply_patch (RepoInfo r, GLib.Bytes patch, ApplyTarget target, bool reverse, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void write_index_entry (RepoInfo r, string path, GLib.Bytes content, string? expected_oid = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error;
        public abstract async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error;
        public abstract async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult merge (RepoInfo r, MergeRequest req, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult rebase (RepoInfo r, RebaseRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult cherry_pick (RepoInfo r, CherryPickRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult revert_many (RepoInfo r, RevertRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult continue_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async SequenceResult skip_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void resolve_conflict (RepoInfo r, string path, ConflictResolution resolution, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void restore_conflict (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async Gee.ArrayList<Gee.ArrayList<string>?> conflict_base_regions (RepoInfo r, ConflictEntry entry, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public virtual async void clear_autostash_marker (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {}
        public abstract async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void fetch (RepoInfo r, FetchRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error;
        public abstract async PullResult pull_integrate (RepoInfo r, PullRequest req, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async PullResult pull (RepoInfo r, PullRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error;
        public abstract async PushResult push (RepoInfo r, PushRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error;
        public abstract async PushResult push_delete (RepoInfo r, string remote, string ref_name, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error;
        public abstract async RepoInfo clone (CloneRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error;
        public abstract async void worktree_add (RepoInfo r, GLib.File path, string branch_name, string? start_point = null, bool create_branch = true, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void worktree_remove (RepoInfo r, GLib.File path, bool force = false, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void worktree_prune (RepoInfo r, GLib.File? only_under_prefix = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error;
    }
}
