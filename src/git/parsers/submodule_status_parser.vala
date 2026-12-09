using NoGit.Core;

namespace NoGit.Git {

    /**
     * One line parsed from `git submodule status [--recursive]`:
     * `<prefix><40|64 hex> <path>[ (<describe>)]`.
     */
    public class SubmoduleStatusEntry : GLib.Object {
        public char prefix { get; construct; }
        public Oid oid { get; private set; }
        public string path { get; construct; }
        public string? describe_label { get; construct; default = null; }

        public SubmoduleStatusEntry (char prefix, Oid oid, string path, string? describe_label = null) {
            Object (prefix: prefix, path: path, describe_label: describe_label);
            this.oid = oid;
        }
    }

    /**
     * Parses `git submodule status [--recursive]` output, supporting both 40-hex SHA-1 and
     * 64-hex SHA-256 object IDs as well as paths containing spaces or parentheses.
     */
    public class SubmoduleStatusParser : GLib.Object {

        public static Gee.List<SubmoduleStatusEntry> parse_text (
            string text,
            Gee.Set<string>? known_paths = null
        ) throws GitError {
            var entries = new Gee.ArrayList<SubmoduleStatusEntry> ();
            foreach (unowned string raw in text.split ("\n")) {
                string line = raw.chomp ();
                if (line.length == 0) {
                    continue;
                }
                if (line.length < 43) {
                    throw new GitError.PARSE ("Malformed submodule status line: '%s'", line);
                }
                char prefix = line[0];
                if (prefix != ' ' && prefix != '+' && prefix != '-' && prefix != 'U') {
                    throw new GitError.PARSE ("Unknown submodule status prefix '%c' in '%s'", prefix, line);
                }
                string rest = line.substring (1);
                int sp = rest.index_of_char (' ');
                if (sp <= 0 || sp + 1 >= rest.length) {
                    throw new GitError.PARSE ("Malformed submodule status oid/path: '%s'", line);
                }
                string oid_hex = rest.substring (0, sp);
                Oid? oid = Oid.parse (oid_hex);
                if (oid == null) {
                    throw new GitError.PARSE ("Invalid submodule oid '%s' in '%s'", oid_hex, line);
                }
                string tail = rest.substring (sp + 1);
                string sm_path;
                string? describe = null;
                if (known_paths != null && known_paths.contains (tail)) {
                    sm_path = tail;
                } else if (tail.has_suffix (")")) {
                    int lp = tail.last_index_of (" (");
                    if (lp > 0) {
                        sm_path = tail.substring (0, lp);
                        describe = tail.substring (lp + 2, tail.length - lp - 3);
                    } else {
                        sm_path = tail;
                    }
                } else {
                    sm_path = tail;
                }
                if (sm_path == "") {
                    throw new GitError.PARSE ("Empty submodule path in '%s'", line);
                }
                entries.add (new SubmoduleStatusEntry (prefix, oid, sm_path, describe));
            }
            return entries;
        }
    }
}
