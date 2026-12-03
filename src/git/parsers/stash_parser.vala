using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git stash list -z --format=%gd%x00%H%x00%gs%x00%ct`.
     */
    public class StashParser : GLib.Object {

        public static Gee.List<StashEntry> parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static Gee.List<StashEntry> parse_records (string[] records) throws GitError {
            if (records.length % 4 != 0) {
                throw new GitError.PARSE (
                    "Expected multiple of 4 NUL records from stash list, got %d", records.length
                );
            }
            var list = new Gee.ArrayList<StashEntry> ();
            for (int i = 0; i < records.length; i += 4) {
                int index = parse_stash_index (records[i]);
                Oid oid = ParserUtil.parse_oid_or_throw (records[i + 1], "stash oid");
                string message = records[i + 2];
                GLib.DateTime when = ParserUtil.parse_unix_utc (records[i + 3], "stash timestamp");
                list.add (new StashEntry (index, oid, message, when));
            }
            return list;
        }

        private static int parse_stash_index (string selector) throws GitError {
            if (!selector.has_prefix ("stash@{") || !selector.has_suffix ("}")) {
                throw new GitError.PARSE ("Malformed stash selector '%s'", selector);
            }
            string num = selector.substring (7, selector.length - 8);
            return ParserUtil.parse_int_or_throw (num, "stash index");
        }
    }
}
