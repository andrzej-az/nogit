using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    public enum DiffRowKind { CONTEXT, MODIFIED, ADDED, REMOVED }

    /**
     * One aligned row of a side-by-side diff. A side without a line (the other side added or
     * removed lines) has number -1 and null text.
     */
    public class DiffRow : GLib.Object {
        public DiffRowKind kind;
        public int left_no;
        public string? left_text;
        public int right_no;
        public string? right_text;

        public DiffRow (DiffRowKind kind, int left_no, string? left_text, int right_no, string? right_text) {
            this.kind = kind;
            this.left_no = left_no;
            this.left_text = left_text;
            this.right_no = right_no;
            this.right_text = right_text;
        }
    }

    /** A run of consecutive changed rows (one ribbon, one stop for previous / next change). */
    public class DiffBlock : GLib.Object {
        public int first_row;
        public int last_row;
        public DiffRowKind kind;

        public DiffBlock (int first_row, int last_row, DiffRowKind kind) {
            this.first_row = first_row;
            this.last_row = last_row;
            this.kind = kind;
        }
    }

    /** Aligned side-by-side rows from diff hunks or whole texts, and change blocks over rows. */
    public class DiffAlign : GLib.Object {

        /* Pairs each run of removed lines with the run of added lines that follows it. */
        public static void align_hunk (Hunk hunk, Gee.List<DiffRow> out_rows, GLib.StringBuilder text) {
            var removed = new Gee.ArrayList<DiffLine> ();
            var added = new Gee.ArrayList<DiffLine> ();
            foreach (var line in hunk.lines) {
                switch (line.kind) {
                    case DiffLineKind.REMOVED:
                        if (added.size > 0) {
                            flush_run (removed, added, out_rows);
                        }
                        removed.add (line);
                        text.append ("-").append (line.text).append_c ('\n');
                        break;
                    case DiffLineKind.ADDED:
                        added.add (line);
                        text.append ("+").append (line.text).append_c ('\n');
                        break;
                    case DiffLineKind.CONTEXT:
                        flush_run (removed, added, out_rows);
                        out_rows.add (new DiffRow (DiffRowKind.CONTEXT, line.old_line, line.text, line.new_line, line.text));
                        text.append (" ").append (line.text).append_c ('\n');
                        break;
                    default:
                        break;   // "\ No newline at end of file"
                }
            }
            flush_run (removed, added, out_rows);
        }

        private static void flush_run (Gee.List<DiffLine> removed, Gee.List<DiffLine> added, Gee.List<DiffRow> out_rows) {
            int pairs = int.min (removed.size, added.size);
            for (int i = 0; i < pairs; i++) {
                var r = removed.get (i);
                var a = added.get (i);
                out_rows.add (new DiffRow (DiffRowKind.MODIFIED, r.old_line, r.text, a.new_line, a.text));
            }
            for (int i = pairs; i < removed.size; i++) {
                var r = removed.get (i);
                out_rows.add (new DiffRow (DiffRowKind.REMOVED, r.old_line, r.text, -1, null));
            }
            for (int i = pairs; i < added.size; i++) {
                var a = added.get (i);
                out_rows.add (new DiffRow (DiffRowKind.ADDED, -1, null, a.new_line, a.text));
            }
            removed.clear ();
            added.clear ();
        }

        public static Gee.List<DiffBlock> compute_blocks (Gee.List<DiffRow> list) {
            var result = new Gee.ArrayList<DiffBlock> ();
            int start = -1;
            DiffRowKind kind = DiffRowKind.CONTEXT;
            for (int i = 0; i <= list.size; i++) {
                bool changed = i < list.size && list.get (i).kind != DiffRowKind.CONTEXT;
                if (changed && start < 0) {
                    start = i;
                    kind = list.get (i).kind;
                } else if (changed && list.get (i).kind != kind) {
                    kind = DiffRowKind.MODIFIED;   // mixed run
                }
                if (!changed && start >= 0) {
                    result.add (new DiffBlock (start, i - 1, kind));
                    start = -1;
                }
            }
            return result;
        }

        /** Rows of a whole file diff (all hunks); the unified text goes to `text` when given. */
        public static Gee.List<DiffRow> rows_of (FileDiff fd, GLib.StringBuilder? text = null) {
            var rows = new Gee.ArrayList<DiffRow> ();
            var scratch = new GLib.StringBuilder ();
            unowned GLib.StringBuilder sink = text ?? scratch;
            foreach (var hunk in fd.hunks) {
                sink.append ("@@ -%d,%d +%d,%d @@ %s\n".printf (hunk.old_start, hunk.old_count,
                                                             hunk.new_start, hunk.new_count, hunk.header));
                align_hunk (hunk, rows, sink);
            }
            return rows;
        }

        /** Every line of `content` as an unchanged row (both sides equal). */
        public static Gee.List<DiffRow> context_rows (string content) {
            var rows = new Gee.ArrayList<DiffRow> ();
            string[] lines = content.split ("\n");
            int count = content.has_suffix ("\n") ? lines.length - 1 : lines.length;
            for (int i = 0; i < count; i++) {
                rows.add (new DiffRow (DiffRowKind.CONTEXT, i + 1, lines[i], i + 1, lines[i]));
            }
            return rows;
        }

        /** Text of a blob: null when binary (a NUL in the first 8000 bytes, git's heuristic). */
        public static string? text_of (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            for (int b = 0; b < int.min (data.length, 8000); b++) {
                if (data[b] == 0) {
                    return null;
                }
            }
            return ((string) data).make_valid ((ssize_t) data.length);
        }
    }

    /**
     * Diff of one file of a commit against its first parent, as aligned side-by-side rows (the
     * whole file, so the view can show it in full) and as unified text. Removed lines followed by
     * added lines are paired into "modified" rows; the rest stay one-sided.
     */
    public class ChangesPanelViewModel : RepositoryViewModel {
        /** Context large enough to get the whole file in one hunk. */
        public const int FULL_CONTEXT = 1000000;

        public SettingsService settings { get; construct; }

        public bool has_file { get; private set; default = false; }
        /** "path (Modified)". */
        public string title { get; private set; default = ""; }
        /** Shown instead of rows: "Binary file", "No changes", ... (null when rows are shown). */
        public string? notice { get; private set; }
        public bool truncated { get; private set; default = false; }
        public bool unified { get; set; default = false; }
        public bool ignore_whitespace { get; set; default = false; }
        public int current_block { get; private set; default = -1; }

        public Gee.List<DiffRow> rows { get; private set; }
        public Gee.List<DiffBlock> blocks { get; private set; }
        public string unified_text { get; private set; default = ""; }
        /** Path of the shown file (for syntax highlighting), "" when none. */
        public string file_path { get; private set; default = ""; }
        /** Changed lines of the shown diff: "+3 ~3 -1" (zero counts left out), "" when none. */
        public string stats_text { get; private set; default = ""; }

        /** Rows, blocks and unified text were replaced. */
        public signal void diff_changed ();
        /** The view should bring `row` into view (previous / next change). */
        public signal void scroll_to_row (int row);

        private enum Source { NONE, COMMIT, WORKING, TARGET }

        private Source source = Source.NONE;
        private Oid? commit_oid = null;
        private FileRow? file = null;
        private WorkingFileRow? working = null;
        private FileTarget? target = null;
        private GLib.Cancellable? load_cancel = null;

        public ChangesPanelViewModel (RepositorySession session, SettingsService settings) {
            Object (session: session, settings: settings);
        }

        construct {
            rows = new Gee.ArrayList<DiffRow> ();
            blocks = new Gee.ArrayList<DiffBlock> ();
            ignore_whitespace = settings.diff_whitespace != DiffWhitespace.NONE;
            notify["ignore-whitespace"].connect (on_ignore_whitespace_changed);
            add_command ("next_change").activate.connect (on_next);
            add_command ("prev_change").activate.connect (on_prev);
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            base.dispose_vm ();
        }

        /** A file of a commit, against the commit's first parent. */
        public void show_file (Oid? commit, FileRow? row) {
            source = (commit != null && row != null) ? Source.COMMIT : Source.NONE;
            commit_oid = commit;
            file = row;
            working = null;
            target = null;
            reload.begin ();
        }

        /**
         * A working-tree file: unstaged → index vs. working tree, staged → HEAD vs. index,
         * untracked → its whole content as added, conflicted → its working content (with the
         * conflict markers) and a notice to resolve it.
         */
        public void show_working_file (WorkingFileRow? row) {
            source = row != null ? Source.WORKING : Source.NONE;
            working = row;
            commit_oid = null;
            file = null;
            target = null;
            reload.begin ();
        }

        /**
         * Compare editor: a commit's file against the commit's first parent, or a working-tree
         * file against HEAD (an untracked file as all added).
         */
        public void show_target (FileTarget? t) {
            source = t != null ? Source.TARGET : Source.NONE;
            target = t;
            working = null;
            commit_oid = null;
            file = null;
            reload.begin ();
        }

        public void next_change () {
            if (blocks.size == 0) {
                return;
            }
            current_block = (current_block + 1).clamp (0, blocks.size - 1);
            scroll_to_row (blocks.get (current_block).first_row);
        }

        public void prev_change () {
            if (blocks.size == 0) {
                return;
            }
            current_block = (current_block <= 0) ? 0 : current_block - 1;
            scroll_to_row (blocks.get (current_block).first_row);
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (source == Source.NONE) {
                has_file = false;
                file_path = "";
                title = "";
                notice = null;
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            has_file = true;
            var spec = new DiffSpec ();
            string path;
            string? old_path;
            if (source == Source.COMMIT) {
                path = file.path;
                old_path = file.change.old_path;
                title = "%s (%s)".printf (file.path, file.state_text);
                spec.kind = DiffKind.COMMIT;
                spec.oid_a = commit_oid;
            } else if (source == Source.TARGET) {
                path = target.path;
                old_path = target.old_path;
                title = path;
                if (target.commit != null) {
                    spec.kind = DiffKind.COMMIT;
                    spec.oid_a = target.commit;
                } else if (target.untracked) {
                    yield show_whole_file (path, false, cancel);
                    return;
                } else {
                    spec.kind = DiffKind.WORKTREE_VS_HEAD;
                }
            } else {
                path = working.path;
                old_path = working.old_path;
                if (working.is_untracked || (working.is_conflict && !working.staged)) {
                    title = working.is_conflict ? "Conflict — %s".printf (path) : "Untracked — %s".printf (path);
                    yield show_whole_file (path, working.is_conflict, cancel);
                    return;
                }
                title = working.staged ? "HEAD vs. Index — %s".printf (path) : "Index vs. Working Tree — %s".printf (path);
                spec.kind = working.staged ? DiffKind.INDEX_VS_HEAD : DiffKind.WORKTREE_VS_INDEX;
            }
            file_path = path;
            spec.paths.add (path);
            if (old_path != null && old_path != path) {
                spec.paths.add (old_path);
            }
            spec.context_lines = FULL_CONTEXT;
            spec.whitespace = ignore_whitespace ? DiffWhitespace.IGNORE_ALL : DiffWhitespace.NONE;
            spec.max_bytes = (uint64) settings.max_diff_bytes;
            busy = true;
            try {
                var diffs = yield session.backend.diff (session.info, spec, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                apply (diffs);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                    notice = e.message;
                    replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
        }


        /* Untracked or conflicted file: its working content, all added / as context. */
        private async void show_whole_file (string path, bool conflict, GLib.Cancellable cancel) {
            file_path = path;
            busy = true;
            try {
                var bytes = yield session.backend.read_blob (session.info, new BlobSpec (BlobKind.WORKTREE, path), cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                unowned uint8[] data = bytes.get_data ();
                bool binary = false;
                for (int b = 0; b < int.min (data.length, 8000); b++) {   // git's heuristic: a NUL early on
                    if (data[b] == 0) {
                        binary = true;
                        break;
                    }
                }
                if (binary) {
                    notice = "Binary file";
                    replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                } else {
                    string text = ((string) data).make_valid ((ssize_t) data.length);
                    string[] lines = text.split ("\n");
                    int count = (text.has_suffix ("\n")) ? lines.length - 1 : lines.length;
                    var new_rows = new Gee.ArrayList<DiffRow> ();
                    var unified = new GLib.StringBuilder ();
                    for (int i = 0; i < count; i++) {
                        new_rows.add (conflict
                            ? new DiffRow (DiffRowKind.CONTEXT, i + 1, lines[i], i + 1, lines[i])
                            : new DiffRow (DiffRowKind.ADDED, -1, null, i + 1, lines[i]));
                        unified.append (conflict ? " " : "+").append (lines[i]).append_c ('\n');
                    }
                    notice = null;
                    replace_rows (new_rows, DiffAlign.compute_blocks (new_rows), unified.str);
                }
                error_message = conflict ? "Conflicted: resolve the markers, then stage the file" : null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    notice = e.message;
                    replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
        }

        private void apply (Gee.List<FileDiff> diffs) {
            FileDiff? fd = null;
            foreach (var d in diffs) {
                if (d.new_path == file_path || d.old_path == file_path) {
                    fd = d;
                    break;
                }
            }
            if (fd == null && diffs.size > 0) {
                fd = diffs.get (0);
            }
            truncated = fd != null && fd.truncated;
            if (fd == null || (fd.hunks.size == 0 && !fd.binary)) {
                notice = ignore_whitespace ? "No changes (whitespace ignored)" : "No content changes";
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            if (fd.binary) {
                notice = "Binary file";
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            notice = null;
            var new_rows = new Gee.ArrayList<DiffRow> ();
            var text = new GLib.StringBuilder ();
            foreach (var hunk in fd.hunks) {
                text.append ("@@ -%d,%d +%d,%d @@ %s\n".printf (hunk.old_start, hunk.old_count,
                                                             hunk.new_start, hunk.new_count, hunk.header));
                DiffAlign.align_hunk (hunk, new_rows, text);
            }
            replace_rows (new_rows, DiffAlign.compute_blocks (new_rows), text.str);
        }

        private void replace_rows (Gee.List<DiffRow> new_rows, Gee.List<DiffBlock> new_blocks, string text) {
            rows = new_rows;
            blocks = new_blocks;
            unified_text = text;
            current_block = -1;
            stats_text = stats_of (new_rows);
            diff_changed ();
        }

        private static string stats_of (Gee.List<DiffRow> list) {
            int added = 0;
            int modified = 0;
            int removed = 0;
            foreach (var r in list) {
                switch (r.kind) {
                    case DiffRowKind.ADDED: added++; break;
                    case DiffRowKind.MODIFIED: modified++; break;
                    case DiffRowKind.REMOVED: removed++; break;
                    default: break;
                }
            }
            string[] parts = {};
            if (added > 0) {
                parts += "+%d".printf (added);
            }
            if (modified > 0) {
                parts += "~%d".printf (modified);
            }
            if (removed > 0) {
                parts += "-%d".printf (removed);
            }
            return string.joinv (" ", parts);
        }

        private void on_ignore_whitespace_changed () {
            settings.diff_whitespace = ignore_whitespace ? DiffWhitespace.IGNORE_ALL : DiffWhitespace.NONE;
            reload.begin ();
        }

        private void on_next () {
            next_change ();
        }

        private void on_prev () {
            prev_change ();
        }
    }
}
