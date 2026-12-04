using NoGit.Core;
using NoGit.Git;

namespace NoGit.Fixtures {

    /**
     * Mutable in-memory repository state used by {@link FakeGitBackend} for each opened repository.
     */
    public class FakeRepoState : GLib.Object {
        public RepoInfo info { get; private set; }
        public HeadInfo head { get; set; }
        public RepoState state { get; set; }
        public StatusSnapshot status { get; set; }
        public Gee.ArrayList<Ref> refs { get; private set; }
        public Gee.ArrayList<Commit> commits { get; private set; }
        public Gee.HashMap<string, CommitDetails> details_by_oid { get; private set; }
        public Gee.ArrayList<FileDiff> sample_diffs { get; private set; }
        public Gee.ArrayList<StashEntry> stashes { get; private set; }
        public Gee.ArrayList<ReflogEntry> reflog_entries { get; private set; }
        public ConflictSet conflicts { get; set; }
        public ConfigSnapshot config { get; set; }
        public Gee.ArrayList<ConfigEntry> config_entries { get; private set; }

        public Gee.HashMap<string, GLib.Bytes> head_files { get; private set; }
        public Gee.HashMap<string, GLib.Bytes> index_files { get; private set; }
        public Gee.HashMap<string, GLib.Bytes> worktree_files { get; private set; }
        public Gee.HashMap<string, string> file_modes { get; private set; }
        public Gee.HashMap<string, ConflictKind> conflict_by_path { get; private set; }
        private Gee.ArrayList<string> path_order = new Gee.ArrayList<string> ();

        public FakeRepoState.from_sample (SampleRepository sample, RepoInfo? override_info = null) {
            info = override_info ?? sample.repo_info;
            head = sample.head_info;
            state = sample.repo_state;
            status = sample.status_snapshot;

            refs = new Gee.ArrayList<Ref> ();
            refs.add_all (sample.all_refs);

            commits = new Gee.ArrayList<Commit> ();
            commits.add_all (sample.commits);

            details_by_oid = new Gee.HashMap<string, CommitDetails> ();
            foreach (var entry in sample.details_by_oid.entries) {
                details_by_oid.set (entry.key, entry.value);
            }

            sample_diffs = new Gee.ArrayList<FileDiff> ();
            sample_diffs.add_all (sample.sample_diffs);

            stashes = new Gee.ArrayList<StashEntry> ();
            stashes.add_all (sample.stash_entries);

            reflog_entries = new Gee.ArrayList<ReflogEntry> ();
            reflog_entries.add_all (sample.reflog_entries);

            conflicts = sample.conflict_set;
            config = sample.config_snapshot;

            config_entries = new Gee.ArrayList<ConfigEntry> ();
            config_entries.add_all (sample.config_snapshot.entries);

            head_files = new Gee.HashMap<string, GLib.Bytes> ();
            index_files = new Gee.HashMap<string, GLib.Bytes> ();
            worktree_files = new Gee.HashMap<string, GLib.Bytes> ();
            file_modes = new Gee.HashMap<string, string> ();
            conflict_by_path = new Gee.HashMap<string, ConflictKind> ();
            seed_sample_files ();
        }

        /** Replaces the status and seeds file contents from it (other sample repositories). */
        public void reseed_from_status (StatusSnapshot new_status) {
            status = new_status;
            head_files.clear ();
            index_files.clear ();
            worktree_files.clear ();
            file_modes.clear ();
            conflict_by_path.clear ();
            path_order.clear ();
            foreach (var e in status.entries) {
                path_order.add (e.path);
                file_modes.set (e.path, "100644");
                var base_bytes = new GLib.Bytes (("// " + e.path + "\n").data);
                head_files.set (e.path, base_bytes);
                index_files.set (e.path, base_bytes);
                worktree_files.set (e.path, new GLib.Bytes (("// modified " + e.path + "\n").data));
            }
        }

        private void seed_sample_files () {
            string propulsion = "console/web/templates/propulsion.html";
            var left_bytes = join_diff_lines (SampleData.propulsion_diff_left ());
            var right_bytes = join_diff_lines (SampleData.propulsion_diff_right ());
            head_files.set (propulsion, left_bytes);
            index_files.set (propulsion, left_bytes);
            worktree_files.set (propulsion, right_bytes);
            file_modes.set (propulsion, "100644");

            foreach (var e in status.entries) {
                if (!(e.path in path_order)) {
                    path_order.add (e.path);
                }
                if (e.conflict != ConflictKind.NONE) {
                    conflict_by_path.set (e.path, e.conflict);
                }
                if (e.path == propulsion) {
                    continue;
                }
                file_modes.set (e.path, "100644");
                if (e.worktree_status == FileStatus.UNTRACKED) {
                    worktree_files.set (e.path, new GLib.Bytes (("// untracked " + e.path + "\n").data));
                    continue;
                }
                var base_bytes = new GLib.Bytes (("// " + e.path + "\n").data);
                if (e.index_status != FileStatus.UNTRACKED && e.index_status != FileStatus.ADDED) {
                    head_files.set (e.path, base_bytes);
                }
                if (e.index_status == FileStatus.ADDED || e.index_status == FileStatus.MODIFIED ||
                    e.index_status == FileStatus.RENAMED) {
                    index_files.set (e.path, new GLib.Bytes (("// staged " + e.path + "\n").data));
                } else if (e.index_status == FileStatus.UNMODIFIED) {
                    index_files.set (e.path, base_bytes);
                }
                if (e.worktree_status == FileStatus.MODIFIED || e.worktree_status == FileStatus.ADDED) {
                    worktree_files.set (e.path, new GLib.Bytes (("// modified " + e.path + "\n").data));
                } else if (e.worktree_status == FileStatus.UNMODIFIED && index_files.has_key (e.path)) {
                    worktree_files.set (e.path, index_files.get (e.path));
                }
            }
        }

        private static bool bytes_equal (GLib.Bytes? a, GLib.Bytes? b) {
            if (a == b) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return a.compare (b) == 0;
        }

        public void rebuild_status () {
            var all_paths = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (string p in path_order) {
                if ((head_files.has_key (p) || index_files.has_key (p) || worktree_files.has_key (p)) && seen.add (p)) {
                    all_paths.add (p);
                }
            }
            var extra = new Gee.TreeSet<string> ();
            foreach (string p in head_files.keys) { if (seen.add (p)) extra.add (p); }
            foreach (string p in index_files.keys) { if (seen.add (p)) extra.add (p); }
            foreach (string p in worktree_files.keys) { if (seen.add (p)) extra.add (p); }
            foreach (string p in extra) {
                path_order.add (p);
                all_paths.add (p);
            }

            var entries = new Gee.ArrayList<StatusEntry> ();
            foreach (string p in all_paths) {
                bool in_head = head_files.has_key (p);
                bool in_idx = index_files.has_key (p);
                bool in_wt = worktree_files.has_key (p);
                ConflictKind conf = conflict_by_path.has_key (p) ? conflict_by_path.get (p) : ConflictKind.NONE;
                if (conf != ConflictKind.NONE) {
                    entries.add (new StatusEntry (p, null, FileStatus.UNMERGED, FileStatus.UNMERGED, conf));
                    continue;
                }
                if (!in_head && !in_idx && in_wt) {
                    entries.add (new StatusEntry (p, null, FileStatus.UNTRACKED, FileStatus.UNTRACKED));
                    continue;
                }
                FileStatus idx_st = FileStatus.UNMODIFIED;
                if (!in_head && in_idx) {
                    idx_st = FileStatus.ADDED;
                } else if (in_head && !in_idx) {
                    idx_st = FileStatus.DELETED;
                } else if (in_head && in_idx && !bytes_equal (head_files.get (p), index_files.get (p))) {
                    idx_st = FileStatus.MODIFIED;
                }

                FileStatus wt_st = FileStatus.UNMODIFIED;
                if (in_idx && !in_wt) {
                    wt_st = FileStatus.DELETED;
                } else if (!in_idx && in_wt) {
                    wt_st = FileStatus.UNTRACKED;
                } else if (in_idx && in_wt && !bytes_equal (index_files.get (p), worktree_files.get (p))) {
                    wt_st = FileStatus.MODIFIED;
                }

                if (idx_st != FileStatus.UNMODIFIED || wt_st != FileStatus.UNMODIFIED) {
                    entries.add (new StatusEntry (p, null, idx_st, wt_st));
                }
            }

            var br = new BranchStatus (
                head.oid,
                head.branch,
                status.branch.upstream,
                status.branch.ahead,
                status.branch.behind,
                stashes.size
            );
            status = new StatusSnapshot (br, entries);
        }

        public void trash_worktree_path (string path) {
            worktree_files.unset (path);
            conflict_by_path.unset (path);
            rebuild_status ();
        }

        private static GLib.Bytes join_diff_lines (Gee.List<NoGit.Fixtures.DiffLine> lines) {
            var sb = new GLib.StringBuilder ();
            foreach (var dl in lines) {
                if (dl.kind == "empty") {
                    continue;
                }
                sb.append (dl.text);
                sb.append_c ('\n');
            }
            return new GLib.Bytes (sb.str.data);
        }

        public void rebuild_config () {
            config = new ConfigSnapshot (config_entries);
        }
    }

    /**
     * In-memory GitBackend and GitOperations backed by SampleRepository for demo mode and
     * headless tests. Supports call counters, per-method delays, error injection, and mutable
     * per-repository state.
     */
    public class FakeGitBackend : GLib.Object, GitBackend, GitOperations {
        public SampleRepository sample { get; private set; }
        public FakeRepoState primary_state { get; private set; }
        private Gee.HashMap<string, FakeRepoState> states_by_key = new Gee.HashMap<string, FakeRepoState> ();

        public HeadInfo current_head {
            get { return primary_state.head; }
            set { primary_state.head = value; }
        }
        public RepoState current_state {
            get { return primary_state.state; }
            set { primary_state.state = value; }
        }
        public StatusSnapshot current_status {
            get { return primary_state.status; }
            set { primary_state.status = value; }
        }
        public Gee.List<Ref> current_refs {
            get { return primary_state.refs; }
            set {
                primary_state.refs.clear ();
                primary_state.refs.add_all (value);
            }
        }
        public Gee.List<StashEntry> current_stashes {
            get { return primary_state.stashes; }
            set {
                primary_state.stashes.clear ();
                primary_state.stashes.add_all (value);
            }
        }
        public ConfigSnapshot current_config {
            get { return primary_state.config; }
            set { primary_state.config = value; }
        }
        public ConflictSet current_conflicts {
            get { return primary_state.conflicts; }
            set { primary_state.conflicts = value; }
        }

        public int open_calls { get; private set; default = 0; }
        public int head_calls { get; private set; default = 0; }
        public int state_calls { get; private set; default = 0; }
        public int status_calls { get; private set; default = 0; }
        public int refs_calls { get; private set; default = 0; }
        public int log_calls { get; private set; default = 0; }
        public int commit_details_calls { get; private set; default = 0; }
        public int diff_calls { get; private set; default = 0; }
        public int blame_calls { get; private set; default = 0; }
        public int read_blob_calls { get; private set; default = 0; }
        public int stashes_calls { get; private set; default = 0; }
        public int reflog_calls { get; private set; default = 0; }
        public int conflicts_calls { get; private set; default = 0; }
        public int config_calls { get; private set; default = 0; }
        public int close_calls { get; private set; default = 0; }
        public int refresh_index_calls { get; private set; default = 0; }

        public uint default_delay_ms { get; set; default = 0; }
        private Gee.HashMap<string, uint> method_delays = new Gee.HashMap<string, uint> ();

        private GLib.Error? queued_error = null;
        private string? queued_error_method = null;

        public FakeGitBackend (SampleRepository? sample = null) {
            this.sample = sample ?? new SampleRepository ();
            reset_state ();
        }

        public void reset_state () {
            states_by_key.clear ();
            primary_state = new FakeRepoState.from_sample (sample);
            register_state (primary_state);
        }

        private void register_state (FakeRepoState st) {
            string key = state_key (st.info);
            states_by_key.set (key, st);
        }

        private static string state_key (RepoInfo r) {
            return r.git_dir.get_path () ?? r.git_dir.get_uri ();
        }

        /** Removes a working-tree file from whichever demo repository contains it (demo trash). */
        public void remove_worktree_file (GLib.File file) {
            foreach (var st in states_by_key.values) {
                var root = st.info.work_tree;
                string? rel = root != null ? root.get_relative_path (file) : null;
                if (rel != null) {
                    st.trash_worktree_path (rel);
                    return;
                }
            }
        }

        public FakeRepoState state_for (RepoInfo r) {
            string key = state_key (r);
            var st = states_by_key.get (key);
            return st ?? primary_state;
        }

        public void reset_counts () {
            open_calls = 0;
            head_calls = 0;
            state_calls = 0;
            status_calls = 0;
            refs_calls = 0;
            log_calls = 0;
            commit_details_calls = 0;
            diff_calls = 0;
            blame_calls = 0;
            read_blob_calls = 0;
            stashes_calls = 0;
            reflog_calls = 0;
            conflicts_calls = 0;
            config_calls = 0;
            close_calls = 0;
            refresh_index_calls = 0;
        }

        public void set_delay (string method, uint ms) {
            if (ms == 0) {
                method_delays.unset (method);
            } else {
                method_delays.set (method, ms);
            }
        }

        public void fail_next (GLib.Error err, string? method = null) {
            queued_error = err;
            queued_error_method = method;
        }

        private async void async_hop (string method, GLib.Cancellable? c) throws Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            uint delay = method_delays.has_key (method) ? method_delays.get (method) : default_delay_ms;
            GLib.SourceFunc cb = async_hop.callback;
            var main_ctx = GLib.MainContext.ref_thread_default ();
            GLib.Source src = (delay > 0)
                ? (GLib.Source) new GLib.TimeoutSource (delay)
                : (GLib.Source) new GLib.IdleSource ();
            src.set_callback (() => {
                cb ();
                return GLib.Source.REMOVE;
            });
            src.attach (main_ctx);
            yield;
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            if (queued_error != null && (queued_error_method == null || queued_error_method == method)) {
                var e = queued_error;
                queued_error = null;
                queued_error_method = null;
                throw e;
            }
        }

        public async RepoInfo open (GLib.File path, GLib.Cancellable? c = null) throws Error {
            open_calls++;
            yield async_hop ("open", c);
            var other = secondary_repo (path.get_basename ());
            if (other != null) {
                var info = new RepoInfo (path, path.get_child (".git"), path.get_child (".git"), false, "sha1", false);
                string key = state_key (info);
                if (!states_by_key.has_key (key)) {
                    var st = new FakeRepoState.from_sample (sample, info);
                    st.head = new HeadInfo (other.branch, primary_state.head.oid, false, false);
                    st.reseed_from_status (secondary_status (other, primary_state.head.oid));
                    register_state (st);
                }
                return info;
            }
            return sample.repo_info;
        }

        public async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            head_calls++;
            yield async_hop ("head", c);
            return state_for (r).head;
        }

        /*
         * The other sample repositories (odyssey, working-tree-odyssey, ...): opening one of them
         * by folder name gives its own branch, ahead/behind and number of changes, so screens that
         * list repositories show the sample data's variety. Everything else answers with the main
         * sample repository.
         */
        private static NoGit.Fixtures.RepoEntry? secondary_repo (string? folder_name) {
            if (folder_name == null) {
                return null;
            }
            bool first = true;
            foreach (var repo in SampleData.repositories ()) {
                if (first) {
                    first = false;   // the main sample repository
                    continue;
                }
                if (repo.name == folder_name) {
                    return repo;
                }
            }
            return null;
        }

        private static StatusSnapshot secondary_status (NoGit.Fixtures.RepoEntry repo, Oid? head_oid) {
            int changes = int.parse (repo.status.split (" ")[0]);
            var entries = new Gee.ArrayList<StatusEntry> ();
            for (int i = 0; i < changes; i++) {
                entries.add (new StatusEntry ("change-%d.txt".printf (i + 1), null,
                                              FileStatus.UNMODIFIED, FileStatus.MODIFIED));
            }
            string? upstream = repo.tracking != "" ? repo.tracking : null;
            var branch = new BranchStatus (head_oid, repo.branch, upstream, repo.ahead, repo.behind, 0);
            return new StatusSnapshot (branch, entries);
        }

        public async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            state_calls++;
            yield async_hop ("state", c);
            return state_for (r).state;
        }

        public async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error {
            status_calls++;
            yield async_hop ("status", c);
            return state_for (r).status;
        }

        public async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            refs_calls++;
            yield async_hop ("refs", c);
            return state_for (r).refs.read_only_view;
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error {
            log_calls++;
            yield async_hop ("log", c);
            var st = state_for (r);
            var selected = select_revisions (st, q.revisions);
            var filtered = new Gee.ArrayList<Commit> ();
            foreach (var cm in st.commits) {
                if (selected != null && !selected.contains (cm.oid.hex)) {
                    continue;
                }
                if (q.paths.size > 0) {
                    var det = st.details_by_oid.get (cm.oid.hex);
                    if (det == null || !matches_any_path (det, q.paths)) {
                        continue;
                    }
                }
                filtered.add (cm);
            }
            if (q.paths.size > 0) {
                filtered = rewrite_parents (st, filtered);
            }

            int start = int.max (0, q.skip);
            int end = (q.max_count >= 0) ? int.min (filtered.size, start + q.max_count) : filtered.size;
            var out_batch = new Gee.ArrayList<Commit> ();
            for (int i = start; i < end; i++) {
                out_batch.add (filtered.get (i));
            }
            if (out_batch.size > 0) {
                sink.commits (out_batch.read_only_view);
            }
        }

        /*
         * Path-limited history like `git log --parents -- path`: each commit's parents become the
         * nearest listed ancestors, so the graph connects the listed commits.
         */
        private Gee.ArrayList<Commit> rewrite_parents (FakeRepoState st, Gee.List<Commit> listed) {
            var keep = new Gee.HashSet<string> ();
            foreach (var cm in listed) {
                keep.add (cm.oid.hex);
            }
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in st.commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            var result = new Gee.ArrayList<Commit> ();
            foreach (var cm in listed) {
                var new_parents = new Gee.ArrayList<Oid?> ();
                var seen = new Gee.HashSet<string> ();
                var queue = new Gee.ArrayQueue<Oid?> ();
                foreach (var p in cm.parents) {
                    queue.offer (p);
                }
                while (!queue.is_empty) {
                    Oid? p = queue.poll ();
                    if (p == null || !seen.add (p.hex)) {
                        continue;
                    }
                    if (keep.contains (p.hex)) {
                        new_parents.add (p);
                        continue;
                    }
                    var up = parents_of.get (p.hex);
                    if (up != null) {
                        foreach (var gp in up) {
                            queue.offer (gp);
                        }
                    }
                }
                result.add (new Commit (cm.oid, new_parents, cm.author, cm.committer, cm.subject));
            }
            return result;
        }

        /*
         * Commits selected by `revisions` like `git log` would: names (HEAD, full or short ref
         * names, full ids) include everything reachable; "A..B" is reachable from B but not A;
         * "^A" excludes. Null means no revisions (the default walk: everything).
         */
        private Gee.Set<string>? select_revisions (FakeRepoState st, Gee.List<string> revisions) {
            if (revisions.size == 0) {
                return null;
            }
            var include = new Gee.HashSet<string> ();
            var exclude = new Gee.HashSet<string> ();
            foreach (var rev in revisions) {
                int dots = rev.index_of ("..");
                if (dots >= 0) {
                    exclude.add_all (reachable (st, rev.substring (0, dots)));
                    include.add_all (reachable (st, rev.substring (dots + 2)));
                } else if (rev.has_prefix ("^")) {
                    exclude.add_all (reachable (st, rev.substring (1)));
                } else {
                    include.add_all (reachable (st, rev));
                }
            }
            include.remove_all (exclude);
            return include;
        }

        private Gee.Set<string> reachable (FakeRepoState st, string name) {
            var result = new Gee.HashSet<string> ();
            Oid? start = resolve (st, name);
            if (start == null) {
                return result;
            }
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in st.commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            var queue = new Gee.ArrayQueue<string> ();
            queue.offer (start.hex);
            while (!queue.is_empty) {
                string hex = queue.poll ();
                if (!result.add (hex)) {
                    continue;
                }
                var ps = parents_of.get (hex);
                if (ps != null) {
                    foreach (var p in ps) {
                        queue.offer (p.hex);
                    }
                }
            }
            return result;
        }

        private Oid? resolve (FakeRepoState st, string name) {
            if (name == "HEAD" || name == "") {
                return st.head.oid;
            }
            foreach (var r in st.refs) {
                if (r.full_name == name || r.short_name == name) {
                    return r.peeled;
                }
            }
            return Oid.parse (name);
        }

        private static bool matches_any_path (CommitDetails det, Gee.List<string> paths) {
            foreach (var ch in det.changes) {
                foreach (string p in paths) {
                    if (ch.path == p || ch.path.has_prefix (p + "/")) {
                        return true;
                    }
                }
            }
            return false;
        }

        public async CommitDetails commit_details (RepoInfo r, Oid id, GLib.Cancellable? c = null) throws Error {
            commit_details_calls++;
            yield async_hop ("commit_details", c);
            var det = state_for (r).details_by_oid.get (id.hex);
            if (det == null) {
                throw new GitError.NOT_FOUND ("Unknown commit %s", id.hex);
            }
            return det;
        }

        public async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error {
            diff_calls++;
            yield async_hop ("diff", c);
            var st = state_for (r);
            if (spec.kind == DiffKind.INDEX_VS_HEAD && !has_staged_entry (st, spec.paths)) {
                return new Gee.ArrayList<FileDiff> ();   // nothing staged for these paths
            }
            if (spec.paths.size == 0) {
                if (spec.kind == DiffKind.WORKTREE_VS_INDEX) {
                    var list = new Gee.ArrayList<FileDiff> ();
                    foreach (var fd in st.sample_diffs) {
                        string? p = fd.new_path ?? fd.old_path;
                        if (p != null && has_unstaged_entry (st, p)) {
                            list.add (fd);
                        }
                    }
                    return list.read_only_view;
                }
                return st.sample_diffs.read_only_view;
            }
            var filtered = new Gee.ArrayList<FileDiff> ();
            foreach (string p in spec.paths) {
                bool matched_sample = false;
                foreach (var fd in st.sample_diffs) {
                    if (fd.new_path == p || fd.old_path == p) {
                        bool show = (spec.kind == DiffKind.WORKTREE_VS_INDEX)
                            ? has_unstaged_entry (st, p)
                            : (spec.kind == DiffKind.INDEX_VS_HEAD ? has_staged_path (st, p) : true);
                        if (show) {
                            filtered.add (fd);
                        }
                        matched_sample = true;
                        break;
                    }
                }
                if (!matched_sample) {
                    var synth = synthesize_diff (st, p, spec.kind);
                    if (synth != null) {
                        filtered.add (synth);
                    }
                }
            }
            return filtered.read_only_view;
        }

        private static bool has_staged_entry (FakeRepoState st, Gee.List<string> paths) {
            foreach (var e in st.status.entries) {
                if (e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED &&
                    (paths.size == 0 || e.path in paths)) {
                    return true;
                }
            }
            return false;
        }

        private static bool has_staged_path (FakeRepoState st, string path) {
            foreach (var e in st.status.entries) {
                if (e.path == path) {
                    return e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED;
                }
            }
            return false;
        }

        private static bool has_unstaged_entry (FakeRepoState st, string path) {
            foreach (var e in st.status.entries) {
                if (e.path == path) {
                    return e.worktree_status != FileStatus.UNMODIFIED || e.conflict != ConflictKind.NONE;
                }
            }
            return false;
        }

        private static FileDiff? synthesize_diff (FakeRepoState st, string path, DiffKind kind) {
            GLib.Bytes? old_b = null;
            GLib.Bytes? new_b = null;
            if (kind == DiffKind.WORKTREE_VS_INDEX) {
                old_b = st.index_files.get (path);
                new_b = st.worktree_files.get (path);
            } else if (kind == DiffKind.INDEX_VS_HEAD) {
                old_b = st.head_files.get (path);
                new_b = st.index_files.get (path);
            } else if (kind == DiffKind.WORKTREE_VS_HEAD) {
                old_b = st.head_files.get (path);
                new_b = st.worktree_files.get (path);
            } else {
                return null;
            }
            if (old_b == null && new_b == null) {
                return null;
            }
            if (old_b != null && new_b != null && old_b.compare (new_b) == 0) {
                return null;
            }
            string old_txt = old_b != null ? bytes_to_text (old_b) : "";
            string new_txt = new_b != null ? bytes_to_text (new_b) : "";
            string[] old_lines = old_txt == "" ? new string[] {} : split_diff_lines (old_txt);
            string[] new_lines = new_txt == "" ? new string[] {} : split_diff_lines (new_txt);
            var hlines = new Gee.ArrayList<NoGit.Core.DiffLine> ();
            int ln_old = 1;
            foreach (unowned string s in old_lines) {
                hlines.add (new NoGit.Core.DiffLine (DiffLineKind.REMOVED, ln_old++, -1, s));
            }
            int ln_new = 1;
            foreach (unowned string s in new_lines) {
                hlines.add (new NoGit.Core.DiffLine (DiffLineKind.ADDED, -1, ln_new++, s));
            }
            var hunks = new Gee.ArrayList<Hunk> ();
            hunks.add (new Hunk (old_lines.length > 0 ? 1 : 0, old_lines.length,
                                 new_lines.length > 0 ? 1 : 0, new_lines.length, "", hlines));
            ChangeKind ck = ChangeKind.MODIFIED;
            if (old_b == null) {
                ck = ChangeKind.ADDED;
            } else if (new_b == null) {
                ck = ChangeKind.DELETED;
            }
            string mode = st.file_modes.has_key (path) ? st.file_modes.get (path) : "100644";
            return new FileDiff (old_b != null ? path : null, new_b != null ? path : null, ck,
                                 old_b != null ? mode : null, new_b != null ? mode : null,
                                 -1, false, false, hunks);
        }

        private static string bytes_to_text (GLib.Bytes b) {
            unowned uint8[] data = b.get_data ();
            if (data.length == 0) {
                return "";
            }
            return ((string) data).make_valid ((ssize_t) data.length);
        }

        private static string[] split_diff_lines (string text) {
            string trimmed = text.has_suffix ("\n") ? text.substring (0, text.length - 1) : text;
            return trimmed == "" ? new string[] {} : trimmed.split ("\n");
        }

        public async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws Error {
            blame_calls++;
            yield async_hop ("blame", c);
            return sample.sample_blame;
        }

        public async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error {
            read_blob_calls++;
            yield async_hop ("read_blob", c);
            var cp = SampleData.conflict_panes ();
            if (spec.path == cp.file) {
                if (spec.kind == BlobKind.WORKTREE) {
                    return new GLib.Bytes (cp.working.text.data);
                }
                if (spec.kind == BlobKind.INDEX_STAGE) {
                    if (spec.stage == 2) {
                        return new GLib.Bytes (cp.ours.text.data);
                    }
                    if (spec.stage == 3) {
                        return new GLib.Bytes (cp.theirs.text.data);
                    }
                    if (spec.stage == 1) {
                        return new GLib.Bytes (cp.ours.text.data);
                    }
                }
            }
            var st = state_for (r);
            if (spec.kind == BlobKind.WORKTREE && st.worktree_files.has_key (spec.path)) {
                return st.worktree_files.get (spec.path);
            }
            if ((spec.kind == BlobKind.INDEX || (spec.kind == BlobKind.INDEX_STAGE && spec.stage == 0)) &&
                st.index_files.has_key (spec.path)) {
                return st.index_files.get (spec.path);
            }
            // Only HEAD's version is modelled; other revisions are unknown to the demo.
            bool at_head = spec.revision == null || spec.revision == "" || spec.revision == "HEAD"
                || (st.head.oid != null && spec.revision == st.head.oid.hex);
            if (spec.kind == BlobKind.REVISION && at_head && st.head_files.has_key (spec.path)) {
                return st.head_files.get (spec.path);
            }
            throw new GitError.NOT_FOUND ("Sample blob not found: %s", spec.path);
        }

        public async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            stashes_calls++;
            yield async_hop ("stashes", c);
            return state_for (r).stashes.read_only_view;
        }

        public async Gee.List<ReflogEntry> reflog (
            RepoInfo r,
            string refname,
            int max,
            GLib.Cancellable? c = null
        ) throws Error {
            reflog_calls++;
            yield async_hop ("reflog", c);
            var st = state_for (r);
            if (max <= 0 || max >= st.reflog_entries.size) {
                return st.reflog_entries.read_only_view;
            }
            var list = new Gee.ArrayList<ReflogEntry> ();
            for (int i = 0; i < max; i++) {
                list.add (st.reflog_entries.get (i));
            }
            return list.read_only_view;
        }

        public async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            conflicts_calls++;
            yield async_hop ("conflicts", c);
            return state_for (r).conflicts;
        }

        public async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            config_calls++;
            yield async_hop ("config", c);
            return state_for (r).config;
        }

        public void close (RepoInfo r) {
            close_calls++;
        }

        // ---- GitOperations (Stage 5) ------------------------------------------------------------

        public async void refresh_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            refresh_index_calls++;
            yield async_hop ("refresh_index", c);
        }

        public async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stage", c);
            var st = state_for (r);
            foreach (string p in paths) {
                if (st.worktree_files.has_key (p)) {
                    st.index_files.set (p, st.worktree_files.get (p));
                } else {
                    st.index_files.unset (p);
                }
                st.conflict_by_path.unset (p);
            }
            st.rebuild_status ();
        }

        public async void stage_all (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stage_all", c);
            var st = state_for (r);
            var all = new Gee.HashSet<string> ();
            foreach (string p in st.head_files.keys) all.add (p);
            foreach (string p in st.index_files.keys) all.add (p);
            foreach (string p in st.worktree_files.keys) all.add (p);
            foreach (string p in all) {
                if (st.worktree_files.has_key (p)) {
                    st.index_files.set (p, st.worktree_files.get (p));
                } else {
                    st.index_files.unset (p);
                }
                st.conflict_by_path.unset (p);
            }
            st.rebuild_status ();
        }

        public async void unstage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("unstage", c);
            var st = state_for (r);
            foreach (string p in paths) {
                if (st.head_files.has_key (p)) {
                    st.index_files.set (p, st.head_files.get (p));
                } else {
                    st.index_files.unset (p);
                }
            }
            st.rebuild_status ();
        }

        public async Gee.List<string> discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("discard", c);
            var st = state_for (r);
            var left_untracked = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                st.conflict_by_path.unset (p);
                if (!include_staged) {
                    if (st.index_files.has_key (p)) {
                        st.worktree_files.set (p, st.index_files.get (p));
                    } else {
                        st.worktree_files.unset (p);
                    }
                } else {
                    if (st.head_files.has_key (p)) {
                        var hb = st.head_files.get (p);
                        st.index_files.set (p, hb);
                        st.worktree_files.set (p, hb);
                    } else if (st.index_files.has_key (p)) {
                        st.index_files.unset (p);
                        left_untracked.add (p);
                    }
                }
            }
            st.rebuild_status ();
            return left_untracked;
        }

        public async void apply_patch (RepoInfo r, GLib.Bytes patch, ApplyTarget target, bool reverse, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("apply_patch", c);
            throw new GitError.FAILED ("FakeGitBackend.apply_patch implemented in Step 5.3");
        }

        public async void write_index_entry (RepoInfo r, string path, GLib.Bytes content, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("write_index_entry", c);
            throw new GitError.FAILED ("FakeGitBackend.write_index_entry implemented in Step 5.5");
        }

        public async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("commit", c);
            throw new GitError.FAILED ("FakeGitBackend.commit implemented in Step 5.4");
        }

        public async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("create_branch", c);
            throw new GitError.FAILED ("FakeGitBackend.create_branch implemented in Step 5.6");
        }

        public async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("switch_to", c);
            throw new GitError.FAILED ("FakeGitBackend.switch_to implemented in Step 5.6");
        }

        public async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("rename_branch", c);
            throw new GitError.FAILED ("FakeGitBackend.rename_branch implemented in Step 5.6");
        }

        public async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("delete_branch", c);
            throw new GitError.FAILED ("FakeGitBackend.delete_branch implemented in Step 5.6");
        }

        public async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("create_tag", c);
            throw new GitError.FAILED ("FakeGitBackend.create_tag implemented in Step 5.7");
        }

        public async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("delete_tag", c);
            throw new GitError.FAILED ("FakeGitBackend.delete_tag implemented in Step 5.7");
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_push", c);
            throw new GitError.FAILED ("FakeGitBackend.stash_push implemented in Step 5.7");
        }

        public async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_apply", c);
            throw new GitError.FAILED ("FakeGitBackend.stash_apply implemented in Step 5.7");
        }

        public async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_drop", c);
            throw new GitError.FAILED ("FakeGitBackend.stash_drop implemented in Step 5.7");
        }

        public async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("reset", c);
            throw new GitError.FAILED ("FakeGitBackend.reset implemented in Step 5.8");
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("revert", c);
            throw new GitError.FAILED ("FakeGitBackend.revert implemented in Step 5.8");
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("abort_operation", c);
            throw new GitError.FAILED ("FakeGitBackend.abort_operation implemented in Step 5.8");
        }

        public async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("set_config", c);
            throw new GitError.FAILED ("FakeGitBackend.set_config implemented in Step 5.9");
        }

        public async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_add", c);
            throw new GitError.FAILED ("FakeGitBackend.remote_add implemented in Step 5.9");
        }

        public async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_rename", c);
            throw new GitError.FAILED ("FakeGitBackend.remote_rename implemented in Step 5.9");
        }

        public async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_remove", c);
            throw new GitError.FAILED ("FakeGitBackend.remote_remove implemented in Step 5.9");
        }

        public async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_set_url", c);
            throw new GitError.FAILED ("FakeGitBackend.remote_set_url implemented in Step 5.9");
        }

        public async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("init", c);
            throw new GitError.FAILED ("FakeGitBackend.init implemented in Step 5.9");
        }
    }
}
