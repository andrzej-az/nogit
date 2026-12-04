using NoGit.Core;

namespace NoGit.Git {

    public enum PatchDirection {
        /** Worktree -> index (from a WORKTREE_VS_INDEX diff). */
        STAGE,
        /** Index -> HEAD reverse (from an INDEX_VS_HEAD diff, applied with --reverse). */
        UNSTAGE,
        /** Worktree -> index reverse (from a WORKTREE_VS_INDEX diff, applied with --reverse). */
        REVERT
    }

    /** Identifies a single line within a {@link FileDiff} by hunk index and line index. */
    public class LineRef : GLib.Object {
        public int hunk { get; construct; }
        public int line { get; construct; }

        public LineRef (int hunk, int line) {
            Object (hunk: hunk, line: line);
        }

        public static uint hash (LineRef? a) {
            if (a == null) {
                return 0;
            }
            return ((uint) a.hunk * 73856093u) ^ ((uint) a.line * 19349663u);
        }

        public static bool equal (LineRef? a, LineRef? b) {
            if (a == b) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return a.hunk == b.hunk && a.line == b.line;
        }

        public static Gee.HashSet<LineRef> new_set () {
            return new Gee.HashSet<LineRef> ((Gee.HashDataFunc<LineRef>) hash,
                                             (Gee.EqualDataFunc<LineRef>) equal);
        }
    }

    /**
     * Builds minimal unified patches for one {@link FileDiff} from a selection of hunk lines,
     * following `git add -p` rules and trimming context down to at most 3 lines per selected run.
     */
    public class PatchBuilder : GLib.Object {
        public const int CONTEXT_LINES = 3;

        private class TransformedLine : GLib.Object {
            public char op;
            public bool active;
            public DiffLine source;
            /* The source line is the last line of the old / new file and has no newline. */
            public bool src_old_no_nl = false;
            public bool src_new_no_nl = false;

            public TransformedLine (char op, bool active, DiffLine source) {
                this.op = op;
                this.active = active;
                this.source = source;
            }
        }

        private class EmittedHunk : GLib.Object {
            public int old_start;
            public int old_count;
            public int new_start;
            public int new_count;
            public string header;
            public Gee.ArrayList<TransformedLine> items = new Gee.ArrayList<TransformedLine> ();

            public EmittedHunk (int old_start, int old_count, int new_start, int new_count, string header) {
                this.old_start = old_start;
                this.old_count = old_count;
                this.new_start = new_start;
                this.new_count = new_count;
                this.header = header;
            }
        }

        /**
         * Build a unified patch (raw bytes) applying `selected` lines of `fd` in direction `dir`.
         * Refuses binary files, renames/copies with content changes, and submodules.
         */
        public static GLib.Bytes for_lines (
            FileDiff fd,
            Gee.Collection<LineRef> selected,
            PatchDirection dir
        ) throws GitError {
            if (fd.binary) {
                throw new GitError.FAILED ("Binary files can only be staged or discarded as a whole file.");
            }
            if (fd.old_mode == "160000" || fd.new_mode == "160000") {
                throw new GitError.FAILED ("Submodules can only be staged or discarded as a whole entry.");
            }
            if (fd.kind == ChangeKind.RENAMED || fd.kind == ChangeKind.COPIED) {
                throw new GitError.FAILED ("Renamed or copied files can only be staged or discarded as a whole file.");
            }

            var sel_keys = new Gee.HashSet<string> ();
            foreach (var lr in selected) {
                sel_keys.add ("%d:%d".printf (lr.hunk, lr.line));
            }
            if (sel_keys.size == 0) {
                throw new GitError.FAILED ("No changed lines selected.");
            }

            bool reverse = (dir == PatchDirection.UNSTAGE || dir == PatchDirection.REVERT);
            var emitted_hunks = new Gee.ArrayList<EmittedHunk> ();
            int cum_delta = 0;

            for (int hi = 0; hi < fd.hunks.size; hi++) {
                var hunk = fd.hunks.get (hi);
                var items = transform_hunk (hunk, hi, sel_keys, reverse);
                if (items.size == 0) {
                    continue;
                }
                var active_indices = new Gee.ArrayList<int> ();
                for (int i = 0; i < items.size; i++) {
                    if (items.get (i).active) {
                        active_indices.add (i);
                    }
                }
                if (active_indices.size == 0) {
                    continue;
                }

                int run_start = 0;
                while (run_start < active_indices.size) {
                    int run_end = run_start;
                    while (run_end + 1 < active_indices.size) {
                        int gap = active_indices.get (run_end + 1) - active_indices.get (run_end) - 1;
                        if (gap > CONTEXT_LINES * 2) {
                            break;
                        }
                        run_end++;
                    }
                    int first_act = active_indices.get (run_start);
                    int last_act = active_indices.get (run_end);
                    int win_start = int.max (0, first_act - CONTEXT_LINES);
                    int win_end = int.min (items.size - 1, last_act + CONTEXT_LINES);

                    var eh = build_emitted_hunk (items, win_start, win_end, hunk, reverse, ref cum_delta);
                    emitted_hunks.add (eh);
                    run_start = run_end + 1;
                }
            }

            if (emitted_hunks.size == 0) {
                throw new GitError.FAILED ("No changed lines selected.");
            }

            return serialize_patch (fd, emitted_hunks, dir);
        }

        private static Gee.ArrayList<TransformedLine> transform_hunk (
            Hunk hunk,
            int hunk_index,
            Gee.Set<string> sel_keys,
            bool reverse
        ) {
            var items = new Gee.ArrayList<TransformedLine> ();
            TransformedLine? last_emitted = null;
            for (int li = 0; li < hunk.lines.size; li++) {
                var dl = hunk.lines.get (li);
                if (dl.kind == DiffLineKind.NO_NEWLINE_MARKER) {
                    // The marker belongs to the side(s) of the line it follows.
                    if (last_emitted != null) {
                        var k = last_emitted.source.kind;
                        if (k == DiffLineKind.CONTEXT || k == DiffLineKind.REMOVED) {
                            last_emitted.src_old_no_nl = true;
                        }
                        if (k == DiffLineKind.CONTEXT || k == DiffLineKind.ADDED) {
                            last_emitted.src_new_no_nl = true;
                        }
                        last_emitted = null;
                    }
                    continue;
                }
                last_emitted = null;
                bool is_sel = sel_keys.contains ("%d:%d".printf (hunk_index, li));
                if (dl.kind == DiffLineKind.CONTEXT) {
                    last_emitted = new TransformedLine (' ', false, dl);
                    items.add (last_emitted);
                } else if (dl.kind == DiffLineKind.REMOVED) {
                    if (is_sel) {
                        last_emitted = new TransformedLine ('-', true, dl);
                        items.add (last_emitted);
                    } else if (!reverse) {
                        last_emitted = new TransformedLine (' ', false, dl);
                        items.add (last_emitted);
                    }
                    // Unselected '-' in reverse is dropped.
                } else if (dl.kind == DiffLineKind.ADDED) {
                    if (is_sel) {
                        last_emitted = new TransformedLine ('+', true, dl);
                        items.add (last_emitted);
                    } else if (reverse) {
                        last_emitted = new TransformedLine (' ', false, dl);
                        items.add (last_emitted);
                    }
                    // Unselected '+' in forward stage is dropped.
                }
            }
            return items;
        }

        private static EmittedHunk build_emitted_hunk (
            Gee.ArrayList<TransformedLine> items,
            int win_start,
            int win_end,
            Hunk orig_hunk,
            bool reverse,
            ref int cum_delta
        ) {
            int old_cnt = 0;
            int new_cnt = 0;
            int first_old = -1;
            int first_new = -1;
            for (int i = win_start; i <= win_end; i++) {
                var it = items.get (i);
                if (it.op == ' ' || it.op == '-') {
                    old_cnt++;
                    if (first_old < 0 && it.source.old_line > 0) {
                        first_old = it.source.old_line;
                    }
                }
                if (it.op == ' ' || it.op == '+') {
                    new_cnt++;
                    if (first_new < 0 && it.source.new_line > 0) {
                        first_new = it.source.new_line;
                    }
                }
            }

            int old_start;
            int new_start;
            if (!reverse) {
                if (first_old > 0) {
                    old_start = first_old;
                } else {
                    int prev_old = last_old_line_before (items, win_start);
                    old_start = (prev_old >= 0) ? prev_old : orig_hunk.old_start;
                    if (old_cnt > 0 && old_start == 0) {
                        old_start = 1;
                    }
                }
                if (old_cnt == 0) {
                    old_start = (win_start > 0) ? last_old_line_before (items, win_start) : orig_hunk.old_start;
                    if (old_start < 0) {
                        old_start = 0;
                    }
                }
                if (new_cnt == 0) {
                    new_start = (win_start == 0 && old_start == 1) ? 0 : (old_start + cum_delta - 1);
                    if (new_start < 0) {
                        new_start = 0;
                    }
                } else {
                    new_start = (old_start == 0 ? 1 : old_start) + cum_delta;
                    if (new_start < 1) {
                        new_start = 1;
                    }
                }
            } else {
                if (first_new > 0) {
                    new_start = first_new;
                } else {
                    int prev_new = last_new_line_before (items, win_start);
                    new_start = (prev_new >= 0) ? prev_new : orig_hunk.new_start;
                    if (new_cnt > 0 && new_start == 0) {
                        new_start = 1;
                    }
                }
                if (new_cnt == 0) {
                    new_start = (win_start > 0) ? last_new_line_before (items, win_start) : orig_hunk.new_start;
                    if (new_start < 0) {
                        new_start = 0;
                    }
                }
                if (old_cnt == 0) {
                    old_start = (win_start == 0 && new_start == 1) ? 0 : (new_start - cum_delta - 1);
                    if (old_start < 0) {
                        old_start = 0;
                    }
                } else {
                    old_start = (new_start == 0 ? 1 : new_start) - cum_delta;
                    if (old_start < 1) {
                        old_start = 1;
                    }
                }
            }

            cum_delta += (new_cnt - old_cnt);
            var eh = new EmittedHunk (old_start, old_cnt, new_start, new_cnt, win_start == 0 ? orig_hunk.header : "");
            for (int i = win_start; i <= win_end; i++) {
                eh.items.add (items.get (i));
            }
            return eh;
        }

        private static int last_old_line_before (Gee.ArrayList<TransformedLine> items, int pos) {
            for (int i = pos - 1; i >= 0; i--) {
                if (items.get (i).source.old_line > 0) {
                    return items.get (i).source.old_line;
                }
            }
            return -1;
        }

        private static int last_new_line_before (Gee.ArrayList<TransformedLine> items, int pos) {
            for (int i = pos - 1; i >= 0; i--) {
                if (items.get (i).source.new_line > 0) {
                    return items.get (i).source.new_line;
                }
            }
            return -1;
        }

        private static GLib.Bytes serialize_patch (
            FileDiff fd,
            Gee.ArrayList<EmittedHunk> hunks,
            PatchDirection dir
        ) {
            bool reverse = (dir == PatchDirection.UNSTAGE || dir == PatchDirection.REVERT);
            bool any_old = false;
            bool any_new = false;
            foreach (var h in hunks) {
                if (h.old_count > 0) {
                    any_old = true;
                }
                if (h.new_count > 0) {
                    any_new = true;
                }
            }

            // A partial stage of a deleted file leaves surviving lines (regular modify), and a
            // partial unstage/revert of an added file leaves surviving lines (regular modify).
            bool whole_add = fd.kind == ChangeKind.ADDED && !any_old;
            bool whole_del = fd.kind == ChangeKind.DELETED && !any_new;
            if (fd.kind == ChangeKind.ADDED && reverse && any_old) {
                whole_add = false;
            }
            if (fd.kind == ChangeKind.DELETED && !reverse && any_new) {
                whole_del = false;
            }

            string? path_a = fd.old_path ?? fd.new_path;
            GLib.Bytes? bytes_a = fd.old_path != null ? fd.old_path_bytes : fd.new_path_bytes;
            string? path_b = fd.new_path ?? fd.old_path;
            GLib.Bytes? bytes_b = fd.new_path != null ? fd.new_path_bytes : fd.old_path_bytes;

            var buf = new GLib.ByteArray ();
            append_str (buf, "diff --git ");
            append_bytes (buf, format_prefixed_path ("a/", path_a ?? "", bytes_a));
            append_str (buf, " ");
            append_bytes (buf, format_prefixed_path ("b/", path_b ?? "", bytes_b));
            append_str (buf, "\n");

            if (whole_add && fd.new_mode != null) {
                append_str (buf, "new file mode %s\n".printf (fd.new_mode));
            } else if (whole_del && fd.old_mode != null) {
                append_str (buf, "deleted file mode %s\n".printf (fd.old_mode));
            } else if (!whole_add && !whole_del && fd.old_mode != null && fd.new_mode != null && fd.old_mode != fd.new_mode) {
                append_str (buf, "old mode %s\nnew mode %s\n".printf (fd.old_mode, fd.new_mode));
            }

            append_str (buf, "--- ");
            if (whole_add) {
                append_str (buf, "/dev/null\n");
            } else {
                append_bytes (buf, format_prefixed_path ("a/", path_a ?? "", bytes_a));
                append_str (buf, "\n");
            }

            append_str (buf, "+++ ");
            if (whole_del) {
                append_str (buf, "/dev/null\n");
            } else {
                append_bytes (buf, format_prefixed_path ("b/", path_b ?? "", bytes_b));
                append_str (buf, "\n");
            }

            foreach (var h in hunks) {
                string hdr_suffix = (h.header != "") ? (" " + h.header) : "";
                append_str (buf, "@@ -%s +%s @@%s\n".printf (
                    format_range (h.old_start, h.old_count),
                    format_range (h.new_start, h.new_count),
                    hdr_suffix
                ));
                emit_hunk_lines (buf, h.items, reverse);
            }

            return GLib.ByteArray.free_to_bytes ((owned) buf);
        }

        /*
         * Writes the hunk lines with correct "\ No newline at end of file" markers. The patch has a
         * preimage (' ' and '-' lines) and a postimage (' ' and '+'). One side is a real file
         * (forward: the preimage is the index / work tree as it is; reverse: the postimage is the
         * current content); the other is built from the selection. Each side ends without a
         * newline exactly when its last line came from a file's newline-less last line. A context
         * line that ends one side without a newline but is followed by more lines on the other
         * side is written as '-' and '+' so each side gets its own ending (otherwise git apply
         * would glue the next line onto it).
         */
        private static void emit_hunk_lines (GLib.ByteArray buf, Gee.List<TransformedLine> items, bool reverse) {
            int last_pre = -1;
            int last_post = -1;
            for (int i = 0; i < items.size; i++) {
                char op = items.get (i).op;
                if (op == ' ' || op == '-') {
                    last_pre = i;
                }
                if (op == ' ' || op == '+') {
                    last_post = i;
                }
            }
            for (int i = 0; i < items.size; i++) {
                var it = items.get (i);
                bool pre_marker = i == last_pre && side_lacks_newline (it, true, reverse);
                bool post_marker = i == last_post && side_lacks_newline (it, false, reverse);
                if (it.op == ' ') {
                    bool pre_nl_less = side_lacks_newline (it, true, reverse);
                    bool post_nl_less = side_lacks_newline (it, false, reverse);
                    // Split when the line's ending differs between the sides it appears on.
                    bool split = (pre_nl_less && i != last_pre) || (post_nl_less && i != last_post)
                        || pre_marker != post_marker;
                    if (!split) {
                        emit_line (buf, ' ', it, pre_marker);
                    } else {
                        emit_line (buf, '-', it, pre_marker);
                        emit_line (buf, '+', it, post_marker);
                    }
                } else if (it.op == '-') {
                    emit_line (buf, '-', it, pre_marker);
                } else {
                    emit_line (buf, '+', it, post_marker);
                }
            }
        }

        /*
         * Whether `it`, as a line of the preimage (`pre`) or postimage, came from a file's last
         * line without a newline. Forward: preimage lines are old-file lines; postimage lines are
         * old-file lines (' ') or new-file lines ('+'). Reverse: postimage lines are new-file lines;
         * preimage lines are new-file lines (' ') or old-file lines ('-').
         */
        private static bool side_lacks_newline (TransformedLine it, bool pre, bool reverse) {
            if (!reverse) {
                if (pre || it.op == ' ') {
                    return it.op == ' ' && it.source.kind == DiffLineKind.ADDED ? it.src_new_no_nl : it.src_old_no_nl;
                }
                return it.src_new_no_nl;
            }
            if (!pre || it.op == ' ') {
                return it.op == ' ' && it.source.kind == DiffLineKind.REMOVED ? it.src_old_no_nl : it.src_new_no_nl;
            }
            return it.src_old_no_nl;
        }

        private static void emit_line (GLib.ByteArray buf, char op, TransformedLine it, bool no_newline_marker) {
            buf.append ({ (uint8) op });
            if (it.source.text_bytes != null) {
                buf.append (it.source.text_bytes.get_data ());
            } else {
                append_str (buf, it.source.text);
            }
            buf.append ({ (uint8) '\n' });
            if (no_newline_marker) {
                append_str (buf, "\\ No newline at end of file\n");
            }
        }

        private static string format_range (int start, int count) {
            return (count == 1) ? "%d".printf (start) : "%d,%d".printf (start, count);
        }

        private static void append_str (GLib.ByteArray buf, string s) {
            if (s.length > 0) {
                buf.append (s.data);
            }
        }

        private static void append_bytes (GLib.ByteArray buf, uint8[] data) {
            if (data.length > 0) {
                buf.append (data);
            }
        }

        /* Formats `<prefix><path>`, C-quoting if the raw path has control bytes, quotes, backslashes, or non-ASCII bytes. */
        private static uint8[] format_prefixed_path (string prefix, string path, GLib.Bytes? raw_bytes) {
            unowned uint8[] raw = (raw_bytes != null) ? raw_bytes.get_data () : path.data;
            bool needs_quote = (raw_bytes != null);
            for (int i = 0; !needs_quote && i < raw.length; i++) {
                uint8 b = raw[i];
                if (b < 0x20 || b == '"' || b == '\\' || b >= 0x7f) {
                    needs_quote = true;
                }
            }
            var out_buf = new GLib.ByteArray ();
            if (!needs_quote) {
                append_str (out_buf, prefix);
                append_bytes (out_buf, raw);
                return out_buf.data;
            }
            append_str (out_buf, "\"");
            append_str (out_buf, prefix);
            for (int i = 0; i < raw.length; i++) {
                uint8 b = raw[i];
                switch (b) {
                    case 0x07: append_str (out_buf, "\\a"); break;
                    case 0x08: append_str (out_buf, "\\b"); break;
                    case 0x0c: append_str (out_buf, "\\f"); break;
                    case '\n': append_str (out_buf, "\\n"); break;
                    case '\r': append_str (out_buf, "\\r"); break;
                    case '\t': append_str (out_buf, "\\t"); break;
                    case 0x0b: append_str (out_buf, "\\v"); break;
                    case '\\': append_str (out_buf, "\\\\"); break;
                    case '"':  append_str (out_buf, "\\\""); break;
                    default:
                        if (b < 0x20 || b >= 0x7f) {
                            append_str (out_buf, "\\%03o".printf (b));
                        } else {
                            out_buf.append ({ b });
                        }
                        break;
                }
            }
            append_str (out_buf, "\"");
            return out_buf.data;
        }
    }
}
