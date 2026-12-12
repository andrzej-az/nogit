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
        private OpKind? last_failed_remote_kind = null;
        private OpParams? last_failed_remote_params = null;
        private string? last_failed_remote_context_note = null;
        private PullRequest? last_failed_pull_req = null;

        public bool can_retry_commit_without_hooks {
            get { return last_failed_commit_req != null; }
        }

        public bool can_retry_remote_op {
            get { return last_failed_remote != null || last_failed_remote_params != null || last_failed_pull_req != null; }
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

        private class OpParams : GLib.Object {
            public Gee.List<string>? paths = null;
            public bool flag_a = false;
            public bool flag_b = false;
            public string? str_a = null;
            public string? str_b = null;
            public string? str_c = null;
            public GLib.Bytes? bytes = null;
            public Gee.List<string>? result_paths = null;
            public ApplyTarget apply_target = ApplyTarget.INDEX;
            public ResetMode reset_mode = ResetMode.MIXED;
            public CommitRequest? commit_req = null;
            public SwitchTarget? switch_target = null;
            public FetchRequest? fetch_req = null;
            public PushRequest? push_req = null;
            public PullRequest? pull_req = null;
            public MergeRequest? merge_req = null;
            public RebaseRequest? rebase_req = null;
            public CherryPickRequest? cherry_pick_req = null;
            public RevertRequest? revert_req = null;
            public ConflictResolution? conflict_res = null;
            public NetworkEnv? network_env = null;
            public int index = 0;
            public Oid? oid = null;
            public string[]? str_arr = null;
            public SubmoduleUpdateMode sm_mode = SubmoduleUpdateMode.RECORDED;
        }

        private enum OpKind {
            REFRESH_INDEX,
            STAGE,
            STAGE_ALL,
            UNSTAGE,
            DISCARD,
            APPLY_PATCH,
            WRITE_INDEX_ENTRY,
            COMMIT,
            CREATE_BRANCH,
            SWITCH_TO,
            RENAME_BRANCH,
            DELETE_BRANCH,
            CREATE_TAG,
            DELETE_TAG,
            STASH_PUSH,
            STASH_APPLY,
            STASH_DROP,
            RESET,
            REVERT,
            MERGE,
            REBASE,
            CHERRY_PICK,
            REVERT_MANY,
            CONTINUE_OPERATION,
            SKIP_OPERATION,
            RESOLVE_CONFLICT,
            RESTORE_CONFLICT,
            ABORT_OPERATION,
            SET_CONFIG,
            REMOTE_ADD,
            REMOTE_RENAME,
            REMOTE_REMOVE,
            REMOTE_SET_URL,
            FETCH,
            PUSH,
            PUSH_DELETE,
            PULL_INTEGRATE,
            WRITE_COMMIT_GRAPH,
            START_MAINTENANCE,
            REBUILD_INDEX,
            WORKTREE_REMOVE,
            WORKTREE_PRUNE,
            SUBMODULE_UPDATE,
            SUBMODULE_SYNC,
            SUBMODULE_ABSORB,
            SUBMODULE_SET_URL,
            SUBMODULE_INIT_UPDATE,
            SUBMODULE_ADD,
            SUBMODULE_DEINIT,
            SUBMODULE_REMOVE,
            SUBMODULE_SET_BRANCH,
            RESOLVE_SUBMODULE_CONFLICT,
            DELETE_SUBMODULE_MODULES_DIR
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
                base (op.title, owner.repo_key, op.refresh_after, null, op.user_visible, op.job_kind);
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

        private class LegacyOpJob : OperationJob {
            private GitOperations backend;
            private OpKind op_kind;
            private OpParams params;

            public Oid? head_before { get; private set; }
            public OpStatus status { get; private set; default = OpStatus.OK; }
            public Oid? commit_oid { get; private set; default = null; }
            public PushResult? push_result { get; private set; default = null; }
            public PullResult? pull_result { get; private set; default = null; }
            public SequenceResult? sequence_result { get; private set; default = null; }
            public Gee.ArrayList<string>? server_messages { get; private set; default = null; }

            /** Emitted on the main loop when the job starts running (after waiting in the queue). */
            public signal void started ();

            public LegacyOpJob (RepositoryOperations owner,
                                string title,
                                RefreshScope refresh_after,
                                OpKind op_kind,
                                OpParams params,
                                JobKind kind = JobKind.WRITE,
                                bool user_visible = true) {
                base (title, owner.repo_key, refresh_after, null, user_visible, kind);
                this.backend = owner.backend;
                this.op_kind = op_kind;
                this.params = params;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                var s = ctx.session;
                if (s == null || s.closed) {
                    throw new GitError.FAILED ("The repository was closed");
                }
                var b = backend;
                head_before = s.head != null ? s.head.oid : null;
                started ();

                switch (op_kind) {
                    case OpKind.REFRESH_INDEX:
                        yield b.refresh_index (s.info, ctx.cancellable);
                        break;
                    case OpKind.STAGE:
                        yield b.stage (s.info, params.paths, ctx.cancellable);
                        break;
                    case OpKind.STAGE_ALL:
                        yield b.stage_all (s.info, ctx.cancellable);
                        break;
                    case OpKind.UNSTAGE:
                        yield b.unstage (s.info, params.paths, ctx.cancellable);
                        break;
                    case OpKind.DISCARD:
                        params.result_paths = yield b.discard (s.info, params.paths, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.APPLY_PATCH:
                        yield b.apply_patch (s.info, params.bytes, params.apply_target, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.WRITE_INDEX_ENTRY:
                        yield b.write_index_entry (s.info, params.str_a, params.bytes, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.COMMIT:
                        commit_oid = yield b.commit (s.info, params.commit_req, ctx.cancellable);
                        break;
                    case OpKind.CREATE_BRANCH:
                        yield b.create_branch (s.info, params.str_a, params.str_b, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.SWITCH_TO:
                        yield b.switch_to (s.info, params.switch_target, ctx.cancellable);
                        break;
                    case OpKind.RENAME_BRANCH:
                        yield b.rename_branch (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.DELETE_BRANCH:
                        yield b.delete_branch (s.info, params.str_a, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.CREATE_TAG:
                        yield b.create_tag (s.info, params.str_a, params.str_b, params.str_c, ctx.cancellable);
                        break;
                    case OpKind.DELETE_TAG:
                        yield b.delete_tag (s.info, params.str_a, ctx.cancellable);
                        break;
                    case OpKind.STASH_PUSH:
                        yield b.stash_push (s.info, params.str_a, params.flag_a, params.flag_b, ctx.cancellable);
                        break;
                    case OpKind.STASH_APPLY:
                        status = yield b.stash_apply (s.info, params.index, params.flag_a, ctx.cancellable, params.oid);
                        break;
                    case OpKind.STASH_DROP:
                        yield b.stash_drop (s.info, params.index, ctx.cancellable, params.oid);
                        break;
                    case OpKind.RESET:
                        yield b.reset (s.info, params.oid, params.reset_mode, ctx.cancellable);
                        break;
                    case OpKind.REVERT:
                        status = yield b.revert (s.info, params.oid, ctx.cancellable);
                        break;
                    case OpKind.MERGE:
                        sequence_result = yield b.merge (s.info, params.merge_req, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.REBASE:
                        var rb_sink = new JobProgressSink (ctx);
                        sequence_result = yield b.rebase (s.info, params.rebase_req, rb_sink, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.CHERRY_PICK:
                        var cp_sink = new JobProgressSink (ctx);
                        sequence_result = yield b.cherry_pick (s.info, params.cherry_pick_req, cp_sink, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.REVERT_MANY:
                        var rv_sink = new JobProgressSink (ctx);
                        sequence_result = yield b.revert_many (s.info, params.revert_req, rv_sink, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.CONTINUE_OPERATION:
                        sequence_result = yield b.continue_operation (s.info, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.SKIP_OPERATION:
                        sequence_result = yield b.skip_operation (s.info, ctx.cancellable);
                        status = status_from_sequence (sequence_result);
                        break;
                    case OpKind.RESOLVE_CONFLICT:
                        yield b.resolve_conflict (s.info, params.str_a, params.conflict_res, ctx.cancellable);
                        break;
                    case OpKind.RESTORE_CONFLICT:
                        yield b.restore_conflict (s.info, params.str_a, ctx.cancellable);
                        break;
                    case OpKind.ABORT_OPERATION:
                        yield b.abort_operation (s.info, ctx.cancellable);
                        break;
                    case OpKind.SET_CONFIG:
                        yield b.set_config (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.REMOTE_ADD:
                        yield b.remote_add (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.REMOTE_RENAME:
                        yield b.remote_rename (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.REMOTE_REMOVE:
                        yield b.remote_remove (s.info, params.str_a, ctx.cancellable);
                        break;
                    case OpKind.REMOTE_SET_URL:
                        yield b.remote_set_url (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.FETCH:
                        var fetch_sink = new JobProgressSink (ctx);
                        try {
                            yield b.fetch (s.info, params.fetch_req, fetch_sink, ctx.cancellable, params.network_env);
                        } finally {
                            server_messages = fetch_sink.server_messages;
                        }
                        break;
                    case OpKind.PUSH:
                        var push_sink = new JobProgressSink (ctx);
                        try {
                            push_result = yield b.push (s.info, params.push_req, push_sink, ctx.cancellable, params.network_env);
                        } finally {
                            server_messages = push_sink.server_messages;
                        }
                        break;
                    case OpKind.PUSH_DELETE:
                        var del_sink = new JobProgressSink (ctx);
                        try {
                            push_result = yield b.push_delete (s.info, params.str_a, params.str_b, del_sink, ctx.cancellable, params.network_env);
                        } finally {
                            server_messages = del_sink.server_messages;
                        }
                        break;
                    case OpKind.PULL_INTEGRATE:
                        pull_result = yield b.pull_integrate (s.info, params.pull_req, ctx.cancellable);
                        if (pull_result != null) {
                            if (pull_result.status == PullStatus.CONFLICTS) {
                                status = OpStatus.CONFLICTS;
                            } else if (pull_result.status == PullStatus.AUTOSTASH_CONFLICT) {
                                status = OpStatus.CONFLICTS;
                                throw new GitError.STASH_CONFLICT ("%s", pull_result.summary);
                            } else if (pull_result.status == PullStatus.UP_TO_DATE) {
                                status = OpStatus.NOTHING_TO_DO;
                            }
                        }
                        break;
                    case OpKind.WRITE_COMMIT_GRAPH:
                        var cg_sink = new JobProgressSink (ctx);
                        yield b.write_commit_graph (s.info, cg_sink, ctx.cancellable);
                        break;
                    case OpKind.START_MAINTENANCE:
                        yield b.start_maintenance (s.info, ctx.cancellable);
                        break;
                    case OpKind.REBUILD_INDEX:
                        yield b.rebuild_index (s.info, ctx.cancellable);
                        break;
                    case OpKind.WORKTREE_REMOVE:
                        yield b.worktree_remove (
                            s.info,
                            GLib.File.new_for_path (params.str_a),
                            params.flag_a,
                            ctx.cancellable
                        );
                        break;
                    case OpKind.WORKTREE_PRUNE:
                        yield b.worktree_prune (s.info, null, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_UPDATE:
                        yield b.submodule_update (s.info, params.str_a, params.flag_a, params.flag_b, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_SYNC:
                        yield b.submodule_sync (s.info, params.str_a, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_ABSORB:
                        yield b.submodule_absorbgitdirs (s.info, params.str_a, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_SET_URL:
                        yield b.submodule_set_url (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_INIT_UPDATE:
                        var sm_sink = new JobProgressSink (ctx);
                        yield b.submodule_init_update (
                            s.info, params.str_arr, params.flag_a, params.flag_b,
                            params.sm_mode, params.index, sm_sink, ctx.cancellable, params.network_env
                        );
                        break;
                    case OpKind.SUBMODULE_ADD:
                        var add_sink = new JobProgressSink (ctx);
                        yield b.submodule_add (
                            s.info, params.str_a, params.str_b, params.str_c, null,
                            params.flag_a, add_sink, ctx.cancellable, params.network_env
                        );
                        break;
                    case OpKind.SUBMODULE_DEINIT:
                        yield b.submodule_deinit (s.info, params.str_a, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_REMOVE:
                        yield b.submodule_remove (s.info, params.str_a, params.flag_a, params.flag_b, ctx.cancellable);
                        break;
                    case OpKind.SUBMODULE_SET_BRANCH:
                        yield b.submodule_set_branch (s.info, params.str_a, params.str_b, ctx.cancellable);
                        break;
                    case OpKind.RESOLVE_SUBMODULE_CONFLICT:
                        yield b.resolve_submodule_conflict (s.info, params.str_a, params.oid, params.flag_a, ctx.cancellable);
                        break;
                    case OpKind.DELETE_SUBMODULE_MODULES_DIR: {
                        string? common_path = s.info.common_dir.get_path ();
                        if (common_path == null || params.str_a == null || params.str_a.strip () == "") {
                            throw new GitError.VALIDATION ("Invalid .git/modules path.");
                        }
                        string canon_root = PathUtil.canonical_path (GLib.Path.build_filename (common_path, "modules"));
                        string canon_target = PathUtil.canonical_path (params.str_a);
                        string root_prefix = canon_root.has_suffix ("/") ? canon_root : canon_root + "/";
                        if (!canon_target.has_prefix (root_prefix) || canon_target == canon_root) {
                            throw new GitError.VALIDATION ("Refusing to delete path outside .git/modules/: %s", canon_target);
                        }
                        var mod_file = GLib.File.new_for_path (canon_target);
                        var trash = s.trash_service ?? new GioTrashService ();
                        if (params.flag_a) {
                            yield trash.delete_permanently (mod_file, ctx.cancellable);
                        } else {
                            yield trash.trash (mod_file, ctx.cancellable);
                        }
                        break;
                    }
                }
            }
        }

        private async OpOutcome run_op (
            string title,
            RefreshScope refresh_after,
            OpKind kind,
            OpParams params,
            string? ok_summary = null,
            bool refresh_on_conflict_err = false,
            int suppress_git_code = -1,
            bool suppress_all_errors = false,
            JobKind job_kind = JobKind.WRITE,
            bool user_visible = true,
            string? context_note = null
        ) {
            var session = this.session;   // strong for the duration of the operation
            if (session == null || session.closed) {
                var closed_outcome = new OpOutcome (OpOutcomeKind.FAILED, title, OpStatus.OK,
                                                    new GitError.FAILED ("The repository was closed"));
                operation_finished (closed_outcome);
                return closed_outcome;
            }
            if (job_kind == JobKind.NETWORK) {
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
                    current_operation_title = title;   // the running one takes over in `started`
                }
            }

            Oid? fallback_head = session.head != null ? session.head.oid : null;
            Gee.List<Ref>? refs_before = (kind == OpKind.FETCH) ? session.refs : null;
            GLib.Error? op_err = null;
            bool cancelled = false;

            var job = new LegacyOpJob (this, title, refresh_after, kind, params, job_kind, user_visible);
            if (kind == OpKind.REBASE) {
                job.write_cancel_noun = "rebase";
            } else if (kind == OpKind.CHERRY_PICK) {
                job.write_cancel_noun = "cherry-pick";
            } else if (kind == OpKind.REVERT_MANY) {
                job.write_cancel_noun = "revert";
            }
            string? issued_token = null;
            if (job_kind == JobKind.NETWORK) {
                bool interactive = (params.network_env == null || params.network_env.interactive);
                if (credentials != null) {
                    params.network_env = credentials.prepare_network_env (
                        interactive,
                        session.repo_key,
                        job.get_cancellable (),
                        out issued_token
                    );
                } else if (!interactive) {
                    params.network_env = new NetworkEnv () { interactive = false };
                }
            }
            var self_ref = GLib.WeakRef (this);
            string job_title = title;
            ulong started_id = 0;
            if (job_kind != JobKind.NETWORK) {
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
                if (job_kind == JobKind.WRITE) {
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
                if (job_kind == JobKind.WRITE) {
                    session.resume_watcher (refresh_after);
                } else if (op_err == null && !cancelled && refresh_after != RefreshScope.NONE) {
                    session.request_refresh (refresh_after);
                }
            }

            if (started_id != 0) {
                job.disconnect (started_id);   // the job outlives this call in the job history
            }
            if (credentials != null && issued_token != null) {
                credentials.askpass.revoke_token (issued_token);
                issued_token = null;
            }

            bool should_refresh = !session.closed && refresh_after != RefreshScope.NONE
                && (op_err == null
                    || (cancelled && job_kind == JobKind.WRITE)
                    || (refresh_on_conflict_err
                        && (op_err is GitError.STASH_CONFLICT || op_err is GitError.STASH_UNTRACKED_EXISTS)));
            if (should_refresh) {
                yield session.refresh_now (refresh_after);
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

            string? final_summary = ok_summary;
            if (outcome_kind == OpOutcomeKind.OK) {
                if (kind == OpKind.COMMIT && job.commit_oid != null) {
                    final_summary = "Committed %s".printf (job.commit_oid.short_hex ());
                } else if (kind == OpKind.STASH_APPLY) {
                    final_summary = job.status == OpStatus.CONFLICTS
                        ? "Stash applied with conflicts"
                        : (params.flag_a ? "Popped stash" : "Applied stash");
                } else if (kind == OpKind.REVERT && params.oid != null) {
                    final_summary = job.status == OpStatus.CONFLICTS
                        ? "Revert stopped with conflicts"
                        : "Reverted %s".printf (params.oid.short_hex ());
                } else if (job.sequence_result != null && job.sequence_result.summary != "") {
                    final_summary = job.sequence_result.summary;
                } else if (kind == OpKind.PULL_INTEGRATE && job.pull_result != null) {
                    final_summary = job.pull_result.summary;
                } else if (kind == OpKind.PUSH && final_summary == null && job.push_result != null) {
                    string target = (params.push_req != null && params.push_req.remote.strip () != "")
                        ? params.push_req.remote.strip ()
                        : "origin";
                    final_summary = RemoteSummaries.summarize_push (job.push_result, target, params.index);
                } else if (kind == OpKind.PUSH_DELETE && final_summary == null && job.push_result != null) {
                    final_summary = RemoteSummaries.summarize_push (job.push_result, params.str_a ?? "origin", -1);
                } else if (kind == OpKind.FETCH) {
                    string? remote = (params.fetch_req != null) ? params.fetch_req.remote : null;
                    final_summary = RemoteSummaries.summarize_fetch (refs_before, session.refs, remote);
                    session.background_note = null;
                }
            } else {
                final_summary = null;
            }

            log.record (new OperationRecord (title, head_before, head_after, outcome_kind));

            if (kind == OpKind.COMMIT) {
                if (outcome_kind == OpOutcomeKind.FAILED && op_err is GitError.HOOK_FAILED &&
                    params.commit_req != null && !params.commit_req.no_verify) {
                    last_failed_commit_req = params.commit_req;
                } else {
                    last_failed_commit_req = null;
                }
            } else if (outcome_kind == OpOutcomeKind.OK) {
                last_failed_commit_req = null;
            }

            if (job_kind == JobKind.NETWORK) {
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
                title,
                job.status,
                op_err,
                job.commit_oid,
                head_before,
                head_after,
                final_summary
            );
            outcome.paths_left_untracked = params.result_paths;
            outcome.is_commit = kind == OpKind.COMMIT;
            outcome.server_messages = job.server_messages;
            outcome.push_result = job.push_result;
            outcome.pull_result = job.pull_result;
            outcome.sequence_result = job.sequence_result;
            outcome.context_note = context_note;
            attach_remote_metadata (outcome, kind, params, session);

            bool is_remote_kind = (kind == OpKind.FETCH || kind == OpKind.PUSH
                || kind == OpKind.PUSH_DELETE || kind == OpKind.PULL_INTEGRATE);
            if (is_remote_kind && user_visible) {
                if (outcome_kind == OpOutcomeKind.FAILED && op_err != null && !suppress_all_errors) {
                    last_failed_remote_kind = kind;
                    last_failed_remote_params = params;
                    last_failed_remote_context_note = context_note;
                } else if (outcome_kind == OpOutcomeKind.OK) {
                    clear_last_failed_remote ();
                }
            }

            if (suppress_all_errors) {
                outcome.mark_error_suppressed ();
            } else if (suppress_git_code >= 0) {
                outcome.suppress_git_code ((GitError) suppress_git_code);
            }
            operation_finished (outcome);
            return outcome;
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

            if (outcome_kind == OpOutcomeKind.OK) {
                last_failed_commit_req = null;
            }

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

            if (op.retry_copy () != null && op.user_visible) {
                if (outcome_kind == OpOutcomeKind.FAILED && op_err != null && !op.suppress_all_errors) {
                    clear_last_failed_remote ();
                    last_failed_remote = op;
                } else if (outcome_kind == OpOutcomeKind.OK) {
                    clear_last_failed_remote ();
                }
            }

            if (op.suppress_all_errors) {
                outcome.mark_error_suppressed ();
            } else if (op.suppress_git_code >= 0) {
                outcome.suppress_git_code ((GitError) op.suppress_git_code);
            }
            operation_finished (outcome);
            return outcome;
        }

        public async OpOutcome refresh_index () {
            return yield run_op ("Refreshing index", RefreshScope.STATUS, OpKind.REFRESH_INDEX, new OpParams (), "Index refreshed");
        }

        public async OpOutcome stage (Gee.List<string> paths) {
            var p = new OpParams ();
            p.paths = paths;
            string label = paths.size == 1 ? "Staged 1 file" : "Staged %d files".printf (paths.size);
            return yield run_op ("Staging", RefreshScope.STATUS, OpKind.STAGE, p, label);
        }

        public async OpOutcome stage_all () {
            return yield run_op ("Staging all", RefreshScope.STATUS, OpKind.STAGE_ALL, new OpParams (), "Staged all changes");
        }

        public async OpOutcome unstage (Gee.List<string> paths) {
            var p = new OpParams ();
            p.paths = paths;
            string label = paths.size == 1 ? "Unstaged 1 file" : "Unstaged %d files".printf (paths.size);
            return yield run_op ("Unstaging", RefreshScope.STATUS, OpKind.UNSTAGE, p, label);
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
            var p = new OpParams ();
            p.paths = paths;
            p.flag_a = include_staged;
            string label = paths.size == 1 ? "Discarded 1 file" : "Discarded %d files".printf (paths.size);
            return yield run_op ("Discarding changes", RefreshScope.STATUS, OpKind.DISCARD, p, label);
        }

        public async OpOutcome apply_patch (GLib.Bytes patch, ApplyTarget target, bool reverse) {
            var p = new OpParams ();
            p.bytes = patch;
            p.apply_target = target;
            p.flag_a = reverse;
            string title = reverse
                ? (target == ApplyTarget.INDEX ? "Unstaging hunk" : "Reverting hunk")
                : "Staging hunk";
            string done_label = reverse
                ? (target == ApplyTarget.INDEX ? "Unstaged hunk" : "Reverted hunk")
                : "Staged hunk";
            return yield run_op (title, RefreshScope.STATUS, OpKind.APPLY_PATCH, p, done_label);
        }

        public async OpOutcome write_index_entry (
            string path,
            GLib.Bytes content,
            string? expected_oid = null,
            bool suppress_conflict = false
        ) {
            var p = new OpParams ();
            p.str_a = path;
            p.str_b = expected_oid;
            p.bytes = content;
            return yield run_op (
                "Saving index",
                RefreshScope.STATUS,
                OpKind.WRITE_INDEX_ENTRY,
                p,
                "Saved index entry",
                false,
                suppress_conflict ? (int) GitError.CONFLICT : -1
            );
        }

        public async OpOutcome commit (CommitRequest req) {
            var p = new OpParams ();
            p.commit_req = req;
            return yield run_op (
                "Committing",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.COMMIT,
                p
            );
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
            var p = new OpParams ();
            p.str_a = name;
            p.str_b = start;
            p.flag_a = checkout;
            RefreshScope scope = checkout
                ? (RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS)
                : RefreshScope.REFS;
            return yield run_op (
                "Creating branch",
                scope,
                OpKind.CREATE_BRANCH,
                p,
                checkout ? "Switched to %s".printf (name) : "Created branch %s".printf (name),
                false,
                suppress_would_overwrite ? (int) GitError.WOULD_OVERWRITE : -1,
                suppress_all_errors
            );
        }

        public async OpOutcome switch_to (
            SwitchTarget target,
            bool suppress_would_overwrite = false,
            bool suppress_all_errors = false
        ) {
            var p = new OpParams ();
            p.switch_target = target;
            return yield run_op (
                "Switching branch",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.SWITCH_TO,
                p,
                "Switched",
                false,
                suppress_would_overwrite ? (int) GitError.WOULD_OVERWRITE : -1,
                suppress_all_errors
            );
        }

        public async OpOutcome rename_branch (string old_name, string new_name) {
            var p = new OpParams ();
            p.str_a = old_name;
            p.str_b = new_name;
            return yield run_op (
                "Renaming branch",
                RefreshScope.HEAD | RefreshScope.REFS,
                OpKind.RENAME_BRANCH,
                p,
                "Renamed %s to %s".printf (old_name, new_name)
            );
        }

        public async OpOutcome delete_branch (string name, bool force, bool suppress_not_fully_merged = false) {
            var p = new OpParams ();
            p.str_a = name;
            p.flag_a = force;
            return yield run_op (
                "Deleting branch",
                RefreshScope.REFS,
                OpKind.DELETE_BRANCH,
                p,
                "Deleted branch %s".printf (name),
                false,
                suppress_not_fully_merged ? (int) GitError.NOT_FULLY_MERGED : -1
            );
        }

        public async OpOutcome create_tag (string name, string target, string? message) {
            var p = new OpParams ();
            p.str_a = name;
            p.str_b = target;
            p.str_c = message;
            return yield run_op (
                "Creating tag",
                RefreshScope.REFS,
                OpKind.CREATE_TAG,
                p,
                "Created tag %s".printf (name)
            );
        }

        public async OpOutcome delete_tag (string name) {
            return yield run (new DeleteTagOp (name));
        }

        public async OpOutcome stash_push (string? message, bool include_untracked, bool keep_index, bool suppress_all_errors = false) {
            var p = new OpParams ();
            p.str_a = message;
            p.flag_a = include_untracked;
            p.flag_b = keep_index;
            return yield run_op (
                "Saving stash",
                RefreshScope.STASHES | RefreshScope.STATUS,
                OpKind.STASH_PUSH,
                p,
                "Saved stash",
                false,
                -1,
                suppress_all_errors
            );
        }

        public async OpOutcome stash_apply (int index, bool pop, Oid? expected_oid = null) {
            var p = new OpParams ();
            p.index = index;
            p.flag_a = pop;
            p.oid = expected_oid;
            string title = pop ? "Popping stash" : "Applying stash";
            return yield run_op (
                title,
                RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.STASH_APPLY,
                p,
                null,
                true
            );
        }

        public async OpOutcome stash_drop (int index, Oid? expected_oid = null) {
            var p = new OpParams ();
            p.index = index;
            p.oid = expected_oid;
            return yield run_op (
                "Dropping stash",
                RefreshScope.STASHES | RefreshScope.STATUS,
                OpKind.STASH_DROP,
                p,
                "Dropped stash"
            );
        }

        public async OpOutcome reset (Oid target, ResetMode mode) {
            return yield reset_with_summary (target, mode, null);
        }

        public async OpOutcome reset_with_summary (Oid target, ResetMode mode, string? summary_override) {
            var p = new OpParams ();
            p.oid = target;
            p.reset_mode = mode;
            string ok_msg = (summary_override != null && summary_override != "")
                ? summary_override
                : "Reset to %s".printf (target.short_hex ());
            return yield run_op (
                "Resetting",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.RESET,
                p,
                ok_msg
            );
        }

        public async OpOutcome revert (Oid commit) {
            var p = new OpParams ();
            p.oid = commit;
            return yield run_op (
                "Reverting commit",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.REVERT,
                p,
                null,
                true
            );
        }

        public async OpOutcome abort_operation () {
            return yield run_op (
                "Aborting",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.ABORT_OPERATION,
                new OpParams (),
                "Aborted"
            );
        }

        public async OpOutcome set_config (string key, string? value) {
            var p = new OpParams ();
            p.str_a = key;
            p.str_b = value;
            return yield run_op (
                "Saving setting",
                RefreshScope.CONFIG,
                OpKind.SET_CONFIG,
                p,
                "Saved settings"
            );
        }

        public async OpOutcome write_commit_graph () {
            var p = new OpParams ();
            return yield run_op (
                "Writing commit-graph",
                RefreshScope.NONE,
                OpKind.WRITE_COMMIT_GRAPH,
                p,
                "Commit-graph written"
            );
        }

        public async OpOutcome start_maintenance () {
            var p = new OpParams ();
            return yield run_op (
                "Starting git maintenance",
                RefreshScope.CONFIG,
                OpKind.START_MAINTENANCE,
                p,
                "Background git maintenance enabled"
            );
        }

        public async bool test_untracked_cache () {
            try {
                return yield backend.test_untracked_cache (session.info, null);
            } catch (GLib.Error e) {
                return false;
            }
        }

        public async OpOutcome rebuild_index () {
            return yield run_op (
                "Rebuilding index",
                RefreshScope.STATUS,
                OpKind.REBUILD_INDEX,
                new OpParams (),
                "Index rebuilt from HEAD"
            );
        }

        public async OpOutcome worktree_remove (string path, bool force = false) {
            var p = new OpParams ();
            p.str_a = path;
            p.flag_a = force;
            return yield run_op (
                "Removing worktree",
                RefreshScope.REFS,
                OpKind.WORKTREE_REMOVE,
                p,
                "Removed worktree"
            );
        }

        public async OpOutcome worktree_prune () {
            return yield run_op (
                "Pruning worktrees",
                RefreshScope.REFS,
                OpKind.WORKTREE_PRUNE,
                new OpParams (),
                "Pruned stale worktrees"
            );
        }

        public async OpOutcome submodule_update (string? path = null, bool init = true, bool recursive = true) {
            var p = new OpParams ();
            p.str_a = path;
            p.flag_a = init;
            p.flag_b = recursive;
            string label = (path != null && path != "")
                ? "Updating submodule %s".printf (path)
                : "Updating submodules";
            return yield run_op (
                label,
                RefreshScope.ALL,
                OpKind.SUBMODULE_UPDATE,
                p,
                "Updated submodules"
            );
        }

        public async OpOutcome submodule_sync (string? path = null, bool recursive = true) {
            var p = new OpParams ();
            p.str_a = path;
            p.flag_a = recursive;
            return yield run_op (
                "Syncing submodule URLs",
                RefreshScope.CONFIG,
                OpKind.SUBMODULE_SYNC,
                p,
                "Synced submodule URLs"
            );
        }

        public async OpOutcome submodule_absorbgitdirs (string? path = null) {
            var p = new OpParams ();
            p.str_a = path;
            return yield run_op (
                "Absorbing embedded submodule .git directories",
                RefreshScope.ALL,
                OpKind.SUBMODULE_ABSORB,
                p,
                "Absorbed submodule .git directories"
            );
        }

        public async OpOutcome submodule_set_url (string path, string url) {
            var p = new OpParams ();
            p.str_a = path;
            p.str_b = url;
            return yield run_op (
                "Updating submodule URL",
                RefreshScope.ALL,
                OpKind.SUBMODULE_SET_URL,
                p,
                "Updated submodule URL"
            );
        }

        public async OpOutcome submodule_init_update (SubmoduleUpdateRequest req) {
            var p = new OpParams ();
            p.str_arr = req.paths;
            p.flag_a = req.init;
            p.flag_b = req.recursive;
            p.sm_mode = req.mode;
            p.index = req.jobs;
            p.network_env = new NetworkEnv () { interactive = req.interactive };
            string label = (req.paths != null && req.paths.length == 1)
                ? "Updating submodule %s".printf (req.paths[0])
                : "Updating submodules";
            return yield run_op (
                label,
                RefreshScope.ALL,
                OpKind.SUBMODULE_INIT_UPDATE,
                p,
                "Updated submodules",
                false, -1, false,
                JobKind.NETWORK
            );
        }

        public async OpOutcome submodule_add (
            string url,
            string path,
            string? branch = null,
            bool recursive = true,
            bool interactive = true
        ) {
            var p = new OpParams ();
            p.str_a = url;
            p.str_b = path;
            p.str_c = branch;
            p.flag_a = recursive;
            p.network_env = new NetworkEnv () { interactive = interactive };
            return yield run_op (
                "Adding submodule %s".printf (path),
                RefreshScope.ALL,
                OpKind.SUBMODULE_ADD,
                p,
                "Added submodule %s".printf (path),
                false, -1, false,
                JobKind.NETWORK
            );
        }

        public async OpOutcome submodule_deinit (string path, bool force = false) {
            var p = new OpParams ();
            p.str_a = path;
            p.flag_a = force;
            return yield run_op (
                "Deinitialising submodule %s".printf (path),
                RefreshScope.ALL,
                OpKind.SUBMODULE_DEINIT,
                p,
                "Deinitialised submodule %s".printf (path)
            );
        }

        public async OpOutcome submodule_remove (string path, bool force = false, bool delete_module_dir = false) {
            var p = new OpParams ();
            p.str_a = path;
            p.flag_a = force;
            p.flag_b = delete_module_dir;
            return yield run_op (
                "Removing submodule %s".printf (path),
                RefreshScope.ALL,
                OpKind.SUBMODULE_REMOVE,
                p,
                "Removed submodule %s".printf (path)
            );
        }

        public async OpOutcome submodule_set_branch (string path, string? branch) {
            var p = new OpParams ();
            p.str_a = path;
            p.str_b = branch;
            return yield run_op (
                "Updating submodule branch",
                RefreshScope.ALL,
                OpKind.SUBMODULE_SET_BRANCH,
                p,
                "Updated submodule branch"
            );
        }

        public async OpOutcome delete_submodule_modules_dir (string modules_dir_path, bool allow_permanent = false) {
            var p = new OpParams ();
            p.str_a = modules_dir_path;
            p.flag_a = allow_permanent;
            return yield run_op (
                "Deleting submodule cache",
                RefreshScope.SUBMODULES,
                OpKind.DELETE_SUBMODULE_MODULES_DIR,
                p,
                allow_permanent ? "Deleted .git/modules cache" : "Moved .git/modules cache to Trash"
            );
        }

        public async OpOutcome resolve_submodule_conflict (string path, Oid oid, bool checkout_in_submodule = true) {
            var p = new OpParams ();
            p.str_a = path;
            p.oid = oid;
            p.flag_a = checkout_in_submodule;
            return yield run_op (
                "Resolving submodule %s".printf (path),
                RefreshScope.ALL,
                OpKind.RESOLVE_SUBMODULE_CONFLICT,
                p,
                "Resolved submodule %s".printf (path)
            );
        }

        public async OpOutcome remote_add (string name, string url) {
            var p = new OpParams ();
            p.str_a = name;
            p.str_b = url;
            return yield run_op (
                "Adding remote",
                RefreshScope.CONFIG,
                OpKind.REMOTE_ADD,
                p,
                "Added remote %s".printf (name)
            );
        }

        public async OpOutcome remote_rename (string old_name, string new_name) {
            var p = new OpParams ();
            p.str_a = old_name;
            p.str_b = new_name;
            return yield run_op (
                "Renaming remote",
                RefreshScope.CONFIG | RefreshScope.REFS,
                OpKind.REMOTE_RENAME,
                p,
                "Renamed remote %s".printf (old_name)
            );
        }

        public async OpOutcome remote_remove (string name) {
            var p = new OpParams ();
            p.str_a = name;
            return yield run_op (
                "Removing remote",
                RefreshScope.CONFIG | RefreshScope.REFS,
                OpKind.REMOTE_REMOVE,
                p,
                "Removed remote %s".printf (name)
            );
        }

        public async OpOutcome remote_set_url (string name, string url) {
            var p = new OpParams ();
            p.str_a = name;
            p.str_b = url;
            return yield run_op (
                "Updating remote",
                RefreshScope.CONFIG,
                OpKind.REMOTE_SET_URL,
                p,
                "Updated remote %s".printf (name)
            );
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
            var p = new OpParams ();
            p.push_req = req;
            p.index = commit_count;
            p.network_env = new NetworkEnv () { interactive = true };
            string target = (req.remote.strip () != "") ? req.remote.strip () : "origin";
            RefreshScope scope = RefreshScope.REFS | RefreshScope.STATUS;
            if (req.set_upstream) {
                scope |= RefreshScope.CONFIG;
            }
            return yield run_op (
                "Pushing to %s".printf (target),
                scope,
                OpKind.PUSH,
                p,
                summary_override,
                false,
                -1,
                suppress_all_errors,
                JobKind.NETWORK,
                true,
                context_note
            );
        }

        public async OpOutcome push_delete (
            string remote,
            string ref_name,
            string? summary_override = null,
            bool suppress_all_errors = false
        ) {
            var p = new OpParams ();
            p.str_a = remote;
            p.str_b = ref_name;
            p.network_env = new NetworkEnv () { interactive = true };
            return yield run_op (
                "Deleting %s on %s".printf (RemoteSummaries.short_ref_name (ref_name), remote),
                RefreshScope.REFS | RefreshScope.STATUS,
                OpKind.PUSH_DELETE,
                p,
                summary_override,
                false,
                -1,
                suppress_all_errors,
                JobKind.NETWORK,
                true
            );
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
                    last_failed_pull_req = req;
                }
                return fetch_out;
            }
            var p = new OpParams ();
            p.pull_req = req;
            string label = "%s/%s".printf (req.remote, req.branch);
            var int_out = yield run_op (
                "Pulling %s".printf (label),
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
                OpKind.PULL_INTEGRATE,
                p,
                null,
                true,
                suppress_not_ff ? (int) GitError.NOT_FAST_FORWARD : -1,
                suppress_all_errors,
                JobKind.WRITE,
                true
            );
            if (fetch_out.server_messages != null && fetch_out.server_messages.size > 0) {
                int_out.server_messages = fetch_out.server_messages;
            }
            return int_out;
        }

        private static OpStatus status_from_sequence (SequenceResult? res) {
            if (res == null) {
                return OpStatus.OK;
            }
            switch (res.status) {
                case SequenceStatus.CONFLICTS:
                    return OpStatus.CONFLICTS;
                case SequenceStatus.UP_TO_DATE:
                case SequenceStatus.EMPTY:
                    return OpStatus.NOTHING_TO_DO;
                default:
                    return OpStatus.OK;
            }
        }

        public async OpOutcome merge (MergeRequest req) {
            var p = new OpParams ();
            p.merge_req = req;
            return yield run_op (
                "Merging %s".printf (req.target),
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
                OpKind.MERGE,
                p,
                null,
                true
            );
        }

        public async OpOutcome rebase (RebaseRequest req) {
            return yield run (new RebaseOp (req));
        }

        public async OpOutcome cherry_pick (CherryPickRequest req) {
            var p = new OpParams ();
            p.cherry_pick_req = req;
            return yield run_op (
                req.commits.size == 1 ? "Cherry-picking" : "Cherry-picking %d commits".printf (req.commits.size),
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
                OpKind.CHERRY_PICK,
                p,
                null,
                true
            );
        }

        public async OpOutcome revert_many (RevertRequest req) {
            var p = new OpParams ();
            p.revert_req = req;
            return yield run_op (
                req.commits.size == 1 ? "Reverting" : "Reverting %d commits".printf (req.commits.size),
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
                OpKind.REVERT_MANY,
                p,
                null,
                true
            );
        }

        public async OpOutcome continue_operation () {
            return yield run_op (
                "Continuing operation",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
                OpKind.CONTINUE_OPERATION,
                new OpParams (),
                null,
                true
            );
        }

        public async OpOutcome skip_operation () {
            return yield run_op (
                "Skipping commit",
                RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
                OpKind.SKIP_OPERATION,
                new OpParams (),
                null,
                true
            );
        }

        public async OpOutcome resolve_conflict (string path, ConflictResolution resolution) {
            var p = new OpParams ();
            p.str_a = path;
            p.conflict_res = resolution;
            return yield run_op (
                "Resolving %s".printf (GLib.Path.get_basename (path)),
                RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.RESOLVE_CONFLICT,
                p,
                "Resolved %s".printf (GLib.Path.get_basename (path))
            );
        }

        public async OpOutcome restore_conflict (string path) {
            var p = new OpParams ();
            p.str_a = path;
            return yield run_op (
                "Restoring conflict in %s".printf (GLib.Path.get_basename (path)),
                RefreshScope.STATUS | RefreshScope.STATE,
                OpKind.RESTORE_CONFLICT,
                p,
                "Restored conflict markers in %s".printf (GLib.Path.get_basename (path))
            );
        }

        public async OpOutcome? retry_last_remote_op () {
            var pull_req = last_failed_pull_req;
            var remote_op = last_failed_remote;
            var kind = last_failed_remote_kind;
            var p = last_failed_remote_params;
            string? note = last_failed_remote_context_note;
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
            if (kind == null || p == null) {
                return null;
            }
            switch (kind) {
                case OpKind.FETCH:
                    if (p.fetch_req != null) {
                        return yield fetch (p.fetch_req, null, true, false, true);
                    }
                    break;
                case OpKind.PUSH:
                    if (p.push_req != null) {
                        return yield push (p.push_req, null, false, p.index, note);
                    }
                    break;
                case OpKind.PUSH_DELETE:
                    if (p.str_a != null && p.str_b != null) {
                        return yield push_delete (p.str_a, p.str_b);
                    }
                    break;
                case OpKind.PULL_INTEGRATE:
                    if (p.pull_req != null) {
                        return yield pull (p.pull_req);
                    }
                    break;
                default:
                    break;
            }
            return null;
        }

        private void clear_last_failed_remote () {
            last_failed_remote = null;
            last_failed_remote_kind = null;
            last_failed_remote_params = null;
            last_failed_remote_context_note = null;
            last_failed_pull_req = null;
        }

        private static void attach_remote_metadata (
            OpOutcome outcome,
            OpKind kind,
            OpParams params,
            RepositorySession session
        ) {
            string? rname = null;
            string? bname = null;
            switch (kind) {
                case OpKind.FETCH:
                    rname = (params.fetch_req != null) ? params.fetch_req.remote : null;
                    break;
                case OpKind.PUSH:
                    if (params.push_req != null) {
                        rname = params.push_req.remote;
                        outcome.force_with_lease_used = (params.push_req.force_with_lease_oid != null);
                        if (params.push_req.dst_ref != null && params.push_req.dst_ref.strip () != "") {
                            bname = RemoteSummaries.short_ref_name (params.push_req.dst_ref);
                        } else if (params.push_req.src_ref != null && params.push_req.src_ref.strip () != ""
                                   && params.push_req.src_ref.strip () != "HEAD") {
                            bname = RemoteSummaries.short_ref_name (params.push_req.src_ref);
                        }
                    }
                    break;
                case OpKind.PUSH_DELETE:
                    rname = params.str_a;
                    bname = RemoteSummaries.short_ref_name (params.str_b);
                    break;
                case OpKind.PULL_INTEGRATE:
                    if (params.pull_req != null) {
                        rname = params.pull_req.remote;
                        bname = params.pull_req.branch;
                    }
                    break;
                default:
                    return;
            }
            if ((bname == null || bname == "") && session.head != null && !session.head.detached) {
                bname = session.head.branch;
            }
            if (rname != null && rname.strip () != "") {
                rname = rname.strip ();
                outcome.remote_name = rname;
                if (session.config != null) {
                    string key = "remote.%s.url".printf (rname);
                    foreach (var entry in session.config.entries) {
                        if (entry.key == key && entry.value != null && entry.value.strip () != "") {
                            outcome.remote_url = entry.value.strip ();
                            break;
                        }
                    }
                }
            }
            if (bname != null && bname != "") {
                outcome.branch_name = bname;
            }
        }
    }
}
