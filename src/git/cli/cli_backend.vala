using NoGit.Core;

namespace NoGit.Git {

    /**
     * GitBackend implementation backed by the `git` CLI via GitRunner.
     */
    public class CliBackend : GLib.Object, GitBackend {
        public GitRunner runner { get; private set; }
        private Gee.HashMap<string, BatchReader> batch_readers = new Gee.HashMap<string, BatchReader> ();
        private bool? line_history_supports_s = null;

        public CliBackend (GitRunner? runner = null) {
            this.runner = runner ?? new GitRunner ();
        }

        ~CliBackend () {
            close_all_batches ();
        }

        /**
         * Drops the repository's `cat-file --batch` reader: later reads start a fresh one (after a
         * write, the old process may hold a stale index), and the old one closes once its current
         * read is done instead of failing it.
         */
        public void close (RepoInfo r) {
            string key = r.git_dir.get_path () ?? r.git_dir.get_uri ();
            BatchReader? reader = batch_readers.get (key);
            if (reader != null) {
                batch_readers.unset (key);
                reader.retire ();
            }
        }

        public void set_git_path (string? git_path) {
            close_all_batches ();
            runner = new GitRunner (git_path);
        }

        public void close_all_batches () {
            foreach (var br in batch_readers.values) {
                br.close ();
            }
            batch_readers.clear ();
        }

        private static void reject_option_like (string revision) throws GitError {
            if (revision.has_prefix ("-")) {
                throw new GitError.NOT_FOUND ("Invalid revision '%s'", revision);
            }
        }

        private static GLib.File repo_cwd (RepoInfo r) {
            return r.work_tree ?? r.git_dir;
        }

        private BatchReader get_batch_reader (RepoInfo r) throws GitError {
            string key = r.git_dir.get_path () ?? r.git_dir.get_uri ();
            BatchReader? reader = batch_readers.get (key);
            if (reader == null) {
                reader = runner.open_batch (repo_cwd (r));
                batch_readers.set (key, reader);
            }
            return reader;
        }

        public async RepoInfo open (GLib.File path, GLib.Cancellable? c = null) throws Error {
            yield runner.ensure_supported (c);
            GLib.File target_dir = path;
            if (!target_dir.query_exists (c)) {
                throw new GitError.NOT_A_REPOSITORY ("Path does not exist: %s", target_dir.get_path () ?? "");
            }
            if (target_dir.query_file_type (GLib.FileQueryInfoFlags.NONE, c) != GLib.FileType.DIRECTORY) {
                GLib.File? parent = target_dir.get_parent ();
                if (parent != null) {
                    target_dir = parent;
                }
            }

            GitResult res;
            try {
                res = yield runner.run (
                    target_dir,
                    {
                        "rev-parse",
                        "--path-format=absolute",
                        "--git-dir",
                        "--git-common-dir",
                        "--is-bare-repository",
                        "--show-object-format"
                    },
                    null,
                    c
                );
            } catch (GitError.NOT_A_REPOSITORY e) {
                string? broken_reason = detect_broken_head (target_dir);
                if (broken_reason != null) {
                    throw new GitError.CORRUPT ("%s", broken_reason);
                }
                throw e;
            }

            string[] lines = ParserUtil.split_lines_preserve_cr (res.stdout_text.strip ());
            if (lines.length != 4) {
                throw new GitError.PARSE ("Unexpected rev-parse output line count: %d", lines.length);
            }
            GLib.File? work_tree = null;
            if (lines[2].strip () == "false") {
                var wt_res = yield runner.run (
                    target_dir,
                    { "rev-parse", "--path-format=absolute", "--show-toplevel" },
                    null,
                    c
                );
                work_tree = GLib.File.new_for_path (wt_res.stdout_text.strip ());
            }
            return RepoInfoParser.parse (res.stdout_text, work_tree);
        }

        private static string? detect_broken_head (GLib.File target_dir) {
            GLib.File[] candidates = {
                target_dir.get_child (".git"),
                target_dir
            };
            foreach (var gdir in candidates) {
                if (!gdir.query_exists () || !gdir.get_child ("objects").query_exists ()) {
                    continue;
                }
                var head_file = gdir.get_child ("HEAD");
                string? hp = head_file.get_path ();
                if (hp == null) {
                    continue;
                }
                if (!GLib.FileUtils.test (hp, GLib.FileTest.EXISTS)) {
                    return "Broken HEAD in '%s': HEAD file is missing.".printf (hp);
                }
                try {
                    string raw;
                    if (GLib.FileUtils.get_contents (hp, out raw)) {
                        string line = raw.strip ();
                        if (line.has_prefix ("ref: ")) {
                            string target = line.substring (5).strip ();
                            if (target == "" || " " in target || "\n" in target) {
                                return "Broken HEAD in '%s': malformed symref.".printf (hp);
                            }
                            continue;
                        }
                        if (Oid.parse (line) != null) {
                            continue;
                        }
                        return "Broken HEAD in '%s': invalid reference '%s'.".printf (hp, line);
                    }
                } catch (GLib.FileError e) {
                    return "Broken HEAD in '%s': %s.".printf (hp, e.message);
                }
            }
            return null;
        }

        public async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };

            var sym_res = yield runner.run (cwd, { "symbolic-ref", "-q", "HEAD" }, opts, c);
            string? sym = (sym_res.exit_status == 0) ? sym_res.stdout_text : null;

            var oid_res = yield runner.run (cwd, { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, opts, c);
            string? oid_str = (oid_res.exit_status == 0) ? oid_res.stdout_text : null;

            return RepoInfoParser.parse_head (sym, oid_str);
        }

        public async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            GLib.File git_dir = r.git_dir;
            return yield AsyncUtil.run_in_thread<RepoState> (() => {
                return RepoInfoParser.detect_state (git_dir);
            }, c);
        }

        public async OperationState operation_state (RepoInfo r, StatusSnapshot? status, GLib.Cancellable? c = null) throws Error {
            GLib.File git_dir = r.git_dir;
            int seq_done_count = -1;
            GLib.File seq_head_file = git_dir.get_child ("sequencer").get_child ("head");
            GLib.File seq_todo_file = git_dir.get_child ("sequencer").get_child ("todo");
            GLib.File seq_total_file = git_dir.get_child ("nogit-sequencer-total");
            if (!seq_total_file.query_exists () && seq_head_file.query_exists () && seq_todo_file.query_exists ()) {
                try {
                    string raw_head = "";
                    string? head_path = seq_head_file.get_path ();
                    if (head_path != null && GLib.FileUtils.get_contents (head_path, out raw_head)) {
                        string start_oid = raw_head.strip ();
                        if (start_oid != "") {
                            var cnt_res = yield runner.run (
                                repo_cwd (r),
                                { "rev-list", "--count", "--end-of-options", start_oid + "..HEAD" },
                                null,
                                c
                            );
                            if (cnt_res.exit_status == 0) {
                                int parsed_cnt = int.parse (cnt_res.stdout_text.strip ());
                                if (parsed_cnt >= 0) {
                                    seq_done_count = parsed_cnt;
                                }
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    // fallback to unknown total
                }
            }
            return yield AsyncUtil.run_in_thread<OperationState> (() => {
                return RepoInfoParser.detect_operation (git_dir, status, seq_done_count);
            }, c);
        }

        public async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("status");
            args.add ("--porcelain=v2");
            args.add ("-z");
            args.add ("--branch");
            if (o.show_stash) {
                args.add ("--show-stash");
            }
            switch (o.untracked) {
                case UntrackedMode.NONE:
                    args.add ("--untracked-files=no");
                    break;
                case UntrackedMode.NORMAL:
                    args.add ("--untracked-files=normal");
                    break;
                default:
                    args.add ("--untracked-files=all");
                    break;
            }
            if (o.ignored) {
                args.add ("--ignored=matching");
            }

            var res = yield runner.run (repo_cwd (r), args.to_array (), null, c);
            var stdout_bytes = res.stdout_bytes;
            return yield AsyncUtil.run_in_thread<StatusSnapshot> (() => {
                return StatusV2Parser.parse_bytes (stdout_bytes);
            }, c);
        }

        public async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (
                repo_cwd (r),
                {
                    "for-each-ref",
                    "--format=%(refname)%00%(objectname)%00%(objecttype)%00%(*objectname)%00%(upstream)%00%(upstream:track,nobracket)%00%(HEAD)%00%(symref)"
                },
                null,
                c
            );
            return RefsParser.parse_bytes (res.stdout_bytes);
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error {
            yield log_stream (r, q, sink, null, c);
        }

        public async void log_stream (
            RepoInfo r,
            LogQuery q,
            CommitSink sink,
            LogStream? stream_ctl,
            GLib.Cancellable? c = null
        ) throws Error {
            var cwd = repo_cwd (r);
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("-z");
            args.add ("--encoding=UTF-8");
            if (q.walk_reflogs) {
                args.add ("-g");
                args.add ("--format=" + LogParser.REFLOG_LOG_FORMAT);
            } else {
                args.add (q.order == LogOrder.TOPO ? "--topo-order" : "--date-order");
                args.add ("--format=" + LogParser.LOG_FORMAT);
                args.add ("--date=iso-strict");
            }

            if (q.max_count >= 0) {
                args.add ("--max-count=%d".printf (q.max_count));
            }
            if (q.skip > 0) {
                args.add ("--skip=%d".printf (q.skip));
            }
            if (q.first_parent) {
                args.add ("--first-parent");
            }
            if (q.no_walk) {
                args.add ("--no-walk=unsorted");
            }
            if (q.paths.size > 0) {
                args.add ("--parents");   // rewrite parents to the listed commits (connected graph)
            }
            if (q.follow) {
                args.add ("--follow");
            }
            if (q.author != null && q.author != "") {
                args.add ("--author=" + q.author);
            }
            if (q.grep != null && q.grep != "") {
                args.add ("--grep=" + q.grep);
            }
            if (q.since != null) {
                args.add ("--since=" + q.since.format_iso8601 ());
            }
            if (q.until != null) {
                args.add ("--until=" + q.until.format_iso8601 ());
            }

            Gee.ArrayList<string> extras = new Gee.ArrayList<string> ();
            extras.add_all (q.extra_revisions);
            if (q.include_reflog) {
                var rec = yield recyclable_commits (r, c);
                foreach (string hex in rec) {
                    if (!(hex in extras)) {
                        extras.add (hex);
                    }
                }
            }
            RunOptions? stream_opts = null;
            if (extras.size > 0) {
                var sb = new GLib.StringBuilder ();
                foreach (string rev in extras) {
                    sb.append (rev);
                    sb.append_c ('\n');
                }
                // Feed extra revisions (such as long recyclable sets) over stdin so argv cannot hit E2BIG.
                args.add ("--stdin");
                stream_opts = new RunOptions ();
                stream_opts.stdin_bytes = new GLib.Bytes (sb.str.data);
            }
            if (q.revisions.size > 0) {
                // Revisions may come from user input: never let one be parsed as an option.
                args.add ("--end-of-options");
                foreach (string rev in q.revisions) {
                    args.add (rev);
                }
            } else if (!q.no_walk && !q.walk_reflogs) {
                args.add ("--branches");
                args.add ("--remotes");
                args.add ("--tags");
                var opts = new RunOptions ();
                opts.ok_exit_codes = { 0, 1 };
                var head_chk = yield runner.run (cwd, { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, opts, c);
                if (head_chk.exit_status == 0) {
                    args.add ("--end-of-options");
                    args.add ("HEAD");
                }
            } else if (q.walk_reflogs && q.revisions.size == 0) {
                var opts = new RunOptions ();
                opts.ok_exit_codes = { 0, 1 };
                var head_chk = yield runner.run (cwd, { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, opts, c);
                if (head_chk.exit_status != 0) {
                    return;
                }
                args.add ("--end-of-options");
                args.add ("HEAD");
            }

            if (q.paths.size > 0) {
                args.add ("--");
                foreach (string p in q.paths) {
                    args.add (p);
                }
            }

            if (stream_ctl != null) {
                if (stream_opts == null) {
                    stream_opts = new RunOptions ();
                }
                stream_opts.log_stream = stream_ctl;
            }
            var adapter = new LogParser.StreamAdapter (sink, q.walk_reflogs);
            yield runner.stream (cwd, args.to_array (), 0, adapter, stream_opts, c);
            adapter.finish ();
        }

        public async bool is_ancestor_of_any (
            RepoInfo r,
            Oid commit,
            string[] tips,
            GLib.Cancellable? c = null
        ) throws Error {
            var cwd = repo_cwd (r);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128, 129 };
            if (tips.length == 0) {
                var res = yield runner.run (
                    cwd,
                    { "for-each-ref", "--count=1", "--contains=" + commit.hex },
                    opts,
                    c
                );
                if (res.exit_status == 128 || res.exit_status == 129) {
                    return false;
                }
                if (res.exit_status == 0 && res.stdout_text.strip ().length > 0) {
                    return true;
                }
                var head_chk = yield runner.run (
                    cwd,
                    { "merge-base", "--is-ancestor", commit.hex, "HEAD" },
                    opts,
                    c
                );
                return head_chk.exit_status == 0;
            }
            var res = yield runner.run (
                cwd,
                { "for-each-ref", "--format=%(refname)", "--contains=" + commit.hex },
                opts,
                c
            );
            if (res.exit_status == 128 || res.exit_status == 129) {
                return false;
            }
            if (res.exit_status == 0 && res.stdout_text.length > 0) {
                var tip_set = new Gee.HashSet<string> ();
                foreach (unowned string t in tips) {
                    tip_set.add (t);
                }
                foreach (unowned string line in res.stdout_text.split ("\n")) {
                    string rn = line.strip ();
                    if (rn != "" && tip_set.contains (rn)) {
                        return true;
                    }
                }
            }
            foreach (unowned string tip in tips) {
                if (!tip.has_prefix ("refs/")) {
                    var chk = yield runner.run (
                        cwd,
                        { "merge-base", "--is-ancestor", commit.hex, tip },
                        opts,
                        c
                    );
                    if (chk.exit_status == 0) {
                        return true;
                    }
                }
            }
            return false;
        }

        public async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var res = yield runner.run (cwd, { "rev-list", "--count", "--end-of-options", range }, null, c);
            int parsed = int.parse (res.stdout_text.strip ());
            return int.max (0, parsed);
        }

        public async CommitDetails commit_details (RepoInfo r, Oid id, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var show_res = yield runner.run (
                cwd,
                {
                    "show",
                    "-s",
                    "-z",
                    "--encoding=UTF-8",
                    "--format=" + LogParser.SHOW_FORMAT,
                    "--date=iso-strict",
                    id.hex
                },
                null,
                c
            );
            Commit commit;
            string message;
            string body;
            LogParser.parse_show_header (show_res.stdout_bytes, out commit, out message, out body);

            Oid? diff_parent = null;
            if (commit.parents.size > 0) {
                diff_parent = commit.parents.get (0);
            }
            var dt_args = new Gee.ArrayList<string> ();
            dt_args.add ("diff-tree");
            dt_args.add ("-z");
            dt_args.add ("-r");
            dt_args.add ("-M");
            dt_args.add ("--no-commit-id");
            dt_args.add ("--raw");
            dt_args.add ("--numstat");
            if (diff_parent != null) {
                dt_args.add (diff_parent.hex);
                dt_args.add (id.hex);
            } else {
                dt_args.add ("--root");
                dt_args.add (id.hex);
            }

            var dt_res = yield runner.run (cwd, dt_args.to_array (), null, c);
            var dt_bytes = dt_res.stdout_bytes;
            var changes = yield AsyncUtil.run_in_thread<Gee.List<FileChange>> (() => {
                return DiffTreeParser.parse_bytes (dt_bytes);
            }, c);
            if (commit.parents.size == 3) {
                Oid p3 = commit.parents.get (2);
                if (yield is_stash_untracked_commit (cwd, p3, c)) {
                    var untr_res = yield runner.run (
                        cwd,
                        { "diff-tree", "-z", "-r", "-M", "--no-commit-id", "--raw", "--numstat", "--root", p3.hex },
                        null,
                        c
                    );
                    var untr_changes = DiffTreeParser.parse_bytes (untr_res.stdout_bytes);
                    foreach (var uc in untr_changes) {
                        changes.add (uc);
                    }
                }
            }
            return new CommitDetails (commit, message, body, changes, diff_parent);
        }

        private async bool is_stash_untracked_commit (GLib.File cwd, Oid p3, GLib.Cancellable? c) throws Error {
            var res = yield runner.run (cwd, { "show", "-s", "--format=%P%n%s", p3.hex }, null, c);
            string[] lines = res.stdout_text.split ("\n", 2);
            string parents = lines.length > 0 ? lines[0].strip () : "";
            string subj = lines.length > 1 ? lines[1].strip () : "";
            return parents == "" && subj.has_prefix ("untracked files on ");
        }

        private async Oid? stash_untracked_parent (GLib.File cwd, Oid commit_oid, GLib.Cancellable? c) throws Error {
            var res = yield runner.run (cwd, { "show", "-s", "--format=%P", commit_oid.hex }, null, c);
            string raw = res.stdout_text.strip ();
            if (raw == "") {
                return null;
            }
            string[] parts = raw.split (" ");
            if (parts.length != 3) {
                return null;
            }
            Oid? p3 = Oid.parse (parts[2].strip ());
            if (p3 != null && yield is_stash_untracked_commit (cwd, p3, c)) {
                return p3;
            }
            return null;
        }

        private static string[] build_diff_args (DiffSpec spec, Oid? commit_override = null) throws Error {
            var args = new Gee.ArrayList<string> ();
            Oid? commit_oid = commit_override ?? spec.oid_a;
            DiffKind effective_kind = (commit_override != null) ? DiffKind.COMMIT : spec.kind;

            if (effective_kind == DiffKind.COMMIT) {
                if (commit_oid == null) {
                    throw new GitError.NOT_FOUND ("DiffSpec.oid_a is required for COMMIT diff");
                }
                // Merge commits: diff against the first parent. Plain `diff-tree -p` prints
                // nothing for a merge, `-m` prints one diff per parent, and `--first-parent` is
                // a revision-walk option diff-tree ignores; `--diff-merges` (git 2.31) is right.
                args.add ("diff-tree");
                args.add ("-p");
                args.add ("--diff-merges=first-parent");
                args.add ("--root");
                args.add ("--no-commit-id");
            } else {
                args.add ("diff");
            }

            args.add ("--no-color");
            args.add ("--no-ext-diff");
            args.add ("--no-textconv");
            args.add ("--src-prefix=a/");
            args.add ("--dst-prefix=b/");
            args.add ("--no-relative");
            args.add ("-U%d".printf (spec.context_lines));

            if (spec.find_renames) {
                args.add ("-M");
            }
            switch (spec.whitespace) {
                case DiffWhitespace.IGNORE_ALL:
                    args.add ("-w");
                    break;
                case DiffWhitespace.IGNORE_CHANGE:
                    args.add ("-b");
                    break;
                case DiffWhitespace.IGNORE_EOL:
                    args.add ("--ignore-space-at-eol");
                    break;
                default:
                    break;
            }

            switch (effective_kind) {
                case DiffKind.WORKTREE_VS_INDEX:
                    break;
                case DiffKind.INDEX_VS_HEAD:
                    args.add ("--cached");
                    break;
                case DiffKind.WORKTREE_VS_HEAD:
                    args.add ("HEAD");
                    break;
                case DiffKind.COMMIT:
                    args.add (commit_oid.hex);
                    break;
                case DiffKind.RANGE:
                    if (spec.oid_a == null || spec.oid_b == null) {
                        throw new GitError.NOT_FOUND ("DiffSpec.oid_a and oid_b are required for RANGE diff");
                    }
                    args.add (spec.oid_a.hex);
                    args.add (spec.oid_b.hex);
                    break;
            }

            if (spec.paths.size > 0) {
                args.add ("--");
                foreach (string p in spec.paths) {
                    args.add (p);
                }
            }
            return args.to_array ();
        }

        public async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var opts = new RunOptions ();
            opts.max_output_bytes = spec.max_bytes;
            opts.truncate_at_limit = true;
            var res = yield runner.run (cwd, build_diff_args (spec), opts, c);
            GLib.Bytes diff_bytes = res.stdout_bytes;
            bool truncated = res.truncated;
            var diffs = yield AsyncUtil.run_in_thread<Gee.List<FileDiff>> (() => {
                return DiffParser.parse_bytes (diff_bytes, truncated);
            }, c);
            if (spec.kind == DiffKind.COMMIT && spec.oid_a != null && !truncated) {
                Oid? p3 = yield stash_untracked_parent (cwd, spec.oid_a, c);
                if (p3 != null) {
                    var ures = yield runner.run (cwd, build_diff_args (spec, p3), opts, c);
                    GLib.Bytes ubytes = ures.stdout_bytes;
                    bool utrunc = ures.truncated;
                    var udiffs = yield AsyncUtil.run_in_thread<Gee.List<FileDiff>> (() => {
                        return DiffParser.parse_bytes (ubytes, utrunc);
                    }, c);
                    if (udiffs.size > 0) {
                        var merged = new Gee.ArrayList<FileDiff> ();
                        merged.add_all (diffs);
                        merged.add_all (udiffs);
                        return merged.read_only_view;
                    }
                }
            }
            return diffs;
        }

        public async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("blame");
            args.add ("--porcelain");
            if (q.ignore_whitespace) {
                args.add ("-w");
            }
            if (q.detect_moves) {
                args.add ("-M");
            }
            int copies = int.min (3, int.max (0, q.detect_copies));
            for (int i = 0; i < copies; i++) {
                args.add ("-C");
            }
            if (q.start_line > 0) {
                args.add ("-L");
                if (q.end_line >= q.start_line) {
                    args.add ("%d,%d".printf (q.start_line, q.end_line));
                } else {
                    args.add ("%d,".printf (q.start_line));
                }
            }
            if (q.revision != null && q.revision != "") {
                // blame mis-parses --end-of-options, so reject option-like revisions instead.
                reject_option_like (q.revision);
                args.add (q.revision);
            }
            args.add ("--");
            args.add (q.path);

            var res = yield runner.run (repo_cwd (r), args.to_array (), null, c);
            return BlameParser.parse_bytes (res.stdout_bytes);
        }

        public async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error {
            if (spec.kind == BlobKind.WORKTREE) {
                if (r.work_tree == null) {
                    throw new GitError.BARE_REPOSITORY ("Cannot read worktree file in a bare repository");
                }
                if (spec.path.length == 0) {
                    throw new GitError.NOT_FOUND ("Empty path for worktree blob read");
                }
                var file = r.work_tree.resolve_relative_path (spec.path);
                try {
                    return yield file.load_bytes_async (c, null);
                } catch (GLib.IOError.NOT_FOUND e) {
                    throw new GitError.NOT_FOUND ("Worktree file not found: %s", spec.path);
                }
            }

            string rev_spec;
            switch (spec.kind) {
                case BlobKind.INDEX:
                    rev_spec = ":0:%s".printf (spec.path);
                    break;
                case BlobKind.INDEX_STAGE:
                    rev_spec = ":%d:%s".printf (spec.stage, spec.path);
                    break;
                case BlobKind.REVISION:
                default:
                    string rev = (spec.revision != null && spec.revision != "") ? spec.revision : "HEAD";
                    rev_spec = "%s:%s".printf (rev, spec.path);
                    break;
            }
            var reader = get_batch_reader (r);
            return yield reader.read_object (rev_spec, c);
        }

        public async int64 object_size (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error {
            if (spec.kind == BlobKind.WORKTREE) {
                if (r.work_tree == null || spec.path.length == 0) {
                    return -1;
                }
                var file = r.work_tree.resolve_relative_path (spec.path);
                try {
                    var info = yield file.query_info_async (
                        GLib.FileAttribute.STANDARD_SIZE,
                        GLib.FileQueryInfoFlags.NONE,
                        GLib.Priority.DEFAULT,
                        c
                    );
                    return info.get_size ();
                } catch (GLib.Error e) {
                    return -1;
                }
            }

            string rev_spec;
            switch (spec.kind) {
                case BlobKind.INDEX:
                    rev_spec = ":0:%s".printf (spec.path);
                    break;
                case BlobKind.INDEX_STAGE:
                    rev_spec = ":%d:%s".printf (spec.stage, spec.path);
                    break;
                case BlobKind.REVISION:
                default:
                    string rev = (spec.revision != null && spec.revision != "") ? spec.revision : "HEAD";
                    rev_spec = "%s:%s".printf (rev, spec.path);
                    break;
            }
            var opts = new RunOptions ();
            opts.stdin_bytes = new GLib.Bytes ("%s\n".printf (rev_spec).data);
            var res = yield runner.run (repo_cwd (r), { "cat-file", "--batch-check=%(objectsize)" }, opts, c);
            string line = res.stdout_text.strip ();
            if (line == "" || (" missing" in line)) {
                return -1;
            }
            int64 sz = -1;
            if (int64.try_parse (line, out sz)) {
                return sz;
            }
            return -1;
        }

        public async Gee.List<SubmoduleInfo> submodules (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var list = new Gee.ArrayList<SubmoduleInfo> ();
            if (r.is_bare || r.work_tree == null) {
                return list.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return list.read_only_view;
            }
            string gitmodules_path = Path.build_filename (wt, ".gitmodules");
            if (!GLib.FileUtils.test (gitmodules_path, GLib.FileTest.EXISTS)) {
                return list.read_only_view;
            }

            // Parse .gitmodules config entries cleanly via git config.
            var cfg_opts = new RunOptions ();
            cfg_opts.ok_exit_codes = { 0, 1 };
            var cfg_res = yield runner.run (
                r.work_tree,
                { "config", "--file", ".gitmodules", "-z", "--list" },
                cfg_opts,
                c
            );
            var paths_by_name = new Gee.HashMap<string, string> ();
            var name_by_path = new Gee.HashMap<string, string> ();
            var url_by_name = new Gee.HashMap<string, string> ();
            var branch_by_name = new Gee.HashMap<string, string> ();
            var ordered_names = new Gee.ArrayList<string> ();
            if (cfg_res.exit_status == 0) {
                foreach (string rec in PathUtil.split_nul (cfg_res.stdout_bytes)) {
                    int nl = rec.index_of_char ('\n');
                    if (nl <= 0) {
                        continue;
                    }
                    string k = rec.substring (0, nl);
                    string v = rec.substring (nl + 1);
                    if (!k.has_prefix ("submodule.")) {
                        continue;
                    }
                    string tail = k.substring ("submodule.".length);
                    int dot = tail.last_index_of_char ('.');
                    if (dot <= 0) {
                        continue;
                    }
                    string name = tail.substring (0, dot);
                    string field = tail.substring (dot + 1).ascii_down ();
                    if (!ordered_names.contains (name)) {
                        ordered_names.add (name);
                    }
                    if (field == "path") {
                        paths_by_name[name] = v;
                        name_by_path[v] = name;
                    } else if (field == "url") {
                        url_by_name[name] = v;
                    } else if (field == "branch") {
                        branch_by_name[name] = v;
                    }
                }
            }
            if (ordered_names.size == 0) {
                return list.read_only_view;
            }

            // Active URL overrides in .git/config (after init/sync).
            var local_cfg = new RunOptions ();
            local_cfg.ok_exit_codes = { 0, 1 };
            var local_res = yield runner.run (
                r.work_tree,
                { "config", "--local", "-z", "--get-regexp", "^submodule\\..*\\.url$" },
                local_cfg,
                c
            );
            if (local_res.exit_status == 0) {
                foreach (string rec in PathUtil.split_nul (local_res.stdout_bytes)) {
                    int nl = rec.index_of_char ('\n');
                    if (nl <= 0) {
                        continue;
                    }
                    string k = rec.substring (0, nl);
                    string v = rec.substring (nl + 1);
                    if (k.has_prefix ("submodule.") && k.has_suffix (".url")) {
                        string name = k.substring ("submodule.".length, k.length - "submodule..url".length);
                        if (v != "") {
                            url_by_name[name] = v;
                        }
                    }
                }
            }

            // Detect sparse-checkout skip-worktree bit AND recorded stage-0 gitlink OIDs via `git ls-files -v -s -z`.
            // Format per NUL record: "<tag> <mode> <oid> <stage>\t<path>"
            var sparse_excluded = new Gee.HashSet<string> ();
            var recorded_by_path = new Gee.HashMap<string, Oid?> ();
            var ls_opts = new RunOptions ();
            ls_opts.ok_exit_codes = { 0, 1 };
            var ls_res = yield runner.run (r.work_tree, { "ls-files", "-v", "-s", "-z" }, ls_opts, c);
            if (ls_res.exit_status == 0) {
                foreach (string rec in PathUtil.split_nul (ls_res.stdout_bytes)) {
                    int tab = rec.index_of_char ('\t');
                    if (tab <= 2) {
                        continue;
                    }
                    string p = rec.substring (tab + 1);
                    if (!name_by_path.has_key (p)) {
                        continue;
                    }
                    char tag = rec[0];
                    if (tag == 'S') {
                        sparse_excluded.add (p);
                    }
                    string meta = rec.substring (2, tab - 2).strip ();
                    string[] parts = meta.split (" ");
                    if (parts.length >= 2 && parts[0] == "160000") {
                        Oid? rec_oid = Oid.parse (parts[1]);
                        if (rec_oid != null) {
                            recorded_by_path[p] = rec_oid;
                        }
                    }
                }
            }

            // Inspect `git submodule status` (gives `<prefix><head_oid> <path> (<describe>)`).
            var st_by_path = new Gee.HashMap<string, char> ();
            var status_oid_by_path = new Gee.HashMap<string, Oid?> ();
            var sm_opts = new RunOptions ();
            sm_opts.ok_exit_codes = { 0, 1, 128 };
            var sm_res = yield runner.run (r.work_tree, { "submodule", "status" }, sm_opts, c);
            if (sm_res.exit_status == 0) {
                foreach (unowned string raw in sm_res.stdout_text.split ("\n")) {
                    string line = raw.chomp ();
                    if (line.length < 2) {
                        continue;
                    }
                    char prefix = line[0];
                    string rest = line.substring (1).strip ();
                    int sp = rest.index_of_char (' ');
                    if (sp <= 0) {
                        continue;
                    }
                    string oid_hex = rest.substring (0, sp);
                    string tail = rest.substring (sp + 1);
                    string sm_path;
                    if (name_by_path.has_key (tail)) {
                        sm_path = tail;
                    } else if (tail.has_suffix (")")) {
                        int lp = tail.last_index_of (" (");
                        sm_path = (lp > 0) ? tail.substring (0, lp) : tail;
                    } else {
                        sm_path = tail;
                    }
                    st_by_path[sm_path] = prefix;
                    Oid? parsed = Oid.parse (oid_hex);
                    if (parsed != null) {
                        status_oid_by_path[sm_path] = parsed;
                    }
                }
            }

            foreach (string name in ordered_names) {
                string? sm_path = paths_by_name[name];
                if (sm_path == null || sm_path == "") {
                    continue;
                }
                string url = url_by_name[name] ?? "";
                string? branch = branch_by_name[name];
                Oid? rec_oid = recorded_by_path.has_key (sm_path)
                    ? recorded_by_path[sm_path]
                    : status_oid_by_path[sm_path];
                Oid? status_oid = status_oid_by_path[sm_path];
                if (sparse_excluded.contains (sm_path)) {
                    list.add (new SubmoduleInfo (name, sm_path, url, branch, rec_oid, null, SubmoduleState.SPARSE_EXCLUDED, false));
                    continue;
                }
                string full_dir = Path.build_filename (wt, sm_path);
                bool dir_exists = GLib.FileUtils.test (full_dir, GLib.FileTest.IS_DIR);
                bool has_embedded_git = dir_exists
                    && GLib.FileUtils.test (Path.build_filename (full_dir, ".git"), GLib.FileTest.IS_DIR);

                SubmoduleState st = SubmoduleState.SYNCED;
                char pfx = st_by_path.has_key (sm_path) ? st_by_path[sm_path] : ' ';
                Oid? head_oid = status_oid;
                if (!dir_exists) {
                    st = SubmoduleState.MISSING;
                    head_oid = null;
                } else if (pfx == 'U') {
                    st = SubmoduleState.CONFLICT;
                } else if (pfx == '-') {
                    st = SubmoduleState.UNINITIALIZED;
                    head_oid = null;
                } else if (pfx == '+') {
                    st = SubmoduleState.OUT_OF_DATE;
                }
                list.add (new SubmoduleInfo (name, sm_path, url, branch, rec_oid, head_oid, st, has_embedded_git));
            }
            return list.read_only_view;
        }

        public async string? index_entry_oid (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error {
            string mode;
            string? oid;
            yield read_index_entry_meta (runner, r, path, c, out mode, out oid);
            return oid;
        }

        internal static async void read_index_entry_meta (
            GitRunner runner,
            RepoInfo r,
            string path,
            GLib.Cancellable? c,
            out string mode,
            out string? stage0_oid
        ) throws Error {
            // Literal: a name like "[ab].txt" must not match other files. A conflicted path has
            // stages 1–3 only (stage0_oid stays null).
            var ls_res = yield runner.run (repo_cwd (r), { "--literal-pathspecs", "ls-files", "-s", "-z", "--", path }, null, c);
            mode = "100644";
            stage0_oid = null;
            foreach (string record in PathUtil.split_nul (ls_res.stdout_bytes)) {
                int tab = record.index_of_char ('\t');
                if (tab < 0 || record.substring (tab + 1) != path) {
                    continue;
                }
                string[] meta = record.substring (0, tab).split (" ");
                if (meta.length == 3 && meta[0].length == 6) {
                    mode = meta[0];
                    if (meta[2] == "0") {
                        stage0_oid = meta[1];
                        break;
                    }
                }
            }
        }

        public async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (
                repo_cwd (r),
                { "stash", "list", "-z", "--format=%gd%x00%H%x00%gs%x00%ct" },
                null,
                c
            );
            return StashParser.parse_bytes (res.stdout_bytes);
        }

        public async Gee.List<ReflogEntry> reflog (
            RepoInfo r,
            string refname,
            int max,
            GLib.Cancellable? c = null
        ) throws Error {
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("-g");
            args.add ("-z");
            args.add ("--encoding=UTF-8");
            args.add ("--format=%H%x00%gd%x00%gs%x00%cn%x00%ce%x00%ct");
            if (max > 0) {
                args.add ("--max-count=%d".printf (max));
            }
            args.add ("--end-of-options");
            args.add (refname);

            var res = yield runner.run (repo_cwd (r), args.to_array (), null, c);
            return ReflogParser.parse_bytes (res.stdout_bytes);
        }

        public async Gee.Set<string> recyclable_commits (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("--format=%H");
            args.add ("--reflog");
            // Exclude live stash tips via stdin (their index/untracked parents drop out via ancestry too).
            var stash_res = yield runner.run (cwd, { "stash", "list", "--format=%H" }, null, c);
            var stash_sb = new GLib.StringBuilder ();
            foreach (unowned string raw in stash_res.stdout_text.split ("\n")) {
                string hex = raw.strip ();
                if (hex != "") {
                    stash_sb.append_c ('^');
                    stash_sb.append (hex);
                    stash_sb.append_c ('\n');
                }
            }
            RunOptions? rec_opts = null;
            if (stash_sb.len > 0) {
                args.add ("--stdin");
                rec_opts = new RunOptions ();
                rec_opts.stdin_bytes = new GLib.Bytes (stash_sb.str.data);
            }
            args.add ("--not");
            args.add ("--branches");
            args.add ("--tags");
            args.add ("--remotes");
            var head_opts = new RunOptions ();
            head_opts.ok_exit_codes = { 0, 1 };
            var head_chk = yield runner.run (cwd, { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, head_opts, c);
            if (head_chk.exit_status == 0) {
                args.add ("HEAD");
            }

            var res = yield runner.run (cwd, args.to_array (), rec_opts, c);
            var oids = new Gee.HashSet<string> ();
            foreach (unowned string raw in res.stdout_text.split ("\n")) {
                string hex = raw.strip ();
                if (hex != "") {
                    oids.add (hex);
                }
            }
            return oids;
        }

        public async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (repo_cwd (r), { "ls-files", "-u", "-z" }, null, c);
            return ConflictParser.parse_bytes (res.stdout_bytes);
        }

        public async int conflict_marker_size (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error {
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1 };
            var res = yield runner.run (
                repo_cwd (r),
                { "check-attr", "conflict-marker-size", "--", path },
                opts,
                c
            );
            // Output: "<path>: conflict-marker-size: <value>"
            int colon = res.stdout_text.last_index_of_char (':');
            if (colon >= 0) {
                string raw = res.stdout_text.substring (colon + 1).strip ();
                int n;
                if (int.try_parse (raw, out n, null, 10) && n >= 1 && n <= 64) {
                    return n;
                }
            }
            return 7;
        }

        public async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (
                repo_cwd (r),
                { "config", "-z", "--list", "--show-origin", "--show-scope" },
                null,
                c
            );
            return ConfigParser.parse_bytes (res.stdout_bytes);
        }

        public async ConfigSnapshot global_config (GLib.Cancellable? c = null) throws Error {
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128 };
            var res = yield runner.run (
                null,
                { "config", "--global", "-z", "--list", "--show-origin", "--show-scope" },
                opts,
                c
            );
            if (res.exit_status != 0) {
                string low = res.stderr_text.down ();
                if (res.stdout_bytes.get_size () == 0 && (res.exit_status == 1 || "unable to read config file" in low || "no such file" in low || low.strip () == "")) {
                    return new ConfigSnapshot (new Gee.ArrayList<ConfigEntry> ());
                }
                throw ErrorMapper.map (res.exit_status, res.stderr_text, { "config", "--global" });
            }
            return ConfigParser.parse_bytes (res.stdout_bytes);
        }

        public async Gee.List<WorktreeInfo> worktrees (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (
                repo_cwd (r),
                { "worktree", "list", "--porcelain", "-z" },
                null,
                c
            );
            return WorktreeParser.parse_bytes (res.stdout_bytes);
        }

        public async Gee.List<Commit> line_history (
            RepoInfo r,
            string revision,
            string path,
            int start_line,
            int end_line,
            bool follow_renames = true,
            int max_count = 100,
            GLib.Cancellable? c = null
        ) throws Error {
            string rev = revision.strip ();
            if (rev == "") {
                rev = "HEAD";
            }
            reject_option_like (rev);
            if (path.strip () == "" || path.has_prefix ("-")) {
                throw new GitError.NOT_FOUND ("Invalid path '%s'", path);
            }
            int s = int.max (1, start_line);
            int e = int.max (s, end_line);
            string range_spec = "%d,%d:%s".printf (s, e, path);

            bool try_suppress_patch = (line_history_supports_s != false);
            while (true) {
                var args = new Gee.ArrayList<string> ();
                args.add ("log");
                args.add ("-L");
                args.add (range_spec);
                if (try_suppress_patch) {
                    args.add ("-s");
                }
                args.add ("-z");
                args.add ("--date=iso-strict");
                args.add ("--format=%x1e" + LogParser.LOG_FORMAT);
                if (max_count > 0) {
                    args.add ("-n");
                    args.add (max_count.to_string ());
                }
                args.add ("--end-of-options");
                args.add (rev);

                var opts = new RunOptions ();
                opts.truncate_at_limit = true;
                try {
                    var res = yield runner.run (repo_cwd (r), args.to_array (), opts, c);
                    if (try_suppress_patch && line_history_supports_s == null) {
                        line_history_supports_s = true;
                    }
                    return LogParser.parse_line_history_records (res.stdout_bytes);
                } catch (GLib.Error err) {
                    if (try_suppress_patch && err is GitError.FAILED) {
                        line_history_supports_s = false;
                        try_suppress_patch = false;
                        continue;
                    }
                    throw err;
                }
            }
        }

        public async Gee.List<CommitDetails> pickaxe (
            RepoInfo r,
            PickaxeQuery q,
            GLib.Cancellable? c = null
        ) throws Error {
            if (q.search == "") {
                return new Gee.ArrayList<CommitDetails> ();
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("-S" + q.search);
            if (q.is_regex) {
                args.add ("--pickaxe-regex");
            }
            args.add ("--name-only");
            args.add ("-z");
            args.add ("--date=iso-strict");
            args.add ("--format=%x1e" + LogParser.LOG_FORMAT);
            if (q.max_count > 0) {
                args.add ("-n");
                args.add (q.max_count.to_string ());
            }
            if (q.revision != null && q.revision.strip () != "") {
                string rev = q.revision.strip ();
                reject_option_like (rev);
                args.add ("--end-of-options");
                args.add (rev);
            }
            if (q.paths.size > 0) {
                args.add ("--");
                foreach (string p in q.paths) {
                    args.add (p);
                }
            }
            var opts = new RunOptions ();
            opts.truncate_at_limit = true;
            var res = yield runner.run (repo_cwd (r), args.to_array (), opts, c);
            return LogParser.parse_pickaxe_records (res.stdout_bytes);
        }

        public async string? read_git_file (RepoInfo r, string name, GLib.Cancellable? c = null) throws Error {
            if (name.strip () == "" || name.has_prefix ("-")) {
                return null;
            }
            var gp = yield runner.run (
                repo_cwd (r),
                { "rev-parse", "--path-format=absolute", "--git-path", name },
                null,
                c
            );
            string abs = gp.stdout_text.strip ();
            if (abs == "") {
                return null;
            }
            var f = GLib.File.new_for_path (abs);
            try {
                uint8[] contents;
                yield f.load_contents_async (c, out contents, null);
                if (contents.length == 0) {
                    return "";
                }
                return ((string) contents).make_valid ((ssize_t) contents.length);
            } catch (GLib.IOError.NOT_FOUND e) {
                return null;
            }
        }
    }
}
