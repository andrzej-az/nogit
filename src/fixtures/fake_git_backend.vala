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
        internal class FakeStashSnapshot : GLib.Object {
            public Oid? base_oid;
            public Gee.HashMap<string, GLib.Bytes> base_files = new Gee.HashMap<string, GLib.Bytes> ();
            public Gee.HashMap<string, GLib.Bytes> wt_files = new Gee.HashMap<string, GLib.Bytes> ();
            public Gee.HashSet<string> deleted_files = new Gee.HashSet<string> ();
            public Gee.HashMap<string, GLib.Bytes> untracked_files = new Gee.HashMap<string, GLib.Bytes> ();
        }

        public Gee.HashMap<string, GLib.Bytes> index_files { get; private set; }
        public Gee.HashMap<string, GLib.Bytes> worktree_files { get; private set; }
        public Gee.HashMap<string, string> file_modes { get; private set; }
        public Gee.HashMap<string, ConflictKind> conflict_by_path { get; private set; }
        public Gee.HashSet<string> dirty_diff_paths { get; private set; }
        public Gee.HashMap<string, string> git_files { get; private set; }
        public Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> commit_trees { get; private set; }
        internal Gee.HashMap<string, FakeStashSnapshot> stash_snapshots = new Gee.HashMap<string, FakeStashSnapshot> ();
        internal Gee.HashMap<string, Gee.List<FileDiff>> stash_diffs = new Gee.HashMap<string, Gee.List<FileDiff>> ();
        internal Gee.HashSet<string> mutated_reflog_oids = new Gee.HashSet<string> ();
        internal Gee.ArrayList<string> path_order = new Gee.ArrayList<string> ();
        public Gee.HashMap<string, FakeRepoState> remote_states { get; private set; }
        public bool require_auth { get; set; default = false; }
        public string? expected_username { get; set; default = null; }
        public string? expected_password { get; set; default = null; }
        public string? push_rejection_reason { get; set; default = null; }
        private int commit_seq = 0;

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
            dirty_diff_paths = new Gee.HashSet<string> ();
            git_files = new Gee.HashMap<string, string> ();
            commit_trees = new Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> ();
            remote_states = new Gee.HashMap<string, FakeRepoState> ();
            seed_sample_files ();
            seed_remote_states ();
            foreach (var se in stashes) {
                if (!details_by_oid.has_key (se.oid.hex)) {
                    var ps = new Gee.ArrayList<Oid?> ();
                    if (head.oid != null) ps.add (head.oid);
                    var sig = new Signature ("Demo", "demo@example.com", se.when);
                    var cm = new Commit (se.oid, ps, sig, sig, se.message);
                    var chs = new Gee.ArrayList<FileChange> ();
                    details_by_oid.set (se.oid.hex, new CommitDetails (cm, se.message, "", chs, head.oid));
                    stash_diffs.set (se.oid.hex, new Gee.ArrayList<FileDiff> ());
                }
            }
        }

        public FakeRepoState.empty_initialized (GLib.File directory, string branch) {
            var git_dir = directory.get_child (".git");
            info = new RepoInfo (directory, git_dir, git_dir, false, "sha1", false);
            head = new HeadInfo (branch, null, false, true);
            state = RepoState.CLEAN;
            refs = new Gee.ArrayList<Ref> ();
            commits = new Gee.ArrayList<Commit> ();
            details_by_oid = new Gee.HashMap<string, CommitDetails> ();
            sample_diffs = new Gee.ArrayList<FileDiff> ();
            stashes = new Gee.ArrayList<StashEntry> ();
            reflog_entries = new Gee.ArrayList<ReflogEntry> ();
            conflicts = new ConflictSet (new Gee.ArrayList<ConflictEntry> ());
            config_entries = new Gee.ArrayList<ConfigEntry> ();
            config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "core.bare", "false"));
            config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "init.defaultbranch", branch));
            rebuild_config ();

            head_files = new Gee.HashMap<string, GLib.Bytes> ();
            index_files = new Gee.HashMap<string, GLib.Bytes> ();
            worktree_files = new Gee.HashMap<string, GLib.Bytes> ();
            file_modes = new Gee.HashMap<string, string> ();
            conflict_by_path = new Gee.HashMap<string, ConflictKind> ();
            dirty_diff_paths = new Gee.HashSet<string> ();
            git_files = new Gee.HashMap<string, string> ();
            commit_trees = new Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> ();
            remote_states = new Gee.HashMap<string, FakeRepoState> ();
            status = new StatusSnapshot (
                new BranchStatus (null, branch, null, 0, 0, 0),
                new Gee.ArrayList<StatusEntry> ()
            );
            rebuild_status ();
        }

        private void seed_remote_states () {
            foreach (var rf in refs) {
                if (rf.kind != RefKind.REMOTE_BRANCH || rf.symref_target != null) {
                    continue;
                }
                string rname = rf.remote_name ?? "origin";
                var rstate = remote_states.get (rname);
                if (rstate == null) {
                    var rdir = GLib.File.new_for_path ("/demo-remote/%s".printf (rname));
                    rstate = new FakeRepoState.empty_initialized (rdir, "main");
                    rstate.commits.add_all (commits);
                    foreach (var entry in details_by_oid.entries) {
                        rstate.details_by_oid.set (entry.key, entry.value);
                    }
                    remote_states.set (rname, rstate);
                }
                string prefix = "refs/remotes/%s/".printf (rname);
                string branch_name = rf.full_name.has_prefix (prefix)
                    ? rf.full_name.substring (prefix.length)
                    : rf.short_name;
                rstate.refs.add (new Ref (
                    "refs/heads/" + branch_name,
                    branch_name,
                    RefKind.LOCAL_BRANCH,
                    rf.target,
                    rf.peeled,
                    false
                ));
            }
            if (remote_states.has_key ("origin")) {
                var origin_state = remote_states.get ("origin");
                foreach (var rf in refs) {
                    if (rf.kind == RefKind.TAG) {
                        origin_state.refs.add (rf);
                    }
                }
            }
        }

        public Oid add_remote_commit (
            string remote_name,
            string branch,
            string subject,
            string author = "Maya Singh"
        ) {
            var rstate = remote_states.get (remote_name);
            if (rstate == null) {
                var rdir = GLib.File.new_for_path ("/demo-remote/%s".printf (remote_name));
                rstate = new FakeRepoState.empty_initialized (rdir, branch);
                remote_states.set (remote_name, rstate);
            }
            string full_ref = "refs/heads/" + branch;
            Oid? parent = null;
            int idx = -1;
            for (int i = 0; i < rstate.refs.size; i++) {
                if (rstate.refs.get (i).full_name == full_ref) {
                    parent = rstate.refs.get (i).peeled;
                    idx = i;
                    break;
                }
            }
            var parents = new Gee.ArrayList<Oid?> ();
            if (parent != null) {
                parents.add (parent);
            }
            Oid oid = rstate.next_commit_oid (remote_name + ":" + branch + ":" + subject);
            var sig = new Signature (author, author.ascii_down ().replace (" ", ".") + "@orbital.example", new GLib.DateTime.now_utc ());
            var cm = new Commit (oid, parents, sig, sig, subject);
            rstate.commits.insert (0, cm);
            rstate.details_by_oid.set (oid.hex, new CommitDetails (cm, subject, "", new Gee.ArrayList<FileChange> (), parent));
            var new_ref = new Ref (full_ref, branch, RefKind.LOCAL_BRANCH, oid, oid, false);
            if (idx >= 0) {
                rstate.refs.set (idx, new_ref);
            } else {
                rstate.refs.add (new_ref);
            }
            return oid;
        }

        public void recompute_upstream_counts () {
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            var tips = new Gee.HashMap<string, Oid?> ();
            foreach (var r in refs) {
                tips.set (r.full_name, r.peeled);
            }
            string? head_up_short = null;
            int head_ahead = 0;
            int head_behind = 0;
            for (int i = 0; i < refs.size; i++) {
                var r = refs.get (i);
                if (r.kind != RefKind.LOCAL_BRANCH || r.upstream == null) {
                    continue;
                }
                Oid? up_tip = tips.get (r.upstream.upstream_ref);
                if (up_tip == null) {
                    refs.set (i, new Ref (
                        r.full_name, r.short_name, r.kind, r.target, r.peeled, r.is_head,
                        r.symref_target, new UpstreamTrack (r.upstream.upstream_ref, 0, 0, true), r.remote_name
                    ));
                    continue;
                }
                var mine = reachable_in (parents_of, r.peeled);
                var theirs = reachable_in (parents_of, up_tip);
                int ahead = 0;
                foreach (string hex in mine) {
                    if (!theirs.contains (hex)) {
                        ahead++;
                    }
                }
                int behind = 0;
                foreach (string hex in theirs) {
                    if (!mine.contains (hex)) {
                        behind++;
                    }
                }
                refs.set (i, new Ref (
                    r.full_name, r.short_name, r.kind, r.target, r.peeled, r.is_head,
                    r.symref_target, new UpstreamTrack (r.upstream.upstream_ref, ahead, behind, false), r.remote_name
                ));
                if (r.is_head) {
                    head_up_short = r.upstream.upstream_ref.has_prefix ("refs/remotes/")
                        ? r.upstream.upstream_ref.substring ("refs/remotes/".length)
                        : r.upstream.upstream_ref;
                    head_ahead = ahead;
                    head_behind = behind;
                }
            }
            var cur_entries = status != null ? status.entries : new Gee.ArrayList<StatusEntry> ();
            var br = new BranchStatus (
                head.oid,
                head.branch,
                head_up_short ?? (status != null && status.branch != null ? status.branch.upstream : null),
                head_ahead,
                head_behind,
                stashes.size
            );
            status = new StatusSnapshot (br, cur_entries);
        }

        private static Gee.Set<string> reachable_in (Gee.Map<string, Gee.List<Oid?>> parents_of, Oid start) {
            var seen = new Gee.HashSet<string> ();
            var queue = new Gee.ArrayQueue<string> ();
            queue.offer (start.hex);
            while (!queue.is_empty) {
                string hex = queue.poll ();
                if (!seen.add (hex)) {
                    continue;
                }
                var ps = parents_of.get (hex);
                if (ps != null) {
                    foreach (var p in ps) {
                        if (p != null) {
                            queue.offer (p.hex);
                        }
                    }
                }
            }
            return seen;
        }

        public bool is_ancestor_oid (Oid ancestor, Oid descendant) {
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            return reachable_in (parents_of, descendant).contains (ancestor.hex);
        }

        public Oid next_commit_oid (string seed_text) {
            commit_seq++;
            var cs = new GLib.Checksum (info.object_format == "sha256"
                ? GLib.ChecksumType.SHA256
                : GLib.ChecksumType.SHA1);
            string payload = "%d:%s:%s".printf (commit_seq, head.oid != null ? head.oid.hex : "unborn", seed_text);
            cs.update (payload.data, payload.data.length);
            return Oid.parse (cs.get_string ());
        }

        /** Replaces the status and seeds file contents from it (other sample repositories). */
        public void reseed_from_status (StatusSnapshot new_status) {
            status = new_status;
            head_files.clear ();
            index_files.clear ();
            worktree_files.clear ();
            file_modes.clear ();
            conflict_by_path.clear ();
            dirty_diff_paths.clear ();
            git_files.clear ();
            commit_trees.clear ();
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
                (status != null && status.branch != null) ? status.branch.upstream : null,
                (status != null && status.branch != null) ? status.branch.ahead : 0,
                (status != null && status.branch != null) ? status.branch.behind : 0,
                stashes.size
            );
            status = new StatusSnapshot (br, entries);
        }

        public void trash_worktree_path (string path) {
            worktree_files.unset (path);
            conflict_by_path.unset (path);
            dirty_diff_paths.add (path);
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
        public int fetch_calls { get; private set; default = 0; }
        public int push_calls { get; private set; default = 0; }
        public int pull_calls { get; private set; default = 0; }
        public int clone_calls { get; private set; default = 0; }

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
            fetch_calls = 0;
            push_calls = 0;
            pull_calls = 0;
            clone_calls = 0;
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

        /** Tests: emitted when a backend method starts, before it reads the state. */
        public signal void method_entered (string method);

        private async void async_hop (string method, GLib.Cancellable? c) throws Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            method_entered (method);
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
            string direct_key = path.get_path () ?? "";
            if (states_by_key.has_key (direct_key)) {
                return states_by_key.get (direct_key).info;
            }
            string dotgit_key = path.get_child (".git").get_path () ?? "";
            if (states_by_key.has_key (dotgit_key)) {
                return states_by_key.get (dotgit_key).info;
            }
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
            var copy = new Gee.ArrayList<Ref> ();
            copy.add_all (state_for (r).refs);
            return copy.read_only_view;
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error {
            log_calls++;
            yield async_hop ("log", c);
            var st = state_for (r);
            Gee.Set<string>? selected = null;
            if (q.revisions.size > 0) {
                var combined = new Gee.ArrayList<string> ();
                combined.add_all (q.revisions);
                combined.add_all (q.extra_revisions);
                if (q.include_reflog) {
                    combined.add_all (compute_recyclable (st));
                }
                selected = select_revisions (st, combined);
            }
            Gee.Set<string>? hide_recyclable = null;
            if (q.revisions.size == 0 && !q.include_reflog) {
                hide_recyclable = compute_recyclable (st);
                if (q.extra_revisions.size > 0) {
                    var extra = select_revisions (st, q.extra_revisions);
                    if (extra != null) {
                        hide_recyclable.remove_all (extra);
                    }
                }
            }
            var filtered = new Gee.ArrayList<Commit> ();
            foreach (var cm in st.commits) {
                if (hide_recyclable != null && hide_recyclable.contains (cm.oid.hex)) {
                    continue;
                }
                if (selected != null && !selected.contains (cm.oid.hex)) {
                    continue;
                }
                if (q.paths.size > 0) {
                    var det = st.details_by_oid.get (cm.oid.hex);
                    if (det == null || !matches_any_path (det, q.paths)) {
                        continue;
                    }
                }
                if (q.author != null && q.author.strip () != "") {
                    string needle = q.author.strip ().down ();
                    string haystack = "%s <%s>".printf (cm.author.name, cm.author.email).down ();
                    if (!haystack.contains (needle)) {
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
            if (spec.kind == DiffKind.COMMIT && spec.oid_a != null && st.stash_diffs.has_key (spec.oid_a.hex)) {
                var s_diffs = st.stash_diffs.get (spec.oid_a.hex);
                if (spec.paths.size == 0) {
                    return s_diffs.read_only_view;
                }
                var out_list = new Gee.ArrayList<FileDiff> ();
                foreach (var fd in s_diffs) {
                    string? fp = fd.new_path ?? fd.old_path;
                    if (fp != null && (fp in spec.paths)) {
                        out_list.add (fd);
                    }
                }
                return out_list.read_only_view;
            }
            if (spec.kind == DiffKind.INDEX_VS_HEAD && !has_staged_entry (st, spec.paths)) {
                return new Gee.ArrayList<FileDiff> ();   // nothing staged for these paths
            }
            if (spec.paths.size == 0) {
                if (spec.kind == DiffKind.WORKTREE_VS_INDEX) {
                    var list = new Gee.ArrayList<FileDiff> ();
                    foreach (var fd in st.sample_diffs) {
                        string? p = fd.new_path ?? fd.old_path;
                        if (p == null || !has_unstaged_entry (st, p)) {
                            continue;
                        }
                        if (st.dirty_diff_paths.contains (p)) {
                            var synth = synthesize_diff (st, p, spec.kind, spec.context_lines);
                            if (synth != null) {
                                list.add (synth);
                            }
                        } else {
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
                if (!st.dirty_diff_paths.contains (p)) {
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
                }
                if (!matched_sample) {
                    var synth = synthesize_diff (st, p, spec.kind, spec.context_lines);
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

        private static Gee.ArrayList<GLib.Bytes> split_raw_lines (GLib.Bytes? b, out bool trailing_nl) {
            var lines = new Gee.ArrayList<GLib.Bytes> ();
            trailing_nl = true;
            if (b == null) {
                return lines;
            }
            unowned uint8[] data = b.get_data ();
            if (data.length == 0) {
                return lines;
            }
            trailing_nl = (data[data.length - 1] == '\n');
            int start = 0;
            for (int i = 0; i < data.length; i++) {
                if (data[i] == '\n') {
                    lines.add (new GLib.Bytes (data[start:i]));
                    start = i + 1;
                }
            }
            if (start < data.length) {
                lines.add (new GLib.Bytes (data[start:data.length]));
            }
            return lines;
        }

        private static GLib.Bytes join_raw_lines (Gee.List<GLib.Bytes> lines, bool trailing_nl) {
            if (lines.size == 0) {
                return new GLib.Bytes (new uint8[0]);
            }
            var buf = new GLib.ByteArray ();
            for (int i = 0; i < lines.size; i++) {
                unowned uint8[] ld = lines.get (i).get_data ();
                if (ld.length > 0) {
                    buf.append (ld);
                }
                if (i < lines.size - 1 || trailing_nl) {
                    buf.append ({ (uint8) '\n' });
                }
            }
            return GLib.ByteArray.free_to_bytes ((owned) buf);
        }

        private static NoGit.Core.DiffLine make_diff_line (DiffLineKind kind, int old_ln, int new_ln, GLib.Bytes raw) {
            GLib.Bytes? raw_non_utf8;
            string text = PathUtil.decode_bytes (raw.get_data (), out raw_non_utf8);
            return new NoGit.Core.DiffLine (kind, old_ln, new_ln, text, raw_non_utf8);
        }

        private static FileDiff? synthesize_diff (FakeRepoState st, string path, DiffKind kind, int context_lines) {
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
            string mode = st.file_modes.has_key (path) ? st.file_modes.get (path) : "100644";
            return build_file_diff_from_bytes (path, old_b, new_b, mode, context_lines);
        }

        private static FileDiff? build_file_diff_from_bytes (
            string path,
            GLib.Bytes? old_b,
            GLib.Bytes? new_b,
            string mode,
            int context_lines
        ) {
            if (old_b == null && new_b == null) {
                return null;
            }
            if (old_b != null && new_b != null && old_b.compare (new_b) == 0) {
                return null;
            }

            bool old_nl, new_nl;
            var old_lines = split_raw_lines (old_b, out old_nl);
            var new_lines = split_raw_lines (new_b, out new_nl);

            // Simple LCS DP alignment to emit realistic hunks with context.
            int n = old_lines.size;
            int m = new_lines.size;
            var dp = new int[n + 1, m + 1];
            for (int i = n - 1; i >= 0; i--) {
                for (int j = m - 1; j >= 0; j--) {
                    if (old_lines.get (i).compare (new_lines.get (j)) == 0) {
                        dp[i, j] = dp[i + 1, j + 1] + 1;
                    } else {
                        dp[i, j] = int.max (dp[i + 1, j], dp[i, j + 1]);
                    }
                }
            }

            var ops = new Gee.ArrayList<NoGit.Core.DiffLine> ();
            var has_change = new Gee.ArrayList<bool> ();
            int ii = 0, jj = 0;
            while (ii < n && jj < m) {
                if (old_lines.get (ii).compare (new_lines.get (jj)) == 0) {
                    bool is_last_old = (ii == n - 1);
                    bool is_last_new = (jj == m - 1);
                    if (is_last_old && is_last_new && old_nl != new_nl) {
                        ops.add (make_diff_line (DiffLineKind.REMOVED, ii + 1, -1, old_lines.get (ii)));
                        has_change.add (true);
                        if (!old_nl) {
                            ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                            has_change.add (true);
                        }
                        ops.add (make_diff_line (DiffLineKind.ADDED, -1, jj + 1, new_lines.get (jj)));
                        has_change.add (true);
                        if (!new_nl) {
                            ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                            has_change.add (true);
                        }
                    } else {
                        ops.add (make_diff_line (DiffLineKind.CONTEXT, ii + 1, jj + 1, old_lines.get (ii)));
                        has_change.add (false);
                        if (is_last_old && is_last_new && !old_nl && !new_nl) {
                            ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                            has_change.add (false);
                        }
                    }
                    ii++;
                    jj++;
                } else if (dp[ii + 1, jj] >= dp[ii, jj + 1]) {
                    ops.add (make_diff_line (DiffLineKind.REMOVED, ii + 1, -1, old_lines.get (ii)));
                    has_change.add (true);
                    if (ii == n - 1 && !old_nl) {
                        ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                        has_change.add (true);
                    }
                    ii++;
                } else {
                    ops.add (make_diff_line (DiffLineKind.ADDED, -1, jj + 1, new_lines.get (jj)));
                    has_change.add (true);
                    if (jj == m - 1 && !new_nl) {
                        ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                        has_change.add (true);
                    }
                    jj++;
                }
            }
            while (ii < n) {
                ops.add (make_diff_line (DiffLineKind.REMOVED, ii + 1, -1, old_lines.get (ii)));
                has_change.add (true);
                if (ii == n - 1 && !old_nl) {
                    ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                    has_change.add (true);
                }
                ii++;
            }
            while (jj < m) {
                ops.add (make_diff_line (DiffLineKind.ADDED, -1, jj + 1, new_lines.get (jj)));
                has_change.add (true);
                if (jj == m - 1 && !new_nl) {
                    ops.add (new NoGit.Core.DiffLine (DiffLineKind.NO_NEWLINE_MARKER, -1, -1, "\\ No newline at end of file"));
                    has_change.add (true);
                }
                jj++;
            }

            var hunks = new Gee.ArrayList<Hunk> ();
            var changed_positions = new Gee.ArrayList<int> ();
            for (int idx = 0; idx < ops.size; idx++) {
                if (has_change.get (idx)) {
                    changed_positions.add (idx);
                }
            }
            if (changed_positions.size > 0) {
                int ctx = context_lines >= 0 ? context_lines : 3;
                int run_s = 0;
                while (run_s < changed_positions.size) {
                    int run_e = run_s;
                    while (run_e + 1 < changed_positions.size) {
                        int gap = changed_positions.get (run_e + 1) - changed_positions.get (run_e) - 1;
                        if (ctx < 100000 && gap > ctx * 2) {
                            break;
                        }
                        run_e++;
                    }
                    int ws = (ctx >= 100000) ? 0 : int.max (0, changed_positions.get (run_s) - ctx);
                    int we = (ctx >= 100000) ? ops.size - 1 : int.min (ops.size - 1, changed_positions.get (run_e) + ctx);
                    while (we + 1 < ops.size && ops.get (we + 1).kind == DiffLineKind.NO_NEWLINE_MARKER) {
                        we++;
                    }
                    var sub = new Gee.ArrayList<NoGit.Core.DiffLine> ();
                    int oc = 0, nc = 0, os = -1, ns = -1;
                    for (int k = ws; k <= we; k++) {
                        var dl = ops.get (k);
                        sub.add (dl);
                        if (dl.kind == DiffLineKind.CONTEXT || dl.kind == DiffLineKind.REMOVED) {
                            oc++;
                            if (os < 0) os = dl.old_line;
                        }
                        if (dl.kind == DiffLineKind.CONTEXT || dl.kind == DiffLineKind.ADDED) {
                            nc++;
                            if (ns < 0) ns = dl.new_line;
                        }
                    }
                    hunks.add (new Hunk (os < 0 ? 0 : os, oc, ns < 0 ? 0 : ns, nc, "", sub));
                    run_s = run_e + 1;
                }
            }

            ChangeKind ck = ChangeKind.MODIFIED;
            if (old_b == null) {
                ck = ChangeKind.ADDED;
            } else if (new_b == null) {
                ck = ChangeKind.DELETED;
            }
            return new FileDiff (old_b != null ? path : null, new_b != null ? path : null, ck,
                                 old_b != null ? mode : null, new_b != null ? mode : null,
                                 -1, false, false, hunks);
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
            var copy = new Gee.ArrayList<StashEntry> ();
            copy.add_all (state_for (r).stashes);
            return copy.read_only_view;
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

        private Gee.Set<string> live_reachable_oids (FakeRepoState st) {
            var live = new Gee.HashSet<string> ();
            foreach (var rf in st.refs) {
                if (rf.kind == RefKind.LOCAL_BRANCH || rf.kind == RefKind.REMOTE_BRANCH || rf.kind == RefKind.TAG) {
                    live.add_all (reachable (st, rf.peeled.hex));
                }
            }
            if (st.head != null && !st.head.unborn && st.head.oid != null) {
                live.add_all (reachable (st, st.head.oid.hex));
            }
            foreach (var se in st.stashes) {
                live.add_all (reachable (st, se.oid.hex));
            }
            return live;
        }

        private Gee.Set<string> compute_recyclable (FakeRepoState st) {
            var out_set = new Gee.HashSet<string> ();
            if (st.mutated_reflog_oids.size == 0) {
                return out_set;
            }
            foreach (string hex in st.mutated_reflog_oids) {
                out_set.add_all (reachable (st, hex));
            }
            out_set.remove_all (live_reachable_oids (st));
            return out_set;
        }

        public async Gee.Set<string> recyclable_commits (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("recyclable_commits", c);
            return compute_recyclable (state_for (r));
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

        public async string? read_git_file (RepoInfo r, string name, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("read_git_file", c);
            return state_for (r).git_files.get (name);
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
                st.dirty_diff_paths.add (p);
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
                st.dirty_diff_paths.add (p);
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
                st.dirty_diff_paths.add (p);
            }
            st.rebuild_status ();
        }

        public async Gee.List<string> discard (RepoInfo r, Gee.List<string> paths, bool include_staged, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("discard", c);
            var st = state_for (r);
            var left_untracked = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                st.conflict_by_path.unset (p);
                st.dirty_diff_paths.add (p);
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
            var st = state_for (r);
            var file_diffs = DiffParser.parse_bytes (patch);
            var file_map = (target == ApplyTarget.INDEX) ? st.index_files : st.worktree_files;
            foreach (var fd in file_diffs) {
                string? path = reverse ? (fd.old_path ?? fd.new_path) : (fd.new_path ?? fd.old_path);
                if (path == null) {
                    throw new GitError.FAILED ("Patch has no target path");
                }
                bool creating = (!reverse && fd.kind == ChangeKind.ADDED) || (reverse && fd.kind == ChangeKind.DELETED);
                bool deleting = (!reverse && fd.kind == ChangeKind.DELETED) || (reverse && fd.kind == ChangeKind.ADDED);
                bool trailing_nl = true;
                Gee.ArrayList<GLib.Bytes> cur_lines;
                if (creating) {
                    if (file_map.has_key (path)) {
                        throw new GitError.WOULD_OVERWRITE ("Target already exists: %s", path);
                    }
                    cur_lines = new Gee.ArrayList<GLib.Bytes> ();
                } else {
                    if (!file_map.has_key (path)) {
                        throw new GitError.FAILED ("Patch does not apply: %s is missing", path);
                    }
                    cur_lines = split_raw_lines (file_map.get (path), out trailing_nl);
                }

                int offset = 0;
                foreach (var h in fd.hunks) {
                    var expected = new Gee.ArrayList<GLib.Bytes> ();
                    var replacement = new Gee.ArrayList<GLib.Bytes> ();
                    bool rep_no_nl = false;
                    string last_in = "";
                    foreach (var dl in h.lines) {
                        GLib.Bytes line_bytes = dl.text_bytes ?? new GLib.Bytes (dl.text.data);
                        if (dl.kind == DiffLineKind.CONTEXT) {
                            expected.add (line_bytes);
                            replacement.add (line_bytes);
                            last_in = "both";
                        } else if (dl.kind == DiffLineKind.REMOVED) {
                            if (!reverse) {
                                expected.add (line_bytes);
                                last_in = "exp";
                            } else {
                                replacement.add (line_bytes);
                                last_in = "rep";
                            }
                        } else if (dl.kind == DiffLineKind.ADDED) {
                            if (!reverse) {
                                replacement.add (line_bytes);
                                last_in = "rep";
                            } else {
                                expected.add (line_bytes);
                                last_in = "exp";
                            }
                        } else if (dl.kind == DiffLineKind.NO_NEWLINE_MARKER) {
                            if (last_in == "rep" || last_in == "both") {
                                rep_no_nl = true;
                            }
                        }
                    }

                    int orig_start = reverse ? h.new_start : h.old_start;
                    int pos = (expected.size == 0)
                        ? ((orig_start <= 0) ? 0 : orig_start + offset)
                        : (orig_start - 1 + offset);
                    if (!match_expected_at (cur_lines, expected, pos)) {
                        int found = find_hunk_position (cur_lines, expected, pos);
                        if (found < 0) {
                            throw new GitError.FAILED ("Patch does not apply to %s at line %d", path, orig_start);
                        }
                        pos = found;
                    }
                    bool at_end = (pos + expected.size == cur_lines.size);
                    for (int k = 0; k < expected.size; k++) {
                        cur_lines.remove_at (pos);
                    }
                    for (int k = 0; k < replacement.size; k++) {
                        cur_lines.insert (pos + k, replacement.get (k));
                    }
                    if (at_end || cur_lines.size == replacement.size) {
                        trailing_nl = !rep_no_nl;
                    }
                    offset += replacement.size - expected.size;
                }

                if (deleting && cur_lines.size == 0) {
                    file_map.unset (path);
                } else {
                    file_map.set (path, join_raw_lines (cur_lines, trailing_nl));
                }
                st.conflict_by_path.unset (path);
                st.dirty_diff_paths.add (path);
            }
            st.rebuild_status ();
        }

        private static bool match_expected_at (Gee.List<GLib.Bytes> cur, Gee.List<GLib.Bytes> exp, int pos) {
            if (pos < 0 || pos + exp.size > cur.size) {
                return false;
            }
            for (int k = 0; k < exp.size; k++) {
                if (cur.get (pos + k).compare (exp.get (k)) != 0) {
                    return false;
                }
            }
            return true;
        }

        private static int find_hunk_position (Gee.List<GLib.Bytes> cur, Gee.List<GLib.Bytes> exp, int hint) {
            for (int delta = 1; delta <= cur.size; delta++) {
                if (match_expected_at (cur, exp, hint + delta)) {
                    return hint + delta;
                }
                if (match_expected_at (cur, exp, hint - delta)) {
                    return hint - delta;
                }
            }
            return -1;
        }

        public static string fake_index_oid (GLib.Bytes data) {
            return GLib.Checksum.compute_for_bytes (GLib.ChecksumType.SHA1, data);
        }

        public async string? index_entry_oid (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("index_entry_oid", c);
            var st = state_for (r);
            if (st.conflict_by_path.has_key (path) || !st.index_files.has_key (path)) {
                return null;
            }
            return fake_index_oid (st.index_files.get (path));
        }

        public async void write_index_entry (
            RepoInfo r,
            string path,
            GLib.Bytes content,
            string? expected_oid = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("write_index_entry", c);
            var st = state_for (r);
            if (expected_oid != null) {
                var cur = st.index_files.get (path);
                if (st.conflict_by_path.has_key (path) || cur == null || fake_index_oid (cur) != expected_oid) {
                    throw new GitError.CONFLICT ("The staged content of %s changed since editing started", path);
                }
            }
            st.index_files.set (path, content);
            if (!st.file_modes.has_key (path)) {
                st.file_modes.set (path, "100644");
            }
            st.conflict_by_path.unset (path);
            st.dirty_diff_paths.add (path);
            st.rebuild_status ();
        }

        public GLib.FileType fake_worktree_file_type (RepoInfo r, string path) {
            var st = state_for (r);
            if (st.file_modes.get (path) == "120000" && st.worktree_files.has_key (path)) {
                return GLib.FileType.SYMBOLIC_LINK;
            }
            var cp = SampleData.conflict_panes ();
            if (path == cp.file || st.worktree_files.has_key (path)) {
                return GLib.FileType.REGULAR;
            }
            return GLib.FileType.UNKNOWN;
        }

        public GLib.Bytes? read_fake_worktree (RepoInfo r, string path, out string? etag) {
            var st = state_for (r);
            var bytes = st.worktree_files.get (path);
            if (bytes == null) {
                var cp = SampleData.conflict_panes ();
                if (path == cp.file) {
                    bytes = new GLib.Bytes (cp.working.text.data);
                }
            }
            etag = (bytes != null) ? fake_index_oid (bytes) : null;
            return bytes;
        }

        /** Demo fallback helper when no real working tree directory exists on disk. */
        public string? write_fake_worktree (RepoInfo r, string path, GLib.Bytes content, string? expected_etag = null) {
            var st = state_for (r);
            var cur = st.worktree_files.get (path);
            if (expected_etag != null && (cur == null || fake_index_oid (cur) != expected_etag)) {
                return null;
            }
            st.worktree_files.set (path, content);
            st.dirty_diff_paths.add (path);
            st.rebuild_status ();
            return fake_index_oid (content);
        }

        public async Oid commit (RepoInfo r, CommitRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("commit", c);
            string trimmed_msg = req.message != null ? req.message.strip () : "";
            if (trimmed_msg == "") {
                throw new GitError.FAILED ("Aborting commit due to empty commit message");
            }
            var st = state_for (r);
            string? cfg_name = st.config.get_string ("user.name");
            string? cfg_email = st.config.get_string ("user.email");
            if (cfg_name == null || cfg_name.strip () == "" || cfg_email == null || cfg_email.strip () == "") {
                throw new GitError.FAILED ("Please tell me who you are (user.name / user.email not set)");
            }

            if (req.amend && (st.head.unborn || st.head.oid == null)) {
                throw new GitError.FAILED ("Cannot amend on an unborn branch");
            }

            var now = new GLib.DateTime.now_local ();
            var committer = new Signature (cfg_name.strip (), cfg_email.strip (), now);
            Signature author = committer;
            Commit? amended_commit = null;
            CommitDetails? amended_details = null;
            int amended_idx = -1;
            if (req.amend && st.head.oid != null) {
                for (int i = 0; i < st.commits.size; i++) {
                    if (Oid.equal (st.commits.get (i).oid, st.head.oid)) {
                        amended_commit = st.commits.get (i);
                        amended_idx = i;
                        break;
                    }
                }
                amended_details = st.details_by_oid.get (st.head.oid.hex);
                if (amended_commit != null) {
                    author = amended_commit.author;
                }
            }
            if (req.author != null && req.author.strip () != "") {
                string a = req.author.strip ();
                int lt = a.index_of_char ('<');
                int gt = a.last_index_of_char ('>');
                if (lt <= 0 || gt <= lt + 1) {
                    throw new GitError.FAILED ("Invalid author format: %s", req.author);
                }
                author = new Signature (a.substring (0, lt).strip (), a.substring (lt + 1, gt - lt - 1).strip (), now);
            }

            string final_msg = req.message.chomp ();
            if (req.sign_off) {
                string sob = "Signed-off-by: %s <%s>".printf (committer.name, committer.email);
                if (!final_msg.has_suffix (sob)) {
                    final_msg = "%s\n\n%s".printf (final_msg, sob);
                }
            }

            var new_tree = new Gee.HashMap<string, GLib.Bytes> ();
            if (req.only_paths != null && req.only_paths.size == 0 && req.amend) {
                // Amend the message only: the tree stays HEAD's, the index is not committed.
                foreach (var entry in st.head_files.entries) {
                    new_tree.set (entry.key, entry.value);
                }
            } else if (req.index_paths != null) {
                // Staged content of the selected paths only; other staged changes stay staged.
                foreach (var entry in st.head_files.entries) {
                    new_tree.set (entry.key, entry.value);
                }
                foreach (string p in req.index_paths) {
                    if (st.index_files.has_key (p)) {
                        new_tree.set (p, st.index_files.get (p));
                    } else {
                        new_tree.unset (p);
                    }
                    st.dirty_diff_paths.add (p);
                }
            } else if (req.only_paths != null && req.only_paths.size > 0) {
                foreach (var entry in st.head_files.entries) {
                    new_tree.set (entry.key, entry.value);
                }
                foreach (string p in req.only_paths) {
                    if (st.worktree_files.has_key (p)) {
                        var wb = st.worktree_files.get (p);
                        new_tree.set (p, wb);
                        st.index_files.set (p, wb);
                    } else {
                        new_tree.unset (p);
                        st.index_files.unset (p);
                    }
                    st.conflict_by_path.unset (p);
                    st.dirty_diff_paths.add (p);
                }
            } else {
                foreach (var entry in st.index_files.entries) {
                    new_tree.set (entry.key, entry.value);
                }
            }

            var parents = new Gee.ArrayList<Oid?> ();
            if (req.amend && amended_commit != null) {
                parents.add_all (amended_commit.parents);
            } else if (!st.head.unborn && st.head.oid != null) {
                parents.add (st.head.oid);
            }

            var base_tree = new Gee.HashMap<string, GLib.Bytes> ();
            if (req.amend && amended_commit != null) {
                if (amended_commit.parent_count > 0 && st.commit_trees.has_key (amended_commit.parent_hex (0))) {
                    base_tree = st.commit_trees.get (amended_commit.parent_hex (0));
                } else if (amended_commit.parent_count > 0) {
                    foreach (var entry in st.head_files.entries) {
                        base_tree.set (entry.key, entry.value);
                    }
                }
            } else if (!st.head.unborn) {
                base_tree = st.head_files;
            }

            var changes = new Gee.ArrayList<FileChange> ();
            var all_tree_paths = new Gee.TreeSet<string> ();
            foreach (string p in base_tree.keys) all_tree_paths.add (p);
            foreach (string p in new_tree.keys) all_tree_paths.add (p);
            foreach (string p in all_tree_paths) {
                var ob = base_tree.get (p);
                var nb = new_tree.get (p);
                if (ob == null && nb != null) {
                    changes.add (new FileChange (ChangeKind.ADDED, p, null, 0, 1, 0, false, "000000", "100644"));
                } else if (ob != null && nb == null) {
                    changes.add (new FileChange (ChangeKind.DELETED, p, null, 0, 0, 1, false, "100644", "000000"));
                } else if (ob != null && nb != null && ob.compare (nb) != 0) {
                    changes.add (new FileChange (ChangeKind.MODIFIED, p, null, 0, 1, 1, false, "100644", "100644"));
                }
            }
            if (req.amend && amended_details != null && (amended_commit == null || amended_commit.parent_count == 0 ||
                !st.commit_trees.has_key (amended_commit.parent_hex (0)))) {
                foreach (var old_ch in amended_details.changes) {
                    bool seen = false;
                    foreach (var ch in changes) {
                        if (ch.path == old_ch.path) {
                            seen = true;
                            break;
                        }
                    }
                    if (!seen) {
                        changes.add (old_ch);
                    }
                }
            }
            if (!req.amend && changes.size == 0) {
                throw new GitError.FAILED ("nothing to commit");
            }

            Oid new_oid = st.next_commit_oid (final_msg);
            int nl = final_msg.index_of_char ('\n');
            string subject = (nl >= 0) ? final_msg.substring (0, nl) : final_msg;
            string body = (nl >= 0) ? final_msg.substring (nl + 1).strip () : "";
            var new_commit = new Commit (new_oid, parents, author, committer, subject);
            var new_details = new CommitDetails (new_commit, final_msg, body, changes,
                parents.size > 0 ? parents.get (0) : null);

            Oid? prev_head = st.head.oid;
            if (prev_head != null) {
                st.mutated_reflog_oids.add (prev_head.hex);
            }
            st.mutated_reflog_oids.add (new_oid.hex);
            st.commits.insert (0, new_commit);
            ensure_head_tree_saved (st);
            st.details_by_oid.set (new_oid.hex, new_details);
            st.commit_trees.set (new_oid.hex, new_tree);
            st.reflog_entries.insert (0, new ReflogEntry (
                new_oid, prev_head, "HEAD",
                req.amend ? ("commit (amend): " + subject) : ("commit: " + subject),
                committer
            ));

            st.head_files.clear ();
            foreach (var entry in new_tree.entries) {
                st.head_files.set (entry.key, entry.value);
            }

            st.head = new HeadInfo (st.head.branch, new_oid, st.head.detached, false);
            if (!st.head.detached && st.head.branch != null) {
                string full_ref = "refs/heads/" + st.head.branch;
                bool updated = false;
                for (int i = 0; i < st.refs.size; i++) {
                    var rf = st.refs.get (i);
                    if (rf.full_name == full_ref) {
                        st.refs.set (i, new Ref (rf.full_name, rf.short_name, rf.kind,
                            new_oid, new_oid, true, rf.symref_target, rf.upstream, rf.remote_name));
                        updated = true;
                        break;
                    }
                }
                if (!updated) {
                    st.refs.add (new Ref (full_ref, st.head.branch, RefKind.LOCAL_BRANCH,
                        new_oid, new_oid, true));
                }
            }

            st.git_files.unset ("MERGE_MSG");
            st.state = RepoState.CLEAN;
            st.recompute_upstream_counts ();
            st.rebuild_status ();
            return new_oid;
        }

        private static bool same_bytes (GLib.Bytes? a, GLib.Bytes? b) {
            if (a == b) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return a.compare (b) == 0;
        }

        private void ensure_head_tree_saved (FakeRepoState st) {
            if (st.head.oid != null && !st.commit_trees.has_key (st.head.oid.hex)) {
                var snapshot = new Gee.HashMap<string, GLib.Bytes> ();
                foreach (var entry in st.head_files.entries) {
                    snapshot.set (entry.key, entry.value);
                }
                st.commit_trees.set (st.head.oid.hex, snapshot);
            }
        }

        private Gee.List<string> checkout_conflicts (FakeRepoState st, Oid target_oid) {
            var conflicts = new Gee.ArrayList<string> ();
            if (st.head.oid != null && Oid.equal (st.head.oid, target_oid)) {
                return conflicts;
            }
            var target_tree = st.commit_trees.get (target_oid.hex);
            var changed_in_target = new Gee.HashSet<string> ();
            var det = st.details_by_oid.get (target_oid.hex);
            if (det != null) {
                foreach (var ch in det.changes) {
                    changed_in_target.add (ch.path);
                }
            }
            if (st.head.oid != null) {
                var head_det = st.details_by_oid.get (st.head.oid.hex);
                if (head_det != null) {
                    foreach (var ch in head_det.changes) {
                        changed_in_target.add (ch.path);
                    }
                }
            }

            foreach (string p in st.path_order) {
                bool tracked = st.head_files.has_key (p) || st.index_files.has_key (p);
                bool idx_dirty = !same_bytes (st.head_files.get (p), st.index_files.get (p));
                bool wt_dirty = !same_bytes (st.index_files.get (p), st.worktree_files.get (p));
                if (!tracked && st.worktree_files.has_key (p)) {
                    // Untracked file would be overwritten if present in target tree.
                    if (target_tree != null && target_tree.has_key (p)) {
                        conflicts.add (p);
                    }
                    continue;
                }
                if (!idx_dirty && !wt_dirty) {
                    continue;
                }
                if (target_tree != null) {
                    if (!target_tree.has_key (p) || !same_bytes (st.head_files.get (p), target_tree.get (p))) {
                        conflicts.add (p);
                    }
                } else if (p in changed_in_target) {
                    conflicts.add (p);
                }
            }
            return conflicts;
        }

        private void ensure_checkout_allowed (FakeRepoState st, Oid target_oid) throws GitError {
            if (st.conflict_by_path.size > 0) {
                throw new GitError.CONFLICT ("You need to resolve your current index first");
            }
            ensure_head_tree_saved (st);
            var overwrite = checkout_conflicts (st, target_oid);
            if (overwrite.size > 0) {
                throw new GitError.WOULD_OVERWRITE ("%s", format_overwrite_error (st, overwrite));
            }
        }

        private void apply_checkout (FakeRepoState st, Oid target_oid, string? branch_name, bool detached) throws GitError {
            ensure_checkout_allowed (st, target_oid);

            bool moving_commit = (st.head.oid == null || !Oid.equal (st.head.oid, target_oid));
            var target_tree = st.commit_trees.get (target_oid.hex);
            if (moving_commit && target_tree != null) {
                // Keep untracked files and clean local modifications on unaffected paths.
                var next_head = new Gee.HashMap<string, GLib.Bytes> ();
                var next_idx = new Gee.HashMap<string, GLib.Bytes> ();
                var next_wt = new Gee.HashMap<string, GLib.Bytes> ();
                foreach (var entry in target_tree.entries) {
                    string p = entry.key;
                    next_head.set (p, entry.value);
                    bool dirty = !same_bytes (st.head_files.get (p), st.index_files.get (p))
                        || !same_bytes (st.index_files.get (p), st.worktree_files.get (p));
                    if (dirty && same_bytes (st.head_files.get (p), entry.value)) {
                        if (st.index_files.has_key (p)) next_idx.set (p, st.index_files.get (p));
                        if (st.worktree_files.has_key (p)) next_wt.set (p, st.worktree_files.get (p));
                    } else {
                        next_idx.set (p, entry.value);
                        next_wt.set (p, entry.value);
                    }
                    st.dirty_diff_paths.add (p);
                }
                foreach (var entry in st.worktree_files.entries) {
                    if (!st.head_files.has_key (entry.key) && !st.index_files.has_key (entry.key) && !next_wt.has_key (entry.key)) {
                        next_wt.set (entry.key, entry.value);
                    }
                }
                st.head_files.clear ();
                st.head_files.set_all (next_head);
                st.index_files.clear ();
                st.index_files.set_all (next_idx);
                st.worktree_files.clear ();
                st.worktree_files.set_all (next_wt);
            }

            string? head_ref = (!detached && branch_name != null) ? ("refs/heads/" + branch_name) : null;
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                bool now_head = (head_ref != null && rf.full_name == head_ref);
                if (rf.is_head != now_head) {
                    st.refs.set (i, new Ref (
                        rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled,
                        now_head, rf.symref_target, rf.upstream, rf.remote_name
                    ));
                }
            }
            st.head = new HeadInfo (branch_name, target_oid, detached, false);
            st.rebuild_status ();
        }

        private static Ref? find_ref (FakeRepoState st, string name, RefKind? kind = null) {
            foreach (var rf in st.refs) {
                if (kind != null && rf.kind != kind) {
                    continue;
                }
                if (rf.full_name == name || rf.short_name == name) {
                    return rf;
                }
            }
            return null;
        }

        public async void create_branch (RepoInfo r, string name, string start, bool checkout, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("create_branch", c);
            string? err = RefNameRules.validate_branch_name (name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            var st = state_for (r);
            if (find_ref (st, "refs/heads/" + name, RefKind.LOCAL_BRANCH) != null) {
                throw new GitError.BRANCH_EXISTS ("A branch named '%s' already exists", name);
            }
            string start_ref = start.strip ();
            if (st.head.unborn && checkout && start_ref == "") {
                if (st.conflict_by_path.size > 0) {
                    throw new GitError.CONFLICT ("You need to resolve your current index first");
                }
                st.head = new HeadInfo (name, null, false, true);
                st.rebuild_status ();
                return;
            }
            if (start_ref == "") {
                start_ref = "HEAD";
            }
            Oid? target_oid = resolve (st, start_ref);
            if (target_oid == null) {
                throw new GitError.NOT_FOUND ("Not a valid commit or reference: '%s'", start_ref);
            }
            if (checkout) {
                ensure_checkout_allowed (st, target_oid);
            }
            st.refs.add (new Ref ("refs/heads/" + name, name, RefKind.LOCAL_BRANCH, target_oid, target_oid, false));
            if (checkout) {
                apply_checkout (st, target_oid, name, false);
            }
        }

        private static string format_overwrite_error (FakeRepoState st, Gee.List<string> paths) {
            var tracked = new Gee.ArrayList<string> ();
            var untracked = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (!st.head_files.has_key (p) && !st.index_files.has_key (p) && st.worktree_files.has_key (p)) {
                    untracked.add (p);
                } else {
                    tracked.add (p);
                }
            }
            var sb = new GLib.StringBuilder ();
            if (tracked.size > 0) {
                sb.append ("error: Your local changes to the following files would be overwritten by checkout:\n\t");
                sb.append (string.joinv ("\n\t", tracked.to_array ()));
                sb.append ("\nPlease commit your changes or stash them before you switch branches.\n");
            }
            if (untracked.size > 0) {
                sb.append ("error: The following untracked working tree files would be overwritten by checkout:\n\t");
                sb.append (string.joinv ("\n\t", untracked.to_array ()));
                sb.append ("\nPlease move or remove them before you switch branches.\n");
            }
            sb.append ("Aborting");
            return sb.str;
        }

        public async void switch_to (RepoInfo r, SwitchTarget target, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("switch_to", c);
            var st = state_for (r);
            if (target.local_branch != null) {
                var rf = find_ref (st, target.local_branch, RefKind.LOCAL_BRANCH);
                if (rf == null) {
                    throw new GitError.NOT_FOUND ("Unknown local branch '%s'", target.local_branch);
                }
                apply_checkout (st, rf.peeled, rf.short_name, false);
            } else if (target.remote_branch != null) {
                var rf = find_ref (st, target.remote_branch, RefKind.REMOTE_BRANCH);
                if (rf == null) {
                    throw new GitError.NOT_FOUND ("Unknown remote branch '%s'", target.remote_branch);
                }
                string local_name = (target.new_local_name != null && target.new_local_name.strip () != "")
                    ? target.new_local_name.strip ()
                    : strip_remote_prefix (rf);
                string? err = RefNameRules.validate_branch_name (local_name);
                if (err != null) {
                    throw new GitError.INVALID_REF_NAME ("%s", err);
                }
                if (find_ref (st, "refs/heads/" + local_name, RefKind.LOCAL_BRANCH) != null) {
                    throw new GitError.BRANCH_EXISTS ("A branch named '%s' already exists", local_name);
                }
                ensure_checkout_allowed (st, rf.peeled);
                st.refs.add (new Ref (
                    "refs/heads/" + local_name,
                    local_name,
                    RefKind.LOCAL_BRANCH,
                    rf.peeled,
                    rf.peeled,
                    false,
                    null,
                    new UpstreamTrack (rf.full_name, 0, 0, false)
                ));
                apply_checkout (st, rf.peeled, local_name, false);
            } else if (target.commit != null) {
                if (!st.details_by_oid.has_key (target.commit.hex) && !st.commit_trees.has_key (target.commit.hex)) {
                    throw new GitError.NOT_FOUND ("Unknown commit '%s'", target.commit.hex);
                }
                apply_checkout (st, target.commit, null, true);
            } else {
                throw new GitError.FAILED ("No switch target specified");
            }
        }

        private static string strip_remote_prefix (Ref rf) {
            if (rf.remote_name != null && rf.short_name.has_prefix (rf.remote_name + "/")) {
                return rf.short_name.substring (rf.remote_name.length + 1);
            }
            int slash = rf.short_name.index_of_char ('/');
            return slash > 0 ? rf.short_name.substring (slash + 1) : rf.short_name;
        }

        public async void rename_branch (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("rename_branch", c);
            string? err = RefNameRules.validate_branch_name (new_name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            var st = state_for (r);
            int idx = -1;
            Ref? old_ref = null;
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.LOCAL_BRANCH && (rf.short_name == old_name || rf.full_name == old_name)) {
                    idx = i;
                    old_ref = rf;
                    break;
                }
            }
            if (old_ref == null || idx < 0) {
                throw new GitError.NOT_FOUND ("Branch '%s' not found", old_name);
            }
            if (new_name != old_ref.short_name && find_ref (st, "refs/heads/" + new_name, RefKind.LOCAL_BRANCH) != null) {
                throw new GitError.BRANCH_EXISTS ("A branch named '%s' already exists", new_name);
            }
            st.refs.set (idx, new Ref (
                "refs/heads/" + new_name,
                new_name,
                RefKind.LOCAL_BRANCH,
                old_ref.target,
                old_ref.peeled,
                old_ref.is_head,
                old_ref.symref_target,
                old_ref.upstream,
                old_ref.remote_name
            ));
            if (old_ref.is_head) {
                st.head = new HeadInfo (new_name, st.head.oid, false, false);
                st.rebuild_status ();
            }
        }

        public async void delete_branch (RepoInfo r, string name, bool force, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("delete_branch", c);
            var st = state_for (r);
            if (!st.head.detached && st.head.branch == name) {
                throw new GitError.FAILED ("Cannot delete branch '%s' checked out at worktree", name);
            }
            int idx = -1;
            Ref? target = null;
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.LOCAL_BRANCH && (rf.short_name == name || rf.full_name == name)) {
                    idx = i;
                    target = rf;
                    break;
                }
            }
            if (target == null || idx < 0) {
                throw new GitError.NOT_FOUND ("Branch '%s' not found", name);
            }
            if (!force) {
                string? check_ref = null;
                if (target.upstream != null && target.upstream.upstream_ref != "") {
                    if (resolve (st, target.upstream.upstream_ref) != null) {
                        check_ref = target.upstream.upstream_ref;
                    }
                }
                if (check_ref == null && st.head.oid != null) {
                    check_ref = "HEAD";
                }
                if (check_ref != null) {
                    var reach = reachable (st, check_ref);
                    if (!(target.peeled.hex in reach)) {
                        throw new GitError.NOT_FULLY_MERGED (
                            "error: the branch '%s' is not fully merged.", target.short_name
                        );
                    }
                }
            }
            st.refs.remove_at (idx);
        }

        public async void create_tag (RepoInfo r, string name, string target, string? message, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("create_tag", c);
            string? err = RefNameRules.validate_tag_name (name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            var st = state_for (r);
            if (find_ref (st, "refs/tags/" + name, RefKind.TAG) != null) {
                throw new GitError.FAILED ("fatal: tag '%s' already exists", name);
            }
            string tgt = (target.strip () != "") ? target.strip () : "HEAD";
            Oid? peeled = resolve (st, tgt);
            if (peeled == null) {
                throw new GitError.NOT_FOUND ("fatal: Failed to resolve '%s' as a valid ref.", tgt);
            }
            bool annotated = (message != null && message.strip () != "");
            Oid obj_oid = annotated ? st.next_commit_oid ("tag:" + name + ":" + message) : peeled;
            st.refs.add (new Ref ("refs/tags/" + name, name, RefKind.TAG, obj_oid, peeled, false));
        }

        public async void delete_tag (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("delete_tag", c);
            var st = state_for (r);
            int idx = -1;
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.TAG && (rf.short_name == name || rf.full_name == name)) {
                    idx = i;
                    break;
                }
            }
            if (idx < 0) {
                throw new GitError.NOT_FOUND ("error: tag '%s' not found.", name);
            }
            st.refs.remove_at (idx);
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_push", c);
            var st = state_for (r);
            bool any_dirty = false;
            bool has_untracked = false;
            foreach (var e in st.status.entries) {
                if (e.worktree_status == FileStatus.UNTRACKED) {
                    has_untracked = true;
                    if (include_untracked) {
                        any_dirty = true;
                        break;
                    }
                } else {
                    any_dirty = true;
                    break;
                }
            }
            if (!any_dirty) {
                if (has_untracked && !include_untracked) {
                    throw new GitError.NOTHING_TO_COMMIT (
                        "Nothing to stash — only untracked files changed; tick 'Include untracked files'."
                    );
                }
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — working tree is clean.");
            }
            var oid = st.next_commit_oid ("stash:" + (message ?? ""));
            string msg = (message != null && message.strip () != "")
                ? message.strip ()
                : "WIP on %s".printf (st.head.branch ?? "HEAD");
            var shifted = new Gee.ArrayList<StashEntry> ();
            var now = new GLib.DateTime.now_local ();
            shifted.add (new StashEntry (0, oid, msg, now));
            foreach (var existing in st.stashes) {
                shifted.add (new StashEntry (existing.index + 1, existing.oid, existing.message, existing.when));
            }
            st.stashes.clear ();
            st.stashes.add_all (shifted);

            var snap = new FakeRepoState.FakeStashSnapshot ();
            snap.base_oid = st.head.oid;
            foreach (var entry in st.head_files.entries) {
                snap.base_files.set (entry.key, entry.value);
            }
            var s_changes = new Gee.ArrayList<FileChange> ();
            var s_diffs = new Gee.ArrayList<FileDiff> ();

            var wt_copy = new Gee.ArrayList<string> ();
            wt_copy.add_all (st.path_order);
            foreach (string p in wt_copy) {
                bool in_head = st.head_files.has_key (p);
                bool in_idx = st.index_files.has_key (p);
                bool in_wt = st.worktree_files.has_key (p);
                string mode = st.file_modes.has_key (p) ? st.file_modes.get (p) : "100644";
                if (!in_head && !in_idx) {
                    if (include_untracked && in_wt) {
                        var wb = st.worktree_files.get (p);
                        snap.untracked_files.set (p, wb);
                        s_changes.add (new FileChange (ChangeKind.ADDED, p, null, 0, 1, 0, false, "", mode));
                        var fd = build_file_diff_from_bytes (p, null, wb, mode, 3);
                        if (fd != null) s_diffs.add (fd);
                        st.worktree_files.unset (p);
                        st.dirty_diff_paths.add (p);
                    }
                    continue;
                }
                var head_b = st.head_files.get (p);
                var wt_b = st.worktree_files.get (p);
                if (!same_bytes (head_b, wt_b) || !same_bytes (head_b, st.index_files.get (p))) {
                    if (wt_b != null) {
                        snap.wt_files.set (p, wt_b);
                    } else if (in_head) {
                        snap.deleted_files.add (p);
                    }
                    ChangeKind ck = !in_head ? ChangeKind.ADDED : (wt_b == null ? ChangeKind.DELETED : ChangeKind.MODIFIED);
                    s_changes.add (new FileChange (
                        ck, p, null, 0, wt_b != null ? 1 : 0, in_head ? 1 : 0, false,
                        in_head ? mode : "", wt_b != null ? mode : ""
                    ));
                    var fd = build_file_diff_from_bytes (p, head_b, wt_b, mode, 3);
                    if (fd != null) s_diffs.add (fd);
                }
                if (keep_index && in_idx) {
                    st.worktree_files.set (p, st.index_files.get (p));
                } else if (in_head) {
                    st.index_files.set (p, st.head_files.get (p));
                    st.worktree_files.set (p, st.head_files.get (p));
                } else {
                    st.index_files.unset (p);
                    st.worktree_files.unset (p);
                }
                st.dirty_diff_paths.add (p);
            }
            st.stash_snapshots.set (oid.hex, snap);
            st.stash_diffs.set (oid.hex, s_diffs);
            var parents = new Gee.ArrayList<Oid?> ();
            if (st.head.oid != null) parents.add (st.head.oid);
            var sig = new Signature ("Fake User", "fake@example.com", now);
            var scm = new Commit (oid, parents, sig, sig, msg);
            st.details_by_oid.set (oid.hex, new CommitDetails (scm, msg, "", s_changes, st.head.oid));
            st.rebuild_status ();
        }

        private static void check_stash_target (FakeRepoState st, int index, Oid? expected_oid) throws GitError {
            if (index < 0 || index >= st.stashes.size) {
                if (expected_oid != null) {
                    throw new GitError.CONFLICT ("The stash list changed; refresh and try again.");
                }
                throw new GitError.NOT_FOUND ("fatal: log for 'stash' only has %d entries", st.stashes.size);
            }
            if (expected_oid != null && !Oid.equal (st.stashes.get (index).oid, expected_oid)) {
                throw new GitError.CONFLICT ("The stash list changed; refresh and try again.");
            }
        }

        public async OpStatus stash_apply (RepoInfo r, int index, bool pop, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            yield async_hop ("stash_apply", c);
            var st = state_for (r);
            check_stash_target (st, index, expected_oid);
            var entry = st.stashes.get (index);
            var snap = st.stash_snapshots.get (entry.oid.hex);
            if (snap != null) {
                var overwrite = new Gee.ArrayList<string> ();
                foreach (string p in snap.wt_files.keys) {
                    if (!same_bytes (st.index_files.get (p), st.worktree_files.get (p))) {
                        overwrite.add (p);
                    }
                }
                foreach (string p in snap.deleted_files) {
                    if (!same_bytes (st.index_files.get (p), st.worktree_files.get (p))) {
                        overwrite.add (p);
                    }
                }
                if (overwrite.size > 0) {
                    throw new GitError.WOULD_OVERWRITE (
                        "error: Your local changes to the following files would be overwritten by merge:\n\t%s\nPlease commit your changes or stash them before you merge.\nAborting",
                        join_strings (overwrite, "\n\t")
                    );
                }
                var untr_collisions = new Gee.ArrayList<string> ();
                foreach (string up in snap.untracked_files.keys) {
                    if (st.worktree_files.has_key (up)) {
                        untr_collisions.add (up);
                    }
                }
                var conflicted = new Gee.ArrayList<string> ();
                foreach (var me in snap.wt_files.entries) {
                    string p = me.key;
                    var orig = snap.base_files.get (p);
                    var cur_head = st.head_files.get (p);
                    if (!(p in st.path_order)) {
                        st.path_order.add (p);
                    }
                    if (!same_bytes (orig, cur_head) && !same_bytes (cur_head, me.value)) {
                        conflicted.add (p);
                        st.conflict_by_path.set (p, ConflictKind.BOTH_MODIFIED);
                        GLib.Bytes? unused_raw = null;
                        string cur_txt = cur_head != null ? PathUtil.decode_bytes (cur_head.get_data (), out unused_raw) : "";
                        string stash_txt = PathUtil.decode_bytes (me.value.get_data (), out unused_raw);
                        string marked = "<<<<<<< Updated upstream\n%s=======\n%s>>>>>>> Stashed changes\n".printf (
                            cur_txt, stash_txt
                        );
                        st.worktree_files.set (p, new GLib.Bytes (marked.data));
                    } else {
                        st.worktree_files.set (p, me.value);
                    }
                    st.dirty_diff_paths.add (p);
                }
                foreach (string dp in snap.deleted_files) {
                    st.worktree_files.unset (dp);
                    st.dirty_diff_paths.add (dp);
                }
                if (conflicted.size > 0) {
                    st.rebuild_status ();
                    throw new GitError.STASH_CONFLICT (
                        "CONFLICT (content): Merge conflict in %s\nThe stash entry is kept in case you need it again.",
                        join_strings (conflicted, ", ")
                    );
                }
                if (untr_collisions.size > 0) {
                    st.rebuild_status ();
                    throw new GitError.STASH_UNTRACKED_EXISTS (
                        "Tracked changes were applied, but these untracked files already exist and were not restored: %s. The stash was kept.",
                        join_strings (untr_collisions, ", ")
                    );
                }
                foreach (var ue in snap.untracked_files.entries) {
                    if (!(ue.key in st.path_order)) st.path_order.add (ue.key);
                    st.worktree_files.set (ue.key, ue.value);
                    st.dirty_diff_paths.add (ue.key);
                }
                st.rebuild_status ();
            }
            if (pop) {
                remove_and_reindex_stash (st, index);
            }
            return OpStatus.OK;
        }

        public async void stash_drop (RepoInfo r, int index, GLib.Cancellable? c = null, Oid? expected_oid = null) throws GLib.Error {
            yield async_hop ("stash_drop", c);
            var st = state_for (r);
            check_stash_target (st, index, expected_oid);
            remove_and_reindex_stash (st, index);
        }

        private static string join_strings (Gee.List<string> items, string sep) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < items.size; i++) {
                if (i > 0) sb.append (sep);
                sb.append (items.get (i));
            }
            return sb.str;
        }

        private static void remove_and_reindex_stash (FakeRepoState st, int index) {
            st.stashes.remove_at (index);
            var reindexed = new Gee.ArrayList<StashEntry> ();
            for (int i = 0; i < st.stashes.size; i++) {
                var e = st.stashes.get (i);
                reindexed.add (new StashEntry (i, e.oid, e.message, e.when));
            }
            st.stashes.clear ();
            st.stashes.add_all (reindexed);
            st.rebuild_status ();
        }

        private static Commit? find_commit (FakeRepoState st, string hex) {
            foreach (var cm in st.commits) {
                if (cm.oid.hex == hex) {
                    return cm;
                }
            }
            return null;
        }

        private static void record_head_move (FakeRepoState st, Oid? old_oid, Oid target_oid, string action_msg, Signature sig) {
            if (old_oid != null) {
                st.mutated_reflog_oids.add (old_oid.hex);
            }
            st.mutated_reflog_oids.add (target_oid.hex);
            st.reflog_entries.insert (0, new ReflogEntry (target_oid, old_oid, "HEAD", action_msg, sig));
        }

        private static void set_head_and_branch_target (FakeRepoState st, Oid new_oid) {
            string? branch_name = st.head.detached ? null : st.head.branch;
            st.head = new HeadInfo (branch_name, new_oid, st.head.detached, false);
            if (!st.head.detached && branch_name != null) {
                string full_ref = "refs/heads/" + branch_name;
                for (int i = 0; i < st.refs.size; i++) {
                    var rf = st.refs.get (i);
                    if (rf.full_name == full_ref) {
                        st.refs.set (i, new Ref (
                            rf.full_name, rf.short_name, rf.kind, new_oid, new_oid,
                            true, rf.symref_target, rf.upstream, rf.remote_name
                        ));
                        break;
                    }
                }
            }
        }

        public async void reset (RepoInfo r, Oid target, ResetMode mode, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("reset", c);
            var st = state_for (r);
            Commit? target_cm = find_commit (st, target.hex);
            if (target_cm == null) {
                throw new GitError.NOT_FOUND ("fatal: Could not parse object '%s'", target.hex);
            }
            ensure_head_tree_saved (st);
            Oid? old_head = st.head.oid;
            var old_tracked = new Gee.HashSet<string> ();
            foreach (string k in st.head_files.keys) {
                old_tracked.add (k);
            }
            foreach (string k in st.index_files.keys) {
                old_tracked.add (k);
            }
            foreach (string k in st.conflict_by_path.keys) {
                old_tracked.add (k);
            }

            var target_tree = st.commit_trees.get (target.hex);
            if (target_tree != null) {
                st.head_files.clear ();
                foreach (var entry in target_tree.entries) {
                    if (!(entry.key in st.path_order)) {
                        st.path_order.add (entry.key);
                    }
                    st.head_files.set (entry.key, entry.value);
                    st.dirty_diff_paths.add (entry.key);
                }
                foreach (string p in st.path_order) {
                    if (!target_tree.has_key (p)) {
                        st.dirty_diff_paths.add (p);
                    }
                }
            }

            if (mode == ResetMode.MIXED || mode == ResetMode.HARD) {
                st.index_files.clear ();
                foreach (var entry in st.head_files.entries) {
                    st.index_files.set (entry.key, entry.value);
                }
            }
            if (mode == ResetMode.HARD) {
                var next_wt = new Gee.HashMap<string, GLib.Bytes> ();
                foreach (var entry in st.worktree_files.entries) {
                    // Keep untracked files untouched during hard reset, like real git.
                    if (!old_tracked.contains (entry.key)) {
                        next_wt.set (entry.key, entry.value);
                    }
                }
                foreach (var entry in st.head_files.entries) {
                    next_wt.set (entry.key, entry.value);
                }
                st.worktree_files.clear ();
                st.worktree_files.set_all (next_wt);
            }
            st.conflict_by_path.clear ();
            st.git_files.unset ("MERGE_MSG");
            st.state = RepoState.CLEAN;
            set_head_and_branch_target (st, target);
            var sig = new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_local ());
            record_head_move (st, old_head, target, "reset: moving to " + target.short_hex (), sig);
            st.rebuild_status ();
        }

        public async OpStatus revert (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("revert", c);
            var st = state_for (r);
            if (st.state != RepoState.CLEAN || st.conflict_by_path.size > 0) {
                throw new GitError.CONFLICT ("error: Reverting is not possible because you have unmerged files.");
            }
            Commit? target_cm = find_commit (st, commit.hex);
            if (target_cm == null) {
                throw new GitError.NOT_FOUND ("fatal: bad revision '%s'", commit.hex);
            }
            if (target_cm.parents.size > 1) {
                throw new GitError.FAILED ("error: commit %s is a merge but no -m option was given.", commit.short_hex ());
            }
            ensure_head_tree_saved (st);

            var target_tree = st.commit_trees.get (commit.hex);
            Gee.HashMap<string, GLib.Bytes>? parent_tree = null;
            if (target_cm.parents.size == 0) {
                parent_tree = new Gee.HashMap<string, GLib.Bytes> ();
            } else {
                parent_tree = st.commit_trees.get (target_cm.parents.get (0).hex);
            }

            var reverse_changes = new Gee.ArrayList<string> ();
            var all_rev_paths = new Gee.TreeSet<string> ();
            if (target_tree != null && parent_tree != null) {
                foreach (string p in target_tree.keys) all_rev_paths.add (p);
                foreach (string p in parent_tree.keys) all_rev_paths.add (p);
                foreach (string p in all_rev_paths) {
                    if (!same_bytes (target_tree.get (p), parent_tree.get (p))) {
                        reverse_changes.add (p);
                    }
                }
            }
            if (reverse_changes.size == 0) {
                throw new GitError.NOTHING_TO_COMMIT ("nothing to commit, working tree clean");
            }

            var overwrite = new Gee.ArrayList<string> ();
            foreach (string p in reverse_changes) {
                if (!same_bytes (st.head_files.get (p), st.index_files.get (p))
                    || !same_bytes (st.index_files.get (p), st.worktree_files.get (p))) {
                    overwrite.add (p);
                }
            }
            if (overwrite.size > 0) {
                throw new GitError.WOULD_OVERWRITE (
                    "error: your local changes to the following files would be overwritten by revert:\n\t%s\nPlease commit your changes or stash them before you revert.",
                    join_strings (overwrite, "\n\t")
                );
            }

            var next_tree = new Gee.HashMap<string, GLib.Bytes> ();
            foreach (var e in st.head_files.entries) {
                next_tree.set (e.key, e.value);
            }
            var conflicted = new Gee.ArrayList<string> ();
            var changes = new Gee.ArrayList<FileChange> ();
            GLib.Bytes? unused_raw = null;

            foreach (string p in reverse_changes) {
                var t_b = target_tree.get (p);
                var p_b = parent_tree.get (p);
                var cur_b = st.head_files.get (p);
                if (!(p in st.path_order)) {
                    st.path_order.add (p);
                }
                if (!same_bytes (cur_b, t_b) && !same_bytes (cur_b, p_b)) {
                    conflicted.add (p);
                    st.conflict_by_path.set (p, ConflictKind.BOTH_MODIFIED);
                    string cur_txt = cur_b != null ? PathUtil.decode_bytes (cur_b.get_data (), out unused_raw) : "";
                    string rev_txt = p_b != null ? PathUtil.decode_bytes (p_b.get_data (), out unused_raw) : "";
                    string marked = "<<<<<<< HEAD\n%s=======\n%s>>>>>>> parent of %s (%s)\n".printf (
                        cur_txt, rev_txt, target_cm.oid.short_hex (), target_cm.subject
                    );
                    st.worktree_files.set (p, new GLib.Bytes (marked.data));
                    st.dirty_diff_paths.add (p);
                } else {
                    if (p_b != null) {
                        st.index_files.set (p, p_b);
                        st.worktree_files.set (p, p_b);
                        next_tree.set (p, p_b);
                        changes.add (new FileChange (
                            cur_b == null ? ChangeKind.ADDED : ChangeKind.MODIFIED,
                            p, null, 0, 1, cur_b == null ? 0 : 1, false,
                            cur_b == null ? "000000" : "100644", "100644"
                        ));
                    } else {
                        st.index_files.unset (p);
                        st.worktree_files.unset (p);
                        next_tree.unset (p);
                        changes.add (new FileChange (ChangeKind.DELETED, p, null, 0, 0, 1, false, "100644", "000000"));
                    }
                    st.dirty_diff_paths.add (p);
                }
            }

            string revert_msg = "Revert \"%s\"\n\nThis reverts commit %s.\n".printf (target_cm.subject, commit.hex);
            if (conflicted.size > 0) {
                st.git_files.set ("MERGE_MSG", revert_msg);
                st.state = RepoState.REVERTING;
                st.rebuild_status ();
                return OpStatus.CONFLICTS;
            }

            Oid? old_head = st.head.oid;
            var parents = new Gee.ArrayList<Oid?> ();
            if (old_head != null) {
                parents.add (old_head);
            }
            var now = new GLib.DateTime.now_utc ();
            var sig = new Signature ("Fake User", "fake@example.com", now);
            Oid new_oid = st.next_commit_oid (revert_msg);
            string subj = "Revert \"%s\"".printf (target_cm.subject);
            var new_cm = new Commit (new_oid, parents, sig, sig, subj);
            var new_det = new CommitDetails (new_cm, revert_msg, "This reverts commit %s.".printf (commit.hex), changes, old_head);
            st.commits.insert (0, new_cm);
            st.details_by_oid.set (new_oid.hex, new_det);
            st.commit_trees.set (new_oid.hex, next_tree);
            st.head_files.clear ();
            st.head_files.set_all (next_tree);
            set_head_and_branch_target (st, new_oid);
            record_head_move (st, old_head, new_oid, "revert: " + subj, sig);
            st.state = RepoState.CLEAN;
            st.rebuild_status ();
            return OpStatus.OK;
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("abort_operation", c);
            var st = state_for (r);
            switch (st.state) {
                case RepoState.REVERTING:
                case RepoState.MERGING:
                case RepoState.CHERRY_PICKING:
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                case RepoState.APPLYING_MAILBOX:
                    break;
                default:
                    throw new GitError.FAILED ("No merge, revert, cherry-pick, or rebase is in progress.");
            }
            st.conflict_by_path.clear ();
            st.index_files.clear ();
            foreach (var entry in st.head_files.entries) {
                st.index_files.set (entry.key, entry.value);
            }
            var next_wt = new Gee.HashMap<string, GLib.Bytes> ();
            foreach (var entry in st.worktree_files.entries) {
                if (!st.head_files.has_key (entry.key) && !st.index_files.has_key (entry.key)) {
                    next_wt.set (entry.key, entry.value);
                }
            }
            foreach (var entry in st.head_files.entries) {
                next_wt.set (entry.key, entry.value);
                st.dirty_diff_paths.add (entry.key);
            }
            st.worktree_files.clear ();
            st.worktree_files.set_all (next_wt);
            st.git_files.unset ("MERGE_MSG");
            st.state = RepoState.CLEAN;
            st.rebuild_status ();
        }

        private static string canonical_config_key (string key) {
            int first_dot = key.index_of_char ('.');
            if (first_dot < 0) {
                return key.ascii_down ();
            }
            int last_dot = key.last_index_of_char ('.');
            string section = key.substring (0, first_dot).ascii_down ();
            if (first_dot == last_dot) {
                string variable = key.substring (first_dot + 1).ascii_down ();
                return "%s.%s".printf (section, variable);
            }
            string subsection = key.substring (first_dot + 1, last_dot - first_dot - 1);
            string variable = key.substring (last_dot + 1).ascii_down ();
            return "%s.%s.%s".printf (section, subsection, variable);
        }

        public async void set_config (RepoInfo r, string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("set_config", c);
            string k = key.strip ();
            if (k == "" || k.has_prefix ("-")) {
                throw new GitError.FAILED ("Invalid config key '%s'.", key);
            }
            var st = state_for (r);
            string target = canonical_config_key (k);
            for (int i = st.config_entries.size - 1; i >= 0; i--) {
                var e = st.config_entries.get (i);
                if (e.scope == ConfigScope.LOCAL && canonical_config_key (e.key) == target) {
                    st.config_entries.remove_at (i);
                }
            }
            if (value != null) {
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", target, value));
            }
            st.rebuild_config ();
        }

        private static bool remote_exists_in_state (FakeRepoState st, string name) {
            string prefix = "remote.%s.".printf (name);
            foreach (var e in st.config_entries) {
                if (e.key.has_prefix (prefix)) {
                    return true;
                }
            }
            return false;
        }

        public async void remote_add (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_add", c);
            string n = name.strip ();
            string u = url.strip ();
            if (n == "" || u == "") {
                throw new GitError.FAILED ("Remote name and URL cannot be empty.");
            }
            var st = state_for (r);
            if (remote_exists_in_state (st, n)) {
                throw new GitError.FAILED ("error: remote %s already exists.", n);
            }
            st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.%s.url".printf (n), u));
            st.config_entries.add (new ConfigEntry (
                ConfigScope.LOCAL, "file:.git/config",
                "remote.%s.fetch".printf (n), "+refs/heads/*:refs/remotes/%s/*".printf (n)
            ));
            st.rebuild_config ();
        }

        public async void remote_rename (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_rename", c);
            string o = old_name.strip ();
            string n = new_name.strip ();
            var st = state_for (r);
            if (!remote_exists_in_state (st, o)) {
                throw new GitError.NOT_FOUND ("error: No such remote: '%s'", o);
            }
            if (o != n && remote_exists_in_state (st, n)) {
                throw new GitError.FAILED ("error: remote %s already exists.", n);
            }
            string old_prefix = "remote.%s.".printf (o);
            string new_prefix = "remote.%s.".printf (n);
            for (int i = 0; i < st.config_entries.size; i++) {
                var e = st.config_entries.get (i);
                if (e.key.has_prefix (old_prefix)) {
                    string suffix = e.key.substring (old_prefix.length);
                    string? val = e.value;
                    if (suffix == "fetch" && val == "+refs/heads/*:refs/remotes/%s/*".printf (o)) {
                        val = "+refs/heads/*:refs/remotes/%s/*".printf (n);
                    }
                    st.config_entries.set (i, new ConfigEntry (e.scope, e.origin, new_prefix + suffix, val));
                } else if (e.key.has_prefix ("branch.") && e.key.has_suffix (".remote") && e.value == o) {
                    st.config_entries.set (i, new ConfigEntry (e.scope, e.origin, e.key, n));
                }
            }
            string old_ref_prefix = "refs/remotes/" + o + "/";
            string new_ref_prefix = "refs/remotes/" + n + "/";
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.REMOTE_BRANCH && rf.full_name.has_prefix (old_ref_prefix)) {
                    string bpart = rf.full_name.substring (old_ref_prefix.length);
                    st.refs.set (i, new Ref (
                        new_ref_prefix + bpart, n + "/" + bpart,
                        RefKind.REMOTE_BRANCH, rf.target, rf.peeled, rf.is_head,
                        rf.symref_target, rf.upstream, n
                    ));
                } else if (rf.kind == RefKind.LOCAL_BRANCH && rf.upstream != null && rf.upstream.upstream_ref.has_prefix (o + "/")) {
                    string rest = rf.upstream.upstream_ref.substring (o.length + 1);
                    st.refs.set (i, new Ref (
                        rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, rf.is_head,
                        rf.symref_target,
                        new UpstreamTrack (n + "/" + rest, rf.upstream.ahead, rf.upstream.behind, rf.upstream.gone),
                        n
                    ));
                }
            }
            st.rebuild_config ();
            st.rebuild_status ();
        }

        public async void remote_remove (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_remove", c);
            string n = name.strip ();
            var st = state_for (r);
            if (!remote_exists_in_state (st, n)) {
                throw new GitError.NOT_FOUND ("error: No such remote: '%s'", n);
            }
            string prefix = "remote.%s.".printf (n);
            for (int i = st.config_entries.size - 1; i >= 0; i--) {
                var e = st.config_entries.get (i);
                if (e.key.has_prefix (prefix)
                    || (e.key.has_prefix ("branch.") && e.key.has_suffix (".remote") && e.value == n)) {
                    st.config_entries.remove_at (i);
                }
            }
            string ref_prefix = "refs/remotes/" + n + "/";
            for (int i = st.refs.size - 1; i >= 0; i--) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.REMOTE_BRANCH && rf.full_name.has_prefix (ref_prefix)) {
                    st.refs.remove_at (i);
                } else if (rf.kind == RefKind.LOCAL_BRANCH && rf.remote_name == n) {
                    st.refs.set (i, new Ref (
                        rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, rf.is_head,
                        rf.symref_target, null, null
                    ));
                }
            }
            st.rebuild_config ();
            st.rebuild_status ();
        }

        public async void remote_set_url (RepoInfo r, string name, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remote_set_url", c);
            string n = name.strip ();
            string u = url.strip ();
            if (n == "" || u == "") {
                throw new GitError.FAILED ("Remote name and URL cannot be empty.");
            }
            var st = state_for (r);
            if (!remote_exists_in_state (st, n)) {
                throw new GitError.NOT_FOUND ("error: No such remote '%s'", n);
            }
            string key = "remote.%s.url".printf (n);
            bool replaced = false;
            for (int i = 0; i < st.config_entries.size; i++) {
                var e = st.config_entries.get (i);
                if (canonical_config_key (e.key) == canonical_config_key (key)) {
                    st.config_entries.set (i, new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", key, u));
                    replaced = true;
                }
            }
            if (!replaced) {
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", key, u));
            }
            st.rebuild_config ();
        }

        public async RepoInfo init (GLib.File directory, string? initial_branch, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("init", c);
            string? dir_path = directory.get_path ();
            if (dir_path == null || dir_path == "") {
                throw new GitError.FAILED ("Target directory has no local path.");
            }
            string branch = (initial_branch != null && initial_branch.strip () != "")
                ? initial_branch.strip ()
                : (primary_state.config.get_string ("init.defaultBranch") ?? "main");
            string? br_err = RefNameRules.validate_branch_name (branch);
            if (br_err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", br_err);
            }
            var st = new FakeRepoState.empty_initialized (directory, branch);
            register_state (st);
            return st.info;
        }

        private async void step_progress (
            ProgressSink? progress,
            string phase,
            double fraction,
            string detail,
            GLib.Cancellable? c
        ) throws GLib.Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            if (progress != null) {
                progress.report (phase, fraction, detail);
            }
            GLib.SourceFunc cb = step_progress.callback;
            GLib.Idle.add (() => {
                cb ();
                return GLib.Source.REMOVE;
            });
            yield;
            if (c != null) {
                c.set_error_if_cancelled ();
            }
        }

        private Gee.List<string> configured_remotes (FakeRepoState st) {
            var names = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (var e in st.config_entries) {
                if (e.key.has_prefix ("remote.") && e.key.has_suffix (".url")) {
                    string mid = e.key.substring ("remote.".length, e.key.length - "remote.".length - ".url".length);
                    if (mid != "" && seen.add (mid)) {
                        names.add (mid);
                    }
                }
            }
            foreach (string rname in st.remote_states.keys) {
                if (seen.add (rname)) {
                    names.add (rname);
                }
            }
            return names;
        }

        private static void merge_commits_from (FakeRepoState dst, FakeRepoState src) {
            var existing = new Gee.HashSet<string> ();
            foreach (var cm in dst.commits) {
                existing.add (cm.oid.hex);
            }
            var to_add = new Gee.ArrayList<Commit> ();
            foreach (var cm in src.commits) {
                if (!existing.contains (cm.oid.hex)) {
                    to_add.add (cm);
                }
            }
            for (int i = to_add.size - 1; i >= 0; i--) {
                dst.commits.insert (0, to_add.get (i));
            }
            foreach (var entry in src.details_by_oid.entries) {
                if (!dst.details_by_oid.has_key (entry.key)) {
                    dst.details_by_oid.set (entry.key, entry.value);
                }
            }
        }

        public async void fetch (
            RepoInfo r,
            FetchRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            fetch_calls++;
            yield async_hop ("fetch", c);
            var st = state_for (r);
            if (st.require_auth && (env == null || !env.interactive)) {
                throw new GitError.AUTH_FAILED ("Authentication failed (fake remote).");
            }

            var remotes = new Gee.ArrayList<string> ();
            if (req.remote != null && req.remote.strip () != "") {
                string rname = req.remote.strip ();
                if (!st.remote_states.has_key (rname) && !(rname in configured_remotes (st))) {
                    throw new GitError.REMOTE_NOT_FOUND ("No such remote '%s'.", rname);
                }
                remotes.add (rname);
            } else {
                remotes.add_all (configured_remotes (st));
            }

            yield step_progress (progress, "Remote: Enumerating objects", -1.0, "", c);
            yield step_progress (progress, "Receiving objects", 0.4, "(2/5)", c);
            yield step_progress (progress, "Receiving objects", 0.8, "(5/5)", c);

            foreach (string rname in remotes) {
                var rstate = st.remote_states.get (rname);
                if (rstate == null) {
                    continue;
                }
                if (rstate.require_auth && (env == null || !env.interactive)) {
                    throw new GitError.AUTH_FAILED ("Authentication failed for '%s'.", rname);
                }
                merge_commits_from (st, rstate);

                var remote_branch_tips = new Gee.HashMap<string, Ref> ();
                foreach (var rf in rstate.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH) {
                        remote_branch_tips.set (rf.short_name, rf);
                    }
                }

                string prefix = "refs/remotes/%s/".printf (rname);
                for (int i = st.refs.size - 1; i >= 0; i--) {
                    var existing = st.refs.get (i);
                    if (existing.kind == RefKind.REMOTE_BRANCH && existing.remote_name == rname && existing.symref_target == null) {
                        string bname = existing.full_name.has_prefix (prefix)
                            ? existing.full_name.substring (prefix.length)
                            : existing.short_name;
                        if (remote_branch_tips.has_key (bname)) {
                            var rtip = remote_branch_tips.get (bname);
                            st.refs.set (i, new Ref (
                                prefix + bname, "%s/%s".printf (rname, bname),
                                RefKind.REMOTE_BRANCH, rtip.target, rtip.peeled, false,
                                null, null, rname
                            ));
                            remote_branch_tips.unset (bname);
                        } else if (req.prune) {
                            st.refs.remove_at (i);
                        }
                    }
                }

                foreach (var entry in remote_branch_tips.entries) {
                    var rtip = entry.value;
                    st.refs.add (new Ref (
                        prefix + entry.key, "%s/%s".printf (rname, entry.key),
                        RefKind.REMOTE_BRANCH, rtip.target, rtip.peeled, false,
                        null, null, rname
                    ));
                }

                if (req.tags) {
                    var existing_tags = new Gee.HashSet<string> ();
                    foreach (var rf in st.refs) {
                        if (rf.kind == RefKind.TAG) {
                            existing_tags.add (rf.full_name);
                        }
                    }
                    foreach (var rf in rstate.refs) {
                        if (rf.kind == RefKind.TAG && !existing_tags.contains (rf.full_name)) {
                            st.refs.add (rf);
                        }
                    }
                }
            }

            yield step_progress (progress, "Resolving deltas", 1.0, "", c);
            st.recompute_upstream_counts ();
            st.rebuild_status ();
        }

        private static Oid? resolve_ref_oid (FakeRepoState st, string spec) {
            if (spec == "HEAD") {
                return st.head.oid;
            }
            foreach (var rf in st.refs) {
                if (rf.full_name == spec || rf.short_name == spec) {
                    return rf.peeled;
                }
            }
            return Oid.parse (spec);
        }

        public async PushResult push (
            RepoInfo r,
            PushRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            push_calls++;
            yield async_hop ("push", c);
            var st = state_for (r);
            string rname = req.remote.strip ();
            if (rname == "") {
                throw new GitError.FAILED ("Remote name cannot be empty.");
            }
            if (st.require_auth && (env == null || !env.interactive)) {
                throw new GitError.AUTH_FAILED ("Authentication failed for '%s'.", rname);
            }
            if (st.push_rejection_reason != null && st.push_rejection_reason != "") {
                throw new GitError.REMOTE_REJECTED ("%s rejected the push: %s", rname, st.push_rejection_reason);
            }

            var rstate = st.remote_states.get (rname);
            if (rstate == null) {
                if (!(rname in configured_remotes (st))) {
                    throw new GitError.REMOTE_NOT_FOUND ("No such remote '%s'.", rname);
                }
                var rdir = GLib.File.new_for_path ("/demo-remote/%s".printf (rname));
                rstate = new FakeRepoState.empty_initialized (rdir, "main");
                st.remote_states.set (rname, rstate);
            }

            yield step_progress (progress, "Counting objects", 0.1, "(3/3)", c);
            yield step_progress (progress, "Compressing objects", 0.3, "(2/2)", c);

            var results = new Gee.ArrayList<PushRefResult> ();

            if (req.delete) {
                string del = (req.dst_ref != null && req.dst_ref != "") ? req.dst_ref : (req.src_ref ?? "");
                string short_del = del.has_prefix ("refs/heads/")
                    ? del.substring ("refs/heads/".length)
                    : (del.has_prefix ("refs/tags/") ? del.substring ("refs/tags/".length) : del);
                bool removed = false;
                for (int i = rstate.refs.size - 1; i >= 0; i--) {
                    var rf = rstate.refs.get (i);
                    if (rf.full_name == del || rf.short_name == short_del) {
                        rstate.refs.remove_at (i);
                        removed = true;
                    }
                }
                string remote_tracking = "refs/remotes/%s/%s".printf (rname, short_del);
                for (int i = st.refs.size - 1; i >= 0; i--) {
                    if (st.refs.get (i).full_name == remote_tracking) {
                        st.refs.remove_at (i);
                    }
                }
                yield step_progress (progress, "Writing objects", 1.0, "", c);
                st.recompute_upstream_counts ();
                st.rebuild_status ();
                results.add (new PushRefResult (
                    removed ? PushRefFlag.DELETED : PushRefFlag.UP_TO_DATE,
                    "",
                    del,
                    removed ? "[deleted]" : "[up to date]"
                ));
                return new PushResult (results);
            }

            string src = (req.src_ref != null && req.src_ref != "") ? req.src_ref : "HEAD";
            string dst = (req.dst_ref != null && req.dst_ref != "")
                ? req.dst_ref
                : (st.head.branch != null ? "refs/heads/" + st.head.branch : src);
            Oid? src_oid = resolve_ref_oid (st, src);
            if (src_oid == null) {
                throw new GitError.NOT_FOUND ("Unknown ref '%s'.", src);
            }

            bool is_tag = dst.has_prefix ("refs/tags/");
            string dst_full = dst.has_prefix ("refs/") ? dst : "refs/heads/" + dst;
            string dst_short = dst_full.has_prefix ("refs/heads/")
                ? dst_full.substring ("refs/heads/".length)
                : (dst_full.has_prefix ("refs/tags/") ? dst_full.substring ("refs/tags/".length) : dst_full);

            int r_idx = -1;
            Oid? r_oid = null;
            for (int i = 0; i < rstate.refs.size; i++) {
                if (rstate.refs.get (i).full_name == dst_full) {
                    r_idx = i;
                    r_oid = rstate.refs.get (i).peeled;
                    break;
                }
            }

            PushRefFlag flag;
            string summary;
            if (r_oid == null) {
                flag = PushRefFlag.NEW;
                summary = is_tag ? "[new tag]" : "[new branch]";
            } else if (Oid.equal (r_oid, src_oid)) {
                flag = PushRefFlag.UP_TO_DATE;
                summary = "[up to date]";
            } else if (req.force_with_lease_oid != null) {
                if (req.force_with_lease_oid != "" && r_oid.hex != req.force_with_lease_oid) {
                    throw new GitError.REJECTED_NON_FF (
                        "Push of '%s' to '%s' rejected (stale info).", dst_full, rname
                    );
                }
                flag = PushRefFlag.FORCED;
                summary = "%s...%s".printf (r_oid.short_hex (), src_oid.short_hex ());
            } else if (st.is_ancestor_oid (r_oid, src_oid)) {
                flag = PushRefFlag.FAST_FORWARD;
                summary = "%s..%s".printf (r_oid.short_hex (), src_oid.short_hex ());
            } else {
                throw new GitError.REJECTED_NON_FF (
                    "Push of '%s' to '%s' rejected (fetch first).", dst_full, rname
                );
            }

            merge_commits_from (rstate, st);
            var new_remote_ref = new Ref (
                dst_full, dst_short,
                is_tag ? RefKind.TAG : RefKind.LOCAL_BRANCH,
                src_oid, src_oid, false
            );
            if (r_idx >= 0) {
                rstate.refs.set (r_idx, new_remote_ref);
            } else {
                rstate.refs.add (new_remote_ref);
            }

            if (!is_tag) {
                string tracking_full = "refs/remotes/%s/%s".printf (rname, dst_short);
                string tracking_short = "%s/%s".printf (rname, dst_short);
                int t_idx = -1;
                for (int i = 0; i < st.refs.size; i++) {
                    if (st.refs.get (i).full_name == tracking_full) {
                        t_idx = i;
                        break;
                    }
                }
                var tracking_ref = new Ref (
                    tracking_full, tracking_short, RefKind.REMOTE_BRANCH,
                    src_oid, src_oid, false, null, null, rname
                );
                if (t_idx >= 0) {
                    st.refs.set (t_idx, tracking_ref);
                } else {
                    st.refs.add (tracking_ref);
                }

                if (req.set_upstream) {
                    string local_branch = (src == "HEAD" && st.head.branch != null)
                        ? st.head.branch
                        : (src.has_prefix ("refs/heads/") ? src.substring ("refs/heads/".length) : src);
                    for (int i = 0; i < st.refs.size; i++) {
                        var lr = st.refs.get (i);
                        if (lr.kind == RefKind.LOCAL_BRANCH && lr.short_name == local_branch) {
                            st.refs.set (i, new Ref (
                                lr.full_name, lr.short_name, lr.kind, lr.target, lr.peeled, lr.is_head,
                                lr.symref_target, new UpstreamTrack (tracking_full, 0, 0, false), rname
                            ));
                            break;
                        }
                    }
                    st.config_entries.add (new ConfigEntry (
                        ConfigScope.LOCAL, "file:.git/config",
                        "branch.%s.remote".printf (local_branch), rname
                    ));
                    st.config_entries.add (new ConfigEntry (
                        ConfigScope.LOCAL, "file:.git/config",
                        "branch.%s.merge".printf (local_branch), dst_full
                    ));
                    st.rebuild_config ();
                }
            }

            results.add (new PushRefResult (flag, src, dst_full, summary));

            if ((req.tags || req.follow_tags) && !is_tag) {
                var pushed_tags = new Gee.HashSet<string> ();
                foreach (var rf in rstate.refs) {
                    if (rf.kind == RefKind.TAG) {
                        pushed_tags.add (rf.full_name);
                    }
                }
                foreach (var rf in st.refs) {
                    if (rf.kind == RefKind.TAG && !pushed_tags.contains (rf.full_name)) {
                        bool include_tag = req.tags || !Oid.equal (rf.target, rf.peeled);
                        if (include_tag) {
                            rstate.refs.add (new Ref (
                                rf.full_name, rf.short_name, RefKind.TAG,
                                rf.target, rf.peeled, false
                            ));
                            results.add (new PushRefResult (
                                PushRefFlag.NEW, rf.full_name, rf.full_name, "[new tag]"
                            ));
                        }
                    }
                }
            }

            yield step_progress (progress, "Writing objects", 1.0, "", c);
            st.recompute_upstream_counts ();
            st.rebuild_status ();
            return new PushResult (results);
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

        public async PullResult pull_integrate (
            RepoInfo r,
            PullRequest req,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("pull_integrate", c);
            var st = state_for (r);
            string remote = req.remote.strip ();
            string branch = req.branch.strip ();
            if (remote == "" || branch == "") {
                throw new GitError.NO_UPSTREAM ("Current branch has no upstream branch.");
            }
            if (st.status != null && st.status.entries.size > 0 && !req.autostash) {
                throw new GitError.WOULD_OVERWRITE ("Your local changes would be overwritten by merge.");
            }
            string target_full = branch.has_prefix ("refs/") ? branch : "refs/remotes/%s/%s".printf (remote, branch);
            Oid? target_oid = resolve_ref_oid (st, target_full);
            if (target_oid == null) {
                throw new GitError.NOT_FOUND ("Unknown upstream ref '%s'.", target_full);
            }
            if (st.head.oid != null && (Oid.equal (st.head.oid, target_oid) || st.is_ancestor_oid (target_oid, st.head.oid))) {
                return new PullResult (PullStatus.UP_TO_DATE, false, 0, "Already up to date");
            }

            bool is_ff = (st.head.oid == null || st.is_ancestor_oid (st.head.oid, target_oid));
            if (!is_ff && req.mode == PullMode.FF_ONLY) {
                throw new GitError.NOT_FAST_FORWARD ("Not possible to fast-forward, aborting.");
            }

            Oid new_tip;
            if (is_ff) {
                new_tip = target_oid;
            } else {
                var parents = new Gee.ArrayList<Oid?> ();
                parents.add (st.head.oid);
                if (req.mode == PullMode.MERGE) {
                    parents.add (target_oid);
                }
                new_tip = st.next_commit_oid ("pull:%s/%s".printf (remote, branch));
                var sig = new Signature ("Stuart Corrans", "stuart.corrans@orbital.example", new GLib.DateTime.now_utc ());
                string subj = (req.mode == PullMode.REBASE)
                    ? "Rebased onto %s/%s".printf (remote, branch)
                    : "Merge remote-tracking branch '%s/%s'".printf (remote, branch);
                var cm = new Commit (new_tip, parents, sig, sig, subj);
                st.commits.insert (0, cm);
                st.details_by_oid.set (new_tip.hex, new CommitDetails (cm, subj, "", new Gee.ArrayList<FileChange> (), st.head.oid));
            }

            st.head = new HeadInfo (st.head.branch, new_tip, st.head.detached, false);
            if (st.head.branch != null) {
                for (int i = 0; i < st.refs.size; i++) {
                    var rf = st.refs.get (i);
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == st.head.branch) {
                        st.refs.set (i, new Ref (
                            rf.full_name, rf.short_name, rf.kind, new_tip, new_tip, true,
                            rf.symref_target, rf.upstream, rf.remote_name
                        ));
                        break;
                    }
                }
            }
            st.recompute_upstream_counts ();
            st.rebuild_status ();

            string summary = (req.mode == PullMode.REBASE && !is_ff)
                ? "Rebased onto %s/%s".printf (remote, branch)
                : (is_ff ? "Fast-forwarded by 1 commit" : "Merged %s/%s".printf (remote, branch));
            return new PullResult (PullStatus.OK, is_ff, 1, summary);
        }

        public async PullResult pull (
            RepoInfo r,
            PullRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            pull_calls++;
            yield fetch (r, new FetchRequest () { remote = req.remote }, progress, c, env);
            return yield pull_integrate (r, req, c);
        }

        public async RepoInfo clone (
            CloneRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null,
            NetworkEnv? env = null
        ) throws GLib.Error {
            clone_calls++;
            yield async_hop ("clone", c);
            string url = req.url.strip ();
            string? url_err = RefNameRules.validate_remote_url (url);
            if (url_err != null) {
                throw new GitError.FAILED ("%s", url_err);
            }
            if (req.directory == null || req.directory.get_path () == null || req.directory.get_path () == "") {
                throw new GitError.FAILED ("Target directory has no local path.");
            }
            yield step_progress (progress, "Receiving objects", 0.4, "(4/10)", c);
            yield step_progress (progress, "Resolving deltas", 0.85, "(3/3)", c);
            yield step_progress (progress, "Updating files", 1.0, "", c);

            var dir = req.directory;
            var git_dir = dir.get_child (".git");
            var info = new RepoInfo (dir, git_dir, git_dir, false, "sha1", false);
            var st = new FakeRepoState.from_sample (sample, info);
            st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.url", url));
            st.rebuild_config ();
            register_state (st);
            return st.info;
        }
    }
}
