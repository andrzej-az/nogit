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
        public Gee.List<LineRef> refs;

        public DiffRow (
            DiffRowKind kind,
            int left_no,
            string? left_text,
            int right_no,
            string? right_text,
            Gee.List<LineRef>? line_refs = null
        ) {
            this.kind = kind;
            this.left_no = left_no;
            this.left_text = left_text;
            this.right_no = right_no;
            this.right_text = right_text;
            var list = new Gee.ArrayList<LineRef> ();
            if (line_refs != null) {
                list.add_all (line_refs);
            }
            this.refs = list.read_only_view;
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

        private class IndexedLine : GLib.Object {
            public DiffLine line;
            public int index;

            public IndexedLine (DiffLine line, int index) {
                this.line = line;
                this.index = index;
            }
        }

        /* Pairs each run of removed lines with the run of added lines that follows it. */
        public static void align_hunk (
            Hunk hunk,
            Gee.List<DiffRow> out_rows,
            GLib.StringBuilder text,
            int hunk_index = 0,
            Gee.List<LineRef?>? unified_refs = null
        ) {
            var removed = new Gee.ArrayList<IndexedLine> ();
            var added = new Gee.ArrayList<IndexedLine> ();
            for (int li = 0; li < hunk.lines.size; li++) {
                var line = hunk.lines.get (li);
                switch (line.kind) {
                    case DiffLineKind.REMOVED:
                        if (added.size > 0) {
                            flush_run (removed, added, out_rows, hunk_index);
                        }
                        removed.add (new IndexedLine (line, li));
                        text.append ("-").append (line.text).append_c ('\n');
                        if (unified_refs != null) {
                            unified_refs.add (new LineRef (hunk_index, li));
                        }
                        break;
                    case DiffLineKind.ADDED:
                        added.add (new IndexedLine (line, li));
                        text.append ("+").append (line.text).append_c ('\n');
                        if (unified_refs != null) {
                            unified_refs.add (new LineRef (hunk_index, li));
                        }
                        break;
                    case DiffLineKind.CONTEXT:
                        flush_run (removed, added, out_rows, hunk_index);
                        var refs = new Gee.ArrayList<LineRef> ();
                        refs.add (new LineRef (hunk_index, li));
                        out_rows.add (new DiffRow (DiffRowKind.CONTEXT, line.old_line, line.text, line.new_line, line.text, refs));
                        text.append (" ").append (line.text).append_c ('\n');
                        if (unified_refs != null) {
                            unified_refs.add (new LineRef (hunk_index, li));
                        }
                        break;
                    default:
                        break;   // "\ No newline at end of file"
                }
            }
            flush_run (removed, added, out_rows, hunk_index);
        }

        private static void flush_run (
            Gee.List<IndexedLine> removed,
            Gee.List<IndexedLine> added,
            Gee.List<DiffRow> out_rows,
            int hunk_index
        ) {
            int pairs = int.min (removed.size, added.size);
            for (int i = 0; i < pairs; i++) {
                var r = removed.get (i);
                var a = added.get (i);
                var refs = new Gee.ArrayList<LineRef> ();
                refs.add (new LineRef (hunk_index, r.index));
                refs.add (new LineRef (hunk_index, a.index));
                out_rows.add (new DiffRow (DiffRowKind.MODIFIED, r.line.old_line, r.line.text, a.line.new_line, a.line.text, refs));
            }
            for (int i = pairs; i < removed.size; i++) {
                var r = removed.get (i);
                var refs = new Gee.ArrayList<LineRef> ();
                refs.add (new LineRef (hunk_index, r.index));
                out_rows.add (new DiffRow (DiffRowKind.REMOVED, r.line.old_line, r.line.text, -1, null, refs));
            }
            for (int i = pairs; i < added.size; i++) {
                var a = added.get (i);
                var refs = new Gee.ArrayList<LineRef> ();
                refs.add (new LineRef (hunk_index, a.index));
                out_rows.add (new DiffRow (DiffRowKind.ADDED, -1, null, a.line.new_line, a.line.text, refs));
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
            for (int hi = 0; hi < fd.hunks.size; hi++) {
                var hunk = fd.hunks.get (hi);
                sink.append ("@@ -%d,%d +%d,%d @@ %s\n".printf (hunk.old_start, hunk.old_count,
                                                             hunk.new_start, hunk.new_count, hunk.header));
                align_hunk (hunk, rows, sink, hi);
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

    public enum PatchSource {
        NONE,
        UNSTAGED,
        STAGED
    }

    public class PatchPrepResult : GLib.Object {
        public GLib.Bytes? patch { get; construct; default = null; }
        public string? refused_title { get; construct; default = null; }
        public string? refused_message { get; construct; default = null; }
        public bool needs_reload { get; construct; default = false; }

        public PatchPrepResult.ok (GLib.Bytes patch) {
            Object (patch: patch);
        }

        public PatchPrepResult.refuse (string title, string message, bool needs_reload = false) {
            Object (refused_title: title, refused_message: message, needs_reload: needs_reload);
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
        public PatchSource patch_source { get; private set; default = PatchSource.NONE; }
        public bool can_stage_hunk { get; private set; default = false; }
        public bool can_unstage_hunk { get; private set; default = false; }
        public bool can_revert_hunk { get; private set; default = false; }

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
        /** Hunk/line command was refused before running (binary/rename/submodule/empty selection). */
        public signal void refused (string title, string message);

        private enum Source { NONE, COMMIT, WORKING, TARGET }

        private Source source = Source.NONE;
        private Oid? commit_oid = null;
        private FileRow? file = null;
        private WorkingFileRow? working = null;
        private FileTarget? target = null;
        private GLib.Cancellable? load_cancel = null;
        private FileDiff? current_diff = null;
        private uint reload_count = 0;
        private Gee.List<LineRef?> unified_line_refs = new Gee.ArrayList<LineRef?> ();
        private RepositoryOperations? ops = null;

        public ChangesPanelViewModel (RepositorySession session, SettingsService settings) {
            Object (session: session, settings: settings);
        }

        construct {
            rows = new Gee.ArrayList<DiffRow> ();
            blocks = new Gee.ArrayList<DiffBlock> ();
            ignore_whitespace = settings.diff_whitespace != DiffWhitespace.NONE;
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
            }
            notify["ignore-whitespace"].connect (on_ignore_whitespace_changed);
            add_command ("next_change").activate.connect (on_next);
            add_command ("prev_change").activate.connect (on_prev);
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        private void on_ops_busy_changed () {
            update_patch_flags ();
        }

        protected override void on_status_changed () {
            if (source != Source.WORKING || working == null || session.status == null) {
                return;
            }
            foreach (var e in session.status.entries) {
                bool matches = (e.path == working.path);
                if (!matches) {
                    continue;
                }
                if (working.staged && e.staged && e.conflict == ConflictKind.NONE) {
                    working = new WorkingFileRow (e, true);
                    reload.begin ();
                    return;
                }
                if (!working.staged && (e.unstaged || e.conflict != ConflictKind.NONE)) {
                    working = new WorkingFileRow (e, false);
                    reload.begin ();
                    return;
                }
            }
            // The entry was completely staged/unstaged/discarded; clear stale hunks.
            current_diff = null;
            notice = "No content changes";
            unified_line_refs = new Gee.ArrayList<LineRef?> ();
            replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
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
            reload_count++;
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (source == Source.NONE) {
                has_file = false;
                file_path = "";
                title = "";
                notice = null;
                current_diff = null;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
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
                    current_diff = null;
                    unified_line_refs = new Gee.ArrayList<LineRef?> ();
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
                    current_diff = null;
                    unified_line_refs = new Gee.ArrayList<LineRef?> ();
                    notice = null;
                    replace_rows (new_rows, DiffAlign.compute_blocks (new_rows), unified.str);
                }
                error_message = conflict ? "Conflicted: resolve the markers, then stage the file" : null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    current_diff = null;
                    unified_line_refs = new Gee.ArrayList<LineRef?> ();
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
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                notice = ignore_whitespace ? "No changes (whitespace ignored)" : "No content changes";
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            if (fd.binary) {
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                notice = "Binary file";
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            current_diff = fd;
            notice = null;
            var new_rows = new Gee.ArrayList<DiffRow> ();
            var urefs = new Gee.ArrayList<LineRef?> ();
            var text = new GLib.StringBuilder ();
            for (int hi = 0; hi < fd.hunks.size; hi++) {
                var hunk = fd.hunks.get (hi);
                text.append ("@@ -%d,%d +%d,%d @@ %s\n".printf (hunk.old_start, hunk.old_count,
                                                             hunk.new_start, hunk.new_count, hunk.header));
                urefs.add (null);
                DiffAlign.align_hunk (hunk, new_rows, text, hi, urefs);
            }
            unified_line_refs = urefs;
            replace_rows (new_rows, DiffAlign.compute_blocks (new_rows), text.str);
        }

        private void replace_rows (Gee.List<DiffRow> new_rows, Gee.List<DiffBlock> new_blocks, string text) {
            rows = new_rows;
            blocks = new_blocks;
            unified_text = text;
            current_block = -1;
            stats_text = stats_of (new_rows);
            update_patch_flags ();
            diff_changed ();
        }

        private void update_patch_flags () {
            if (source != Source.WORKING || working == null || working.is_untracked || working.is_conflict
                || current_diff == null || blocks.size == 0) {
                patch_source = PatchSource.NONE;
                can_stage_hunk = false;
                can_unstage_hunk = false;
                can_revert_hunk = false;
                return;
            }
            patch_source = working.staged ? PatchSource.STAGED : PatchSource.UNSTAGED;
            bool ops_busy = ops != null && ops.busy;
            bool partial_ok = !current_diff.binary
                && current_diff.kind != ChangeKind.RENAMED
                && current_diff.kind != ChangeKind.COPIED
                && current_diff.old_mode != "160000"
                && current_diff.new_mode != "160000";
            // A diff cut at the size limit is incomplete: a patch from it could apply partially.
            bool usable = (ops != null) && !ops_busy && partial_ok && !current_diff.truncated;
            can_stage_hunk = usable && patch_source == PatchSource.UNSTAGED;
            can_revert_hunk = usable && patch_source == PatchSource.UNSTAGED;
            can_unstage_hunk = usable && patch_source == PatchSource.STAGED;
        }

        public bool row_range_for_unified_lines (int u_first, int u_last, out int row_first, out int row_last) {
            row_first = -1;
            row_last = -1;
            if (unified_line_refs.size == 0 || rows.size == 0) {
                return false;
            }
            int lo = int.max (0, u_first);
            int hi = int.min (unified_line_refs.size - 1, u_last);
            if (lo > hi) {
                return false;
            }
            var wanted = unified_refs_set (lo, hi);
            if (wanted.size == 0) {
                return false;
            }
            for (int r = 0; r < rows.size; r++) {
                foreach (var lr in rows.get (r).refs) {
                    if (wanted.contains (lr)) {
                        if (row_first < 0) {
                            row_first = r;
                        }
                        row_last = r;
                        break;
                    }
                }
            }
            return row_first >= 0;
        }

        private Gee.HashSet<LineRef> unified_refs_set (int lo, int hi) {
            var set = LineRef.new_set ();
            for (int u = lo; u <= hi; u++) {
                var lr = unified_line_refs.get (u);
                if (lr != null) {
                    set.add (lr);
                }
            }
            return set;
        }

        public int count_changed_lines (int first_row, int last_row) {
            if (rows.size == 0) {
                return 0;
            }
            int lo = int.max (0, first_row);
            int hi = int.min (rows.size - 1, last_row);
            int n = 0;
            for (int i = lo; i <= hi; i++) {
                if (rows.get (i).kind != DiffRowKind.CONTEXT) {
                    n++;
                }
            }
            return n;
        }

        public async OpOutcome? stage_block (int block_index) {
            if (block_index < 0 || block_index >= blocks.size) {
                return null;
            }
            var b = blocks.get (block_index);
            return yield stage_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? stage_rows (int first_row, int last_row) {
            return yield apply_rows (first_row, last_row, PatchDirection.STAGE);
        }

        public async OpOutcome? unstage_block (int block_index) {
            if (block_index < 0 || block_index >= blocks.size) {
                return null;
            }
            var b = blocks.get (block_index);
            return yield unstage_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? unstage_rows (int first_row, int last_row) {
            return yield apply_rows (first_row, last_row, PatchDirection.UNSTAGE);
        }

        public async OpOutcome? revert_block (int block_index) {
            if (block_index < 0 || block_index >= blocks.size) {
                return null;
            }
            var b = blocks.get (block_index);
            return yield revert_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? revert_rows (int first_row, int last_row) {
            return yield apply_rows (first_row, last_row, PatchDirection.REVERT);
        }

        private async OpOutcome? apply_rows (int first_row, int last_row, PatchDirection dir) {
            if (ops == null || ops.busy || source != Source.WORKING || working == null || current_diff == null) {
                return null;
            }
            if ((dir == PatchDirection.UNSTAGE) != (patch_source == PatchSource.STAGED)) {
                return null;
            }
            if (patch_source == PatchSource.NONE) {
                return null;
            }
            if (current_diff.truncated) {
                refused ("Cannot Apply Patch",
                         "This diff was cut at the size limit, so parts of the file cannot be staged line by line. Stage or discard the whole file instead.");
                return null;
            }
            int lo = int.max (0, first_row);
            int hi = int.min (rows.size - 1, last_row);
            if (lo > hi) {
                refused ("Cannot Apply Patch", "No changed lines selected.");
                return null;
            }
            var selected_refs = LineRef.new_set ();
            var selected_old_lines = new Gee.HashSet<int> ();
            var selected_new_lines = new Gee.HashSet<int> ();
            for (int r = lo; r <= hi; r++) {
                var row = rows.get (r);
                if (row.kind == DiffRowKind.CONTEXT) {
                    continue;
                }
                foreach (var lr in row.refs) {
                    selected_refs.add (lr);
                }
                if (row.left_no > 0) {
                    selected_old_lines.add (row.left_no);
                }
                if (row.right_no > 0) {
                    selected_new_lines.add (row.right_no);
                }
            }

            FileDiff diff_for_patch = current_diff;
            var prep = yield prepare_patch_for_selection (
                session, settings, diff_for_patch,
                working.staged ? DiffKind.INDEX_VS_HEAD : DiffKind.WORKTREE_VS_INDEX,
                working.path, working.old_path,
                selected_refs, selected_old_lines, selected_new_lines,
                dir, ignore_whitespace
            );
            if (prep.patch == null) {
                if (prep.refused_message != null) {
                    error_message = prep.refused_message;
                    refused (prep.refused_title ?? "Cannot Apply Patch", prep.refused_message);
                    if (prep.needs_reload) {
                        yield reload ();
                    }
                }
                return null;
            }

            ApplyTarget target = (dir == PatchDirection.REVERT) ? ApplyTarget.WORKTREE : ApplyTarget.INDEX;
            bool reverse = (dir == PatchDirection.UNSTAGE || dir == PatchDirection.REVERT);
            uint reloads_before = reload_count;
            var outcome = yield ops.apply_patch (prep.patch, target, reverse);
            if (!outcome.ok) {
                error_message = outcome.error != null ? outcome.error.message : "Patch failed to apply";
            }
            // The status refresh reloads the diff when the file's status changed; when it did not
            // (still modified on both sides) the diff has to be reloaded here.
            if (reload_count == reloads_before && (!outcome.ok || working_entry_exists ())) {
                yield reload ();
            }
            return outcome;
        }

        public static async PatchPrepResult prepare_patch_for_selection (
            RepositorySession session,
            SettingsService settings,
            FileDiff current_diff,
            DiffKind kind,
            string path,
            string? old_path,
            Gee.Set<LineRef> selected_refs_in,
            Gee.Set<int> selected_old_lines,
            Gee.Set<int> selected_new_lines,
            PatchDirection dir,
            bool ignore_whitespace
        ) {
            if (current_diff.truncated) {
                return new PatchPrepResult.refuse (
                    "Cannot Apply Patch",
                    "This diff was cut at the size limit, so parts of the file cannot be staged line by line. Stage or discard the whole file instead."
                );
            }
            FileDiff diff_for_patch = current_diff;
            Gee.Set<LineRef> selected_refs = selected_refs_in;
            if (ignore_whitespace && !current_diff.binary && current_diff.kind != ChangeKind.RENAMED) {
                try {
                    diff_for_patch = yield fetch_exact_diff_for (session, settings, kind, path, old_path);
                    if (diff_for_patch == null) {
                        return new PatchPrepResult.refuse (
                            "Cannot Apply Patch",
                            "No changes match the current file state.",
                            true
                        );
                    }
                    selected_refs = match_lines_in_diff (diff_for_patch, selected_old_lines, selected_new_lines);
                } catch (GLib.Error e) {
                    return new PatchPrepResult.refuse ("Cannot Apply Patch", e.message);
                }
            }
            try {
                var patch = PatchBuilder.for_lines (diff_for_patch, selected_refs, dir);
                return new PatchPrepResult.ok (patch);
            } catch (GLib.Error e) {
                return new PatchPrepResult.refuse ("Cannot Apply Patch", e.message);
            }
        }

        private bool working_entry_exists () {
            if (source != Source.WORKING || working == null || session.status == null) {
                return false;
            }
            foreach (var e in session.status.entries) {
                if (e.path != working.path) {
                    continue;
                }
                if (working.staged && e.staged && e.conflict == ConflictKind.NONE) {
                    return true;
                }
                if (!working.staged && (e.unstaged || e.conflict != ConflictKind.NONE)) {
                    return true;
                }
            }
            return false;
        }

        private static async FileDiff? fetch_exact_diff_for (
            RepositorySession session,
            SettingsService settings,
            DiffKind kind,
            string path,
            string? old_path
        ) throws GLib.Error {
            var spec = new DiffSpec ();
            spec.kind = kind;
            spec.paths.add (path);
            if (old_path != null && old_path != path) {
                spec.paths.add (old_path);
            }
            spec.context_lines = FULL_CONTEXT;
            spec.whitespace = DiffWhitespace.NONE;
            spec.max_bytes = (uint64) settings.max_diff_bytes;
            var diffs = yield session.backend.diff (session.info, spec);
            foreach (var d in diffs) {
                if (d.new_path == path || d.old_path == path) {
                    return d;
                }
            }
            return diffs.size > 0 ? diffs.get (0) : null;
        }

        private static Gee.HashSet<LineRef> match_lines_in_diff (
            FileDiff fd,
            Gee.Set<int> old_lines,
            Gee.Set<int> new_lines
        ) {
            var set = LineRef.new_set ();
            for (int hi = 0; hi < fd.hunks.size; hi++) {
                var h = fd.hunks.get (hi);
                for (int li = 0; li < h.lines.size; li++) {
                    var dl = h.lines.get (li);
                    if (dl.kind == DiffLineKind.REMOVED && old_lines.contains (dl.old_line)) {
                        set.add (new LineRef (hi, li));
                    } else if (dl.kind == DiffLineKind.ADDED && new_lines.contains (dl.new_line)) {
                        set.add (new LineRef (hi, li));
                    }
                }
            }
            return set;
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
