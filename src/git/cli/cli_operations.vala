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
            GLib.Cancellable? c = null,
            RunOptions? base_opts = null
        ) throws GLib.Error {
            var res = yield run_write_in_dir (repo_cwd (r), args, stdin_bytes, ok_exit_codes, c, base_opts);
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
            GLib.Cancellable? c = null,
            RunOptions? base_opts = null
        ) throws GLib.Error {
            // Async methods do not copy array parameters, and callers pass temporaries: keep our
            // own copy for the retry after the first yield.
            string[] argv = args;
            var opts = new RunOptions ();
            opts.optional_locks = true;
            opts.stdin_bytes = stdin_bytes ?? new GLib.Bytes ({});
            if (base_opts != null) {
                opts.index_file = base_opts.index_file;
                opts.stderr_sink = base_opts.stderr_sink;
                opts.extra_env = base_opts.extra_env;
                opts.unset_env = base_opts.unset_env;
            }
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

        public async void move_path (RepoInfo r, string from, string to, GLib.Cancellable? c = null) throws GLib.Error {
            if (from == to) {
                return;
            }
            var root = repo_cwd (r);
            var dest = root.resolve_relative_path (to);
            if (dest.query_exists (c)) {
                throw new GitError.FAILED ("'%s' already exists.", to);
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            var tracked = yield runner.run (root, { "--literal-pathspecs", "ls-files", "--error-unmatch", "--", from }, opts, c);
            var parent = dest.get_parent ();
            if (parent != null && !parent.query_exists (c)) {
                parent.make_directory_with_parents (c);
            }
            if (tracked.exit_status == 0) {
                yield run_write (r, { "--literal-pathspecs", "mv", "--", from, to }, null, null, c);
            } else {
                root.resolve_relative_path (from).move (dest, GLib.FileCopyFlags.NOFOLLOW_SYMLINKS, c);
            }
        }

        public async void remove_paths (RepoInfo r, Gee.List<string> paths, bool keep_files, GLib.Cancellable? c = null) throws GLib.Error {
            if (paths.size == 0) {
                return;
            }
            yield run_with_paths (r, keep_files ? new string[] { "rm", "-r", "--cached", "-q" } : new string[] { "rm", "-r", "-f", "-q" }, paths, c);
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
                                                  string[] hook_names, GLib.Cancellable? c = null,
                                                  RunOptions? base_opts = null) throws GLib.Error {
            // Async methods do not copy array parameters: keep our own before the first yield.
            string[] hooks = hook_names;
            string[] argv = args;
            GitError? failure = null;
            try {
                return yield run_write (r, argv, stdin_bytes, null, c, base_opts);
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

        public async void write_index_entry (
            RepoInfo r,
            string path,
            GLib.Bytes content,
            string? expected_oid = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string mode;
            string? stage0_oid;
            yield CliBackend.read_index_entry_meta (runner, r, path, c, out mode, out stage0_oid);
            if (expected_oid != null && (stage0_oid == null || stage0_oid != expected_oid)) {
                throw new GitError.CONFLICT ("The staged content of %s changed since editing started", path);
            }
            // Store the exact edited index bytes without running clean/eol filters (--no-filters).
            var hash_res = yield run_write (r, { "hash-object", "-w", "--stdin", "--no-filters" }, content, null, c);
            string oid_hex = hash_res.stdout_text.strip ();
            yield run_write (r, { "update-index", "--add", "--cacheinfo", "%s,%s,%s".printf (mode, oid_hex, path) }, null, null, c);
        }

        public async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            if (req.message.strip ().length == 0) {
                throw new GitError.FAILED ("Commit message cannot be empty.");
            }
            var only = req.only_paths;
            var index_paths = req.index_paths;
            if (only != null && only.size == 0 && !req.amend) {
                throw new GitError.NOTHING_TO_COMMIT ("No files selected to commit.");
            }
            if (index_paths != null && index_paths.size == 0) {
                throw new GitError.NOTHING_TO_COMMIT ("No files selected to commit.");
            }

            // The message goes in a private temporary file: stdin carries the path list.
            string msg_path;
            int fd = GLib.FileUtils.open_tmp ("nogit-commit-msg-XXXXXX", out msg_path);
            GLib.FileUtils.close (fd);
            string? tmp_index = null;
            var staged_untracked = new Gee.ArrayList<string> ();
            try {
                GLib.FileUtils.set_data (msg_path, req.message.data);
                var args = new Gee.ArrayList<string> ();
                args.add ("--literal-pathspecs");   // "[ab].txt" is a file name, not a pattern
                args.add ("commit");
                if (req.amend) {
                    args.add ("--amend");
                }
                if (req.sign_off) {
                    args.add ("--signoff");
                }
                if (req.no_verify) {
                    args.add ("--no-verify");
                }
                if (req.author != null && req.author.strip () != "") {
                    args.add ("--author=" + req.author.strip ());
                }
                args.add ("-F");
                args.add (msg_path);

                GLib.Bytes? stdin_data = null;
                var run_opts = new RunOptions ();
                if (only != null) {
                    args.add ("--only");
                    if (only.size > 0) {
                        // `--only` needs untracked files in the index first; undone on failure.
                        staged_untracked.add_all (yield untracked_among (r, only, c));
                        if (staged_untracked.size > 0) {
                            yield stage (r, staged_untracked, c);
                        }
                        args.add ("--pathspec-from-file=-");
                        args.add ("--pathspec-file-nul");
                        stdin_data = encode_nul_paths (only);
                    }
                } else if (index_paths != null) {
                    tmp_index = yield build_partial_index (r, index_paths, c);
                    run_opts.index_file = tmp_index;
                }

                string[] hooks = req.no_verify ? new string[] {}
                                               : new string[] { "pre-commit", "prepare-commit-msg", "commit-msg" };
                // A normal commit of a merge result: git commits a merge while MERGE_HEAD exists.
                string? saved_merge_head = null;
                string? saved_merge_mode = null;
                if (req.drop_merge_head && !req.amend) {
                    saved_merge_head = read_raw_git_meta_file (r, "MERGE_HEAD");
                    saved_merge_mode = read_raw_git_meta_file (r, "MERGE_MODE");
                    delete_git_meta_file (r, "MERGE_HEAD");
                    delete_git_meta_file (r, "MERGE_MODE");
                }
                GLib.Error? failure = null;
                try {
                    yield run_with_hooks (r, args.to_array (), stdin_data, hooks, c, run_opts);
                } catch (GLib.Error e) {
                    failure = e;
                }
                if (failure != null && saved_merge_head != null) {
                    write_git_meta_file (r, "MERGE_HEAD", saved_merge_head);
                    if (saved_merge_mode != null) {
                        write_git_meta_file (r, "MERGE_MODE", saved_merge_mode);
                    }
                } else if (saved_merge_head != null) {
                    delete_git_meta_file (r, "MERGE_MSG");
                }
                if (failure != null) {
                    if (staged_untracked.size > 0) {
                        try {
                            yield unstage (r, staged_untracked, null);   // leave the index as it was
                        } catch (GLib.Error e2) {
                            // The commit error is what matters to the user.
                        }
                    }
                    throw failure;
                }
            } finally {
                GLib.FileUtils.unlink (msg_path);
                if (tmp_index != null) {
                    GLib.FileUtils.unlink (tmp_index);
                    GLib.FileUtils.unlink (tmp_index + ".lock");
                }
            }

            var head_res = yield runner.run (repo_cwd (r), { "rev-parse", "HEAD" }, null, c);
            return ParserUtil.parse_oid_or_throw (head_res.stdout_text.strip (), "commit HEAD");
        }

        /* Which of `paths` are untracked (not in the index, not ignored). */
        private async Gee.List<string> untracked_among (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c) throws GLib.Error {
            var wanted = new Gee.HashSet<string> ();
            wanted.add_all (paths);
            var res = yield runner.run (repo_cwd (r), { "ls-files", "--others", "--exclude-standard", "-z" }, null, c);
            var result = new Gee.ArrayList<string> ();
            foreach (string p in PathUtil.split_nul (res.stdout_bytes)) {
                if (p != "" && wanted.contains (p)) {
                    result.add (p);
                }
            }
            return result;
        }

        /*
         * A temporary index with HEAD's tree plus the staged entries of `paths` (a path missing from
         * the index is a staged deletion). Committing it records exactly those staged changes; the
         * real index keeps everything else staged.
         */
        private async string build_partial_index (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c) throws GLib.Error {
            string tmp_index;
            int fd = GLib.FileUtils.open_tmp ("nogit-index-XXXXXX", out tmp_index);
            GLib.FileUtils.close (fd);
            GLib.FileUtils.unlink (tmp_index);   // git creates it; an empty file is not a valid index
            var tmp_opts = new RunOptions ();
            tmp_opts.index_file = tmp_index;
            tmp_opts.optional_locks = true;
            var head = yield runner.run (repo_cwd (r), { "rev-parse", "-q", "--verify", "HEAD^{commit}" },
                                         ok_codes (0, 1), c);
            if (head.exit_status == 0) {
                yield runner.run (repo_cwd (r), { "read-tree", "HEAD" }, tmp_opts, c);
            } else {
                yield runner.run (repo_cwd (r), { "read-tree", "--empty" }, tmp_opts, c);
            }
            // Staged entries (stage 0) of the selected paths, from the real index.
            var wanted = new Gee.HashSet<string> ();
            wanted.add_all (paths);
            var ls = yield runner.run (repo_cwd (r), { "ls-files", "-s", "-z" }, null, c);
            var info = new GLib.ByteArray ();
            var present = new Gee.HashSet<string> ();
            foreach (string record in PathUtil.split_nul (ls.stdout_bytes)) {
                int tab = record.index_of_char ('\t');
                if (tab < 0) {
                    continue;
                }
                string path = record.substring (tab + 1);
                string[] meta = record.substring (0, tab).split (" ");
                if (!wanted.contains (path) || meta.length != 3 || meta[2] != "0") {
                    continue;
                }
                present.add (path);
                info.append ("%s %s\t".printf (meta[0], meta[1]).data);
                info.append (path.data);
                info.append ({ 0 });
            }
            if (info.len > 0) {
                var opts = new RunOptions ();
                opts.index_file = tmp_index;
                opts.optional_locks = true;
                opts.stdin_bytes = GLib.ByteArray.free_to_bytes ((owned) info);
                yield runner.run (repo_cwd (r), { "update-index", "-z", "--index-info" }, opts, c);
            }
            var removed = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (!present.contains (p)) {
                    removed.add (p);
                }
            }
            if (removed.size > 0) {
                var opts = new RunOptions ();
                opts.index_file = tmp_index;
                opts.optional_locks = true;
                opts.stdin_bytes = encode_nul_paths (removed);
                yield runner.run (repo_cwd (r), { "update-index", "-z", "--force-remove", "--stdin" }, opts, c);
            }
            return tmp_index;
        }

        private static RunOptions ok_codes (int a, int b) {
            var o = new RunOptions ();
            o.ok_exit_codes = { a, b };
            return o;
        }

        public async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error {
            string? err = RefNameRules.validate_branch_name (name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            string start_trimmed = start.strip ();
            if (checkout) {
                if (start_trimmed == "") {
                    yield run_write (r, { "switch", "-c", name, "--end-of-options" }, null, null, c);
                } else {
                    reject_option_like (start_trimmed);
                    yield run_write (r, { "switch", "-c", name, "--end-of-options", start_trimmed }, null, null, c);
                }
            } else {
                string start_ref = (start_trimmed != "") ? start_trimmed : "HEAD";
                reject_option_like (start_ref);
                yield run_write (r, { "branch", "--end-of-options", name, start_ref }, null, null, c);
            }
        }

        public async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error {
            if (target.local_branch != null) {
                reject_option_like (target.local_branch);
                yield run_write (r, { "switch", "--end-of-options", target.local_branch }, null, null, c);
            } else if (target.remote_branch != null) {
                reject_option_like (target.remote_branch);
                if (target.new_local_name != null && target.new_local_name.strip () != "") {
                    string local = target.new_local_name.strip ();
                    string? err = RefNameRules.validate_branch_name (local);
                    if (err != null) {
                        throw new GitError.INVALID_REF_NAME ("%s", err);
                    }
                    yield run_write (r, { "switch", "-c", local, "--track", "--end-of-options", target.remote_branch }, null, null, c);
                } else {
                    yield run_write (r, { "switch", "--track", "--end-of-options", target.remote_branch }, null, null, c);
                }
            } else if (target.commit != null) {
                yield run_write (r, { "switch", "--detach", "--end-of-options", target.commit.hex }, null, null, c);
            } else {
                throw new GitError.FAILED ("No switch target specified");
            }
        }

        public async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            reject_option_like (old_name);
            string? err = RefNameRules.validate_branch_name (new_name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            yield run_write (r, { "branch", "-m", "--end-of-options", old_name, new_name }, null, null, c);
        }

        public async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error {
            reject_option_like (name);
            yield run_write (r, { "branch", force ? "-D" : "-d", "--end-of-options", name }, null, null, c);
        }

        public async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error {
            string? err = RefNameRules.validate_tag_name (name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            string tgt = (target.strip () != "") ? target.strip () : "HEAD";
            reject_option_like (tgt);
            if (message != null && message.strip () != "") {
                yield run_write (
                    r,
                    { "tag", "-a", "--cleanup=whitespace", "-F", "-", "--end-of-options", name, tgt },
                    encode_text (message),
                    null,
                    c
                );
            } else {
                yield run_write (r, { "tag", "--end-of-options", name, tgt }, null, null, c);
            }
        }

        public async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            reject_option_like (name);
            yield run_write (r, { "tag", "-d", "--end-of-options", name }, null, null, c);
        }

        public async void rename_tag (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            reject_option_like (old_name);
            if (old_name.strip () == "" || old_name.index_of_char ('\n') >= 0 || old_name.index_of_char (' ') >= 0) {
                throw new GitError.INVALID_REF_NAME ("Invalid tag name '%s'", old_name);
            }
            string? err = RefNameRules.validate_tag_name (new_name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            // One transaction: the new ref points at the same object (the tag object of an
            // annotated tag), `create` fails if it already exists, and the old ref goes.
            string old_ref = "refs/tags/" + old_name;
            string script = "create refs/tags/%s %s\ndelete %s\n".printf (new_name, old_ref, old_ref);
            yield run_write (r, { "update-ref", "--stdin" }, encode_text (script), null, c);
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("stash");
            args.add ("push");
            if (include_untracked) {
                args.add ("--include-untracked");
            }
            if (keep_index) {
                args.add ("--keep-index");
            }
            if (message != null && message != "") {
                args.add ("--message=" + message);
            }
            var res = yield run_write (r, args.to_array (), null, null, c);
            string combined = (res.stderr_text + "\n" + res.stdout_text).ascii_down ();
            if ("no local changes to save" in combined) {
                if (!include_untracked) {
                    var st = yield runner.run (repo_cwd (r), { "status", "--porcelain=v1", "--untracked-files=normal" }, null, c);
                    foreach (unowned string ln in st.stdout_text.split ("\n")) {
                        if (ln.has_prefix ("?? ")) {
                            throw new GitError.NOTHING_TO_COMMIT (
                                "Nothing to stash — only untracked files changed; tick 'Include untracked files'."
                            );
                        }
                    }
                }
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — working tree is clean.");
            }
        }

        public async void stash_push_paths (RepoInfo r, string? message, Gee.List<string> paths, bool include_untracked, GLib.Cancellable? c = null) throws GLib.Error {
            if (paths.size == 0) {
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — no files selected.");
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("--literal-pathspecs");
            args.add ("stash");
            args.add ("push");
            if (include_untracked) {
                args.add ("--include-untracked");
            }
            if (message != null && message != "") {
                args.add ("--message=" + message);
            }
            args.add ("--pathspec-from-file=-");
            args.add ("--pathspec-file-nul");
            var res = yield run_write (r, args.to_array (), encode_nul_paths (paths), null, c);
            string combined = (res.stderr_text + "\n" + res.stdout_text).ascii_down ();
            if ("no local changes to save" in combined) {
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — the selected files have no changes.");
            }
        }

        private async void ensure_stash_matches (RepoInfo r, int index, Oid? expected_oid, GLib.Cancellable? c) throws GLib.Error {
            if (index < 0) {
                throw new GitError.NOT_FOUND ("Invalid stash index %d", index);
            }
            if (expected_oid == null) {
                return;
            }
            string selector = "stash@{%d}".printf (index);
            Oid? actual = null;
            try {
                var res = yield runner.run (repo_cwd (r), { "rev-parse", "--verify", selector }, null, c);
                actual = Oid.parse (res.stdout_text.strip ());
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED) {
                    throw e;
                }
            }
            if (actual == null || !Oid.equal (actual, expected_oid)) {
                throw new GitError.CONFLICT ("The stash list changed; refresh and try again.");
            }
        }

        public async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            yield ensure_stash_matches (r, index, expected_oid, c);
            string selector = "stash@{%d}".printf (index);
            string subcmd = pop ? "pop" : "apply";
            string[] args = { "stash", subcmd, selector };
            var res = yield run_write (r, args, null, { 0, 1, 128 }, c);
            if (res.exit_status == 0) {
                return OpStatus.OK;
            }
            string combined = (res.stderr_text + "\n" + res.stdout_text).strip ();
            string lower = combined.ascii_down ();
            if ("already exists, no checkout" in lower
                || "could not restore untracked files from stash" in lower) {
                throw new GitError.STASH_UNTRACKED_EXISTS ("%s", ErrorMapper.format_stash_untracked_error (combined));
            }
            if ("conflict" in lower) {
                throw new GitError.STASH_CONFLICT ("%s", combined);
            }
            throw ErrorMapper.map (res.exit_status, combined, args);
        }

        public async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            yield ensure_stash_matches (r, index, expected_oid, c);
            yield run_write (r, { "stash", "drop", "stash@{%d}".printf (index) }, null, null, c);
        }

        public async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error {
            string flag;
            switch (mode) {
                case ResetMode.SOFT:
                    flag = "--soft";
                    break;
                case ResetMode.HARD:
                    flag = "--hard";
                    break;
                case ResetMode.KEEP:
                    flag = "--keep";
                    break;
                case ResetMode.MERGE:
                    flag = "--merge";
                    break;
                default:
                    flag = "--mixed";
                    break;
            }
            if (mode == ResetMode.KEEP || mode == ResetMode.MERGE) {
                // Both modes compare the work tree through the index's stat data; refresh it so
                // files rewritten with unchanged content do not count as local changes.
                yield refresh_index (r, c);
            }
            yield run_write (r, { "reset", flag, "--end-of-options", target.hex }, null, null, c);
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            var req = new RevertRequest ();
            req.commits.add (commit);
            var res = yield revert_many (r, req, null, c);
            if (res.status == SequenceStatus.CONFLICTS) {
                return OpStatus.CONFLICTS;
            }
            if (res.status == SequenceStatus.EMPTY) {
                return OpStatus.NOTHING_TO_DO;
            }
            return OpStatus.OK;
        }

        private async OperationState read_operation_after (RepoInfo r, GLib.Cancellable? c) {
            StatusSnapshot? snap = null;
            try {
                if (r.work_tree != null && !r.is_bare) {
                    var res = yield runner.run (repo_cwd (r), { "status", "--porcelain=v2", "-z", "--branch" }, null, c);
                    snap = StatusV2Parser.parse_bytes (res.stdout_bytes);
                }
            } catch (GLib.Error e) {
                // Fall back to file-only detection
            }
            return RepoInfoParser.detect_operation (r.git_dir, snap);
        }

        private static string? read_git_meta_file (RepoInfo r, string name) {
            string? path = r.git_dir.get_child (name).get_path ();
            if (path == null) {
                return null;
            }
            try {
                string txt;
                if (GLib.FileUtils.get_contents (path, out txt)) {
                    string t = txt.strip ();
                    return t != "" ? t : null;
                }
            } catch (GLib.FileError e) {
                // missing
            }
            return null;
        }

        /* The file's exact content (unlike read_git_meta_file, not stripped); null when missing. */
        private static string? read_raw_git_meta_file (RepoInfo r, string name) {
            string? path = r.git_dir.get_child (name).get_path ();
            if (path == null) {
                return null;
            }
            try {
                string txt;
                return GLib.FileUtils.get_contents (path, out txt) ? txt : null;
            } catch (GLib.FileError e) {
                return null;
            }
        }

        private static void write_git_meta_file (RepoInfo r, string name, string content) {
            string? path = r.git_dir.get_child (name).get_path ();
            if (path == null) {
                return;
            }
            try {
                GLib.FileUtils.set_contents (path, content);
            } catch (GLib.FileError e) {
                // best-effort metadata
            }
        }

        private static void delete_git_meta_file (RepoInfo r, string name) {
            string? path = r.git_dir.get_child (name).get_path ();
            if (path != null && GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                remove_dir_recursive (path);
            }
        }

        private static void materialize_plan_dir (
            string plan_dir,
            Gee.HashMap<string, string> files
        ) throws GLib.Error {
            if (GLib.FileUtils.test (plan_dir, GLib.FileTest.EXISTS)) {
                remove_dir_recursive (plan_dir);
            }
            if (GLib.DirUtils.create_with_parents (plan_dir, 0700) != 0) {
                throw new GitError.FAILED ("Failed to prepare interactive rebase plan directory.");
            }
            foreach (var entry in files.entries) {
                string path = GLib.Path.build_filename (plan_dir, entry.key);
                try {
                    GLib.FileUtils.set_contents (path, entry.value);
                } catch (GLib.Error e) {
                    throw new GitError.FAILED ("Failed to write interactive rebase plan: %s", e.message);
                }
            }
        }

        private async bool has_working_changes (RepoInfo r, GLib.Cancellable? c) throws GLib.Error {
            var res = yield runner.run (repo_cwd (r), { "status", "--porcelain=v1", "-z" }, null, c);
            return res.stdout_bytes.get_size () > 0;
        }

        private async void save_nogit_autostash (RepoInfo r, string op_tag, GLib.Cancellable? c) throws GLib.Error {
            yield stash_push (r, "NoGit autostash", true, false, c);
            var oid_res = yield runner.run (repo_cwd (r), { "rev-parse", "--verify", "stash@{0}" }, null, c);
            string oid = oid_res.stdout_text.strip ();
            if (oid != "") {
                write_git_meta_file (r, "nogit-autostash", "%s|%s\n".printf (oid, op_tag));
            }
        }

        private async void pop_nogit_autostash (
            RepoInfo r,
            GLib.Cancellable? c,
            string? expected_op = null
        ) throws GLib.Error {
            string? raw = read_git_meta_file (r, "nogit-autostash");
            if (raw == null || raw.strip () == "") {
                return;
            }
            string saved_oid = raw.strip ();
            string saved_op = "";
            int sep = saved_oid.index_of_char ('|');
            if (sep >= 0) {
                saved_op = saved_oid.substring (sep + 1).strip ();
                saved_oid = saved_oid.substring (0, sep).strip ();
            }
            if (expected_op != null && saved_op != "" && saved_op != expected_op) {
                return;
            }
            if (expected_op == "rebase") {
                return;
            }
            int idx = -1;
            var list_res = yield runner.run (repo_cwd (r), { "stash", "list", "--format=%H" }, null, c);
            string[] lines = list_res.stdout_text.split ("\n");
            for (int i = 0; i < lines.length; i++) {
                if (lines[i].strip () == saved_oid) {
                    idx = i;
                    break;
                }
            }
            delete_git_meta_file (r, "nogit-autostash");
            if (idx < 0) {
                return;
            }
            yield stash_apply (r, idx, true, c, Oid.parse (saved_oid));
        }

        public async void clear_autostash_marker (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            delete_git_meta_file (r, "nogit-autostash");
        }

        public async SequenceResult merge (RepoInfo r, MergeRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            string target = req.target.strip ();
            if (target == "") {
                throw new GitError.FAILED ("Merge target cannot be empty.");
            }
            reject_option_like (target);

            int incoming_count = yield count_range (r, "HEAD..%s".printf (target), c);
            var args = new Gee.ArrayList<string> ();
            args.add ("merge");
            switch (req.mode) {
                case MergeMode.NO_FF:
                    args.add ("--no-ff");
                    break;
                case MergeMode.FF_ONLY:
                    args.add ("--ff-only");
                    break;
                case MergeMode.SQUASH:
                    args.add ("--squash");
                    break;
                case MergeMode.NO_COMMIT:
                    args.add ("--no-commit");
                    args.add ("--no-ff");
                    break;
                default:
                    args.add ("--ff");
                    break;
            }
            if (req.bias == MergeStrategyOption.OURS) {
                args.add ("-X");
                args.add ("ours");
            } else if (req.bias == MergeStrategyOption.THEIRS) {
                args.add ("-X");
                args.add ("theirs");
            }
            if (req.autostash) {
                args.add ("--autostash");
            }
            if (req.allow_unrelated_histories) {
                args.add ("--allow-unrelated-histories");
            }
            if (req.mode != MergeMode.SQUASH && req.message != null && req.message.strip () != "") {
                args.add ("-m");
                args.add (req.message.strip ());
            } else if (req.mode != MergeMode.SQUASH) {
                args.add ("--no-edit");
            }
            args.add ("--end-of-options");
            args.add (target);

            string[] hooks = { "pre-merge-commit", "prepare-commit-msg", "commit-msg" };
            var res = yield run_write (r, args.to_array (), null, { 0, 1 }, c);
            if (res.exit_status == 0) {
                string combined = (res.stdout_text + "\n" + res.stderr_text).ascii_down ();
                if (req.autostash && ("resulted in conflicts" in combined || (yield has_unmerged_entries (r, c)))) {
                    throw new GitError.STASH_CONFLICT (
                        "Merged %s, but applying autostash resulted in conflicts. Your changes are kept in the stash.",
                        target
                    );
                }
                if ("already up to date" in combined || "is up to date" in combined) {
                    return new SequenceResult (SequenceStatus.UP_TO_DATE, null, 0, 0, "Already up to date");
                }
                if (req.mode == MergeMode.SQUASH) {
                    return new SequenceResult (
                        SequenceStatus.OK,
                        null,
                        0,
                        0,
                        "Squashed %s into working tree — review and commit".printf (target),
                        OperationStopReason.NONE,
                        true
                    );
                }
                if (req.mode == MergeMode.NO_COMMIT) {
                    return new SequenceResult (
                        SequenceStatus.OK,
                        null,
                        0,
                        0,
                        "Merged %s into working tree — review and commit".printf (target),
                        OperationStopReason.NONE,
                        true
                    );
                }
                bool is_ff = ("fast-forward" in combined) || req.mode == MergeMode.FF_ONLY;
                string summary = is_ff
                    ? "Fast-forwarded by %d %s".printf (incoming_count, incoming_count == 1 ? "commit" : "commits")
                    : "Merged %s".printf (target);
                return new SequenceResult (
                    is_ff ? SequenceStatus.FAST_FORWARD : SequenceStatus.OK,
                    null,
                    0,
                    0,
                    summary
                );
            }

            var op = yield read_operation_after (r, c);
            if (op.kind == RepoState.MERGING || op.kind == RepoState.SQUASH_MERGING || op.kind == RepoState.UNMERGED) {
                return new SequenceResult (
                    SequenceStatus.CONFLICTS,
                    op.stopped_oid,
                    0,
                    0,
                    "Merge stopped with conflicts",
                    op.stop_reason
                );
            }

            string combined_err = (res.stderr_text + "\n" + res.stdout_text).strip ();
            var mapped = ErrorMapper.map (res.exit_status, combined_err, args.to_array ());
            if (mapped is GitError.FAILED) {
                string? hook = yield installed_hook (r, hooks, c);
                if (hook != null) {
                    throw new GitError.HOOK_FAILED ("The %s hook rejected the operation:\n%s", hook, mapped.message);
                }
            }
            throw mapped;
        }

        public async SequenceResult rebase (
            RepoInfo r,
            RebaseRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string upstream = req.upstream.strip ();
            if (upstream == "") {
                throw new GitError.FAILED ("Rebase upstream cannot be empty.");
            }
            reject_option_like (upstream);
            string? onto = (req.onto != null && req.onto.strip () != "") ? req.onto.strip () : null;
            if (onto != null) {
                reject_option_like (onto);
            }

            var args = new Gee.ArrayList<string> ();
            args.add ("rebase");
            bool interactive = (req.interactive_dir != null && req.interactive_dir != "");
            if (interactive) {
                if (req.interactive_plan_files != null && req.interactive_plan_files.size > 0) {
                    materialize_plan_dir (req.interactive_dir, req.interactive_plan_files);
                }
                args.add ("-i");
                args.add ("--no-autosquash");
                args.add ("--reapply-cherry-picks");
            }
            if (req.autostash) {
                args.add ("--autostash");
            }
            if (onto != null) {
                args.add ("--onto");
                args.add (onto);
            }
            args.add ("--end-of-options");
            args.add (upstream);

            var line_sink = new ThrottledProgressSink (ProgressOpKind.REBASE, progress);
            var opts = new RunOptions ();
            opts.stderr_sink = line_sink;
            if (interactive) {
                string? helper_bin = CredentialPrompt.resolve_askpass_binary ();
                if (helper_bin == null || helper_bin == "") {
                    throw new GitError.FAILED ("nogit-askpass helper binary not found.");
                }
                var extra = new Gee.HashMap<string, string> ();
                extra.set (
                    "GIT_SEQUENCE_EDITOR",
                    "%s sequence-editor %s".printf (
                        shell_quote_single (helper_bin),
                        shell_quote_single (req.interactive_dir)
                    )
                );
                opts.extra_env = extra;
            }

            GitResult? res = null;
            try {
                res = yield run_write (r, args.to_array (), null, { 0, 1 }, c, opts);
            } finally {
                line_sink.flush ();
            }

            var op = yield read_operation_after (r, c);
            if (res.exit_status == 0) {
                if (op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE) {
                    return new SequenceResult (
                        SequenceStatus.STOPPED,
                        op.stopped_oid,
                        op.step,
                        op.total,
                        "Stopped for editing",
                        op.stop_reason
                    );
                }
                string combined = (res.stdout_text + "\n" + res.stderr_text).ascii_down ();
                if (req.autostash && ("resulted in conflicts" in combined || (yield has_unmerged_entries (r, c)))) {
                    throw new GitError.STASH_CONFLICT (
                        "Rebased, but applying autostash resulted in conflicts. Your changes are kept in the stash."
                    );
                }
                delete_git_meta_file (r, "nogit-rebase");
                if ("is up to date" in combined || "already up to date" in combined) {
                    return new SequenceResult (SequenceStatus.UP_TO_DATE, null, 0, 0, "Already up to date");
                }
                string target_label = onto ?? upstream;
                return new SequenceResult (
                    SequenceStatus.OK,
                    null,
                    0,
                    0,
                    interactive ? "Interactive rebase finished" : "Rebased onto %s".printf (target_label)
                );
            }

            if (op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE) {
                SequenceStatus st = (op.stop_reason == OperationStopReason.CONFLICTS)
                    ? SequenceStatus.CONFLICTS
                    : SequenceStatus.STOPPED;
                string summary = (st == SequenceStatus.CONFLICTS)
                    ? "Rebase stopped with conflicts"
                    : "Rebase stopped";
                return new SequenceResult (st, op.stopped_oid, op.step, op.total, summary, op.stop_reason);
            }

            delete_git_meta_file (r, "nogit-rebase");
            string combined_err = (res.stderr_text + "\n" + res.stdout_text).strip ();
            if (interactive) {
                string lower = combined_err.ascii_down ();
                if ("sequence editor" in lower || "sequence-editor" in lower
                    || "could not execute editor" in lower
                    || "unable to start editor" in lower || "sequence-editor mismatch" in lower) {
                    throw new GitError.FAILED (
                        "History changed since the plan was made; reopen Interactive Rebase"
                    );
                }
            }
            var mapped = ErrorMapper.map (res.exit_status, combined_err, args.to_array ());
            if (mapped is GitError.FAILED) {
                string? hook = yield installed_hook (r, { "pre-rebase" }, c);
                if (hook != null) {
                    throw new GitError.HOOK_FAILED ("The %s hook rejected the operation:\n%s", hook, mapped.message);
                }
            }
            throw mapped;
        }

        public async SequenceResult cherry_pick (
            RepoInfo r,
            CherryPickRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (req.commits.size == 0) {
                throw new GitError.FAILED ("No commits selected to cherry-pick.");
            }
            bool stashed = false;
            if (req.autostash && (yield has_working_changes (r, c))) {
                yield save_nogit_autostash (r, "cherry_pick", c);
                stashed = true;
            } else {
                delete_git_meta_file (r, "nogit-autostash");
            }
            if (req.commits.size > 1) {
                write_git_meta_file (r, "nogit-sequencer-total", "%d\n".printf (req.commits.size));
            }

            var args = new Gee.ArrayList<string> ();
            args.add ("cherry-pick");
            if (req.append_origin) {
                args.add ("-x");
            }
            if (req.mainline_parent > 0) {
                args.add ("-m");
                args.add (req.mainline_parent.to_string ());
            }
            if (req.allow_empty) {
                args.add ("--allow-empty");
            }
            args.add ("--end-of-options");
            foreach (var oid in req.commits) {
                args.add (oid.hex);
            }

            var line_sink = new ThrottledProgressSink (ProgressOpKind.REBASE, progress);
            var opts = new RunOptions ();
            opts.stderr_sink = line_sink;

            GitResult? res = null;
            try {
                res = yield run_write (r, args.to_array (), null, { 0, 1 }, c, opts);
            } catch (GLib.Error e) {
                line_sink.flush ();
                delete_git_meta_file (r, "nogit-sequencer-total");
                if (stashed && RepoInfoParser.detect_state (r.git_dir) == RepoState.CLEAN) {
                    try {
                        yield pop_nogit_autostash (r, null);
                    } catch (GLib.Error pop_err) {
                        // Prefer original failure
                    }
                }
                throw e;
            }
            line_sink.flush ();

            if (res.exit_status == 0) {
                delete_git_meta_file (r, "nogit-sequencer-total");
                if (stashed) {
                    yield pop_nogit_autostash (r, c);
                }
                string summary = req.commits.size == 1
                    ? "Cherry-picked %s".printf (req.commits.get (0).short_hex ())
                    : "Cherry-picked %d commits".printf (req.commits.size);
                return new SequenceResult (SequenceStatus.OK, null, 0, 0, summary);
            }

            var op = yield read_operation_after (r, c);
            if (op.kind == RepoState.CHERRY_PICKING) {
                string lower = (res.stderr_text + "\n" + res.stdout_text).ascii_down ();
                if ("is now empty" in lower || op.stop_reason == OperationStopReason.EMPTY) {
                    return new SequenceResult (
                        SequenceStatus.EMPTY,
                        op.stopped_oid,
                        op.step,
                        op.total,
                        "Cherry-pick resulted in an empty commit",
                        OperationStopReason.EMPTY
                    );
                }
                if (op.conflict_count > 0) {
                    return new SequenceResult (
                        SequenceStatus.CONFLICTS,
                        op.stopped_oid,
                        op.step,
                        op.total,
                        "Cherry-pick stopped with conflicts",
                        op.stop_reason
                    );
                }
                return new SequenceResult (
                    SequenceStatus.STOPPED,
                    op.stopped_oid,
                    op.step,
                    op.total,
                    "Cherry-pick stopped",
                    op.stop_reason
                );
            }

            delete_git_meta_file (r, "nogit-sequencer-total");
            if (stashed) {
                try {
                    yield pop_nogit_autostash (r, null);
                } catch (GLib.Error pop_err) {
                    // Prefer original error
                }
            }
            string combined = (res.stderr_text + "\n" + res.stdout_text).strip ();
            throw ErrorMapper.map (res.exit_status, combined, args.to_array ());
        }

        public async SequenceResult revert_many (
            RepoInfo r,
            RevertRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (req.commits.size == 0) {
                throw new GitError.FAILED ("No commits selected to revert.");
            }
            bool stashed = false;
            if (req.autostash && (yield has_working_changes (r, c))) {
                yield save_nogit_autostash (r, "revert", c);
                stashed = true;
            } else {
                delete_git_meta_file (r, "nogit-autostash");
            }
            if (req.commits.size > 1) {
                write_git_meta_file (r, "nogit-sequencer-total", "%d\n".printf (req.commits.size));
            }

            var args = new Gee.ArrayList<string> ();
            args.add ("revert");
            args.add ("--no-edit");
            if (req.mainline_parent > 0) {
                args.add ("-m");
                args.add (req.mainline_parent.to_string ());
            }
            args.add ("--end-of-options");
            foreach (var oid in req.commits) {
                args.add (oid.hex);
            }

            var line_sink = new ThrottledProgressSink (ProgressOpKind.REBASE, progress);
            var opts = new RunOptions ();
            opts.stderr_sink = line_sink;

            GitResult? res = null;
            try {
                res = yield run_write (r, args.to_array (), null, { 0, 1 }, c, opts);
            } catch (GLib.Error e) {
                line_sink.flush ();
                delete_git_meta_file (r, "nogit-sequencer-total");
                if (stashed && RepoInfoParser.detect_state (r.git_dir) == RepoState.CLEAN) {
                    try {
                        yield pop_nogit_autostash (r, null);
                    } catch (GLib.Error pop_err) {
                        // Prefer original failure
                    }
                }
                throw e;
            }
            line_sink.flush ();

            if (res.exit_status == 0) {
                delete_git_meta_file (r, "nogit-sequencer-total");
                if (stashed) {
                    yield pop_nogit_autostash (r, c);
                }
                string summary = req.commits.size == 1
                    ? "Reverted %s".printf (req.commits.get (0).short_hex ())
                    : "Reverted %d commits".printf (req.commits.size);
                return new SequenceResult (SequenceStatus.OK, null, 0, 0, summary);
            }

            var op = yield read_operation_after (r, c);
            if (op.kind == RepoState.REVERTING) {
                string lower = (res.stderr_text + "\n" + res.stdout_text).ascii_down ();
                if ("is now empty" in lower || "nothing to commit" in lower || op.stop_reason == OperationStopReason.EMPTY) {
                    return new SequenceResult (
                        SequenceStatus.EMPTY,
                        op.stopped_oid,
                        op.step,
                        op.total,
                        "Revert resulted in an empty commit",
                        OperationStopReason.EMPTY
                    );
                }
                if (op.conflict_count > 0) {
                    return new SequenceResult (
                        SequenceStatus.CONFLICTS,
                        op.stopped_oid,
                        op.step,
                        op.total,
                        "Revert stopped with conflicts",
                        op.stop_reason
                    );
                }
                return new SequenceResult (
                    SequenceStatus.STOPPED,
                    op.stopped_oid,
                    op.step,
                    op.total,
                    "Revert stopped",
                    op.stop_reason
                );
            }

            delete_git_meta_file (r, "nogit-sequencer-total");
            if (stashed) {
                try {
                    yield pop_nogit_autostash (r, null);
                } catch (GLib.Error pop_err) {
                    // Prefer original failure
                }
            }
            string combined = (res.stderr_text + "\n" + res.stdout_text).strip ();
            throw ErrorMapper.map (res.exit_status, combined, args.to_array ());
        }

        public async SequenceResult continue_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            var before = yield read_operation_after (r, c);
            if (before.kind == RepoState.MERGING || before.kind == RepoState.SQUASH_MERGING) {
                throw new GitError.FAILED ("Use Commit to conclude the merge.");
            }
            if (before.conflict_count > 0) {
                throw new GitError.UNMERGED_FILES ("Resolve %u conflicted %s before continuing.",
                    before.conflict_count, before.conflict_count == 1 ? "file" : "files");
            }
            string[] args;
            switch (before.kind) {
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    args = { "rebase", "--continue" };
                    break;
                case RepoState.CHERRY_PICKING:
                    args = { "cherry-pick", "--continue" };
                    break;
                case RepoState.REVERTING:
                    args = { "revert", "--continue" };
                    break;
                default:
                    throw new GitError.NOTHING_TO_CONTINUE ("No operation in progress to continue.");
            }
            return yield run_sequence_step (r, before.kind, args, c);
        }

        public async SequenceResult skip_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            var before = yield read_operation_after (r, c);
            string[] args;
            switch (before.kind) {
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    args = { "rebase", "--skip" };
                    break;
                case RepoState.CHERRY_PICKING:
                    args = { "cherry-pick", "--skip" };
                    break;
                case RepoState.REVERTING:
                    args = { "revert", "--skip" };
                    break;
                default:
                    throw new GitError.NOTHING_TO_CONTINUE ("No operation in progress to skip.");
            }
            return yield run_sequence_step (r, before.kind, args, c);
        }

        private async SequenceResult run_sequence_step (
            RepoInfo r,
            RepoState op_kind,
            string[] args,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var res = yield run_write (r, args, null, { 0, 1 }, c);
            var after = yield read_operation_after (r, c);
            if (res.exit_status == 0) {
                if (after.kind == RepoState.CLEAN || after.kind == RepoState.BISECTING || after.kind == RepoState.UNMERGED) {
                    delete_git_meta_file (r, "nogit-rebase");
                    delete_git_meta_file (r, "nogit-sequencer-total");
                    if (op_kind == RepoState.CHERRY_PICKING) {
                        yield pop_nogit_autostash (r, c, "cherry_pick");
                    } else if (op_kind == RepoState.REVERTING) {
                        yield pop_nogit_autostash (r, c, "revert");
                    }
                    string done_label = (op_kind == RepoState.CHERRY_PICKING)
                        ? "Cherry-pick finished"
                        : (op_kind == RepoState.REVERTING ? "Revert finished" : "Rebase finished");
                    return new SequenceResult (SequenceStatus.OK, null, 0, 0, done_label);
                }
                return new SequenceResult (
                    SequenceStatus.STOPPED,
                    after.stopped_oid,
                    after.step,
                    after.total,
                    "Stopped",
                    after.stop_reason
                );
            }

            if (after.kind == RepoState.REBASING
                || after.kind == RepoState.REBASE_INTERACTIVE
                || after.kind == RepoState.CHERRY_PICKING
                || after.kind == RepoState.REVERTING) {
                string lower = (res.stderr_text + "\n" + res.stdout_text).ascii_down ();
                if ("is now empty" in lower || after.stop_reason == OperationStopReason.EMPTY) {
                    return new SequenceResult (
                        SequenceStatus.EMPTY,
                        after.stopped_oid,
                        after.step,
                        after.total,
                        "Commit is now empty",
                        OperationStopReason.EMPTY
                    );
                }
                if (after.conflict_count > 0) {
                    return new SequenceResult (
                        SequenceStatus.CONFLICTS,
                        after.stopped_oid,
                        after.step,
                        after.total,
                        "Stopped with conflicts",
                        after.stop_reason
                    );
                }
                if (after.stop_reason == OperationStopReason.EXEC_FAILED || "execution failed" in lower) {
                    return new SequenceResult (
                        SequenceStatus.STOPPED,
                        after.stopped_oid,
                        after.step,
                        after.total,
                        "Exec command failed",
                        OperationStopReason.EXEC_FAILED
                    );
                }
                if (after.stop_reason == OperationStopReason.EDIT) {
                    return new SequenceResult (
                        SequenceStatus.STOPPED,
                        after.stopped_oid,
                        after.step,
                        after.total,
                        "Stopped for editing",
                        OperationStopReason.EDIT
                    );
                }
            }

            string combined = (res.stderr_text + "\n" + res.stdout_text).strip ();
            throw ErrorMapper.map (res.exit_status, combined, args);
        }

        private static Gee.List<string> single_path (string p) {
            var list = new Gee.ArrayList<string> ();
            list.add (p);
            return list;
        }

        public async void resolve_conflict (
            RepoInfo r,
            string path,
            ConflictResolution resolution,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.FAILED ("Path cannot be empty.");
            }
            var one = single_path (p);
            if (resolution.kind == ConflictResolutionKind.DELETE) {
                yield run_with_paths (r, { "rm", "-f", "--ignore-unmatch", "--" }, one, c);
                return;
            }
            if (resolution.kind == ConflictResolutionKind.CONTENT) {
                var work_tree = r.work_tree;
                if (work_tree == null) {
                    throw new GitError.BARE_REPOSITORY ("Cannot resolve conflict in a bare repository.");
                }
                var f = work_tree.get_child (p);
                var parent = f.get_parent ();
                if (parent != null && !parent.query_exists (c)) {
                    try {
                        parent.make_directory_with_parents (c);
                    } catch (GLib.IOError.EXISTS e) {
                        // ok
                    }
                }
                GLib.Bytes data = resolution.content ?? new GLib.Bytes ({});
                if (data.get_size () == 0) {
                    var os = yield f.replace_async (
                        null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, GLib.Priority.DEFAULT, c
                    );
                    yield os.close_async (GLib.Priority.DEFAULT, c);
                } else {
                    yield f.replace_contents_bytes_async (
                        data,
                        null,
                        false,
                        GLib.FileCreateFlags.REPLACE_DESTINATION,
                        c,
                        null
                    );
                }
                yield stage (r, one, c);
                return;
            }

            // USE_CURRENT or USE_INCOMING: check stage 2 / stage 3 presence first so DU/UD/AU/UA resolve cleanly.
            var ls_res = yield runner.run (
                repo_cwd (r),
                { "--literal-pathspecs", "ls-files", "-u", "-z", "--", p },
                null,
                c
            );
            var cset = ConflictParser.parse_bytes (ls_res.stdout_bytes);
            ConflictEntry? entry = cset.entries.size > 0 ? cset.entries.get (0) : null;
            if (resolution.kind == ConflictResolutionKind.USE_CURRENT) {
                if (entry != null && entry.ours == null) {
                    yield run_with_paths (r, { "rm", "-f", "--ignore-unmatch", "--" }, one, c);
                } else {
                    yield run_with_paths (r, { "checkout", "--ours", "--" }, one, c);
                    yield stage (r, one, c);
                }
            } else {
                if (entry != null && entry.theirs == null) {
                    yield run_with_paths (r, { "rm", "-f", "--ignore-unmatch", "--" }, one, c);
                } else {
                    yield run_with_paths (r, { "checkout", "--theirs", "--" }, one, c);
                    yield stage (r, one, c);
                }
            }
        }

        public async void restore_conflict (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.FAILED ("Path cannot be empty.");
            }
            var ls_res = yield runner.run (
                repo_cwd (r),
                { "--literal-pathspecs", "ls-files", "-u", "-z", "--", p },
                null,
                c
            );
            if (ls_res.stdout_bytes.get_size () == 0) {
                throw new GitError.CONFLICT ("'%s' is already staged or has no conflict stages left to restore.", p);
            }
            yield run_with_paths (r, { "checkout", "--conflict=diff3", "--" }, single_path (p), c);
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            var op = yield read_operation_after (r, c);
            if (op.kind == RepoState.UNMERGED) {
                yield abort_unmerged_files (r, op.conflicted_paths, c);
                return;
            }
            string[] args;
            switch (op.kind) {
                case RepoState.REVERTING:
                    args = { "revert", "--abort" };
                    break;
                case RepoState.MERGING:
                    args = { "merge", "--abort" };
                    break;
                case RepoState.SQUASH_MERGING:
                    args = { "reset", "--merge" };
                    break;
                case RepoState.CHERRY_PICKING:
                    args = { "cherry-pick", "--abort" };
                    break;
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    args = { "rebase", "--abort" };
                    break;
                case RepoState.APPLYING_MAILBOX:
                    args = { "am", "--abort" };
                    break;
                default:
                    throw new GitError.NOTHING_TO_CONTINUE ("No merge, revert, cherry-pick, or rebase is in progress.");
            }
            yield run_write (r, args, null, null, c);
            if (op.kind == RepoState.REBASING || op.kind == RepoState.REBASE_INTERACTIVE) {
                delete_git_meta_file (r, "CHERRY_PICK_HEAD");
            }
            delete_git_meta_file (r, "nogit-rebase");
            delete_git_meta_file (r, "nogit-sequencer-total");
            if (op.kind == RepoState.CHERRY_PICKING) {
                yield pop_nogit_autostash (r, c, "cherry_pick");
            } else if (op.kind == RepoState.REVERTING) {
                yield pop_nogit_autostash (r, c, "revert");
            }
        }

        private async void abort_unmerged_files (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c) throws GLib.Error {
            if (paths.size == 0) {
                var res = yield runner.run (repo_cwd (r), { "ls-files", "-u", "-z" }, null, c);
                var cset = ConflictParser.parse_bytes (res.stdout_bytes);
                var found = new Gee.ArrayList<string> ();
                foreach (var e in cset.entries) {
                    found.add (e.path);
                }
                if (found.size == 0) {
                    throw new GitError.NOTHING_TO_CONTINUE ("No conflicted files to reset.");
                }
                yield reset_unmerged_paths (r, found, c);
                return;
            }
            yield reset_unmerged_paths (r, paths, c);
        }

        private async void reset_unmerged_paths (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c) throws GLib.Error {
            var head_opts = new RunOptions ();
            head_opts.ok_exit_codes = { 0, 1 };
            var head_chk = yield runner.run (repo_cwd (r), { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, head_opts, c);
            var in_head = new Gee.HashSet<string> ();
            if (head_chk.exit_status == 0) {
                var args = new Gee.ArrayList<string> ();
                args.add ("--literal-pathspecs");
                args.add ("ls-tree");
                args.add ("-z");
                args.add ("--name-only");
                args.add ("HEAD");
                args.add ("--");
                foreach (string p in paths) {
                    args.add (p);
                }
                var tree_res = yield runner.run (repo_cwd (r), args.to_array (), null, c);
                foreach (string p in PathUtil.split_nul (tree_res.stdout_bytes)) {
                    if (p != "") {
                        in_head.add (p);
                    }
                }
            }
            var restore_paths = new Gee.ArrayList<string> ();
            var remove_paths = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (in_head.contains (p)) {
                    restore_paths.add (p);
                } else {
                    remove_paths.add (p);
                }
            }
            if (restore_paths.size > 0) {
                yield run_with_paths (r, { "restore", "--source=HEAD", "--staged", "--worktree", "--" }, restore_paths, c);
            }
            if (remove_paths.size > 0) {
                yield run_with_paths (r, { "rm", "-f", "--" }, remove_paths, c);
            }
        }

        public async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            string k = key.strip ();
            if (k == "") {
                throw new GitError.FAILED ("Config key cannot be empty.");
            }
            reject_option_like (k);
            if (value == null) {
                yield run_write (r, { "config", "--local", "--unset-all", "--", k }, null, { 0, 5 }, c);
            } else {
                yield run_write (r, { "config", "--local", "--", k, value }, null, null, c);
            }
        }

        public async void set_config_values (RepoInfo r, string key, string[] values, GLib.Cancellable? c = null) throws GLib.Error {
            // Our own copy: a caller's temporary array is gone after the first yield.
            string[] vals = values;
            string k = key.strip ();
            if (k == "") {
                throw new GitError.FAILED ("Config key cannot be empty.");
            }
            reject_option_like (k);
            yield run_write (r, { "config", "--local", "--unset-all", "--", k }, null, { 0, 5 }, c);
            foreach (string v in vals) {
                yield run_write (r, { "config", "--local", "--add", "--", k, v }, null, null, c);
            }
        }

        public async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            string k = key.strip ();
            if (k == "") {
                throw new GitError.FAILED ("Config key cannot be empty.");
            }
            reject_option_like (k);
            var opts = new RunOptions ();
            string[] args;
            if (value == null) {
                opts.ok_exit_codes = { 0, 5 };
                args = { "config", "--global", "--unset-all", "--", k };
            } else {
                args = { "config", "--global", "--", k, value };
            }
            yield runner.run (null, args, opts, c);
        }

        public async void worktree_add (
            RepoInfo r,
            WorktreeAddRequest req,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var args = WorktreeCommands.add_args (req);
            // Make the folders above the worktree (e.g. a worktree root that does not exist yet).
            var parent = req.path.get_parent ();
            string? parent_path = parent != null ? parent.get_path () : null;
            if (parent_path != null && !GLib.FileUtils.test (parent_path, GLib.FileTest.IS_DIR)
                && GLib.DirUtils.create_with_parents (parent_path, 0755) != 0) {
                throw new GitError.FAILED ("Could not create the folder %s: %s", parent_path, GLib.strerror (GLib.errno));
            }
            yield run_write (r, args, null, null, c);
        }

        public async void worktree_move (
            RepoInfo r,
            GLib.File from,
            GLib.File to,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? src = from.get_path ();
            string? dst = to.get_path ();
            if (src == null || src.strip () == "" || dst == null || dst.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            yield run_write (r, { "worktree", "move", "--", src, dst }, null, null, c);
        }

        public async void worktree_lock (
            RepoInfo r,
            GLib.File path,
            string? reason = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? p = path.get_path ();
            if (p == null || p.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("worktree");
            args.add ("lock");
            if (reason != null && reason.strip () != "") {
                args.add ("--reason");
                args.add (reason.strip ());
            }
            args.add ("--");
            args.add (p);
            yield run_write (r, args.to_array (), null, null, c);
        }

        public async void worktree_unlock (
            RepoInfo r,
            GLib.File path,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? p = path.get_path ();
            if (p == null || p.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            yield run_write (r, { "worktree", "unlock", "--", p }, null, null, c);
        }

        public async void worktree_remove (
            RepoInfo r,
            GLib.File path,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? p = path.get_path ();
            if (p == null || p.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("worktree");
            args.add ("remove");
            if (force) {
                args.add ("--force");
            }
            args.add ("--");
            args.add (p);
            yield run_write (r, args.to_array (), null, null, c);
        }

        public async void worktree_prune (
            RepoInfo r,
            GLib.File? only_under_prefix = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (only_under_prefix == null) {
                yield run_write (r, { "worktree", "prune" }, null, null, c);
                return;
            }
            string? raw_prefix = only_under_prefix.get_path ();
            if (raw_prefix == null || raw_prefix.strip () == "") {
                return;
            }
            string prefix = PathUtil.canonical_path (raw_prefix);

            // Inspect all worktrees via --porcelain -z so we only touch prunable entries under our prefix.
            var list_res = yield runner.run (repo_cwd (r), { "worktree", "list", "--porcelain", "-z" }, null, c);
            var wts = WorktreeParser.parse_bytes (list_res.stdout_bytes);
            bool any_under_prefix = false;
            bool any_outside_prefix = false;
            foreach (var wt in wts) {
                if (!wt.is_prunable || wt.is_main) {
                    continue;
                }
                string? wp = wt.path.get_path ();
                if (wp == null) {
                    continue;
                }
                string canon = PathUtil.canonical_path (wp);
                if (PathUtil.is_inside_or_same (prefix, canon)) {
                    any_under_prefix = true;
                } else {
                    any_outside_prefix = true;
                }
            }
            if (!any_under_prefix) {
                return;
            }
            if (!any_outside_prefix) {
                yield run_write (r, { "worktree", "prune" }, null, null, c);
                return;
            }
            // Selective removal when unrelated external prunable worktrees also exist.
            GLib.File admin_dir = r.common_dir.get_child ("worktrees");
            if (!admin_dir.query_exists ()) {
                return;
            }
            string? admin_path = admin_dir.get_path ();
            if (admin_path == null) {
                return;
            }
            try {
                var dir = GLib.Dir.open (admin_path, 0);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string entry_dir = GLib.Path.build_filename (admin_path, name);
                    string gitdir_file = GLib.Path.build_filename (entry_dir, "gitdir");
                    if (!GLib.FileUtils.test (gitdir_file, GLib.FileTest.IS_REGULAR)) {
                        continue;
                    }
                    string target = "";
                    GLib.FileUtils.get_contents (gitdir_file, out target);
                    string cleaned = target.strip ();
                    if (cleaned.has_suffix ("/.git")
                        || (PathUtil.WINDOWS_PATHS && cleaned.has_suffix ("\\.git"))) {
                        cleaned = cleaned.substring (0, cleaned.length - 5);
                    }
                    string canon = PathUtil.canonical_path (cleaned);
                    if (PathUtil.is_inside_or_same (prefix, canon)
                        && !GLib.FileUtils.test (cleaned, GLib.FileTest.EXISTS)) {
                        remove_dir_recursive (entry_dir);
                    }
                }
            } catch (GLib.Error e) {
                // Best effort if worktrees admin directory cannot be scanned.
            }
        }

        public async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            string n = name.strip ();
            string u = url.strip ();
            if (n == "" || u == "") {
                throw new GitError.FAILED ("Remote name and URL cannot be empty.");
            }
            reject_option_like (n);
            reject_option_like (u);
            yield run_write (r, { "remote", "add", "--", n, u }, null, null, c);
        }

        public async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            string o = old_name.strip ();
            string n = new_name.strip ();
            if (o == "" || n == "") {
                throw new GitError.FAILED ("Remote names cannot be empty.");
            }
            reject_option_like (o);
            reject_option_like (n);
            yield run_write (r, { "remote", "rename", "--", o, n }, null, null, c);
        }

        public async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            string n = name.strip ();
            if (n == "") {
                throw new GitError.FAILED ("Remote name cannot be empty.");
            }
            reject_option_like (n);
            yield run_write (r, { "remote", "remove", "--", n }, null, null, c);
        }

        public async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            string n = name.strip ();
            string u = url.strip ();
            if (n == "" || u == "") {
                throw new GitError.FAILED ("Remote name and URL cannot be empty.");
            }
            reject_option_like (n);
            reject_option_like (u);
            yield run_write (r, { "remote", "set-url", "--", n, u }, null, null, c);
        }

        public async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error {
            string? dir_path = directory.get_path ();
            if (dir_path == null || dir_path == "") {
                throw new GitError.FAILED ("Target directory has no local path.");
            }
            string branch = (initial_branch != null) ? initial_branch.strip () : "";
            if (branch == "") {
                var cfg_opts = new RunOptions ();
                cfg_opts.ok_exit_codes = { 0, 1 };
                // Read outside any enclosing repo so global/system init.defaultBranch governs.
                var cfg_res = yield runner.run (
                    GLib.File.new_for_path ("/"),
                    { "config", "--get", "init.defaultBranch" },
                    cfg_opts,
                    c
                );
                if (cfg_res.exit_status == 0) {
                    branch = cfg_res.stdout_text.strip ();
                }
                if (branch == "") {
                    branch = "main";
                }
            }
            string? br_err = RefNameRules.validate_branch_name (branch);
            if (br_err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", br_err);
            }
            if (GLib.DirUtils.create_with_parents (dir_path, 0755) != 0) {
                throw new GitError.FAILED ("Failed to create directory '%s'.", dir_path);
            }
            yield run_write_in_dir (directory, { "init", "--initial-branch=" + branch }, null, null, c);
            var opener = backend ?? new CliBackend (runner);
            return yield opener.open (directory, c);
        }

        private class ThrottledProgressSink : GLib.Object, GitLineSink {
            private const int64 THROTTLE_US = 100000;
            private ProgressParser parser;
            private ProgressSink? target;
            private int64 last_emit_us = 0;
            private uint timeout_id = 0;
            private ProgressUpdate? pending = null;
            public Gee.ArrayList<string> server_messages { get; private set; }

            public ThrottledProgressSink (ProgressOpKind kind, ProgressSink? target) {
                this.parser = new ProgressParser (kind);
                this.target = target;
                this.server_messages = new Gee.ArrayList<string> ();
            }

            public void line (string text) {
                var upd = parser.parse_line (text);
                if (upd == null) {
                    return;
                }
                if (upd.is_server_message && upd.server_message != null) {
                    server_messages.add (upd.server_message);
                    if (target != null) {
                        target.server_message (upd.server_message);
                    }
                    return;
                }
                if (target == null) {
                    return;
                }
                int64 now = GLib.get_monotonic_time ();
                if (last_emit_us == 0 || (now - last_emit_us) >= THROTTLE_US || upd.fraction >= 1.0) {
                    cancel_timer ();
                    pending = null;
                    last_emit_us = now;
                    target.report (upd.phase, upd.fraction, upd.detail);
                } else {
                    pending = upd;
                    if (timeout_id == 0) {
                        var self_ref = GLib.WeakRef (this);
                        timeout_id = GLib.Timeout.add (100, () => {
                            var self = self_ref.get () as ThrottledProgressSink;
                            if (self != null) {
                                self.timeout_id = 0;
                                self.flush ();
                            }
                            return GLib.Source.REMOVE;
                        });
                    }
                }
            }

            public void flush () {
                cancel_timer ();
                if (pending != null && target != null) {
                    var p = pending;
                    pending = null;
                    last_emit_us = GLib.get_monotonic_time ();
                    target.report (p.phase, p.fraction, p.detail);
                }
            }

            private void cancel_timer () {
                if (timeout_id != 0) {
                    GLib.Source.remove (timeout_id);
                    timeout_id = 0;
                }
            }
        }

        /* For helper paths in shell commands git runs; see PathUtil.git_shell_quote_path. */
        private static string shell_quote_single (string value) {
            return PathUtil.git_shell_quote_path (value);
        }

        private static RunOptions build_network_options (
            NetworkEnv? env,
            ProgressOpKind op_kind,
            ProgressSink? progress,
            out ThrottledProgressSink line_sink,
            Gee.ArrayList<string> args_out
        ) {
            line_sink = new ThrottledProgressSink (op_kind, progress);
            var opts = new RunOptions ();
            opts.optional_locks = true;
            opts.stdin_bytes = new GLib.Bytes ({});
            opts.stderr_sink = line_sink;
            apply_network_env_to_options (env, opts, args_out);
            return opts;
        }

        public static void apply_network_env_to_options (
            NetworkEnv? env,
            RunOptions opts,
            Gee.List<string>? args_out = null
        ) {
            var extra = new Gee.HashMap<string, string> ();
            string? helper_bin = null;
            if (env != null && env.askpass_path != null && env.askpass_path != "") {
                helper_bin = env.askpass_path;
            } else if (env != null && env.append_credential_helper) {
                helper_bin = CredentialPrompt.resolve_askpass_binary ();
            }

            if (env != null && env.interactive) {
                if (helper_bin != null && helper_bin != "") {
                    extra.set ("GIT_ASKPASS", helper_bin);
                    extra.set ("SSH_ASKPASS", helper_bin);
                    extra.set ("SSH_ASKPASS_REQUIRE", "force");
                    unowned string? disp = GLib.Environment.get_variable ("DISPLAY");
                    if (disp == null || disp == "") {
                        extra.set ("DISPLAY", ":0");
                    }
                    if (env.append_credential_helper && args_out != null) {
                        args_out.add ("-c");
                        args_out.add ("credential.helper=!%s credential".printf (shell_quote_single (helper_bin)));
                    }
                }
                if (env.socket_path != null && env.socket_path != "") {
                    extra.set ("NOGIT_ASKPASS_SOCKET", env.socket_path);
                }
                if (env.token != null && env.token != "") {
                    extra.set ("NOGIT_ASKPASS_TOKEN", env.token);
                }
            } else {
                // Non-interactive jobs must never spawn external askpass helpers (e.g. ksshaskpass) or core.askPass.
                extra.set ("GIT_ASKPASS", "");
                extra.set ("SSH_ASKPASS", "");
                extra.set ("SSH_ASKPASS_REQUIRE", "never");
                extra.set ("GCM_INTERACTIVE", "never");
                if (env != null && env.append_credential_helper && helper_bin != null && helper_bin != "" && args_out != null) {
                    args_out.add ("-c");
                    args_out.add ("credential.helper=!%s credential --read-only".printf (shell_quote_single (helper_bin)));
                }
            }
            opts.extra_env = extra;
        }

        public async void fetch (
            RepoInfo r,
            FetchRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            ThrottledProgressSink line_sink;
            var opts = build_network_options (env, ProgressOpKind.FETCH, progress, out line_sink, args);
            if (req.recurse_submodules && (yield repo_allows_file_protocol (r, c))) {
                args.add ("-c");
                args.add ("protocol.file.allow=always");
            }
            args.add ("fetch");
            args.add ("--progress");
            if (req.prune) {
                args.add ("--prune");
            }
            if (req.tags) {
                args.add ("--tags");
            }
            if (req.recurse_submodules) {
                args.add ("--recurse-submodules=on-demand");
            }
            string? remote = (req.remote != null && req.remote.strip () != "") ? req.remote.strip () : null;
            if (remote != null) {
                reject_option_like (remote);
                args.add ("--");
                args.add (remote);
            } else {
                args.add ("--all");
            }

            try {
                yield runner.run (repo_cwd (r), args.to_array (), opts, c);
            } finally {
                line_sink.flush ();
                if (backend != null) {
                    backend.close (r);
                }
            }
        }

        public async PushResult push (
            RepoInfo r,
            PushRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            string remote = req.remote.strip ();
            if (remote == "") {
                throw new GitError.FAILED ("Remote name cannot be empty.");
            }
            reject_option_like (remote);

            var args = new Gee.ArrayList<string> ();
            ThrottledProgressSink line_sink;
            var opts = build_network_options (env, ProgressOpKind.PUSH, progress, out line_sink, args);
            opts.ok_exit_codes = { 0, 1 };

            args.add ("push");
            args.add ("--progress");
            args.add ("--porcelain");

            if (req.delete) {
                string del_ref = (req.dst_ref != null && req.dst_ref.strip () != "")
                    ? req.dst_ref.strip ()
                    : (req.src_ref != null ? req.src_ref.strip () : "");
                if (del_ref == "") {
                    throw new GitError.FAILED ("Ref name to delete cannot be empty.");
                }
                reject_option_like (del_ref);
                args.add ("--delete");
                args.add ("--");
                args.add (remote);
                args.add (del_ref);
            } else {
                if (req.set_upstream) {
                    args.add ("-u");
                }
                if (req.tags) {
                    args.add ("--tags");
                } else if (req.follow_tags) {
                    args.add ("--follow-tags");
                }
                if (req.force_with_lease_oid != null) {
                    string? dst_for_lease = (req.dst_ref != null && req.dst_ref.strip () != "")
                        ? req.dst_ref.strip ()
                        : (req.src_ref != null && req.src_ref.strip () != "" ? req.src_ref.strip () : null);
                    if (dst_for_lease != null) {
                        if (req.force_with_lease_oid != "") {
                            args.add ("--force-with-lease=%s:%s".printf (dst_for_lease, req.force_with_lease_oid));
                        } else {
                            args.add ("--force-with-lease=%s".printf (dst_for_lease));
                        }
                    } else {
                        args.add ("--force-with-lease");
                    }
                }
                args.add ("--");
                args.add (remote);
                if (req.src_ref != null && req.src_ref.strip () != "") {
                    string src = req.src_ref.strip ();
                    reject_option_like (src);
                    if (req.dst_ref != null && req.dst_ref.strip () != "") {
                        string dst = req.dst_ref.strip ();
                        reject_option_like (dst);
                        args.add ("%s:%s".printf (src, dst));
                    } else {
                        args.add (src);
                    }
                }
            }

            GitResult? res = null;
            try {
                res = yield runner.run (repo_cwd (r), args.to_array (), opts, c);
            } finally {
                line_sink.flush ();
                if (backend != null) {
                    backend.close (r);
                }
            }

            var parsed = PushParser.parse (res.stdout_text, line_sink.server_messages);
            if (res.exit_status != 0) {
                var rej = parsed.first_rejected ();
                if (rej != null) {
                    string srv = "";
                    if (parsed.server_messages.size > 0) {
                        srv = "\n" + string.joinv ("\n", parsed.server_messages.to_array ());
                    }
                    if (rej.is_non_ff) {
                        throw new GitError.REJECTED_NON_FF (
                            "Push of '%s' to '%s' rejected (%s).%s",
                            rej.dst, remote, rej.reason ?? rej.summary, srv
                        );
                    }
                    if (rej.is_remote_rejected) {
                        throw new GitError.REMOTE_REJECTED (
                            "%s rejected the push: %s%s",
                            remote, rej.reason ?? rej.summary, srv
                        );
                    }
                    throw new GitError.FAILED ("Push of '%s' rejected: %s%s", rej.dst, rej.summary, srv);
                }
                throw ErrorMapper.map (res.exit_status, res.stderr_text, args.to_array ());
            }
            return parsed;
        }

        public async PushResult push_delete (
            RepoInfo r,
            string remote,
            string ref_name,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            var req = new PushRequest () {
                remote = remote,
                dst_ref = ref_name,
                delete = true
            };
            return yield push (r, req, progress, c, env);
        }

        private async bool has_unmerged_entries (RepoInfo r, GLib.Cancellable? c) {
            try {
                var opts = new RunOptions ();
                var res = yield runner.run (repo_cwd (r), { "ls-files", "--unmerged", "-z" }, opts, c);
                return res.stdout_bytes.get_size () > 0;
            } catch (GLib.Error e) {
                return false;
            }
        }

        public async PullResult pull_integrate (
            RepoInfo r,
            PullRequest req,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string remote = req.remote.strip ();
            string branch = req.branch.strip ();
            if (remote == "" || branch == "") {
                throw new GitError.NO_UPSTREAM ("Current branch has no upstream branch.");
            }
            reject_option_like (remote);
            reject_option_like (branch);

            string target_ref = branch.has_prefix ("refs/") ? branch : "refs/remotes/%s/%s".printf (remote, branch);
            string display_target = "%s/%s".printf (remote, branch);

            Oid? head_before = yield try_head_oid (r, c);
            int incoming_count = yield count_range (r, "HEAD..%s".printf (target_ref), c);

            var args = new Gee.ArrayList<string> ();
            if (req.mode == PullMode.REBASE) {
                args.add ("rebase");
                if (req.autostash) {
                    args.add ("--autostash");
                }
                args.add ("--end-of-options");
                args.add (target_ref);
            } else {
                args.add ("merge");
                args.add ("--no-edit");
                if (req.mode == PullMode.FF_ONLY) {
                    args.add ("--ff-only");
                }
                if (req.autostash) {
                    args.add ("--autostash");
                }
                args.add ("--end-of-options");
                args.add (target_ref);
            }

            string[] hooks = (req.mode == PullMode.REBASE)
                ? new string[] { "pre-rebase" }
                : new string[] { "pre-merge-commit", "prepare-commit-msg", "commit-msg" };

            var res = yield run_write (r, args.to_array (), null, { 0, 1, 128 }, c);
            if (res.exit_status == 0) {
                Oid? head_after = yield try_head_oid (r, c);
                string combined = (res.stdout_text + "\n" + res.stderr_text).ascii_down ();
                bool is_ff = ("fast-forward" in combined) || req.mode == PullMode.FF_ONLY;
                if (req.autostash && ("resulted in conflicts" in combined || (yield has_unmerged_entries (r, c)))) {
                    return new PullResult (
                        PullStatus.AUTOSTASH_CONFLICT,
                        is_ff,
                        incoming_count,
                        "Pulled, but your local changes conflicted. They are kept in the stash."
                    );
                }
                if (head_before != null && head_after != null && Oid.equal (head_before, head_after)) {
                    return new PullResult (PullStatus.UP_TO_DATE, false, 0, "Already up to date");
                }
                if ("already up to date" in combined || "is up to date" in combined) {
                    return new PullResult (PullStatus.UP_TO_DATE, false, 0, "Already up to date");
                }
                string summary = (req.mode == PullMode.REBASE)
                    ? "Rebased onto %s".printf (display_target)
                    : (is_ff
                        ? "Fast-forwarded by %d %s".printf (incoming_count, incoming_count == 1 ? "commit" : "commits")
                        : "Merged %s".printf (display_target));
                return new PullResult (PullStatus.OK, is_ff, incoming_count, summary);
            }

            RepoState st = RepoInfoParser.detect_state (r.git_dir);
            if (st == RepoState.MERGING || st == RepoState.REBASING || st == RepoState.REBASE_INTERACTIVE) {
                return new PullResult (PullStatus.CONFLICTS, false, 0,
                    "Resolve conflicts in the Conflict Solver or Abort");
            }

            string combined_err = (res.stderr_text + "\n" + res.stdout_text).strip ();
            var mapped = ErrorMapper.map (res.exit_status, combined_err, args.to_array ());
            if (mapped is GitError.FAILED) {
                string? hook = yield installed_hook (r, hooks, c);
                if (hook != null) {
                    throw new GitError.HOOK_FAILED ("The %s hook rejected the operation:\n%s", hook, mapped.message);
                }
            }
            throw mapped;
        }

        public async PullResult pull (
            RepoInfo r,
            PullRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            var fetch_req = new FetchRequest () {
                remote = (req.remote.strip () != "") ? req.remote.strip () : null,
                recurse_submodules = req.recurse_submodules
            };
            yield fetch (r, fetch_req, progress, c, env);
            return yield pull_integrate (r, req, c);
        }

        public async RepoInfo clone (
            CloneRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            string url = req.url.strip ();
            string? url_err = RefNameRules.validate_remote_url (url);
            if (url_err != null) {
                throw new GitError.FAILED ("%s", url_err);
            }
            string? target_path = req.directory != null ? req.directory.get_path () : null;
            if (target_path == null || target_path == "") {
                throw new GitError.FAILED ("Target directory has no local path.");
            }
            bool existed_before = GLib.FileUtils.test (target_path, GLib.FileTest.EXISTS);
            if (existed_before) {
                if (!GLib.FileUtils.test (target_path, GLib.FileTest.IS_DIR) || !is_empty_dir (target_path)) {
                    throw new GitError.FAILED ("Target directory '%s' already exists and is not empty.", target_path);
                }
            }

            var args = new Gee.ArrayList<string> ();
            ThrottledProgressSink line_sink;
            var opts = build_network_options (env, ProgressOpKind.CLONE, progress, out line_sink, args);
            args.add ("clone");
            args.add ("--progress");
            if (req.branch != null && req.branch.strip () != "") {
                string b = req.branch.strip ();
                reject_option_like (b);
                args.add ("--branch");
                args.add (b);
            }
            if (req.depth > 0) {
                args.add ("--depth");
                args.add (req.depth.to_string ());
            }
            if (req.recurse_submodules) {
                args.add ("--recurse-submodules");
            }
            if (req.single_branch) {
                args.add ("--single-branch");
            }
            if (req.no_tags) {
                args.add ("--no-tags");
            }
            args.add ("--");
            args.add (url);
            args.add (target_path);

            try {
                yield runner.run (null, args.to_array (), opts, c);
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED && !existed_before) {
                    cleanup_partial_clone (target_path);
                }
                throw e;
            } finally {
                line_sink.flush ();
            }

            var opener = backend ?? new CliBackend (runner);
            return yield opener.open (req.directory, c);
        }

        private async Oid? try_head_oid (RepoInfo r, GLib.Cancellable? c) {
            try {
                var opts = new RunOptions ();
                opts.ok_exit_codes = { 0, 1 };
                var res = yield runner.run (repo_cwd (r), { "rev-parse", "-q", "--verify", "HEAD" }, opts, c);
                if (res.exit_status == 0) {
                    return Oid.parse (res.stdout_text.strip ());
                }
            } catch (GLib.Error e) {
                // ignore
            }
            return null;
        }

        private async int count_range (RepoInfo r, string range, GLib.Cancellable? c) {
            try {
                var opts = new RunOptions ();
                opts.ok_exit_codes = { 0, 128 };
                var res = yield runner.run (repo_cwd (r), { "rev-list", "--count", range }, opts, c);
                if (res.exit_status == 0) {
                    int n = 0;
                    if (int.try_parse (res.stdout_text.strip (), out n, null, 10)) {
                        return n;
                    }
                }
            } catch (GLib.Error e) {
                // ignore
            }
            return 0;
        }

        private static bool is_empty_dir (string path) {
            try {
                var d = GLib.Dir.open (path);
                return d.read_name () == null;
            } catch (GLib.FileError e) {
                return false;
            }
        }

        private static void cleanup_partial_clone (string target_path) {
            if (!GLib.FileUtils.test (target_path, GLib.FileTest.IS_DIR)) {
                return;
            }
            try {
                var d = GLib.Dir.open (target_path);
                string? name;
                while ((name = d.read_name ()) != null) {
                    if (name != ".git") {
                        return;   // Do not remove if anything besides `.git` exists
                    }
                }
            } catch (GLib.FileError e) {
                return;
            }
            remove_dir_recursive (target_path);
        }

        private static void remove_dir_recursive (string path) {
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR) && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                try {
                    var d = GLib.Dir.open (path);
                    string? name;
                    while ((name = d.read_name ()) != null) {
                        remove_dir_recursive (GLib.Path.build_filename (path, name));
                    }
                } catch (GLib.FileError e) {
                    // ignore
                }
                GLib.DirUtils.remove (path);
            } else {
                GLib.FileUtils.unlink (path);
            }
        }

        public async Gee.ArrayList<Gee.ArrayList<string>?> conflict_base_regions (
            RepoInfo r,
            ConflictEntry entry,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var ours_bytes = new GLib.Bytes ({});
            var base_bytes = new GLib.Bytes ({});
            var theirs_bytes = new GLib.Bytes ({});

            if (entry.ours != null) {
                ours_bytes = yield backend.read_blob (r, new BlobSpec (BlobKind.INDEX_STAGE, entry.path, null, 2), c);
            }
            if (entry.base_entry != null) {
                base_bytes = yield backend.read_blob (r, new BlobSpec (BlobKind.INDEX_STAGE, entry.path, null, 1), c);
            }
            if (entry.theirs != null) {
                theirs_bytes = yield backend.read_blob (r, new BlobSpec (BlobKind.INDEX_STAGE, entry.path, null, 3), c);
            }

            string tmp_dir = GLib.DirUtils.make_tmp ("nogit-base-XXXXXX");
            GLib.FileUtils.chmod (tmp_dir, 0700);
            try {
                string ours_p = GLib.Path.build_filename (tmp_dir, "ours");
                string base_p = GLib.Path.build_filename (tmp_dir, "base");
                string theirs_p = GLib.Path.build_filename (tmp_dir, "theirs");
                yield write_bytes_file (ours_p, ours_bytes, c);
                yield write_bytes_file (base_p, base_bytes, c);
                yield write_bytes_file (theirs_p, theirs_bytes, c);

                var opts = new RunOptions ();
                int[] ok = new int[128];
                for (int i = 0; i < 128; i++) {
                    ok[i] = i;
                }
                opts.ok_exit_codes = ok;

                var res = yield runner.run (
                    repo_cwd (r),
                    { "merge-file", "-p", "--diff3", ours_p, base_p, theirs_p },
                    opts,
                    c
                );
                var parsed = ConflictRegionParser.parse_bytes (res.stdout_bytes, 7);
                var regions = new Gee.ArrayList<Gee.ArrayList<string>?> ();
                foreach (var seg in parsed.segments) {
                    if (seg.kind == ConflictSegmentKind.CONFLICT) {
                        regions.add (seg.base_lines);
                    }
                }
                return regions;
            } finally {
                remove_dir_recursive (tmp_dir);
            }
        }

        private static async void write_bytes_file (
            string path,
            GLib.Bytes bytes,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var f = GLib.File.new_for_path (path);
            if (bytes.get_size () == 0) {
                var os = yield f.replace_async (
                    null, false, GLib.FileCreateFlags.PRIVATE, GLib.Priority.DEFAULT, c
                );
                yield os.close_async (GLib.Priority.DEFAULT, c);
                return;
            }
            yield f.replace_contents_bytes_async (bytes, null, false, GLib.FileCreateFlags.PRIVATE, c, null);
        }

        public async Gee.List<string> format_patch (
            RepoInfo r,
            Gee.List<Oid?> commits,
            GLib.File out_dir,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string? dir = out_dir.get_path ();
            if (dir == null) {
                throw new GitError.FAILED ("The patch folder is not a local path.");
            }
            var written = new Gee.ArrayList<string> ();
            foreach (var oid in commits) {
                string[] args = {
                    "format-patch", "-o", dir,
                    "--start-number=%d".printf (written.size + 1),
                    "-1", "--end-of-options", oid.hex
                };
                // Prints the written path; nothing for a merge commit.
                var res = yield run_write (r, args, null, null, c);
                if (res.exit_status != 0) {
                    throw ErrorMapper.map (res.exit_status, res.stderr_text, args);
                }
                foreach (string line in res.stdout_text.split ("\n")) {
                    string path = line.strip ();
                    if (path != "") {
                        written.add (GLib.Path.is_absolute (path) ? path : GLib.Path.build_filename (dir, GLib.Path.get_basename (path)));
                    }
                }
            }
            return written;
        }

        public async void write_commit_graph (
            RepoInfo r,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var opts = new RunOptions ();
            ThrottledProgressSink? sink = null;
            if (progress != null) {
                sink = new ThrottledProgressSink (ProgressOpKind.MAINTENANCE, progress);
                opts.stderr_sink = sink;
            }
            string[] args = { "commit-graph", "write", "--reachable", "--progress" };
            var res = yield run_write (r, args, null, { 0 }, c, opts);
            if (sink != null) {
                sink.flush ();
            }
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, args);
            }
            r.has_commit_graph = true;
        }

        public async void start_maintenance (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string[] args = { "maintenance", "start" };
            var res = yield run_write (r, args, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, args);
            }
        }

        public async bool test_untracked_cache (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string[] args = { "update-index", "--test-untracked-cache" };
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            var res = yield runner.run (repo_cwd (r), args, opts, c);
            return res.exit_status == 0;
        }

        public async void rebuild_index (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var head_opts = new RunOptions ();
            head_opts.ok_exit_codes = { 0, 1 };
            var head_res = yield runner.run (repo_cwd (r), { "rev-parse", "-q", "--verify", "HEAD^{tree}" }, head_opts, c);
            string[] args = (head_res.exit_status == 0)
                ? new string[] { "read-tree", "HEAD" }
                : new string[] { "read-tree", "--empty" };
            var res = yield run_write (r, args, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, args);
            }
        }

        public async void submodule_update (
            RepoInfo r,
            string? path = null,
            bool init = true,
            bool recursive = true,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            bool allow_file = yield repo_allows_file_protocol (r, c);
            var args = new Gee.ArrayList<string> ();
            if (allow_file) {
                args.add ("-c");
                args.add ("protocol.file.allow=always");
            }
            args.add ("submodule");
            args.add ("update");
            if (init) {
                args.add ("--init");
            }
            if (recursive) {
                args.add ("--recursive");
            }
            if (path != null && path != "") {
                args.add ("--");
                args.add (path);
            }
            string[] argv = args.to_array ();
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                string err_text = res.stderr_text;
                string? sub_url = yield find_submodule_url (r, path, c);
                if (sub_url != null && sub_url != "" && !(sub_url in err_text)) {
                    err_text = "%s\nSubmodule URL: %s".printf (err_text.chomp (), sub_url);
                }
                throw ErrorMapper.map (res.exit_status, err_text, argv);
            }
        }

        private async string? find_submodule_url (RepoInfo r, string? path, GLib.Cancellable? c) {
            if (r.work_tree == null) {
                return null;
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            try {
                var res = yield runner.run (
                    r.work_tree,
                    { "config", "--file", ".gitmodules", "-z", "--list" },
                    opts,
                    c
                );
                if (res.exit_status != 0) {
                    return null;
                }
                string? wanted_name = null;
                var urls = new Gee.HashMap<string, string> ();
                foreach (string rec in PathUtil.split_nul (res.stdout_bytes)) {
                    int nl = rec.index_of_char ('\n');
                    if (nl <= 0) {
                        continue;
                    }
                    string k = rec.substring (0, nl);
                    string v = rec.substring (nl + 1);
                    if (k.has_prefix ("submodule.") && k.has_suffix (".path")) {
                        string name = k.substring ("submodule.".length, k.length - "submodule..path".length);
                        if (path == null || path == "" || v == path) {
                            wanted_name = name;
                        }
                    } else if (k.has_prefix ("submodule.") && k.has_suffix (".url")) {
                        string name = k.substring ("submodule.".length, k.length - "submodule..url".length);
                        urls[name] = v;
                    }
                }
                if (wanted_name != null && urls.has_key (wanted_name)) {
                    return urls[wanted_name];
                }
            } catch (GLib.Error e) {
                // best-effort enrichment
            }
            return null;
        }

        public async void submodule_sync (
            RepoInfo r,
            string? path = null,
            bool recursive = true,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("submodule");
            args.add ("sync");
            if (recursive) {
                args.add ("--recursive");
            }
            if (path != null && path != "") {
                args.add ("--");
                args.add (path);
            }
            string[] argv = args.to_array ();
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
        }

        public async void submodule_absorbgitdirs (
            RepoInfo r,
            string? path = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("submodule");
            args.add ("absorbgitdirs");
            if (path != null && path != "") {
                args.add ("--");
                args.add (path);
            }
            string[] argv = args.to_array ();
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
        }

        public async void submodule_set_url (
            RepoInfo r,
            string path,
            string url,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string[] argv = { "submodule", "set-url", "--", path, url };
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
        }

        private async int resolve_submodule_jobs (RepoInfo r, int requested_jobs, GLib.Cancellable? c) {
            if (requested_jobs > 0) {
                return requested_jobs;
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            try {
                var res = yield runner.run (repo_cwd (r), { "config", "--get", "submodule.fetchJobs" }, opts, c);
                if (res.exit_status == 0) {
                    int parsed = 0;
                    if (int.try_parse (res.stdout_text.strip (), out parsed) && parsed > 0) {
                        return parsed;
                    }
                }
            } catch (GLib.Error e) {
                // fallback to default 4
            }
            return 4;
        }

        private async string? find_submodule_name_for_path (RepoInfo r, string path, GLib.Cancellable? c) {
            if (r.work_tree == null) {
                return null;
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            try {
                var res = yield runner.run (
                    r.work_tree,
                    { "config", "--file", ".gitmodules", "-z", "--list" },
                    opts,
                    c
                );
                if (res.exit_status != 0) {
                    return null;
                }
                foreach (string rec in PathUtil.split_nul (res.stdout_bytes)) {
                    int nl = rec.index_of_char ('\n');
                    if (nl <= 0) {
                        continue;
                    }
                    string k = rec.substring (0, nl);
                    string v = rec.substring (nl + 1);
                    if (k.has_prefix ("submodule.") && k.has_suffix (".path") && v == path) {
                        return k.substring ("submodule.".length, k.length - "submodule..path".length);
                    }
                }
            } catch (GLib.Error e) {
                // ignore
            }
            return null;
        }

        private async bool repo_allows_file_protocol (RepoInfo r, GLib.Cancellable? c) {
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            try {
                var res = yield runner.run (repo_cwd (r), { "config", "--get", "protocol.file.allow" }, opts, c);
                return res.exit_status == 0 && res.stdout_text.strip () == "always";
            } catch (GLib.Error e) {
                return false;
            }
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
            // Capture unowned array parameter before the first `yield`.
            var target_paths = new Gee.ArrayList<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != null && p != "") {
                        target_paths.add (p);
                    }
                }
            }
            int n_jobs = yield resolve_submodule_jobs (r, jobs, c);
            bool allow_file = yield repo_allows_file_protocol (r, c);
            var args = new Gee.ArrayList<string> ();
            ThrottledProgressSink line_sink;
            var opts = build_network_options (env, ProgressOpKind.FETCH, progress, out line_sink, args);
            opts.ok_exit_codes = { 0 };

            if (allow_file) {
                args.add ("-c");
                args.add ("protocol.file.allow=always");
            }
            args.add ("submodule");
            args.add ("update");
            if (init) {
                args.add ("--init");
            }
            if (recursive) {
                args.add ("--recursive");
            }
            if (mode == SubmoduleUpdateMode.REMOTE_CHECKOUT) {
                args.add ("--remote");
            } else if (mode == SubmoduleUpdateMode.REMOTE_MERGE) {
                args.add ("--remote");
                args.add ("--merge");
            } else if (mode == SubmoduleUpdateMode.REMOTE_REBASE) {
                args.add ("--remote");
                args.add ("--rebase");
            }
            args.add ("--jobs");
            args.add (n_jobs.to_string ());
            if (target_paths.size > 0) {
                args.add ("--");
                foreach (string p in target_paths) {
                    args.add (p);
                }
            }
            string[] argv = args.to_array ();
            GitResult? res = null;
            try {
                res = yield run_write (r, argv, null, { 0 }, c, opts);
            } finally {
                line_sink.flush ();
            }
            if (res.exit_status != 0) {
                string err_text = res.stderr_text;
                string? single_path = (target_paths.size == 1) ? target_paths.get (0) : null;
                string? sub_url = yield find_submodule_url (r, single_path, c);
                if (sub_url != null && sub_url != "" && !(sub_url in err_text)) {
                    err_text = "%s\nSubmodule URL: %s".printf (err_text.chomp (), sub_url);
                }
                throw ErrorMapper.map (res.exit_status, err_text, argv);
            }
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
            string u = url.strip ();
            string p = path.strip ();
            if (u == "" || p == "") {
                throw new GitError.VALIDATION ("Submodule URL and path are required.");
            }
            reject_option_like (p);
            if (name != null && name.strip () != "") {
                reject_option_like (name.strip ());
            }

            var args = new Gee.ArrayList<string> ();
            ThrottledProgressSink line_sink;
            var opts = build_network_options (env, ProgressOpKind.CLONE, progress, out line_sink, args);
            opts.ok_exit_codes = { 0 };
            bool is_local_url = u.has_prefix ("file://") || u.has_prefix ("/")
                || (PathUtil.WINDOWS_PATHS && PathUtil.is_windows_style_local_path (u));
            if (is_local_url) {
                args.add ("-c");
                args.add ("protocol.file.allow=always");
            }
            args.add ("submodule");
            args.add ("add");
            if (branch != null && branch.strip () != "") {
                string br = branch.strip ();
                reject_option_like (br);
                args.add ("-b");
                args.add (br);
            }
            if (name != null && name.strip () != "") {
                args.add ("--name");
                args.add (name.strip ());
            }
            args.add ("--");
            args.add (u);
            args.add (p);

            string[] argv = args.to_array ();
            GitResult? res = null;
            try {
                res = yield run_write (r, argv, null, { 0 }, c, opts);
            } finally {
                line_sink.flush ();
            }
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
            if (recursive) {
                bool allow_file_rec = yield repo_allows_file_protocol (r, c);
                var rec_args = new Gee.ArrayList<string> ();
                ThrottledProgressSink rec_sink;
                var rec_opts = build_network_options (env, ProgressOpKind.FETCH, progress, out rec_sink, rec_args);
                rec_opts.ok_exit_codes = { 0 };
                if (allow_file_rec) {
                    rec_args.add ("-c");
                    rec_args.add ("protocol.file.allow=always");
                }
                rec_args.add ("submodule");
                rec_args.add ("update");
                rec_args.add ("--init");
                rec_args.add ("--recursive");
                rec_args.add ("--");
                rec_args.add (p);
                string[] rec_argv = rec_args.to_array ();
                GitResult? rec_res = null;
                try {
                    rec_res = yield run_write (r, rec_argv, null, { 0 }, c, rec_opts);
                } finally {
                    rec_sink.flush ();
                }
                if (rec_res.exit_status != 0) {
                    throw ErrorMapper.map (rec_res.exit_status, rec_res.stderr_text, rec_argv);
                }
            }
        }

        public async void submodule_deinit (
            RepoInfo r,
            string path,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.VALIDATION ("Submodule path is required.");
            }
            reject_option_like (p);
            var args = new Gee.ArrayList<string> ();
            args.add ("submodule");
            args.add ("deinit");
            if (force) {
                args.add ("-f");
            }
            args.add ("--");
            args.add (p);
            string[] argv = args.to_array ();
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
        }

        public async void submodule_remove (
            RepoInfo r,
            string path,
            bool force = false,
            bool delete_module_dir = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.VALIDATION ("Submodule path is required.");
            }
            reject_option_like (p);
            string? sm_name = yield find_submodule_name_for_path (r, p, c);
            string? module_dir_path = null;
            string? modules_root_path = null;
            if (delete_module_dir && sm_name != null && sm_name != "") {
                string? common_path = r.common_dir.get_path ();
                if (common_path != null) {
                    modules_root_path = Path.build_filename (common_path, "modules");
                    module_dir_path = Path.build_filename (modules_root_path, sm_name);
                }
            }

            var deinit_args = new Gee.ArrayList<string> ();
            deinit_args.add ("submodule");
            deinit_args.add ("deinit");
            if (force) {
                deinit_args.add ("-f");
            }
            deinit_args.add ("--");
            deinit_args.add (p);
            var deinit_res = yield run_write (r, deinit_args.to_array (), null, { 0, 1 }, c);
            if (deinit_res.exit_status != 0) {
                string low = deinit_res.stderr_text.ascii_down ();
                if (!("is not initialized" in low) && !("did not match any file" in low)) {
                    throw ErrorMapper.map (deinit_res.exit_status, deinit_res.stderr_text, deinit_args.to_array ());
                }
            }

            var rm_args = new Gee.ArrayList<string> ();
            rm_args.add ("rm");
            if (force) {
                rm_args.add ("-f");
            }
            rm_args.add ("--");
            rm_args.add (p);
            string[] rm_argv = rm_args.to_array ();
            var rm_res = yield run_write (r, rm_argv, null, { 0 }, c);
            if (rm_res.exit_status != 0) {
                throw ErrorMapper.map (rm_res.exit_status, rm_res.stderr_text, rm_argv);
            }

            if (delete_module_dir && module_dir_path != null && modules_root_path != null
                && GLib.FileUtils.test (module_dir_path, GLib.FileTest.EXISTS)) {
                // Enforce canonical containment strictly inside `<common dir>/modules/`.
                string canon_root = PathUtil.canonical_path (modules_root_path);
                string canon_target = PathUtil.canonical_path (module_dir_path);
                if (PathUtil.is_strictly_inside (canon_root, canon_target)) {
                    var mod_file = GLib.File.new_for_path (canon_target);
                    try {
                        yield mod_file.trash_async (GLib.Priority.DEFAULT, c);
                    } catch (GLib.IOError.CANCELLED ce) {
                        throw ce;
                    } catch (GLib.Error e) {
                        throw new GitError.FAILED ("Could not move '%s' to Trash: %s", canon_target, e.message);
                    }
                }
            }
        }

        public async void submodule_set_branch (
            RepoInfo r,
            string path,
            string? branch,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.VALIDATION ("Submodule path is required.");
            }
            reject_option_like (p);
            string[] argv;
            if (branch == null || branch.strip () == "") {
                argv = { "submodule", "set-branch", "--default", "--", p };
            } else {
                string br = branch.strip ();
                reject_option_like (br);
                argv = { "submodule", "set-branch", "--branch", br, "--", p };
            }
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
        }

        public async void resolve_submodule_conflict (
            RepoInfo r,
            string path,
            Oid oid,
            bool checkout_in_submodule = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string p = path.strip ();
            if (p == "") {
                throw new GitError.VALIDATION ("Submodule path is required.");
            }
            string cache_info = "160000,%s,%s".printf (oid.hex, p);
            string[] argv = { "update-index", "--cacheinfo", cache_info };
            var res = yield run_write (r, argv, null, { 0 }, c);
            if (res.exit_status != 0) {
                throw ErrorMapper.map (res.exit_status, res.stderr_text, argv);
            }
            if (checkout_in_submodule && r.work_tree != null) {
                string? wt = r.work_tree.get_path ();
                if (wt != null) {
                    string sub_dir = Path.build_filename (wt, p);
                    if (GLib.FileUtils.test (Path.build_filename (sub_dir, ".git"), GLib.FileTest.EXISTS)) {
                        string[] co_argv = { "checkout", "--detach", oid.hex };
                        var co_res = yield runner.run (GLib.File.new_for_path (sub_dir), co_argv, null, c);
                        if (co_res.exit_status != 0) {
                            throw ErrorMapper.map (co_res.exit_status, co_res.stderr_text, co_argv);
                        }
                    }
                }
            }
        }
    }
}
