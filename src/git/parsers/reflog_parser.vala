using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git log -g -z --encoding=UTF-8 --format=%H%x00%gd%x00%gs%x00%cn%x00%ce%x00%ct`.
     */
    public class ReflogParser : GLib.Object {

        public static Gee.List<ReflogEntry> parse_bytes (GLib.Bytes bytes) throws GitError {
            return parse_records (ParserUtil.split_nul_bytes (bytes));
        }

        public static Gee.List<ReflogEntry> parse_records (string[] records) throws GitError {
            if (records.length % 6 != 0) {
                throw new GitError.PARSE (
                    "Expected multiple of 6 NUL records from reflog, got %d", records.length
                );
            }
            int count = records.length / 6;
            var new_oids = new Oid[count];
            var selectors = new string[count];
            var messages = new string[count];
            var committers = new Signature[count];

            for (int i = 0; i < count; i++) {
                int off = i * 6;
                new_oids[i] = ParserUtil.parse_oid_or_throw (records[off], "reflog new_oid");
                selectors[i] = records[off + 1];
                messages[i] = records[off + 2];
                GLib.DateTime when = ParserUtil.parse_unix_utc (records[off + 5], "reflog timestamp");
                committers[i] = new Signature (records[off + 3], records[off + 4], when);
            }

            var list = new Gee.ArrayList<ReflogEntry> ();
            for (int i = 0; i < count; i++) {
                Oid? old_oid = null;
                if (i + 1 < count) {
                    old_oid = new_oids[i + 1];
                }
                list.add (new ReflogEntry (
                    new_oids[i],
                    old_oid,
                    selectors[i],
                    messages[i],
                    committers[i]
                ));
            }
            return list;
        }
    }
}
