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
                GLib.Error? failure = null;
                try {
                    yield run_with_hooks (r, args.to_array (), stdin_data, hooks, c, run_opts);
                } catch (GLib.Error e) {
                    failure = e;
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
                default:
                    flag = "--mixed";
                    break;
            }
            yield run_write (r, { "reset", flag, "--end-of-options", target.hex }, null, null, c);
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            string[] args = { "revert", "--no-edit", "--end-of-options", commit.hex };
            var res = yield run_write (r, args, null, { 0, 1 }, c);
            if (res.exit_status == 0) {
                return OpStatus.OK;
            }
            if (RepoInfoParser.detect_state (r.git_dir) == RepoState.REVERTING) {
                return OpStatus.CONFLICTS;
            }
            string combined = (res.stderr_text + "\n" + res.stdout_text).strip ();
            throw ErrorMapper.map (res.exit_status, combined, args);
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            RepoState state = RepoInfoParser.detect_state (r.git_dir);
            string[] args;
            switch (state) {
                case RepoState.REVERTING:
                    args = { "revert", "--abort" };
                    break;
                case RepoState.MERGING:
                    args = { "merge", "--abort" };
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
                    throw new GitError.FAILED ("No merge, revert, cherry-pick, or rebase is in progress.");
            }
            yield run_write (r, args, null, null, c);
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

        private static string shell_quote_single (string value) {
            return "'" + value.replace ("'", "'\\''") + "'";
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
            args.add ("fetch");
            args.add ("--progress");
            if (req.prune) {
                args.add ("--prune");
            }
            if (req.tags) {
                args.add ("--tags");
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
                    "Resolve conflicts (Conflict Solver arrives in Stage 7) or Abort");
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
                remote = (req.remote.strip () != "") ? req.remote.strip () : null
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
    }
}
