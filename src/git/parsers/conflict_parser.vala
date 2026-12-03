using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git ls-files -u -z` output (`mode oid stage\tpath`).
     */
    public class ConflictParser : GLib.Object {

        public static ConflictSet parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static ConflictSet parse_records (string[] records) throws GitError {
            var order = new Gee.ArrayList<string> ();
            var by_path = new Gee.HashMap<string, ConflictBuilder> ();

            foreach (unowned string rec in records) {
                int tab = rec.index_of_char ('\t');
                if (tab <= 0 || tab + 1 >= rec.length) {
                    throw new GitError.PARSE ("Malformed ls-files -u record: '%s'", rec);
                }
                string meta = rec.substring (0, tab);
                string[] parts = meta.split (" ");
                if (parts.length != 3) {
                    throw new GitError.PARSE ("Malformed ls-files -u metadata: '%s'", meta);
                }
                string mode = parts[0];
                Oid oid = ParserUtil.parse_oid_or_throw (parts[1], "ls-files conflict oid");
                int stage = ParserUtil.parse_int_or_throw (parts[2], "ls-files stage");
                if (stage < 1 || stage > 3) {
                    throw new GitError.PARSE ("Unexpected unmerged index stage %d", stage);
                }

                GLib.Bytes? path_bytes;
                string raw_path = rec.substring (tab + 1);
                string path = PathUtil.decode_bytes (raw_path.data, out path_bytes);

                ConflictBuilder? builder = by_path.get (path);
                if (builder == null) {
                    builder = new ConflictBuilder (path);
                    by_path.set (path, builder);
                    order.add (path);
                }
                var stage_entry = new IndexStageEntry (mode, oid);
                if (stage == 1) {
                    builder.base_entry = stage_entry;
                } else if (stage == 2) {
                    builder.ours = stage_entry;
                } else {
                    builder.theirs = stage_entry;
                }
            }

            var entries = new Gee.ArrayList<ConflictEntry> ();
            foreach (string path in order) {
                var b = by_path.get (path);
                entries.add (new ConflictEntry (b.path, b.base_entry, b.ours, b.theirs));
            }
            return new ConflictSet (entries);
        }

        private class ConflictBuilder {
            public string path;
            public IndexStageEntry? base_entry = null;
            public IndexStageEntry? ours = null;
            public IndexStageEntry? theirs = null;

            public ConflictBuilder (string path) {
                this.path = path;
            }
        }
    }
}
