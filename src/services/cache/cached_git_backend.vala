namespace NoGit.Services {
    using NoGit.Core;
    using NoGit.Git;

    /**
     * Decorator over {@link GitBackend} providing LRU caching (2000 entries / 64 MB)
     * and in-flight deduplication for immutable OID-keyed queries.
     */
    public class CachedGitBackend : GLib.Object, GitBackend {
        public const uint DEFAULT_MAX_ENTRIES = 2000;
        public const uint64 DEFAULT_MAX_BYTES = 64 * 1024 * 1024;
        public const uint64 MAX_CACHED_BLOB_BYTES = 4 * 1024 * 1024;

        private class CachedBox : GLib.Object {
            public CommitDetails? commit_details = null;
            public Gee.List<FileDiff>? diff_list = null;
            public BlameResult? blame_result = null;
            public GLib.Bytes? blob_bytes = null;
        }

        private class InFlightEntry : GLib.Object {
            public GLib.Cancellable shared_cancellable = new GLib.Cancellable ();
            public Gee.ArrayList<InFlightWaiter> waiters = new Gee.ArrayList<InFlightWaiter> ();
            public bool completed = false;
            public CachedBox? result = null;
            public GLib.Error? err = null;

            public void cancel_if_unused () {
                if (waiters.size == 0 && !completed) {
                    shared_cancellable.cancel ();
                }
            }
        }

        private class InFlightWaiter : GLib.Object {
            private InFlightEntry entry;
            private GLib.Cancellable? caller_cancel;
            private ulong sig_id = 0;
            private GLib.SourceFunc? cb = null;
            private bool done = false;

            public InFlightWaiter (InFlightEntry entry, GLib.Cancellable? caller_cancel) {
                this.entry = entry;
                this.caller_cancel = caller_cancel;
            }

            public async CachedBox wait_async () throws GLib.Error {
                if (caller_cancel != null) {
                    sig_id = caller_cancel.cancelled.connect (() => {
                        GLib.Idle.add (() => {
                            entry.waiters.remove (this);
                            entry.cancel_if_unused ();
                            resolve ();
                            return GLib.Source.REMOVE;
                        });
                    });
                }
                if (!entry.completed && (caller_cancel == null || !caller_cancel.is_cancelled ())) {
                    cb = wait_async.callback;
                    yield;
                }
                if (sig_id != 0 && caller_cancel != null) {
                    caller_cancel.disconnect (sig_id);
                    sig_id = 0;
                }
                if (caller_cancel != null && caller_cancel.is_cancelled ()) {
                    throw new GLib.IOError.CANCELLED ("Cached request cancelled");
                }
                if (entry.err != null) {
                    throw entry.err;
                }
                return entry.result;
            }

            public void resolve () {
                if (done) return;
                done = true;
                if (cb != null) {
                    var fn = (owned) cb;
                    cb = null;
                    fn ();
                }
            }
        }

        public GitBackend inner { get; construct; }

        private LruCache<string, CachedBox> cache;
        private Gee.HashMap<string, InFlightEntry> in_flight = new Gee.HashMap<string, InFlightEntry> ();

        public uint cache_count { get { return cache.count; } }
        public uint64 cache_bytes { get { return cache.total_cost; } }

        public CachedGitBackend (GitBackend inner,
                                 uint max_entries = DEFAULT_MAX_ENTRIES,
                                 uint64 max_bytes = DEFAULT_MAX_BYTES) {
            Object (inner: inner);
            cache = new LruCache<string, CachedBox> (max_entries, max_bytes);
        }

        construct {
            if (cache == null) {
                cache = new LruCache<string, CachedBox> (DEFAULT_MAX_ENTRIES, DEFAULT_MAX_BYTES);
            }
        }

        public async RepoInfo open (GLib.File directory, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.open (directory, c);
        }

        public void close (RepoInfo r) {
            string prefix = repo_prefix (r);
            cache.remove_where ((key) => {
                return key.has_prefix (prefix);
            });
            inner.close (r);
        }

        public async HeadInfo head (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.head (r, c);
        }

        public async RepoState state (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.state (r, c);
        }

        public async OperationState operation_state (RepoInfo r, StatusSnapshot? status, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.operation_state (r, status, c);
        }

        public async StatusSnapshot status (RepoInfo r, StatusOptions opts, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.status (r, opts, c);
        }

        public async Gee.List<Ref> refs (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.refs (r, c);
        }

        public async void log (RepoInfo r, LogQuery q, CommitSink sink, GLib.Cancellable? c = null) throws GLib.Error {
            yield inner.log (r, q, sink, c);
        }

        public async void log_stream (
            RepoInfo r,
            LogQuery q,
            CommitSink sink,
            LogStream? stream_ctl,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            yield inner.log_stream (r, q, sink, stream_ctl, c);
        }

        public async bool is_ancestor_of_any (
            RepoInfo r,
            Oid commit,
            string[] tips,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.is_ancestor_of_any (r, commit, tips, c);
        }

        public async Gee.List<string> refs_containing (
            RepoInfo r,
            Oid commit,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.refs_containing (r, commit, c);
        }

        public async int count_unpushed (RepoInfo r, string branch, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.count_unpushed (r, branch, c);
        }

        public async int count_range (RepoInfo r, string range, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.count_range (r, range, c);
        }

        public async CommitDetails commit_details (RepoInfo r, Oid oid, GLib.Cancellable? c = null) throws GLib.Error {
            string key = "%scommit|%s".printf (repo_prefix (r), oid.hex);
            var box = yield fetch_cached (key, c, true, (shared_c, res) => {
                fetch_commit_details_box (r, oid, shared_c, res);
            });
            return box.commit_details;
        }

        public async Gee.List<FileDiff> diff (RepoInfo r, DiffSpec spec, GLib.Cancellable? c = null) throws GLib.Error {
            bool cacheable = (spec.kind == DiffKind.COMMIT && spec.oid_a != null) ||
                             (spec.kind == DiffKind.RANGE && spec.oid_a != null && spec.oid_b != null);
            if (!cacheable) {
                return yield inner.diff (r, spec, c);
            }

            var path_parts = new string[spec.paths.size];
            for (int i = 0; i < spec.paths.size; i++) {
                path_parts[i] = spec.paths.get (i);
            }
            string key = "%sdiff|%d|%s|%s|%d|%d|%d|%llu|%s".printf (
                repo_prefix (r),
                (int) spec.kind,
                spec.oid_a != null ? spec.oid_a.hex : "",
                spec.oid_b != null ? spec.oid_b.hex : "",
                spec.context_lines,
                (int) spec.whitespace,
                spec.find_renames ? 1 : 0,
                (uint64) spec.max_bytes,
                string.joinv ("\x1f", path_parts)
            );

            var box = yield fetch_cached (key, c, true, (shared_c, res) => {
                fetch_diff_box (r, spec, shared_c, res);
            });
            return box.diff_list;
        }

        public async BlameResult blame (RepoInfo r, BlameQuery q, GLib.Cancellable? c = null) throws GLib.Error {
            if (!is_full_oid (q.revision, r.object_format)) {
                return yield inner.blame (r, q, c);
            }
            string key = "%sblame|%s|%s|%d|%d|%d|%d|%d".printf (
                repo_prefix (r),
                q.revision,
                q.path,
                q.start_line,
                q.end_line,
                q.ignore_whitespace ? 1 : 0,
                q.detect_moves ? 1 : 0,
                q.detect_copies
            );
            var box = yield fetch_cached (key, c, true, (shared_c, res) => {
                fetch_blame_box (r, q, shared_c, res);
            });
            return box.blame_result;
        }

        public async GLib.Bytes read_blob (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws GLib.Error {
            if (spec.kind != BlobKind.REVISION || !is_full_oid (spec.revision, r.object_format)) {
                return yield inner.read_blob (r, spec, c);
            }
            string key = "%sblob|%s|%s".printf (repo_prefix (r), spec.revision, spec.path);
            var box = yield fetch_cached (key, c, true, (shared_c, res) => {
                fetch_blob_box (r, spec, shared_c, res);
            });
            return box.blob_bytes;
        }

        public async string? index_entry_oid (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.index_entry_oid (r, path, c);
        }

        public async Gee.List<StashEntry> stashes (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.stashes (r, c);
        }

        public async Gee.List<ReflogEntry> reflog (RepoInfo r, string ref_name, int limit, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.reflog (r, ref_name, limit, c);
        }

        public async Gee.Set<string> recyclable_commits (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.recyclable_commits (r, c);
        }

        public async ConflictSet conflicts (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.conflicts (r, c);
        }

        public async ConfigSnapshot config (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.config (r, c);
        }

        public async ConfigSnapshot global_config (GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.global_config (c);
        }

        public async Gee.List<WorktreeInfo> worktrees (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.worktrees (r, c);
        }

        public async int64 object_size (RepoInfo r, BlobSpec spec, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.object_size (r, spec, c);
        }

        public async Gee.List<SubmoduleInfo> submodules (RepoInfo r, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.submodules (r, c);
        }

        public async Gee.HashMap<string, SubmoduleFlags> submodule_child_flags (
            RepoInfo r,
            string parent_sub_path,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.submodule_child_flags (r, parent_sub_path, c);
        }

        public async Gee.List<SubmoduleRisk> inspect_submodule_risks (
            RepoInfo r,
            string[]? paths = null,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.inspect_submodule_risks (r, paths, c);
        }

        public async Gee.List<Commit> submodule_commit_log (
            RepoInfo r,
            string sub_path,
            Oid? from_oid,
            Oid? to_oid,
            int max_count = 101,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.submodule_commit_log (r, sub_path, from_oid, to_oid, max_count, c);
        }

        public async Gee.List<Commit> submodule_recent_commits (
            RepoInfo r,
            string sub_path,
            int max_count = 50,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.submodule_recent_commits (r, sub_path, max_count, c);
        }

        public async Gee.List<string> unpushed_submodule_pointers (
            RepoInfo r,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.unpushed_submodule_pointers (r, c);
        }

        public async Gee.List<string> submodule_unpushed_branches (
            RepoInfo r,
            string modules_dir_path,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.submodule_unpushed_branches (r, modules_dir_path, c);
        }

        public async bool is_path_ignored (
            RepoInfo r,
            string path,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.is_path_ignored (r, path, c);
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
        ) throws GLib.Error {
            return yield inner.line_history (r, revision, path, start_line, end_line, follow_renames, max_count, c);
        }

        public async Gee.List<CommitDetails> pickaxe (
            RepoInfo r,
            PickaxeQuery q,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield inner.pickaxe (r, q, c);
        }

        public async string? read_git_file (RepoInfo r, string name, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.read_git_file (r, name, c);
        }

        public async int conflict_marker_size (RepoInfo r, string path, GLib.Cancellable? c = null) throws GLib.Error {
            return yield inner.conflict_marker_size (r, path, c);
        }

        private delegate void AsyncBoxLoader (GLib.Cancellable shared_c, BoxSink sink);

        private class BoxSink : GLib.Object {
            private CachedGitBackend owner;
            private string key;
            private InFlightEntry flight;
            private bool cache_result;

            public BoxSink (CachedGitBackend owner, string key, InFlightEntry flight, bool cache_result) {
                this.owner = owner;
                this.key = key;
                this.flight = flight;
                this.cache_result = cache_result;
            }

            public void finish (CachedBox? box, uint64 cost, bool allow_cache, GLib.Error? err) {
                owner.in_flight.unset (key);
                flight.completed = true;
                flight.result = box;
                flight.err = err;
                if (err == null && box != null && cache_result && allow_cache) {
                    owner.cache.set (key, box, cost);
                }
                var waiters_copy = new Gee.ArrayList<InFlightWaiter> ();
                waiters_copy.add_all (flight.waiters);
                flight.waiters.clear ();
                foreach (var waiter in waiters_copy) {
                    waiter.resolve ();
                }
            }
        }

        private async CachedBox fetch_cached (string key,
                                              GLib.Cancellable? c,
                                              bool cache_result,
                                              owned AsyncBoxLoader loader) throws GLib.Error {
            if (c != null && c.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Cancelled");
            }

            var cached = cache.get (key);
            if (cached != null) {
                return cached;
            }

            var flight = in_flight.get (key);
            if (flight != null) {
                var w = new InFlightWaiter (flight, c);
                flight.waiters.add (w);
                return yield w.wait_async ();
            }

            flight = new InFlightEntry ();
            in_flight.set (key, flight);
            var w = new InFlightWaiter (flight, c);
            flight.waiters.add (w);

            var sink = new BoxSink (this, key, flight, cache_result);
            loader (flight.shared_cancellable, sink);

            return yield w.wait_async ();
        }

        private void fetch_commit_details_box (RepoInfo r, Oid oid, GLib.Cancellable c, BoxSink sink) {
            inner.commit_details.begin (r, oid, c, (o, res) => {
                try {
                    var details = inner.commit_details.end (res);
                    var box = new CachedBox ();
                    box.commit_details = details;
                    uint64 cost = (uint64) (details.message.length + details.body.length + details.changes.size * 256 + 512);
                    sink.finish (box, cost, true, null);
                } catch (GLib.Error e) {
                    sink.finish (null, 0, false, e);
                }
            });
        }

        private void fetch_diff_box (RepoInfo r, DiffSpec spec, GLib.Cancellable c, BoxSink sink) {
            inner.diff.begin (r, spec, c, (o, res) => {
                try {
                    var diffs = inner.diff.end (res);
                    var box = new CachedBox ();
                    box.diff_list = diffs;
                    uint64 cost = estimate_diff_cost (diffs);
                    sink.finish (box, cost, true, null);
                } catch (GLib.Error e) {
                    sink.finish (null, 0, false, e);
                }
            });
        }

        private void fetch_blame_box (RepoInfo r, BlameQuery q, GLib.Cancellable c, BoxSink sink) {
            inner.blame.begin (r, q, c, (o, res) => {
                try {
                    var b = inner.blame.end (res);
                    var box = new CachedBox ();
                    box.blame_result = b;
                    uint64 cost = (uint64) (b.lines.size * 128 + b.hunks.size * 256 + 256);
                    sink.finish (box, cost, true, null);
                } catch (GLib.Error e) {
                    sink.finish (null, 0, false, e);
                }
            });
        }

        private void fetch_blob_box (RepoInfo r, BlobSpec spec, GLib.Cancellable c, BoxSink sink) {
            inner.read_blob.begin (r, spec, c, (o, res) => {
                try {
                    var bytes = inner.read_blob.end (res);
                    var box = new CachedBox ();
                    box.blob_bytes = bytes;
                    uint64 sz = (uint64) bytes.get_size ();
                    bool cacheable = sz <= MAX_CACHED_BLOB_BYTES;
                    sink.finish (box, uint64.max (1, sz), cacheable, null);
                } catch (GLib.Error e) {
                    sink.finish (null, 0, false, e);
                }
            });
        }

        private static uint64 estimate_diff_cost (Gee.List<FileDiff> diffs) {
            uint64 total = 128;
            foreach (var fd in diffs) {
                total += 128;
                foreach (var h in fd.hunks) {
                    total += 64;
                    foreach (var line in h.lines) {
                        total += (uint64) line.text.length + 32;
                    }
                }
            }
            return total;
        }

        private static string repo_prefix (RepoInfo r) {
            string p = r.git_dir.get_path () ?? r.git_dir.get_uri ();
            return p + "|";
        }

        private static bool is_full_oid (string? rev, string object_format) {
            if (rev == null) {
                return false;
            }
            int expected = (object_format == "sha256") ? 64 : 40;
            if (rev.length != expected && rev.length != 40 && rev.length != 64) {
                return false;
            }
            for (int i = 0; i < rev.length; i++) {
                if (!rev[i].isxdigit ()) {
                    return false;
                }
            }
            return true;
        }
    }
}
