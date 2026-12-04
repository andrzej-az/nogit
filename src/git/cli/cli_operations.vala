using NoGit.Core;

namespace NoGit.Git {

    /**
     * GitOperations implementation backed by the `git` CLI via GitRunner.
     *
     * Paths are always passed through stdin (`--pathspec-from-file=- --pathspec-file-nul`)
     * and commit/tag messages through `-F -`. Write commands close stdin when no input is
     * given so interactive hooks fail cleanly instead of blocking.
     */
    public class CliOperations : GLib.Object, GitOperations {
        private CliBackend? backend;
        private GitRunner? explicit_runner;

        /** Delay before the single automatic retry on GitError.INDEX_LOCKED (0 skips wait). */
        public uint index_lock_retry_ms { get; set; default = 300; }

        public GitRunner runner {
            get { return backend != null ? backend.runner : explicit_runner; }
        }

        public CliOperations (CliBackend backend) {
            this.backend = backend;
        }

        public CliOperations.with_runner (GitRunner runner) {
            this.explicit_runner = runner;
        }

        protected static GLib.File repo_cwd (RepoInfo r) {
            return r.work_tree ?? r.git_dir;
        }

        protected static void reject_option_like (string revision) throws GitError {
            if (revision.has_prefix ("-")) {
                throw new GitError.INVALID_REF_NAME ("Invalid revision '%s'", revision);
            }
        }

        protected static GLib.Bytes encode_nul_paths (Gee.List<string> paths) {
            var acc = new GLib.ByteArray ();
            foreach (string p in paths) {
                if (p.length > 0) {
                    unowned uint8[] bytes = p.data;
                    acc.append (bytes);
                }
                uint8 nul = 0;
                acc.append ({ nul });
            }
            return GLib.ByteArray.free_to_bytes ((owned) acc);
        }

        protected static GLib.Bytes encode_text (string text) {
            if (text.length == 0) {
                return new GLib.Bytes ({});
            }
            unowned uint8[] data = text.data;
            return new GLib.Bytes (data);
        }

        protected async GitResult run_write (
            RepoInfo r,
            string[] args,
            GLib.Bytes? stdin_bytes = null,
            int[]? ok_exit_codes = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var res = yield run_write_in_dir (repo_cwd (r), args, stdin_bytes, ok_exit_codes, c);
            // Reset long-lived `cat-file --batch` reader so subsequent index/ref reads see writes.
            if (backend != null) {
                backend.close (r);
            }
            return res;
        }

        protected async GitResult run_write_in_dir (
            GLib.File? cwd,
            string[] args,
            GLib.Bytes? stdin_bytes = null,
            int[]? ok_exit_codes = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            // Async methods do not copy array parameters, and callers pass temporaries: keep our
            // own copy for the retry after the first yield.
            string[] argv = args;
            var opts = new RunOptions ();
            opts.optional_locks = true;
            opts.stdin_bytes = stdin_bytes ?? new GLib.Bytes ({});
            if (ok_exit_codes != null) {
                opts.ok_exit_codes = ok_exit_codes;
            }
            GitError? locked = null;
            try {
                return yield runner.run (cwd, argv, opts, c);
            } catch (GitError.INDEX_LOCKED e) {
                locked = e;   // retried below: no `yield` inside a catch clause
            }
            if (c != null && c.is_cancelled ()) {
                throw locked;
            }
            if (index_lock_retry_ms > 0) {
                yield wait_ms (index_lock_retry_ms, c);
            }
            return yield runner.run (cwd, argv, opts, c);
        }

        protected async GitResult run_with_paths (
            RepoInfo r,
            string[] prefix_args,
            Gee.List<string> paths,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("--literal-pathspecs");
            foreach (unowned string a in prefix_args) {
                if (a == "--") {
                    continue;
                }
                args.add (a);
            }
            args.add ("--pathspec-from-file=-");
            args.add ("--pathspec-file-nul");
            return yield run_write (r, args.to_array (), encode_nul_paths (paths), null, c);
        }

        private static async void wait_ms (uint ms, GLib.Cancellable? c) throws GLib.Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            GLib.SourceFunc cb = wait_ms.callback;
            var ctx = GLib.MainContext.ref_thread_default ();
            var src = new GLib.TimeoutSource (ms);
            ulong cancel_id = 0;
            bool done = false;
            src.set_callback (() => {
                if (!done) {
                    done = true;
                    cb ();
                }
                return GLib.Source.REMOVE;
            });
            src.attach (ctx);
            if (c != null) {
                cancel_id = c.cancelled.connect (() => {
                    GLib.Idle.add (() => {
                        if (!done) {
                            done = true;
                            src.destroy ();
                            cb ();
                        }
                        return GLib.Source.REMOVE;
                    });
                });
            }
            yield;
            if (c != null && cancel_id != 0) {
                c.disconnect (cancel_id);
            }
            if (c != null) {
                c.set_error_if_cancelled ();
            }
        }

        public async void refresh_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield run_write (r, { "update-index", "--refresh" }, null, { 0, 1 }, c);
        }

        public async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            if (paths.size == 0) {
                return;
            }
            yield run_with_paths (r, { "add", "--" }, paths, c);
        }

        public async void stage_all (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield run_write (r, { "add", "-A" }, null, null, c);
        }

        public async void unstage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            if (paths.size == 0) {
                return;
            }
            // Check whether HEAD exists; unborn repos have no HEAD so `git restore --staged` fails.
            var head_opts = new RunOptions ();
            head_opts.ok_exit_codes = { 0, 1 };
            var head_res = yield runner.run (repo_cwd (r), { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, head_opts, c);
            if (head_res.exit_status == 0) {
                yield run_with_paths (r, { "restore", "--staged", "--" }, paths, c);
            } else {
                yield run_with_paths (r, { "rm", "--cached", "-r", "--" }, paths, c);
            }
        }

        public async Gee.List<string> discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error {
            var left_untracked = new Gee.ArrayList<string> ();
            if (paths.size == 0) {
                return left_untracked;
            }
            if (!include_staged) {
                yield run_with_paths (r, { "restore", "--worktree", "--" }, paths, c);
                return left_untracked;
            }
            // `restore --source=HEAD --worktree` deletes files that are not in HEAD: unstage those
            // instead and hand them back (the caller moves them to the trash).
            var added = yield staged_additions (r, c);
            var restore = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (p in added) {
                    left_untracked.add (p);
                } else {
                    restore.add (p);
                }
            }
            if (left_untracked.size > 0) {
                yield unstage (r, left_untracked, c);
            }
            if (restore.size > 0) {
                yield run_with_paths (r, { "restore", "--staged", "--worktree", "--source=HEAD", "--" }, restore, c);
            }
            return left_untracked;
        }

        /* Paths staged as new files (not in HEAD; everything staged in a repository without commits). */
        private async Gee.Set<string> staged_additions (RepoInfo r, GLib.Cancellable? c) throws GLib.Error {
            var res = yield runner.run (repo_cwd (r), { "diff", "--cached", "--name-only", "-z", "--no-renames",
                                                        "--diff-filter=A" }, null, c);
            var set = new Gee.HashSet<string> ();
            foreach (string p in PathUtil.split_nul (res.stdout_bytes)) {   // NUL-separated: not text
                if (p != "") {
                    set.add (p);
                }
            }
            return set;
        }

        /**
         * Runs a command that may run hooks (`commit`, `merge`, …). git prints nothing itself when
         * a hook rejects the command, only the hook's own output, so a failure while one of
         * `hook_names` is installed is reported as GitError.HOOK_FAILED with that output.
         */
        protected async GitResult run_with_hooks (RepoInfo r, string[] args, GLib.Bytes? stdin_bytes,
                                                  string[] hook_names, GLib.Cancellable? c = null) throws GLib.Error {
            // Async methods do not copy array parameters: keep our own before the first yield.
            string[] hooks = hook_names;
            string[] argv = args;
            GitError? failure = null;
            try {
                return yield run_write (r, argv, stdin_bytes, null, c);
            } catch (GitError e) {
                failure = e;   // no `yield` inside a catch clause: Vala's async code breaks there
            }
            if (failure is GitError.INDEX_LOCKED || failure is GitError.NOTHING_TO_COMMIT) {
                throw failure;
            }
            string? hook = yield installed_hook (r, hooks, c);
            if (hook != null) {
                throw new GitError.HOOK_FAILED ("The %s hook rejected the operation:\n%s", hook, failure.message);
            }
            throw failure;
        }

        /* The first of `names` that git would run (honours core.hooksPath), or null. */
        protected async string? installed_hook (RepoInfo r, string[] hook_names, GLib.Cancellable? c) throws GLib.Error {
            string[] names = hook_names;   // copied before the yield (see run_with_hooks)
            var res = yield runner.run (repo_cwd (r), { "rev-parse", "--path-format=absolute", "--git-path", "hooks" }, null, c);
            string dir = res.stdout_text.strip ();
            if (dir == "") {
                return null;
            }
            foreach (unowned string name in names) {
                string path = GLib.Path.build_filename (dir, name);
                if (GLib.FileUtils.test (path, GLib.FileTest.IS_EXECUTABLE) && !GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                    return name;
                }
            }
            return null;
        }

        public async void apply_patch (RepoInfo r, GLib.Bytes patch, ApplyTarget target, bool reverse, GLib.Cancellable? c = null) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("apply");
            if (target == ApplyTarget.INDEX) {
                args.add ("--cached");
            }
            if (reverse) {
                args.add ("--reverse");
            }
            args.add ("--recount");
            args.add ("-");
            yield run_write (r, args.to_array (), patch, null, c);
        }

        public async void write_index_entry (RepoInfo r, string path, GLib.Bytes content, GLib.Cancellable? c = null) throws GLib.Error {
            // Preserve existing index mode if tracked, else default 100644.
            // Literal: a name like "[ab].txt" must not match other files. A conflicted path has
            // stages 1–3; prefer stage 0, else the first stage listed.
            var ls_res = yield runner.run (repo_cwd (r), { "--literal-pathspecs", "ls-files", "-s", "-z", "--", path }, null, c);
            string mode = "100644";
            foreach (string record in PathUtil.split_nul (ls_res.stdout_bytes)) {
                // "<mode> <oid> <stage>\t<path>"
                int tab = record.index_of_char ('\t');
                if (tab < 0 || record.substring (tab + 1) != path) {
                    continue;
                }
                string[] meta = record.substring (0, tab).split (" ");
                if (meta.length == 3 && meta[0].length == 6) {
                    mode = meta[0];
                    if (meta[2] == "0") {
                        break;
                    }
                }
            }
            var hash_res = yield run_write (r, { "hash-object", "-w", "--stdin", "--path=" + path }, content, null, c);
            string oid_hex = hash_res.stdout_text.strip ();
            yield run_write (r, { "update-index", "--add", "--cacheinfo", "%s,%s,%s".printf (mode, oid_hex, path) }, null, null, c);
        }

        public async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.commit implemented in Step 5.4");
        }

        public async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.create_branch implemented in Step 5.6");
        }

        public async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.switch_to implemented in Step 5.6");
        }

        public async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.rename_branch implemented in Step 5.6");
        }

        public async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.delete_branch implemented in Step 5.6");
        }

        public async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.create_tag implemented in Step 5.7");
        }

        public async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.delete_tag implemented in Step 5.7");
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.stash_push implemented in Step 5.7");
        }

        public async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.stash_apply implemented in Step 5.7");
        }

        public async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.stash_drop implemented in Step 5.7");
        }

        public async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.reset implemented in Step 5.8");
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.revert implemented in Step 5.8");
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.abort_operation implemented in Step 5.8");
        }

        public async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.set_config implemented in Step 5.9");
        }

        public async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.remote_add implemented in Step 5.9");
        }

        public async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.remote_rename implemented in Step 5.9");
        }

        public async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.remote_remove implemented in Step 5.9");
        }

        public async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.remote_set_url implemented in Step 5.9");
        }

        public async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error {
            throw new GitError.FAILED ("CliOperations.init implemented in Step 5.9");
        }
    }
}
