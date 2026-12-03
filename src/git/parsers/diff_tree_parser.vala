using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git diff-tree -z -r -M --root --no-commit-id --raw --numstat` output.
     */
    public class DiffTreeParser : GLib.Object {

        private class RawEntry {
            public ChangeKind kind;
            public string path;
            public string? old_path;
            public int similarity;
            public string old_mode;
            public string new_mode;
            public GLib.Bytes? path_bytes;
            public GLib.Bytes? old_path_bytes;

            public RawEntry (
                ChangeKind kind,
                string path,
                string? old_path,
                int similarity,
                string old_mode,
                string new_mode,
                GLib.Bytes? path_bytes,
                GLib.Bytes? old_path_bytes
            ) {
                this.kind = kind;
                this.path = path;
                this.old_path = old_path;
                this.similarity = similarity;
                this.old_mode = old_mode;
                this.new_mode = new_mode;
                this.path_bytes = path_bytes;
                this.old_path_bytes = old_path_bytes;
            }
        }

        private class NumstatEntry {
            public int additions;
            public int deletions;
            public bool binary;
            public string path;
            public string? old_path;

            public NumstatEntry (int additions, int deletions, bool binary, string path, string? old_path) {
                this.additions = additions;
                this.deletions = deletions;
                this.binary = binary;
                this.path = path;
                this.old_path = old_path;
            }
        }

        public static Gee.List<FileChange> parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static Gee.List<FileChange> parse_records (string[] records) throws GitError {
            var raw_entries = new Gee.ArrayList<RawEntry> ();
            var numstats = new Gee.ArrayList<NumstatEntry> ();

            int i = 0;
            // Phase 1: raw entries (each starts with ':')
            while (i < records.length && records[i].has_prefix (":")) {
                raw_entries.add (parse_raw (records, ref i));
            }
            // Phase 2: numstat entries
            while (i < records.length) {
                numstats.add (parse_numstat (records, ref i));
            }

            if (numstats.size > 0 && numstats.size != raw_entries.size) {
                throw new GitError.PARSE (
                    "Mismatched raw (%d) and numstat (%d) entry counts in diff-tree",
                    raw_entries.size,
                    numstats.size
                );
            }

            var result = new Gee.ArrayList<FileChange> ();
            for (int idx = 0; idx < raw_entries.size; idx++) {
                var r = raw_entries.get (idx);
                int adds = 0;
                int dels = 0;
                bool bin = false;
                if (idx < numstats.size) {
                    var n = numstats.get (idx);
                    adds = n.additions;
                    dels = n.deletions;
                    bin = n.binary;
                }
                result.add (new FileChange (
                    r.kind,
                    r.path,
                    r.old_path,
                    r.similarity,
                    adds,
                    dels,
                    bin,
                    r.old_mode,
                    r.new_mode,
                    r.path_bytes,
                    r.old_path_bytes
                ));
            }
            return result;
        }

        private static RawEntry parse_raw (string[] records, ref int i) throws GitError {
            unowned string meta = records[i++];
            // :mA mB oA oB S
            string[] parts = meta.substring (1).split (" ");
            if (parts.length != 5) {
                throw new GitError.PARSE ("Malformed diff-tree --raw metadata: '%s'", meta);
            }
            string old_mode = parts[0];
            string new_mode = parts[1];
            int similarity;
            ChangeKind kind = parse_status (parts[4], out similarity);

            if (kind == ChangeKind.RENAMED || kind == ChangeKind.COPIED) {
                if (i + 1 >= records.length) {
                    throw new GitError.PARSE ("Missing rename/copy paths in diff-tree --raw");
                }
                GLib.Bytes? old_bytes;
                string old_path = PathUtil.decode_bytes (records[i++].data, out old_bytes);
                GLib.Bytes? new_bytes;
                string new_path = PathUtil.decode_bytes (records[i++].data, out new_bytes);
                return new RawEntry (kind, new_path, old_path, similarity, old_mode, new_mode, new_bytes, old_bytes);
            } else {
                if (i >= records.length) {
                    throw new GitError.PARSE ("Missing path in diff-tree --raw");
                }
                GLib.Bytes? path_bytes;
                string path = PathUtil.decode_bytes (records[i++].data, out path_bytes);
                return new RawEntry (kind, path, null, similarity, old_mode, new_mode, path_bytes, null);
            }
        }

        private static NumstatEntry parse_numstat (string[] records, ref int i) throws GitError {
            unowned string rec = records[i++];
            int t1 = rec.index_of_char ('\t');
            if (t1 <= 0) {
                throw new GitError.PARSE ("Malformed diff-tree --numstat record: '%s'", rec);
            }
            int t2 = rec.index_of_char ('\t', t1 + 1);
            if (t2 <= t1 + 1) {
                throw new GitError.PARSE ("Malformed diff-tree --numstat record: '%s'", rec);
            }
            string a_str = rec.substring (0, t1);
            string d_str = rec.substring (t1 + 1, t2 - t1 - 1);
            string rest = rec.substring (t2 + 1);

            bool bin = (a_str == "-" && d_str == "-");
            int adds = bin ? -1 : ParserUtil.parse_int_or_throw (a_str, "numstat additions");
            int dels = bin ? -1 : ParserUtil.parse_int_or_throw (d_str, "numstat deletions");

            if (rest.length == 0) {
                if (i + 1 >= records.length) {
                    throw new GitError.PARSE ("Missing rename/copy paths in diff-tree --numstat");
                }
                GLib.Bytes? unused;
                string old_path = PathUtil.decode_bytes (records[i++].data, out unused);
                string new_path = PathUtil.decode_bytes (records[i++].data, out unused);
                return new NumstatEntry (adds, dels, bin, new_path, old_path);
            } else {
                GLib.Bytes? unused;
                string path = PathUtil.decode_bytes (rest.data, out unused);
                return new NumstatEntry (adds, dels, bin, path, null);
            }
        }

        private static ChangeKind parse_status (string status, out int similarity) throws GitError {
            similarity = -1;
            if (status.length == 0) {
                throw new GitError.PARSE ("Empty diff-tree status code");
            }
            char code = status[0];
            switch (code) {
                case 'A': return ChangeKind.ADDED;
                case 'M': return ChangeKind.MODIFIED;
                case 'D': return ChangeKind.DELETED;
                case 'T': return ChangeKind.TYPE_CHANGED;
                case 'U': return ChangeKind.UNMERGED;
                case 'R':
                    similarity = (status.length > 1)
                        ? ParserUtil.parse_int_or_throw (status.substring (1), "diff-tree R score")
                        : -1;
                    return ChangeKind.RENAMED;
                case 'C':
                    similarity = (status.length > 1)
                        ? ParserUtil.parse_int_or_throw (status.substring (1), "diff-tree C score")
                        : -1;
                    return ChangeKind.COPIED;
                case 'X':
                    return ChangeKind.UNKNOWN;
                default:
                    throw new GitError.PARSE ("Unknown diff-tree status '%s'", status);
            }
        }
    }
}
