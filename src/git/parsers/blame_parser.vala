using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git blame --porcelain` output into BlameResult (hunks + source lines).
     */
    public class BlameParser : GLib.Object {

        private class CommitBuilder {
            public Oid oid;
            public string author_name = "";
            public string author_email = "";
            public string author_time = "0";
            public string author_tz = "+0000";
            public string committer_name = "";
            public string committer_email = "";
            public string committer_time = "0";
            public string committer_tz = "+0000";
            public string summary = "";
            public string? previous_path = null;
            public Oid? previous_oid = null;
            public bool boundary = false;
            public string filename = "";

            public CommitBuilder (Oid oid) {
                this.oid = oid;
            }

            public BlameCommit build () throws GitError {
                var a_when = ParserUtil.parse_unix_with_tz (author_time, author_tz, "blame author-time");
                var c_when = ParserUtil.parse_unix_with_tz (committer_time, committer_tz, "blame committer-time");
                return new BlameCommit (
                    oid,
                    new Signature (author_name, author_email, a_when),
                    new Signature (committer_name, committer_email, c_when),
                    summary,
                    previous_path,
                    previous_oid,
                    boundary
                );
            }
        }

        /** Parses raw `git blame --porcelain` output; all strings in the result are valid UTF-8. */
        public static BlameResult parse_bytes (GLib.Bytes output) throws GitError {
            bool partial;
            return parse_lines (ParserUtil.split_lines_bytes (output, out partial));
        }

        /** Parses porcelain text that is already valid UTF-8 (tests). */
        public static BlameResult parse (string output) throws GitError {
            return parse_lines (ParserUtil.split_lines_preserve_cr (output));
        }

        private static BlameResult parse_lines (string[] raw_lines) throws GitError {
            var hunks = new Gee.ArrayList<BlameHunk> ();
            var lines_out = new Gee.ArrayList<string> ();
            if (raw_lines.length == 0) {
                return new BlameResult (hunks, lines_out);
            }

            var commit_cache = new Gee.HashMap<string, BlameCommit> ();
            var filename_cache = new Gee.HashMap<string, string> ();

            int i = 0;
            while (i < raw_lines.length) {
                unowned string hdr = raw_lines[i++];
                if (hdr.length == 0) {
                    continue;
                }
                string[] hdr_parts = hdr.split (" ");
                if (hdr_parts.length != 3 && hdr_parts.length != 4) {
                    throw new GitError.PARSE ("Malformed blame porcelain header: '%s'", ParserUtil.valid_text (hdr));
                }
                Oid oid = ParserUtil.parse_oid_or_throw (hdr_parts[0], "blame header oid");
                int orig_line = ParserUtil.parse_int_or_throw (hdr_parts[1], "blame orig line");
                int final_line = ParserUtil.parse_int_or_throw (hdr_parts[2], "blame final line");
                int line_count = (hdr_parts.length == 4)
                    ? ParserUtil.parse_int_or_throw (hdr_parts[3], "blame line count")
                    : -1;

                BlameCommit? cached = commit_cache.get (oid.hex);
                CommitBuilder? builder = (cached == null) ? new CommitBuilder (oid) : null;
                string? hunk_filename = filename_cache.get (oid.hex);

                bool found_content = false;
                while (i < raw_lines.length) {
                    unowned string line = raw_lines[i++];
                    if (line.has_prefix ("\t")) {
                        lines_out.add (ParserUtil.valid_text (line.substring (1)));
                        found_content = true;
                        break;
                    }
                    if (line.has_prefix ("filename ")) {
                        string fn = PathUtil.unquote_c (line.substring ("filename ".length));
                        hunk_filename = fn;
                        filename_cache.set (oid.hex, fn);
                        if (builder != null) {
                            builder.filename = fn;
                        }
                    } else if (builder != null) {
                        parse_commit_meta_line (line, builder);
                    }
                }

                if (!found_content) {
                    throw new GitError.PARSE ("Unexpected EOF before source line in blame porcelain");
                }

                if (cached == null) {
                    cached = builder.build ();
                    commit_cache.set (oid.hex, cached);
                }
                if (line_count > 0) {
                    hunks.add (new BlameHunk (
                        cached,
                        hunk_filename ?? "",
                        orig_line,
                        final_line,
                        line_count
                    ));
                }
            }

            return new BlameResult (hunks, lines_out);
        }

        private static void parse_commit_meta_line (string line, CommitBuilder b) throws GitError {
            if (line.has_prefix ("author ")) {
                b.author_name = ParserUtil.valid_text (line.substring ("author ".length));
            } else if (line.has_prefix ("author-mail ")) {
                b.author_email = strip_angle_brackets (line.substring ("author-mail ".length));
            } else if (line.has_prefix ("author-time ")) {
                b.author_time = line.substring ("author-time ".length);
            } else if (line.has_prefix ("author-tz ")) {
                b.author_tz = line.substring ("author-tz ".length);
            } else if (line.has_prefix ("committer ")) {
                b.committer_name = ParserUtil.valid_text (line.substring ("committer ".length));
            } else if (line.has_prefix ("committer-mail ")) {
                b.committer_email = strip_angle_brackets (line.substring ("committer-mail ".length));
            } else if (line.has_prefix ("committer-time ")) {
                b.committer_time = line.substring ("committer-time ".length);
            } else if (line.has_prefix ("committer-tz ")) {
                b.committer_tz = line.substring ("committer-tz ".length);
            } else if (line.has_prefix ("summary ")) {
                b.summary = ParserUtil.valid_text (line.substring ("summary ".length));
            } else if (line == "boundary") {
                b.boundary = true;
            } else if (line.has_prefix ("previous ")) {
                string rest = line.substring ("previous ".length);
                int sp = rest.index_of_char (' ');
                if (sp <= 0) {
                    throw new GitError.PARSE ("Malformed blame 'previous' line: '%s'", line);
                }
                b.previous_oid = ParserUtil.parse_oid_or_throw (rest.substring (0, sp), "blame previous oid");
                b.previous_path = PathUtil.unquote_c (rest.substring (sp + 1));
            }
        }

        private static string strip_angle_brackets (string raw) {
            string s = ParserUtil.valid_text (raw);
            if (s.has_prefix ("<") && s.has_suffix (">") && s.length >= 2) {
                return s.substring (1, s.length - 2);
            }
            return s;
        }
    }
}
