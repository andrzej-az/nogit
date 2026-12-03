using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git log -z --encoding=UTF-8 --format=%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s --date=iso-strict`
     * and `git show -s -z --encoding=UTF-8 --format=<same>%x00%B --date=iso-strict`.
     */
    public class LogParser : GLib.Object {
        public const string LOG_FORMAT = "%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s";
        public const string SHOW_FORMAT = "%H%x00%P%x00%an%x00%ae%x00%at%x00%ad%x00%cn%x00%ce%x00%ct%x00%s%x00%B";
        private const int FIELDS_PER_COMMIT = 10;

        public static Gee.List<Commit> parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static Gee.List<Commit> parse_records (string[] records) throws GitError {
            if (records.length % FIELDS_PER_COMMIT != 0) {
                throw new GitError.PARSE (
                    "Expected multiple of %d NUL fields in git log, got %d",
                    FIELDS_PER_COMMIT,
                    records.length
                );
            }
            var list = new Gee.ArrayList<Commit> ();
            for (int i = 0; i < records.length; i += FIELDS_PER_COMMIT) {
                list.add (parse_commit_slice (records, i));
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
            message = records[FIELDS_PER_COMMIT];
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

        internal static Commit parse_commit_slice (string[] fields, int offset) throws GitError {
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
            var author = new Signature (fields[offset + 2], fields[offset + 3], author_when);

            GLib.DateTime committer_when = ParserUtil.parse_unix_utc (
                fields[offset + 8], "log committer date"
            );
            var committer = new Signature (fields[offset + 6], fields[offset + 7], committer_when);

            string subject = fields[offset + 9];
            return new Commit (oid, parents, author, committer, subject);
        }

        /**
         * Streaming RecordSink adapter that groups 10-field NUL records into Commits across batches.
         */
        public class StreamAdapter : GLib.Object, RecordSink {
            private CommitSink target;
            private Gee.ArrayList<string> pending = new Gee.ArrayList<string> ();

            public StreamAdapter (CommitSink target) {
                this.target = target;
            }

            public void records (string[] batch) throws GitError {
                foreach (unowned string tok in batch) {
                    pending.add (tok);
                }
                int complete = (pending.size / FIELDS_PER_COMMIT) * FIELDS_PER_COMMIT;
                if (complete == 0) {
                    return;
                }
                var out_commits = new Gee.ArrayList<Commit> ();
                string[] arr = pending.to_array ();
                for (int i = 0; i < complete; i += FIELDS_PER_COMMIT) {
                    out_commits.add (parse_commit_slice (arr, i));
                }
                var leftover = new Gee.ArrayList<string> ();
                for (int i = complete; i < pending.size; i++) {
                    leftover.add (pending.get (i));
                }
                pending = leftover;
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
