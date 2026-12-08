using NoGit.Core;
using NoGit.Git;

namespace NoGit.Services {

    public class InvestigateBlameData : GLib.Object {
        public BlameResult? blame { get; construct; }
        private string[] _lines;
        public string[] lines { get { return _lines; } }

        public InvestigateBlameData (BlameResult? blame, string[] lines) {
            Object (blame: blame);
            _lines = lines;
        }
    }

    /**
     * Backend coordinator for Investigate: runs cancellable parallel blame,
     * `-L` line-history, and `-S` pickaxe + similarity ranking on JobQueue
     * READ lanes without blocking the UI thread.
     */
    public class InvestigateService : GLib.Object {
        public RepositorySession session { get; construct; }
        public SettingsService? settings { get; construct; }

        public InvestigateService (RepositorySession session, SettingsService? settings = null) {
            Object (
                session: session,
                settings: settings
            );
        }

        private class AsyncBlameReadJob : Job {
            private GitBackend backend;
            private RepoInfo repo;
            private BlameQuery query;
            public BlameResult? result = null;

            public AsyncBlameReadJob (GitBackend backend, RepoInfo repo, BlameQuery query, string repo_key) {
                base ("Investigate blame: %s".printf (query.path), JobKind.READ, repo_key, false);
                this.refresh_after = RefreshScope.NONE;
                this.backend = backend;
                this.repo = repo;
                this.query = query;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                result = yield backend.blame (repo, query, ctx.cancellable);
            }
        }

        private class AsyncLineHistoryReadJob : Job {
            private GitBackend backend;
            private RepoInfo repo;
            private string rev;
            private string path;
            private int start_line;
            private int end_line;
            private bool follow_renames;
            private int max_count;
            public Gee.List<Commit>? result = null;

            public AsyncLineHistoryReadJob (
                GitBackend backend,
                RepoInfo repo,
                string rev,
                string path,
                int start_line,
                int end_line,
                bool follow_renames,
                int max_count,
                string repo_key
            ) {
                base ("Investigate line history: %s".printf (path), JobKind.READ, repo_key, false);
                this.refresh_after = RefreshScope.NONE;
                this.backend = backend;
                this.repo = repo;
                this.rev = rev;
                this.path = path;
                this.start_line = start_line;
                this.end_line = end_line;
                this.follow_renames = follow_renames;
                this.max_count = max_count;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                result = yield backend.line_history (
                    repo, rev, path, start_line, end_line, follow_renames, max_count, ctx.cancellable
                );
            }
        }

        private class AsyncPickaxeReadJob : Job {
            private GitBackend backend;
            private RepoInfo repo;
            private PickaxeQuery query;
            public Gee.List<CommitDetails>? result = null;

            public AsyncPickaxeReadJob (GitBackend backend, RepoInfo repo, PickaxeQuery query, string repo_key) {
                base ("Investigate pickaxe: %s".printf (query.search), JobKind.READ, repo_key, false);
                this.refresh_after = RefreshScope.NONE;
                this.backend = backend;
                this.repo = repo;
                this.query = query;
            }

            public override async void run (JobContext ctx) throws GLib.Error {
                result = yield backend.pickaxe (repo, query, ctx.cancellable);
            }
        }

        private async void await_job (Job job, GLib.Cancellable? c) throws GLib.Error {
            var queue = session.job_queue;
            if (queue == null) {
                var ctx = new JobContext (c ?? new GLib.Cancellable (), session);
                yield job.run (ctx);
                return;
            }
            if (c != null && c.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Cancelled");
            }
            bool done = false;
            GLib.SourceFunc? cb = await_job.callback;
            ulong fin_id = job.finished.connect (() => {
                done = true;
                if (cb != null) {
                    var resume = (owned) cb;
                    resume ();
                }
            });
            ulong can_id = 0;
            if (c != null) {
                can_id = c.cancelled.connect (() => {
                    job.cancel ();
                });
            }
            try {
                queue.submit (job, session);
                if (!done) {
                    yield;
                }
                if (job.state == JobState.CANCELLED || (c != null && c.is_cancelled ())) {
                    throw new GLib.IOError.CANCELLED ("Cancelled");
                }
                if (job.error != null) {
                    throw job.error;
                }
            } finally {
                if (fin_id != 0) {
                    job.disconnect (fin_id);
                }
                if (can_id != 0 && c != null) {
                    c.disconnect (can_id);
                }
            }
        }

        private async BlameResult? run_blame_query (
            BlameQuery q,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var job = new AsyncBlameReadJob (session.backend, session.info, q, session.repo_key);
            yield await_job (job, c);
            return job.result;
        }

        private async Gee.List<Commit>? run_line_history_query (
            string rev,
            string path,
            int start_line,
            int end_line,
            bool follow_renames,
            int max_count,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var job = new AsyncLineHistoryReadJob (
                session.backend, session.info, rev, path, start_line, end_line,
                follow_renames, max_count, session.repo_key
            );
            yield await_job (job, c);
            return job.result;
        }

        private async Gee.List<CommitDetails>? run_pickaxe_query (
            PickaxeQuery q,
            GLib.Cancellable? c
        ) throws GLib.Error {
            var job = new AsyncPickaxeReadJob (session.backend, session.info, q, session.repo_key);
            yield await_job (job, c);
            return job.result;
        }

        public static string[] split_lines_preserve (string text) {
            if (text == "") {
                return {};
            }
            string[] raw = text.split ("\n");
            int n = raw.length;
            if (n > 0 && raw[n - 1] == "") {
                n--;
            }
            string[] out_lines = new string[n];
            for (int i = 0; i < n; i++) {
                string s = raw[i];
                if (s.has_suffix ("\r")) {
                    s = s.substring (0, s.length - 1);
                }
                out_lines[i] = s;
            }
            return out_lines;
        }

        public async InvestigateBlameData load_file_blame (
            string path,
            Oid? commit,
            bool follow_renames,
            bool ignore_ws,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string rev = commit != null ? commit.hex : "HEAD";
            var bq = new BlameQuery (path);
            bq.revision = rev;
            bq.detect_moves = follow_renames;
            bq.detect_copies = follow_renames ? 2 : 0;
            bq.ignore_whitespace = ignore_ws;

            BlameResult? blame = null;
            try {
                blame = yield run_blame_query (bq, c);
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED) {
                    throw e;
                }
                // Untracked/unborn files may fail blame; still show working-tree lines if present.
            }

            string[] lines = {};
            try {
                BlobSpec spec = (commit != null)
                    ? new BlobSpec (BlobKind.REVISION, path, commit.hex)
                    : new BlobSpec (BlobKind.WORKTREE, path);
                GLib.Bytes blob = yield session.backend.read_blob (session.info, spec, c);
                GLib.Bytes? raw_bytes;
                string txt = PathUtil.decode_bytes (blob.get_data (), out raw_bytes);
                lines = split_lines_preserve (txt);
            } catch (GLib.Error e) {
                if (e is GLib.IOError.CANCELLED) {
                    throw e;
                }
                if (blame != null && blame.lines.size > 0) {
                    lines = new string[blame.lines.size];
                    for (int i = 0; i < blame.lines.size; i++) {
                        lines[i] = blame.lines.get (i);
                    }
                }
            }

            return new InvestigateBlameData (blame, lines);
        }

        private class CandidateRef {
            public Commit commit;
            public string path;
            public string? old_path = null;
            public bool from_line_history = false;
            public bool from_blame_origin = false;
            public bool try_parent_on_miss = false;
            public CandidateRef (
                Commit commit,
                string path,
                bool from_line_history,
                string? old_path = null,
                bool try_parent_on_miss = false,
                bool from_blame_origin = false
            ) {
                this.commit = commit;
                this.path = path;
                this.from_line_history = from_line_history;
                this.from_blame_origin = from_blame_origin;
                this.old_path = old_path;
                this.try_parent_on_miss = try_parent_on_miss;
            }
        }

        public async Gee.ArrayList<InvestigateHit> investigate_range (
            string path,
            Oid? commit,
            string[] file_lines,
            int start_line,
            int end_line,
            bool follow_renames,
            bool ignore_ws,
            int max_candidates = 50,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            return yield investigate_range_with_blame (
                path, commit, file_lines, start_line, end_line,
                follow_renames, ignore_ws, max_candidates, null, c
            );
        }

        public async Gee.ArrayList<InvestigateHit> investigate_range_with_blame (
            string path,
            Oid? commit,
            string[] file_lines,
            int start_line,
            int end_line,
            bool follow_renames,
            bool ignore_ws,
            int max_candidates,
            BlameResult? blame,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            var results = new Gee.ArrayList<InvestigateHit> ();
            if (file_lines.length == 0 || path.strip () == "") {
                return results;
            }
            int s = start_line.clamp (1, file_lines.length);
            int e = end_line.clamp (s, file_lines.length);
            int sel_len = e - s + 1;
            string[] needle_lines = new string[sel_len];
            for (int i = 0; i < sel_len; i++) {
                needle_lines[i] = file_lines[s - 1 + i];
            }
            string selected_text = string.joinv ("\n", needle_lines);
            string rev = commit != null ? commit.hex : "HEAD";

            // Fan out line history + distinctive pickaxe reads concurrently on JobQueue READ lane.
            Gee.List<Commit>? lh_commits = null;
            var pickaxe_batches = new Gee.ArrayList<Gee.List<CommitDetails>> ();
            GLib.Error? fan_err = null;
            int pending = 0;
            bool started_all = false;
            GLib.SourceFunc? cb = investigate_range_with_blame.callback;

            var substrings = Similarity.distinctive_substrings (selected_text, 3);
            if (substrings.size == 0 && selected_text.strip () != "") {
                substrings.add (selected_text.strip ());
            }

            // Job 1: line history (-L)
            pending++;
            run_line_history_query.begin (rev, path, s, e, follow_renames, 50, c, (o, r) => {
                try {
                    lh_commits = run_line_history_query.end (r);
                } catch (GLib.Error err) {
                    if (err is GLib.IOError.CANCELLED) {
                        fan_err = err;
                    }
                    // NOT_FOUND or unhistorical working-tree range is non-fatal.
                }
                pending--;
                if (started_all && pending == 0 && cb != null) {
                    var resume = (owned) cb;
                    resume ();
                }
            });

            // Job 2..N: pickaxe (-S) for up to 3 distinctive lines
            foreach (string sub in substrings) {
                pending++;
                var pq = new PickaxeQuery ();
                pq.search = sub;
                pq.max_count = 60;
                pq.revision = rev;
                run_pickaxe_query.begin (pq, c, (o, r) => {
                    try {
                        var dets = run_pickaxe_query.end (r);
                        if (dets != null) {
                            pickaxe_batches.add (dets);
                        }
                    } catch (GLib.Error err) {
                        if (err is GLib.IOError.CANCELLED) {
                            fan_err = err;
                        }
                    }
                    pending--;
                    if (started_all && pending == 0 && cb != null) {
                        var resume = (owned) cb;
                        resume ();
                    }
                });
            }

            started_all = true;
            if (pending > 0) {
                yield;
            }
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            if (fan_err != null) {
                throw fan_err;
            }

            // Merge & deduplicate (oid, path) candidates.
            var by_key = new Gee.HashMap<string, CandidateRef> ();
            var ordered_keys = new Gee.ArrayList<string> ();
            if (blame != null) {
                foreach (var hk in blame.hunks) {
                    int h_end = hk.final_line + hk.line_count - 1;
                    if (h_end < s || hk.final_line > e) {
                        continue;
                    }
                    if (hk.orig_path == "" || (hk.orig_path == path && hk.commit.oid.hex == (commit != null ? commit.hex : ""))) {
                        continue;
                    }
                    var bcm = new Commit (
                        hk.commit.oid,
                        new Gee.ArrayList<Oid?> (),
                        hk.commit.author,
                        hk.commit.committer,
                        hk.commit.summary
                    );
                    string bkey = "%s\x1f%s".printf (bcm.oid.hex, hk.orig_path);
                    if (!by_key.has_key (bkey)) {
                        by_key.set (bkey, new CandidateRef (bcm, hk.orig_path, false, null, false, true));
                        ordered_keys.add (bkey);
                    }
                }
            }
            if (lh_commits != null) {
                foreach (var cm in lh_commits) {
                    string key = "%s\x1f%s".printf (cm.oid.hex, path);
                    if (!by_key.has_key (key)) {
                        by_key.set (key, new CandidateRef (cm, path, true));
                        ordered_keys.add (key);
                    }
                }
            }
            foreach (var batch in pickaxe_batches) {
                foreach (var det in batch) {
                    if (det.changes.size == 0) {
                        string key = "%s\x1f%s".printf (det.commit.oid.hex, path);
                        if (!by_key.has_key (key)) {
                            by_key.set (key, new CandidateRef (det.commit, path, false, null, true));
                            ordered_keys.add (key);
                        }
                        continue;
                    }
                    foreach (var ch in det.changes) {
                        if (ch.binary) {
                            continue;
                        }
                        string key = "%s\x1f%s".printf (det.commit.oid.hex, ch.path);
                        if (!by_key.has_key (key)) {
                            by_key.set (key, new CandidateRef (det.commit, ch.path, false, ch.old_path, true));
                            ordered_keys.add (key);
                        }
                    }
                }
            }

            // Score each candidate against needle lines off the critical path (reading cached blobs).
            string cur_oid_hex = commit != null ? commit.hex : "";
            int inspected = 0;
            foreach (string key in ordered_keys) {
                if (c != null) {
                    c.set_error_if_cancelled ();
                }
                if (inspected >= 120) {
                    break;
                }
                var cand = by_key.get (key);
                if (cand.commit.oid.hex == cur_oid_hex && cand.path == path) {
                    continue;
                }
                inspected++;

                string[] hay_lines = {};
                try {
                    GLib.Bytes blob = yield session.backend.read_blob (
                        session.info,
                        new BlobSpec (BlobKind.REVISION, cand.path, cand.commit.oid.hex),
                        c
                    );
                    if (blob.get_size () > 2 * 1024 * 1024) {
                        continue;
                    }
                    GLib.Bytes? raw_bytes;
                    string txt = PathUtil.decode_bytes (blob.get_data (), out raw_bytes);
                    hay_lines = split_lines_preserve (txt);
                } catch (GLib.Error err) {
                    if (err is GLib.IOError.CANCELLED) {
                        throw err;
                    }
                }

                int bs = 0;
                int be = 0;
                double sim = 0.0;
                if (hay_lines.length > 0) {
                    // Run block similarity off-thread when haystack is large (> 1000 lines).
                    if (hay_lines.length > 1000) {
                        int out_s = 0;
                        int out_e = 0;
                        string[] n_copy = needle_lines;
                        string[] h_copy = hay_lines;
                        bool ws_copy = ignore_ws;
                        double? sim_box = yield AsyncUtil.run_in_thread<double?> (() => {
                            int ts = 0;
                            int te = 0;
                            double rsim = Similarity.best_window (n_copy, h_copy, ws_copy, out ts, out te);
                            out_s = ts;
                            out_e = te;
                            return rsim;
                        }, c);
                        sim = sim_box ?? 0.0;
                        bs = out_s;
                        be = out_e;
                    } else {
                        sim = Similarity.best_window (needle_lines, hay_lines, ignore_ws, out bs, out be);
                    }
                }

                if (cand.from_line_history && sim <= 0.0) {
                    sim = 1.0;
                    bs = s;
                    be = e;
                }
                string hit_path = cand.path;
                if (!cand.from_line_history && sim < 0.35 && cand.try_parent_on_miss && cand.commit.parent_count > 0) {
                    string parent_hex = cand.commit.parent_hex (0);
                    string p_path = cand.old_path ?? cand.path;
                    try {
                        GLib.Bytes pblob = yield session.backend.read_blob (
                            session.info,
                            new BlobSpec (BlobKind.REVISION, p_path, parent_hex),
                            c
                        );
                        if (pblob.get_size () <= 2 * 1024 * 1024) {
                            GLib.Bytes? p_raw;
                            string[] p_lines = split_lines_preserve (PathUtil.decode_bytes (pblob.get_data (), out p_raw));
                            int pbs = 0;
                            int pbe = 0;
                            double psim = 0.0;
                            if (p_lines.length > 0) {
                                psim = Similarity.best_window (needle_lines, p_lines, ignore_ws, out pbs, out pbe);
                            }
                            if (psim >= 0.35 && psim > sim) {
                                sim = psim;
                                bs = pbs;
                                be = pbe;
                                hay_lines = p_lines;
                                hit_path = p_path;
                            }
                        }
                    } catch (GLib.Error err) {
                        if (err is GLib.IOError.CANCELLED) {
                            throw err;
                        }
                    }
                }
                if (!cand.from_line_history && sim < 0.35) {
                    continue;
                }

                InvestigateMatchKind kind;
                if (cand.from_line_history) {
                    kind = InvestigateMatchKind.LINE_HISTORY;
                } else if (cand.from_blame_origin) {
                    kind = InvestigateMatchKind.BLAME_ORIGIN;
                } else if (sim >= 0.999) {
                    kind = InvestigateMatchKind.SEARCH_EXACT;
                } else {
                    kind = InvestigateMatchKind.SEARCH_SIMILAR;
                }

                string snippet = "";
                if (bs > 0 && be >= bs && be <= hay_lines.length) {
                    int snip_end = int.min (be, bs + 5);
                    var snip_lines = new Gee.ArrayList<string> ();
                    for (int li = bs - 1; li < snip_end; li++) {
                        snip_lines.add (hay_lines[li]);
                    }
                    snippet = string.joinv ("\n", snip_lines.to_array ());
                }

                results.add (new InvestigateHit (
                    cand.commit,
                    hit_path,
                    bs > 0 ? bs : s,
                    be > 0 ? be : e,
                    sim,
                    kind,
                    snippet
                ));
            }

            results.sort ((a, b) => {
                double diff = b.similarity - a.similarity;
                if (diff > 0.001 || diff < -0.001) {
                    return diff > 0.0 ? 1 : -1;
                }
                if (a.kind != b.kind) {
                    return (int) a.kind - (int) b.kind;
                }
                return b.commit.committer.when.compare (a.commit.committer.when);
            });

            if (results.size > max_candidates) {
                var capped = new Gee.ArrayList<InvestigateHit> ();
                for (int i = 0; i < max_candidates; i++) {
                    capped.add (results.get (i));
                }
                return capped;
            }
            return results;
        }

        public async string build_comparison_diff (
            InvestigateHit hit,
            string current_path,
            string current_rev_label,
            string[] current_file_lines,
            int cur_start,
            int cur_end,
            bool ignore_ws,
            GLib.Cancellable? c = null
        ) throws GLib.Error {
            string[] old_file_lines = {};
            try {
                GLib.Bytes blob = yield session.backend.read_blob (
                    session.info,
                    new BlobSpec (BlobKind.REVISION, hit.path, hit.commit.oid.hex),
                    c
                );
                GLib.Bytes? raw_bytes;
                old_file_lines = split_lines_preserve (PathUtil.decode_bytes (blob.get_data (), out raw_bytes));
            } catch (GLib.Error err) {
                if (err is GLib.IOError.CANCELLED) {
                    throw err;
                }
            }

            int old_s = hit.start_line > 0 ? int.max (1, hit.start_line - 1) : 1;
            int old_e = (old_file_lines.length > 0 && hit.end_line > 0)
                ? int.min (old_file_lines.length, hit.end_line + 1)
                : old_file_lines.length;
            if (old_file_lines.length == 0) {
                old_s = 1;
                old_e = 0;
            }

            int new_s = cur_start > 0 ? int.max (1, cur_start - 1) : 1;
            int new_e = (current_file_lines.length > 0 && cur_end > 0)
                ? int.min (current_file_lines.length, cur_end + 1)
                : current_file_lines.length;
            if (current_file_lines.length == 0) {
                new_s = 1;
                new_e = 0;
            }

            var a_win = new Gee.ArrayList<string> ();
            for (int i = old_s - 1; i < old_e; i++) {
                a_win.add (old_file_lines[i]);
            }
            var b_win = new Gee.ArrayList<string> ();
            for (int i = new_s - 1; i < new_e; i++) {
                b_win.add (current_file_lines[i]);
            }

            var sb = new GLib.StringBuilder ();
            sb.append_printf ("--- a/%s  (%s, lines %d–%d)\n", hit.path, hit.commit.oid.short_hex (8), hit.start_line, hit.end_line);
            sb.append_printf ("+++ b/%s  (%s, lines %d–%d)\n", current_path, current_rev_label, cur_start, cur_end);
            sb.append_printf ("@@ -%d,%d +%d,%d @@\n", old_s, a_win.size, new_s, b_win.size);

            append_lcs_diff (sb, a_win.to_array (), b_win.to_array (), ignore_ws);
            return sb.str;
        }

        private static void append_lcs_diff (
            GLib.StringBuilder sb,
            string[] a,
            string[] b,
            bool ignore_ws
        ) {
            int n = a.length;
            int m = b.length;
            if (n > 200 || m > 200) {
                for (int i = 0; i < n; i++) sb.append_printf ("-%s\n", a[i]);
                for (int j = 0; j < m; j++) sb.append_printf ("+%s\n", b[j]);
                return;
            }
            int[,] dp = new int[n + 1, m + 1];
            for (int i = n - 1; i >= 0; i--) {
                string na = Similarity.normalize_line (a[i], ignore_ws);
                for (int j = m - 1; j >= 0; j--) {
                    string nb = Similarity.normalize_line (b[j], ignore_ws);
                    if (na == nb) {
                        dp[i, j] = 1 + dp[i + 1, j + 1];
                    } else {
                        dp[i, j] = int.max (dp[i + 1, j], dp[i, j + 1]);
                    }
                }
            }
            int i = 0;
            int j = 0;
            while (i < n || j < m) {
                if (i < n && j < m && Similarity.normalize_line (a[i], ignore_ws) == Similarity.normalize_line (b[j], ignore_ws)) {
                    sb.append_printf (" %s\n", b[j]);
                    i++;
                    j++;
                } else if (i < n && (j == m || dp[i + 1, j] >= dp[i, j + 1])) {
                    sb.append_printf ("-%s\n", a[i]);
                    i++;
                } else if (j < m) {
                    sb.append_printf ("+%s\n", b[j]);
                    j++;
                }
            }
        }
    }
}
