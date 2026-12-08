using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git log -z --encoding=UTF-8 --format=%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s --date=iso-strict`
     * and `git show -s -z --encoding=UTF-8 --format=<same>%x00%B --date=iso-strict`.
     */
    public class LogParser : GLib.Object {
        public const string LOG_FORMAT = "%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s";
        public const string REFLOG_LOG_FORMAT = "%H%x00%P%x00%an%x00%ae%x00%at%x00%aI%x00%cn%x00%ce%x00%ct%x00%s%x00%gd%x00%gs";
        public const string SHOW_FORMAT = "%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s%x00%B";
        public const int FIELDS_PER_COMMIT = 10;
        public const int REFLOG_FIELDS_PER_COMMIT = 12;

        public static Gee.List<Commit> parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static Gee.List<Commit> parse_records (string[] records, int stride = FIELDS_PER_COMMIT) throws GitError {
            if (records.length % stride != 0) {
                throw new GitError.PARSE (
                    "Expected multiple of %d NUL fields in git log, got %d",
                    stride,
                    records.length
                );
            }
            var list = new Gee.ArrayList<Commit> ();
            for (int i = 0; i < records.length; i += stride) {
                list.add (parse_commit_slice (records, i, stride));
            }
            return list;
        }

        public static void parse_show_header (
            GLib.Bytes bytes,
            out Commit commit,
            out string message,
            out string body
        ) throws GitError {
            string[] records = ParserUtil.split_nul_bytes (bytes);
            if (records.length != FIELDS_PER_COMMIT + 1) {
                throw new GitError.PARSE (
                    "Expected %d NUL fields in git show header, got %d",
                    FIELDS_PER_COMMIT + 1,
                    records.length
                );
            }
            commit = parse_commit_slice (records, 0);
            message = ParserUtil.valid_text (records[FIELDS_PER_COMMIT]);
            body = extract_body (message);
        }

        private static string extract_body (string message) {
            int nl = message.index_of_char ('\n');
            if (nl < 0) {
                return "";
            }
            string rest = message.substring (nl + 1);
            // Skip blank line(s) separating subject and body.
            int pos = 0;
            while (pos < rest.length && (rest[pos] == '\n' || rest[pos] == '\r')) {
                pos++;
            }
            string b = rest.substring (pos);
            while (b.has_suffix ("\n") || b.has_suffix ("\r")) {
                b = b.substring (0, b.length - 1);
            }
            return b;
        }

        internal static Commit parse_commit_slice (string[] fields, int offset, int stride = FIELDS_PER_COMMIT) throws GitError {
            Oid oid = ParserUtil.parse_oid_or_throw (fields[offset], "log oid");

            var parents = new Gee.ArrayList<Oid?> ();
            string p_str = fields[offset + 1].strip ();
            if (p_str.length > 0) {
                string[] p_tokens = p_str.split (" ");
                foreach (unowned string pt in p_tokens) {
                    if (pt.length > 0) {
                        parents.add (ParserUtil.parse_oid_or_throw (pt, "log parent oid"));
                    }
                }
            }

            GLib.DateTime author_when = ParserUtil.parse_iso_or_unix (
                fields[offset + 5], fields[offset + 4], "log author date"
            );
            var author = new Signature (
                ParserUtil.valid_text (fields[offset + 2]),
                ParserUtil.valid_text (fields[offset + 3]),
                author_when
            );

            GLib.DateTime committer_when = ParserUtil.parse_unix_utc (
                fields[offset + 8], "log committer date"
            );
            var committer = new Signature (
                ParserUtil.valid_text (fields[offset + 6]),
                ParserUtil.valid_text (fields[offset + 7]),
                committer_when
            );

            string subject = ParserUtil.valid_text (fields[offset + 9]);
            string? sel = null;
            string? rmsg = null;
            if (stride >= REFLOG_FIELDS_PER_COMMIT && offset + 11 < fields.length) {
                sel = fields[offset + 10] != "" ? ParserUtil.valid_text (fields[offset + 10]) : null;
                rmsg = fields[offset + 11] != "" ? ParserUtil.valid_text (fields[offset + 11]) : null;
            }
            return new Commit (oid, parents, author, committer, subject, sel, rmsg);
        }

        public static Gee.ArrayList<Commit> parse_line_history_records (GLib.Bytes data) throws GitError {
            var results = new Gee.ArrayList<Commit> ();
            if (data.get_size () == 0) {
                return results;
            }
            unowned uint8[] raw = data.get_data ();
            int len = raw.length;
            var records = new Gee.ArrayList<int> ();
            for (int i = 0; i < len; i++) {
                if (raw[i] == 0x1e) {
                    records.add (i);
                }
            }
            for (int r = 0; r < records.size; r++) {
                int start = records.get (r) + 1;
                int end = (r + 1 < records.size) ? records.get (r + 1) : len;
                if (end <= start) {
                    continue;
                }
                var slice_bytes = new GLib.Bytes.from_bytes (data, (size_t) start, (size_t) (end - start));
                string[] parts = PathUtil.split_nul (slice_bytes);
                if (parts.length < FIELDS_PER_COMMIT) {
                    continue;
                }
                results.add (parse_commit_slice (parts, 0, FIELDS_PER_COMMIT));
            }
            return results;
        }

        public static Gee.ArrayList<CommitDetails> parse_pickaxe_records (GLib.Bytes data) throws GitError {
            var results = new Gee.ArrayList<CommitDetails> ();
            if (data.get_size () == 0) {
                return results;
            }
            unowned uint8[] raw = data.get_data ();
            int len = raw.length;
            var records = new Gee.ArrayList<int> ();
            for (int i = 0; i < len; i++) {
                if (raw[i] == 0x1e) {
                    records.add (i);
                }
            }
            if (records.size == 0) {
                return results;
            }
            for (int r = 0; r < records.size; r++) {
                int start = records.get (r) + 1;
                int end = (r + 1 < records.size) ? records.get (r + 1) : len;
                if (end <= start) {
                    continue;
                }
                var slice_bytes = new GLib.Bytes.from_bytes (data, (size_t) start, (size_t) (end - start));
                string[] parts = PathUtil.split_nul (slice_bytes);
                if (parts.length < 10) {
                    continue;
                }
                string[] commit_fields = new string[10];
                for (int k = 0; k < 10; k++) {
                    commit_fields[k] = parts[k];
                }
                Commit commit = parse_commit_slice (commit_fields, 0, FIELDS_PER_COMMIT);
                var changes = new Gee.ArrayList<FileChange> ();
                for (int p = 10; p < parts.length; p++) {
                    string tok = parts[p];
                    if (tok.has_prefix ("\n")) {
                        tok = tok.substring (1);
                    }
                    if (tok == "") {
                        continue;
                    }
                    changes.add (new FileChange (
                        ChangeKind.MODIFIED,
                        tok,
                        null,
                        0,
                        0,
                        0,
                        false,
                        "100644",
                        "100644",
                        new GLib.Bytes (tok.data),
                        null
                    ));
                }
                results.add (new CommitDetails (commit, commit.subject, "", changes));
            }
            return results;
        }

        /**
         * Streaming RecordSink adapter that groups 10-field NUL records into Commits across batches.
         */
        public class StreamAdapter : GLib.Object, RecordSink {
            private CommitSink target;
            private int stride;
            private Gee.ArrayList<string> pending = new Gee.ArrayList<string> ();

            public StreamAdapter (CommitSink target, bool reflog = false) {
                this.target = target;
                this.stride = reflog ? REFLOG_FIELDS_PER_COMMIT : FIELDS_PER_COMMIT;
            }

            public void records (string[] batch) throws GitError {
                foreach (unowned string tok in batch) {
                    pending.add (tok);
                }
                int complete = (pending.size / stride) * stride;
                if (complete == 0) {
                    return;
                }
                string[] arr = pending.to_array ();
                var leftover = new Gee.ArrayList<string> ();
                for (int i = complete; i < pending.size; i++) {
                    leftover.add (pending.get (i));
                }
                pending = leftover;

                var raw_target = target as RawCommitSink;
                if (raw_target != null) {
                    raw_target.raw_commit_records (arr, 0, complete, stride);
                    return;
                }

                var out_commits = new Gee.ArrayList<Commit> ();
                for (int i = 0; i < complete; i += stride) {
                    out_commits.add (parse_commit_slice (arr, i, stride));
                }
                if (out_commits.size > 0) {
                    target.commits (out_commits.read_only_view);
                }
            }

            public void finish () throws GitError {
                if (pending.size != 0) {
                    throw new GitError.PARSE (
                        "Trailing %d incomplete fields at end of git log stream",
                        pending.size
                    );
                }
            }
        }
    }
}
