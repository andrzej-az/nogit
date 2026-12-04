using NoGit.Core;
using NoGit.Git;

namespace NoGit.Fixtures {

    /**
     * In-memory GitBackend backed by SampleRepository for demo mode and headless tests.
     * Supports call counters, per-method delays, error injection, and mutable state.
     */
    public class FakeGitBackend : GLib.Object, GitBackend {
        public SampleRepository sample { get; private set; }

        public HeadInfo current_head { get; set; }
        public RepoState current_state { get; set; }
        public StatusSnapshot current_status { get; set; }
        public Gee.List<Ref> current_refs { get; set; }
        public Gee.List<StashEntry> current_stashes { get; set; }
        public ConfigSnapshot current_config { get; set; }
        public ConflictSet current_conflicts { get; set; }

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

        public uint default_delay_ms { get; set; default = 0; }
        private Gee.HashMap<string, uint> method_delays = new Gee.HashMap<string, uint> ();

        private GLib.Error? queued_error = null;
        private string? queued_error_method = null;

        public FakeGitBackend (SampleRepository? sample = null) {
            this.sample = sample ?? new SampleRepository ();
            reset_state ();
        }

        public void reset_state () {
            current_head = sample.head_info;
            current_state = sample.repo_state;
            current_status = sample.status_snapshot;
            current_refs = sample.all_refs;
            current_stashes = sample.stash_entries;
            current_config = sample.config_snapshot;
            current_conflicts = sample.conflict_set;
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
                return new RepoInfo (path, path.get_child (".git"), path.get_child (".git"), false, "sha1", false);
            }
            return sample.repo_info;
        }

        public async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            head_calls++;
            yield async_hop ("head", c);
            var other = secondary_repo_of (r);
            if (other != null) {
                return new HeadInfo (other.branch, current_head.oid, false, false);
            }
            return current_head;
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

        private NoGit.Fixtures.RepoEntry? secondary_repo_of (RepoInfo r) {
            if (r == sample.repo_info || r.work_tree == null) {
                return null;
            }
            return secondary_repo (r.work_tree.get_basename ());
        }

        private StatusSnapshot secondary_status (NoGit.Fixtures.RepoEntry repo) {
            int changes = int.parse (repo.status.split (" ")[0]);
            var entries = new Gee.ArrayList<StatusEntry> ();
            for (int i = 0; i < changes; i++) {
                entries.add (new StatusEntry ("change-%d.txt".printf (i + 1), null,
                                              FileStatus.UNMODIFIED, FileStatus.MODIFIED));
            }
            string? upstream = repo.tracking != "" ? repo.tracking : null;
            var branch = new BranchStatus (current_head.oid, repo.branch, upstream, repo.ahead, repo.behind, 0);
            return new StatusSnapshot (branch, entries);
        }

        public async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            state_calls++;
            yield async_hop ("state", c);
            return current_state;
        }

        public async StatusSnapshot status (RepoInfo r, StatusOptions o, GLib.Cancellable? c = null) throws Error {
            status_calls++;
            yield async_hop ("status", c);
            var other = secondary_repo_of (r);
            if (other != null) {
                return secondary_status (other);
            }
            return current_status;
        }

        public async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            refs_calls++;
            yield async_hop ("refs", c);
            return current_refs;
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws Error {
            log_calls++;
            yield async_hop ("log", c);
            var filtered = new Gee.ArrayList<Commit> ();
            foreach (var cm in sample.commits) {
                if (q.paths.size > 0) {
                    var det = sample.details_by_oid.get (cm.oid.hex);
                    if (det == null || !matches_any_path (det, q.paths)) {
                        continue;
                    }
                }
                filtered.add (cm);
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
            var det = sample.details_by_oid.get (id.hex);
            if (det == null) {
                throw new GitError.NOT_FOUND ("Unknown commit %s", id.hex);
            }
            return det;
        }

        public async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws Error {
            diff_calls++;
            yield async_hop ("diff", c);
            if (spec.paths.size == 0) {
                return sample.sample_diffs;
            }
            var filtered = new Gee.ArrayList<FileDiff> ();
            foreach (var fd in sample.sample_diffs) {
                foreach (string p in spec.paths) {
                    if (fd.new_path == p || fd.old_path == p) {
                        filtered.add (fd);
                        break;
                    }
                }
            }
            return filtered.read_only_view;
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
            if (spec.path == "console/web/templates/propulsion.html") {
                var sb = new GLib.StringBuilder ();
                foreach (var dl in SampleData.propulsion_diff_right ()) {
                    sb.append (dl.text);
                    sb.append_c ('\n');
                }
                return new GLib.Bytes (sb.str.data);
            }
            throw new GitError.NOT_FOUND ("Sample blob not found: %s", spec.path);
        }

        public async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            stashes_calls++;
            yield async_hop ("stashes", c);
            return current_stashes;
        }

        public async Gee.List<ReflogEntry> reflog (
            RepoInfo r,
            string refname,
            int max,
            GLib.Cancellable? c = null
        ) throws Error {
            reflog_calls++;
            yield async_hop ("reflog", c);
            if (max <= 0 || max >= sample.reflog_entries.size) {
                return sample.reflog_entries;
            }
            var list = new Gee.ArrayList<ReflogEntry> ();
            for (int i = 0; i < max; i++) {
                list.add (sample.reflog_entries.get (i));
            }
            return list.read_only_view;
        }

        public async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            conflicts_calls++;
            yield async_hop ("conflicts", c);
            return current_conflicts;
        }

        public async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws Error {
            config_calls++;
            yield async_hop ("config", c);
            return current_config;
        }

        public void close (RepoInfo r) {
            close_calls++;
        }
    }
}
