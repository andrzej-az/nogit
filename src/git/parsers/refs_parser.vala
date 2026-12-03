using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git for-each-ref --format=%(refname)%00%(objectname)%00%(objecttype)%00%(*objectname)%00%(upstream)%00%(upstream:track,nobracket)%00%(HEAD)%00%(symref)`.
     */
    public class RefsParser : GLib.Object {

        public static Gee.List<Ref> parse_bytes (GLib.Bytes bytes) throws GitError {
            var list = new Gee.ArrayList<Ref> ();
            unowned uint8[] data = bytes.get_data ();
            if (data.length == 0) {
                return list;
            }
            int line_start = 0;
            for (int i = 0; i <= data.length; i++) {
                if (i == data.length || data[i] == '\n') {
                    if (i > line_start) {
                        var fields = new Gee.ArrayList<string> ();
                        int field_start = line_start;
                        for (int j = line_start; j <= i; j++) {
                            if (j == i || data[j] == 0) {
                                fields.add (ParserUtil.copy_cstr (data, field_start, j));
                                field_start = j + 1;
                            }
                        }
                        list.add (parse_fields (fields.to_array ()));
                    }
                    line_start = i + 1;
                }
            }
            return list;
        }

        private static Ref parse_fields (string[] fields) throws GitError {
            if (fields.length != 8) {
                throw new GitError.PARSE (
                    "Expected 8 NUL-separated fields in for-each-ref line, got %d", fields.length
                );
            }
            string full_name = fields[0];
            Oid target = ParserUtil.parse_oid_or_throw (fields[1], "for-each-ref objectname");
            string peeled_str = fields[3];
            Oid peeled = (peeled_str.length > 0)
                ? ParserUtil.parse_oid_or_throw (peeled_str, "for-each-ref peeled")
                : target;

            string upstream_ref = fields[4];
            string track_str = fields[5];
            UpstreamTrack? upstream = parse_upstream (upstream_ref, track_str);

            bool is_head = (fields[6] == "*");
            string? symref_target = (fields[7].length > 0) ? fields[7] : null;

            RefKind kind;
            string short_name;
            string? remote_name = null;
            classify_ref (full_name, out kind, out short_name, out remote_name);

            return new Ref (
                full_name,
                short_name,
                kind,
                target,
                peeled,
                is_head,
                symref_target,
                upstream,
                remote_name
            );
        }

        private static void classify_ref (
            string full_name,
            out RefKind kind,
            out string short_name,
            out string? remote_name
        ) {
            remote_name = null;
            if (full_name.has_prefix ("refs/heads/")) {
                kind = RefKind.LOCAL_BRANCH;
                short_name = full_name.substring ("refs/heads/".length);
            } else if (full_name.has_prefix ("refs/remotes/")) {
                kind = RefKind.REMOTE_BRANCH;
                short_name = full_name.substring ("refs/remotes/".length);
                int slash = short_name.index_of_char ('/');
                if (slash > 0) {
                    remote_name = short_name.substring (0, slash);
                } else {
                    remote_name = short_name;
                }
            } else if (full_name.has_prefix ("refs/tags/")) {
                kind = RefKind.TAG;
                short_name = full_name.substring ("refs/tags/".length);
            } else if (full_name == "refs/stash") {
                kind = RefKind.STASH;
                short_name = "stash";
            } else if (full_name.has_prefix ("refs/notes/")) {
                kind = RefKind.NOTE;
                short_name = full_name.substring ("refs/notes/".length);
            } else {
                kind = RefKind.OTHER;
                short_name = full_name.has_prefix ("refs/")
                    ? full_name.substring ("refs/".length)
                    : full_name;
            }
        }

        private static UpstreamTrack? parse_upstream (string upstream_ref, string track_str) throws GitError {
            if (upstream_ref.length == 0) {
                return null;
            }
            string t = track_str.strip ();
            if (t.length == 0) {
                return new UpstreamTrack (upstream_ref, 0, 0, false);
            }
            if (t == "gone") {
                return new UpstreamTrack (upstream_ref, 0, 0, true);
            }
            int ahead = 0;
            int behind = 0;
            string[] parts = t.split (",");
            foreach (unowned string p in parts) {
                string item = p.strip ();
                if (item.has_prefix ("ahead ")) {
                    ahead = ParserUtil.parse_int_or_throw (item.substring ("ahead ".length), "upstream ahead");
                } else if (item.has_prefix ("behind ")) {
                    behind = ParserUtil.parse_int_or_throw (item.substring ("behind ".length), "upstream behind");
                } else {
                    throw new GitError.PARSE ("Unexpected upstream:track fragment '%s'", item);
                }
            }
            return new UpstreamTrack (upstream_ref, ahead, behind, false);
        }
    }
}
