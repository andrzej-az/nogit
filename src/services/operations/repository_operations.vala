using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    /**
     * Single entry point for all local repository write operations on a {@link RepositorySession}.
     * Every method schedules a serialized {@link OperationJob} on {@link JobQueue}, records
     * before/after HEAD in {@link OperationLog}, refreshes only the touched scopes, and emits
     * {@link operation_finished}.
     */
    public class RepositoryOperations : GLib.Object {
        /*
         * Held weakly: the session owns this object (`session.operations`), so a strong
         * reference back would keep every closed session alive.
         */
        private GLib.WeakRef session_ref;
        public RepositorySession? session { owned get { return session_ref.get () as RepositorySession; } }
        public string repo_key { get; construct; }
        public GitOperations backend { get; construct; }
        public JobQueue? job_queue { get; construct; }
        public CredentialService? credentials { get; construct; }
        public OperationLog log { get; private set; }

        public bool busy { get; private set; default = false; }
        public string? current_operation_title { get; private set; default = null; }
        public bool network_busy { get; private set; default = false; }

        private int active_count = 0;
        private int active_network_count = 0;
        private CommitRequest? last_failed_commit_req = null;
        private RepoOp? last_failed_remote = null;
        private PullRequest? last_failed_pull_req = null;

        public bool can_retry_commit_without_hooks {
            get { return last_failed_commit_req != null; }
        }

        public bool can_retry_remote_op {
            get { return last_failed_remote != null || last_failed_pull_req != null; }
        }

        public signal void operation_finished (OpOutcome outcome);

        public RepositoryOperations (RepositorySession session,
                                     GitOperations backend,
                                     JobQueue? job_queue = null,
                                     CredentialService? credentials = null) {
            Object (repo_key: session.repo_key, backend: backend, job_queue: job_queue, credentials: credentials);
            session_ref = GLib.WeakRef (session);
        }

        construct {
            log = new OperationLog ();
        }

        /*
         * Holds neither the owner nor the session: jobs stay in the job history, and the session
         * comes from the job context while the job runs.
         */
        private class RepoOpJob : OperationJob {
            private GitOperations backend;
            private RepoOp op;

            public Oid? head_before { get; private set; }

            /** Emitted on the main loop when the job starts running (after waiting in the queue). */
            public signal void started ();

            public RepoOpJob (RepositoryOperations owner, RepoOp op) {
                base (op.title, owner.repo_key, op.refresh_after, op.user_visible, op.job_kind);
                this.backend = owner.backend;
                this.op = op;
                this.write_cancel_noun = op.cancel_noun;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                var s = ctx.session;
                if (s == null || s.closed) {
                    throw new GitError.FAILED ("The repository was closed");
                }
                head_before = s.head != null ? s.head.oid : null;
                started ();
                yield op.execute (backend, s, ctx);
            }
        }

        private async OpOutcome run (RepoOp op) {
            var session = this.session;   // strong for the duration of the operation
            if (session == null || session.closed) {
                var closed_outcome = new OpOutcome (OpOutcomeKind.FAILED, op.title, OpStatus.OK,
                                                    new GitError.FAILED ("The repository was closed"));
                operation_finished (closed_outcome);
                return closed_outcome;
            }
            if (op.job_kind == JobKind.NETWORK) {
                active_network_count++;
                if (!network_busy) {
                    network_busy = true;
                }
            } else {
                active_count++;
                if (!busy) {
                    busy = true;
                }
                if (current_operation_title == null) {
                    current_operation_title = op.title;   // the running one takes over in `started`
                }
            }

            Oid? fallback_head = session.head != null ? session.head.oid : null;
            op.before_run (session);
            GLib.Error? op_err = null;
            bool cancelled = false;

            var job = new RepoOpJob (this, op);
            string? issued_token = null;
            if (op.job_kind == JobKind.NETWORK) {
                bool interactive = (op.network_env == null || op.network_env.interactive);
                if (credentials != null) {
                    op.network_env = credentials.prepare_network_env (
                        interactive,
                        session.repo_key,
                        job.get_cancellable (),
                        out issued_token
                    );
                } else if (!interactive) {
                    op.network_env = new NetworkEnv () { interactive = false };
                }
            }
            var self_ref = GLib.WeakRef (this);
            string job_title = op.title;
            ulong started_id = 0;
            if (op.job_kind != JobKind.NETWORK) {
                started_id = job.started.connect (() => {
                    var self = self_ref.get () as RepositoryOperations;
                    if (self != null) {
                        self.current_operation_title = job_title;
                    }
                });
            }

            if (job_queue != null) {
                try {
                    var state = yield job_queue.submit_and_wait (job, session);
                    if (state == JobState.CANCELLED) {
                        cancelled = true;
                    }
                } catch (GLib.IOError.CANCELLED e) {
                    cancelled = true;
                    op_err = e;
                } catch (GLib.Error e) {
                    op_err = e;
                }
            } else {
                var ctx = new JobContext (job.get_cancellable (), session);
                if (op.job_kind == JobKind.WRITE) {
                    session.suspend_watcher ();
                }
                try {
                    yield job.run (ctx);
                } catch (GLib.IOError.CANCELLED e) {
                    cancelled = true;
                    op_err = e;
                } catch (GLib.Error e) {
                    op_err = e;
                }
                if (op.job_kind == JobKind.WRITE) {
                    session.resume_watcher (op.refresh_after);
                } else if (op_err == null && !cancelled && op.refresh_after != RefreshScope.NONE) {
                    session.request_refresh (op.refresh_after);
                }
            }

            if (started_id != 0) {
                job.disconnect (started_id);   // the job outlives this call in the job history
            }
            if (credentials != null && issued_token != null) {
                credentials.askpass.revoke_token (issued_token);
                issued_token = null;
            }

            bool should_refresh = !session.closed && op.refresh_after != RefreshScope.NONE
                && (op_err == null
                    || (cancelled && op.job_kind == JobKind.WRITE)
                    || (op.refresh_on_conflict_err
                        && (op_err is GitError.STASH_CONFLICT || op_err is GitError.STASH_UNTRACKED_EXISTS)));
            if (should_refresh) {
                yield session.refresh_now (op.refresh_after);
            }

            Oid? head_before = job.head_before ?? fallback_head;
            Oid? head_after = session.head != null ? session.head.oid : head_before;

            OpOutcomeKind outcome_kind;
            if (cancelled) {
                outcome_kind = OpOutcomeKind.CANCELLED;
            } else if (op_err != null) {
                outcome_kind = OpOutcomeKind.FAILED;
            } else {
                outcome_kind = OpOutcomeKind.OK;
            }

            string? final_summary = (outcome_kind == OpOutcomeKind.OK) ? op.success_summary (session) : null;

            log.record (new OperationRecord (op.title, head_before, head_after, outcome_kind));

            last_failed_commit_req = op.next_commit_retry (last_failed_commit_req, outcome_kind, op_err);

            if (op.job_kind == JobKind.NETWORK) {
                active_network_count--;
                if (active_network_count <= 0) {
                    active_network_count = 0;
                    network_busy = false;
                }
            } else {
                active_count--;
                if (active_count <= 0) {
                    active_count = 0;
                    busy = false;
                    current_operation_title = null;
                }
            }

            var outcome = new OpOutcome (
                outcome_kind,
                op.title,
                op.status,
                op_err,
                op.commit_oid,
                head_before,
                head_after,
                final_summary
            );
            outcome.server_messages = op.server_messages;
            outcome.push_result = op.push_result;
            outcome.pull_result = op.pull_result;
            outcome.sequence_result = op.sequence_result;
            outcome.context_note = op.context_note;
            op.annotate (outcome, session);

            if (op.user_visible && (op.retry_pull_request != null || op.retryable_remote)) {
                if (outcome_kind == OpOutcomeKind.FAILED && op_err != null && !op.suppress_all_errors) {
                    clear_last_failed_remote ();
                    var pull_retry = op.retry_pull_request;
                    if (pull_retry != null) {
                        last_failed_pull_req = pull_retry;
                    } else {
                        last_failed_remote = op;
                    }
                } else if (outcome_kind == OpOutcomeKind.OK) {
                    clear_last_failed_remote ();
                }
            }

            if (op.suppress_all_errors) {
                outcome.mark_error_suppressed ();
            } else {
                if (op.suppress_git_code >= 0) {
                    outcome.suppress_git_code (op.suppress_git_code);
                }
                if (op.also_suppress_git_code >= 0) {
                    outcome.suppress_git_code (op.also_suppress_git_code);
                }
            }
            operation_finished (outcome);
            return outcome;
        }

        public async OpOutcome refresh_index () {
            return yield run (new RefreshIndexOp ());
        }

        public async OpOutcome stage (Gee.List<string> paths) {
            return yield run (new StageOp (paths));
        }

        public async OpOutcome stage_all () {
            return yield run (new StageAllOp ());
        }

        public async OpOutcome unstage (Gee.List<string> paths) {
            return yield run (new UnstageOp (paths));
        }

        public async OpOutcome? unstage_all () {
            var s = session;
            if (s == null || s.status == null) {
                return null;
            }
            var paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var e in s.status.entries) {
                if (!e.staged) {
                    continue;
                }
                if (seen.add (e.path)) {
                    paths.add (e.path);
                }
                if (e.orig_path != null && e.orig_path != "" && seen.add (e.orig_path)) {
                    paths.add (e.orig_path);
                }
            }
            if (paths.size == 0) {
                return null;
            }
            return yield unstage (paths);
        }

        public async OpOutcome discard (Gee.List<string> paths, bool include_staged) {
            return yield run (new DiscardOp (paths, include_staged));
        }

        public async OpOutcome apply_patch (GLib.Bytes patch, ApplyTarget target, bool reverse) {
            return yield run (new ApplyPatchOp (patch, target, reverse));
        }

        public async OpOutcome write_index_entry (
            string path,
            GLib.Bytes content,
            string? expected_oid = null,
            bool suppress_conflict = false
        ) {
            return yield run (new WriteIndexEntryOp (path, content, expected_oid, suppress_conflict));
        }

        public async OpOutcome commit (CommitRequest req) {
            return yield run (new CommitOp (req));
        }

        public async OpOutcome? retry_commit_without_hooks () {
            var prev = last_failed_commit_req;
            if (prev == null) {
                return null;
            }
            last_failed_commit_req = null;
            var retry_req = new CommitRequest () {
                message = prev.message,
                amend = prev.amend,
                sign_off = prev.sign_off,
                no_verify = true,
                author = prev.author,
                only_paths = prev.only_paths
            };
            return yield commit (retry_req);
        }

        public async OpOutcome create_branch (
            string name,
            string start,
            bool checkout,
            bool suppress_would_overwrite = false,
            bool suppress_all_errors = false
        ) {
            return yield run (new CreateBranchOp (name, start, checkout, suppress_would_overwrite, suppress_all_errors));
        }

        public async OpOutcome switch_to (
            SwitchTarget target,
            bool suppress_would_overwrite = false,
            bool suppress_all_errors = false
        ) {
            return yield run (new SwitchToOp (target, suppress_would_overwrite, suppress_all_errors));
        }

        public async OpOutcome rename_branch (string old_name, string new_name) {
            return yield run (new RenameBranchOp (old_name, new_name));
        }

        public async OpOutcome delete_branch (string name, bool force, bool suppress_not_fully_merged = false) {
            return yield run (new DeleteBranchOp (name, force, suppress_not_fully_merged));
        }

        public async OpOutcome create_tag (string name, string target, string? message) {
            return yield run (new CreateTagOp (name, target, message));
        }

        public async OpOutcome delete_tag (string name) {
            return yield run (new DeleteTagOp (name));
        }

        public async OpOutcome rename_tag (string old_name, string new_name) {
            return yield run (new RenameTagOp (old_name, new_name));
        }

        public async OpOutcome stash_push (string? message, bool include_untracked, bool keep_index, bool suppress_all_errors = false) {
            return yield run (new StashPushOp (message, include_untracked, keep_index, suppress_all_errors));
        }

        public async OpOutcome stash_push_paths (string? message, Gee.List<string> paths, bool include_untracked) {
            return yield run (new StashPushPathsOp (message, paths, include_untracked));
        }

        public async OpOutcome move_path (string from, string to) {
            return yield run (new MovePathOp (from, to));
        }

        public async OpOutcome remove_paths (Gee.List<string> paths, bool keep_files) {
            return yield run (new RemovePathsOp (paths, keep_files));
        }

        public async OpOutcome stash_apply (int index, bool pop, Oid? expected_oid = null) {
            return yield run (new StashApplyOp (index, pop, expected_oid));
        }

        public async OpOutcome stash_drop (int index, Oid? expected_oid = null) {
            return yield run (new StashDropOp (index, expected_oid));
        }

        public async OpOutcome reset (Oid target, ResetMode mode) {
            return yield reset_with_summary (target, mode, null);
        }

        public async OpOutcome reset_with_summary (Oid target, ResetMode mode, string? summary_override) {
            return yield run (new ResetOp (target, mode, summary_override));
        }

        public async OpOutcome revert (Oid commit) {
            return yield run (new RevertOp (commit));
        }

        public async OpOutcome abort_operation () {
            return yield run (new AbortOp ());
        }

        public async OpOutcome set_config (string key, string? value) {
            return yield run (new SetConfigOp (key, value));
        }

        /** Replaces every local value of multi-valued `key` with `values`. */
        public async OpOutcome set_config_values (string key, string[] values) {
            return yield run (new SetConfigValuesOp (key, values));
        }

        /** Writes `commits` as patch files into `out_dir`; the outcome's summary names the folder. */
        public async OpOutcome format_patch (Gee.List<Oid?> commits, GLib.File out_dir) {
            return yield run (new FormatPatchOp (commits, out_dir));
        }

        public async OpOutcome write_commit_graph () {
            return yield run (new WriteCommitGraphOp ());
        }

        public async OpOutcome start_maintenance () {
            return yield run (new StartMaintenanceOp ());
        }

        public async bool test_untracked_cache () {
            try {
                return yield backend.test_untracked_cache (session.info, null);
            } catch (GLib.Error e) {
                return false;
            }
        }

        public async OpOutcome rebuild_index () {
            return yield run (new RebuildIndexOp ());
        }

        public async OpOutcome worktree_remove (string path, bool force = false) {
            return yield run (new WorktreeRemoveOp (path, force));
        }

        /**
         * Creates a worktree, copies `copy_patterns` files into it (D3), stores `color`, then,
         * with `init_submodules`, initialises its submodules as a second step. The outcome is the
         * create step's; a submodule failure is reported on its own.
         */
        public async OpOutcome worktree_add (
            WorktreeAddRequest req,
            Gee.List<string>? copy_patterns = null,
            string? color = null,
            bool init_submodules = false
        ) {
            var outcome = yield run (new WorktreeAddOp (req, copy_patterns, color));
            string? p = req.path.get_path ();
            if (outcome.ok && init_submodules && p != null
                && GLib.FileUtils.test (GLib.Path.build_filename (p, ".gitmodules"), GLib.FileTest.IS_REGULAR)) {
                yield worktree_submodule_init (p);
            }
            return outcome;
        }

        /** Initialises the submodules of the worktree at `path` (recursive, recorded commits). */
        public async OpOutcome worktree_submodule_init (string path, bool interactive = true) {
            return yield run (new WorktreeSubmoduleInitOp (path, interactive));
        }

        public async OpOutcome worktree_move (string from, string to) {
            return yield run (new WorktreeMoveOp (from, to));
        }

        public async OpOutcome worktree_lock (string path, string? reason = null) {
            return yield run (new WorktreeLockOp (path, true, reason));
        }

        public async OpOutcome worktree_unlock (string path) {
            return yield run (new WorktreeLockOp (path, false, null));
        }

        /** Stashes everything (untracked files too) in the worktree at `path`. */
        public async OpOutcome worktree_stash (string path, string? message) {
            return yield run (new WorktreeStashOp (path, message));
        }

        public async OpOutcome worktree_prune () {
            return yield run (new WorktreePruneOp ());
        }

        public async OpOutcome submodule_update (string? path = null, bool init = true, bool recursive = true) {
            return yield run (new SubmoduleUpdateOp (path, init, recursive));
        }

        public async OpOutcome submodule_sync (string? path = null, bool recursive = true) {
            return yield run (new SubmoduleSyncOp (path, recursive));
        }

        public async OpOutcome submodule_absorbgitdirs (string? path = null) {
            return yield run (new SubmoduleAbsorbOp (path));
        }

        public async OpOutcome submodule_set_url (string path, string url) {
            return yield run (new SubmoduleSetUrlOp (path, url));
        }

        public async OpOutcome submodule_init_update (SubmoduleUpdateRequest req) {
            return yield run (new SubmoduleInitUpdateOp (req));
        }

        public async OpOutcome submodule_add (
            string url,
            string path,
            string? branch = null,
            bool recursive = true,
            bool interactive = true
        ) {
            return yield run (new SubmoduleAddOp (url, path, branch, recursive, interactive));
        }

        public async OpOutcome submodule_deinit (string path, bool force = false) {
            return yield run (new SubmoduleDeinitOp (path, force));
        }

        public async OpOutcome submodule_remove (string path, bool force = false, bool delete_module_dir = false) {
            return yield run (new SubmoduleRemoveOp (path, force, delete_module_dir));
        }

        public async OpOutcome submodule_set_branch (string path, string? branch) {
            return yield run (new SubmoduleSetBranchOp (path, branch));
        }

        public async OpOutcome delete_submodule_modules_dir (string modules_dir_path, bool allow_permanent = false) {
            return yield run (new DeleteSubmoduleModulesDirOp (modules_dir_path, allow_permanent));
        }

        public async OpOutcome resolve_submodule_conflict (string path, Oid oid, bool checkout_in_submodule = true) {
            return yield run (new ResolveSubmoduleConflictOp (path, oid, checkout_in_submodule));
        }

        public async OpOutcome remote_add (string name, string url) {
            return yield run (new RemoteAddOp (name, url));
        }

        public async OpOutcome remote_rename (string old_name, string new_name) {
            return yield run (new RemoteRenameOp (old_name, new_name));
        }

        public async OpOutcome remote_remove (string name) {
            return yield run (new RemoteRemoveOp (name));
        }

        public async OpOutcome remote_set_url (string name, string url) {
            return yield run (new RemoteSetUrlOp (name, url));
        }

        public async OpOutcome fetch (
            FetchRequest req,
            string? summary_override = null,
            bool interactive = true,
            bool suppress_all_errors = false,
            bool user_visible = true
        ) {
            return yield run (new FetchOp (req, summary_override, interactive, suppress_all_errors, user_visible));
        }

        public async OpOutcome push (
            PushRequest req,
            string? summary_override = null,
            bool suppress_all_errors = false,
            int commit_count = -1,
            string? context_note = null
        ) {
            return yield run (new PushOp (req, summary_override, suppress_all_errors, commit_count, context_note));
        }

        public async OpOutcome push_delete (
            string remote,
            string ref_name,
            string? summary_override = null,
            bool suppress_all_errors = false
        ) {
            return yield run (new PushDeleteOp (remote, ref_name, summary_override, suppress_all_errors));
        }

        public async OpOutcome pull (
            PullRequest req,
            bool suppress_all_errors = false,
            bool suppress_not_ff = false
        ) {
            var fetch_req = new FetchRequest () {
                remote = (req.remote.strip () != "") ? req.remote.strip () : null,
                recurse_submodules = req.recurse_submodules
            };
            var fetch_out = yield fetch (fetch_req, null, true, suppress_all_errors, true);
            if (!fetch_out.ok) {
                if (!suppress_all_errors) {
                    clear_last_failed_remote ();
                    last_failed_pull_req = req;
                }
                return fetch_out;
            }
            var int_out = yield run (new PullIntegrateOp (req, suppress_all_errors, suppress_not_ff));
            if (fetch_out.server_messages != null && fetch_out.server_messages.size > 0) {
                int_out.server_messages = fetch_out.server_messages;
            }
            return int_out;
        }

        public async OpOutcome merge (MergeRequest req) {
            return yield run (new MergeOp (req));
        }

        public async OpOutcome rebase (RebaseRequest req) {
            return yield run (new RebaseOp (req));
        }

        public async OpOutcome cherry_pick (CherryPickRequest req) {
            return yield run (new CherryPickOp (req));
        }

        public async OpOutcome revert_many (RevertRequest req) {
            return yield run (new RevertManyOp (req));
        }

        public async OpOutcome continue_operation () {
            return yield run (new ContinueOp ());
        }

        public async OpOutcome skip_operation () {
            return yield run (new SkipOp ());
        }

        public async OpOutcome resolve_conflict (string path, ConflictResolution resolution) {
            return yield run (new ResolveConflictOp (path, resolution));
        }

        public async OpOutcome restore_conflict (string path) {
            return yield run (new RestoreConflictOp (path));
        }

        public async OpOutcome? retry_last_remote_op () {
            var pull_req = last_failed_pull_req;
            var remote_op = last_failed_remote;
            clear_last_failed_remote ();

            if (pull_req != null) {
                return yield pull (pull_req);
            }
            if (remote_op != null) {
                var copy = remote_op.retry_copy ();
                if (copy != null) {
                    return yield run (copy);
                }
            }
            return null;
        }

        private void clear_last_failed_remote () {
            last_failed_remote = null;
            last_failed_pull_req = null;
        }
    }
}
