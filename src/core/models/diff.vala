namespace NoGit.Core {

    public enum DiffLineKind {
        CONTEXT,
        ADDED,
        REMOVED,
        NO_NEWLINE_MARKER
    }

    public class DiffLine : GLib.Object {
        public DiffLineKind kind { get; construct; }
        public int old_line { get; construct; }
        public int new_line { get; construct; }
        /** Display text (valid UTF-8, without the +/-/space prefix). */
        public string text { get; construct; }
        /**
         * Exact bytes of the line when they are not valid UTF-8 (then `text` has replacement
         * characters); null otherwise. Patches built from a diff (Stage 5) must use these bytes.
         */
        public GLib.Bytes? text_bytes { get; construct; }

        public DiffLine (DiffLineKind kind, int old_line, int new_line, string text, GLib.Bytes? text_bytes = null) {
            Object (kind: kind, old_line: old_line, new_line: new_line, text: text, text_bytes: text_bytes);
        }
    }

    public class Hunk : GLib.Object {
        private Gee.ArrayList<DiffLine> _lines;

        public int old_start { get; construct; }
        public int old_count { get; construct; }
        public int new_start { get; construct; }
        public int new_count { get; construct; }
        public string header { get; construct; }
        public Gee.List<DiffLine> lines { owned get { return _lines.read_only_view; } }

        public Hunk (
            int old_start,
            int old_count,
            int new_start,
            int new_count,
            string header,
            Gee.List<DiffLine> lines
        ) {
            Object (
                old_start: old_start,
                old_count: old_count,
                new_start: new_start,
                new_count: new_count,
                header: header
            );
            _lines = new Gee.ArrayList<DiffLine> ();
            _lines.add_all (lines);
        }
    }

    public class FileDiff : GLib.Object {
        private Gee.ArrayList<Hunk> _hunks;

        public string? old_path { get; construct; }
        public string? new_path { get; construct; }
        public ChangeKind kind { get; construct; }
        public string? old_mode { get; construct; }
        public string? new_mode { get; construct; }
        public int similarity { get; construct; }
        public bool binary { get; construct; }
        public bool truncated { get; construct; }
        public GLib.Bytes? old_path_bytes { get; construct; }
        public GLib.Bytes? new_path_bytes { get; construct; }
        public Gee.List<Hunk> hunks { owned get { return _hunks.read_only_view; } }

        public FileDiff (
            string? old_path,
            string? new_path,
            ChangeKind kind,
            string? old_mode,
            string? new_mode,
            int similarity,
            bool binary,
            bool truncated,
            Gee.List<Hunk> hunks,
            GLib.Bytes? old_path_bytes = null,
            GLib.Bytes? new_path_bytes = null
        ) {
            Object (
                old_path: old_path,
                new_path: new_path,
                kind: kind,
                old_mode: old_mode,
                new_mode: new_mode,
                similarity: similarity,
                binary: binary,
                truncated: truncated,
                old_path_bytes: old_path_bytes,
                new_path_bytes: new_path_bytes
            );
            _hunks = new Gee.ArrayList<Hunk> ();
            _hunks.add_all (hunks);
        }
    }
}
