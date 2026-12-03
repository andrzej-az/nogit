using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses unified diff output from `git diff` / `git diff-tree -p --root` into FileDiffs.
     */
    public class DiffParser : GLib.Object {

        private class FileDiffBuilder {
            public string? old_path = null;
            public string? new_path = null;
            public ChangeKind kind = ChangeKind.MODIFIED;
            public string? old_mode = null;
            public string? new_mode = null;
            public int similarity = -1;
            public bool binary = false;
            public bool truncated = false;
            public GLib.Bytes? old_path_bytes = null;
            public GLib.Bytes? new_path_bytes = null;
            public Gee.ArrayList<Hunk> hunks = new Gee.ArrayList<Hunk> ();

            public FileDiff build () {
                ChangeKind final_kind = kind;
                if (final_kind == ChangeKind.MODIFIED && old_mode != null && new_mode != null && old_mode != new_mode) {
                    if (old_mode == "120000" || new_mode == "120000") {
                        final_kind = ChangeKind.TYPE_CHANGED;
                    }
                }
                return new FileDiff (
                    old_path,
                    new_path,
                    final_kind,
                    old_mode,
                    new_mode,
                    similarity,
                    binary,
                    truncated,
                    hunks,
                    old_path_bytes,
                    new_path_bytes
                );
            }
        }

        private class HunkBuilder {
            public int old_start;
            public int old_count;
            public int new_start;
            public int new_count;
            public string header;
            public int cur_old;
            public int cur_new;
            public Gee.ArrayList<DiffLine> lines = new Gee.ArrayList<DiffLine> ();

            public HunkBuilder (int old_start, int old_count, int new_start, int new_count, string header) {
                this.old_start = old_start;
                this.old_count = old_count;
                this.new_start = new_start;
                this.new_count = new_count;
                this.header = header;
                this.cur_old = old_start;
                this.cur_new = new_start;
            }

            public Hunk build () {
                return new Hunk (old_start, old_count, new_start, new_count, header, lines);
            }
        }

        /**
         * Parses raw `git diff` output. Lines are split and parsed as bytes; every string in the
         * result is valid UTF-8, and non-UTF-8 paths / line contents keep their exact bytes in
         * `*_path_bytes` / `DiffLine.text_bytes`.
         *
         * `truncated`: the output was cut at the size limit. The incomplete last line is dropped
         * and the last FileDiff is marked `truncated`.
         */
        public static Gee.List<FileDiff> parse_bytes (GLib.Bytes diff_bytes, bool truncated = false) throws GitError {
            bool partial;
            string[] lines = ParserUtil.split_lines_bytes (diff_bytes, out partial);
            if (truncated && partial && lines.length > 0) {
                lines = lines[0:lines.length - 1];
            }
            return parse_lines (lines, truncated);
        }

        /** Parses diff text that is already valid UTF-8 (tests, fixtures). */
        public static Gee.List<FileDiff> parse (string diff_text, bool truncated = false) throws GitError {
            if (diff_text.length == 0) {
                return new Gee.ArrayList<FileDiff> ();
            }
            return parse_lines (ParserUtil.split_lines_preserve_cr (diff_text), truncated);
        }

        private static Gee.List<FileDiff> parse_lines (string[] lines, bool truncated) throws GitError {
            var files = new Gee.ArrayList<FileDiff> ();
            if (lines.length == 0) {
                return files;
            }
            FileDiffBuilder? cur_file = null;
            HunkBuilder? cur_hunk = null;
            bool in_binary_patch = false;

            foreach (unowned string line in lines) {
                if (line.has_prefix ("diff --git ")) {
                    finish_hunk (cur_file, ref cur_hunk);
                    finish_file (files, ref cur_file);
                    in_binary_patch = false;
                    cur_file = new FileDiffBuilder ();
                    parse_diff_git_header (line.substring ("diff --git ".length), cur_file);
                    continue;
                }

                if (cur_file == null) {
                    // Ignore leading blank line or commit hash line if diff-tree -p included one.
                    if (line.strip ().length == 0 || Oid.parse (line.strip ()) != null) {
                        continue;
                    }
                    throw new GitError.PARSE ("Unexpected line before 'diff --git': '%s'", ParserUtil.valid_text (line));
                }

                if (cur_hunk == null) {
                    if (in_binary_patch) {
                        continue;
                    }
                    if (line.has_prefix ("@@ ")) {
                        cur_hunk = parse_hunk_header (line);
                    } else {
                        parse_extended_header (line, cur_file, ref in_binary_patch);
                    }
                    continue;
                }

                // Inside a hunk
                if (line.has_prefix ("@@ ")) {
                    finish_hunk (cur_file, ref cur_hunk);
                    cur_hunk = parse_hunk_header (line);
                } else if (line.has_prefix (" ")) {
                    GLib.Bytes? tb;
                    string text = ParserUtil.decode_text (line.substring (1), out tb);
                    cur_hunk.lines.add (new DiffLine (
                        DiffLineKind.CONTEXT,
                        cur_hunk.cur_old++,
                        cur_hunk.cur_new++,
                        text,
                        tb
                    ));
                } else if (line.has_prefix ("+")) {
                    GLib.Bytes? tb;
                    string text = ParserUtil.decode_text (line.substring (1), out tb);
                    cur_hunk.lines.add (new DiffLine (
                        DiffLineKind.ADDED,
                        -1,
                        cur_hunk.cur_new++,
                        text,
                        tb
                    ));
                } else if (line.has_prefix ("-")) {
                    GLib.Bytes? tb;
                    string text = ParserUtil.decode_text (line.substring (1), out tb);
                    cur_hunk.lines.add (new DiffLine (
                        DiffLineKind.REMOVED,
                        cur_hunk.cur_old++,
                        -1,
                        text,
                        tb
                    ));
                } else if (line.has_prefix ("\\ ")) {
                    cur_hunk.lines.add (new DiffLine (
                        DiffLineKind.NO_NEWLINE_MARKER,
                        -1,
                        -1,
                        line
                    ));
                } else if (line == "") {
                    // Blank line between hunks or after diff if trailing newline
                    continue;
                } else {
                    throw new GitError.PARSE ("Unexpected line inside diff hunk: '%s'", ParserUtil.valid_text (line));
                }
            }

            finish_hunk (cur_file, ref cur_hunk);
            if (cur_file != null && truncated) {
                cur_file.truncated = true;
            }
            finish_file (files, ref cur_file);
            return files;
        }

        private static void finish_hunk (FileDiffBuilder? f, ref HunkBuilder? h) {
            if (f != null && h != null) {
                f.hunks.add (h.build ());
            }
            h = null;
        }

        private static void finish_file (Gee.ArrayList<FileDiff> files, ref FileDiffBuilder? f) {
            if (f != null) {
                files.add (f.build ());
            }
            f = null;
        }

        private static void parse_diff_git_header (string rest, FileDiffBuilder f) {
            string a_tok;
            string b_tok;
            if (!split_two_header_paths (rest, out a_tok, out b_tok)) {
                return;
            }
            GLib.Bytes? a_bytes;
            string a_path = decode_header_path (a_tok, "a/", out a_bytes);
            GLib.Bytes? b_bytes;
            string b_path = decode_header_path (b_tok, "b/", out b_bytes);
            f.old_path = a_path;
            f.new_path = b_path;
            f.old_path_bytes = a_bytes;
            f.new_path_bytes = b_bytes;
        }

        private static bool split_two_header_paths (string rest, out string a_tok, out string b_tok) {
            a_tok = "";
            b_tok = "";
            if (rest.has_prefix ("\"")) {
                int end_a = find_closing_quote (rest, 0);
                if (end_a < 0 || end_a + 2 >= rest.length || rest[end_a + 1] != ' ') {
                    return false;
                }
                a_tok = rest.substring (0, end_a + 1);
                b_tok = rest.substring (end_a + 2);
                return true;
            }
            // Unquoted: look for " b/" or " \"b/" boundary where left == right if symmetric.
            int pos = 0;
            int first_sep = -1;
            while (pos < rest.length) {
                int idx = rest.index_of (" b/", pos);
                int q_idx = rest.index_of (" \"b/", pos);
                int sep = -1;
                if (idx >= 0 && (q_idx < 0 || idx < q_idx)) {
                    sep = idx;
                } else if (q_idx >= 0) {
                    sep = q_idx;
                }
                if (sep < 0) {
                    break;
                }
                if (first_sep < 0) {
                    first_sep = sep;
                }
                string left = rest.substring (0, sep);
                string right = rest.substring (sep + 1);
                string left_bare = left.has_prefix ("a/") ? left.substring (2) : left;
                string right_bare = right.has_prefix ("b/") ? right.substring (2) : right;
                if (left_bare == right_bare) {
                    a_tok = left;
                    b_tok = right;
                    return true;
                }
                pos = sep + 1;
            }
            if (first_sep >= 0) {
                a_tok = rest.substring (0, first_sep);
                b_tok = rest.substring (first_sep + 1);
                return true;
            }
            return false;
        }

        private static int find_closing_quote (string s, int start_quote) {
            bool escaped = false;
            for (int i = start_quote + 1; i < s.length; i++) {
                if (escaped) {
                    escaped = false;
                    continue;
                }
                if (s[i] == '\\') {
                    escaped = true;
                } else if (s[i] == '"') {
                    return i;
                }
            }
            return -1;
        }

        private static string decode_header_path (string token, string prefix, out GLib.Bytes? raw_bytes) {
            string unquoted = PathUtil.unquote_c_to_path (token, out raw_bytes);
            if (unquoted.has_prefix (prefix)) {
                string stripped = unquoted.substring (prefix.length);
                if (raw_bytes != null) {
                    uint8[] raw = PathUtil.unquote_c_bytes (token);
                    if (raw.length >= prefix.length) {
                        raw_bytes = new GLib.Bytes (raw[prefix.length:raw.length]);
                    }
                }
                return stripped;
            }
            return unquoted;
        }

        private static void parse_extended_header (string line, FileDiffBuilder f, ref bool in_binary_patch) throws GitError {
            if (line.has_prefix ("old mode ")) {
                f.old_mode = line.substring ("old mode ".length);
            } else if (line.has_prefix ("new mode ")) {
                f.new_mode = line.substring ("new mode ".length);
            } else if (line.has_prefix ("deleted file mode ")) {
                f.old_mode = line.substring ("deleted file mode ".length);
                f.kind = ChangeKind.DELETED;
            } else if (line.has_prefix ("new file mode ")) {
                f.new_mode = line.substring ("new file mode ".length);
                f.kind = ChangeKind.ADDED;
            } else if (line.has_prefix ("similarity index ")) {
                string val = line.substring ("similarity index ".length);
                if (val.has_suffix ("%")) {
                    val = val.substring (0, val.length - 1);
                }
                f.similarity = ParserUtil.parse_int_or_throw (val, "diff similarity index");
            } else if (line.has_prefix ("rename from ")) {
                GLib.Bytes? b;
                f.old_path = PathUtil.unquote_c_to_path (line.substring ("rename from ".length), out b);
                f.old_path_bytes = b;
                f.kind = ChangeKind.RENAMED;
            } else if (line.has_prefix ("rename to ")) {
                GLib.Bytes? b;
                f.new_path = PathUtil.unquote_c_to_path (line.substring ("rename to ".length), out b);
                f.new_path_bytes = b;
                f.kind = ChangeKind.RENAMED;
            } else if (line.has_prefix ("copy from ")) {
                GLib.Bytes? b;
                f.old_path = PathUtil.unquote_c_to_path (line.substring ("copy from ".length), out b);
                f.old_path_bytes = b;
                f.kind = ChangeKind.COPIED;
            } else if (line.has_prefix ("copy to ")) {
                GLib.Bytes? b;
                f.new_path = PathUtil.unquote_c_to_path (line.substring ("copy to ".length), out b);
                f.new_path_bytes = b;
                f.kind = ChangeKind.COPIED;
            } else if (line.has_prefix ("index ")) {
                string rest = line.substring ("index ".length);
                int sp = rest.index_of_char (' ');
                if (sp > 0) {
                    string mode = rest.substring (sp + 1);
                    if (f.old_mode == null) {
                        f.old_mode = mode;
                    }
                    if (f.new_mode == null) {
                        f.new_mode = mode;
                    }
                }
            } else if (line.has_prefix ("Binary files ") && line.has_suffix (" differ")) {
                f.binary = true;
                if (line.has_prefix ("Binary files /dev/null ")) {
                    f.kind = ChangeKind.ADDED;
                    f.old_path = null;
                } else if (" and /dev/null differ" in line) {
                    f.kind = ChangeKind.DELETED;
                    f.new_path = null;
                }
            } else if (line == "GIT binary patch") {
                f.binary = true;
                in_binary_patch = true;
            } else if (line.has_prefix ("--- ")) {
                string p = line.substring ("--- ".length);
                if (p == "/dev/null") {
                    f.old_path = null;
                    f.old_path_bytes = null;
                    f.kind = ChangeKind.ADDED;
                } else {
                    GLib.Bytes? b;
                    f.old_path = decode_header_path (p, "a/", out b);
                    f.old_path_bytes = b;
                }
            } else if (line.has_prefix ("+++ ")) {
                string p = line.substring ("+++ ".length);
                if (p == "/dev/null") {
                    f.new_path = null;
                    f.new_path_bytes = null;
                    f.kind = ChangeKind.DELETED;
                } else {
                    GLib.Bytes? b;
                    f.new_path = decode_header_path (p, "b/", out b);
                    f.new_path_bytes = b;
                }
            } else if (line.has_prefix ("dissimilarity index ") || line.length == 0) {
                // ignored metadata / blank separator
            } else {
                throw new GitError.PARSE ("Unexpected diff header line: '%s'", ParserUtil.valid_text (line));
            }
        }

        private static HunkBuilder parse_hunk_header (string line) throws GitError {
            int close = line.index_of (" @@", 3);
            if (close < 0) {
                throw new GitError.PARSE ("Malformed hunk header (missing closing @@): '%s'", ParserUtil.valid_text (line));
            }
            string range_part = line.substring (3, close - 3);
            string after = line.substring (close + 3);
            string header = ParserUtil.valid_text (after.has_prefix (" ") ? after.substring (1) : after);

            string[] halves = range_part.split (" ");
            if (halves.length != 2 || !halves[0].has_prefix ("-") || !halves[1].has_prefix ("+")) {
                throw new GitError.PARSE ("Malformed hunk range '%s'", line);
            }
            int old_start;
            int old_count;
            parse_range (halves[0].substring (1), out old_start, out old_count);
            int new_start;
            int new_count;
            parse_range (halves[1].substring (1), out new_start, out new_count);

            return new HunkBuilder (old_start, old_count, new_start, new_count, header);
        }

        private static void parse_range (string token, out int start, out int count) throws GitError {
            int comma = token.index_of_char (',');
            if (comma < 0) {
                start = ParserUtil.parse_int_or_throw (token, "hunk line start");
                count = 1;
            } else {
                start = ParserUtil.parse_int_or_throw (token.substring (0, comma), "hunk line start");
                count = ParserUtil.parse_int_or_throw (token.substring (comma + 1), "hunk line count");
            }
        }
    }
}
