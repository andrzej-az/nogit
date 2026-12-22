using NoGit.Core;

namespace NoGit.Git {

    public enum ConflictSegmentKind {
        COMMON,
        CONFLICT
    }

    /**
     * One parsed segment of a conflicted working-tree file: either common context lines
     * or a three-way conflict region.
     */
    public class ConflictSegment : GLib.Object {
        public ConflictSegmentKind kind { get; construct; }
        public Gee.ArrayList<string> lines { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> current_lines { get; private set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string>? base_lines { get; set; default = null; }
        public Gee.ArrayList<string> incoming_lines { get; private set; default = new Gee.ArrayList<string> (); }
        public string current_label { get; construct; default = ""; }
        public string base_label { get; set; default = ""; }
        public string incoming_label { get; construct; default = ""; }

        public ConflictSegment.common (Gee.ArrayList<string> lines) {
            Object (kind: ConflictSegmentKind.COMMON);
            this.lines = lines;
        }

        public ConflictSegment.conflict (
            Gee.ArrayList<string> current_lines,
            Gee.ArrayList<string>? base_lines,
            Gee.ArrayList<string> incoming_lines,
            string current_label,
            string base_label,
            string incoming_label
        ) {
            Object (
                kind: ConflictSegmentKind.CONFLICT,
                current_label: current_label,
                incoming_label: incoming_label
            );
            this.current_lines = current_lines;
            this.base_lines = base_lines;
            this.base_label = base_label;
            this.incoming_lines = incoming_lines;
        }
    }

    public class ParsedConflictFile : GLib.Object {
        public Gee.ArrayList<ConflictSegment> segments { get; private set; }
        public string line_ending { get; construct; }
        public bool trailing_newline { get; construct; }
        public int marker_size { get; construct; }
        public bool malformed { get; construct; }
        public string? malformed_reason { get; construct; default = null; }
        public bool valid_utf8 { get; construct; default = true; }
        public bool has_mixed_line_endings { get; construct; default = false; }

        public int conflict_count {
            get {
                int n = 0;
                foreach (var s in segments) {
                    if (s.kind == ConflictSegmentKind.CONFLICT) {
                        n++;
                    }
                }
                return n;
            }
        }

        public ParsedConflictFile (
            Gee.ArrayList<ConflictSegment> segments,
            string line_ending,
            bool trailing_newline,
            int marker_size,
            bool malformed = false,
            string? malformed_reason = null,
            bool valid_utf8 = true,
            bool has_mixed_line_endings = false
        ) {
            Object (
                line_ending: line_ending,
                trailing_newline: trailing_newline,
                marker_size: marker_size,
                malformed: malformed,
                malformed_reason: malformed_reason,
                valid_utf8: valid_utf8,
                has_mixed_line_endings: has_mixed_line_endings
            );
            this.segments = segments;
        }
    }

    /**
     * Parses git conflict markers (`merge`, `diff3`, `zdiff3`) into {@link ParsedConflictFile},
     * respecting exact marker size, CRLF vs LF, missing final newlines, and reporting
     * {@link GitError.PARSE} / malformed status cleanly.
     */
    public class ConflictRegionParser : GLib.Object {

        public static bool is_binary_bytes (GLib.Bytes? bytes) {
            if (bytes == null) {
                return false;
            }
            unowned uint8[] raw = bytes.get_data ();
            int limit = int.min (raw.length, 8192);
            for (int i = 0; i < limit; i++) {
                if (raw[i] == 0) {
                    return true;
                }
            }
            return false;
        }

        private enum State {
            NORMAL,
            OURS,
            BASE,
            INCOMING
        }

        public static ParsedConflictFile parse_bytes (GLib.Bytes bytes, int marker_size = 7) {
            int size = int.max (1, marker_size);
            unowned uint8[] raw = bytes.get_data ();
            bool is_valid_utf8 = (raw.length == 0) || ((string) raw).validate ((ssize_t) raw.length);
            GLib.Bytes? unused_raw = null;
            string text = PathUtil.decode_bytes (raw, out unused_raw);

            // Detect dominant line ending across common lines first (so a CRLF side inside a
            // conflict does not force CRLF on an otherwise LF file), plus mixed EOL status.
            int total_crlf = 0;
            int total_lf = 0;
            int common_crlf = 0;
            int common_lf = 0;
            bool trailing_nl = text.has_suffix ("\n") || text.has_suffix ("\r");

            var raw_lines = split_lines (text);
            var line_is_crlf = detect_line_endings (text);
            var segments = new Gee.ArrayList<ConflictSegment> ();
            var common = new Gee.ArrayList<string> ();
            var ours = new Gee.ArrayList<string> ();
            Gee.ArrayList<string>? base_l = null;
            var theirs = new Gee.ArrayList<string> ();
            string cur_label = "";
            string base_label = "";
            string inc_label = "";
            var state = State.NORMAL;

            for (int i = 0; i < raw_lines.size; i++) {
                string line = raw_lines.get (i);
                bool has_eol = i < line_is_crlf.length;
                bool crlf = has_eol ? line_is_crlf[i] : false;
                if (has_eol) {
                    if (crlf) total_crlf++; else total_lf++;
                }
                string lbl;
                if (match_marker (line, '<', size, out lbl)) {
                    if (state != State.NORMAL) {
                        string early_eol = choose_eol (total_crlf, total_lf, common_crlf, common_lf);
                        bool early_mixed = (total_crlf > 0 && total_lf > 0);
                        return make_malformed (text, early_eol, trailing_nl, size,
                            "Nested opening conflict marker at line %d".printf (i + 1),
                            is_valid_utf8, early_mixed);
                    }
                    if (common.size > 0) {
                        segments.add (new ConflictSegment.common (common));
                        common = new Gee.ArrayList<string> ();
                    }
                    ours = new Gee.ArrayList<string> ();
                    base_l = null;
                    theirs = new Gee.ArrayList<string> ();
                    cur_label = lbl;
                    base_label = "";
                    inc_label = "";
                    state = State.OURS;
                } else if (match_marker (line, '|', size, out lbl)) {
                    if (state != State.OURS) {
                        string early_eol = choose_eol (total_crlf, total_lf, common_crlf, common_lf);
                        bool early_mixed = (total_crlf > 0 && total_lf > 0);
                        return make_malformed (text, early_eol, trailing_nl, size,
                            "Unexpected base marker ||||||| at line %d".printf (i + 1),
                            is_valid_utf8, early_mixed);
                    }
                    base_l = new Gee.ArrayList<string> ();
                    base_label = lbl;
                    state = State.BASE;
                } else if (match_marker (line, '=', size, out lbl) && lbl == "") {
                    if (state != State.OURS && state != State.BASE) {
                        string early_eol = choose_eol (total_crlf, total_lf, common_crlf, common_lf);
                        bool early_mixed = (total_crlf > 0 && total_lf > 0);
                        return make_malformed (text, early_eol, trailing_nl, size,
                            "Unexpected separator ======= without <<<<<<< at line %d".printf (i + 1),
                            is_valid_utf8, early_mixed);
                    }
                    state = State.INCOMING;
                } else if (match_marker (line, '>', size, out lbl)) {
                    if (state != State.INCOMING) {
                        string early_eol = choose_eol (total_crlf, total_lf, common_crlf, common_lf);
                        bool early_mixed = (total_crlf > 0 && total_lf > 0);
                        return make_malformed (text, early_eol, trailing_nl, size,
                            "Unexpected closing marker >>>>>>> without ======= at line %d".printf (i + 1),
                            is_valid_utf8, early_mixed);
                    }
                    inc_label = lbl;
                    segments.add (new ConflictSegment.conflict (
                        ours, base_l, theirs, cur_label, base_label, inc_label
                    ));
                    state = State.NORMAL;
                } else {
                    switch (state) {
                        case State.NORMAL:
                            if (has_eol) {
                                if (crlf) common_crlf++; else common_lf++;
                            }
                            common.add (line);
                            break;
                        case State.OURS: ours.add (line); break;
                        case State.BASE: base_l.add (line); break;
                        case State.INCOMING: theirs.add (line); break;
                    }
                }
            }

            string eol = choose_eol (total_crlf, total_lf, common_crlf, common_lf);
            bool has_mixed = (total_crlf > 0 && total_lf > 0);
            if (state != State.NORMAL) {
                return make_malformed (text, eol, trailing_nl, size, "Unclosed conflict region at end of file",
                    is_valid_utf8, has_mixed);
            }
            if (common.size > 0) {
                segments.add (new ConflictSegment.common (common));
            }
            return new ParsedConflictFile (segments, eol, trailing_nl, size, false, null, is_valid_utf8, has_mixed);
        }

        private static string choose_eol (int total_crlf, int total_lf, int common_crlf, int common_lf) {
            if (common_crlf + common_lf > 0) {
                return common_crlf > common_lf ? "\r\n" : "\n";
            }
            return total_crlf > total_lf ? "\r\n" : "\n";
        }

        private static bool[] detect_line_endings (string text) {
            var flags = new Gee.ArrayList<bool> ();
            int len = text.length;
            for (int i = 0; i < len; i++) {
                if (text[i] == '\n') {
                    flags.add (i > 0 && text[i - 1] == '\r');
                }
            }
            var arr = new bool[flags.size];
            for (int i = 0; i < flags.size; i++) {
                arr[i] = flags.get (i);
            }
            return arr;
        }

        private static ParsedConflictFile make_malformed (
            string text,
            string eol,
            bool trailing_nl,
            int size,
            string reason,
            bool valid_utf8 = true,
            bool has_mixed = false
        ) {
            var segs = new Gee.ArrayList<ConflictSegment> ();
            var all_lines = split_lines (text);
            if (all_lines.size > 0) {
                segs.add (new ConflictSegment.common (all_lines));
            }
            return new ParsedConflictFile (segs, eol, trailing_nl, size, true, reason, valid_utf8, has_mixed);
        }

        private static bool match_marker (string line, char ch, int size, out string label) {
            label = "";
            if (line.length < size) {
                return false;
            }
            for (int i = 0; i < size; i++) {
                if (line[i] != ch) {
                    return false;
                }
            }
            if (line.length == size) {
                return true;
            }
            char next = (char) line[size];
            if (next != ' ' && next != '\t') {
                return false;
            }
            label = line.substring (size).strip ();
            return true;
        }

        /** Lines of a file's bytes (decoded, CR LF or LF stripped) as parse_bytes reads them. */
        public static Gee.ArrayList<string> lines_of_bytes (GLib.Bytes bytes) {
            unowned uint8[] raw = bytes.get_data ();
            GLib.Bytes? unused_raw = null;
            return split_lines (PathUtil.decode_bytes (raw, out unused_raw));
        }

        private static Gee.ArrayList<string> split_lines (string text) {
            var lines = new Gee.ArrayList<string> ();
            if (text == "") {
                return lines;
            }
            int start = 0;
            int len = text.length;
            for (int i = 0; i < len; i++) {
                if (text[i] == '\n') {
                    int end = (i > start && text[i - 1] == '\r') ? i - 1 : i;
                    lines.add (text.substring (start, end - start));
                    start = i + 1;
                }
            }
            if (start < len) {
                string rem = text.substring (start);
                if (rem.has_suffix ("\r")) {
                    rem = rem.substring (0, rem.length - 1);
                }
                lines.add (rem);
            }
            return lines;
        }
    }
}
