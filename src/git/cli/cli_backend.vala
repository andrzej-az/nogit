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
            GLib.File? superproject = null;
            if (lines[2].strip () == "false") {
                // One call: the top level, then (only for a submodule) its parent's work tree.
                var wt_res = yield runner.run (
                    target_dir,
                    { "rev-parse", "--path-format=absolute", "--show-toplevel", "--show-superproject-working-tree" },
                    null,
                    c
                );
                string[] wt_lines = ParserUtil.split_lines_preserve_cr (wt_res.stdout_text.strip ());
                work_tree = GLib.File.new_for_path (wt_lines[0].strip ());
                if (wt_lines.length > 1 && wt_lines[1].strip () != "") {
                    superproject = GLib.File.new_for_path (wt_lines[1].strip ());
                }
            }
            var info = RepoInfoParser.parse (res.stdout_text, work_tree);
            info.superproject = superproject;
            return info;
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
            var sel = (q.revisions.size == 0 && !q.no_walk && !q.walk_reflogs) ? q.selection : null;
            bool sel_head = false;
            if (sel != null) {
                extras.add_all (sel.tips);
                if (sel.head) {
                    var hopts = new RunOptions ();
                    hopts.ok_exit_codes = { 0, 1 };
                    var hchk = yield runner.run (cwd, { "rev-parse", "-q", "--verify", "HEAD^{commit}" }, hopts, c);
                    sel_head = (hchk.exit_status == 0);
                }
            }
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
            if (sel != null) {
                if (!sel_head && !sel.branches && !sel.tags && sel.remotes.size == 0 && extras.size == 0) {
                    return;   // nothing selected: git log would fall back to HEAD
                }
                if (sel.branches) {
                    args.add ("--branches");
                }
                foreach (string remote in sel.remotes) {
                    args.add ("--remotes=" + remote);
                }
                if (sel.tags) {
                    args.add ("--tags");
                }
                if (sel_head) {
                    args.add ("--end-of-options");
                    args.add ("HEAD");
                }
            } else if (q.revisions.size > 0) {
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
            var tip_list = new Gee.ArrayList<string> ();
            foreach (unowned string t in tips) {
                if (t != null && t != "") {
                    tip_list.add (t);
                }
            }
            var cwd = repo_cwd (r);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128, 129 };
            if (tip_list.size == 0) {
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
                tip_set.add_all (tip_list);
                foreach (unowned string line in res.stdout_text.split ("\n")) {
                    string rn = line.strip ();
                    if (rn != "" && tip_set.contains (rn)) {
                        return true;
                    }
                }
            }
            foreach (string tip in tip_list) {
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

        public async Gee.List<string> refs_containing (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws Error {
            var res = yield runner.run (
                repo_cwd (r),
                { "for-each-ref", "--format=%(refname)", "--contains=" + commit.hex, "refs/heads/", "refs/remotes/" },
                null,
                c
            );
            var names = new Gee.ArrayList<string> ();
            foreach (unowned string line in res.stdout_text.split ("\n")) {
                string rn = line.strip ();
                if (rn != "") {
                    names.add (rn);
                }
            }
            return names;
        }

        public async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws Error {
            var cwd = repo_cwd (r);
            var res = yield runner.run (cwd, { "rev-list", "--count", "--end-of-options", range }, null, c);
            int parsed = int.parse (res.stdout_text.strip ());
            return int.max (0, parsed);
        }

        public async int count_unpushed (RepoInfo r, string branch, GLib.Cancellable? c = null) throws Error {
            string b = branch.strip ();
            if (b == "" || b.has_prefix ("-")) {
                throw new GitError.FAILED ("Invalid branch name '%s'.", branch);
            }
            var res = yield runner.run (repo_cwd (r), { "rev-list", "--count", "refs/heads/" + b, "--not", "--remotes" }, null, c);
            return int.max (0, int.parse (res.stdout_text.strip ()));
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

        private class GitmodulesMap : GLib.Object {
            public Gee.ArrayList<string> ordered_names = new Gee.ArrayList<string> ();
            public Gee.HashMap<string, string> path_by_name = new Gee.HashMap<string, string> ();
            public Gee.HashMap<string, string> name_by_path = new Gee.HashMap<string, string> ();
            public Gee.HashMap<string, string> url_by_name = new Gee.HashMap<string, string> ();
            public Gee.HashMap<string, string> active_url_by_name = new Gee.HashMap<string, string> ();
            public Gee.HashMap<string, string> branch_by_name = new Gee.HashMap<string, string> ();
        }

        private async GitmodulesMap? read_gitmodules_meta (
            GLib.File repo_dir,
            bool fallback_head_blob,
            GLib.Cancellable? c
        ) throws Error {
            string? dir_path = repo_dir.get_path ();
            if (dir_path == null) {
                return null;
            }
            string gm_file = Path.build_filename (dir_path, ".gitmodules");
            bool has_disk = GLib.FileUtils.test (gm_file, GLib.FileTest.EXISTS);
            if (!has_disk && !fallback_head_blob) {
                return null;
            }
            string[] argv = has_disk
                ? new string[] { "config", "--file", ".gitmodules", "-z", "--list" }
                : new string[] { "config", "--blob", "HEAD:.gitmodules", "-z", "--list" };
            var cfg_opts = new RunOptions ();
            cfg_opts.ok_exit_codes = has_disk ? new int[] { 0, 1 } : new int[] { 0, 1, 128 };
            var cfg_res = yield runner.run (repo_dir, argv, cfg_opts, c);
            if (cfg_res.exit_status != 0) {
                return null;
            }
            var map = new GitmodulesMap ();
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
                if (!map.ordered_names.contains (name)) {
                    map.ordered_names.add (name);
                }
                if (field == "path") {
                    map.path_by_name[name] = v;
                    map.name_by_path[v] = name;
                } else if (field == "url") {
                    map.url_by_name[name] = v;
                } else if (field == "branch") {
                    map.branch_by_name[name] = v;
                }
            }
            if (map.ordered_names.size == 0) {
                return null;
            }

            var local_opts = new RunOptions ();
            local_opts.ok_exit_codes = { 0, 1 };
            var local_res = yield runner.run (
                repo_dir,
                { "config", "--local", "-z", "--get-regexp", "^submodule\\..*\\.url$" },
                local_opts,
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
                            map.active_url_by_name[name] = v;
                        }
                    }
                }
            }
            return map;
        }

        private class IndexGitlinks : GLib.Object {
            public Gee.HashSet<string> sparse_excluded = new Gee.HashSet<string> ();
            public Gee.HashMap<string, Oid?> recorded_by_path = new Gee.HashMap<string, Oid?> ();
        }

        private async IndexGitlinks read_index_gitlinks (
            GLib.File repo_dir,
            Gee.Set<string> known_paths,
            GLib.Cancellable? c
        ) throws Error {
            var res_obj = new IndexGitlinks ();
            var ls_opts = new RunOptions ();
            ls_opts.ok_exit_codes = { 0, 1 };
            var ls_res = yield runner.run (repo_dir, { "ls-files", "-v", "-s", "-z" }, ls_opts, c);
            if (ls_res.exit_status != 0) {
                return res_obj;
            }
            var stage_by_path = new Gee.HashMap<string, int> ();
            foreach (string rec in PathUtil.split_nul (ls_res.stdout_bytes)) {
                int tab = rec.index_of_char ('\t');
                if (tab <= 2) {
                    continue;
                }
                string p = rec.substring (tab + 1);
                if (!known_paths.contains (p)) {
                    continue;
                }
                if (rec[0] == 'S') {
                    res_obj.sparse_excluded.add (p);
                }
                string meta = rec.substring (2, tab - 2).strip ();
                string[] parts = meta.split (" ");
                if (parts.length >= 2 && parts[0] == "160000") {
                    Oid? rec_oid = Oid.parse (parts[1]);
                    int stage = (parts.length >= 3) ? int.parse (parts[2]) : 0;
                    if (rec_oid != null) {
                        int prev_stage = stage_by_path.has_key (p) ? stage_by_path[p] : -1;
                        // Prefer normal stage 0, then stage 2 (ours), then stage 1 (base), never stage 3 over stage 2.
                        bool prefer = (prev_stage < 0)
                            || (stage == 0)
                            || (stage == 2 && prev_stage != 0)
                            || (stage == 1 && prev_stage != 0 && prev_stage != 2);
                        if (prefer) {
                            res_obj.recorded_by_path[p] = rec_oid;
                            stage_by_path[p] = stage;
                        }
                    }
                }
            }
            return res_obj;
        }

        private static string? resolve_git_dir_of (string sub_dir, out bool has_embedded_git) {
            string dot_git = Path.build_filename (sub_dir, ".git");
            if (GLib.FileUtils.test (dot_git, GLib.FileTest.IS_DIR)) {
                has_embedded_git = true;
                return dot_git;
            }
            has_embedded_git = false;
            if (!GLib.FileUtils.test (dot_git, GLib.FileTest.IS_REGULAR)) {
                return null;
            }
            try {
                string contents;
                GLib.FileUtils.get_contents (dot_git, out contents);
                string first = contents.split ("\n")[0].strip ();
                if (first.has_prefix ("gitdir:")) {
                    string rel = first.substring ("gitdir:".length).strip ();
                    if (rel == "") {
                        return null;
                    }
                    if (Path.is_absolute (rel)) {
                        return rel;
                    }
                    return GLib.File.new_for_path (sub_dir).resolve_relative_path (rel).get_path ();
                }
            } catch (GLib.FileError e) {
                // ignore unreadable pointer file
            }
            return null;
        }

        private static void read_head_file_info (string git_dir, out string? on_branch, out Oid? head_oid) {
            on_branch = null;
            head_oid = null;
            string head_file = Path.build_filename (git_dir, "HEAD");
            if (!GLib.FileUtils.test (head_file, GLib.FileTest.EXISTS)) {
                return;
            }
            try {
                string contents;
                GLib.FileUtils.get_contents (head_file, out contents);
                string line = contents.split ("\n")[0].strip ();
                if (line.has_prefix ("ref: refs/heads/")) {
                    on_branch = line.substring ("ref: refs/heads/".length);
                } else {
                    head_oid = Oid.parse (line);
                }
            } catch (GLib.FileError e) {
                // ignore
            }
        }

        private async string resolve_detached_label (string sub_dir, Oid head_oid, GLib.Cancellable? c) {
            string short_id = head_oid.short_hex ();
            var sub_file = GLib.File.new_for_path (sub_dir);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128 };
            try {
                var res = yield runner.run (
                    sub_file,
                    { "for-each-ref", "--points-at", head_oid.hex, "--format=%(refname)%09%(symref)" },
                    opts,
                    c
                );
                if (res.exit_status == 0) {
                    string? tag_match = null;
                    string? remote_match = null;
                    foreach (unowned string raw in res.stdout_text.split ("\n")) {
                        string line = raw.chomp ();
                        if (line == "") {
                            continue;
                        }
                        int tab = line.index_of_char ('\t');
                        string rname = (tab >= 0) ? line.substring (0, tab).strip () : line.strip ();
                        string symref = (tab >= 0) ? line.substring (tab + 1).strip () : "";
                        if (rname == "" || symref != "") {
                            continue;
                        }
                        if (rname.has_prefix ("refs/tags/")) {
                            tag_match = rname.substring ("refs/tags/".length);
                            break;
                        } else if (remote_match == null && rname.has_prefix ("refs/remotes/") && !rname.has_suffix ("/HEAD")) {
                            remote_match = rname.substring ("refs/remotes/".length);
                        }
                    }
                    if (tag_match != null && tag_match != "") {
                        return tag_match;
                    }
                    if (remote_match != null && remote_match != "") {
                        return remote_match;
                    }
                }
                var dres = yield runner.run (
                    sub_file,
                    { "describe", "--all", "--always" },
                    opts,
                    c
                );
                if (dres.exit_status == 0) {
                    string desc = dres.stdout_text.strip ();
                    if (desc.has_prefix ("heads/")) {
                        desc = desc.substring ("heads/".length);
                    } else if (desc.has_prefix ("tags/")) {
                        desc = desc.substring ("tags/".length);
                    } else if (desc.has_prefix ("remotes/")) {
                        desc = desc.substring ("remotes/".length);
                    }
                    if (desc != "" && !desc.has_prefix (short_id) && !head_oid.hex.has_prefix (desc)) {
                        return "%s: %s".printf (short_id, desc);
                    }
                }
            } catch (GLib.Error e) {
                // fallback to short_id
            }
            return short_id;
        }

        private class DetachedLabelJob : GLib.Object {
            public SubmoduleInfo info;
            public string sub_dir;
            public Oid head_oid;

            public DetachedLabelJob (SubmoduleInfo info, string sub_dir, Oid head_oid) {
                this.info = info;
                this.sub_dir = sub_dir;
                this.head_oid = head_oid;
            }
        }

        private async void populate_submodules_tree_level (
            string wt_root,
            GLib.File level_dir,
            string prefix,
            Gee.HashMap<string, SubmoduleStatusEntry> sm_status_by_path,
            Gee.HashMap<string, SubmoduleInfo> by_full_path,
            Gee.List<SubmoduleInfo> ordered_flat,
            Gee.List<DetachedLabelJob> detached_jobs,
            GLib.Cancellable? c
        ) throws Error {
            var meta = yield read_gitmodules_meta (level_dir, prefix == "", c);
            if (meta == null) {
                return;
            }
            var gitlinks = yield read_index_gitlinks (level_dir, meta.name_by_path.keys, c);
            var sparse_excluded = gitlinks.sparse_excluded;
            var recorded_by_path = gitlinks.recorded_by_path;

            var sub_dirs_to_recurse = new Gee.ArrayList<string> ();
            foreach (string name in meta.ordered_names) {
                string? rel_path = meta.path_by_name[name];
                if (rel_path == null || rel_path == "") {
                    continue;
                }
                string full_rel_path = (prefix == "") ? rel_path : "%s/%s".printf (prefix, rel_path);
                string url = meta.url_by_name[name] ?? "";
                string active_url = meta.active_url_by_name.has_key (name) ? meta.active_url_by_name[name] : url;
                string? branch = meta.branch_by_name[name];

                var st_entry = sm_status_by_path[full_rel_path];
                Oid? rec_oid = recorded_by_path.has_key (rel_path)
                    ? recorded_by_path[rel_path]
                    : ((st_entry != null) ? (Oid?) st_entry.oid : null);
                Oid? status_oid = (st_entry != null) ? (Oid?) st_entry.oid : null;

                if (sparse_excluded.contains (rel_path)) {
                    var s_info = new SubmoduleInfo (name, full_rel_path, url, branch, rec_oid, null, SubmoduleState.SPARSE_EXCLUDED, false);
                    s_info.active_url = active_url;
                    s_info.parent_key = prefix;
                    by_full_path[full_rel_path] = s_info;
                    ordered_flat.add (s_info);
                    continue;
                }

                string full_dir = Path.build_filename (wt_root, full_rel_path);
                bool dir_exists = GLib.FileUtils.test (full_dir, GLib.FileTest.IS_DIR);
                bool has_embedded_git = false;
                string? sub_git_dir = dir_exists ? resolve_git_dir_of (full_dir, out has_embedded_git) : null;

                SubmoduleState st = SubmoduleState.SYNCED;
                char pfx = (st_entry != null) ? st_entry.prefix : ' ';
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

                string? on_branch = null;
                Oid? file_head_oid = null;
                if (sub_git_dir != null && st != SubmoduleState.UNINITIALIZED && st != SubmoduleState.MISSING) {
                    read_head_file_info (sub_git_dir, out on_branch, out file_head_oid);
                    if (head_oid == null && file_head_oid != null) {
                        head_oid = file_head_oid;
                    }
                }

                var info = new SubmoduleInfo (name, full_rel_path, url, branch, rec_oid, head_oid, st, has_embedded_git);
                info.active_url = active_url;
                info.parent_key = prefix;
                info.on_branch = on_branch;
                info.describe_label = (st_entry != null) ? st_entry.describe_label : null;
                if (st == SubmoduleState.MISSING) {
                    info.head_label = "missing";
                } else if (st == SubmoduleState.UNINITIALIZED) {
                    info.head_label = "not initialised";
                } else if (on_branch != null && on_branch != "") {
                    info.head_label = on_branch;
                } else if (st == SubmoduleState.CONFLICT && head_oid == null) {
                    info.head_label = "conflict";
                } else if (head_oid != null && !((Oid) head_oid).is_null ()) {
                    detached_jobs.add (new DetachedLabelJob (info, full_dir, (Oid) head_oid));
                }

                by_full_path[full_rel_path] = info;
                ordered_flat.add (info);

                if (sub_git_dir != null && st != SubmoduleState.UNINITIALIZED && st != SubmoduleState.MISSING) {
                    if (GLib.FileUtils.test (Path.build_filename (full_dir, ".gitmodules"), GLib.FileTest.EXISTS)) {
                        sub_dirs_to_recurse.add (full_rel_path);
                    }
                }
            }

            foreach (string child_prefix in sub_dirs_to_recurse) {
                var child_dir = GLib.File.new_for_path (Path.build_filename (wt_root, child_prefix));
                yield populate_submodules_tree_level (
                    wt_root,
                    child_dir,
                    child_prefix,
                    sm_status_by_path,
                    by_full_path,
                    ordered_flat,
                    detached_jobs,
                    c
                );
            }
        }

        public int submodule_read_count { get; private set; default = 0; }

        public async Gee.List<SubmoduleInfo> submodules (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            submodule_read_count++;
            var list = new Gee.ArrayList<SubmoduleInfo> ();
            if (r.is_bare || r.work_tree == null) {
                return list.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return list.read_only_view;
            }

            var root_meta = yield read_gitmodules_meta (r.work_tree, true, c);
            if (root_meta == null) {
                return list.read_only_view;
            }

            // `git submodule status --recursive` returns top-level + nested submodule lines.
            var sm_opts = new RunOptions ();
            sm_opts.ok_exit_codes = { 0, 1, 128 };
            var sm_res = yield runner.run (r.work_tree, { "submodule", "status", "--recursive" }, sm_opts, c);
            var sm_status_by_path = new Gee.HashMap<string, SubmoduleStatusEntry> ();
            if (sm_res.exit_status == 0) {
                var parsed_entries = SubmoduleStatusParser.parse_text (sm_res.stdout_text, root_meta.name_by_path.keys);
                foreach (var entry in parsed_entries) {
                    sm_status_by_path[entry.path] = entry;
                }
            }

            var by_full_path = new Gee.HashMap<string, SubmoduleInfo> ();
            var ordered_flat = new Gee.ArrayList<SubmoduleInfo> ();
            var detached_jobs = new Gee.ArrayList<DetachedLabelJob> ();
            yield populate_submodules_tree_level (
                wt,
                r.work_tree,
                "",
                sm_status_by_path,
                by_full_path,
                ordered_flat,
                detached_jobs,
                c
            );

            // Attach top-level porcelain v2 flags (SCMU) cleanly without scanning non-submodule paths.
            var top_paths = new Gee.ArrayList<string> ();
            foreach (var s in ordered_flat) {
                if (s.parent_key == "" && s.state != SubmoduleState.SPARSE_EXCLUDED && s.state != SubmoduleState.MISSING) {
                    top_paths.add (s.path);
                }
            }
            if (top_paths.size > 0) {
                var st_args = new Gee.ArrayList<string> ();
                st_args.add ("status");
                st_args.add ("--porcelain=v2");
                st_args.add ("-z");
                st_args.add ("--");
                foreach (string tp in top_paths) {
                    st_args.add (tp);
                }
                var st_opts = new RunOptions ();
                st_opts.ok_exit_codes = { 0, 1, 128 };
                try {
                    var st_res = yield runner.run (r.work_tree, st_args.to_array (), st_opts, c);
                    if (st_res.exit_status == 0) {
                        var snap = StatusV2Parser.parse_bytes (st_res.stdout_bytes);
                        foreach (var e in snap.entries) {
                            var sm = by_full_path[e.path];
                            if (sm != null && e.is_submodule && e.submodule_flags != null) {
                                sm.flags = e.submodule_flags;
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    // best-effort flags merge
                }
            }

            // Resolve detached labels concurrently, capped at 4 subprocesses in flight.
            if (detached_jobs.size > 0) {
                int idx = 0;
                int workers = int.min (4, detached_jobs.size);
                int remaining = workers;
                GLib.SourceFunc? resume = null;
                for (int w = 0; w < workers; w++) {
                    run_detached_worker.begin (detached_jobs, () => idx < detached_jobs.size ? detached_jobs.get (idx++) : null, c, () => {
                        remaining--;
                        if (remaining == 0 && resume != null) {
                            var fn = (owned) resume;
                            resume = null;
                            fn ();
                        }
                    });
                }
                if (remaining > 0) {
                    resume = submodules.callback;
                    yield;
                }
            }

            // Build top-level list with nested submodules linked via `children`.
            foreach (var sm in ordered_flat) {
                if (sm.parent_key != "" && by_full_path.has_key (sm.parent_key)) {
                    by_full_path[sm.parent_key].children.add (sm);
                } else {
                    list.add (sm);
                }
            }
            return list.read_only_view;
        }

        private delegate DetachedLabelJob? NextDetachedJob ();
        private delegate void WorkerDone ();

        private async void run_detached_worker (
            Gee.List<DetachedLabelJob> _jobs,
            NextDetachedJob next_fn,
            GLib.Cancellable? c,
            WorkerDone on_done
        ) {
            DetachedLabelJob? job;
            while ((job = next_fn ()) != null) {
                if (c != null && c.is_cancelled ()) {
                    break;
                }
                job.info.head_label = yield resolve_detached_label (job.sub_dir, job.head_oid, c);
            }
            on_done ();
        }

        public async Gee.HashMap<string, SubmoduleFlags> submodule_child_flags (
            RepoInfo r,
            string parent_sub_path,
            GLib.Cancellable? c = null
        ) throws Error {
            var map = new Gee.HashMap<string, SubmoduleFlags> ();
            if (r.is_bare || r.work_tree == null || parent_sub_path == "") {
                return map;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return map;
            }
            string sub_dir = Path.build_filename (wt, parent_sub_path);
            if (!GLib.FileUtils.test (sub_dir, GLib.FileTest.IS_DIR)) {
                return map;
            }
            var sub_file = GLib.File.new_for_path (sub_dir);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128 };
            var res = yield runner.run (
                sub_file,
                { "status", "--porcelain=v2", "-z", "--ignore-submodules=none" },
                opts,
                c
            );
            if (res.exit_status != 0) {
                return map;
            }
            try {
                var snap = StatusV2Parser.parse_bytes (res.stdout_bytes);
                foreach (var e in snap.entries) {
                    if (e.is_submodule && e.submodule_flags != null) {
                        string full_child = "%s/%s".printf (parent_sub_path, e.path);
                        map[full_child] = e.submodule_flags;
                    }
                }
            } catch (GitError e) {
                // ignore parse fallback
            }
            return map;
        }

        public async Gee.List<SubmoduleRisk> inspect_submodule_risks (
            RepoInfo r,
            string[]? paths = null,
            GLib.Cancellable? c = null
        ) throws Error {
            // Capture unowned array parameter before the first `yield`.
            var requested_paths = new Gee.ArrayList<string> ();
            var filter = new Gee.HashSet<string> ();
            if (paths != null && paths.length > 0) {
                foreach (string p in paths) {
                    if (p != null && p != "") {
                        requested_paths.add (p);
                        filter.add (p);
                    }
                }
            }

            var risks = new Gee.ArrayList<SubmoduleRisk> ();
            if (r.is_bare || r.work_tree == null) {
                return risks.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return risks.read_only_view;
            }

            var target_paths = new Gee.ArrayList<string> ();
            var name_by_path = new Gee.HashMap<string, string> ();
            var all_subs = yield submodules (r, c);
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            foreach (var sm in all_subs) {
                sm.collect_recursive (flat);
            }
            foreach (var sm in flat) {
                if (sm.state == SubmoduleState.UNINITIALIZED
                    || sm.state == SubmoduleState.MISSING
                    || sm.state == SubmoduleState.SPARSE_EXCLUDED) {
                    continue;
                }
                name_by_path[sm.path] = sm.name;
                if (filter.size == 0 || filter.contains (sm.path)) {
                    target_paths.add (sm.path);
                }
            }
            // Fallback for synthetic paths passed directly before submodules list refreshed:
            foreach (string p in requested_paths) {
                if (!target_paths.contains (p) && GLib.FileUtils.test (Path.build_filename (wt, p, ".git"), GLib.FileTest.EXISTS)) {
                    target_paths.add (p);
                }
            }

            foreach (string sm_path in target_paths) {
                string sub_dir = Path.build_filename (wt, sm_path);
                bool dummy_emb;
                string? git_dir = resolve_git_dir_of (sub_dir, out dummy_emb);
                if (git_dir == null) {
                    continue;
                }
                var sub_file = GLib.File.new_for_path (sub_dir);

                uint modified_count = 0;
                uint untracked_count = 0;
                var st_opts = new RunOptions ();
                st_opts.ok_exit_codes = { 0, 1, 128 };
                var st_res = yield runner.run (sub_file, { "status", "--porcelain=v2", "-z" }, st_opts, c);
                if (st_res.exit_status == 0) {
                    try {
                        var snap = StatusV2Parser.parse_bytes (st_res.stdout_bytes);
                        foreach (var e in snap.entries) {
                            if (e.worktree_status == FileStatus.IGNORED) {
                                continue;
                            }
                            if (e.worktree_status == FileStatus.UNTRACKED) {
                                untracked_count++;
                            } else {
                                modified_count++;
                            }
                        }
                    } catch (GitError e) {
                        // ignore parse error
                    }
                }

                uint detached_count = 0;
                var detached_list = new Gee.ArrayList<string> ();
                string? on_branch;
                Oid? head_oid;
                read_head_file_info (git_dir, out on_branch, out head_oid);
                if (on_branch == null) {
                    var cnt_opts = new RunOptions ();
                    cnt_opts.ok_exit_codes = { 0, 1, 128 };
                    var cnt_res = yield runner.run (
                        sub_file,
                        { "rev-list", "--count", "HEAD", "--not", "--branches", "--tags", "--remotes" },
                        cnt_opts,
                        c
                    );
                    if (cnt_res.exit_status == 0) {
                        uint64 parsed_cnt = 0;
                        if (uint64.try_parse (cnt_res.stdout_text.strip (), out parsed_cnt)) {
                            detached_count = (uint) parsed_cnt;
                        }
                    }
                    if (detached_count > 0) {
                        var log_res = yield runner.run (
                            sub_file,
                            { "log", "--format=%h %s", "-n", "20", "HEAD", "--not", "--branches", "--tags", "--remotes" },
                            cnt_opts,
                            c
                        );
                        if (log_res.exit_status == 0) {
                            foreach (unowned string raw in log_res.stdout_text.split ("\n")) {
                                string l = raw.chomp ().strip ();
                                if (l != "") {
                                    detached_list.add (l);
                                }
                            }
                        }
                    }
                }

                if (modified_count > 0 || untracked_count > 0 || detached_count > 0) {
                    string sm_name = name_by_path.has_key (sm_path) ? name_by_path[sm_path] : sm_path;
                    risks.add (new SubmoduleRisk (
                        sm_name,
                        sm_path,
                        sub_dir,
                        modified_count,
                        untracked_count,
                        detached_count,
                        detached_list
                    ));
                }
            }
            return risks.read_only_view;
        }

        public async Gee.List<Commit> submodule_commit_log (
            RepoInfo r,
            string sub_path,
            Oid? from_oid,
            Oid? to_oid,
            int max_count = 101,
            GLib.Cancellable? c = null
        ) throws Error {
            var empty = new Gee.ArrayList<Commit> ();
            if (r.is_bare || r.work_tree == null || to_oid == null) {
                return empty.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return empty.read_only_view;
            }
            string sub_dir = Path.build_filename (wt, sub_path);
            bool dummy;
            if (resolve_git_dir_of (sub_dir, out dummy) == null) {
                return empty.read_only_view;
            }
            string range = (from_oid != null && !((Oid) from_oid).is_null ())
                ? "%s..%s".printf (((Oid) from_oid).hex, ((Oid) to_oid).hex)
                : ((Oid) to_oid).hex;
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("-z");
            args.add ("--encoding=UTF-8");
            args.add ("--format=" + LogParser.LOG_FORMAT);
            args.add ("--date=iso-strict");
            if (max_count > 0) {
                args.add ("--max-count=%d".printf (max_count));
            }
            args.add (range);
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 128 };
            var res = yield runner.run (GLib.File.new_for_path (sub_dir), args.to_array (), opts, c);
            if (res.exit_status != 0) {
                return empty.read_only_view;
            }
            try {
                return LogParser.parse_bytes (res.stdout_bytes);
            } catch (GitError e) {
                return empty.read_only_view;
            }
        }

        public async Gee.List<Commit> submodule_recent_commits (
            RepoInfo r,
            string sub_path,
            int max_count = 50,
            GLib.Cancellable? c = null
        ) throws Error {
            var empty = new Gee.ArrayList<Commit> ();
            if (r.is_bare || r.work_tree == null) {
                return empty.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return empty.read_only_view;
            }
            string sub_dir = Path.build_filename (wt, sub_path);
            bool dummy;
            if (resolve_git_dir_of (sub_dir, out dummy) == null) {
                return empty.read_only_view;
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("log");
            args.add ("--all");
            args.add ("-z");
            args.add ("--encoding=UTF-8");
            args.add ("--format=" + LogParser.LOG_FORMAT);
            args.add ("--date=iso-strict");
            if (max_count > 0) {
                args.add ("--max-count=%d".printf (max_count));
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 128 };
            var res = yield runner.run (GLib.File.new_for_path (sub_dir), args.to_array (), opts, c);
            if (res.exit_status != 0) {
                return empty.read_only_view;
            }
            try {
                return LogParser.parse_bytes (res.stdout_bytes);
            } catch (GitError e) {
                return empty.read_only_view;
            }
        }

        public async Gee.List<string> unpushed_submodule_pointers (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws Error {
            var warnings = new Gee.ArrayList<string> ();
            if (r.is_bare || r.work_tree == null) {
                return warnings.read_only_view;
            }
            string? wt = r.work_tree.get_path ();
            if (wt == null) {
                return warnings.read_only_view;
            }
            var top = yield submodules (r, c);
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            foreach (var sm in top) {
                sm.collect_recursive (flat);
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128, 129 };
            foreach (var sm in flat) {
                if (c != null && c.is_cancelled ()) {
                    break;
                }
                if (sm.state == SubmoduleState.UNINITIALIZED || sm.state == SubmoduleState.MISSING
                    || sm.recorded_oid == null) {
                    continue;
                }
                string sub_dir = Path.build_filename (wt, sm.path);
                bool dummy;
                if (resolve_git_dir_of (sub_dir, out dummy) == null) {
                    continue;
                }
                var sub_file = GLib.File.new_for_path (sub_dir);
                var rres = yield runner.run (
                    sub_file,
                    { "for-each-ref", "--count=1", "--format=%(refname)", "refs/remotes/" },
                    opts,
                    c
                );
                if (rres.exit_status != 0 || rres.stdout_text.strip () == "") {
                    continue;
                }
                var bres = yield runner.run (
                    sub_file,
                    { "branch", "-r", "--contains", ((Oid) sm.recorded_oid).hex },
                    opts,
                    c
                );
                if (bres.exit_status == 0 && bres.stdout_text.strip () == "") {
                    warnings.add ("%s (%s)".printf (sm.path, ((Oid) sm.recorded_oid).short_hex ()));
                }
            }
            return warnings.read_only_view;
        }

        public async Gee.List<string> submodule_unpushed_branches (
            RepoInfo r,
            string modules_dir_path,
            GLib.Cancellable? c = null
        ) throws Error {
            var unpushed = new Gee.ArrayList<string> ();
            string? common_path = r.common_dir.get_path ();
            if (common_path == null || modules_dir_path.strip () == "") {
                return unpushed.read_only_view;
            }
            string canon_root = PathUtil.canonical_path (Path.build_filename (common_path, "modules"));
            string canon_target = PathUtil.canonical_path (modules_dir_path);
            if (!PathUtil.is_strictly_inside (canon_root, canon_target)
                || !GLib.FileUtils.test (canon_target, GLib.FileTest.IS_DIR)) {
                return unpushed.read_only_view;
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128 };
            var refs_res = yield runner.run (
                r.common_dir,
                { "--git-dir", canon_target, "for-each-ref", "--format=%(refname:short)", "refs/heads/" },
                opts,
                c
            );
            if (refs_res.exit_status != 0) {
                return unpushed.read_only_view;
            }
            foreach (unowned string raw in refs_res.stdout_text.split ("\n")) {
                string br = raw.chomp ().strip ();
                if (br == "") {
                    continue;
                }
                if (c != null && c.is_cancelled ()) {
                    break;
                }
                var cnt_res = yield runner.run (
                    r.common_dir,
                    { "--git-dir", canon_target, "rev-list", "--count", br, "--not", "--remotes" },
                    opts,
                    c
                );
                if (cnt_res.exit_status == 0) {
                    int cnt = 0;
                    if (int.try_parse (cnt_res.stdout_text.strip (), out cnt) && cnt > 0) {
                        unpushed.add ("%s (%d)".printf (br, cnt));
                    }
                }
            }
            return unpushed.read_only_view;
        }

        public async bool is_path_ignored (
            RepoInfo r,
            string path,
            GLib.Cancellable? c = null
        ) throws Error {
            string p = path.strip ();
            if (p == "" || r.is_bare || r.work_tree == null) {
                return false;
            }
            var opts = new RunOptions ();
            opts.ok_exit_codes = { 0, 1, 128 };
            var res = yield runner.run (r.work_tree, { "check-ignore", "-q", "--no-index", "--", p }, opts, c);
            return res.exit_status == 0;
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
            return WorktreeParser.parse_bytes (res.stdout_bytes, WorktreeParser.admin_ids_from (r.common_dir));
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
