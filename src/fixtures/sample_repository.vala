using NoGit.Core;

namespace NoGit.Fixtures {

    /**
     * Converts Stage 1 SampleData literals into immutable NoGit.Core domain models
     * with deterministic OIDs and fixed DateTimes relative to 2026-12-03T15:00:00Z.
     */
    public class SampleRepository : GLib.Object {
        public static GLib.DateTime reference_now () {
            return new GLib.DateTime.utc (2026, 12, 3, 15, 0, 0);
        }

        public static Oid expand_oid (string short_sha) {
            string clean = short_sha.strip ().ascii_down ();
            string digest = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA1, clean);
            bool all_hex = clean.length > 0 && clean.length <= 40;
            for (int i = 0; all_hex && i < clean.length; i++) {
                char c = clean[i];
                all_hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
            }
            string full = all_hex
                ? clean + digest.substring (clean.length)
                : digest;
            Oid? parsed = Oid.parse (full);
            return parsed ?? Oid (digest);
        }

        public static GLib.DateTime parse_relative_time (string label) {
            var now = reference_now ();
            string s = label.strip ();
            if (s.has_prefix ("Today ")) {
                return parse_hh_mm (now, s.substring ("Today ".length));
            }
            if (s.has_prefix ("Yesterday ")) {
                return parse_hh_mm (now.add_days (-1), s.substring ("Yesterday ".length));
            }
            if (s.has_suffix ("d ago") || s.has_suffix ("d")) {
                string num = s.has_suffix ("d ago")
                    ? s.substring (0, s.length - "d ago".length)
                    : s.substring (0, s.length - 1);
                int days;
                if (int.try_parse (num, out days)) {
                    return now.add_days (-days);
                }
            }
            if (s.has_suffix ("h ago") || s.has_suffix ("h")) {
                string num = s.has_suffix ("h ago")
                    ? s.substring (0, s.length - "h ago".length)
                    : s.substring (0, s.length - 1);
                int hours;
                if (int.try_parse (num, out hours)) {
                    return now.add_hours (-hours);
                }
            }
            return now;
        }

        private static GLib.DateTime parse_hh_mm (GLib.DateTime day, string hhmm) {
            string[] parts = hhmm.split (":");
            if (parts.length == 2) {
                int hh = 0;
                int mm = 0;
                if (int.try_parse (parts[0], out hh, null, 10) && int.try_parse (parts[1], out mm, null, 10)) {
                    return new GLib.DateTime.utc (day.get_year (), day.get_month (), day.get_day_of_month (), hh, mm, 0);
                }
            }
            return day;
        }

        public RepoInfo repo_info { get; private set; }
        public HeadInfo head_info { get; private set; }
        public RepoState repo_state { get; private set; }
        public StatusSnapshot status_snapshot { get; private set; }
        public Gee.List<Ref> all_refs { get; private set; }
        public Gee.List<Commit> commits { get; private set; }
        public Gee.HashMap<string, CommitDetails> details_by_oid { get; private set; }
        public Gee.List<FileDiff> sample_diffs { get; private set; }
        public BlameResult sample_blame { get; private set; }
        public Gee.List<StashEntry> stash_entries { get; private set; }
        public Gee.List<ReflogEntry> reflog_entries { get; private set; }
        public ConflictSet conflict_set { get; private set; }
        public ConfigSnapshot config_snapshot { get; private set; }

        public SampleRepository (string repo_path = "/demo/features-odyssey") {
            var root = GLib.File.new_for_path (repo_path);
            var git_dir = root.get_child (".git");
            repo_info = new RepoInfo (root, git_dir, git_dir, false, "sha1", false);
            build_all ();
        }

        /*
         * Commits that only the journal sample shows (the upstream's incoming commit) join the
         * history, parented on the next shared journal commit and placed just before that parent
         * so the list stays in topological order. Then the graph and the journal agree.
         */
        private void add_journal_only_commits (Gee.ArrayList<Commit> commit_list) {
            var journal = SampleData.journal_commits ();
            for (int i = 0; i < journal.size; i++) {
                var jc = journal.get (i);
                Oid oid = expand_oid (jc.sha);
                if (details_by_oid.has_key (oid.hex)) {
                    continue;
                }
                Oid? parent = null;
                for (int j = i + 1; j < journal.size; j++) {
                    if (journal.get (j).state == "common") {
                        parent = expand_oid (journal.get (j).sha);
                        break;
                    }
                }
                var parents = new Gee.ArrayList<Oid?> ();
                if (parent != null) {
                    parents.add (parent);
                }
                string email = jc.author.ascii_down ().replace (" ", ".") + "@orbital.example";
                var sig = new Signature (jc.author, email, parse_relative_time (jc.timestamp));
                var c = new Commit (oid, parents, sig, sig, jc.subject);
                int insert_at = commit_list.size;
                for (int k = 0; k < commit_list.size; k++) {
                    if (parent != null && Oid.equal (commit_list.get (k).oid, parent)) {
                        insert_at = k;
                        break;
                    }
                }
                commit_list.insert (insert_at, c);
                details_by_oid.set (oid.hex, new CommitDetails (c, jc.subject, "", new Gee.ArrayList<FileChange> (), parent));
            }
        }

        /*
         * Ahead / behind of each local branch counted from the sample commit graph (as git would),
         * so the branches panel and the journal agree.
         */
        private Gee.List<Ref> with_graph_upstream_counts (Gee.List<Ref> refs_list) {
            var parents_of = new Gee.HashMap<string, Gee.List<Oid?>> ();
            foreach (var cm in commits) {
                parents_of.set (cm.oid.hex, cm.parents);
            }
            var tips = new Gee.HashMap<string, Oid?> ();
            foreach (var r in refs_list) {
                tips.set (r.full_name, r.peeled);
            }
            var result = new Gee.ArrayList<Ref> ();
            foreach (var r in refs_list) {
                var up = r.upstream;
                Oid? up_tip = null;
                if (up != null) {
                    up_tip = tips.get (up.upstream_ref);
                }
                if (r.kind != RefKind.LOCAL_BRANCH || up == null || up_tip == null) {
                    result.add (r);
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
                result.add (new Ref (r.full_name, r.short_name, r.kind, r.target, r.peeled, r.is_head,
                                     r.symref_target, new UpstreamTrack (up.upstream_ref, ahead, behind, false),
                                     r.remote_name));
            }
            return result.read_only_view;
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
                        queue.offer (p.hex);
                    }
                }
            }
            return seen;
        }

        private void build_all () {
            repo_state = RepoState.CLEAN;
            var tree = SampleData.branch_tree ();
            var refs_list = new Gee.ArrayList<Ref> ();
            Oid head_oid = expand_oid ("4e1167f1");
            string? head_branch = "feature/2284-keyboard-command-shortcuts";

            var local = tree.get ("Local Branches");
            if (local != null) {
                foreach (var b in local) {
                    Oid target = expand_oid (b.sha);
                    if (b.is_head) {
                        head_oid = target;
                        head_branch = b.name;
                    }
                    UpstreamTrack? up = (b.tracking != "")
                        ? new UpstreamTrack ("refs/remotes/origin/" + b.name, b.ahead, b.behind, false)
                        : null;
                    refs_list.add (new Ref (
                        "refs/heads/" + b.name,
                        b.name,
                        RefKind.LOCAL_BRANCH,
                        target,
                        target,
                        b.is_head,
                        null,
                        up,
                        null
                    ));
                }
            }

            var origin = tree.get ("origin");
            if (origin != null) {
                foreach (var b in origin) {
                    Oid target = expand_oid (b.sha);
                    string short_after_remote = b.name.has_prefix ("origin/")
                        ? b.name.substring ("origin/".length)
                        : b.name;
                    refs_list.add (new Ref (
                        "refs/remotes/origin/" + short_after_remote,
                        b.name,
                        RefKind.REMOTE_BRANCH,
                        target,
                        target,
                        false,
                        null,
                        null,
                        "origin"
                    ));
                }
            }

            var tags = tree.get ("Tags");
            if (tags != null) {
                foreach (var t in tags) {
                    Oid peeled = expand_oid (t.sha);
                    Oid tag_obj = t.same_state ? expand_oid ("tag-" + t.name) : peeled;
                    refs_list.add (new Ref (
                        "refs/tags/" + t.name,
                        t.name,
                        RefKind.TAG,
                        tag_obj,
                        peeled,
                        false
                    ));
                }
            }

            var others = tree.get ("Other Refs");
            if (others != null) {
                foreach (var o in others) {
                    Oid target = expand_oid (o.sha);
                    bool is_note = o.name.has_prefix ("refs/notes/");
                    string full = o.name.has_prefix ("refs/") ? o.name : "refs/" + o.name;
                    string short_n = is_note ? o.name.substring ("refs/notes/".length) : o.name;
                    refs_list.add (new Ref (
                        full,
                        short_n,
                        is_note ? RefKind.NOTE : RefKind.OTHER,
                        target,
                        target,
                        false
                    ));
                }
            }
            all_refs = refs_list.read_only_view;
            head_info = new HeadInfo (head_branch, head_oid, false, false);

            // Commits + CommitDetails
            var commit_list = new Gee.ArrayList<Commit> ();
            details_by_oid = new Gee.HashMap<string, CommitDetails> ();
            foreach (var gc in SampleData.graph_commits ()) {
                Oid oid = expand_oid (gc.sha);
                var parents = new Gee.ArrayList<Oid?> ();
                foreach (string p in gc.parents) {
                    parents.add (expand_oid (p));
                }
                GLib.DateTime when = parse_relative_time (gc.timestamp);
                string email = gc.author.ascii_down ().replace (" ", ".") + "@orbital.example";
                var sig = new Signature (gc.author, email, when);
                var c = new Commit (oid, parents, sig, sig, gc.subject);
                commit_list.add (c);

                var changes = new Gee.ArrayList<FileChange> ();
                foreach (var f in gc.files) {
                    string full_path = (f.relative_dir == "." || f.relative_dir == "")
                        ? f.name
                        : f.relative_dir + "/" + f.name;
                    changes.add (new FileChange (
                        change_kind_from_state (f.state),
                        full_path,
                        null,
                        -1,
                        1,
                        1,
                        false,
                        "100644",
                        "100644"
                    ));
                }
                string body = "";
                int nl = gc.message.index_of_char ('\n');
                if (nl >= 0) {
                    body = gc.message.substring (nl + 1).strip ();
                }
                Oid? diff_parent = null;
                if (parents.size > 0) {
                    diff_parent = parents.get (0);
                }
                details_by_oid.set (oid.hex, new CommitDetails (c, gc.message, body, changes, diff_parent));
            }
            add_journal_only_commits (commit_list);
            commits = commit_list.read_only_view;
            all_refs = with_graph_upstream_counts (refs_list);

            // Stashes
            var stashes = new Gee.ArrayList<StashEntry> ();
            var raw_stashes = tree.get ("Stashes");
            if (raw_stashes != null) {
                for (int i = 0; i < raw_stashes.size; i++) {
                    var s = raw_stashes.get (i);
                    stashes.add (new StashEntry (i, expand_oid (s.sha), s.name, reference_now ().add_hours (-(i + 1))));
                }
            }
            stash_entries = stashes.read_only_view;

            // Reflog
            var reflogs = new Gee.ArrayList<ReflogEntry> ();
            var raw_reflog = tree.get ("Reflog");
            if (raw_reflog != null) {
                for (int i = 0; i < raw_reflog.size; i++) {
                    var rl = raw_reflog.get (i);
                    Oid new_oid = expand_oid (rl.sha);
                    Oid? old_oid = null;
                    if (i + 1 < raw_reflog.size) {
                        old_oid = expand_oid (raw_reflog.get (i + 1).sha);
                    }
                    var committer = new Signature ("Stuart Corrans", "stuart.corrans@orbital.example", reference_now ().add_hours (-i));
                    reflogs.add (new ReflogEntry (new_oid, old_oid, rl.ref_name, rl.action != "" ? rl.action : rl.subject, committer));
                }
            }
            reflog_entries = reflogs.read_only_view;

            // Status
            var entries = new Gee.ArrayList<StatusEntry> ();
            foreach (var f in SampleData.local_files ()) {
                entries.add (status_entry_from_file (f.path != "" ? f.path : f.name, f.state, f.staged));
            }
            int head_ahead = 0;
            int head_behind = 0;
            foreach (var r in all_refs) {
                if (r.is_head && r.upstream != null) {
                    head_ahead = r.upstream.ahead;
                    head_behind = r.upstream.behind;
                }
            }
            var br_status = new BranchStatus (
                head_oid,
                head_branch,
                "origin/" + (head_branch ?? "main"),
                head_ahead,
                head_behind,
                stash_entries.size
            );
            status_snapshot = new StatusSnapshot (br_status, entries);

            // Diff
            sample_diffs = build_sample_diffs ();

            // Blame
            sample_blame = build_sample_blame ();

            // Conflicts
            var cp = SampleData.conflict_panes ();
            var conf_entries = new Gee.ArrayList<ConflictEntry> ();
            conf_entries.add (new ConflictEntry (
                cp.file,
                new IndexStageEntry ("100644", expand_oid ("21d0c4a7")),
                new IndexStageEntry ("100644", expand_oid (cp.ours.sha)),
                new IndexStageEntry ("100644", expand_oid (cp.theirs.sha))
            ));
            conflict_set = new ConflictSet (conf_entries);

            // Config
            var cfg = new Gee.ArrayList<ConfigEntry> ();
            cfg.add (new ConfigEntry (ConfigScope.GLOBAL, "file:~/.gitconfig", "user.name", "Stuart Corrans"));
            cfg.add (new ConfigEntry (ConfigScope.GLOBAL, "file:~/.gitconfig", "user.email", "stuart.corrans@orbital.example"));
            cfg.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "core.bare", "false"));
            cfg.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "init.defaultbranch", "main"));
            cfg.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.url", "https://github.com/nogit-examples/features-odyssey.git"));
            cfg.add (new ConfigEntry (ConfigScope.LOCAL, "file:.git/config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"));
            config_snapshot = new ConfigSnapshot (cfg);
        }

        public static Gee.List<StatusEntry> commit_local_entries () {
            var list = new Gee.ArrayList<StatusEntry> ();
            foreach (var f in SampleData.commit_local_files ()) {
                list.add (status_entry_from_file (f.path, f.state, f.staged));
            }
            return list;
        }

        public static Gee.List<StatusEntry> commit_staged_entries () {
            var list = new Gee.ArrayList<StatusEntry> ();
            foreach (var f in SampleData.commit_staged_files ()) {
                FileStatus idx = (f.icon_name == "sg-file-added-symbolic")
                    ? FileStatus.ADDED
                    : FileStatus.MODIFIED;
                list.add (new StatusEntry (f.path, null, idx, FileStatus.UNMODIFIED));
            }
            return list;
        }

        private static StatusEntry status_entry_from_file (string path, string state, bool is_staged) {
            string lower = state.ascii_down ();
            if (lower == "conflict") {
                return new StatusEntry (path, null, FileStatus.UNMERGED, FileStatus.UNMERGED, ConflictKind.BOTH_MODIFIED);
            }
            FileStatus fs = FileStatus.MODIFIED;
            if (lower == "added") {
                fs = FileStatus.ADDED;
            } else if (lower == "untracked") {
                fs = FileStatus.UNTRACKED;
            } else if (lower == "removed" || lower == "deleted") {
                fs = FileStatus.DELETED;
            } else if (lower == "renamed") {
                fs = FileStatus.RENAMED;
            }
            if (is_staged) {
                return new StatusEntry (path, null, fs, FileStatus.UNMODIFIED);
            }
            return new StatusEntry (path, null, FileStatus.UNMODIFIED, fs);
        }

        private static ChangeKind change_kind_from_state (string state) {
            switch (state.ascii_down ()) {
                case "added": return ChangeKind.ADDED;
                case "removed":
                case "deleted": return ChangeKind.DELETED;
                case "renamed": return ChangeKind.RENAMED;
                case "conflict": return ChangeKind.UNMERGED;
                default: return ChangeKind.MODIFIED;
            }
        }

        private Gee.List<FileDiff> build_sample_diffs () {
            var left = SampleData.propulsion_diff_left ();
            var right = SampleData.propulsion_diff_right ();
            var diff_lines = new Gee.ArrayList<NoGit.Core.DiffLine> ();

            int count = int.max (left.size, right.size);
            for (int i = 0; i < count; i++) {
                var l = (i < left.size) ? left.get (i) : null;
                var r = (i < right.size) ? right.get (i) : null;
                if (l != null && r != null && l.kind == "normal" && r.kind == "normal") {
                    diff_lines.add (new NoGit.Core.DiffLine (DiffLineKind.CONTEXT, l.line_no, r.line_no, r.text));
                } else {
                    if (l != null && l.kind != "empty") {
                        diff_lines.add (new NoGit.Core.DiffLine (DiffLineKind.REMOVED, l.line_no, -1, l.text));
                    }
                    if (r != null && r.kind != "empty") {
                        diff_lines.add (new NoGit.Core.DiffLine (DiffLineKind.ADDED, -1, r.line_no, r.text));
                    }
                }
            }
            var hunks = new Gee.ArrayList<Hunk> ();
            hunks.add (new Hunk (1, 14, 1, 17, "section.propulsion-panel", diff_lines));
            var list = new Gee.ArrayList<FileDiff> ();
            list.add (new FileDiff (
                "console/web/templates/propulsion.html",
                "console/web/templates/propulsion.html",
                ChangeKind.MODIFIED,
                "100644",
                "100644",
                -1,
                false,
                false,
                hunks
            ));
            return list.read_only_view;
        }

        private BlameResult build_sample_blame () {
            var hunks = new Gee.ArrayList<BlameHunk> ();
            var lines = new Gee.ArrayList<string> ();
            var cache = new Gee.HashMap<string, BlameCommit> ();

            foreach (var bl in SampleData.blame_lines ()) {
                lines.add (bl.code);
                Oid oid = expand_oid (bl.sha);
                BlameCommit? bc = cache.get (oid.hex);
                if (bc == null) {
                    var dt = parse_relative_time (bl.date);
                    var sig = new Signature (bl.author, bl.author.ascii_down ().replace (" ", ".") + "@orbital.example", dt);
                    bc = new BlameCommit (oid, sig, sig, bl.commit_subject);
                    cache.set (oid.hex, bc);
                }
                hunks.add (new BlameHunk (bc, "console/web/templates/propulsion.html", bl.line_no, bl.line_no, 1));
            }
            return new BlameResult (hunks, lines);
        }
    }
}
