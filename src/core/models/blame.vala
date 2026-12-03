namespace NoGit.Core {

    public class BlameCommit : GLib.Object {
        public Oid oid { get; private set; }
        public Signature author { get; construct; }
        public Signature committer { get; construct; }
        public string summary { get; construct; }
        public string? previous_path { get; construct; }
        public Oid? previous_oid { get; private set; }
        public bool boundary { get; construct; }

        public BlameCommit (
            Oid oid,
            Signature author,
            Signature committer,
            string summary,
            string? previous_path = null,
            Oid? previous_oid = null,
            bool boundary = false
        ) {
            Object (
                author: author,
                committer: committer,
                summary: summary,
                previous_path: previous_path,
                boundary: boundary
            );
            this.oid = oid;
            this.previous_oid = previous_oid;
        }
    }

    public class BlameHunk : GLib.Object {
        public BlameCommit commit { get; construct; }
        public string orig_path { get; construct; }
        public int orig_line { get; construct; }
        public int final_line { get; construct; }
        public int line_count { get; construct; }

        public BlameHunk (
            BlameCommit commit,
            string orig_path,
            int orig_line,
            int final_line,
            int line_count
        ) {
            Object (
                commit: commit,
                orig_path: orig_path,
                orig_line: orig_line,
                final_line: final_line,
                line_count: line_count
            );
        }
    }

    public class BlameResult : GLib.Object {
        private Gee.ArrayList<BlameHunk> _hunks;
        private Gee.ArrayList<string> _lines;

        public Gee.List<BlameHunk> hunks { owned get { return _hunks.read_only_view; } }
        public Gee.List<string> lines { owned get { return _lines.read_only_view; } }

        public BlameResult (Gee.List<BlameHunk> hunks, Gee.List<string> lines) {
            _hunks = new Gee.ArrayList<BlameHunk> ();
            _hunks.add_all (hunks);
            _lines = new Gee.ArrayList<string> ();
            _lines.add_all (lines);
        }
    }
}
