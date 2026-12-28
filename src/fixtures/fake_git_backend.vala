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
        public Gee.ArrayList<WorktreeInfo> worktrees { get; private set; }
        public Gee.HashSet<string> dirty_worktree_paths { get; private set; }
        public ConflictSet conflicts { get; set; }
        /** A linked worktree's main repository state (null for a main one); see link_to_main (). */
        public FakeRepoState? main_state { get; private set; default = null; }
        private ConfigSnapshot _config;
        /** Shared with the main state in a linked worktree, as git config is. */
        public ConfigSnapshot config {
            get { return main_state != null ? main_state.config : _config; }
            set { if (main_state != null) { main_state.config = value; } else { _config = value; } }
        }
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
        public Gee.HashMap<string, GLib.Bytes> stage1_files { get; private set; }
        public Gee.HashMap<string, GLib.Bytes> stage2_files { get; private set; }
        public Gee.HashMap<string, GLib.Bytes> stage3_files { get; private set; }
        public Gee.HashMap<string, string> file_modes { get; private set; }
        public Gee.HashMap<string, ConflictKind> conflict_by_path { get; private set; }
        public Gee.HashSet<string> dirty_diff_paths { get; private set; }
        public Gee.HashMap<string, string> git_files { get; private set; }
        public Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> commit_trees { get; private set; }
        public Oid? seq_pre_head { get; set; default = null; }
        public string? seq_head_name { get; set; default = null; }
        public Oid? seq_onto_oid { get; set; default = null; }
        public Oid? seq_stopped_oid { get; set; default = null; }
        public int seq_step { get; set; default = 0; }
        public int seq_total { get; set; default = 0; }
        public OperationStopReason seq_stop_reason { get; set; default = OperationStopReason.NONE; }
        public string? seq_merge_source { get; set; default = null; }
        public string? seq_autostash_ref { get; set; default = null; }
        public Oid? seq_merge_other_oid { get; set; default = null; }
        public Gee.ArrayList<Oid?> seq_remaining_commits { get; private set; }
        public bool seq_append_origin { get; set; default = false; }
        public int seq_mainline_parent { get; set; default = 0; }
        public bool seq_is_rebase { get; set; default = false; }
        public bool seq_is_revert { get; set; default = false; }
        public bool seq_is_interactive { get; set; default = false; }
        public Gee.ArrayList<string> seq_interactive_ops { get; private set; default = new Gee.ArrayList<string> (); }
        internal Gee.HashMap<string, FakeStashSnapshot> stash_snapshots = new Gee.HashMap<string, FakeStashSnapshot> ();
        internal Gee.HashMap<string, Gee.List<FileDiff>> stash_diffs = new Gee.HashMap<string, Gee.List<FileDiff>> ();
        internal Gee.HashSet<string> mutated_reflog_oids = new Gee.HashSet<string> ();
        internal Gee.ArrayList<string> path_order = new Gee.ArrayList<string> ();
        public Gee.HashMap<string, FakeRepoState> remote_states { get; private set; }
        public bool require_auth { get; set; default = false; }
        public string? expected_username { get; set; default = null; }
        public string? expected_password { get; set; default = null; }
        public string? push_rejection_reason { get; set; default = null; }
        public bool ignore_sample_unmerged { get; set; default = false; }
        public Gee.ArrayList<SubmoduleInfo> submodules_list { get; private set; default = new Gee.ArrayList<SubmoduleInfo> (); }
        public Gee.HashMap<string, SubmoduleRisk> scripted_risks { get; private set; default = new Gee.HashMap<string, SubmoduleRisk> (); }
        public Gee.HashMap<string, Gee.List<Commit>> scripted_submodule_logs { get; private set; default = new Gee.HashMap<string, Gee.List<Commit>> (); }
        public Gee.ArrayList<string> unpushed_submodule_warnings { get; private set; default = new Gee.ArrayList<string> (); }
        internal int reachable_cache_len = -1;
        internal string? reachable_cache_top = null;
        internal Gee.HashMap<string, Gee.List<Oid?>> cached_parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
        internal Gee.HashMap<string, Gee.Set<string>> reachable_cache = new Gee.HashMap<string, Gee.Set<string>> ();
        public Gee.HashMap<string, Gee.HashMap<string, SubmoduleFlags>> scripted_child_flags { get; private set; default = new Gee.HashMap<string, Gee.HashMap<string, SubmoduleFlags>> (); }
        public Gee.HashMap<string, FakeRepoState> submodule_states { get; private set; default = new Gee.HashMap<string, FakeRepoState> (); }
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

            worktrees = new Gee.ArrayList<WorktreeInfo> ();
            dirty_worktree_paths = new Gee.HashSet<string> ();
            if (info.work_tree != null || info.is_bare) {
                worktrees.add (new WorktreeInfo (
                    info.work_tree ?? info.git_dir,
                    head != null ? head.oid : null,
                    head != null ? head.branch : null,
                    true,
                    info.is_bare,
                    head != null ? head.detached : false
                ));
            }

            conflicts = sample.conflict_set;
            config = sample.config_snapshot;

            config_entries = new Gee.ArrayList<ConfigEntry> ();
            config_entries.add_all (sample.config_snapshot.entries);

            head_files = new Gee.HashMap<string, GLib.Bytes> ();
            index_files = new Gee.HashMap<string, GLib.Bytes> ();
            worktree_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage1_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage2_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage3_files = new Gee.HashMap<string, GLib.Bytes> ();
            file_modes = new Gee.HashMap<string, string> ();
            conflict_by_path = new Gee.HashMap<string, ConflictKind> ();
            dirty_diff_paths = new Gee.HashSet<string> ();
            git_files = new Gee.HashMap<string, string> ();
            commit_trees = new Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> ();
            seq_remaining_commits = new Gee.ArrayList<Oid?> ();
            remote_states = new Gee.HashMap<string, FakeRepoState> ();
            ignore_sample_unmerged = true;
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

        public FakeRepoState.empty_initialized (GLib.File directory, string branch, bool bare = false) {
            var git_dir = bare ? directory : directory.get_child (".git");
            info = new RepoInfo (bare ? null : directory, git_dir, git_dir, bare, "sha1", false);
            head = new HeadInfo (branch, null, false, true);
            state = RepoState.CLEAN;
            refs = new Gee.ArrayList<Ref> ();
            commits = new Gee.ArrayList<Commit> ();
            details_by_oid = new Gee.HashMap<string, CommitDetails> ();
            sample_diffs = new Gee.ArrayList<FileDiff> ();
            stashes = new Gee.ArrayList<StashEntry> ();
            reflog_entries = new Gee.ArrayList<ReflogEntry> ();
            worktrees = new Gee.ArrayList<WorktreeInfo> ();
            dirty_worktree_paths = new Gee.HashSet<string> ();
            if (info.work_tree != null || info.is_bare) {
                worktrees.add (new WorktreeInfo (
                    info.work_tree ?? info.git_dir,
                    head.oid,
                    head.branch,
                    true,
                    info.is_bare,
                    head.detached
                ));
            }
            conflicts = new ConflictSet (new Gee.ArrayList<ConflictEntry> ());
            config_entries = new Gee.ArrayList<ConfigEntry> ();
            config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "core.bare", bare ? "true" : "false"));
            config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "init.defaultbranch", branch));
            rebuild_config ();

            head_files = new Gee.HashMap<string, GLib.Bytes> ();
            index_files = new Gee.HashMap<string, GLib.Bytes> ();
            worktree_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage1_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage2_files = new Gee.HashMap<string, GLib.Bytes> ();
            stage3_files = new Gee.HashMap<string, GLib.Bytes> ();
            file_modes = new Gee.HashMap<string, string> ();
            conflict_by_path = new Gee.HashMap<string, ConflictKind> ();
            dirty_diff_paths = new Gee.HashSet<string> ();
            git_files = new Gee.HashMap<string, string> ();
            commit_trees = new Gee.HashMap<string, Gee.HashMap<string, GLib.Bytes>> ();
            seq_remaining_commits = new Gee.ArrayList<Oid?> ();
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
                if (head != null && !head.detached && r.short_name == head.branch) {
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

            seed_demo_conflict_trees ();
        }

        private void seed_demo_conflict_trees () {
            // Seed a clean two-file divergence between HEAD (feature/2284) and origin/main / develop
            // so demo mode merges/rebases against main/develop produce realistic 2-file conflicts.
            string f1 = "config/telemetry.toml";
            string f2 = "config/shortcuts.json";
            var b1 = new GLib.Bytes ("rate = 10\nmode = \"nominal\"\n".data);
            var b2 = new GLib.Bytes ("{\"preset\": \"default\"}\n".data);
            var o1 = new GLib.Bytes ("rate = 25\nmode = \"preset\"\n".data);
            var o2 = new GLib.Bytes ("{\"preset\": \"ctrl-shift-p\"}\n".data);
            var t1 = new GLib.Bytes ("rate = 50\nmode = \"flight\"\n".data);
            var t2 = new GLib.Bytes ("{\"preset\": \"flight-override\"}\n".data);

            if (!head_files.has_key (f1) && !index_files.has_key (f1) && !worktree_files.has_key (f1)) {
                head_files.set (f1, o1);
                index_files.set (f1, o1);
                worktree_files.set (f1, o1);
                file_modes.set (f1, "100644");
            }
            if (!head_files.has_key (f2) && !index_files.has_key (f2) && !worktree_files.has_key (f2)) {
                head_files.set (f2, o2);
                index_files.set (f2, o2);
                worktree_files.set (f2, o2);
                file_modes.set (f2, "100644");
            }

            if (head.oid != null) {
                var head_tree = new Gee.HashMap<string, GLib.Bytes> ();
                head_tree.set_all (head_files);
                commit_trees.set (head.oid.hex, head_tree);
            }

            var main_ref = find_ref_any ("origin/main");
            var dev_ref = find_ref_any ("develop");
            foreach (var cm in commits) {
                if (!commit_trees.has_key (cm.oid.hex)) {
                    var t = new Gee.HashMap<string, GLib.Bytes> ();
                    t.set_all (head_files);
                    t.set (f1, b1);
                    t.set (f2, b2);
                    if (head.oid != null && !Oid.equal (cm.oid, head.oid)
                        && (main_ref == null || !Oid.equal (cm.oid, main_ref.peeled))
                        && (dev_ref == null || !Oid.equal (cm.oid, dev_ref.peeled))) {
                        t.set ("docs/history-%s.md".printf (cm.oid.short_hex ()),
                            new GLib.Bytes (("commit " + cm.oid.short_hex () + "\n").data));
                    }
                    commit_trees.set (cm.oid.hex, t);
                }
            }
            if (main_ref != null) {
                var mt = new Gee.HashMap<string, GLib.Bytes> ();
                mt.set_all (head_files);
                mt.set (f1, t1);
                mt.set (f2, t2);
                commit_trees.set (main_ref.peeled.hex, mt);
            }
            if (dev_ref != null) {
                var dt = new Gee.HashMap<string, GLib.Bytes> ();
                dt.set_all (head_files);
                dt.set (f1, t1);
                dt.set (f2, t2);
                commit_trees.set (dev_ref.peeled.hex, dt);
            }
        }

        private Ref? find_ref_any (string name) {
            foreach (var rf in refs) {
                if (rf.full_name == name || rf.short_name == name) {
                    return rf;
                }
            }
            return null;
        }

        public void clear_sequence_state () {
            seq_pre_head = null;
            seq_head_name = null;
            seq_onto_oid = null;
            seq_stopped_oid = null;
            seq_step = 0;
            seq_total = 0;
            seq_stop_reason = OperationStopReason.NONE;
            seq_merge_source = null;
            seq_autostash_ref = null;
            seq_merge_other_oid = null;
            seq_remaining_commits.clear ();
            seq_append_origin = false;
            seq_mainline_parent = 0;
            seq_is_rebase = false;
            seq_is_revert = false;
            seq_is_interactive = false;
            seq_interactive_ops.clear ();
            stage1_files.clear ();
            stage2_files.clear ();
            stage3_files.clear ();
        }

        /** Seeds 4 demo submodules (including 1 nested) for demo mode and tests. */
        public void seed_demo_submodules () {
            submodules_list.clear ();
            submodule_states.clear ();
            string base_path = info.work_tree != null ? (info.work_tree.get_path () ?? "/demo/features-odyssey") : "/demo/features-odyssey";

            Oid o_core = SampleRepository.expand_oid ("c0re1111");
            Oid o_nested = SampleRepository.expand_oid ("3rdp2222");
            Oid o_ui = SampleRepository.expand_oid ("u1333333");
            Oid o_sdk = SampleRepository.expand_oid ("5dk44444");

            var s_nested = new SubmoduleInfo (
                "libs/core/third-party",
                "libs/core/third-party",
                "https://example.invalid/third-party.git",
                null,
                o_nested,
                o_nested,
                SubmoduleState.SYNCED
            );
            s_nested.parent_key = "libs/core";
            s_nested.head_label = "v2.8.0";

            var s_core = new SubmoduleInfo (
                "libs/core",
                "libs/core",
                "https://example.invalid/core.git",
                "develop",
                o_core,
                o_core,
                SubmoduleState.SYNCED
            );
            s_core.on_branch = "develop";
            s_core.head_label = "develop";
            s_core.flags = new SubmoduleFlags (false, true, false);
            s_core.children.add (s_nested);

            Oid o_ui_head = SampleRepository.expand_oid ("u1444444");
            var s_ui = new SubmoduleInfo (
                "libs/ui",
                "libs/ui",
                "https://example.invalid/ui.git",
                null,
                o_ui,
                o_ui_head,
                SubmoduleState.OUT_OF_DATE
            );
            s_ui.head_label = "%s: poky".printf (o_ui_head.short_hex ());

            var s_sdk = new SubmoduleInfo (
                "vendor/sdk",
                "vendor/sdk",
                "https://example.invalid/sdk.git",
                "scarthgap",
                o_sdk,
                null,
                SubmoduleState.UNINITIALIZED
            );

            submodules_list.add (s_core);
            submodules_list.add (s_ui);
            submodules_list.add (s_sdk);

            var sub_dirs = new string[] { "libs/core", "libs/core/third-party", "libs/ui" };
            foreach (string sp in sub_dirs) {
                var s_root = GLib.File.new_for_path (Path.build_filename (base_path, sp));
                var st = new FakeRepoState.empty_initialized (s_root, sp == "libs/core" ? "develop" : "main");
                // The immediate parent: the nested one sits inside libs/core.
                st.info.superproject = GLib.File.new_for_path (
                    sp == "libs/core/third-party" ? Path.build_filename (base_path, "libs/core") : base_path
                );
                submodule_states[s_root.get_path () ?? sp] = st;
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
            foreach (string p in conflict_by_path.keys) { if (seen.add (p)) extra.add (p); }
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
                    bool is_sub = (file_modes.get (p) == "160000");
                    if (!is_sub) {
                        var flat_subs = new Gee.ArrayList<SubmoduleInfo> ();
                        foreach (var sm in submodules_list) {
                            sm.collect_recursive (flat_subs);
                        }
                        foreach (var sm in flat_subs) {
                            if (sm.path == p) {
                                is_sub = true;
                                break;
                            }
                        }
                    }
                    entries.add (new StatusEntry (p, null, FileStatus.UNMERGED, FileStatus.UNMERGED, conf, is_sub));
                    continue;
                }
                if (!in_head && !in_idx && in_wt) {
                    entries.add (new StatusEntry (p, null, FileStatus.UNMODIFIED, FileStatus.UNTRACKED));
                    continue;
                }
                if (in_head && !in_idx && in_wt) {
                    // Removed from the index but kept on disk: git lists a staged deletion and an
                    // untracked file.
                    entries.add (new StatusEntry (p, null, FileStatus.DELETED, FileStatus.UNMODIFIED));
                    entries.add (new StatusEntry (p, null, FileStatus.UNMODIFIED, FileStatus.UNTRACKED));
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

            // Pair staged DELETED + staged ADDED with matching content as RENAMED (like `git status`).
            var paired_deleted = new Gee.HashSet<string> ();
            var renamed_entries = new Gee.ArrayList<StatusEntry> ();
            foreach (var add_e in entries) {
                if (add_e.index_status != FileStatus.ADDED) {
                    continue;
                }
                var add_bytes = index_files.get (add_e.path);
                if (add_bytes == null || add_bytes.get_size () == 0) {
                    continue;
                }
                foreach (var del_e in entries) {
                    if (del_e.index_status != FileStatus.DELETED ||
                        del_e.worktree_status != FileStatus.UNMODIFIED ||
                        paired_deleted.contains (del_e.path)) {
                        continue;
                    }
                    var del_bytes = head_files.get (del_e.path);
                    if (del_bytes != null && bytes_equal (del_bytes, add_bytes)) {
                        paired_deleted.add (del_e.path);
                        renamed_entries.add (new StatusEntry (
                            add_e.path, del_e.path, FileStatus.RENAMED, add_e.worktree_status,
                            ConflictKind.NONE, false, 100
                        ));
                        break;
                    }
                }
            }
            if (paired_deleted.size > 0) {
                var merged = new Gee.ArrayList<StatusEntry> ();
                var replaced_added = new Gee.HashMap<string, StatusEntry> ();
                foreach (var re in renamed_entries) {
                    replaced_added.set (re.path, re);
                }
                foreach (var e in entries) {
                    if (e.index_status == FileStatus.DELETED && paired_deleted.contains (e.path)) {
                        continue;
                    }
                    if (e.index_status == FileStatus.ADDED && replaced_added.has_key (e.path)) {
                        merged.add (replaced_added.get (e.path));
                        continue;
                    }
                    merged.add (e);
                }
                entries = merged;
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
            var centries = new Gee.ArrayList<ConflictEntry> ();
            foreach (var e in entries) {
                if (e.conflict != ConflictKind.NONE) {
                    string mode = file_modes.get (e.path) ?? "100644";
                    IndexStageEntry? s1 = stage1_files.has_key (e.path)
                        ? new IndexStageEntry (mode, fake_oid_for_bytes (stage1_files.get (e.path)))
                        : null;
                    IndexStageEntry? s2 = stage2_files.has_key (e.path)
                        ? new IndexStageEntry (mode, fake_oid_for_bytes (stage2_files.get (e.path)))
                        : null;
                    IndexStageEntry? s3 = stage3_files.has_key (e.path)
                        ? new IndexStageEntry (mode, fake_oid_for_bytes (stage3_files.get (e.path)))
                        : null;
                    if (s1 == null && s2 == null && s3 == null) {
                        var fallback = fake_oid_for_bytes (new GLib.Bytes (e.path.data));
                        s1 = new IndexStageEntry (mode, fallback);
                        s2 = new IndexStageEntry (mode, fallback);
                        s3 = new IndexStageEntry (mode, fallback);
                    }
                    centries.add (new ConflictEntry (e.path, s1, s2, s3));
                }
            }
            conflicts = new ConflictSet (centries);
        }

        private Oid fake_oid_for_bytes (GLib.Bytes b) {
            var cs = new GLib.Checksum (info.object_format == "sha256"
                ? GLib.ChecksumType.SHA256
                : GLib.ChecksumType.SHA1);
            unowned uint8[] data = b.get_data ();
            cs.update (data, data.length);
            return Oid.parse (cs.get_string ());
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

        /**
         * Makes this state a linked worktree of `main`, as git has it: branches, commits,
         * stashes, config and the worktree list are shared; HEAD, index and files stay its own.
         */
        public void link_to_main (FakeRepoState main) {
            var root = main.main_state ?? main;
            main_state = root;
            // As `git rev-parse` reports a linked worktree: its own .git, the main repository's common dir.
            if (info.work_tree != null) {
                info = new RepoInfo (info.work_tree, info.git_dir, root.info.common_dir, false, info.object_format, true);
            }
            refs = root.refs;
            commits = root.commits;
            details_by_oid = root.details_by_oid;
            commit_trees = root.commit_trees;
            stashes = root.stashes;
            worktrees = root.worktrees;
            config_entries = root.config_entries;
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
    public class FakeGitBackend : GLib.Object, GitBackend, GitOperations, InMemoryBackend {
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
        public Gee.ArrayList<ConfigEntry> global_config_entries { get; private set; default = new Gee.ArrayList<ConfigEntry> (); }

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
            if (primary_state.submodule_states.has_key (direct_key)) {
                var sub_st = primary_state.submodule_states[direct_key];
                register_state (sub_st);
                return sub_st.info;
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

        public async OperationState operation_state (RepoInfo r, StatusSnapshot? status, GLib.Cancellable? c = null) throws Error {
            state_calls++;
            yield async_hop ("state", c);
            var st = state_for (r);
            var effective_status = status ?? st.status;
            uint conflict_count = effective_status != null ? effective_status.conflict_count : 0;
            var paths = new Gee.ArrayList<string> ();
            bool has_staged = effective_status != null && effective_status.has_staged;
            if (effective_status != null) {
                foreach (var e in effective_status.entries) {
                    if (e.conflict != ConflictKind.NONE) {
                        paths.add (e.path);
                        if (paths.size >= OperationState.MAX_CONFLICTED_PATHS) {
                            break;
                        }
                    }
                }
            }
            RepoState kind = st.state;
            if (kind == RepoState.CLEAN && conflict_count > 0 && !st.ignore_sample_unmerged) {
                kind = RepoState.UNMERGED;
            }
            if (kind == RepoState.CLEAN) {
                if (st.seq_autostash_ref != null) {
                    return new OperationState (
                        RepoState.CLEAN,
                        0,
                        paths,
                        null,
                        null,
                        null,
                        0,
                        0,
                        OperationStopReason.NONE,
                        null,
                        st.seq_autostash_ref
                    );
                }
                return OperationState.clean ();
            }
            OperationStopReason reason = st.seq_stop_reason;
            if (conflict_count > 0) {
                reason = OperationStopReason.CONFLICTS;
            } else if (reason == OperationStopReason.NONE && kind == RepoState.REBASE_INTERACTIVE
                       && st.seq_stop_reason == OperationStopReason.EDIT) {
                reason = OperationStopReason.EDIT;
            }
            bool can_cont = false;
            bool can_skip = false;
            bool can_abort = (kind != RepoState.BISECTING);
            bool needs_commit = false;
            switch (kind) {
                case RepoState.MERGING:
                case RepoState.SQUASH_MERGING:
                    needs_commit = true;
                    break;
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                    can_cont = (conflict_count == 0);
                    can_skip = (reason != OperationStopReason.EDIT);
                    break;
                case RepoState.CHERRY_PICKING:
                case RepoState.REVERTING:
                    can_cont = (conflict_count == 0);
                    can_skip = true;
                    needs_commit = (conflict_count == 0 && has_staged && reason != OperationStopReason.COMMITTED_AWAITING_CONTINUE);
                    break;
                case RepoState.APPLYING_MAILBOX:
                case RepoState.UNMERGED:
                    break;
                default:
                    break;
            }
            string? merge_src = st.seq_merge_source;
            if (merge_src == null && (kind == RepoState.MERGING || kind == RepoState.SQUASH_MERGING)) {
                string? mmsg = st.git_files.get (kind == RepoState.SQUASH_MERGING ? "SQUASH_MSG" : "MERGE_MSG");
                if (mmsg != null) {
                    merge_src = mmsg.split ("\n")[0].strip ();
                }
            }
            return new OperationState (
                kind,
                conflict_count,
                paths,
                st.seq_head_name,
                st.seq_onto_oid,
                st.seq_stopped_oid,
                st.seq_step,
                st.seq_total,
                reason,
                merge_src,
                st.seq_autostash_ref,
                can_cont,
                can_skip,
                can_abort,
                needs_commit
            );
        }

        public async Gee.List<string> refs_containing (RepoInfo r, Oid commit, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("refs_containing", c);
            var st = state_for (r);
            var names = new Gee.ArrayList<string> ();
            foreach (var rf in st.refs) {
                if ((rf.kind == RefKind.LOCAL_BRANCH || rf.kind == RefKind.REMOTE_BRANCH)
                    && rf.symref_target == null && rf.peeled.hex != null && rf.peeled.hex != ""
                    && reachable (st, rf.peeled.hex).contains (commit.hex)) {
                    names.add (rf.full_name);
                }
            }
            return names;
        }

        public async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("count_range", c);
            var st = state_for (r);
            var list = new Gee.ArrayList<string> ();
            list.add (range);
            var sel = select_revisions (st, list);
            return sel != null ? sel.size : 0;
        }

        public async int count_unpushed (RepoInfo r, string branch, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("count_unpushed", c);
            var st = state_for (r);
            if (find_ref (st, branch, RefKind.LOCAL_BRANCH) == null) {
                throw new GitError.NOT_FOUND ("Unknown branch '%s'", branch);
            }
            var list = new Gee.ArrayList<string> ();
            list.add ("refs/heads/" + branch);
            foreach (var rf in st.refs) {
                if (rf.kind == RefKind.REMOTE_BRANCH && rf.symref_target == null) {
                    list.add ("^" + rf.full_name);
                }
            }
            var sel = select_revisions (st, list);
            return sel != null ? sel.size : 0;
        }

        public async void clear_autostash_marker (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("clear_autostash_marker", c);
            var st = state_for (r);
            st.seq_autostash_ref = null;
        }

        public async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error {
            status_calls++;
            yield async_hop ("status", c);
            return state_for (r).status;
        }

        public async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            refs_calls++;
            yield async_hop ("refs", c);
            var st = state_for (r);
            var copy = new Gee.ArrayList<Ref> ();
            if (st.main_state == null) {
                copy.add_all (st.refs);
                return copy.read_only_view;
            }
            // A linked worktree shares the branches but has its own HEAD, as in git.
            string? head_ref = (st.head != null && !st.head.detached && st.head.branch != null)
                ? "refs/heads/" + st.head.branch : null;
            foreach (var rf in st.refs) {
                bool now_head = rf.kind == RefKind.LOCAL_BRANCH && head_ref != null && rf.full_name == head_ref;
                copy.add (rf.is_head == now_head ? rf : new Ref (
                    rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled,
                    now_head, rf.symref_target, rf.upstream, rf.remote_name
                ));
            }
            return copy.read_only_view;
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error {
            log_calls++;
            yield async_hop ("log", c);
            var out_batch = query_log_commits (state_for (r), q);
            if (out_batch.size > 0) {
                sink.commits (out_batch.read_only_view);
            }
        }

        public async void log_stream (
            RepoInfo r,
            LogQuery q,
            CommitSink sink,
            LogStream? stream_ctl,
            GLib.Cancellable? c = null
        ) throws Error {
            log_calls++;
            yield async_hop ("log", c);
            var items = query_log_commits (state_for (r), q);
            const int BATCH = 64;
            for (int i = 0; i < items.size; i += BATCH) {
                if (stream_ctl != null && stream_ctl.paused) {
                    yield stream_ctl.wait_resumed (c);
                }
                if (c != null && c.is_cancelled ()) {
                    throw new GLib.IOError.CANCELLED ("Log stream cancelled");
                }
                int end = int.min (items.size, i + BATCH);
                var batch = new Gee.ArrayList<Commit> ();
                for (int j = i; j < end; j++) {
                    batch.add (items.get (j));
                }
                sink.commits (batch.read_only_view);
            }
        }

        public async bool is_ancestor_of_any (
            RepoInfo r,
            Oid commit,
            string[] tips,
            GLib.Cancellable? c = null
        ) throws Error {
            var tip_list = new Gee.ArrayList<string> ();
            foreach (unowned string tip in tips) {
                if (tip != null && tip != "") {
                    tip_list.add (tip);
                }
            }
            yield async_hop ("is_ancestor_of_any", c);
            var st = state_for (r);
            if (find_commit (st, commit.hex) == null) {
                return false;
            }
            if (tip_list.size == 0) {
                foreach (var rf in st.refs) {
                    if (rf.peeled.hex != null && rf.peeled.hex != "" &&
                        reachable (st, rf.peeled.hex).contains (commit.hex)) {
                        return true;
                    }
                }
                if (st.head != null && !st.head.unborn && st.head.oid != null &&
                    st.head.oid.hex != null && st.head.oid.hex != "") {
                    return reachable (st, st.head.oid.hex).contains (commit.hex);
                }
                return false;
            }
            foreach (string tip in tip_list) {
                if (reachable (st, tip).contains (commit.hex)) {
                    return true;
                }
            }
            return false;
        }

        /* The refs a RefSelection stands for, as revisions select_revisions understands. */
        private static Gee.ArrayList<string> selection_tips (FakeRepoState st, RefSelection sel) {
            var tips = new Gee.ArrayList<string> ();
            foreach (var rf in st.refs) {
                bool take = (sel.branches && rf.kind == RefKind.LOCAL_BRANCH)
                    || (sel.tags && rf.kind == RefKind.TAG)
                    || (rf.kind == RefKind.REMOTE_BRANCH && rf.remote_name != null && sel.remotes.contains (rf.remote_name));
                if (take) {
                    tips.add (rf.full_name);
                }
            }
            if (sel.head && st.head != null && !st.head.unborn && st.head.oid != null) {
                tips.add (st.head.oid.hex);
            }
            tips.add_all (sel.tips);
            return tips;
        }

        private Gee.ArrayList<Commit> query_log_commits (FakeRepoState st, LogQuery q) {
            if (q.walk_reflogs) {
                var rlist = new Gee.ArrayList<Commit> ();
                string? target_ref = (q.revisions.size > 0) ? q.revisions.get (0) : null;
                string? target_short = target_ref;
                if (target_short != null && target_short.has_prefix ("refs/heads/")) {
                    target_short = target_short.substring (11);
                }
                foreach (var re in st.reflog_entries) {
                    if (target_ref != null && target_ref != "" && target_ref != "HEAD") {
                        bool match_sel = re.selector.has_prefix (target_ref + "@{")
                            || (target_short != null && re.selector.has_prefix (target_short + "@{"))
                            || re.selector.has_prefix ("HEAD@{");
                        if (!match_sel) {
                            continue;
                        }
                    }
                    Commit? base_c = find_commit (st, re.new_oid.hex);
                    if (base_c != null) {
                        rlist.add (new Commit (
                            base_c.oid,
                            base_c.parents,
                            base_c.author,
                            base_c.committer,
                            base_c.subject,
                            re.selector,
                            re.message
                        ));
                    } else {
                        var parents = new Gee.ArrayList<Oid?> ();
                        if (re.old_oid != null) {
                            parents.add (re.old_oid);
                        }
                        rlist.add (new Commit (
                            re.new_oid,
                            parents,
                            re.committer,
                            re.committer,
                            re.message,
                            re.selector,
                            re.message
                        ));
                    }
                }
                int rstart = int.max (0, q.skip);
                int rend = (q.max_count >= 0) ? int.min (rlist.size, rstart + q.max_count) : rlist.size;
                var rbatch = new Gee.ArrayList<Commit> ();
                for (int i = rstart; i < rend; i++) {
                    rbatch.add (rlist.get (i));
                }
                return rbatch;
            }
            Gee.Set<string>? selected = null;
            if (q.no_walk) {
                selected = new Gee.HashSet<string> ();
                foreach (string rev in q.revisions) {
                    Oid? resolved = resolve (st, rev);
                    if (resolved != null) selected.add (resolved.hex);
                    else selected.add (rev);
                }
                foreach (string rev in q.extra_revisions) {
                    Oid? resolved = resolve (st, rev);
                    if (resolved != null) selected.add (resolved.hex);
                    else selected.add (rev);
                }
            } else if (q.revisions.size == 0 && q.selection != null) {
                var combined = selection_tips (st, q.selection);
                combined.add_all (q.extra_revisions);
                if (q.include_reflog) {
                    combined.add_all (compute_recyclable (st));
                }
                selected = (combined.size > 0) ? select_revisions (st, combined) : new Gee.HashSet<string> ();
                if (selected == null) {
                    selected = new Gee.HashSet<string> ();
                }
            } else if (q.revisions.size > 0) {
                var combined = new Gee.ArrayList<string> ();
                combined.add_all (q.revisions);
                combined.add_all (q.extra_revisions);
                if (q.include_reflog) {
                    combined.add_all (compute_recyclable (st));
                }
                selected = select_revisions (st, combined);
            }
            Gee.Set<string>? hide_recyclable = null;
            if (q.revisions.size == 0 && q.selection == null && !q.include_reflog) {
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
            return out_batch;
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
            Oid? start = resolve (st, name);
            if (start == null) {
                return new Gee.HashSet<string> ();
            }
            string? top_hex = st.commits.size > 0 ? st.commits.get (0).oid.hex : null;
            if (st.reachable_cache_len != st.commits.size || st.reachable_cache_top != top_hex) {
                st.cached_parents_of.clear ();
                foreach (var cm in st.commits) {
                    st.cached_parents_of.set (cm.oid.hex, cm.parents);
                }
                st.reachable_cache.clear ();
                st.reachable_cache_len = st.commits.size;
                st.reachable_cache_top = top_hex;
            }
            var cached = st.reachable_cache.get (start.hex);
            if (cached != null) {
                return cached;
            }
            var result = new Gee.HashSet<string> ();
            var queue = new Gee.ArrayQueue<string> ();
            queue.offer (start.hex);
            while (!queue.is_empty) {
                string hex = queue.poll ();
                if (!result.add (hex)) {
                    continue;
                }
                var ps = st.cached_parents_of.get (hex);
                if (ps != null) {
                    foreach (var p in ps) {
                        queue.offer (p.hex);
                    }
                }
            }
            var ro = result.read_only_view;
            st.reachable_cache.set (start.hex, ro);
            return ro;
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

        private Gee.List<FileDiff> diff_between_trees (
            FakeRepoState st,
            Gee.HashMap<string, GLib.Bytes> old_tree,
            Gee.HashMap<string, GLib.Bytes> new_tree,
            DiffSpec spec
        ) {
            var keys = new Gee.ArrayList<string> ();
            var seen = new Gee.HashSet<string> ();
            foreach (string p in st.path_order) {
                if ((old_tree.has_key (p) || new_tree.has_key (p)) && !seen.contains (p)) {
                    keys.add (p);
                    seen.add (p);
                }
            }
            var extra = new Gee.ArrayList<string> ();
            foreach (string p in old_tree.keys) {
                if (!seen.contains (p)) {
                    extra.add (p);
                    seen.add (p);
                }
            }
            foreach (string p in new_tree.keys) {
                if (!seen.contains (p)) {
                    extra.add (p);
                    seen.add (p);
                }
            }
            extra.sort ((a, b) => strcmp (a, b));
            keys.add_all (extra);

            var out_list = new Gee.ArrayList<FileDiff> ();
            foreach (string p in keys) {
                if (spec.paths.size > 0 && !(p in spec.paths)) {
                    continue;
                }
                var ob = old_tree.get (p);
                var nb = new_tree.get (p);
                if (same_bytes (ob, nb)) {
                    continue;
                }
                string mode = st.file_modes.has_key (p) ? st.file_modes.get (p) : "100644";
                var fd = build_file_diff_from_bytes (p, ob, nb, mode, spec.context_lines);
                if (fd != null) {
                    out_list.add (fd);
                }
            }
            return out_list.read_only_view;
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
            if (st.sample_diffs.size == 0) {
                if (spec.kind == DiffKind.COMMIT && spec.oid_a != null && st.commit_trees.has_key (spec.oid_a.hex)) {
                    var cm = find_commit (st, spec.oid_a.hex);
                    Gee.HashMap<string, GLib.Bytes> old_tree;
                    if (cm != null && cm.parents.size > 0 && st.commit_trees.has_key (cm.parents.get (0).hex)) {
                        old_tree = st.commit_trees.get (cm.parents.get (0).hex);
                    } else {
                        old_tree = new Gee.HashMap<string, GLib.Bytes> ();
                    }
                    var new_tree = st.commit_trees.get (spec.oid_a.hex);
                    return diff_between_trees (st, old_tree, new_tree, spec);
                }
                if (spec.kind == DiffKind.RANGE && spec.oid_a != null && spec.oid_b != null
                    && (st.commit_trees.has_key (spec.oid_a.hex) || st.commit_trees.has_key (spec.oid_b.hex))) {
                    var old_tree = tree_for_oid (st, (Oid) spec.oid_a);
                    var new_tree = tree_for_oid (st, (Oid) spec.oid_b);
                    return diff_between_trees (st, old_tree, new_tree, spec);
                }
            }
            if (spec.kind == DiffKind.INDEX_VS_HEAD && !has_staged_entry (st, spec.paths)) {
                return new Gee.ArrayList<FileDiff> ();   // nothing staged for these paths
            }
            if (spec.paths.size == 0) {
                if (st.sample_diffs.size > 0) {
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
                var list = new Gee.ArrayList<FileDiff> ();
                foreach (var entry in st.status.entries) {
                    bool include = false;
                    if (spec.kind == DiffKind.WORKTREE_VS_INDEX) {
                        include = (entry.worktree_status != FileStatus.UNMODIFIED && entry.worktree_status != FileStatus.UNTRACKED)
                            || entry.conflict != ConflictKind.NONE;
                    } else if (spec.kind == DiffKind.INDEX_VS_HEAD) {
                        include = entry.index_status != FileStatus.UNMODIFIED && entry.index_status != FileStatus.UNTRACKED;
                    } else if (spec.kind == DiffKind.WORKTREE_VS_HEAD) {
                        include = (entry.index_status != FileStatus.UNMODIFIED && entry.index_status != FileStatus.UNTRACKED)
                            || (entry.worktree_status != FileStatus.UNMODIFIED && entry.worktree_status != FileStatus.UNTRACKED)
                            || entry.conflict != ConflictKind.NONE;
                    }
                    if (!include) {
                        continue;
                    }
                    var synth = synthesize_diff (st, entry.path, spec.kind, spec.context_lines);
                    if (synth != null) {
                        list.add (synth);
                    }
                }
                return list.read_only_view;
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
            var st = state_for (r);
            if (q.path == "console/web/templates/propulsion.html" && st.sample_diffs.size > 0) {
                return sample.sample_blame;
            }
            Oid? target_oid = null;
            if (q.revision != null && q.revision.strip () != "") {
                target_oid = resolve (st, q.revision.strip ());
            } else {
                target_oid = st.head.oid;
            }
            GLib.Bytes? target_bytes = null;
            if (q.revision == null && st.worktree_files.has_key (q.path)) {
                target_bytes = st.worktree_files.get (q.path);
            } else if (target_oid != null && st.commit_trees.has_key (((Oid) target_oid).hex)) {
                target_bytes = st.commit_trees.get (((Oid) target_oid).hex).get (q.path);
            } else if (target_oid == st.head.oid && st.head_files.has_key (q.path)) {
                target_bytes = st.head_files.get (q.path);
            }
            if (target_bytes == null) {
                if (st.sample_diffs.size > 0) {
                    return sample.sample_blame;
                }
                throw new GitError.NOT_FOUND ("Blame path not found: %s", q.path);
            }
            bool unused_nl = true;
            var raw_lines = split_raw_lines (target_bytes, out unused_nl);
            int total = raw_lines.size;
            int lo = (q.start_line > 0) ? int.max (1, q.start_line) : 1;
            int hi = (q.end_line > 0) ? int.min (total, q.end_line) : total;
            var lines = new Gee.ArrayList<string> ();
            var hunks = new Gee.ArrayList<BlameHunk> ();

            // Build first-parent chain from target_oid so each line tracks the earliest touching commit
            // where the line stayed identical down the chain.
            var chain = new Gee.ArrayList<Commit> ();
            Oid? cur_oid = target_oid;
            var seen_oids = new Gee.HashSet<string> ();
            while (cur_oid != null && !seen_oids.contains (((Oid) cur_oid).hex)) {
                seen_oids.add (((Oid) cur_oid).hex);
                var cm = find_commit (st, ((Oid) cur_oid).hex);
                if (cm == null) {
                    break;
                }
                chain.add (cm);
                cur_oid = (cm.parents.size > 0) ? cm.parents.get (0) : null;
            }
            var fallback_sig = new Signature ("Test", "test@example.com", new GLib.DateTime.now_utc ());
            var fallback_oid = target_oid ?? Oid.parse (string.nfill (40, '0'));
            Commit? tip_cm = chain.size > 0 ? chain.get (0) : null;
            BlameCommit? cur_bc = null;
            int hunk_start = lo;
            int hunk_len = 0;
            for (int ln = lo; ln <= hi; ln++) {
                GLib.Bytes? unused_raw = null;
                string txt = PathUtil.decode_bytes (raw_lines.get (ln - 1).get_data (), out unused_raw);
                lines.add (txt);

                Commit? attr = tip_cm;
                for (int ci = 0; ci < chain.size; ci++) {
                    var cm = chain.get (ci);
                    var ctree = st.commit_trees.get (cm.oid.hex);
                    var cbytes = (ctree != null) ? ctree.get (q.path) : null;
                    if (cbytes == null) {
                        break;
                    }
                    bool p_nl = true;
                    var clines = split_raw_lines (cbytes, out p_nl);
                    bool found_line = false;
                    foreach (var cb in clines) {
                        GLib.Bytes? r2 = null;
                        if (PathUtil.decode_bytes (cb.get_data (), out r2) == txt) {
                            found_line = true;
                            break;
                        }
                    }
                    if (found_line) {
                        attr = cm;
                    } else {
                        break;
                    }
                }
                var bc = (attr != null)
                    ? new BlameCommit (attr.oid, attr.author, attr.committer, attr.subject)
                    : new BlameCommit (fallback_oid, fallback_sig, fallback_sig, "working");
                if (cur_bc != null && Oid.equal (cur_bc.oid, bc.oid)) {
                    hunk_len++;
                } else {
                    if (cur_bc != null && hunk_len > 0) {
                        hunks.add (new BlameHunk (cur_bc, q.path, hunk_start, hunk_start, hunk_len));
                    }
                    cur_bc = bc;
                    hunk_start = ln;
                    hunk_len = 1;
                }
            }
            if (cur_bc != null && hunk_len > 0) {
                hunks.add (new BlameHunk (cur_bc, q.path, hunk_start, hunk_start, hunk_len));
            }
            return new BlameResult (hunks, lines);
        }

        private GLib.Bytes? try_read_blob_bytes (FakeRepoState st, BlobSpec spec) {
            if (spec.path.length == 0) {
                return null;
            }
            if (spec.kind == BlobKind.INDEX_STAGE) {
                if (spec.stage == 1 && st.stage1_files.has_key (spec.path)) {
                    return st.stage1_files.get (spec.path);
                }
                if (spec.stage == 2 && st.stage2_files.has_key (spec.path)) {
                    return st.stage2_files.get (spec.path);
                }
                if (spec.stage == 3 && st.stage3_files.has_key (spec.path)) {
                    return st.stage3_files.get (spec.path);
                }
            }
            var cp = SampleData.conflict_panes ();
            if (spec.path == cp.file) {
                if (spec.kind == BlobKind.WORKTREE && !st.worktree_files.has_key (spec.path)) {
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
            if (spec.kind == BlobKind.WORKTREE && st.worktree_files.has_key (spec.path)) {
                return st.worktree_files.get (spec.path);
            }
            if ((spec.kind == BlobKind.INDEX || (spec.kind == BlobKind.INDEX_STAGE && spec.stage == 0)) &&
                st.index_files.has_key (spec.path)) {
                return st.index_files.get (spec.path);
            }
            // Check explicit historical commit tree first if populated.
            if (spec.kind == BlobKind.REVISION && spec.revision != null && st.commit_trees.has_key (spec.revision)) {
                var tree = st.commit_trees.get (spec.revision);
                if (tree.has_key (spec.path)) {
                    return tree.get (spec.path);
                }
            }
            // Only HEAD's version is modelled; other revisions are unknown to the demo.
            bool at_head = spec.revision == null || spec.revision == "" || spec.revision == "HEAD"
                || (st.head.oid != null && spec.revision == st.head.oid.hex);
            if (spec.kind == BlobKind.REVISION && at_head && st.head_files.has_key (spec.path)) {
                return st.head_files.get (spec.path);
            }
            return null;
        }

        public async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error {
            read_blob_calls++;
            yield async_hop ("read_blob", c);
            var st = state_for (r);
            var bytes = try_read_blob_bytes (st, spec);
            if (bytes != null) {
                return bytes;
            }
            throw new GitError.NOT_FOUND ("Sample blob not found: %s", spec.path);
        }

        public async int64 object_size (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("object_size", c);
            var bytes = try_read_blob_bytes (state_for (r), spec);
            return (bytes != null) ? (int64) bytes.get_size () : -1;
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

        public async ConfigSnapshot global_config (GLib.Cancellable? c = null) throws Error {
            yield async_hop ("global_config", c);
            var list = new Gee.ArrayList<ConfigEntry> ();
            list.add_all (global_config_entries);
            return new ConfigSnapshot (list);
        }

        public async Gee.List<WorktreeInfo> worktrees (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("worktrees", c);
            var list = new Gee.ArrayList<WorktreeInfo> ();
            list.add_all (state_for (r).worktrees);
            return list.read_only_view;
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
            yield async_hop ("line_history", c);
            var st = state_for (r);
            var list = new Gee.ArrayList<Commit> ();
            foreach (var cm in st.commits) {
                var det = st.details_by_oid.get (cm.oid.hex);
                bool touches = false;
                if (det != null) {
                    foreach (var ch in det.changes) {
                        if (ch.path == path || (follow_renames && ch.old_path == path)) {
                            touches = true;
                            break;
                        }
                    }
                } else {
                    var tree = st.commit_trees.get (cm.oid.hex);
                    if (tree != null && tree.has_key (path)) {
                        touches = true;
                    }
                }
                if (touches) {
                    list.add (cm);
                    if (max_count > 0 && list.size >= max_count) {
                        break;
                    }
                }
            }
            return list;
        }

        public async Gee.List<CommitDetails> pickaxe (
            RepoInfo r,
            PickaxeQuery q,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("pickaxe", c);
            var st = state_for (r);
            var results = new Gee.ArrayList<CommitDetails> ();
            if (q.search == "") {
                return results;
            }
            GLib.Regex? rx = null;
            if (q.is_regex) {
                try {
                    rx = new GLib.Regex (q.search);
                } catch (GLib.RegexError e) {
                    throw new GitError.FAILED ("Invalid pickaxe regex: %s", e.message);
                }
            }
            foreach (var cm in st.commits) {
                var matched_changes = new Gee.ArrayList<FileChange> ();
                var tree = st.commit_trees.get (cm.oid.hex);
                if (tree != null) {
                    foreach (var ent in tree.entries) {
                        if (q.paths.size > 0 && !(ent.key in q.paths)) {
                            continue;
                        }
                        GLib.Bytes? raw_bytes;
                        string txt = PathUtil.decode_bytes (ent.value.get_data (), out raw_bytes);
                        bool hit = rx != null ? rx.match (txt) : txt.contains (q.search);
                        if (hit) {
                            matched_changes.add (new FileChange (
                                ChangeKind.MODIFIED, ent.key, null, 0, 0, 0, false, "100644", "100644"
                            ));
                        }
                    }
                } else {
                    var det = st.details_by_oid.get (cm.oid.hex);
                    if (det != null && q.search in cm.subject) {
                        matched_changes.add_all (det.changes);
                    }
                }
                if (matched_changes.size > 0) {
                    results.add (new CommitDetails (cm, cm.subject, "", matched_changes));
                    if (q.max_count > 0 && results.size >= q.max_count) {
                        break;
                    }
                }
            }
            return results;
        }

        public async string? read_git_file (RepoInfo r, string name, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("read_git_file", c);
            return state_for (r).git_files.get (name);
        }

        public async int conflict_marker_size (RepoInfo r, string path, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("conflict_marker_size", c);
            return 7;
        }

        public async Gee.ArrayList<Gee.ArrayList<string>?> conflict_base_regions (
            RepoInfo r,
            ConflictEntry entry,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("conflict_base_regions", c);
            var st = state_for (r);
            var result = new Gee.ArrayList<Gee.ArrayList<string>?> ();
            if (st.stage1_files.has_key (entry.path)) {
                GLib.Bytes? unused_raw = null;
                string b_txt = PathUtil.decode_bytes (st.stage1_files.get (entry.path).get_data (), out unused_raw);
                string o_txt = st.stage2_files.has_key (entry.path)
                    ? PathUtil.decode_bytes (st.stage2_files.get (entry.path).get_data (), out unused_raw)
                    : "";
                string t_txt = st.stage3_files.has_key (entry.path)
                    ? PathUtil.decode_bytes (st.stage3_files.get (entry.path).get_data (), out unused_raw)
                    : "";
                int unused_hunks = 0;
                three_way_merge_text (b_txt, o_txt, t_txt, "ours", "base", "theirs", out unused_hunks, result);
            }
            return result;
        }

        public void close (RepoInfo r) {
            close_calls++;
        }

        // ---- GitOperations ------------------------------------------------------------------------

        public async void refresh_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            refresh_index_calls++;
            yield async_hop ("refresh_index", c);
        }

        private static void sync_submodule_worktree_oid (FakeRepoState st, string p) {
            if (st.file_modes.get (p) == "160000" && st.submodule_states.has_key (p)) {
                var sub_st = st.submodule_states.get (p);
                if (sub_st.head.oid != null) {
                    st.worktree_files.set (p, new GLib.Bytes (sub_st.head.oid.hex.data));
                }
            }
        }

        private static void sync_submodule_recorded_oids (FakeRepoState st) {
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (st.file_modes.get (sm.path) != "160000") {
                    continue;
                }
                var data = st.head_files.get (sm.path);
                if (data == null) {
                    continue;
                }
                string hex = ((string) data.get_data ()).strip ();
                var rec_oid = Oid.parse (hex);
                if (rec_oid == null) {
                    continue;
                }
                var next_state = (sm.state == SubmoduleState.UNINITIALIZED)
                    ? SubmoduleState.UNINITIALIZED
                    : ((sm.head_oid != null && Oid.equal ((Oid) sm.head_oid, (Oid) rec_oid))
                        ? SubmoduleState.SYNCED
                        : SubmoduleState.OUT_OF_DATE);
                var updated = new SubmoduleInfo (
                    sm.name, sm.path, sm.url, sm.branch, rec_oid, sm.head_oid,
                    next_state, sm.has_embedded_git_dir
                );
                updated.parent_key = sm.parent_key;
                updated.active_url = sm.active_url;
                updated.on_branch = sm.on_branch;
                updated.head_label = sm.head_label;
                updated.flags = new SubmoduleFlags (
                    next_state == SubmoduleState.OUT_OF_DATE, sm.flags.modified, sm.flags.untracked
                );
                updated.children.add_all (sm.children);
                st.submodules_list.set (i, updated);
            }
        }

        public async void stage (RepoInfo r, Gee.List<string> paths, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stage", c);
            var st = state_for (r);
            foreach (string p in paths) {
                sync_submodule_worktree_oid (st, p);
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
                sync_submodule_worktree_oid (st, p);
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

        public async void move_path (RepoInfo r, string from, string to, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("move_path", c);
            if (from == to) {
                return;
            }
            var st = state_for (r);
            if (st.worktree_files.has_key (to)) {
                throw new GitError.FAILED ("'%s' already exists.", to);
            }
            if (!st.worktree_files.has_key (from)) {
                throw new GitError.NOT_FOUND ("'%s' does not exist.", from);
            }
            if (st.index_files.has_key (from)) {
                st.index_files.set (to, st.index_files.get (from));
                st.index_files.unset (from);
            }
            if (st.file_modes.has_key (from)) {
                st.file_modes.set (to, st.file_modes.get (from));
            }
            st.worktree_files.set (to, st.worktree_files.get (from));
            st.worktree_files.unset (from);
            st.dirty_diff_paths.add (from);
            st.dirty_diff_paths.add (to);
            st.rebuild_status ();
        }

        public async void remove_paths (RepoInfo r, Gee.List<string> paths, bool keep_files, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("remove_paths", c);
            var st = state_for (r);
            foreach (string p in paths) {
                if (!st.index_files.has_key (p)) {
                    throw new GitError.FAILED ("fatal: pathspec '%s' did not match any files", p);
                }
            }
            foreach (string p in paths) {
                st.index_files.unset (p);
                st.conflict_by_path.unset (p);
                if (!keep_files) {
                    st.worktree_files.unset (p);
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
                if (st.state == RepoState.MERGING && st.seq_merge_other_oid != null && !req.drop_merge_head) {
                    parents.add (st.seq_merge_other_oid);
                }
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
            sync_submodule_recorded_oids (st);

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
            st.git_files.unset ("SQUASH_MSG");
            if ((st.state == RepoState.CHERRY_PICKING || st.state == RepoState.REVERTING)
                && st.seq_remaining_commits.size > 0) {
                st.seq_remaining_commits.remove_at (0);
                if (st.seq_remaining_commits.size > 0) {
                    st.seq_stop_reason = OperationStopReason.COMMITTED_AWAITING_CONTINUE;
                    st.seq_stopped_oid = null;
                    st.recompute_upstream_counts ();
                    st.rebuild_status ();
                    return new_oid;
                }
            }
            if (st.state == RepoState.REBASE_INTERACTIVE && st.seq_stop_reason == OperationStopReason.EDIT) {
                // Keep REBASE_INTERACTIVE state at edit stop until --continue runs.
                st.recompute_upstream_counts ();
                st.rebuild_status ();
                return new_oid;
            }
            st.clear_sequence_state ();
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
            // The shared list's HEAD marks are the main worktree's; a linked one gets its own in refs ().
            for (int i = 0; st.main_state == null && i < st.refs.size; i++) {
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
            sync_submodule_recorded_oids (st);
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
                bool is_current = st.head != null && st.head.branch == rf.short_name;
                string? in_use = is_current ? null : worktree_using_branch (st, rf.short_name);
                if (in_use != null) {
                    throw new GitError.CHECKED_OUT_ELSEWHERE ("Branch '%s' is checked out in another worktree (%s).", rf.short_name, in_use);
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

        public async void rename_tag (RepoInfo r, string old_name, string new_name, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("rename_tag", c);
            string? err = RefNameRules.validate_tag_name (new_name);
            if (err != null) {
                throw new GitError.INVALID_REF_NAME ("%s", err);
            }
            var st = state_for (r);
            int idx = -1;
            for (int i = 0; i < st.refs.size; i++) {
                var rf = st.refs.get (i);
                if (rf.kind == RefKind.TAG && (rf.short_name == old_name || rf.full_name == old_name)) {
                    idx = i;
                    break;
                }
            }
            if (idx < 0) {
                throw new GitError.NOT_FOUND ("error: tag '%s' not found.", old_name);
            }
            if (find_ref (st, "refs/tags/" + new_name, RefKind.TAG) != null) {
                throw new GitError.FAILED ("fatal: cannot lock ref 'refs/tags/%s': reference already exists", new_name);
            }
            var old_ref = st.refs.get (idx);
            st.refs.set (idx, new Ref ("refs/tags/" + new_name, new_name, RefKind.TAG, old_ref.target, old_ref.peeled, false));
        }

        public async void stash_push (RepoInfo r, string? message, bool include_untracked, bool keep_index, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_push", c);
            stash_push_filtered (state_for (r), message, include_untracked, keep_index, null);
        }

        public async void stash_push_paths (RepoInfo r, string? message, Gee.List<string> paths, bool include_untracked, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("stash_push", c);
            if (paths.size == 0) {
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — no files selected.");
            }
            var only = new Gee.HashSet<string> ();
            only.add_all (paths);
            var st = state_for (r);
            bool any = false;
            foreach (var e in st.status.entries) {
                if (only.contains (e.path) && (include_untracked || e.worktree_status != FileStatus.UNTRACKED)) {
                    any = true;
                    break;
                }
            }
            if (!any) {
                throw new GitError.NOTHING_TO_COMMIT ("Nothing to stash — the selected files have no changes.");
            }
            stash_push_filtered (st, message, include_untracked, false, only);
        }

        /* `only` limits the stash to those paths (null: every change). */
        private void stash_push_filtered (
            FakeRepoState st, string? message, bool include_untracked, bool keep_index, Gee.Set<string>? only
        ) throws GLib.Error {
            bool any_dirty = only != null;
            bool has_untracked = false;
            foreach (var e in (only != null ? new Gee.ArrayList<StatusEntry> () : st.status.entries)) {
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
                if (only != null && !only.contains (p)) {
                    continue;
                }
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
                    st.ignore_sample_unmerged = false;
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
            if (mode == ResetMode.KEEP || mode == ResetMode.MERGE) {
                yield reset_keeping_changes (st, target, target_tree, mode);
                return;
            }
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

        /*
         * `reset --keep` / `--merge`: move HEAD to `target`, update the files that differ
         * between HEAD and the target, and keep local changes elsewhere. Refuses (changing
         * nothing) when a file with local changes differs between HEAD and the target.
         * `--merge` also resets the index of every other file to the target.
         */
        private async void reset_keeping_changes (
            FakeRepoState st,
            Oid target,
            Gee.Map<string, GLib.Bytes>? target_tree,
            ResetMode mode
        ) throws GLib.Error {
            var tgt = new Gee.HashMap<string, GLib.Bytes> ();
            if (target_tree != null) {
                tgt.set_all (target_tree);
            }
            var paths = new Gee.TreeSet<string> ();
            paths.add_all (st.head_files.keys);
            paths.add_all (tgt.keys);
            var differing = new Gee.ArrayList<string> ();
            foreach (string p in paths) {
                if (!same_bytes (st.head_files.get (p), tgt.get (p))) {
                    differing.add (p);
                }
            }
            if (st.conflict_by_path.size > 0) {
                throw new GitError.FAILED ("error: you need to resolve your current index first");
            }
            foreach (string p in differing) {
                GLib.Bytes? head_v = st.head_files.get (p);
                if (!same_bytes (st.index_files.get (p), head_v) || !same_bytes (st.worktree_files.get (p), head_v)) {
                    throw new GitError.FAILED ("error: Entry '%s' not uptodate. Cannot merge.", p);
                }
            }
            Oid? old_head = st.head.oid;
            foreach (string p in differing) {
                GLib.Bytes? v = tgt.get (p);
                if (v == null) {
                    st.head_files.unset (p);
                    st.index_files.unset (p);
                    st.worktree_files.unset (p);
                } else {
                    if (!(p in st.path_order)) {
                        st.path_order.add (p);
                    }
                    st.head_files.set (p, v);
                    st.index_files.set (p, v);
                    st.worktree_files.set (p, v);
                }
                st.dirty_diff_paths.add (p);
            }
            if (mode == ResetMode.MERGE) {
                st.index_files.clear ();
                foreach (var entry in st.head_files.entries) {
                    st.index_files.set (entry.key, entry.value);
                    st.dirty_diff_paths.add (entry.key);
                }
            }
            st.git_files.unset ("MERGE_MSG");
            st.state = RepoState.CLEAN;
            set_head_and_branch_target (st, target);
            var sig = new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_local ());
            record_head_move (st, old_head, target, "reset: moving to " + target.short_hex (), sig);
            st.rebuild_status ();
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

        private Oid? find_merge_base (FakeRepoState st, Oid a, Oid b) {
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in st.commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            var dist_a = new Gee.HashMap<string, int> ();
            var q = new Gee.ArrayQueue<string> ();
            dist_a.set (a.hex, 0);
            q.offer (a.hex);
            while (!q.is_empty) {
                string cur = q.poll ();
                int d = dist_a.get (cur);
                var ps = parents_of.get (cur);
                if (ps != null) {
                    foreach (var p in ps) {
                        if (p != null && !dist_a.has_key (p.hex)) {
                            dist_a.set (p.hex, d + 1);
                            q.offer (p.hex);
                        }
                    }
                }
            }
            var seen_b = new Gee.HashSet<string> ();
            q.offer (b.hex);
            seen_b.add (b.hex);
            Oid? best = null;
            int best_dist = int.MAX;
            while (!q.is_empty) {
                string cur = q.poll ();
                if (dist_a.has_key (cur)) {
                    int d = dist_a.get (cur);
                    if (d < best_dist) {
                        best_dist = d;
                        best = Oid.parse (cur);
                    }
                    continue;
                }
                var ps = parents_of.get (cur);
                if (ps != null) {
                    foreach (var p in ps) {
                        if (p != null && seen_b.add (p.hex)) {
                            q.offer (p.hex);
                        }
                    }
                }
            }
            return best;
        }

        private Gee.HashMap<string, GLib.Bytes> tree_for_oid (FakeRepoState st, Oid? oid) {
            if (oid == null) {
                return new Gee.HashMap<string, GLib.Bytes> ();
            }
            var t = st.commit_trees.get (oid.hex);
            if (t != null) {
                var copy = new Gee.HashMap<string, GLib.Bytes> ();
                copy.set_all (t);
                return copy;
            }
            if (st.head.oid != null && Oid.equal (st.head.oid, oid)) {
                var copy = new Gee.HashMap<string, GLib.Bytes> ();
                copy.set_all (st.head_files);
                return copy;
            }
            return new Gee.HashMap<string, GLib.Bytes> ();
        }

        private int three_way_merge_into_state (
            FakeRepoState st,
            Gee.Map<string, GLib.Bytes> base_t,
            Gee.Map<string, GLib.Bytes> ours_t,
            Gee.Map<string, GLib.Bytes> theirs_t,
            string ours_label,
            string theirs_label,
            MergeStrategyOption bias,
            Gee.HashMap<string, GLib.Bytes> out_tree
        ) {
            var all_paths = new Gee.TreeSet<string> ();
            foreach (string p in base_t.keys) all_paths.add (p);
            foreach (string p in ours_t.keys) all_paths.add (p);
            foreach (string p in theirs_t.keys) all_paths.add (p);

            st.conflict_by_path.clear ();
            st.stage1_files.clear ();
            st.stage2_files.clear ();
            st.stage3_files.clear ();

            int conflict_count = 0;
            GLib.Bytes? unused_raw = null;
            foreach (string p in all_paths) {
                if (!(p in st.path_order)) {
                    st.path_order.add (p);
                }
                var b = base_t.get (p);
                var o = ours_t.get (p);
                var t = theirs_t.get (p);

                if (same_bytes (o, t)) {
                    apply_merged_path (st, out_tree, p, o);
                } else if (same_bytes (o, b)) {
                    apply_merged_path (st, out_tree, p, t);
                } else if (same_bytes (t, b)) {
                    apply_merged_path (st, out_tree, p, o);
                } else if (bias == MergeStrategyOption.OURS) {
                    apply_merged_path (st, out_tree, p, o);
                } else if (bias == MergeStrategyOption.THEIRS) {
                    apply_merged_path (st, out_tree, p, t);
                } else {
                    conflict_count++;
                    ConflictKind ck = ConflictKind.BOTH_MODIFIED;
                    if (b == null && o != null && t != null) {
                        ck = ConflictKind.BOTH_ADDED;
                    } else if (b != null && o != null && t == null) {
                        ck = ConflictKind.DELETED_BY_THEM;
                    } else if (b != null && o == null && t != null) {
                        ck = ConflictKind.DELETED_BY_US;
                    } else if (b != null && o == null && t == null) {
                        ck = ConflictKind.BOTH_DELETED;
                    }
                    st.conflict_by_path.set (p, ck);
                    if (b != null) st.stage1_files.set (p, b);
                    if (o != null) st.stage2_files.set (p, o);
                    if (t != null) st.stage3_files.set (p, t);

                    if (st.file_modes.get (p) == "160000") {
                        st.index_files.unset (p);
                    } else if (ck == ConflictKind.BOTH_MODIFIED || ck == ConflictKind.BOTH_ADDED) {
                        string b_txt = b != null ? PathUtil.decode_bytes (b.get_data (), out unused_raw) : "";
                        string o_txt = o != null ? PathUtil.decode_bytes (o.get_data (), out unused_raw) : "";
                        string t_txt = t != null ? PathUtil.decode_bytes (t.get_data (), out unused_raw) : "";
                        int hunk_conflicts = 0;
                        string marked = three_way_merge_text (
                            b_txt, o_txt, t_txt, ours_label, null, theirs_label, out hunk_conflicts
                        );
                        if (hunk_conflicts == 0) {
                            conflict_count--;
                            st.conflict_by_path.unset (p);
                            st.stage1_files.unset (p);
                            st.stage2_files.unset (p);
                            st.stage3_files.unset (p);
                            apply_merged_path (st, out_tree, p, new GLib.Bytes (marked.data));
                            continue;
                        }
                        st.worktree_files.set (p, new GLib.Bytes (marked.data));
                        st.index_files.unset (p);
                    } else if (ck == ConflictKind.DELETED_BY_THEM && o != null) {
                        st.worktree_files.set (p, o);
                        st.index_files.unset (p);
                    } else if (ck == ConflictKind.DELETED_BY_US && t != null) {
                        st.worktree_files.set (p, t);
                        st.index_files.unset (p);
                    } else {
                        st.worktree_files.unset (p);
                        st.index_files.unset (p);
                    }
                    st.dirty_diff_paths.add (p);
                }
            }
            return conflict_count;
        }

        private static string[] split_lines_lossless (string text) {
            if (text == "") {
                return new string[0];
            }
            var list = new Gee.ArrayList<string> ();
            int start = 0;
            int len = text.length;
            for (int i = 0; i < len; i++) {
                if (text[i] == '\n') {
                    list.add (text.substring (start, i - start + 1));
                    start = i + 1;
                }
            }
            if (start < len) {
                list.add (text.substring (start, len - start));
            }
            return list.to_array ();
        }

        private static int[] lcs_align_base (string[] b, string[] s) {
            int nb = b.length;
            int ns = s.length;
            var map = new int[nb];
            for (int i = 0; i < nb; i++) {
                map[i] = -1;
            }
            if (nb == 0 || ns == 0 || (int64) nb * (int64) ns > 40000) {
                return map;
            }
            int stride = ns + 1;
            var dp = new int[(nb + 1) * stride];
            for (int i = nb - 1; i >= 0; i--) {
                for (int j = ns - 1; j >= 0; j--) {
                    if (b[i] == s[j]) {
                        dp[i * stride + j] = 1 + dp[(i + 1) * stride + (j + 1)];
                    } else {
                        int a1 = dp[(i + 1) * stride + j];
                        int a2 = dp[i * stride + (j + 1)];
                        dp[i * stride + j] = (a1 >= a2) ? a1 : a2;
                    }
                }
            }
            int i = 0;
            int j = 0;
            while (i < nb && j < ns) {
                if (b[i] == s[j]) {
                    map[i] = j;
                    i++;
                    j++;
                } else if (dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)]) {
                    i++;
                } else {
                    j++;
                }
            }
            return map;
        }

        private static bool slices_equal (string[] a, int af, int at, string[] b, int bf, int bt) {
            if ((at - af) != (bt - bf)) {
                return false;
            }
            for (int k = 0; k < (at - af); k++) {
                if (a[af + k] != b[bf + k]) {
                    return false;
                }
            }
            return true;
        }

        private static void append_slice (GLib.StringBuilder sb, string[] arr, int from, int to) {
            for (int k = from; k < to; k++) {
                sb.append (arr[k]);
            }
        }

        private static string three_way_merge_text (
            string base_text,
            string ours_text,
            string theirs_text,
            string ours_label,
            string? base_label,
            string theirs_label,
            out int hunk_conflicts,
            Gee.ArrayList<Gee.ArrayList<string>?>? out_base_regions = null
        ) {
            hunk_conflicts = 0;
            string[] b = split_lines_lossless (base_text);
            string[] o = split_lines_lossless (ours_text);
            string[] t = split_lines_lossless (theirs_text);
            int[] map_o = lcs_align_base (b, o);
            int[] map_t = lcs_align_base (b, t);

            var sb = new GLib.StringBuilder ();
            int nb = b.length;
            int cur_b = 0;
            int cur_o = 0;
            int cur_t = 0;

            for (int bi = 0; bi <= nb; bi++) {
                int next_o;
                int next_t;
                if (bi < nb) {
                    if (map_o[bi] < cur_o || map_t[bi] < cur_t) {
                        continue;
                    }
                    next_o = map_o[bi];
                    next_t = map_t[bi];
                } else {
                    next_o = o.length;
                    next_t = t.length;
                }

                if (cur_b < bi || cur_o < next_o || cur_t < next_t) {
                    bool o_eq_t = slices_equal (o, cur_o, next_o, t, cur_t, next_t);
                    bool o_eq_b = slices_equal (o, cur_o, next_o, b, cur_b, bi);
                    bool t_eq_b = slices_equal (t, cur_t, next_t, b, cur_b, bi);
                    if (o_eq_t || t_eq_b) {
                        append_slice (sb, o, cur_o, next_o);
                    } else if (o_eq_b) {
                        append_slice (sb, t, cur_t, next_t);
                    } else {
                        hunk_conflicts++;
                        if (out_base_regions != null) {
                            var base_lines = new Gee.ArrayList<string> ();
                            for (int k = cur_b; k < bi; k++) {
                                string bl = b[k];
                                if (bl.has_suffix ("\n")) bl = bl.substring (0, bl.length - 1);
                                if (bl.has_suffix ("\r")) bl = bl.substring (0, bl.length - 1);
                                base_lines.add (bl);
                            }
                            out_base_regions.add (base_lines);
                        }
                        sb.append ("<<<<<<< ");
                        sb.append (ours_label);
                        sb.append_c ('\n');
                        append_slice (sb, o, cur_o, next_o);
                        if (next_o > cur_o && !o[next_o - 1].has_suffix ("\n")) sb.append_c ('\n');
                        if (base_label != null) {
                            sb.append ("||||||| ");
                            sb.append (base_label);
                            sb.append_c ('\n');
                            append_slice (sb, b, cur_b, bi);
                            if (bi > cur_b && !b[bi - 1].has_suffix ("\n")) sb.append_c ('\n');
                        }
                        sb.append ("=======\n");
                        append_slice (sb, t, cur_t, next_t);
                        if (next_t > cur_t && !t[next_t - 1].has_suffix ("\n")) sb.append_c ('\n');
                        sb.append (">>>>>>> ");
                        sb.append (theirs_label);
                        sb.append_c ('\n');
                    }
                }

                if (bi < nb) {
                    sb.append (b[bi]);
                    cur_b = bi + 1;
                    cur_o = next_o + 1;
                    cur_t = next_t + 1;
                }
            }
            return sb.str;
        }

        private static void apply_merged_path (
            FakeRepoState st,
            Gee.HashMap<string, GLib.Bytes> out_tree,
            string p,
            GLib.Bytes? val
        ) {
            if (val != null) {
                out_tree.set (p, val);
                st.index_files.set (p, val);
                st.worktree_files.set (p, val);
            } else {
                out_tree.unset (p);
                st.index_files.unset (p);
                st.worktree_files.unset (p);
            }
            st.dirty_diff_paths.add (p);
        }

        private Gee.ArrayList<FileChange> compute_tree_changes (
            Gee.Map<string, GLib.Bytes> base_t,
            Gee.Map<string, GLib.Bytes> next_t
        ) {
            var changes = new Gee.ArrayList<FileChange> ();
            var paths = new Gee.TreeSet<string> ();
            foreach (string p in base_t.keys) paths.add (p);
            foreach (string p in next_t.keys) paths.add (p);
            foreach (string p in paths) {
                var ob = base_t.get (p);
                var nb = next_t.get (p);
                if (ob == null && nb != null) {
                    changes.add (new FileChange (ChangeKind.ADDED, p, null, 0, 1, 0, false, "000000", "100644"));
                } else if (ob != null && nb == null) {
                    changes.add (new FileChange (ChangeKind.DELETED, p, null, 0, 0, 1, false, "100644", "000000"));
                } else if (ob != null && nb != null && !same_bytes (ob, nb)) {
                    changes.add (new FileChange (ChangeKind.MODIFIED, p, null, 0, 1, 1, false, "100644", "100644"));
                }
            }
            return changes;
        }

        private void ensure_fake_clean_for_op (FakeRepoState st, string op_name, bool allow_autostash) throws GitError {
            if (st.state != RepoState.CLEAN || st.conflict_by_path.size > 0) {
                throw new GitError.UNMERGED_FILES ("You have unmerged files or an operation in progress.");
            }
            if (st.status != null && st.status.entries.size > 0 && !allow_autostash) {
                var paths = new Gee.ArrayList<string> ();
                foreach (var e in st.status.entries) {
                    if (e.worktree_status != FileStatus.UNTRACKED) {
                        paths.add (e.path);
                    }
                }
                if (paths.size > 0) {
                    throw new GitError.WOULD_OVERWRITE (
                        "error: Your local changes to the following files would be overwritten by %s:\n\t%s\nPlease commit your changes or stash them before you %s.",
                        op_name, join_strings (paths, "\n\t"), op_name
                    );
                }
            }
        }

        private Oid record_fake_commit (
            FakeRepoState st,
            string full_msg,
            Gee.ArrayList<Oid?> parents,
            Gee.HashMap<string, GLib.Bytes> next_tree,
            string reflog_action,
            Signature? author_override = null
        ) {
            var now = new GLib.DateTime.now_utc ();
            var committer = new Signature ("Fake User", "fake@example.com", now);
            Signature author = author_override ?? committer;
            Oid? old_head = st.head.oid;
            var base_t = old_head != null ? st.head_files : new Gee.HashMap<string, GLib.Bytes> ();
            var changes = compute_tree_changes (base_t, next_tree);
            Oid new_oid = st.next_commit_oid (full_msg);
            int nl = full_msg.index_of_char ('\n');
            string subj = nl >= 0 ? full_msg.substring (0, nl) : full_msg;
            string body = nl >= 0 ? full_msg.substring (nl + 1).strip () : "";
            var cm = new Commit (new_oid, parents, author, committer, subj);
            var det = new CommitDetails (cm, full_msg, body, changes, parents.size > 0 ? parents.get (0) : null);
            st.commits.insert (0, cm);
            st.details_by_oid.set (new_oid.hex, det);
            st.commit_trees.set (new_oid.hex, next_tree);
            st.head_files.clear ();
            st.head_files.set_all (next_tree);
            set_head_and_branch_target (st, new_oid);
            record_head_move (st, old_head, new_oid, reflog_action, committer);
            return new_oid;
        }

        private async string? push_fake_autostash (RepoInfo r, FakeRepoState st, GLib.Cancellable? c) throws GLib.Error {
            if (st.status == null || st.status.entries.size == 0) {
                return null;
            }
            yield stash_push (r, "NoGit autostash", true, false, c);
            return st.stashes.size > 0 ? st.stashes.get (0).oid.hex : null;
        }

        private async void pop_fake_autostash (RepoInfo r, FakeRepoState st, GLib.Cancellable? c) throws GLib.Error {
            if (st.seq_autostash_ref == null) {
                return;
            }
            string saved = st.seq_autostash_ref;
            st.seq_autostash_ref = null;
            int idx = -1;
            for (int i = 0; i < st.stashes.size; i++) {
                if (st.stashes.get (i).oid.hex == saved) {
                    idx = i;
                    break;
                }
            }
            if (idx >= 0) {
                yield stash_apply (r, idx, true, c, Oid.parse (saved));
            }
        }

        public async SequenceResult merge (RepoInfo r, MergeRequest req, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("merge", c);
            var st = state_for (r);
            string target = req.target.strip ();
            if (target == "") {
                throw new GitError.FAILED ("Merge target cannot be empty.");
            }
            ensure_fake_clean_for_op (st, "merge", req.autostash);
            Oid? target_oid = resolve (st, target);
            if (target_oid == null) {
                throw new GitError.NOT_FOUND ("merge: %s - not something we can merge", target);
            }
            ensure_head_tree_saved (st);

            if (st.head.oid != null && (Oid.equal (st.head.oid, target_oid) || st.is_ancestor_oid (target_oid, st.head.oid))) {
                return new SequenceResult (SequenceStatus.UP_TO_DATE, null, 0, 0, "Already up to date");
            }

            bool can_ff = (st.head.oid == null || st.is_ancestor_oid (st.head.oid, target_oid));
            if (!can_ff && req.mode == MergeMode.FF_ONLY) {
                throw new GitError.NOT_FAST_FORWARD ("fatal: Not possible to fast-forward, aborting.");
            }

            Oid? base_oid = (st.head.oid != null) ? find_merge_base (st, st.head.oid, target_oid) : null;
            if (base_oid == null && st.head.oid != null && !req.allow_unrelated_histories) {
                throw new GitError.UNRELATED_HISTORIES ("fatal: refusing to merge unrelated histories");
            }

            string? autostash_oid = req.autostash ? yield push_fake_autostash (r, st, c) : null;

            if (can_ff && (req.mode == MergeMode.DEFAULT || req.mode == MergeMode.FF_ONLY)) {
                var target_tree = tree_for_oid (st, target_oid);
                st.head_files.clear ();
                st.head_files.set_all (target_tree);
                st.index_files.clear ();
                st.index_files.set_all (target_tree);
                st.worktree_files.clear ();
                st.worktree_files.set_all (target_tree);
                Oid? old_head = st.head.oid;
                set_head_and_branch_target (st, target_oid);
                record_head_move (st, old_head, target_oid, "merge " + target + ": Fast-forward",
                    new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_utc ()));
                if (autostash_oid != null) {
                    st.seq_autostash_ref = autostash_oid;
                    yield pop_fake_autostash (r, st, c);
                }
                st.recompute_upstream_counts ();
                st.rebuild_status ();
                return new SequenceResult (SequenceStatus.FAST_FORWARD, null, 0, 0, "Fast-forwarded to %s".printf (target));
            }

            var base_t = tree_for_oid (st, base_oid);
            var ours_t = tree_for_oid (st, st.head.oid);
            var theirs_t = tree_for_oid (st, target_oid);
            var merged_t = new Gee.HashMap<string, GLib.Bytes> ();
            int conflicts_n = three_way_merge_into_state (
                st, base_t, ours_t, theirs_t, "HEAD", target, req.bias, merged_t
            );

            string default_msg = "Merge branch '%s'".printf (target);
            string msg = (req.message != null && req.message.strip () != "") ? req.message.strip () : default_msg;

            if (conflicts_n > 0) {
                st.seq_pre_head = st.head.oid;
                st.seq_merge_other_oid = (req.mode == MergeMode.SQUASH) ? null : target_oid;
                st.seq_merge_source = default_msg;
                st.seq_stopped_oid = target_oid;
                st.seq_stop_reason = OperationStopReason.CONFLICTS;
                if (req.mode == MergeMode.SQUASH) {
                    st.git_files.set ("SQUASH_MSG", "Squashed commit of the following:\n\n" + target);
                    st.state = RepoState.SQUASH_MERGING;
                } else {
                    st.git_files.set ("MERGE_MSG", msg + "\n");
                    st.state = RepoState.MERGING;
                }
                st.rebuild_status ();
                return new SequenceResult (
                    SequenceStatus.CONFLICTS,
                    target_oid,
                    0,
                    0,
                    "Merge stopped with conflicts",
                    OperationStopReason.CONFLICTS
                );
            }

            if (req.mode == MergeMode.SQUASH) {
                st.git_files.set ("SQUASH_MSG", "Squashed commit of the following:\n\n" + target);
                st.rebuild_status ();
                if (autostash_oid != null) {
                    st.seq_autostash_ref = autostash_oid;
                    yield pop_fake_autostash (r, st, c);
                }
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
                // Like `git merge --no-commit`: the result is staged, MERGE_HEAD/MERGE_MSG stay.
                st.seq_pre_head = st.head.oid;
                st.seq_merge_other_oid = target_oid;
                st.seq_merge_source = default_msg;
                st.git_files.set ("MERGE_MSG", msg + "\n");
                st.state = RepoState.MERGING;
                st.rebuild_status ();
                if (autostash_oid != null) {
                    st.seq_autostash_ref = autostash_oid;
                    yield pop_fake_autostash (r, st, c);
                }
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

            var parents = new Gee.ArrayList<Oid?> ();
            if (st.head.oid != null) parents.add (st.head.oid);
            parents.add (target_oid);
            record_fake_commit (st, msg, parents, merged_t, "merge " + target);
            if (autostash_oid != null) {
                st.seq_autostash_ref = autostash_oid;
                yield pop_fake_autostash (r, st, c);
            }
            st.recompute_upstream_counts ();
            st.rebuild_status ();
            return new SequenceResult (SequenceStatus.OK, null, 0, 0, "Merged %s".printf (target));
        }

        private void collect_rebase_dfs (
            FakeRepoState st,
            Oid oid,
            Gee.Set<string> excluded,
            Gee.Set<string> seen,
            Gee.ArrayList<Oid?> out_list
        ) {
            if (excluded.contains (oid.hex) || !seen.add (oid.hex)) {
                return;
            }
            var cm = find_commit (st, oid.hex);
            if (cm != null) {
                foreach (var p in cm.parents) {
                    if (p != null) {
                        collect_rebase_dfs (st, p, excluded, seen, out_list);
                    }
                }
                if (cm.parents.size <= 1) {
                    out_list.add (oid);
                }
            } else {
                out_list.add (oid);
            }
        }

        private Gee.ArrayList<Oid?> collect_linear_commits (FakeRepoState st, Oid exclude_oid, Oid tip_oid) {
            var excluded = reachable (st, exclude_oid.hex);
            var rev = new Gee.ArrayList<Oid?> ();
            var seen = new Gee.HashSet<string> ();
            collect_rebase_dfs (st, tip_oid, excluded, seen, rev);
            return rev;
        }

        public async SequenceResult rebase (
            RepoInfo r,
            RebaseRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("rebase", c);
            var st = state_for (r);
            string upstream = req.upstream.strip ();
            if (upstream == "") {
                throw new GitError.FAILED ("Rebase upstream cannot be empty.");
            }
            ensure_fake_clean_for_op (st, "rebase", req.autostash);
            Oid? up_oid = resolve (st, upstream);
            if (up_oid == null) {
                throw new GitError.NOT_FOUND ("fatal: invalid upstream '%s'", upstream);
            }
            Oid? onto_oid = up_oid;
            if (req.onto != null && req.onto.strip () != "") {
                onto_oid = resolve (st, req.onto.strip ());
                if (onto_oid == null) {
                    throw new GitError.NOT_FOUND ("fatal: invalid upstream '%s'", req.onto);
                }
            }
            if (st.head.oid == null) {
                throw new GitError.FAILED ("Cannot rebase on unborn HEAD.");
            }
            ensure_head_tree_saved (st);

            var todo = collect_linear_commits (st, up_oid, st.head.oid);
            if (todo.size == 0) {
                if (!Oid.equal (st.head.oid, onto_oid)) {
                    string? ff_autostash = req.autostash ? yield push_fake_autostash (r, st, c) : null;
                    var target_tree = tree_for_oid (st, onto_oid);
                    st.head_files.clear ();
                    st.head_files.set_all (target_tree);
                    st.index_files.clear ();
                    st.index_files.set_all (target_tree);
                    st.worktree_files.clear ();
                    st.worktree_files.set_all (target_tree);
                    Oid? old_head = st.head.oid;
                    set_head_and_branch_target (st, onto_oid);
                    record_head_move (st, old_head, onto_oid, "rebase (finish): returning to refs/heads/" + (st.head.branch ?? "HEAD"),
                        new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_utc ()));
                    if (ff_autostash != null) {
                        st.seq_autostash_ref = ff_autostash;
                        yield pop_fake_autostash (r, st, c);
                    }
                    st.recompute_upstream_counts ();
                    st.rebuild_status ();
                    return new SequenceResult (SequenceStatus.FAST_FORWARD, null, 0, 0, "Fast-forwarded %s".printf (upstream));
                }
                return new SequenceResult (SequenceStatus.UP_TO_DATE, null, 0, 0, "Current branch is up to date");
            }

            bool interactive = (req.interactive_dir != null && req.interactive_dir != "");
            var inter_commits = new Gee.ArrayList<Oid?> ();
            var inter_ops = new Gee.ArrayList<string> ();
            if (interactive) {
                if (req.interactive_plan_files != null && req.interactive_plan_files.size > 0) {
                    GLib.DirUtils.create_with_parents (req.interactive_dir, 0700);
                    foreach (var entry in req.interactive_plan_files.entries) {
                        try {
                            GLib.FileUtils.set_contents (
                                GLib.Path.build_filename (req.interactive_dir, entry.key),
                                entry.value
                            );
                        } catch (GLib.Error e) {
                            throw new GitError.FAILED ("Failed to write interactive rebase plan: %s", e.message);
                        }
                    }
                }
                string exp_path = GLib.Path.build_filename (req.interactive_dir, "expected");
                string todo_path = GLib.Path.build_filename (req.interactive_dir, "todo");
                string exp_raw = "";
                string todo_raw = "";
                try {
                    GLib.FileUtils.get_contents (exp_path, out exp_raw);
                    GLib.FileUtils.get_contents (todo_path, out todo_raw);
                } catch (GLib.Error e) {
                    throw new GitError.FAILED ("Failed to read interactive rebase plan: %s", e.message);
                }
                var exp_oids = new Gee.ArrayList<string> ();
                foreach (string l in exp_raw.split ("\n")) {
                    string s = l.strip ().ascii_down ();
                    if (s != "") exp_oids.add (s);
                }
                bool match = (exp_oids.size == todo.size);
                for (int i = 0; match && i < todo.size; i++) {
                    string e = exp_oids.get (i);
                    string a = todo.get (i).hex.ascii_down ();
                    if (!e.has_prefix (a) && !a.has_prefix (e)) {
                        match = false;
                    }
                }
                if (!match) {
                    throw new GitError.FAILED ("History changed since the plan was made; reopen Interactive Rebase");
                }
                foreach (string l in todo_raw.split ("\n")) {
                    string s = l.strip ();
                    if (s == "" || s.has_prefix ("#") || s == "noop") continue;
                    if (s.has_prefix ("exec ")) {
                        string? msg_file = parse_fake_exec_msg_file (s);
                        if (msg_file != null) {
                            inter_commits.add (up_oid);
                            inter_ops.add ("exec:" + msg_file);
                        }
                        continue;
                    }
                    int sp = s.index_of_char (' ');
                    if (sp <= 0) continue;
                    string verb = s.substring (0, sp).strip ();
                    string rest = s.substring (sp + 1).strip ();
                    int sp2 = rest.index_of_char (' ');
                    string oid_tok = (sp2 > 0) ? rest.substring (0, sp2).strip () : rest;
                    if (verb == "drop" || verb == "d") continue;
                    Oid? matched_oid = null;
                    foreach (var coid in todo) {
                        if (coid.hex.ascii_down ().has_prefix (oid_tok.ascii_down ())) {
                            matched_oid = coid;
                            break;
                        }
                    }
                    if (matched_oid == null) matched_oid = resolve (st, oid_tok);
                    if (matched_oid == null) {
                        throw new GitError.FAILED ("Invalid commit '%s' in interactive rebase plan.", oid_tok);
                    }
                    string norm_verb = (verb == "fixup" || verb == "f")
                        ? "fixup"
                        : ((verb == "edit" || verb == "e") ? "edit" : "pick");
                    inter_commits.add (matched_oid);
                    inter_ops.add (norm_verb);
                }
            }

            string? autostash_oid = req.autostash ? yield push_fake_autostash (r, st, c) : null;
            st.seq_pre_head = st.head.oid;
            st.seq_head_name = st.head.branch;
            st.seq_onto_oid = onto_oid;
            st.seq_is_rebase = true;
            st.seq_is_revert = false;
            st.seq_is_interactive = interactive;
            st.seq_autostash_ref = autostash_oid;
            st.seq_remaining_commits.clear ();
            st.seq_interactive_ops.clear ();
            if (interactive) {
                st.seq_remaining_commits.add_all (inter_commits);
                st.seq_interactive_ops.add_all (inter_ops);
            } else {
                st.seq_remaining_commits.add_all (todo);
            }
            st.seq_total = st.seq_remaining_commits.size;
            st.seq_step = 0;

            var onto_tree = tree_for_oid (st, onto_oid);
            st.head_files.clear ();
            st.head_files.set_all (onto_tree);
            st.index_files.clear ();
            st.index_files.set_all (onto_tree);
            st.worktree_files.clear ();
            st.worktree_files.set_all (onto_tree);
            st.head = new HeadInfo (st.head.branch, onto_oid, st.head.detached, false);

            return yield run_fake_sequence (r, st, false, progress, c);
        }

        private static string? parse_fake_exec_msg_file (string line) {
            int f_idx = line.index_of (" -F ");
            if (f_idx < 0) return null;
            string arg = line.substring (f_idx + 4).strip ();
            if (arg.has_prefix ("'") && arg.has_suffix ("'") && arg.length >= 2) {
                return arg.substring (1, arg.length - 2).replace ("'\\''", "'");
            }
            if (arg.has_prefix ("\"") && arg.has_suffix ("\"") && arg.length >= 2) {
                return arg.substring (1, arg.length - 2);
            }
            return arg;
        }

        public async SequenceResult cherry_pick (
            RepoInfo r,
            CherryPickRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("cherry_pick", c);
            var st = state_for (r);
            if (req.commits.size == 0) {
                throw new GitError.FAILED ("No commits selected to cherry-pick.");
            }
            ensure_fake_clean_for_op (st, "cherry-pick", req.autostash);
            ensure_head_tree_saved (st);

            foreach (var oid in req.commits) {
                var cm = find_commit (st, oid.hex);
                if (cm == null) {
                    throw new GitError.NOT_FOUND ("fatal: bad revision '%s'", oid.hex);
                }
                if (cm.parents.size > 1 && req.mainline_parent <= 0) {
                    throw new GitError.MERGE_COMMIT_NEEDS_MAINLINE (
                        "error: commit %s is a merge but no -m option was given.", oid.short_hex ()
                    );
                }
            }

            string? autostash_oid = req.autostash ? yield push_fake_autostash (r, st, c) : null;
            st.seq_pre_head = st.head.oid;
            st.seq_head_name = st.head.branch;
            st.seq_is_rebase = false;
            st.seq_is_revert = false;
            st.seq_append_origin = req.append_origin;
            st.seq_mainline_parent = req.mainline_parent;
            st.seq_autostash_ref = autostash_oid;
            st.seq_remaining_commits.clear ();
            st.seq_remaining_commits.add_all (req.commits);
            st.seq_total = req.commits.size;
            st.seq_step = 0;

            return yield run_fake_sequence (r, st, false, progress, c);
        }

        public async SequenceResult revert_many (
            RepoInfo r,
            RevertRequest req,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("revert_many", c);
            var st = state_for (r);
            if (req.commits.size == 0) {
                throw new GitError.FAILED ("No commits selected to revert.");
            }
            ensure_fake_clean_for_op (st, "revert", req.autostash);
            ensure_head_tree_saved (st);

            foreach (var oid in req.commits) {
                var cm = find_commit (st, oid.hex);
                if (cm == null) {
                    throw new GitError.NOT_FOUND ("fatal: bad revision '%s'", oid.hex);
                }
                if (cm.parents.size > 1 && req.mainline_parent <= 0) {
                    throw new GitError.MERGE_COMMIT_NEEDS_MAINLINE (
                        "error: commit %s is a merge but no -m option was given.", oid.short_hex ()
                    );
                }
            }

            string? autostash_oid = req.autostash ? yield push_fake_autostash (r, st, c) : null;
            st.seq_pre_head = st.head.oid;
            st.seq_head_name = st.head.branch;
            st.seq_is_rebase = false;
            st.seq_is_revert = true;
            st.seq_mainline_parent = req.mainline_parent;
            st.seq_autostash_ref = autostash_oid;
            st.seq_remaining_commits.clear ();
            st.seq_remaining_commits.add_all (req.commits);
            st.seq_total = req.commits.size;
            st.seq_step = 0;

            return yield run_fake_sequence (r, st, false, progress, c);
        }

        private async SequenceResult run_fake_sequence (
            RepoInfo r,
            FakeRepoState st,
            bool skip_current,
            ProgressSink? progress = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            if (skip_current && st.seq_remaining_commits.size > 0) {
                st.seq_remaining_commits.remove_at (0);
                if (st.seq_is_interactive && st.seq_interactive_ops.size > 0) {
                    st.seq_interactive_ops.remove_at (0);
                }
                st.conflict_by_path.clear ();
                st.stage1_files.clear ();
                st.stage2_files.clear ();
                st.stage3_files.clear ();
                st.index_files.clear ();
                st.index_files.set_all (st.head_files);
                st.worktree_files.clear ();
                st.worktree_files.set_all (st.head_files);
                st.git_files.unset ("MERGE_MSG");
            }

            while (st.seq_remaining_commits.size > 0) {
                string inter_op = (st.seq_is_interactive && st.seq_interactive_ops.size > 0)
                    ? st.seq_interactive_ops.get (0)
                    : "pick";
                if (inter_op.has_prefix ("exec:")) {
                    string msg_path = inter_op.substring (5);
                    string raw_msg = "";
                    try {
                        GLib.FileUtils.get_contents (msg_path, out raw_msg);
                    } catch (GLib.Error e) {
                        throw new GitError.FAILED ("Failed to read interactive amend message: %s", e.message);
                    }
                    string trimmed = raw_msg.chomp ();
                    if (st.head.oid != null) {
                        var head_cm = find_commit (st, st.head.oid.hex);
                        var parents = new Gee.ArrayList<Oid?> ();
                        if (head_cm != null) parents.add_all (head_cm.parents);
                        var tree = new Gee.HashMap<string, GLib.Bytes> ();
                        tree.set_all (st.head_files);
                        record_fake_commit (st, trimmed, parents, tree, "rebase",
                            head_cm != null ? head_cm.author : null);
                    }
                    st.seq_remaining_commits.remove_at (0);
                    st.seq_interactive_ops.remove_at (0);
                    continue;
                }

                Oid commit_oid = st.seq_remaining_commits.get (0);
                st.seq_step++;
                if (progress != null && st.seq_total > 0) {
                    progress.report ("Rebasing", (double) st.seq_step / (double) st.seq_total,
                        "%d/%d".printf (st.seq_step, st.seq_total));
                }

                var cm = find_commit (st, commit_oid.hex);
                var det = st.details_by_oid.get (commit_oid.hex);
                Oid? parent_oid = null;
                if (cm != null && cm.parents.size > 0) {
                    int pidx = (st.seq_mainline_parent > 0 && st.seq_mainline_parent <= cm.parents.size)
                        ? st.seq_mainline_parent - 1
                        : 0;
                    parent_oid = cm.parents.get (pidx);
                }

                var commit_t = tree_for_oid (st, commit_oid);
                var parent_t = tree_for_oid (st, parent_oid);
                var base_t = st.seq_is_revert ? commit_t : parent_t;
                var theirs_t = st.seq_is_revert ? parent_t : commit_t;
                var ours_t = new Gee.HashMap<string, GLib.Bytes> ();
                ours_t.set_all (st.head_files);

                var next_tree = new Gee.HashMap<string, GLib.Bytes> ();
                string theirs_lbl = cm != null ? "%s (%s)".printf (cm.oid.short_hex (), cm.subject) : commit_oid.short_hex ();
                int conflicts_n = three_way_merge_into_state (
                    st, base_t, ours_t, theirs_t, "HEAD", theirs_lbl, MergeStrategyOption.NONE, next_tree
                );

                string msg;
                if (st.seq_is_revert && cm != null) {
                    msg = "Revert \"%s\"\n\nThis reverts commit %s.\n".printf (cm.subject, cm.oid.hex);
                } else {
                    msg = det != null ? det.message : (cm != null ? cm.subject : commit_oid.short_hex ());
                    if (!st.seq_is_rebase && st.seq_append_origin) {
                        msg = "%s\n\n(cherry picked from commit %s)".printf (msg.chomp (), commit_oid.hex);
                    }
                }

                if (conflicts_n > 0) {
                    st.state = st.seq_is_interactive
                        ? RepoState.REBASE_INTERACTIVE
                        : (st.seq_is_rebase
                            ? RepoState.REBASING
                            : (st.seq_is_revert ? RepoState.REVERTING : RepoState.CHERRY_PICKING));
                    st.seq_stopped_oid = commit_oid;
                    st.seq_stop_reason = OperationStopReason.CONFLICTS;
                    st.git_files.set ("MERGE_MSG", msg);
                    st.rebuild_status ();
                    return new SequenceResult (
                        SequenceStatus.CONFLICTS,
                        commit_oid,
                        st.seq_step,
                        st.seq_total,
                        "Stopped with conflicts",
                        OperationStopReason.CONFLICTS
                    );
                }

                var changes = compute_tree_changes (st.head_files, next_tree);
                if (changes.size == 0 && inter_op != "fixup" && inter_op != "edit") {
                    st.state = st.seq_is_interactive
                        ? RepoState.REBASE_INTERACTIVE
                        : (st.seq_is_rebase
                            ? RepoState.REBASING
                            : (st.seq_is_revert ? RepoState.REVERTING : RepoState.CHERRY_PICKING));
                    st.seq_stopped_oid = commit_oid;
                    st.seq_stop_reason = OperationStopReason.EMPTY;
                    st.git_files.set ("MERGE_MSG", msg);
                    st.rebuild_status ();
                    return new SequenceResult (
                        SequenceStatus.EMPTY,
                        commit_oid,
                        st.seq_step,
                        st.seq_total,
                        "Commit is now empty",
                        OperationStopReason.EMPTY
                    );
                }

                if (inter_op == "fixup" && st.head.oid != null) {
                    var prev_cm = find_commit (st, st.head.oid.hex);
                    var prev_det = st.details_by_oid.get (st.head.oid.hex);
                    string keep_msg = prev_det != null ? prev_det.message : (prev_cm != null ? prev_cm.subject : msg);
                    var parents = new Gee.ArrayList<Oid?> ();
                    if (prev_cm != null) parents.add_all (prev_cm.parents);
                    record_fake_commit (st, keep_msg, parents, next_tree, "rebase",
                        prev_cm != null ? prev_cm.author : null);
                } else {
                    var parents = new Gee.ArrayList<Oid?> ();
                    if (st.head.oid != null) parents.add (st.head.oid);
                    string action = st.seq_is_rebase
                        ? "rebase"
                        : (st.seq_is_revert ? "revert" : "cherry-pick");
                    record_fake_commit (st, msg, parents, next_tree, action, st.seq_is_revert ? null : (cm != null ? cm.author : null));
                }

                if (inter_op == "edit") {
                    st.state = RepoState.REBASE_INTERACTIVE;
                    st.seq_stopped_oid = commit_oid;
                    st.seq_stop_reason = OperationStopReason.EDIT;
                    st.recompute_upstream_counts ();
                    st.rebuild_status ();
                    return new SequenceResult (
                        SequenceStatus.STOPPED,
                        commit_oid,
                        st.seq_step,
                        st.seq_total,
                        "Stopped at %s for editing".printf (commit_oid.short_hex ()),
                        OperationStopReason.EDIT
                    );
                }
                st.seq_remaining_commits.remove_at (0);
                if (st.seq_is_interactive && st.seq_interactive_ops.size > 0) {
                    st.seq_interactive_ops.remove_at (0);
                }
            }

            if (st.seq_is_rebase && st.seq_pre_head != null) {
                st.mutated_reflog_oids.add (st.seq_pre_head.hex);
            }
            RepoState finished_kind = st.seq_is_interactive
                ? RepoState.REBASE_INTERACTIVE
                : (st.seq_is_rebase
                    ? RepoState.REBASING
                    : (st.seq_is_revert ? RepoState.REVERTING : RepoState.CHERRY_PICKING));
            string? saved_autostash = st.seq_autostash_ref;
            st.clear_sequence_state ();
            st.git_files.unset ("MERGE_MSG");
            st.state = RepoState.CLEAN;
            if (saved_autostash != null) {
                st.seq_autostash_ref = saved_autostash;
                yield pop_fake_autostash (r, st, c);
            }
            st.recompute_upstream_counts ();
            st.rebuild_status ();
            string label = (finished_kind == RepoState.REBASING || finished_kind == RepoState.REBASE_INTERACTIVE)
                ? "Rebase finished"
                : (finished_kind == RepoState.REVERTING ? "Revert finished" : "Cherry-pick finished");
            return new SequenceResult (SequenceStatus.OK, null, 0, 0, label);
        }

        public async SequenceResult continue_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("continue_operation", c);
            var st = state_for (r);
            if (st.state == RepoState.MERGING || st.state == RepoState.SQUASH_MERGING) {
                throw new GitError.FAILED ("Use Commit to conclude the merge.");
            }
            if (st.state != RepoState.REBASING
                && st.state != RepoState.REBASE_INTERACTIVE
                && st.state != RepoState.CHERRY_PICKING
                && st.state != RepoState.REVERTING) {
                throw new GitError.NOTHING_TO_CONTINUE ("No operation in progress to continue.");
            }
            if (st.conflict_by_path.size > 0) {
                throw new GitError.UNMERGED_FILES ("Resolve %d conflicted %s before continuing.",
                    st.conflict_by_path.size, st.conflict_by_path.size == 1 ? "file" : "files");
            }
            if (st.seq_stop_reason != OperationStopReason.COMMITTED_AWAITING_CONTINUE
                && st.seq_stop_reason != OperationStopReason.EDIT
                && st.seq_remaining_commits.size > 0) {
                var changes = compute_tree_changes (st.head_files, st.index_files);
                string cur_inter_op = (st.seq_is_interactive && st.seq_interactive_ops.size > 0)
                    ? st.seq_interactive_ops.get (0)
                    : "pick";
                if (changes.size > 0) {
                    Oid cur_oid = st.seq_remaining_commits.get (0);
                    var cm = find_commit (st, cur_oid.hex);
                    string msg = st.git_files.get ("MERGE_MSG") ?? (cm != null ? cm.subject : "Resolved commit");
                    var next_t = new Gee.HashMap<string, GLib.Bytes> ();
                    next_t.set_all (st.index_files);
                    if (cur_inter_op == "fixup" && st.head.oid != null) {
                        var prev_cm = find_commit (st, st.head.oid.hex);
                        var prev_det = st.details_by_oid.get (st.head.oid.hex);
                        string keep_msg = prev_det != null ? prev_det.message : (prev_cm != null ? prev_cm.subject : msg);
                        var parents = new Gee.ArrayList<Oid?> ();
                        if (prev_cm != null) parents.add_all (prev_cm.parents);
                        record_fake_commit (st, keep_msg, parents, next_t, "rebase",
                            prev_cm != null ? prev_cm.author : null);
                    } else {
                        var parents = new Gee.ArrayList<Oid?> ();
                        if (st.head.oid != null) parents.add (st.head.oid);
                        record_fake_commit (st, msg, parents, next_t, "continue", cm != null ? cm.author : null);
                    }
                }
                st.seq_remaining_commits.remove_at (0);
                if (st.seq_is_interactive && st.seq_interactive_ops.size > 0) {
                    st.seq_interactive_ops.remove_at (0);
                }
            } else if (st.seq_stop_reason == OperationStopReason.COMMITTED_AWAITING_CONTINUE
                       || st.seq_stop_reason == OperationStopReason.EDIT) {
                if (st.seq_stop_reason == OperationStopReason.EDIT && st.seq_remaining_commits.size > 0) {
                    st.seq_remaining_commits.remove_at (0);
                    if (st.seq_is_interactive && st.seq_interactive_ops.size > 0) {
                        st.seq_interactive_ops.remove_at (0);
                    }
                }
            }
            st.seq_stop_reason = OperationStopReason.NONE;
            st.git_files.unset ("MERGE_MSG");
            return yield run_fake_sequence (r, st, false, null, c);
        }

        public async SequenceResult skip_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("skip_operation", c);
            var st = state_for (r);
            if (st.state != RepoState.REBASING
                && st.state != RepoState.REBASE_INTERACTIVE
                && st.state != RepoState.CHERRY_PICKING
                && st.state != RepoState.REVERTING) {
                throw new GitError.NOTHING_TO_CONTINUE ("No operation in progress to skip.");
            }
            st.seq_stop_reason = OperationStopReason.NONE;
            return yield run_fake_sequence (r, st, true, null, c);
        }

        public async void resolve_conflict (
            RepoInfo r,
            string path,
            ConflictResolution resolution,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("resolve_conflict", c);
            var st = state_for (r);
            switch (resolution.kind) {
                case ConflictResolutionKind.DELETE:
                    st.worktree_files.unset (path);
                    st.index_files.unset (path);
                    break;
                case ConflictResolutionKind.USE_CURRENT:
                    if (st.stage2_files.has_key (path)) {
                        var b = st.stage2_files.get (path);
                        st.worktree_files.set (path, b);
                        st.index_files.set (path, b);
                    } else {
                        st.worktree_files.unset (path);
                        st.index_files.unset (path);
                    }
                    break;
                case ConflictResolutionKind.USE_INCOMING:
                    if (st.stage3_files.has_key (path)) {
                        var b = st.stage3_files.get (path);
                        st.worktree_files.set (path, b);
                        st.index_files.set (path, b);
                    } else {
                        st.worktree_files.unset (path);
                        st.index_files.unset (path);
                    }
                    break;
                case ConflictResolutionKind.CONTENT:
                    var data = resolution.content ?? new GLib.Bytes ({});
                    st.worktree_files.set (path, data);
                    st.index_files.set (path, data);
                    break;
            }
            st.conflict_by_path.unset (path);
            st.stage1_files.unset (path);
            st.stage2_files.unset (path);
            st.stage3_files.unset (path);
            st.dirty_diff_paths.add (path);
            st.rebuild_status ();
        }

        public async void restore_conflict (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("restore_conflict", c);
            var st = state_for (r);
            if (!st.conflict_by_path.has_key (path)) {
                throw new GitError.CONFLICT ("'%s' has no conflict stages left to restore.", path);
            }
            var o = st.stage2_files.get (path);
            var b = st.stage1_files.get (path);
            var t = st.stage3_files.get (path);
            GLib.Bytes? unused_raw = null;
            string o_txt = o != null ? PathUtil.decode_bytes (o.get_data (), out unused_raw) : "";
            string b_txt = b != null ? PathUtil.decode_bytes (b.get_data (), out unused_raw) : "";
            string t_txt = t != null ? PathUtil.decode_bytes (t.get_data (), out unused_raw) : "";
            int hunk_conflicts = 0;
            string marked = three_way_merge_text (
                b_txt, o_txt, t_txt, "ours", "base", "theirs", out hunk_conflicts
            );
            st.worktree_files.set (path, new GLib.Bytes (marked.data));
            st.dirty_diff_paths.add (path);
            st.rebuild_status ();
        }

        public async void abort_operation (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("abort_operation", c);
            var st = state_for (r);
            bool has_unmerged = (st.state == RepoState.UNMERGED || (st.state == RepoState.CLEAN && st.conflict_by_path.size > 0));
            if (has_unmerged) {
                var keys = new Gee.ArrayList<string> ();
                keys.add_all (st.conflict_by_path.keys);
                foreach (string p in keys) {
                    st.conflict_by_path.unset (p);
                    st.stage1_files.unset (p);
                    st.stage2_files.unset (p);
                    st.stage3_files.unset (p);
                    if (st.head_files.has_key (p)) {
                        st.index_files.set (p, st.head_files.get (p));
                        st.worktree_files.set (p, st.head_files.get (p));
                    } else {
                        st.index_files.unset (p);
                        st.worktree_files.unset (p);
                    }
                    st.dirty_diff_paths.add (p);
                }
                st.state = RepoState.CLEAN;
                st.rebuild_status ();
                return;
            }
            switch (st.state) {
                case RepoState.REVERTING:
                case RepoState.MERGING:
                case RepoState.SQUASH_MERGING:
                case RepoState.CHERRY_PICKING:
                case RepoState.REBASING:
                case RepoState.REBASE_INTERACTIVE:
                case RepoState.APPLYING_MAILBOX:
                    break;
                default:
                    throw new GitError.NOTHING_TO_CONTINUE ("No merge, revert, cherry-pick, or rebase is in progress.");
            }
            if ((st.state == RepoState.REBASING || st.state == RepoState.REBASE_INTERACTIVE) && st.seq_pre_head != null) {
                var pre_tree = tree_for_oid (st, st.seq_pre_head);
                st.head_files.clear ();
                st.head_files.set_all (pre_tree);
                set_head_and_branch_target (st, st.seq_pre_head);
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
            st.git_files.unset ("SQUASH_MSG");
            yield pop_fake_autostash (r, st, c);
            st.clear_sequence_state ();
            st.state = RepoState.CLEAN;
            st.recompute_upstream_counts ();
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

        public async void set_config_values (RepoInfo r, string key, string[] values, GLib.Cancellable? c = null) throws GLib.Error {
            string[] vals = values;   // the caller's array may be gone after the yield
            yield async_hop ("set_config_values", c);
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
            foreach (unowned string v in vals) {
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", target, v));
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
            st.remote_states.unset (n);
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
            if (st.remote_states.has_key (o)) {
                var moved = st.remote_states.get (o);
                st.remote_states.unset (o);
                st.remote_states.set (n, moved);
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
            st.remote_states.unset (n);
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
            st.remote_states.unset (n);
            st.rebuild_config ();
        }

        public async RepoInfo init_bare (GLib.File directory, string? initial_branch = "main", GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("init", c);
            string? dir_path = directory.get_path ();
            if (dir_path == null || dir_path == "") {
                throw new GitError.FAILED ("Target directory has no local path.");
            }
            string branch = (initial_branch != null && initial_branch.strip () != "")
                ? initial_branch.strip ()
                : "main";
            var st = new FakeRepoState.empty_initialized (directory, branch, true);
            register_state (st);
            return st.info;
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

        private FakeRepoState? resolve_state_by_url (string raw_url) {
            string u = raw_url.strip ();
            if (u.has_prefix ("file://")) {
                u = u.substring ("file://".length);
            }
            while (u.length > 1 && u.has_suffix ("/")) {
                u = u.substring (0, u.length - 1);
            }
            if (u == "") {
                return null;
            }
            if (states_by_key.has_key (u)) {
                return states_by_key.get (u);
            }
            string dotgit = u + "/.git";
            if (states_by_key.has_key (dotgit)) {
                return states_by_key.get (dotgit);
            }
            return null;
        }

        private FakeRepoState? resolve_remote_state (FakeRepoState st, string rname) {
            if (st.remote_states.has_key (rname)) {
                return st.remote_states.get (rname);
            }
            string? url = st.config != null ? st.config.get_string ("remote.%s.url".printf (rname)) : null;
            if (url != null) {
                var target = resolve_state_by_url (url);
                if (target != null) {
                    st.remote_states.set (rname, target);
                    return target;
                }
            }
            return null;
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
            foreach (var tentry in src.commit_trees.entries) {
                if (!dst.commit_trees.has_key (tentry.key)) {
                    var tree_copy = new Gee.HashMap<string, GLib.Bytes> ();
                    tree_copy.set_all (tentry.value);
                    dst.commit_trees.set (tentry.key, tree_copy);
                }
            }
            foreach (var mentry in src.file_modes.entries) {
                if (!dst.file_modes.has_key (mentry.key)) {
                    dst.file_modes.set (mentry.key, mentry.value);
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
                var rstate = resolve_remote_state (st, rname);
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

            var rstate = resolve_remote_state (st, rname);
            if (rstate == null) {
                if (!(rname in configured_remotes (st))) {
                    throw new GitError.REMOTE_NOT_FOUND ("No such remote '%s'.", rname);
                }
                var rdir = GLib.File.new_for_path ("/demo-remote/%s".printf (rname));
                rstate = new FakeRepoState.empty_initialized (rdir, "main", true);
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
                Oid? expected = null;
                if (req.force_with_lease_oid != "") {
                    expected = Oid.parse (req.force_with_lease_oid);
                } else if (!is_tag) {
                    var tr = find_ref (st, "refs/remotes/%s/%s".printf (rname, dst_short), RefKind.REMOTE_BRANCH);
                    if (tr != null) {
                        expected = tr.peeled;
                    }
                }
                if (expected == null || !Oid.equal (r_oid, (Oid) expected)) {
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
            Oid remote_target_oid = src_oid;
            if (is_tag) {
                var local_tag = find_ref (st, dst_full, RefKind.TAG);
                if (local_tag != null) {
                    remote_target_oid = local_tag.target;
                }
            }
            var new_remote_ref = new Ref (
                dst_full, dst_short,
                is_tag ? RefKind.TAG : RefKind.LOCAL_BRANCH,
                remote_target_oid, src_oid, false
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
                    string rem_key = "branch.%s.remote".printf (local_branch);
                    string mrg_key = "branch.%s.merge".printf (local_branch);
                    for (int i = st.config_entries.size - 1; i >= 0; i--) {
                        string k = canonical_config_key (st.config_entries.get (i).key);
                        if (k == canonical_config_key (rem_key) || k == canonical_config_key (mrg_key)) {
                            st.config_entries.remove_at (i);
                        }
                    }
                    st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", rem_key, rname));
                    st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", mrg_key, dst_full));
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

            if (st.commit_trees.has_key (target_oid.hex)) {
                var target_reach = reachable (st, target_oid.hex);
                var head_reach = (st.head.oid != null) ? reachable (st, st.head.oid.hex) : new Gee.HashSet<string> ();
                int incoming_count = 0;
                foreach (string hex in target_reach) {
                    if (!head_reach.contains (hex)) {
                        incoming_count++;
                    }
                }
                if (req.mode == PullMode.REBASE) {
                    try {
                        var seq = yield rebase (r, new RebaseRequest () {
                            upstream = target_full,
                            autostash = req.autostash
                        }, null, c);
                        if (seq.status == SequenceStatus.UP_TO_DATE) {
                            return new PullResult (PullStatus.UP_TO_DATE, false, 0, "Already up to date");
                        }
                        if (seq.status == SequenceStatus.CONFLICTS) {
                            return new PullResult (PullStatus.CONFLICTS, false, incoming_count,
                                "Pull resulted in conflicts — resolve them in Conflict Solver.");
                        }
                        bool is_ff = (seq.status == SequenceStatus.FAST_FORWARD);
                        string summary = is_ff
                            ? (incoming_count == 1 ? "Fast-forwarded by 1 commit" : "Fast-forwarded by %d commits".printf (incoming_count))
                            : "Rebased onto %s/%s".printf (remote, branch);
                        return new PullResult (PullStatus.OK, is_ff, incoming_count, summary);
                    } catch (GitError.STASH_CONFLICT e) {
                        return new PullResult (PullStatus.AUTOSTASH_CONFLICT, false, incoming_count,
                            "Pulled, but your local changes conflicted. They are kept in the stash.");
                    }
                } else {
                    var m_mode = (req.mode == PullMode.FF_ONLY) ? MergeMode.FF_ONLY : MergeMode.DEFAULT;
                    try {
                        var seq = yield merge (r, new MergeRequest () {
                            target = target_full,
                            mode = m_mode,
                            autostash = req.autostash,
                            message = "Merge remote-tracking branch '%s/%s'".printf (remote, branch)
                        }, c);
                        if (seq.status == SequenceStatus.UP_TO_DATE) {
                            return new PullResult (PullStatus.UP_TO_DATE, false, 0, "Already up to date");
                        }
                        if (seq.status == SequenceStatus.CONFLICTS) {
                            return new PullResult (PullStatus.CONFLICTS, false, incoming_count,
                                "Pull resulted in conflicts — resolve them in Conflict Solver.");
                        }
                        bool is_ff = (seq.status == SequenceStatus.FAST_FORWARD);
                        string summary = is_ff
                            ? (incoming_count == 1 ? "Fast-forwarded by 1 commit" : "Fast-forwarded by %d commits".printf (incoming_count))
                            : "Merged %s/%s".printf (remote, branch);
                        return new PullResult (PullStatus.OK, is_ff, incoming_count, summary);
                    } catch (GitError.STASH_CONFLICT e) {
                        return new PullResult (PullStatus.AUTOSTASH_CONFLICT, false, incoming_count,
                            "Pulled, but your local changes conflicted. They are kept in the stash.");
                    }
                }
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
            var remote_src = resolve_state_by_url (url);
            FakeRepoState st;
            if (remote_src != null) {
                string default_branch = (req.branch != null && req.branch.strip () != "")
                    ? req.branch.strip ()
                    : (remote_src.head.branch ?? "main");
                st = new FakeRepoState.empty_initialized (dir, default_branch);
                merge_commits_from (st, remote_src);
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.url", url));
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"));
                st.remote_states.set ("origin", remote_src);

                Ref? chosen = null;
                foreach (var rf in remote_src.refs) {
                    if (rf.kind != RefKind.LOCAL_BRANCH) continue;
                    if (!req.single_branch || rf.short_name == default_branch) {
                        st.refs.add (new Ref (
                            "refs/remotes/origin/" + rf.short_name, "origin/" + rf.short_name,
                            RefKind.REMOTE_BRANCH, rf.target, rf.peeled, false, null, null, "origin"
                        ));
                    }
                    if (rf.short_name == default_branch) {
                        chosen = rf;
                    }
                }
                if (chosen == null && remote_src.refs.size > 0) {
                    foreach (var rf in remote_src.refs) {
                        if (rf.kind == RefKind.LOCAL_BRANCH) {
                            chosen = rf;
                            default_branch = rf.short_name;
                            break;
                        }
                    }
                }
                if (!req.no_tags) {
                    foreach (var rf in remote_src.refs) {
                        if (rf.kind == RefKind.TAG) {
                            st.refs.add (rf);
                        }
                    }
                }
                if (chosen != null) {
                    st.head = new HeadInfo (default_branch, chosen.peeled, false, false);
                    st.refs.add (new Ref (
                        "refs/heads/" + default_branch, default_branch, RefKind.LOCAL_BRANCH,
                        chosen.peeled, chosen.peeled, true, null,
                        new UpstreamTrack ("refs/remotes/origin/" + default_branch, 0, 0, false), "origin"
                    ));
                    st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "branch.%s.remote".printf (default_branch), "origin"));
                    st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "branch.%s.merge".printf (default_branch), "refs/heads/" + default_branch));
                    var ctree = tree_for_oid (st, chosen.peeled);
                    st.head_files.set_all (ctree);
                    st.index_files.set_all (ctree);
                    st.worktree_files.set_all (ctree);
                    foreach (string p in ctree.keys) {
                        if (!(p in st.path_order)) st.path_order.add (p);
                    }
                }
                st.recompute_upstream_counts ();
                st.rebuild_config ();
                st.rebuild_status ();
            } else {
                var git_dir = dir.get_child (".git");
                var info = new RepoInfo (dir, git_dir, git_dir, false, "sha1", false);
                st = new FakeRepoState.from_sample (sample, info);
                st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.url", url));
                st.rebuild_config ();
            }
            register_state (st);
            return st.info;
        }

        public async void set_global_config (string key, string? value, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("set_global_config", c);
            string k = key.strip ();
            if (k == "" || k.has_prefix ("-")) {
                throw new GitError.FAILED ("Invalid config key '%s'", key);
            }
            for (int i = global_config_entries.size - 1; i >= 0; i--) {
                if (global_config_entries.get (i).key == k) {
                    global_config_entries.remove_at (i);
                }
            }
            if (value != null) {
                global_config_entries.add (new ConfigEntry (ConfigScope.GLOBAL, "file:~/.gitconfig", k, value));
            }
        }

        // ---- Maintenance / recovery / submodule operations ------------------------------------
        // Modelled as recorded calls (in order, with their main argument) so demo mode and tests
        // exercise the real job path instead of the interface's silent no-op defaults.

        /** Calls to the maintenance operations below, e.g. "write_commit_graph", "submodule_sync:libB". */
        public Gee.ArrayList<string> maintenance_calls { get; private set; default = new Gee.ArrayList<string> (); }
        /** What `test_untracked_cache` reports (git's `update-index --test-untracked-cache`). */
        public bool untracked_cache_supported { get; set; default = true; }

        /* git's file-name slug for a subject: runs of other characters become one '-'. */
        private static string patch_slug (string subject) {
            var sb = new GLib.StringBuilder ();
            bool dash = false;
            for (int i = 0; i < subject.length && sb.len < 52; i++) {
                char ch = subject[i];
                if (ch.isalnum () || ch == '_' || ch == '.') {
                    if (dash && sb.len > 0) {
                        sb.append_c ('-');
                    }
                    sb.append_c (ch);
                    dash = false;
                } else {
                    dash = true;
                }
            }
            string s = sb.str;
            while (s.has_suffix (".")) {
                s = s.substring (0, s.length - 1);
            }
            return s;
        }

        public async Gee.List<string> format_patch (RepoInfo r, Gee.List<Oid?> commits, GLib.File out_dir, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("format_patch", c);
            var st = state_for (r);
            var written = new Gee.ArrayList<string> ();
            foreach (var oid in commits) {
                Commit? cm = find_commit (st, oid.hex);
                if (cm == null) {
                    throw new GitError.NOT_FOUND ("fatal: bad revision '%s'", oid.hex);
                }
                if (cm.parents.size > 1) {
                    continue;
                }
                string name = "%04d-%s.patch".printf (written.size + 1, patch_slug (cm.subject));
                var f = out_dir.get_child (name);
                string body = "From %s Mon Sep 17 00:00:00 2001\nFrom: %s <%s>\nSubject: [PATCH] %s\n\n---\n".printf (
                    cm.oid.hex, cm.author.name, cm.author.email, cm.subject
                );
                f.replace_contents (body.data, null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, null, c);
                written.add (f.get_path ());
            }
            return written;
        }

        public async void write_commit_graph (RepoInfo r, ProgressSink? progress = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("write_commit_graph", c);
            maintenance_calls.add ("write_commit_graph");
        }

        public async void start_maintenance (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("start_maintenance", c);
            maintenance_calls.add ("start_maintenance");
        }

        public async bool test_untracked_cache (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("test_untracked_cache", c);
            maintenance_calls.add ("test_untracked_cache");
            return untracked_cache_supported;
        }

        public async void rebuild_index (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("rebuild_index", c);
            maintenance_calls.add ("rebuild_index");
        }

        public async Gee.List<SubmoduleInfo> submodules (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            yield async_hop ("submodules", c);
            var copy = new Gee.ArrayList<SubmoduleInfo> ();
            copy.add_all (state_for (r).submodules_list);
            return copy.read_only_view;
        }

        public async Gee.HashMap<string, SubmoduleFlags> submodule_child_flags (
            RepoInfo r,
            string parent_sub_path,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("submodule_child_flags", c);
            var st = state_for (r);
            if (st.scripted_child_flags.has_key (parent_sub_path)) {
                return st.scripted_child_flags[parent_sub_path];
            }
            var map = new Gee.HashMap<string, SubmoduleFlags> ();
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            foreach (var sm in st.submodules_list) {
                sm.collect_recursive (flat);
            }
            foreach (var sm in flat) {
                if (sm.parent_key == parent_sub_path) {
                    map[sm.path] = sm.flags;
                }
            }
            return map;
        }

        public async Gee.List<SubmoduleRisk> inspect_submodule_risks (
            RepoInfo r,
            string[]? paths = null,
            GLib.Cancellable? c = null
        ) throws Error {
            var filter = new Gee.HashSet<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != null && p != "") {
                        filter.add (p);
                    }
                }
            }
            yield async_hop ("inspect_submodule_risks", c);
            var st = state_for (r);
            var res = new Gee.ArrayList<SubmoduleRisk> ();
            foreach (var entry in st.scripted_risks.entries) {
                if (filter.size == 0 || filter.contains (entry.key)) {
                    res.add (entry.value);
                }
            }
            return res.read_only_view;
        }

        private FakeRepoState? find_submodule_state (FakeRepoState parent, string sub_path) {
            string? base_path = parent.info.work_tree != null ? parent.info.work_tree.get_path () : null;
            string full = base_path != null ? Path.build_filename (base_path, sub_path) : sub_path;
            return parent.submodule_states.get (full) ?? parent.submodule_states.get (sub_path);
        }

        public async Gee.List<Commit> submodule_commit_log (
            RepoInfo r,
            string sub_path,
            Oid? from_oid,
            Oid? to_oid,
            int max_count = 101,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("submodule_commit_log", c);
            var st = state_for (r);
            string key = "%s:%s..%s".printf (
                sub_path,
                from_oid != null ? ((Oid) from_oid).hex : "",
                to_oid != null ? ((Oid) to_oid).hex : ""
            );
            if (st.scripted_submodule_logs.has_key (key)) {
                return st.scripted_submodule_logs[key].read_only_view;
            }
            if (max_count == 1 && from_oid == null && to_oid != null) {
                var target = new Gee.ArrayList<Commit> ();
                if (st.scripted_submodule_logs.has_key (sub_path)) {
                    foreach (var cm in st.scripted_submodule_logs[sub_path]) {
                        if (Oid.equal (cm.oid, (Oid) to_oid)) {
                            target.add (cm);
                            return target.read_only_view;
                        }
                    }
                }
                var sub_st = find_submodule_state (st, sub_path);
                if (sub_st != null) {
                    foreach (var cm in sub_st.commits) {
                        if (Oid.equal (cm.oid, (Oid) to_oid)) {
                            target.add (cm);
                            return target.read_only_view;
                        }
                    }
                }
                return target.read_only_view;
            }
            if (st.scripted_submodule_logs.has_key (sub_path)) {
                return st.scripted_submodule_logs[sub_path].read_only_view;
            }
            return new Gee.ArrayList<Commit> ().read_only_view;
        }

        public async Gee.List<Commit> submodule_recent_commits (
            RepoInfo r,
            string sub_path,
            int max_count = 50,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("submodule_recent_commits", c);
            var st = state_for (r);
            if (st.scripted_submodule_logs.has_key (sub_path)) {
                return st.scripted_submodule_logs[sub_path].read_only_view;
            }
            var sub_st = find_submodule_state (st, sub_path);
            if (sub_st != null) {
                var out_list = new Gee.ArrayList<Commit> ();
                for (int i = 0; i < sub_st.commits.size && (max_count <= 0 || i < max_count); i++) {
                    out_list.add (sub_st.commits.get (i));
                }
                return out_list.read_only_view;
            }
            return new Gee.ArrayList<Commit> ().read_only_view;
        }

        public Gee.HashMap<string, Gee.List<string>> fake_module_unpushed_branches = new Gee.HashMap<string, Gee.List<string>> ();

        public async Gee.List<string> unpushed_submodule_pointers (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("unpushed_submodule_pointers", c);
            var copy = new Gee.ArrayList<string> ();
            copy.add_all (state_for (r).unpushed_submodule_warnings);
            return copy.read_only_view;
        }

        public Gee.HashSet<string> fake_ignored_paths = new Gee.HashSet<string> ();

        public async Gee.List<string> submodule_unpushed_branches (
            RepoInfo r,
            string modules_dir_path,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("submodule_unpushed_branches", c);
            var copy = new Gee.ArrayList<string> ();
            if (fake_module_unpushed_branches.has_key (modules_dir_path)) {
                copy.add_all (fake_module_unpushed_branches.get (modules_dir_path));
            }
            return copy.read_only_view;
        }

        public async bool is_path_ignored (
            RepoInfo r,
            string path,
            GLib.Cancellable? c = null
        ) throws Error {
            yield async_hop ("is_path_ignored", c);
            return fake_ignored_paths.contains (path.strip ());
        }

        public async void submodule_update (
            RepoInfo r,
            string? path = null,
            bool init = true,
            bool recursive = true,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("submodule_update", c);
            maintenance_calls.add ("submodule_update:%s".printf (path ?? "*"));
            var st = state_for (r);
            apply_fake_submodule_update (st, path != null && path != "" ? new string[] { path } : null, init, recursive, SubmoduleUpdateMode.RECORDED);
        }

        public async void submodule_sync (RepoInfo r, string? path = null, bool recursive = true, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("submodule_sync", c);
            maintenance_calls.add ("submodule_sync:%s".printf (path ?? "*"));
            var st = state_for (r);
            var flat = new Gee.ArrayList<SubmoduleInfo> ();
            foreach (var sm in st.submodules_list) {
                sm.collect_recursive (flat);
            }
            foreach (var sm in flat) {
                if (path == null || path == "" || sm.path == path) {
                    sm.active_url = sm.url;
                }
            }
        }

        public async void submodule_absorbgitdirs (RepoInfo r, string? path = null, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("submodule_absorbgitdirs", c);
            maintenance_calls.add ("submodule_absorbgitdirs:%s".printf (path ?? "*"));
        }

        public async void submodule_set_url (RepoInfo r, string path, string url, GLib.Cancellable? c = null) throws GLib.Error {
            yield async_hop ("submodule_set_url", c);
            if (path.strip () == "" || url.strip () == "") {
                throw new GitError.FAILED ("Submodule path and URL are required.");
            }
            maintenance_calls.add ("submodule_set_url:%s".printf (path));
            var st = state_for (r);
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (sm.path == path) {
                    var updated = new SubmoduleInfo (
                        sm.name, sm.path, url, sm.branch, sm.recorded_oid, sm.head_oid, sm.state, sm.has_embedded_git_dir
                    );
                    updated.parent_key = sm.parent_key;
                    updated.active_url = sm.active_url;
                    updated.head_label = sm.head_label;
                    updated.on_branch = sm.on_branch;
                    updated.flags = sm.flags;
                    updated.children.add_all (sm.children);
                    st.submodules_list.set (i, updated);
                    break;
                }
            }
            if (st.worktree_files.has_key (".gitmodules")) {
                st.worktree_files.set (".gitmodules", build_gitmodules_bytes (st));
                st.rebuild_status ();
            }
        }

        private static GLib.Bytes build_gitmodules_bytes (FakeRepoState st) {
            var sb = new GLib.StringBuilder ();
            foreach (var sm in st.submodules_list) {
                sb.append_printf ("[submodule \"%s\"]\n\tpath = %s\n\turl = %s\n", sm.name, sm.path, sm.url);
                if (sm.branch != null && sm.branch != "") {
                    sb.append_printf ("\tbranch = %s\n", sm.branch);
                }
            }
            return new GLib.Bytes (sb.str.data);
        }

        private void apply_fake_submodule_update (
            FakeRepoState st,
            string[]? paths,
            bool init,
            bool recursive,
            SubmoduleUpdateMode mode
        ) {
            var filter = new Gee.HashSet<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    filter.add (p);
                }
            }
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (filter.size > 0 && !filter.contains (sm.path)) {
                    continue;
                }
                if (sm.state == SubmoduleState.UNINITIALIZED && !init) {
                    continue;
                }
                var remote_st = resolve_state_by_url (sm.url);
                Oid? next_head = sm.recorded_oid ?? sm.head_oid;
                if (remote_st != null) {
                    if (mode != SubmoduleUpdateMode.RECORDED && mode != SubmoduleUpdateMode.INIT_ONLY) {
                        string br = (sm.branch != null && sm.branch != "") ? sm.branch : (remote_st.head.branch ?? "main");
                        Oid? rtip = resolve_ref_oid (remote_st, "refs/heads/" + br) ?? remote_st.head.oid;
                        if (rtip != null) {
                            next_head = rtip;
                        }
                    }
                    var sub_st = st.submodule_states.get (sm.path);
                    if (sub_st == null && st.info.work_tree != null) {
                        var sub_dir = st.info.work_tree.get_child (sm.path);
                        sub_st = new FakeRepoState.empty_initialized (sub_dir, sm.branch ?? "main");
                        register_state (sub_st);
                        st.submodule_states.set (sm.path, sub_st);
                    }
                    if (sub_st != null) {
                        merge_commits_from (sub_st, remote_st);
                        if (next_head != null) {
                            var tree = tree_for_oid (sub_st, next_head);
                            sub_st.head_files.clear ();
                            sub_st.head_files.set_all (tree);
                            sub_st.index_files.clear ();
                            sub_st.index_files.set_all (tree);
                            sub_st.worktree_files.clear ();
                            sub_st.worktree_files.set_all (tree);
                            sub_st.head = new HeadInfo (null, next_head, true, false);
                            sub_st.rebuild_status ();
                        }
                    }
                } else if (mode != SubmoduleUpdateMode.RECORDED && mode != SubmoduleUpdateMode.INIT_ONLY) {
                    next_head = SampleRepository.expand_oid ("rem%s".printf (sm.path));
                }
                SubmoduleState next_state = (next_head != null && sm.recorded_oid != null && Oid.equal (next_head, sm.recorded_oid))
                    ? SubmoduleState.SYNCED
                    : ((mode == SubmoduleUpdateMode.RECORDED || mode == SubmoduleUpdateMode.INIT_ONLY)
                        ? SubmoduleState.SYNCED
                        : SubmoduleState.OUT_OF_DATE);
                var updated = new SubmoduleInfo (
                    sm.name, sm.path, sm.url, sm.branch, sm.recorded_oid, next_head, next_state, sm.has_embedded_git_dir
                );
                updated.parent_key = sm.parent_key;
                updated.active_url = sm.active_url;
                updated.on_branch = (mode != SubmoduleUpdateMode.RECORDED && mode != SubmoduleUpdateMode.INIT_ONLY) ? sm.branch : null;
                updated.head_label = updated.on_branch ?? (next_head != null ? ((Oid) next_head).short_hex () : "");
                updated.flags = new SubmoduleFlags (next_state == SubmoduleState.OUT_OF_DATE, sm.flags.modified, sm.flags.untracked);
                updated.children.add_all (sm.children);
                st.submodules_list.set (i, updated);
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
            var target_paths = new Gee.ArrayList<string> ();
            if (paths != null) {
                foreach (string p in paths) {
                    if (p != null && p != "") {
                        target_paths.add (p);
                    }
                }
            }
            yield async_hop ("submodule_init_update", c);
            string[]? copy_arr = target_paths.size > 0 ? target_paths.to_array () : null;
            string target = (copy_arr != null) ? string.joinv (",", copy_arr) : "*";
            string mode_str = "recorded";
            if (mode == SubmoduleUpdateMode.REMOTE_CHECKOUT) {
                mode_str = "remote";
            } else if (mode == SubmoduleUpdateMode.REMOTE_MERGE) {
                mode_str = "remote_merge";
            } else if (mode == SubmoduleUpdateMode.REMOTE_REBASE) {
                mode_str = "remote_rebase";
            }
            maintenance_calls.add ("submodule_init_update:%s:init=%s:recursive=%s:mode=%s".printf (
                target, init.to_string (), recursive.to_string (), mode_str
            ));
            var st = state_for (r);
            apply_fake_submodule_update (st, copy_arr, init, recursive, mode);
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
            yield async_hop ("submodule_add", c);
            if (url.strip () == "" || path.strip () == "") {
                throw new GitError.VALIDATION ("Submodule URL and path are required.");
            }
            maintenance_calls.add ("submodule_add:%s".printf (path));
            var st = state_for (r);
            var remote_st = resolve_state_by_url (url);
            Oid oid;
            if (remote_st != null) {
                string br = (branch != null && branch != "") ? branch : (remote_st.head.branch ?? "main");
                Oid? tip = resolve_ref_oid (remote_st, "refs/heads/" + br) ?? remote_st.head.oid;
                if (tip == null) {
                    throw new GitError.NOT_FOUND ("Submodule remote has no commit for '%s'.", br);
                }
                oid = tip;
                if (st.info.work_tree != null) {
                    var sub_dir = st.info.work_tree.get_child (path);
                    var sub_st = new FakeRepoState.empty_initialized (sub_dir, br);
                    merge_commits_from (sub_st, remote_st);
                    sub_st.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.url", url));
                    sub_st.rebuild_config ();
                    var ctree = tree_for_oid (sub_st, oid);
                    sub_st.head_files.set_all (ctree);
                    sub_st.index_files.set_all (ctree);
                    sub_st.worktree_files.set_all (ctree);
                    foreach (string k in ctree.keys) {
                        if (!(k in sub_st.path_order)) sub_st.path_order.add (k);
                    }
                    sub_st.head = new HeadInfo (br, oid, false, false);
                    sub_st.refs.add (new Ref ("refs/heads/" + br, br, RefKind.LOCAL_BRANCH, oid, oid, true));
                    sub_st.rebuild_status ();
                    register_state (sub_st);
                    st.submodule_states.set (path, sub_st);
                }
                if (!(path in st.path_order)) st.path_order.add (path);
                st.file_modes.set (path, "160000");
                var oid_bytes = new GLib.Bytes (oid.hex.data);
                st.worktree_files.set (path, oid_bytes);
                st.index_files.set (path, oid_bytes);
            } else {
                oid = SampleRepository.expand_oid ("add%s".printf (path));
            }
            var sm = new SubmoduleInfo (
                name ?? path, path, url, branch, oid, oid, SubmoduleState.SYNCED
            );
            sm.active_url = url;
            sm.on_branch = branch;
            sm.head_label = branch ?? oid.short_hex ();
            st.submodules_list.add (sm);
            if (remote_st != null) {
                if (!(".gitmodules" in st.path_order)) st.path_order.add (".gitmodules");
                var gm_bytes = build_gitmodules_bytes (st);
                st.worktree_files.set (".gitmodules", gm_bytes);
                st.index_files.set (".gitmodules", gm_bytes);
                st.rebuild_status ();
            }
        }

        public async void submodule_deinit (
            RepoInfo r,
            string path,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("submodule_deinit", c);
            maintenance_calls.add ("submodule_deinit:%s".printf (path));
            var st = state_for (r);
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (sm.path == path) {
                    var updated = new SubmoduleInfo (
                        sm.name, sm.path, sm.url, sm.branch, sm.recorded_oid, null, SubmoduleState.UNINITIALIZED, false
                    );
                    updated.parent_key = sm.parent_key;
                    updated.active_url = sm.active_url;
                    st.submodules_list.set (i, updated);
                    break;
                }
            }
        }

        public async void submodule_remove (
            RepoInfo r,
            string path,
            bool force = false,
            bool delete_module_dir = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("submodule_remove", c);
            maintenance_calls.add ("submodule_remove:%s".printf (path));
            var st = state_for (r);
            for (int i = st.submodules_list.size - 1; i >= 0; i--) {
                if (st.submodules_list.get (i).path == path) {
                    st.submodules_list.remove_at (i);
                }
            }
            st.submodule_states.unset (path);
            st.index_files.unset (path);
            st.worktree_files.unset (path);
            if (st.worktree_files.has_key (".gitmodules")) {
                st.worktree_files.set (".gitmodules", build_gitmodules_bytes (st));
            }
            st.rebuild_status ();
        }

        public async void submodule_set_branch (
            RepoInfo r,
            string path,
            string? branch,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("submodule_set_branch", c);
            maintenance_calls.add ("submodule_set_branch:%s".printf (path));
            var st = state_for (r);
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (sm.path == path) {
                    var updated = new SubmoduleInfo (
                        sm.name, sm.path, sm.url, (branch != null && branch != "") ? branch : null,
                        sm.recorded_oid, sm.head_oid, sm.state, sm.has_embedded_git_dir
                    );
                    updated.parent_key = sm.parent_key;
                    updated.active_url = sm.active_url;
                    updated.on_branch = sm.on_branch;
                    updated.head_label = sm.head_label;
                    updated.flags = sm.flags;
                    updated.children.add_all (sm.children);
                    st.submodules_list.set (i, updated);
                    break;
                }
            }
            if (st.worktree_files.has_key (".gitmodules")) {
                st.worktree_files.set (".gitmodules", build_gitmodules_bytes (st));
                st.rebuild_status ();
            }
        }

        public async void resolve_submodule_conflict (
            RepoInfo r,
            string path,
            Oid oid,
            bool checkout_in_submodule = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("resolve_submodule_conflict", c);
            maintenance_calls.add ("resolve_submodule_conflict:%s".printf (path));
            var st = state_for (r);
            st.conflict_by_path.unset (path);
            st.stage1_files.unset (path);
            st.stage2_files.unset (path);
            st.stage3_files.unset (path);
            if (st.file_modes.get (path) == "160000") {
                var oid_bytes = new GLib.Bytes (oid.hex.data);
                st.index_files.set (path, oid_bytes);
                if (checkout_in_submodule) {
                    st.worktree_files.set (path, oid_bytes);
                    var sub_st = st.submodule_states.get (path);
                    if (sub_st != null) {
                        var ctree = tree_for_oid (sub_st, oid);
                        sub_st.head_files.clear ();
                        sub_st.head_files.set_all (ctree);
                        sub_st.index_files.clear ();
                        sub_st.index_files.set_all (ctree);
                        sub_st.worktree_files.clear ();
                        sub_st.worktree_files.set_all (ctree);
                        sub_st.head = new HeadInfo (null, oid, true, false);
                        sub_st.rebuild_status ();
                    }
                }
            }
            for (int i = 0; i < st.submodules_list.size; i++) {
                var sm = st.submodules_list.get (i);
                if (sm.path == path) {
                    var updated = new SubmoduleInfo (
                        sm.name, sm.path, sm.url, sm.branch, oid,
                        checkout_in_submodule ? oid : sm.head_oid,
                        checkout_in_submodule ? SubmoduleState.SYNCED : sm.state,
                        sm.has_embedded_git_dir
                    );
                    updated.parent_key = sm.parent_key;
                    updated.active_url = sm.active_url;
                    st.submodules_list.set (i, updated);
                    break;
                }
            }
            st.rebuild_status ();
        }

        public async void worktree_add (
            RepoInfo r,
            WorktreeAddRequest req,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_add", c);
            WorktreeCommands.add_args (req); // same validation as the CLI
            GLib.File path = req.path;
            string p = path.get_path () ?? "";
            var st = state_for (r);
            foreach (var existing_wt in st.worktrees) {
                if ((existing_wt.path.get_path () ?? "") == p) {
                    throw new GitError.FAILED ("Worktree path already exists: %s", p);
                }
            }
            string? b = req.branch != null ? req.branch.strip () : null;
            Ref? existing_ref = null;
            if (b != null) {
                foreach (var rf in st.refs) {
                    if (rf.kind == RefKind.LOCAL_BRANCH && rf.short_name == b) {
                        existing_ref = rf;
                        break;
                    }
                }
            }
            Oid? target_oid = null;
            string? wt_branch = null;
            switch (req.mode) {
                case WorktreeAddMode.NEW_BRANCH: {
                    if (existing_ref != null) {
                        throw new GitError.BRANCH_EXISTS ("A branch named '%s' already exists", b);
                    }
                    string sp = (req.start_point != null && req.start_point.strip () != "") ? req.start_point.strip () : "HEAD";
                    target_oid = resolve (st, sp);
                    if (target_oid == null) {
                        throw new GitError.NOT_FOUND ("Unknown start point '%s'", sp);
                    }
                    UpstreamTrack? up = null;
                    if (req.track) {
                        var remote_ref = find_ref (st, sp, RefKind.REMOTE_BRANCH);
                        if (remote_ref == null) {
                            throw new GitError.NOT_FOUND ("Unknown remote branch '%s'", sp);
                        }
                        up = new UpstreamTrack (remote_ref.full_name, 0, 0, false);
                    }
                    st.refs.add (new Ref ("refs/heads/" + b, b, RefKind.LOCAL_BRANCH, target_oid, target_oid, false, null, up));
                    wt_branch = b;
                    break;
                }
                case WorktreeAddMode.EXISTING_BRANCH: {
                    if (existing_ref == null) {
                        throw new GitError.NOT_FOUND ("Branch '%s' does not exist.", b);
                    }
                    string? in_use = worktree_using_branch (st, b);
                    if (in_use != null) {
                        throw new GitError.CHECKED_OUT_ELSEWHERE ("Branch '%s' is checked out in another worktree (%s).", b, in_use);
                    }
                    target_oid = existing_ref.target;
                    wt_branch = b;
                    break;
                }
                case WorktreeAddMode.DETACHED: {
                    string sp = req.start_point.strip ();
                    target_oid = resolve (st, sp);
                    if (target_oid == null) {
                        throw new GitError.NOT_FOUND ("Unknown commit '%s'", sp);
                    }
                    break;
                }
            }
            var wt_state = new FakeRepoState.empty_initialized (path, wt_branch ?? "HEAD");
            wt_state.head = new HeadInfo (wt_branch, target_oid, wt_branch == null, false);
            var wtree = tree_for_oid (st, target_oid);
            wt_state.head_files.set_all (wtree);
            wt_state.index_files.set_all (wtree);
            wt_state.worktree_files.set_all (wtree);
            foreach (string k in wtree.keys) {
                if (!(k in wt_state.path_order)) {
                    wt_state.path_order.add (k);
                }
            }
            wt_state.link_to_main (st);
            wt_state.rebuild_status ();
            register_state (wt_state);
            st.worktrees.add (new WorktreeInfo (
                path, target_oid, wt_branch, false, false, wt_branch == null,
                false, null, false, null, next_admin_id (st, path)
            ));
        }

        /* The folder of the worktree (main included) that has `branch` checked out, or null. */
        private static string? worktree_using_branch (FakeRepoState st, string branch) {
            for (int i = 0; i < st.worktrees.size; i++) {
                var wt = st.worktrees.get (i);
                var main_st = st.main_state ?? st;
                string? wt_branch = wt.is_main ? (main_st.head != null ? main_st.head.branch : null) : wt.branch;
                if (wt_branch == branch) {
                    return wt.path.get_path () ?? "";
                }
            }
            return null;
        }

        /* Like git: the folder name, with a number added when another worktree already uses it. */
        private static string next_admin_id (FakeRepoState st, GLib.File path) {
            string base_id = path.get_basename () ?? "wt";
            string id = base_id;
            int n = 1;
            bool taken = true;
            while (taken) {
                taken = false;
                foreach (var wt in st.worktrees) {
                    if (wt.admin_id == id) {
                        taken = true;
                        id = "%s%d".printf (base_id, n++);
                        break;
                    }
                }
            }
            return id;
        }

        private static WorktreeInfo copy_worktree (WorktreeInfo wt, GLib.File path, bool locked, string? lock_reason) {
            return new WorktreeInfo (
                path, wt.head, wt.branch, wt.is_main, wt.is_bare, wt.is_detached,
                locked, locked ? lock_reason : null, wt.is_prunable, wt.prune_reason, wt.admin_id
            );
        }

        private static int find_linked_worktree (FakeRepoState st, string p) throws GitError {
            for (int i = 0; i < st.worktrees.size; i++) {
                var wt = st.worktrees.get (i);
                if ((wt.path.get_path () ?? "") == p) {
                    if (wt.is_main) {
                        throw new GitError.FAILED ("'%s' is a main working tree", p);
                    }
                    return i;
                }
            }
            throw new GitError.NOT_FOUND ("'%s' is not a working tree", p);
        }

        public async void worktree_move (
            RepoInfo r,
            GLib.File from,
            GLib.File to,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_move", c);
            string src = from.get_path () ?? "";
            string dst = to.get_path () ?? "";
            if (src.strip () == "" || dst.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            var st = state_for (r);
            int i = find_linked_worktree (st, src);
            var wt = st.worktrees.get (i);
            if (wt.is_locked) {
                throw new GitError.LOCKED ("cannot move a locked working tree, lock reason: %s", wt.lock_reason ?? "");
            }
            foreach (var other in st.worktrees) {
                if ((other.path.get_path () ?? "") == dst) {
                    throw new GitError.FAILED ("'%s' already exists", dst);
                }
            }
            string old_key = from.get_child (".git").get_path () ?? "";
            FakeRepoState? wt_state = states_by_key.get (old_key);
            st.worktrees.set (i, copy_worktree (wt, to, false, null));
            if (wt_state != null) {
                states_by_key.unset (old_key);
                var moved = new FakeRepoState.empty_initialized (to, wt.branch ?? "HEAD");
                moved.head = wt_state.head;
                moved.head_files.set_all (wt_state.head_files);
                moved.index_files.set_all (wt_state.index_files);
                moved.worktree_files.set_all (wt_state.worktree_files);
                moved.path_order.add_all (wt_state.path_order);
                moved.link_to_main (st);
                moved.rebuild_status ();
                register_state (moved);
            }
        }

        public async void worktree_lock (
            RepoInfo r,
            GLib.File path,
            string? reason = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_lock", c);
            var st = state_for (r);
            int i = find_linked_worktree (st, path.get_path () ?? "");
            var wt = st.worktrees.get (i);
            if (wt.is_locked) {
                throw new GitError.LOCKED ("'%s' is already locked", path.get_path () ?? "");
            }
            string? why = (reason != null && reason.strip () != "") ? reason.strip () : null;
            st.worktrees.set (i, copy_worktree (wt, wt.path, true, why));
        }

        public async void worktree_unlock (
            RepoInfo r,
            GLib.File path,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_unlock", c);
            var st = state_for (r);
            int i = find_linked_worktree (st, path.get_path () ?? "");
            var wt = st.worktrees.get (i);
            if (!wt.is_locked) {
                throw new GitError.FAILED ("'%s' is not locked", path.get_path () ?? "");
            }
            st.worktrees.set (i, copy_worktree (wt, wt.path, false, null));
        }

        public async void worktree_remove (
            RepoInfo r,
            GLib.File path,
            bool force = false,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_remove", c);
            string? p = path.get_path ();
            if (p == null || p.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            var st = state_for (r);
            for (int i = 0; i < st.worktrees.size; i++) {
                var wt = st.worktrees.get (i);
                if ((wt.path.get_path () ?? "") == p) {
                    if (wt.is_main) {
                        throw new GitError.FAILED ("Cannot remove main worktree.");
                    }
                    string dotgit_key = path.get_child (".git").get_path () ?? "";
                    FakeRepoState? wt_state = states_by_key.get (dotgit_key);
                    if (!force && (st.dirty_worktree_paths.contains (p)
                        || (wt_state != null && wt_state.status.entries.size > 0))) {
                        throw new GitError.WORKTREE_DIRTY ("'%s' contains modified or untracked files", p);
                    }
                    st.dirty_worktree_paths.remove (p);
                    states_by_key.unset (dotgit_key);
                    st.worktrees.remove_at (i);
                    return;
                }
            }
            throw new GitError.NOT_FOUND ("'%s' is not a working tree", p);
        }

        public async void worktree_prune (
            RepoInfo r,
            GLib.File? only_under_prefix = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield async_hop ("worktree_prune", c);
            var st = state_for (r);
            string? prefix = only_under_prefix != null ? only_under_prefix.get_path () : null;
            if (prefix != null && !prefix.has_suffix ("/")) {
                prefix += "/";
            }
            for (int i = st.worktrees.size - 1; i >= 0; i--) {
                var wt = st.worktrees.get (i);
                if (!wt.is_prunable || wt.is_main) {
                    continue;
                }
                if (prefix != null) {
                    string? wp = wt.path.get_path ();
                    if (wp == null || (!wp.has_prefix (prefix) && wp + "/" != prefix)) {
                        continue;
                    }
                }
                st.worktrees.remove_at (i);
            }
        }
    }
}
