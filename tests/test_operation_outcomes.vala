using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.Fixtures;

namespace NoGitTests {

    private class MockTrashService : GLib.Object, TrashService {
        public Gee.ArrayList<string> trashed_paths = new Gee.ArrayList<string> ();
        public Gee.ArrayList<string> deleted_paths = new Gee.ArrayList<string> ();

        public async void trash (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            trashed_paths.add (file.get_path () ?? "");
        }

        public async void delete_permanently (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            deleted_paths.add (file.get_path () ?? "");
        }
    }

    private class ProxyGitOperations : GLib.Object, GitOperations {
        private FakeGitBackend inner;
        public OpStatus? stash_apply_override = null;
        public PullResult? pull_integrate_override = null;
        public string[]? next_server_messages = null;
        public bool? last_fetch_interactive = null;
        public int fetch_calls = 0;
        public int pull_integrate_calls = 0;

        public ProxyGitOperations (FakeGitBackend inner) {
            this.inner = inner;
        }

        public void reset_call_counts () {
            fetch_calls = 0;
            pull_integrate_calls = 0;
        }

        private void emit_server_messages (ProgressSink? progress) {
            if (progress != null && next_server_messages != null) {
                foreach (string line in next_server_messages) {
                    progress.server_message (line);
                }
            }
            next_server_messages = null;
        }

        public async void refresh_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.refresh_index (r, c);
        }

        public async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.stage (r, paths, c);
        }

        public async void stage_all (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.stage_all (r, c);
        }

        public async void unstage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.unstage (r, paths, c);
        }

        public async void move_path (RepoInfo r, string from, string to, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.move_path (r, from, to, c);
        }

        public async void remove_paths (RepoInfo r, Gee.List<string> paths, bool keep_files, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.remove_paths (r, paths, keep_files, c);
        }

        public async void stash_push_paths (RepoInfo r, string? message, Gee.List<string> paths, bool include_untracked, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.stash_push_paths (r, message, paths, include_untracked, c);
        }

        public async Gee.List<string> discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.discard (r, paths, include_staged, c);
        }

        public async void apply_patch (RepoInfo r, GLib.Bytes patch, ApplyTarget target, bool reverse, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.apply_patch (r, patch, target, reverse, c);
        }

        public async void write_index_entry (RepoInfo r, string path, GLib.Bytes content, string? expected_oid = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.write_index_entry (r, path, content, expected_oid, c);
        }

        public async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.commit (r, req, c);
        }

        public async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.create_branch (r, name, start, checkout, c);
        }

        public async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.switch_to (r, target, c);
        }

        public async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.rename_branch (r, old_name, new_name, c);
        }

        public async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.delete_branch (r, name, force, c);
        }

        public async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.create_tag (r, name, target, message, c);
        }

        public async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.delete_tag (r, name, c);
        }
        public async void rename_tag (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.rename_tag (r, old_name, new_name, c);
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.stash_push (r, message, include_untracked, keep_index, c);
        }

        public async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            if (stash_apply_override != null) {
                var res = stash_apply_override;
                stash_apply_override = null;
                return res;
            }
            return yield inner.stash_apply (r, index, pop, c, expected_oid);
        }

        public async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            yield inner.stash_drop (r, index, c, expected_oid);
        }

        public async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.reset (r, target, mode, c);
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.revert (r, commit, c);
        }

        public async SequenceResult merge (RepoInfo r, MergeRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.merge (r, req, c);
        }

        public async SequenceResult rebase (RepoInfo r, RebaseRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.rebase (r, req, progress, c);
        }

        public async SequenceResult cherry_pick (RepoInfo r, CherryPickRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.cherry_pick (r, req, progress, c);
        }

        public async SequenceResult revert_many (RepoInfo r, RevertRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.revert_many (r, req, progress, c);
        }

        public async SequenceResult continue_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.continue_operation (r, c);
        }

        public async SequenceResult skip_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.skip_operation (r, c);
        }

        public async void resolve_conflict (RepoInfo r, string path, ConflictResolution resolution, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.resolve_conflict (r, path, resolution, c);
        }

        public async void restore_conflict (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.restore_conflict (r, path, c);
        }

        public async Gee.ArrayList<Gee.ArrayList<string>?> conflict_base_regions (RepoInfo r, ConflictEntry entry, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.conflict_base_regions (r, entry, c);
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.abort_operation (r, c);
        }

        public async void clear_autostash_marker (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.clear_autostash_marker (r, c);
        }

        public async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.set_config (r, key, value, c);
        }

        public async void set_config_values (RepoInfo r, string key, string[] values, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.set_config_values (r, key, values, c);
        }

        public async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.remote_add (r, name, url, c);
        }

        public async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.remote_rename (r, old_name, new_name, c);
        }

        public async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.remote_remove (r, name, c);
        }

        public async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.remote_set_url (r, name, url, c);
        }

        public async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.init (directory, initial_branch, c);
        }

        public async void fetch (RepoInfo r, FetchRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error {
            fetch_calls++;
            last_fetch_interactive = (env != null) ? (bool?) env.interactive : null;
            emit_server_messages (progress);
            yield inner.fetch (r, req, progress, c, env);
        }

        public async PullResult pull_integrate (RepoInfo r, PullRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            pull_integrate_calls++;
            if (pull_integrate_override != null) {
                var res = pull_integrate_override;
                pull_integrate_override = null;
                return res;
            }
            return yield inner.pull_integrate (r, req, c);
        }

        public async PullResult pull (RepoInfo r, PullRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error {
            return yield inner.pull (r, req, progress, c, env);
        }

        public async PushResult push (RepoInfo r, PushRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error {
            emit_server_messages (progress);
            return yield inner.push (r, req, progress, c, env);
        }

        public async PushResult push_delete (RepoInfo r, string remote, string ref_name, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error {
            emit_server_messages (progress);
            return yield inner.push_delete (r, remote, ref_name, progress, c, env);
        }

        public async RepoInfo clone (CloneRequest req, ProgressSink? progress = null, GLib.Cancellable? c = null, NetworkEnv? env = null) throws GLib.Error {
            return yield inner.clone (req, progress, c, env);
        }

        public async void worktree_add (RepoInfo r, WorktreeAddRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_add (r, req, c);
        }

        public async void worktree_move (RepoInfo r, GLib.File from, GLib.File to, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_move (r, from, to, c);
        }

        public async void worktree_lock (RepoInfo r, GLib.File path, string? reason = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_lock (r, path, reason, c);
        }

        public async void worktree_unlock (RepoInfo r, GLib.File path, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_unlock (r, path, c);
        }

        public async void worktree_remove (RepoInfo r, GLib.File path, bool force = false, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_remove (r, path, force, c);
        }

        public async void worktree_prune (RepoInfo r, GLib.File? only_under_prefix = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.worktree_prune (r, only_under_prefix, c);
        }

        public async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.set_global_config (key, value, c);
        }

        public async void write_commit_graph (RepoInfo r, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.write_commit_graph (r, progress, c);
        }

        public async Gee.List<string> format_patch (RepoInfo r, Gee.List<Oid?> commits, GLib.File out_dir, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.format_patch (r, commits, out_dir, c);
        }

        public async void start_maintenance (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.start_maintenance (r, c);
        }

        public async bool test_untracked_cache (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.test_untracked_cache (r, c);
        }

        public async void rebuild_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.rebuild_index (r, c);
        }

        public async void submodule_update (RepoInfo r, string? path = null, bool init = true, bool recursive = true, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_update (r, path, init, recursive, c);
        }

        public async void submodule_sync (RepoInfo r, string? path = null, bool recursive = true, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_sync (r, path, recursive, c);
        }

        public async void submodule_absorbgitdirs (RepoInfo r, string? path = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_absorbgitdirs (r, path, c);
        }

        public async void submodule_set_url (RepoInfo r, string path, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_set_url (r, path, url, c);
        }

        public async void submodule_init_update (
            RepoInfo r,
            string[]? paths = null,
            bool init = true,
            bool recursive = true,
            SubmoduleUpdateMode mode = SubmoduleUpdateMode.RECORDED,
            int jobs = 0,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            yield inner.submodule_init_update (r, paths, init, recursive, mode, jobs, progress, c, env);
        }

        public async void submodule_add (
            RepoInfo r,
            string url,
            string path,
            string? branch = null,
            string? name = null,
            bool recursive = true,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            yield inner.submodule_add (r, url, path, branch, name, recursive, progress, c, env);
        }

        public async void submodule_deinit (RepoInfo r, string path, bool force = false, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_deinit (r, path, force, c);
        }

        public async void submodule_remove (RepoInfo r, string path, bool force = false, bool delete_module_dir = false, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_remove (r, path, force, delete_module_dir, c);
        }

        public async void submodule_set_branch (RepoInfo r, string path, string? branch, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.submodule_set_branch (r, path, branch, c);
        }

        public async void resolve_submodule_conflict (RepoInfo r, string path, Oid oid, bool checkout_in_submodule = false, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.resolve_submodule_conflict (r, path, oid, checkout_in_submodule, c);
        }
    }

    private struct OutcomeRow {
        public string scenario;
        public string op_tag;
        public OpOutcomeKind kind;
        public OpStatus status;
        public string title;
        public string? summary;
        public string? summary_prefix;
        public RefreshScope refresh_after;
        public JobKind job_kind;
        public bool user_visible;
        public string? write_cancel_noun;
        public bool is_commit;
        public bool force_with_lease_used;
        public string? remote_name;
        public string? remote_url;
        public string? branch_name;
        public string? context_note;
        public bool error_suppressed;
        public int expected_git_code;
        public bool can_retry_commit;
        public bool can_retry_remote;
        public bool expect_token_issued;
        public string? expected_untracked;
        public int extra_jobs;
    }

    private static Gee.HashSet<string>? global_covered_tags = null;

    private class Harness : GLib.Object {
        public FakeGitBackend fake;
        public ProxyGitOperations? proxy;
        public MockTrashService trash;
        public AppServices services;
        public RepositorySession session;
        public RepositoryOperations ops;
        public Job? last_enqueued_job = null;
        public int last_token_active_mid_op = -1;
        public Gee.HashSet<string> covered_op_tags = new Gee.HashSet<string> ();
        private ulong enqueued_id = 0;
        private ulong entered_id = 0;

        public Harness (bool with_proxy = false) {
            fake = new FakeGitBackend ();
            trash = new MockTrashService ();
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            proxy = with_proxy ? new ProxyGitOperations (fake) : null;
            services = new AppServices (fake, settings, null, 0, false, false, proxy, trash);

            RepositorySession? s = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
                    try { s = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (s != null);
            session = s;
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            ops = session.operations;
            assert (ops != null);

            enqueued_id = services.jobs.job_enqueued.connect ((job) => {
                if (job is OperationJob) {
                    last_enqueued_job = job;
                }
            });
            entered_id = fake.method_entered.connect ((method) => {
                if (last_token_active_mid_op < services.credentials.askpass.active_token_count) {
                    last_token_active_mid_op = services.credentials.askpass.active_token_count;
                }
            });
        }

        public void dispose_harness () {
            if (enqueued_id != 0) {
                services.jobs.disconnect (enqueued_id);
                enqueued_id = 0;
            }
            if (entered_id != 0) {
                fake.disconnect (entered_id);
                entered_id = 0;
            }
            services.shutdown ();
        }

        public delegate void OpRunner (out OpOutcome? outcome);

        public OpOutcome verify_row (OutcomeRow row, OpRunner runner) {
            covered_op_tags.add (row.op_tag);
            if (global_covered_tags != null) {
                global_covered_tags.add (row.op_tag);
            }
            last_enqueued_job = null;
            last_token_active_mid_op = 0;
            int log_before = ops.log.records.size;
            int issued_before = services.credentials.askpass.total_tokens_issued;
            int revoked_before = services.credentials.askpass.total_tokens_revoked;
            var hist_before = services.job_center.history.get_n_items ();
            var hist_top_before = hist_before > 0 ? services.job_center.history.get_item (0) : null;

            OpOutcome? outcome = null;
            runner (out outcome);
            assert (outcome != null);

            string ctx = "[%s]".printf (row.scenario);
            if (outcome.kind != row.kind) {
                error ("%s outcome.kind: got %s, expected %s (err=%s)",
                    ctx, outcome.kind.to_string (), row.kind.to_string (),
                    outcome.error != null ? outcome.error.message : "none");
            }
            if (outcome.status != row.status) {
                error ("%s outcome.status: got %s, expected %s",
                    ctx, outcome.status.to_string (), row.status.to_string ());
            }
            if (outcome.title != row.title) {
                error ("%s outcome.title: got '%s', expected '%s'", ctx, outcome.title, row.title);
            }
            if (row.summary != null) {
                if (outcome.summary != row.summary) {
                    error ("%s outcome.summary: got '%s', expected '%s'",
                        ctx, outcome.summary ?? "<null>", row.summary);
                }
            } else if (row.summary_prefix != null) {
                if (outcome.summary == null || !outcome.summary.has_prefix (row.summary_prefix)) {
                    error ("%s outcome.summary: got '%s', expected prefix '%s'",
                        ctx, outcome.summary ?? "<null>", row.summary_prefix);
                }
            } else {
                if (outcome.summary != null) {
                    error ("%s outcome.summary: got '%s', expected <null>", ctx, outcome.summary);
                }
            }
            assert (outcome.is_commit == row.is_commit);
            assert (outcome.force_with_lease_used == row.force_with_lease_used);
            if (outcome.remote_name != row.remote_name) {
                error ("%s remote_name: got '%s', expected '%s'",
                    ctx, outcome.remote_name ?? "<null>", row.remote_name ?? "<null>");
            }
            if (outcome.remote_url != row.remote_url) {
                error ("%s remote_url: got '%s', expected '%s'",
                    ctx, outcome.remote_url ?? "<null>", row.remote_url ?? "<null>");
            }
            if (outcome.branch_name != row.branch_name) {
                error ("%s branch_name: got '%s', expected '%s'",
                    ctx, outcome.branch_name ?? "<null>", row.branch_name ?? "<null>");
            }
            if (outcome.context_note != row.context_note) {
                error ("%s context_note: got '%s', expected '%s'",
                    ctx, outcome.context_note ?? "<null>", row.context_note ?? "<null>");
            }
            if (outcome.is_error_suppressed () != row.error_suppressed) {
                error ("%s is_error_suppressed: got %s, expected %s",
                    ctx, outcome.is_error_suppressed ().to_string (), row.error_suppressed.to_string ());
            }
            if (row.expected_git_code >= 0) {
                assert (outcome.error != null && outcome.error is GitError && outcome.error.code == row.expected_git_code);
            }
            if (row.expected_untracked != null) {
                assert (outcome.paths_left_untracked != null && outcome.paths_left_untracked.size == 1);
                assert (outcome.paths_left_untracked.get (0) == row.expected_untracked);
            }

            // Job checks
            assert (last_enqueued_job != null);
            assert (last_enqueued_job.title == row.title);
            if (last_enqueued_job.refresh_after != row.refresh_after) {
                error ("%s job.refresh_after: got %d, expected %d",
                    ctx, (int) last_enqueued_job.refresh_after, (int) row.refresh_after);
            }
            assert (last_enqueued_job.kind == row.job_kind);
            assert (last_enqueued_job.user_visible == row.user_visible);
            if (last_enqueued_job.write_cancel_noun != row.write_cancel_noun) {
                error ("%s job.write_cancel_noun: got '%s', expected '%s'",
                    ctx, last_enqueued_job.write_cancel_noun ?? "<null>", row.write_cancel_noun ?? "<null>");
            }
            if (row.user_visible || row.kind == OpOutcomeKind.FAILED) {
                assert (services.job_center.history.get_item (0) == last_enqueued_job);
            } else {
                assert (services.job_center.history.get_item (0) == hist_top_before);
            }

            // OperationLog check
            assert (ops.log.records.size == log_before + 1 + row.extra_jobs);
            var rec = ops.log.latest ();
            assert (rec != null && rec.title == row.title && rec.outcome == row.kind);

            // Retry flags
            if (ops.can_retry_commit_without_hooks != row.can_retry_commit) {
                error ("%s can_retry_commit_without_hooks: got %s, expected %s",
                    ctx, ops.can_retry_commit_without_hooks.to_string (), row.can_retry_commit.to_string ());
            }
            if (ops.can_retry_remote_op != row.can_retry_remote) {
                error ("%s can_retry_remote_op: got %s, expected %s",
                    ctx, ops.can_retry_remote_op.to_string (), row.can_retry_remote.to_string ());
            }

            // Askpass token lifecycle
            int expected_delta = row.expect_token_issued ? 1 : 0;
            if (services.credentials.askpass.total_tokens_issued != issued_before + expected_delta) {
                error ("%s total_tokens_issued delta: got %d, expected %d",
                    ctx, services.credentials.askpass.total_tokens_issued - issued_before, expected_delta);
            }
            if (services.credentials.askpass.total_tokens_revoked != revoked_before + expected_delta) {
                error ("%s total_tokens_revoked delta: got %d, expected %d",
                    ctx, services.credentials.askpass.total_tokens_revoked - revoked_before, expected_delta);
            }
            assert (services.credentials.askpass.active_token_count == 0);
            if (row.expect_token_issued && row.kind != OpOutcomeKind.CANCELLED) {
                assert (last_token_active_mid_op == 1);
            }
            assert (!ops.busy);
            assert (!ops.network_busy);

            return outcome;
        }
    }

    private const string ORIGIN_URL = "https://github.com/nogit-examples/features-odyssey.git";

    private static void cancel_when_entered (Harness h, string method_name) {
        ulong sig = 0;
        sig = h.fake.method_entered.connect ((m) => {
            if (m == method_name && h.last_enqueued_job != null) {
                h.last_enqueued_job.cancel ();
                h.fake.disconnect (sig);
                sig = 0;
            }
        });
    }

    private static Oid add_local_commit (Harness h, string path, string content, string subject) {
        h.fake.write_fake_worktree (h.session.info, path, new GLib.Bytes (content.data));
        OpOutcome? out_st = null;
        TestAsync.run ((done) => {
            h.ops.stage.begin (TestHelpers.str_list ({ path }), (o, r) => {
                out_st = h.ops.stage.end (r);
                done ();
            });
        });
        assert (out_st != null && out_st.ok);
        OpOutcome? out_cm = null;
        TestAsync.run ((done) => {
            var req = new CommitRequest () { message = subject };
            h.ops.commit.begin (req, (o, r) => {
                out_cm = h.ops.commit.end (r);
                done ();
            });
        });
        assert (out_cm != null && out_cm.ok && out_cm.commit_oid != null);
        return out_cm.commit_oid;
    }

    private static void test_index_and_commit_outcomes () {
        var h = new Harness ();

        h.verify_row ({
            "refresh_index ok", "RefreshIndexOp", OpOutcomeKind.OK, OpStatus.OK,
            "Refreshing index", "Index refreshed", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.refresh_index.begin ((obj, r) => { res = h.ops.refresh_index.end (r); done (); }); });
            o = res;
        });

        h.fake.fail_next (new GitError.INDEX_LOCKED ("locked"), "refresh_index");
        h.verify_row ({
            "refresh_index fail", "RefreshIndexOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Refreshing index", null, null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, (int) GitError.INDEX_LOCKED, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.refresh_index.begin ((obj, r) => { res = h.ops.refresh_index.end (r); done (); }); });
            o = res;
        });

        cancel_when_entered (h, "refresh_index");
        h.verify_row ({
            "refresh_index cancel", "RefreshIndexOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Refreshing index", null, null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.refresh_index.begin ((obj, r) => { res = h.ops.refresh_index.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "stage 1 file", "StageOp", OpOutcomeKind.OK, OpStatus.OK,
            "Staging", "Staged 1 file", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stage.begin (TestHelpers.str_list ({ "console/web/templates/propulsion.html" }), (obj, r) => {
                    res = h.ops.stage.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "unstage 1 file", "UnstageOp", OpOutcomeKind.OK, OpStatus.OK,
            "Unstaging", "Unstaged 1 file", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.unstage.begin (TestHelpers.str_list ({ "console/web/templates/propulsion.html" }), (obj, r) => {
                    res = h.ops.unstage.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "stage 2 files", "StageOp", OpOutcomeKind.OK, OpStatus.OK,
            "Staging", "Staged 2 files", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stage.begin (TestHelpers.str_list ({ "console/web/templates/propulsion.html", "console/docs/console.md" }), (obj, r) => {
                    res = h.ops.stage.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "unstage 2 files", "UnstageOp", OpOutcomeKind.OK, OpStatus.OK,
            "Unstaging", "Unstaged 2 files", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.unstage.begin (TestHelpers.str_list ({ "console/web/templates/propulsion.html", "console/docs/console.md" }), (obj, r) => {
                    res = h.ops.unstage.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "stage_all", "StageAllOp", OpOutcomeKind.OK, OpStatus.OK,
            "Staging all", "Staged all changes", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.stage_all.begin ((obj, r) => { res = h.ops.stage_all.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "unstage_all when staged", "UnstageOp", OpOutcomeKind.OK, OpStatus.OK,
            "Unstaging", null, "Unstaged ", RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.unstage_all.begin ((obj, r) => { res = h.ops.unstage_all.end (r); done (); }); });
            o = res;
        });

        OpOutcome? empty_unstage = null;
        TestAsync.run ((done) => { h.ops.unstage_all.begin ((obj, r) => { empty_unstage = h.ops.unstage_all.end (r); done (); }); });
        assert (empty_unstage == null);

        // Discard 1 unstaged file
        h.verify_row ({
            "discard 1 file", "DiscardOp", OpOutcomeKind.OK, OpStatus.OK,
            "Discarding changes", "Discarded 1 file", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.discard.begin (TestHelpers.str_list ({ "console/docs/console.md" }), false, (obj, r) => {
                    res = h.ops.discard.end (r); done ();
                });
            });
            o = res;
        });

        // Stage untracked file, then discard 2 paths with include_staged=true -> paths_left_untracked populated
        TestAsync.run ((done) => {
            h.ops.stage.begin (TestHelpers.str_list ({ "docs/ground-station-notes.md" }), (obj, r) => { h.ops.stage.end (r); done (); });
        });
        h.verify_row ({
            "discard 2 files include_staged", "DiscardOp", OpOutcomeKind.OK, OpStatus.OK,
            "Discarding changes", "Discarded 2 files", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, "docs/ground-station-notes.md"
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.discard.begin (TestHelpers.str_list ({ "docs/ground-station-notes.md", "console/web/templates/propulsion.html" }), true, (obj, r) => {
                    res = h.ops.discard.end (r); done ();
                });
            });
            o = res;
        });

        // Apply patch forward/reverse to index and reverse to worktree
        add_local_commit (h, "patch_test.txt", "line1\nline2\n", "Base patch_test.txt");
        h.fake.write_fake_worktree (h.session.info, "patch_test.txt", new GLib.Bytes ("line1\nchanged\n".data));

        var patch_bytes = new GLib.Bytes ((
            "diff --git a/patch_test.txt b/patch_test.txt\n" +
            "--- a/patch_test.txt\n" +
            "+++ b/patch_test.txt\n" +
            "@@ -1,2 +1,2 @@\n" +
            " line1\n" +
            "-line2\n" +
            "+changed\n"
        ).data);

        h.verify_row ({
            "apply_patch stage hunk", "ApplyPatchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Staging hunk", "Staged hunk", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.apply_patch.begin (patch_bytes, ApplyTarget.INDEX, false, (obj, r) => {
                    res = h.ops.apply_patch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "apply_patch unstage hunk", "ApplyPatchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Unstaging hunk", "Unstaged hunk", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.apply_patch.begin (patch_bytes, ApplyTarget.INDEX, true, (obj, r) => {
                    res = h.ops.apply_patch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "apply_patch revert hunk", "ApplyPatchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Reverting hunk", "Reverted hunk", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.apply_patch.begin (patch_bytes, ApplyTarget.WORKTREE, true, (obj, r) => {
                    res = h.ops.apply_patch.end (r); done ();
                });
            });
            o = res;
        });

        // write_index_entry: ok, unsuppressed conflict, suppressed conflict
        h.verify_row ({
            "write_index_entry ok", "WriteIndexEntryOp", OpOutcomeKind.OK, OpStatus.OK,
            "Saving index", "Saved index entry", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.write_index_entry.begin ("patch_test.txt", new GLib.Bytes ("line1\nupdated\n".data), null, false, (obj, r) => {
                    res = h.ops.write_index_entry.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "write_index_entry conflict unsuppressed", "WriteIndexEntryOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Saving index", null, null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, (int) GitError.CONFLICT, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.write_index_entry.begin ("patch_test.txt", new GLib.Bytes ("x".data), "wrong-oid", false, (obj, r) => {
                    res = h.ops.write_index_entry.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "write_index_entry conflict suppressed", "WriteIndexEntryOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Saving index", null, null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.CONFLICT, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.write_index_entry.begin ("patch_test.txt", new GLib.Bytes ("x".data), "wrong-oid", true, (obj, r) => {
                    res = h.ops.write_index_entry.end (r); done ();
                });
            });
            o = res;
        });

        // Commit: HOOK_FAILED -> can_retry_commit_without_hooks, then retry_commit_without_hooks
        OpOutcome? no_retry = null;
        TestAsync.run ((done) => { h.ops.retry_commit_without_hooks.begin ((obj, r) => { no_retry = h.ops.retry_commit_without_hooks.end (r); done (); }); });
        assert (no_retry == null);

        h.fake.fail_next (new GitError.HOOK_FAILED ("pre-commit failed"), "commit");
        h.verify_row ({
            "commit hook failed", "CommitOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Committing", null, null, RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, true, false, null, null, null, null, false, (int) GitError.HOOK_FAILED, true, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.commit.begin (new CommitRequest () { message = "Test commit" }, (obj, r) => {
                    res = h.ops.commit.end (r); done ();
                });
            });
            o = res;
        });

        var retry_cm = h.verify_row ({
            "retry_commit_without_hooks ok", "CommitOp", OpOutcomeKind.OK, OpStatus.OK,
            "Committing", null, "Committed ", RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, true, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_commit_without_hooks.begin ((obj, r) => {
                    res = h.ops.retry_commit_without_hooks.end (r); done ();
                });
            });
            o = res;
        });
        assert (retry_cm.commit_oid != null);
        assert (retry_cm.summary == "Committed %s".printf (retry_cm.commit_oid.short_hex ()));

        // Commit with HOOK_FAILED when no_verify is already true does NOT enable retry
        h.fake.fail_next (new GitError.HOOK_FAILED ("hook"), "commit");
        h.verify_row ({
            "commit hook failed with no_verify=true", "CommitOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Committing", null, null, RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, true, false, null, null, null, null, false, (int) GitError.HOOK_FAILED, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.commit.begin (new CommitRequest () { message = "No verify", no_verify = true }, (obj, r) => {
                    res = h.ops.commit.end (r); done ();
                });
            });
            o = res;
        });

        h.dispose_harness ();
    }

    private static void discard_all_dirty (Harness h) {
        if (h.session.status == null || h.session.status.entries.size == 0) {
            return;
        }
        var paths = new Gee.ArrayList<string> ();
        foreach (var e in h.session.status.entries) {
            paths.add (e.path);
        }
        TestAsync.run ((done) => {
            h.ops.discard.begin (paths, true, (obj, r) => {
                h.ops.discard.end (r); done ();
            });
        });
    }

    private static void clean_worktree_completely (Harness h) {
        discard_all_dirty (h);
        if (h.session.status != null) {
            foreach (var e in h.session.status.entries) {
                h.fake.primary_state.worktree_files.unset (e.path);
            }
            h.fake.primary_state.rebuild_status ();
            TestAsync.run ((done) => {
                h.session.refresh_now.begin (RefreshScope.STATUS, (obj, r) => {
                    h.session.refresh_now.end (r); done ();
                });
            });
        }
    }

    private static void clear_sample_conflicts (Harness h) {
        var st = h.fake.primary_state;
        st.conflict_by_path.clear ();
        st.stage1_files.clear ();
        st.stage2_files.clear ();
        st.stage3_files.clear ();
        st.rebuild_status ();
    }

    /* File menu operations: rename (git mv), remove (git rm), stash of selected paths. */
    private static void test_file_menu_outcomes () {
        var h = new Harness ();
        string file = "console/web/templates/propulsion.html";
        string moved = "console/web/templates/propulsion2.html";

        h.verify_row ({
            "move_path ok", "MovePathOp", OpOutcomeKind.OK, OpStatus.OK,
            "Renaming", "Renamed propulsion.html to propulsion2.html", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.move_path.begin (file, moved, (obj, r) => {
                    res = h.ops.move_path.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "stash_push_paths ok", "StashPushPathsOp", OpOutcomeKind.OK, OpStatus.OK,
            "Saving stash", "Stashed 1 file", null, RefreshScope.STASHES | RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_push_paths.begin ("wip-path", TestHelpers.str_list ({ "console/docs/console.md" }), false, (obj, r) => {
                    res = h.ops.stash_push_paths.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "remove_paths keep files", "RemovePathsOp", OpOutcomeKind.OK, OpStatus.OK,
            "Removing", "Removed 1 file", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.remove_paths.begin (TestHelpers.str_list ({ moved }), true, (obj, r) => {
                    res = h.ops.remove_paths.end (r); done ();
                });
            });
            o = res;
        });
    }

    private static void test_ref_and_stash_outcomes () {
        var h = new Harness (true);
        var st = h.fake.primary_state;
        clear_sample_conflicts (h);
        string base_branch = st.head.branch;

        h.verify_row ({
            "create_branch no checkout", "CreateBranchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Creating branch", "Created branch topic-a", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.create_branch.begin ("topic-a", "HEAD", false, false, false, (obj, r) => {
                    res = h.ops.create_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "create_branch with checkout", "CreateBranchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Creating branch", "Switched to topic-b", null, RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.create_branch.begin ("topic-b", "HEAD", true, false, false, (obj, r) => {
                    res = h.ops.create_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.fake.fail_next (new GitError.WOULD_OVERWRITE ("dirty"), "create_branch");
        h.verify_row ({
            "create_branch suppress_would_overwrite", "CreateBranchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Creating branch", null, null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.WOULD_OVERWRITE, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.create_branch.begin ("topic-c", "HEAD", false, true, false, (obj, r) => {
                    res = h.ops.create_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.fake.fail_next (new GitError.FAILED ("err"), "create_branch");
        h.verify_row ({
            "create_branch suppress_all", "CreateBranchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Creating branch", null, null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.FAILED, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.create_branch.begin ("topic-d", "HEAD", false, false, true, (obj, r) => {
                    res = h.ops.create_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "rename_branch", "RenameBranchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Renaming branch", "Renamed topic-b to topic-renamed", null, RefreshScope.HEAD | RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.rename_branch.begin ("topic-b", "topic-renamed", (obj, r) => {
                    res = h.ops.rename_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "switch_to ok", "SwitchToOp", OpOutcomeKind.OK, OpStatus.OK,
            "Switching branch", "Switched", null, RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (new SwitchTarget.local (base_branch), false, false, (obj, r) => {
                    res = h.ops.switch_to.end (r); done ();
                });
            });
            o = res;
        });

        h.fake.fail_next (new GitError.WOULD_OVERWRITE ("dirty"), "switch_to");
        h.verify_row ({
            "switch_to suppress_would_overwrite", "SwitchToOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Switching branch", null, null, RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.WOULD_OVERWRITE, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.switch_to.begin (new SwitchTarget.local ("topic-a"), true, false, (obj, r) => {
                    res = h.ops.switch_to.end (r); done ();
                });
            });
            o = res;
        });

        h.fake.fail_next (new GitError.NOT_FULLY_MERGED ("unmerged"), "delete_branch");
        h.verify_row ({
            "delete_branch suppress_not_fully_merged", "DeleteBranchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Deleting branch", null, null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.NOT_FULLY_MERGED, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_branch.begin ("topic-a", false, true, (obj, r) => {
                    res = h.ops.delete_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "delete_branch ok", "DeleteBranchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deleting branch", "Deleted branch topic-a", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_branch.begin ("topic-a", true, false, (obj, r) => {
                    res = h.ops.delete_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "create_tag", "CreateTagOp", OpOutcomeKind.OK, OpStatus.OK,
            "Creating tag", "Created tag v9.9.9", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.create_tag.begin ("v9.9.9", "HEAD", "Release tag", (obj, r) => {
                    res = h.ops.create_tag.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "rename_tag", "RenameTagOp", OpOutcomeKind.OK, OpStatus.OK,
            "Renaming tag", "Renamed tag v9.9.9 to v9.9.10", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.rename_tag.begin ("v9.9.9", "v9.9.10", (obj, r) => {
                    res = h.ops.rename_tag.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "delete_tag", "DeleteTagOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deleting tag", "Deleted tag v9.9.10", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_tag.begin ("v9.9.10", (obj, r) => {
                    res = h.ops.delete_tag.end (r); done ();
                });
            });
            o = res;
        });

        // Stashes: push, apply (pop=false), pop (pop=true), drop, conflict refresh, proxy OpStatus.CONFLICTS
        h.verify_row ({
            "stash_push ok", "StashPushOp", OpOutcomeKind.OK, OpStatus.OK,
            "Saving stash", "Saved stash", null, RefreshScope.STASHES | RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_push.begin ("wip-test", true, false, false, (obj, r) => {
                    res = h.ops.stash_push.end (r); done ();
                });
            });
            o = res;
        });

        h.fake.fail_next (new GitError.NOTHING_TO_COMMIT ("clean"), "stash_push");
        h.verify_row ({
            "stash_push suppress_all", "StashPushOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Saving stash", null, null, RefreshScope.STASHES | RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, true, (int) GitError.NOTHING_TO_COMMIT, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_push.begin ("empty", false, false, true, (obj, r) => {
                    res = h.ops.stash_push.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "stash_apply pop=false", "StashApplyOp", OpOutcomeKind.OK, OpStatus.OK,
            "Applying stash", "Applied stash", null, RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_apply.begin (0, false, null, (obj, r) => {
                    res = h.ops.stash_apply.end (r); done ();
                });
            });
            o = res;
        });

        // Clean worktree before pop; untracked file still in worktree triggers STASH_UNTRACKED_EXISTS + refresh
        discard_all_dirty (h);
        h.fake.reset_counts ();
        h.verify_row ({
            "stash_apply STASH_UNTRACKED_EXISTS refreshes", "StashApplyOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Popping stash", null, null, RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, (int) GitError.STASH_UNTRACKED_EXISTS, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_apply.begin (0, true, null, (obj, r) => {
                    res = h.ops.stash_apply.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.fake.stashes_calls > 0 && h.fake.status_calls > 0);

        // Remove the untracked file and tracked changes, then pop succeeds
        discard_all_dirty (h);
        st.worktree_files.unset ("docs/ground-station-notes.md");
        st.rebuild_status ();

        h.verify_row ({
            "stash_apply pop=true", "StashApplyOp", OpOutcomeKind.OK, OpStatus.OK,
            "Popping stash", "Popped stash", null, RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_apply.begin (0, true, null, (obj, r) => {
                    res = h.ops.stash_apply.end (r); done ();
                });
            });
            o = res;
        });

        // Stash apply returning OpStatus.CONFLICTS
        h.proxy.stash_apply_override = OpStatus.CONFLICTS;
        h.verify_row ({
            "stash_apply status conflicts", "StashApplyOp", OpOutcomeKind.OK, OpStatus.CONFLICTS,
            "Applying stash", "Stash applied with conflicts", null, RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_apply.begin (0, false, null, (obj, r) => {
                    res = h.ops.stash_apply.end (r); done ();
                });
            });
            o = res;
        });

        // Stash conflict error triggers refresh_on_conflict_err
        h.fake.reset_counts ();
        h.fake.fail_next (new GitError.STASH_CONFLICT ("conflict"), "stash_apply");
        h.verify_row ({
            "stash_apply STASH_CONFLICT refreshes", "StashApplyOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Popping stash", null, null, RefreshScope.STASHES | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, (int) GitError.STASH_CONFLICT, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_apply.begin (0, true, null, (obj, r) => {
                    res = h.ops.stash_apply.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.fake.stashes_calls > 0 && h.fake.status_calls > 0);

        h.verify_row ({
            "stash_drop ok", "StashDropOp", OpOutcomeKind.OK, OpStatus.OK,
            "Dropping stash", "Dropped stash", null, RefreshScope.STASHES | RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.stash_drop.begin (0, st.stashes.get (0).oid, (obj, r) => {
                    res = h.ops.stash_drop.end (r); done ();
                });
            });
            o = res;
        });

        h.dispose_harness ();
    }

    private static void test_history_and_conflict_outcomes () {
        var h = new Harness ();
        var st = h.fake.primary_state;
        clear_sample_conflicts (h);
        string base_branch = st.head.branch;
        Oid base_oid = st.head.oid;

        // Clean working tree
        discard_all_dirty (h);

        Oid c1 = add_local_commit (h, "hist_a.txt", "alpha\n", "Add alpha");
        Oid c2 = add_local_commit (h, "hist_b.txt", "beta\n", "Add beta");

        h.verify_row ({
            "reset ok", "ResetOp", OpOutcomeKind.OK, OpStatus.OK,
            "Resetting", "Reset to %s".printf (c1.short_hex ()), null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.reset.begin (c1, ResetMode.HARD, (obj, r) => { res = h.ops.reset.end (r); done (); });
            });
            o = res;
        });

        h.verify_row ({
            "reset_with_summary override", "ResetOp", OpOutcomeKind.OK, OpStatus.OK,
            "Resetting", "Custom reset summary", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.reset_with_summary.begin (c2, ResetMode.HARD, "Custom reset summary", (obj, r) => {
                    res = h.ops.reset_with_summary.end (r); done ();
                });
            });
            o = res;
        });

        // Revert ok
        h.verify_row ({
            "revert ok", "RevertOp", OpOutcomeKind.OK, OpStatus.OK,
            "Reverting commit", "Reverted %s".printf (c2.short_hex ()), null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.revert.begin (c2, (obj, r) => { res = h.ops.revert.end (r); done (); }); });
            o = res;
        });

        // Revert conflict -> OpStatus.CONFLICTS
        Oid c_file1 = add_local_commit (h, "conflict_f.txt", "v1\n", "Conflict f v1");
        add_local_commit (h, "conflict_f.txt", "v2\n", "Conflict f v2");
        h.verify_row ({
            "revert conflicts", "RevertOp", OpOutcomeKind.OK, OpStatus.CONFLICTS,
            "Reverting commit", "Revert stopped with conflicts", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.revert.begin (c_file1, (obj, r) => { res = h.ops.revert.end (r); done (); }); });
            o = res;
        });

        // Abort the revert conflict
        h.verify_row ({
            "abort_operation", "AbortOp", OpOutcomeKind.OK, OpStatus.OK,
            "Aborting", "Aborted", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.abort_operation.begin ((obj, r) => { res = h.ops.abort_operation.end (r); done (); }); });
            o = res;
        });

        // Merge: create side branch from base_oid modifying conflict_f.txt differently
        Oid tip_main = st.head.oid;
        TestAsync.run ((done) => {
            h.ops.create_branch.begin ("side-merge", base_oid.hex, true, false, false, (obj, r) => {
                h.ops.create_branch.end (r); done ();
            });
        });
        add_local_commit (h, "conflict_f.txt", "side\n", "Side change");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local (base_branch), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });

        h.verify_row ({
            "merge conflicts", "MergeOp", OpOutcomeKind.OK, OpStatus.CONFLICTS,
            "Merging side-merge", "Merge stopped with conflicts", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.merge.begin (new MergeRequest () { target = "side-merge" }, (obj, r) => {
                    res = h.ops.merge.end (r); done ();
                });
            });
            o = res;
        });

        // Abort merge conflict before testing clean merge
        TestAsync.run ((done) => {
            h.ops.abort_operation.begin ((obj, r) => { h.ops.abort_operation.end (r); done (); });
        });

        // Clean merge on side-clean branch
        TestAsync.run ((done) => {
            h.ops.create_branch.begin ("side-clean", tip_main.hex, true, false, false, (obj, r) => {
                h.ops.create_branch.end (r); done ();
            });
        });
        add_local_commit (h, "clean_side.txt", "clean\n", "Clean side commit");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local (base_branch), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });
        h.verify_row ({
            "merge ok", "MergeOp", OpOutcomeKind.OK, OpStatus.OK,
            "Merging side-clean", "Merged side-clean", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.merge.begin (new MergeRequest () { target = "side-clean", mode = MergeMode.NO_FF }, (obj, r) => {
                    res = h.ops.merge.end (r); done ();
                });
            });
            o = res;
        });

        // Rebase onto base_branch -> conflict -> restore_conflict -> resolve_conflict -> continue_operation
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local ("side-merge"), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });
        h.verify_row ({
            "rebase conflicts", "RebaseOp", OpOutcomeKind.OK, OpStatus.CONFLICTS,
            "Rebasing onto %s".printf (base_branch), "Stopped with conflicts", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "rebase", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.rebase.begin (new RebaseRequest () { upstream = base_branch }, (obj, r) => {
                    res = h.ops.rebase.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "restore_conflict", "RestoreConflictOp", OpOutcomeKind.OK, OpStatus.OK,
            "Restoring conflict in conflict_f.txt", "Restored conflict markers in conflict_f.txt", null,
            RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.restore_conflict.begin ("conflict_f.txt", (obj, r) => {
                    res = h.ops.restore_conflict.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "resolve_conflict", "ResolveConflictOp", OpOutcomeKind.OK, OpStatus.OK,
            "Resolving conflict_f.txt", "Resolved conflict_f.txt", null,
            RefreshScope.STATUS | RefreshScope.STATE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.resolve_conflict.begin ("conflict_f.txt", ConflictResolution.use_current (), (obj, r) => {
                    res = h.ops.resolve_conflict.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "continue_operation after rebase", "ContinueOp", OpOutcomeKind.OK, OpStatus.OK,
            "Continuing operation", "Rebase finished", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.continue_operation.begin ((obj, r) => { res = h.ops.continue_operation.end (r); done (); });
            });
            o = res;
        });

        // Second rebase conflict for skip_operation
        TestAsync.run ((done) => {
            h.ops.create_branch.begin ("side-skip", base_oid.hex, true, false, false, (obj, r) => {
                h.ops.create_branch.end (r); done ();
            });
        });
        add_local_commit (h, "conflict_f.txt", "skip-side\n", "Side skip change");
        TestAsync.run ((done) => {
            h.ops.rebase.begin (new RebaseRequest () { upstream = base_branch }, (obj, r) => {
                h.ops.rebase.end (r); done ();
            });
        });

        h.verify_row ({
            "skip_operation", "SkipOp", OpOutcomeKind.OK, OpStatus.OK,
            "Skipping commit", "Rebase finished", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.skip_operation.begin ((obj, r) => { res = h.ops.skip_operation.end (r); done (); });
            });
            o = res;
        });

        cancel_when_entered (h, "rebase");
        h.verify_row ({
            "rebase cancel", "RebaseOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Rebasing onto %s".printf (base_branch), null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "rebase", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.rebase.begin (new RebaseRequest () { upstream = base_branch }, (obj, r) => {
                    res = h.ops.rebase.end (r); done ();
                });
            });
            o = res;
        });

        // Cherry-pick (1 commit, 2 commits, cancel) and revert_many (1 commit, 2 commits, cancel)
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local (base_branch), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });
        TestAsync.run ((done) => {
            h.ops.create_branch.begin ("cp-src", base_oid.hex, true, false, false, (obj, r) => {
                h.ops.create_branch.end (r); done ();
            });
        });
        Oid cp1 = add_local_commit (h, "cp1.txt", "1\n", "CP 1");
        Oid cp2 = add_local_commit (h, "cp2.txt", "2\n", "CP 2");
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local (base_branch), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });

        var cp_req1 = new CherryPickRequest ();
        cp_req1.commits.add (cp1);
        h.verify_row ({
            "cherry_pick 1 commit", "CherryPickOp", OpOutcomeKind.OK, OpStatus.OK,
            "Cherry-picking", "Cherry-pick finished", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "cherry-pick", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.cherry_pick.begin (cp_req1, (obj, r) => { res = h.ops.cherry_pick.end (r); done (); });
            });
            o = res;
        });

        var cp_req2 = new CherryPickRequest ();
        cp_req2.commits.add (cp1);
        cp_req2.commits.add (cp2);
        cancel_when_entered (h, "cherry_pick");
        h.verify_row ({
            "cherry_pick 2 commits cancel", "CherryPickOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Cherry-picking 2 commits", null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "cherry-pick", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.cherry_pick.begin (cp_req2, (obj, r) => { res = h.ops.cherry_pick.end (r); done (); });
            });
            o = res;
        });

        var rv_req1 = new RevertRequest ();
        rv_req1.commits.add (st.head.oid);
        h.verify_row ({
            "revert_many 1 commit", "RevertManyOp", OpOutcomeKind.OK, OpStatus.OK,
            "Reverting", "Revert finished", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "revert", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.revert_many.begin (rv_req1, (obj, r) => { res = h.ops.revert_many.end (r); done (); });
            });
            o = res;
        });

        var rv_req2 = new RevertRequest ();
        rv_req2.commits.add (c1);
        rv_req2.commits.add (c2);
        cancel_when_entered (h, "revert_many");
        h.verify_row ({
            "revert_many 2 commits cancel", "RevertManyOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Reverting 2 commits", null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES,
            JobKind.WRITE, true, "revert", false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.revert_many.begin (rv_req2, (obj, r) => { res = h.ops.revert_many.end (r); done (); });
            });
            o = res;
        });

        h.dispose_harness ();
    }

    private static void test_config_and_remote_outcomes () {
        var h = new Harness (true);
        var st = h.fake.primary_state;
        clear_sample_conflicts (h);
        clean_worktree_completely (h);
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local ("develop"), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });

        h.verify_row ({
            "set_config", "SetConfigOp", OpOutcomeKind.OK, OpStatus.OK,
            "Saving setting", "Saved settings", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.set_config.begin ("user.name", "Ada", (obj, r) => { res = h.ops.set_config.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "set_config_values", "SetConfigValuesOp", OpOutcomeKind.OK, OpStatus.OK,
            "Saving setting", "Saved settings", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.set_config_values.begin ("nogit.worktree.copyFiles", { ".env", ".vscode/" }, (obj, r) => {
                    res = h.ops.set_config_values.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "remote_add", "RemoteAddOp", OpOutcomeKind.OK, OpStatus.OK,
            "Adding remote", "Added remote mirror", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.remote_add.begin ("mirror", "https://example.invalid/mirror.git", (obj, r) => {
                    res = h.ops.remote_add.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "remote_set_url", "RemoteSetUrlOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating remote", "Updated remote mirror", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.remote_set_url.begin ("mirror", "https://example.invalid/mirror2.git", (obj, r) => {
                    res = h.ops.remote_set_url.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "remote_rename", "RemoteRenameOp", OpOutcomeKind.OK, OpStatus.OK,
            "Renaming remote", "Renamed remote mirror", null, RefreshScope.CONFIG | RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.remote_rename.begin ("mirror", "backup", (obj, r) => {
                    res = h.ops.remote_rename.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "remote_remove", "RemoteRemoveOp", OpOutcomeKind.OK, OpStatus.OK,
            "Removing remote", "Removed remote backup", null, RefreshScope.CONFIG | RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.remote_remove.begin ("backup", (obj, r) => {
                    res = h.ops.remote_remove.end (r); done ();
                });
            });
            o = res;
        });

        // Empty retry_last_remote_op returns null
        OpOutcome? no_remote_retry = null;
        TestAsync.run ((done) => {
            h.ops.retry_last_remote_op.begin ((obj, r) => { no_remote_retry = h.ops.retry_last_remote_op.end (r); done (); });
        });
        assert (no_remote_retry == null);

        // Fetch: interactive with new remote commit + clears background_note
        h.session.background_note = "Stale auth warning";
        st.add_remote_commit ("origin", "develop", "Upstream update");
        h.proxy.next_server_messages = { "remote: Welcome" };
        var fetch_out = h.verify_row ({
            "fetch origin updated", "FetchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Fetching origin", "origin: 1 branch updated", null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, false, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.session.background_note == null);
        assert (fetch_out.server_messages != null && fetch_out.server_messages.size == 1 && fetch_out.server_messages.get (0) == "remote: Welcome");

        // Fetch fail with suppress_all_errors=true, user_visible=true -> does NOT set retry
        h.fake.fail_next (new GitError.AUTH_FAILED ("suppressed visible"), "fetch");
        h.verify_row ({
            "fetch visible suppressed fail does not set retry", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, true, (int) GitError.AUTH_FAILED, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, true, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });

        // Fetch fail with user_visible=false, suppress_all_errors=false -> does NOT set retry
        h.fake.fail_next (new GitError.FAILED ("background unsuppressed"), "fetch");
        h.verify_row ({
            "fetch background unsuppressed fail does not set retry", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, false, null, false, false, "origin", ORIGIN_URL, "develop", null, false, (int) GitError.FAILED, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, false, false, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });

        // Fetch all remotes, non-interactive, background (user_visible=false), suppressed fail does not set retry
        h.fake.fail_next (new GitError.AUTH_FAILED ("need creds"), "fetch");
        h.verify_row ({
            "fetch all background suppressed fail", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching all remotes", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, false, null, false, false, null, null, "develop", null, true, (int) GitError.AUTH_FAILED, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest (), null, false, true, false, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });

        // Non-interactive user-visible fetch fail -> retry_last_remote_op runs interactive & user-visible fetch
        h.fake.fail_next (new GitError.FAILED ("net drop"), "fetch");
        h.verify_row ({
            "fetch non-interactive fail sets retry", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, (int) GitError.FAILED, false, true, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, false, false, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.proxy.last_fetch_interactive == false);

        h.verify_row ({
            "retry_last_remote_op runs fetch interactively", "FetchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Fetching origin", "Already up to date", null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });
        assert (h.proxy.last_fetch_interactive == true);

        // State clearing: failed fetch sets retry state, subsequent successful remote op clears it
        h.fake.fail_next (new GitError.FAILED ("temp drop"), "fetch");
        h.verify_row ({
            "fetch fail sets retry before clearing check", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, (int) GitError.FAILED, false, true, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, false, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "successful fetch clears pending remote retry state", "FetchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Fetching origin", "Already up to date", null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, false, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });
        TestAsync.run ((done) => {
            h.ops.retry_last_remote_op.begin ((obj, r) => { no_remote_retry = h.ops.retry_last_remote_op.end (r); done (); });
        });
        assert (no_remote_retry == null);

        // Fetch cancel revokes token
        cancel_when_entered (h, "fetch");
        h.verify_row ({
            "fetch cancel", "FetchOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.fetch.begin (new FetchRequest () { remote = "origin" }, null, true, false, true, (obj, r) => {
                    res = h.ops.fetch.end (r); done ();
                });
            });
            o = res;
        });

        // Push: fail with context_note & commit_count & force_with_lease -> retry preserves them
        TestAsync.run ((done) => {
            h.ops.create_branch.begin ("push-branch", "HEAD", true, false, false, (obj, r) => {
                h.ops.create_branch.end (r); done ();
            });
        });
        add_local_commit (h, "push_f.txt", "push\n", "Push commit");

        var push_req = new PushRequest () {
            remote = "origin",
            src_ref = "refs/heads/push-branch",
            dst_ref = "refs/heads/push-branch",
            set_upstream = true,
            force_with_lease_oid = ""
        };

        h.fake.fail_next (new GitError.FAILED ("push hiccup"), "push");
        h.verify_row ({
            "push fail preserves retry context", "PushOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Pushing to origin", null, null, RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.CONFIG,
            JobKind.NETWORK, true, null, false, true, "origin", ORIGIN_URL, "push-branch", "Local commit saved", false, (int) GitError.FAILED, false, true, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (push_req, null, false, 1, "Local commit saved", (obj, r) => {
                    res = h.ops.push.end (r); done ();
                });
            });
            o = res;
        });

        h.proxy.next_server_messages = { "remote: Create PR" };
        var push_retry_out = h.verify_row ({
            "retry_last_remote_op runs push", "PushOp", OpOutcomeKind.OK, OpStatus.OK,
            "Pushing to origin", "Created origin/push-branch", null, RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.CONFIG,
            JobKind.NETWORK, true, null, false, true, "origin", ORIGIN_URL, "push-branch", "Local commit saved", false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });
        assert (push_retry_out.server_messages != null && push_retry_out.server_messages.size == 1);

        // Push update onto existing remote branch: fail -> retry preserves commit_count in summary and context_note
        add_local_commit (h, "push_f2.txt", "push2\n", "Push commit 2");
        add_local_commit (h, "push_f3.txt", "push3\n", "Push commit 3");
        h.fake.fail_next (new GitError.FAILED ("push update hiccup"), "push");
        h.verify_row ({
            "push update fail preserves commit_count and context_note", "PushOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Pushing to origin", null, null, RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.CONFIG,
            JobKind.NETWORK, true, null, false, true, "origin", ORIGIN_URL, "push-branch", "2 commits waiting", false, (int) GitError.FAILED, false, true, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (push_req, null, false, 2, "2 commits waiting", (obj, r) => {
                    res = h.ops.push.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "retry_last_remote_op push preserves commit_count summary and context_note", "PushOp", OpOutcomeKind.OK, OpStatus.OK,
            "Pushing to origin", "Pushed 2 commits to origin/push-branch", null, RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.CONFIG,
            JobKind.NETWORK, true, null, false, true, "origin", ORIGIN_URL, "push-branch", "2 commits waiting", false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });

        // Push cancel revokes token
        cancel_when_entered (h, "push");
        h.verify_row ({
            "push cancel", "PushOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Pushing to origin", null, null, RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.CONFIG,
            JobKind.NETWORK, true, null, false, true, "origin", ORIGIN_URL, "push-branch", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.push.begin (push_req, null, false, 1, null, (obj, r) => {
                    res = h.ops.push.end (r); done ();
                });
            });
            o = res;
        });

        // Push delete fail -> retry -> ok
        h.fake.fail_next (new GitError.FAILED ("del hiccup"), "push");
        h.verify_row ({
            "push_delete fail sets retry", "PushDeleteOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Deleting push-branch on origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "push-branch", null, false, (int) GitError.FAILED, false, true, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.push_delete.begin ("origin", "refs/heads/push-branch", null, false, (obj, r) => {
                    res = h.ops.push_delete.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "retry_last_remote_op runs push_delete", "PushDeleteOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deleting push-branch on origin", "Deleted origin/push-branch", null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "push-branch", null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });

        // Pull: fetch fails -> retry runs pull -> pull_integrate ok
        TestAsync.run ((done) => {
            h.ops.switch_to.begin (new SwitchTarget.local ("develop"), false, false, (obj, r) => {
                h.ops.switch_to.end (r); done ();
            });
        });

        var pull_req = new PullRequest () { remote = "origin", branch = "develop", mode = PullMode.MERGE };
        h.fake.fail_next (new GitError.FAILED ("fetch part failed"), "fetch");
        h.verify_row ({
            "pull fetch fail sets retry", "FetchOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Fetching origin", null, null, RefreshScope.REFS | RefreshScope.STATUS,
            JobKind.NETWORK, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, (int) GitError.FAILED, false, true, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, false, false, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });

        // Retry runs fetch (1 token) + pull_integrate (0 tokens) -> fast-forwards the earlier upstream commit
        h.proxy.next_server_messages = { "remote: Pull banner" };
        var pull_retry_out = h.verify_row ({
            "retry_last_remote_op runs pull", "PullIntegrateOp", OpOutcomeKind.OK, OpStatus.OK,
            "Pulling origin/develop", "Fast-forwarded by 1 commit", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });
        assert (pull_retry_out.server_messages != null && pull_retry_out.server_messages.size == 1);

        // Second pull is up to date (NOTHING_TO_DO)
        h.verify_row ({
            "pull up to date", "PullIntegrateOp", OpOutcomeKind.OK, OpStatus.NOTHING_TO_DO,
            "Pulling origin/develop", "Already up to date", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, false, false, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });

        // Pull integrate NOT_FAST_FORWARD suppressed + sets retry -> retry runs full pull (fetch + pull_integrate)
        h.fake.fail_next (new GitError.NOT_FAST_FORWARD ("non-ff"), "pull_integrate");
        h.verify_row ({
            "pull integrate NOT_FAST_FORWARD suppressed", "PullIntegrateOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Pulling origin/develop", null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, true, (int) GitError.NOT_FAST_FORWARD, false, true, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, false, true, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });

        h.proxy.reset_call_counts ();
        h.verify_row ({
            "retry_last_remote_op after pull integrate fail runs full pull", "PullIntegrateOp", OpOutcomeKind.OK, OpStatus.NOTHING_TO_DO,
            "Pulling origin/develop", "Already up to date", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.retry_last_remote_op.begin ((obj, r) => { res = h.ops.retry_last_remote_op.end (r); done (); });
            });
            o = res;
        });
        assert (h.proxy.fetch_calls == 1 && h.proxy.pull_integrate_calls == 1);

        // Pull fail with suppress_all_errors=true does NOT set retry
        h.fake.fail_next (new GitError.FAILED ("suppressed pull integrate"), "pull_integrate");
        h.verify_row ({
            "pull integrate suppress_all_errors does not set retry", "PullIntegrateOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Pulling origin/develop", null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, true, (int) GitError.FAILED, false, false, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, true, false, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });

        // Pull integrate CONFLICTS and AUTOSTASH_CONFLICT via proxy
        h.proxy.pull_integrate_override = new PullResult (PullStatus.CONFLICTS, false, 0, "Pull had conflicts");
        h.verify_row ({
            "pull integrate CONFLICTS", "PullIntegrateOp", OpOutcomeKind.OK, OpStatus.CONFLICTS,
            "Pulling origin/develop", "Pull had conflicts", null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, -1, false, false, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, false, false, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });

        h.fake.reset_counts ();
        h.proxy.pull_integrate_override = new PullResult (PullStatus.AUTOSTASH_CONFLICT, false, 0, "Autostash conflict");
        h.verify_row ({
            "pull integrate AUTOSTASH_CONFLICT", "PullIntegrateOp", OpOutcomeKind.FAILED, OpStatus.CONFLICTS,
            "Pulling origin/develop", null, null,
            RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS | RefreshScope.STATE | RefreshScope.STASHES | RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, "origin", ORIGIN_URL, "develop", null, false, (int) GitError.STASH_CONFLICT, false, true, true, null, 1
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.pull.begin (pull_req, false, false, (obj, r) => { res = h.ops.pull.end (r); done (); });
            });
            o = res;
        });
        assert (h.fake.status_calls > 0 && h.fake.stashes_calls > 0);

        h.dispose_harness ();
    }

    private static void test_maintenance_worktree_and_submodule_outcomes () {
        var h = new Harness ();
        var st = h.fake.primary_state;
        st.seed_demo_submodules ();
        TestAsync.run ((done) => {
            h.session.refresh_now.begin (RefreshScope.ALL, (obj, r) => { h.session.refresh_now.end (r); done (); });
        });

        h.verify_row ({
            "write_commit_graph", "WriteCommitGraphOp", OpOutcomeKind.OK, OpStatus.OK,
            "Writing commit-graph", "Commit-graph written", null, RefreshScope.NONE,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.write_commit_graph.begin ((obj, r) => { res = h.ops.write_commit_graph.end (r); done (); }); });
            o = res;
        });

        string patch_dir = "";
        try {
            patch_dir = DirUtils.make_tmp ("nogit-outcome-patches-XXXXXX");
        } catch (GLib.Error e) {
            error (e.message);
        }
        var patch_commits = new Gee.ArrayList<Oid?> ();
        patch_commits.add (h.session.head.oid);
        h.verify_row ({
            "format_patch", "FormatPatchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Writing patches", "Wrote 1 patch to " + patch_dir, null, RefreshScope.NONE,
            JobKind.READ, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.format_patch.begin (patch_commits, GLib.File.new_for_path (patch_dir), (obj, r) => {
                    res = h.ops.format_patch.end (r);
                    done ();
                });
            });
            o = res;
        });
        try {
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (patch_dir));
        } catch (GLib.Error e) {}

        h.verify_row ({
            "start_maintenance", "StartMaintenanceOp", OpOutcomeKind.OK, OpStatus.OK,
            "Starting git maintenance", "Background git maintenance enabled", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.start_maintenance.begin ((obj, r) => { res = h.ops.start_maintenance.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "rebuild_index", "RebuildIndexOp", OpOutcomeKind.OK, OpStatus.OK,
            "Rebuilding index", "Index rebuilt from HEAD", null, RefreshScope.STATUS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.rebuild_index.begin ((obj, r) => { res = h.ops.rebuild_index.end (r); done (); }); });
            o = res;
        });

        // test_untracked_cache runs outside the job queue
        int log_before = h.ops.log.records.size;
        h.fake.untracked_cache_supported = true;
        bool uc_ok = false;
        TestAsync.run ((done) => { h.ops.test_untracked_cache.begin ((obj, r) => { uc_ok = h.ops.test_untracked_cache.end (r); done (); }); });
        assert (uc_ok);
        h.fake.fail_next (new GitError.FAILED ("unsupported"), "test_untracked_cache");
        bool uc_err = true;
        TestAsync.run ((done) => { h.ops.test_untracked_cache.begin ((obj, r) => { uc_err = h.ops.test_untracked_cache.end (r); done (); }); });
        assert (!uc_err);
        assert (h.ops.log.records.size == log_before);

        // Worktrees
        var wt_path = "/demo/features-odyssey-wt1";
        st.worktrees.add (new WorktreeInfo (File.new_for_path (wt_path), st.head.oid, "wt-branch", false, false, false));
        st.worktrees.add (new WorktreeInfo (File.new_for_path ("/demo/features-odyssey-prunable"), st.head.oid, "old", false, false, false, true));

        h.verify_row ({
            "worktree_lock", "WorktreeLockOp", OpOutcomeKind.OK, OpStatus.OK,
            "Locking worktree", "Locked worktree", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_lock.begin (wt_path, "portable disk", (obj, r) => { res = h.ops.worktree_lock.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "worktree_unlock", "WorktreeLockOp", OpOutcomeKind.OK, OpStatus.OK,
            "Unlocking worktree", "Unlocked worktree", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_unlock.begin (wt_path, (obj, r) => { res = h.ops.worktree_unlock.end (r); done (); }); });
            o = res;
        });

        var added_path = "/demo/features-odyssey-wt-added";
        h.verify_row ({
            "worktree_add", "WorktreeAddOp", OpOutcomeKind.OK, OpStatus.OK,
            "Creating worktree", "Created worktree", null, RefreshScope.REFS | RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                var req = new WorktreeAddRequest.new_branch (File.new_for_path (added_path), "wt-added");
                h.ops.worktree_add.begin (req, null, "teal", false, (obj, r) => { res = h.ops.worktree_add.end (r); done (); });
            });
            o = res;
        });
        assert (st.config.get_string ("nogit.worktree.features-odyssey-wt-added.color") == "teal");

        h.verify_row ({
            "worktree_submodule_init", "WorktreeSubmoduleInitOp", OpOutcomeKind.OK, OpStatus.OK,
            "Initialising submodules in worktree", "Initialised submodules in worktree", null, RefreshScope.NONE,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_submodule_init.begin (added_path, true, (obj, r) => { res = h.ops.worktree_submodule_init.end (r); done (); }); });
            o = res;
        });

        // D8: stash inside another worktree; its changes go, the shared stash list grows.
        RepoInfo? added_info = null;
        TestAsync.run ((done) => { h.fake.open.begin (File.new_for_path (added_path), null, (obj, r) => {
            try { added_info = h.fake.open.end (r); } catch (GLib.Error e) { error (e.message); }
            done ();
        }); });
        var added_st = h.fake.state_for (added_info);
        added_st.worktree_files.set ("scratch.txt", new GLib.Bytes ("x\n".data));
        added_st.rebuild_status ();
        int stashes_before = st.stashes.size;
        h.verify_row ({
            "worktree_stash", "WorktreeStashOp", OpOutcomeKind.OK, OpStatus.OK,
            "Stashing changes in worktree", "Stashed changes in worktree", null, RefreshScope.STASHES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_stash.begin (added_path, "before removal", (obj, r) => { res = h.ops.worktree_stash.end (r); done (); }); });
            o = res;
        });
        assert (added_st.status.entries.size == 0);
        assert (st.stashes.size == stashes_before + 1);

        var moved_path = "/demo/features-odyssey-wt1-moved";
        h.verify_row ({
            "worktree_move", "WorktreeMoveOp", OpOutcomeKind.OK, OpStatus.OK,
            "Moving worktree", "Moved worktree", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_move.begin (wt_path, moved_path, (obj, r) => { res = h.ops.worktree_move.end (r); done (); }); });
            o = res;
        });
        wt_path = moved_path;

        h.verify_row ({
            "worktree_remove", "WorktreeRemoveOp", OpOutcomeKind.OK, OpStatus.OK,
            "Removing worktree", "Removed worktree", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_remove.begin (wt_path, false, (obj, r) => { res = h.ops.worktree_remove.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "worktree_prune", "WorktreePruneOp", OpOutcomeKind.OK, OpStatus.OK,
            "Pruning worktrees", "Pruned stale worktrees", null, RefreshScope.REFS,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.worktree_prune.begin ((obj, r) => { res = h.ops.worktree_prune.end (r); done (); }); });
            o = res;
        });

        // Submodules
        h.verify_row ({
            "submodule_update all", "SubmoduleUpdateOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodules", "Updated submodules", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.submodule_update.begin (null, true, true, (obj, r) => { res = h.ops.submodule_update.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "submodule_update one", "SubmoduleUpdateOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodule libs/core", "Updated submodules", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.submodule_update.begin ("libs/core", true, true, (obj, r) => { res = h.ops.submodule_update.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "submodule_sync", "SubmoduleSyncOp", OpOutcomeKind.OK, OpStatus.OK,
            "Syncing submodule URLs", "Synced submodule URLs", null, RefreshScope.CONFIG,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.submodule_sync.begin (null, true, (obj, r) => { res = h.ops.submodule_sync.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "submodule_absorbgitdirs", "SubmoduleAbsorbOp", OpOutcomeKind.OK, OpStatus.OK,
            "Absorbing embedded submodule .git directories", "Absorbed submodule .git directories", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => { h.ops.submodule_absorbgitdirs.begin (null, (obj, r) => { res = h.ops.submodule_absorbgitdirs.end (r); done (); }); });
            o = res;
        });

        h.verify_row ({
            "submodule_set_url", "SubmoduleSetUrlOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodule URL", "Updated submodule URL", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_set_url.begin ("libs/core", "https://example.invalid/core.git", (obj, r) => {
                    res = h.ops.submodule_set_url.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_init_update interactive", "SubmoduleInitUpdateOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodule vendor/sdk", "Updated submodules", null, RefreshScope.ALL,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                var req = new SubmoduleUpdateRequest () { paths = { "vendor/sdk" }, interactive = true };
                h.ops.submodule_init_update.begin (req, (obj, r) => { res = h.ops.submodule_init_update.end (r); done (); });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_init_update non-interactive", "SubmoduleInitUpdateOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodules", "Updated submodules", null, RefreshScope.ALL,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                var req = new SubmoduleUpdateRequest () { paths = { "vendor/sdk", "libs/ui" }, interactive = false };
                h.ops.submodule_init_update.begin (req, (obj, r) => { res = h.ops.submodule_init_update.end (r); done (); });
            });
            o = res;
        });

        cancel_when_entered (h, "submodule_init_update");
        h.verify_row ({
            "submodule_init_update cancel", "SubmoduleInitUpdateOp", OpOutcomeKind.CANCELLED, OpStatus.OK,
            "Updating submodules", null, null, RefreshScope.ALL,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                var req = new SubmoduleUpdateRequest () { interactive = true };
                h.ops.submodule_init_update.begin (req, (obj, r) => { res = h.ops.submodule_init_update.end (r); done (); });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_add interactive", "SubmoduleAddOp", OpOutcomeKind.OK, OpStatus.OK,
            "Adding submodule libs/new", "Added submodule libs/new", null, RefreshScope.ALL,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, true, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_add.begin ("https://example.invalid/new.git", "libs/new", "main", true, true, (obj, r) => {
                    res = h.ops.submodule_add.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_add non-interactive", "SubmoduleAddOp", OpOutcomeKind.OK, OpStatus.OK,
            "Adding submodule libs/new2", "Added submodule libs/new2", null, RefreshScope.ALL,
            JobKind.NETWORK, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_add.begin ("https://example.invalid/new2.git", "libs/new2", null, true, false, (obj, r) => {
                    res = h.ops.submodule_add.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_set_branch", "SubmoduleSetBranchOp", OpOutcomeKind.OK, OpStatus.OK,
            "Updating submodule branch", "Updated submodule branch", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_set_branch.begin ("libs/new", "next", (obj, r) => {
                    res = h.ops.submodule_set_branch.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_deinit", "SubmoduleDeinitOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deinitialising submodule libs/new", "Deinitialised submodule libs/new", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_deinit.begin ("libs/new", false, (obj, r) => {
                    res = h.ops.submodule_deinit.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "submodule_remove", "SubmoduleRemoveOp", OpOutcomeKind.OK, OpStatus.OK,
            "Removing submodule libs/new", "Removed submodule libs/new", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.submodule_remove.begin ("libs/new", true, false, (obj, r) => {
                    res = h.ops.submodule_remove.end (r); done ();
                });
            });
            o = res;
        });

        h.verify_row ({
            "resolve_submodule_conflict", "ResolveSubmoduleConflictOp", OpOutcomeKind.OK, OpStatus.OK,
            "Resolving submodule libs/ui", "Resolved submodule libs/ui", null, RefreshScope.ALL,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.resolve_submodule_conflict.begin ("libs/ui", st.submodules_list.get (1).recorded_oid, true, (obj, r) => {
                    res = h.ops.resolve_submodule_conflict.end (r); done ();
                });
            });
            o = res;
        });

        string mod_sub = GLib.Path.build_filename (st.info.common_dir.get_path (), "modules", "libs", "new");
        h.verify_row ({
            "delete_submodule_modules_dir trash", "DeleteSubmoduleModulesDirOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deleting submodule cache", "Moved .git/modules cache to Trash", null, RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_submodule_modules_dir.begin (mod_sub, false, (obj, r) => {
                    res = h.ops.delete_submodule_modules_dir.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.trash.trashed_paths.size == 1 && h.trash.trashed_paths.get (0) == mod_sub);

        h.verify_row ({
            "delete_submodule_modules_dir permanent", "DeleteSubmoduleModulesDirOp", OpOutcomeKind.OK, OpStatus.OK,
            "Deleting submodule cache", "Deleted .git/modules cache", null, RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, -1, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_submodule_modules_dir.begin (mod_sub, true, (obj, r) => {
                    res = h.ops.delete_submodule_modules_dir.end (r); done ();
                });
            });
            o = res;
        });
        assert (h.trash.deleted_paths.size == 1 && h.trash.deleted_paths.get (0) == mod_sub);

        h.verify_row ({
            "delete_submodule_modules_dir outside modules fails validation", "DeleteSubmoduleModulesDirOp", OpOutcomeKind.FAILED, OpStatus.OK,
            "Deleting submodule cache", null, null, RefreshScope.SUBMODULES,
            JobKind.WRITE, true, null, false, false, null, null, null, null, false, (int) GitError.VALIDATION, false, false, false, null
        }, (out o) => {
            OpOutcome? res = null;
            TestAsync.run ((done) => {
                h.ops.delete_submodule_modules_dir.begin ("/tmp/not-a-module", false, (obj, r) => {
                    res = h.ops.delete_submodule_modules_dir.end (r); done ();
                });
            });
            o = res;
        });

        h.dispose_harness ();
    }

    private static Gee.HashSet<string> discover_repo_op_classes () {
        string? ops_dir = GLib.Environment.get_variable ("NOGIT_OPS_DIR");
        if (ops_dir == null || ops_dir == "") {
            ops_dir = GLib.Path.build_filename ("src", "services", "operations", "ops");
        }
        var found = new Gee.HashSet<string> ();
        try {
            var dir = GLib.Dir.open (ops_dir, 0);
            var rx = new GLib.Regex ("(?:internal|public)\\s+class\\s+(\\w+)\\s*:\\s*RepoOp\\b");
            string? name = null;
            while ((name = dir.read_name ()) != null) {
                if (!name.has_suffix (".vala")) {
                    continue;
                }
                string path = GLib.Path.build_filename (ops_dir, name);
                string contents;
                GLib.FileUtils.get_contents (path, out contents);
                GLib.MatchInfo mi;
                if (rx.match (contents, 0, out mi)) {
                    do {
                        found.add (mi.fetch (1));
                    } while (mi.next ());
                }
            }
        } catch (GLib.Error e) {
            error ("Failed to scan RepoOp subclasses under '%s': %s", ops_dir, e.message);
        }
        if (found.size < 53) {
            error ("Expected at least 53 RepoOp subclasses under '%s', found %d", ops_dir, found.size);
        }
        return found;
    }

    private static void test_all_ops_covered () {
        if (global_covered_tags == null || global_covered_tags.size == 0) {
            global_covered_tags = new Gee.HashSet<string> ();
            test_index_and_commit_outcomes ();
            test_file_menu_outcomes ();
            test_ref_and_stash_outcomes ();
            test_history_and_conflict_outcomes ();
            test_config_and_remote_outcomes ();
            test_maintenance_worktree_and_submodule_outcomes ();
        }
        var expected_ops = discover_repo_op_classes ();
        foreach (string op_name in expected_ops) {
            if (!global_covered_tags.contains (op_name)) {
                error ("RepoOp subclass '%s' was not covered in characterization rows", op_name);
            }
        }
        foreach (string covered in global_covered_tags) {
            if (!expected_ops.contains (covered)) {
                error ("Characterization tag '%s' has no matching RepoOp subclass", covered);
            }
        }
        global_covered_tags = new Gee.HashSet<string> ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        global_covered_tags = new Gee.HashSet<string> ();

        Test.add_func ("/operations/outcomes/index_and_commit", test_index_and_commit_outcomes);
        Test.add_func ("/operations/outcomes/file_menu", test_file_menu_outcomes);
        Test.add_func ("/operations/outcomes/ref_and_stash", test_ref_and_stash_outcomes);
        Test.add_func ("/operations/outcomes/history_and_conflict", test_history_and_conflict_outcomes);
        Test.add_func ("/operations/outcomes/config_and_remote", test_config_and_remote_outcomes);
        Test.add_func ("/operations/outcomes/maintenance_worktree_submodule", test_maintenance_worktree_and_submodule_outcomes);
        Test.add_func ("/operations/outcomes/all_ops_covered", test_all_ops_covered);

        return Test.run ();
    }
}
