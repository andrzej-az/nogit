using NoGit.Core;

namespace NoGit.Git {

    /** Marker: a backend that answers from memory (fixtures), not from git. Agents use the fake provider with it. */
    public interface InMemoryBackend : GLib.Object {
    }

    public interface CommitSink : GLib.Object {
        public abstract void commits (Gee.List<Commit> batch);
    }

    /** Optional fast-path sink that consumes raw NUL-delimited fields without building Commit objects. */
    public interface RawCommitSink : CommitSink {
        public abstract void raw_commit_records (string[] records, int start, int count, int stride) throws GitError;
    }

    /** Backpressure handle for `GitBackend.log_stream`: pausing stops reading stdout so git blocks. */
    public class LogStream : GLib.Object {
        public bool paused { get; private set; default = false; }
        private GLib.SourceFunc? waiter_cb = null;
        private GLib.Cancellable? waiter_cancel = null;
        private ulong cancel_id = 0;

        public void pause () {
            paused = true;
        }

        public void resume () {
            if (!paused) {
                return;
            }
            paused = false;
            wake ();
        }

        private void wake () {
            if (waiter_cancel != null && cancel_id != 0) {
                waiter_cancel.disconnect (cancel_id);
                cancel_id = 0;
            }
            waiter_cancel = null;
            if (waiter_cb != null) {
                var fn = (owned) waiter_cb;
                waiter_cb = null;
                fn ();
            }
        }

        public async void wait_resumed (GLib.Cancellable? cancellable) throws GLib.Error {
            if (!paused) {
                return;
            }
            if (cancellable != null && cancellable.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Stream cancelled while paused");
            }
            waiter_cancel = cancellable;
            if (cancellable != null) {
                cancel_id = cancellable.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        wake ();
                        return GLib.Source.REMOVE;
                    });
                });
            }
            waiter_cb = wait_resumed.callback;
            yield;
            if (cancellable != null && cancellable.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Stream cancelled while paused");
            }
        }
    }

    public interface GitBackend : GLib.Object {
        public abstract async RepoInfo open (GLib.File path, GLib.Cancellable? c = null) throws Error;
        public abstract async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async OperationState operation_state (RepoInfo r, StatusSnapshot? status, GLib.Cancellable? c = null) throws Error;
        public abstract async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error;
        public abstract async void log_stream (RepoInfo r, LogQuery q, CommitSink sink, LogStream? stream_ctl, GLib.Cancellable? c = null) throws Error;
        public abstract async bool is_ancestor_of_any (RepoInfo r, Oid commit, string[] tips, GLib.Cancellable? c = null) throws Error;
        /** Full names of the local and remote-tracking branches whose history contains `commit`. */
        public abstract async Gee.List<string> refs_containing (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws Error;
        public abstract async CommitDetails commit_details (RepoInfo r, Oid id, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws Error;
        public abstract async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async int64 object_size (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.List<SubmoduleInfo> submodules (RepoInfo r, GLib.Cancellable? c = null) throws Error;
        public abstract async Gee.HashMap<string, SubmoduleFlags> submodule_child_flags (
            RepoInfo r,
            string parent_sub_path,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async Gee.List<SubmoduleRisk> inspect_submodule_risks (
            RepoInfo r,
            string[]? paths = null,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async Gee.List<Commit> submodule_commit_log (
            RepoInfo r,
            string sub_path,
            Oid? from_oid,
            Oid? to_oid,
            int max_count = 101,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async Gee.List<Commit> submodule_recent_commits (
            RepoInfo r,
            string sub_path,
            int max_count = 50,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async Gee.List<string> unpushed_submodule_pointers (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async Gee.List<string> submodule_unpushed_branches (
            RepoInfo r,
            string modules_dir_path,
            GLib.Cancellable? c = null
        ) throws Error;
        public abstract async bool is_path_ignored (
            RepoInfo r,
            string path,
            GLib.Cancellable? c = null
        ) throws Error;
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
        public abstract async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws Error;
        /** Commits on local branch `branch` that no remote-tracking branch has (`rev-list --count refs/heads/<branch> --not --remotes`). */
        public abstract async int count_unpushed (RepoInfo r, string branch, GLib.Cancellable? c = null) throws Error;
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
        /**
         * Renames `from` to `to` (both repository-relative). A tracked file goes through `git mv`,
         * so the rename is staged; an untracked file is only renamed on disk. Fails when `to`
         * already exists.
         */
        public abstract async void move_path (RepoInfo r, string from, string to, GLib.Cancellable? c = null) throws GLib.Error;
        /**
         * Removes tracked `paths` from the index (`git rm`). With `keep_files` the files stay in
         * the work tree as untracked files; without it they are deleted, local changes included.
         */
        public abstract async void remove_paths (RepoInfo r, Gee.List<string> paths, bool keep_files, GLib.Cancellable? c = null) throws GLib.Error;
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
        /** Moves tag `old_name` to `new_name` in one ref transaction; an annotated tag keeps its tag object. */
        public abstract async void rename_tag (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error;
        /** Stashes only the changes of `paths` (staged and unstaged); the other changes stay. */
        public abstract async void stash_push_paths (RepoInfo r, string? message, Gee.List<string> paths, bool include_untracked, GLib.Cancellable? c = null) throws GLib.Error;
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
        public abstract async void clear_autostash_marker (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error;
        /** Replaces every local value of multi-valued `key` with `values` (none: unset). */
        public abstract async void set_config_values (RepoInfo r, string key, string[] values, GLib.Cancellable? c = null) throws GLib.Error;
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
        public abstract async void worktree_add (RepoInfo r, WorktreeAddRequest req, GLib.Cancellable? c = null) throws GLib.Error;
        /** `git worktree move`: moves the linked worktree at `from` to `to` (which must not exist). */
        public abstract async void worktree_move (RepoInfo r, GLib.File from, GLib.File to, GLib.Cancellable? c = null) throws GLib.Error;
        /** `git worktree lock`, so prune and remove leave it alone; `reason` is optional. */
        public abstract async void worktree_lock (RepoInfo r, GLib.File path, string? reason = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void worktree_unlock (RepoInfo r, GLib.File path, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void worktree_remove (RepoInfo r, GLib.File path, bool force = false, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void worktree_prune (RepoInfo r, GLib.File? only_under_prefix = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void write_commit_graph (RepoInfo r, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error;
        /**
         * Writes one mailbox patch per commit into `out_dir` (`git format-patch`), numbered in
         * the given order from 0001; merge commits are skipped. Returns the written paths.
         */
        public abstract async Gee.List<string> format_patch (RepoInfo r, Gee.List<Oid?> commits, GLib.File out_dir, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void start_maintenance (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async bool test_untracked_cache (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void rebuild_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void submodule_update (RepoInfo r, string? path = null, bool init = true, bool recursive = true, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void submodule_sync (RepoInfo r, string? path = null, bool recursive = true, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void submodule_absorbgitdirs (RepoInfo r, string? path = null, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void submodule_set_url (RepoInfo r, string path, string url, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async void submodule_init_update (
            RepoInfo r,
            string[]? paths = null,
            bool init = true,
            bool recursive = true,
            SubmoduleUpdateMode mode = SubmoduleUpdateMode.RECORDED,
            int jobs = 0,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error;
        public abstract async void submodule_add (
            RepoInfo r,
            string url,
            string path,
            string? branch = null,
            string? name = null,
            bool recursive = true,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error;
        public abstract async void submodule_deinit (
            RepoInfo r,
            string path,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error;
        public abstract async void submodule_remove (
            RepoInfo r,
            string path,
            bool force = false,
            bool delete_module_dir = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error;
        public abstract async void submodule_set_branch (
            RepoInfo r,
            string path,
            string? branch,
            GLib.Cancellable? c = null
        ) throws GLib.Error;
        public abstract async void resolve_submodule_conflict (
            RepoInfo r,
            string path,
            Oid oid,
            bool checkout_in_submodule = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error;
    }
}
