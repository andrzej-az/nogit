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
        public OperationLog log { get; private set; }

        public bool busy { get; private set; default = false; }
        public string? current_operation_title { get; private set; default = null; }

        private int active_count = 0;
        private CommitRequest? last_failed_commit_req = null;

        public bool can_retry_commit_without_hooks {
            get { return last_failed_commit_req != null; }
        }

        public signal void operation_finished (OpOutcome outcome);

        public RepositoryOperations (RepositorySession session,
                                     GitOperations backend,
                                     JobQueue? job_queue = null) {
            Object (repo_key: session.repo_key, backend: backend, job_queue: job_queue);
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
            public int index = 0;
            public Oid? oid = null;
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
            ABORT_OPERATION,
            SET_CONFIG,
            REMOTE_ADD,
            REMOTE_RENAME,
            REMOTE_REMOVE,
            REMOTE_SET_URL
        }

        /*
         * Holds neither the owner nor the session: jobs stay in the job history, and the session
         * comes from the job context while the job runs.
         */
        private class RepoOpJob : OperationJob {
            private GitOperations backend;
            private OpKind op_kind;
            private OpParams params;

            public Oid? head_before { get; private set; }
            public OpStatus status { get; private set; default = OpStatus.OK; }
            public Oid? commit_oid { get; private set; default = null; }

            /** Emitted on the main loop when the job starts running (after waiting in the queue). */
            public signal void started ();

            public RepoOpJob (RepositoryOperations owner,
                              string title,
                              RefreshScope refresh_after,
                              OpKind op_kind,
                              OpParams params) {
                base (title, owner.repo_key, refresh_after);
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
            bool suppress_all_errors = false
        ) {
            var session = this.session;   // strong for the duration of the operation
            if (session == null || session.closed) {
                var closed_outcome = new OpOutcome (OpOutcomeKind.FAILED, title, OpStatus.OK,
                                                    new GitError.FAILED ("The repository was closed"));
                operation_finished (closed_outcome);
                return closed_outcome;
            }
            active_count++;
            if (!busy) {
                busy = true;
            }
            if (current_operation_title == null) {
                current_operation_title = title;   // the running one takes over in `started`
            }

            Oid? fallback_head = session.head != null ? session.head.oid : null;
            GLib.Error? op_err = null;
            bool cancelled = false;

            var job = new RepoOpJob (this, title, refresh_after, kind, params);
            var self_ref = GLib.WeakRef (this);
            string job_title = title;
            ulong started_id = job.started.connect (() => {
                var self = self_ref.get () as RepositoryOperations;
                if (self != null) {
                    self.current_operation_title = job_title;
                }
            });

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
                session.suspend_watcher ();
                try {
                    yield job.run (ctx);
                } catch (GLib.IOError.CANCELLED e) {
                    cancelled = true;
                    op_err = e;
                } catch (GLib.Error e) {
                    op_err = e;
                }
                session.resume_watcher (refresh_after);
            }

            job.disconnect (started_id);   // the job outlives this call in the job history

            bool should_refresh = !session.closed && refresh_after != RefreshScope.NONE
                && (op_err == null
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

            active_count--;
            if (active_count <= 0) {
                active_count = 0;
                busy = false;
                current_operation_title = null;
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
            if (suppress_all_errors) {
                outcome.mark_error_suppressed ();
            } else if (suppress_git_code >= 0) {
                outcome.suppress_git_code ((GitError) suppress_git_code);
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
            var p = new OpParams ();
            p.str_a = name;
            return yield run_op (
                "Deleting tag",
                RefreshScope.REFS,
                OpKind.DELETE_TAG,
                p,
                "Deleted tag %s".printf (name)
            );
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
    }
}
