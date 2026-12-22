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
        STAGED,
        /** Compare editor: working tree against HEAD. Changes can only be rolled back. */
        HEAD_WORKTREE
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
        public bool large_file_over_limit { get; private set; default = false; }
        public bool large_file_can_show_anyway { get; private set; default = false; }
        public bool large_file_can_open_compare { get; private set; default = false; }
        public uint64 large_file_size_bytes { get; private set; default = 0; }
        public string? large_file_notice { get; private set; default = null; }
        public GLib.Bytes? image_preview_bytes { get; private set; default = null; }
        public LfsPointerInfo? lfs_pointer { get; private set; default = null; }
        public LfsPointerInfo? lfs_old_pointer { get; private set; default = null; }
        public bool is_submodule_change { get; private set; default = false; }
        public SubmoduleChangeViewModel? submodule_change { get; private set; default = null; }
        public bool unified { get; set; default = false; }
        public bool compact { get; set; default = false; }
        public bool ignore_whitespace { get; set; default = false; }
        public int current_block { get; private set; default = -1; }
        public PatchSource patch_source { get; private set; default = PatchSource.NONE; }
        public bool can_stage_hunk { get; private set; default = false; }
        public bool can_unstage_hunk { get; private set; default = false; }
        public bool can_revert_hunk { get; private set; default = false; }
        /**
         * Working-tree file shown as the right side (an unstaged or untracked text file), so it
         * can be edited in place; null for staged, conflicted, binary or commit diffs.
         */
        public string? worktree_path { get; private set; default = null; }
        private bool _patching_locked = false;
        /** Set while the right side is being edited: stage / unstage / discard are then off. */
        public bool patching_locked {
            get { return _patching_locked; }
            set {
                if (_patching_locked != value) {
                    _patching_locked = value;
                    update_patch_flags ();
                }
            }
        }

        public Gee.List<DiffRow> rows { get; private set; }
        public Gee.List<DiffBlock> blocks { get; private set; }
        public Gee.List<DiffFold> folds { get; private set; }
        public Gee.List<DiffFold> unified_folds { get; private set; }
        /** `folds` minus the lines the user revealed: what the side-by-side view collapses. */
        public Gee.List<DiffFold> visible_folds { get; private set; }
        /** `unified_folds` minus the revealed lines: what the unified view collapses. */
        public Gee.List<DiffFold> visible_unified_folds { get; private set; }
        public string unified_text { get; private set; default = ""; }
        /** Path of the shown file (for syntax highlighting), "" when none. */
        public string file_path { get; private set; default = ""; }
        /** Changed lines of the shown diff: "+3 ~3 -1" (zero counts left out), "" when none. */
        public string stats_text { get; private set; default = ""; }

        /** Rows, blocks and unified text were replaced. */
        public signal void diff_changed ();
        /** Folds were recomputed (compact toggled or context-lines changed) without changing rows. */
        public signal void folds_changed ();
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
        private bool allow_large_for_current = false;
        private string current_selection_key = "";
        private uint reload_count = 0;
        private Gee.List<LineRef?> unified_line_refs = new Gee.ArrayList<LineRef?> ();
        private RepositoryOperations? ops = null;
        private FoldRevealState reveal_state = new FoldRevealState ();
        /** Selection the revealed lines belong to; another file starts with all folds collapsed. */
        private string fold_identity = "";
        /** Side whose line numbers stay valid on the next reload (set by stage / unstage / discard). */
        private FoldAnchorSide pending_anchor = FoldAnchorSide.BOTH;
        private int[] unified_line_rows = new int[0];

        public ChangesPanelViewModel (RepositorySession session, SettingsService settings) {
            Object (session: session, settings: settings);
        }

        construct {
            rows = new Gee.ArrayList<DiffRow> ();
            blocks = new Gee.ArrayList<DiffBlock> ();
            folds = new Gee.ArrayList<DiffFold> ();
            unified_folds = new Gee.ArrayList<DiffFold> ();
            visible_folds = new Gee.ArrayList<DiffFold> ();
            visible_unified_folds = new Gee.ArrayList<DiffFold> ();
            ignore_whitespace = settings.diff_whitespace != DiffWhitespace.NONE;
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
            }
            settings.notify["diff-context-lines"].connect (on_fold_setting_changed);
            notify["ignore-whitespace"].connect (on_ignore_whitespace_changed);
            notify["compact"].connect (on_fold_setting_changed);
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
            settings.notify["diff-context-lines"].disconnect (on_fold_setting_changed);
            base.dispose_vm ();
        }

        private void on_fold_setting_changed () {
            recompute_folds ();
            folds_changed ();
        }

        /**
         * `rows_replaced`: the diff was (re)loaded. The revealed lines are kept for a reload of
         * the same selection (matched on `pending_anchor`) and dropped for another file.
         */
        private void recompute_folds (bool rows_replaced = false) {
            if (rows_replaced) {
                if (current_selection_key != fold_identity) {
                    reveal_state.clear ();
                    fold_identity = current_selection_key;
                } else {
                    reveal_state.rebase (rows, pending_anchor);
                }
                pending_anchor = FoldAnchorSide.BOTH;
                unified_line_rows = DiffFolds.unified_context_rows (unified_text, rows);
            }
            if (!compact || notice != null || blocks.size == 0) {
                folds = new Gee.ArrayList<DiffFold> ();
                unified_folds = new Gee.ArrayList<DiffFold> ();
            } else {
                int ctx = settings.diff_context_lines;
                folds = DiffFolds.compute (rows, ctx, DiffFolds.DEFAULT_MIN_FOLD);
                unified_folds = (unified_line_rows.length > 0)
                    ? DiffFolds.compute_unified (unified_text, ctx, DiffFolds.DEFAULT_MIN_FOLD)
                    : new Gee.ArrayList<DiffFold> ();
            }
            update_visible_folds ();
        }

        private void update_visible_folds () {
            visible_folds = DiffFolds.visible (folds, rows, reveal_state);
            visible_unified_folds = DiffFolds.visible (unified_folds, rows, reveal_state, unified_line_rows);
        }

        /**
         * Shows part or all of the collapsed fold `index` of `visible_unified_folds` (`in_unified`)
         * or `visible_folds`. Both views share the revealed lines.
         */
        public void reveal_fold (bool in_unified, int index, FoldReveal how) {
            var list = in_unified ? visible_unified_folds : visible_folds;
            if (index < 0 || index >= list.size) {
                return;
            }
            int first, last;
            DiffFolds.reveal_range (list.get (index), how, out first, out last);
            for (int i = first; i <= last; i++) {
                int r = in_unified ? (i < unified_line_rows.length ? unified_line_rows[i] : -1) : i;
                if (r >= 0 && r < rows.size) {
                    reveal_state.reveal (rows.get (r));
                }
            }
            update_visible_folds ();
            folds_changed ();
        }

        /**
         * Line range of `unified_text` covering rows `first_row..last_row` (for overview markers in
         * unified mode). False when none of the rows has a unified line.
         */
        public bool unified_line_range_for_rows (int first_row, int last_row, out int u_first, out int u_last) {
            u_first = -1;
            u_last = -1;
            if (rows.size == 0 || unified_line_refs.size == 0) {
                return false;
            }
            var wanted = LineRef.new_set ();
            for (int r = int.max (0, first_row); r <= int.min (rows.size - 1, last_row); r++) {
                foreach (var lr in rows.get (r).refs) {
                    wanted.add (lr);
                }
            }
            for (int u = 0; u < unified_line_refs.size; u++) {
                var lr = unified_line_refs.get (u);
                if (lr != null && wanted.contains (lr)) {
                    if (u_first < 0) {
                        u_first = u;
                    }
                    u_last = u;
                }
            }
            return u_first >= 0;
        }

        /**
         * Maps a row index in `rows` to its fractional position `[0..1]` among visible rows
         * (`visible_folds` collapsed; used by the overview stripe before the view is laid out).
         */
        public double visible_fraction (int row) {
            if (rows.size <= 0) {
                return 0.0;
            }
            int clamped = int.max (0, int.min (row, rows.size));
            if (visible_folds.size == 0) {
                return (double) clamped / (double) rows.size;
            }
            int total_hidden = 0;
            int hidden_before = 0;
            foreach (var f in visible_folds) {
                total_hidden += f.line_count;
                if (f.last_row < clamped) {
                    hidden_before += f.line_count;
                } else if (f.first_row < clamped) {
                    hidden_before += (clamped - f.first_row);
                }
            }
            int total_visible = rows.size - total_hidden;
            if (total_visible <= 0) {
                return 0.0;
            }
            return (double) (clamped - hidden_before) / (double) total_visible;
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
            notice = _("No content changes");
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
            reset_large_override_if_changed ("C:" + (commit != null ? commit.hex : "") + ":" + (row != null ? row.path : ""));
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
            reset_large_override_if_changed ("W:" + (row != null ? row.row_key : ""));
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
            string k = (t != null) ? ("T:" + (t.commit != null ? t.commit.hex : "wt") + ":" + t.path) : "";
            reset_large_override_if_changed (k);
            reload.begin ();
        }

        private void reset_large_override_if_changed (string next_key) {
            if (current_selection_key != next_key) {
                current_selection_key = next_key;
                allow_large_for_current = false;
            }
        }

        public void show_anyway () {
            if (source == Source.NONE || large_file_over_limit) {
                return;
            }
            allow_large_for_current = true;
            reload.begin ();
        }

        public void cancel_load () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            busy = false;
            notice = _("Cancelled loading large diff.");
            large_file_can_show_anyway = !large_file_over_limit && large_file_size_bytes > 0;
            replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
            diff_changed ();
        }

        public FileTarget? current_file_target () {
            if (source == Source.TARGET) {
                return target;
            }
            if (source == Source.COMMIT && commit_oid != null && file != null) {
                return new FileTarget.from_file_row (commit_oid, file);
            }
            if (source == Source.WORKING && working != null) {
                return new FileTarget.from_working_row (working);
            }
            return null;
        }

        public void next_change () {
            if (blocks.size == 0) {
                return;
            }
            current_block = (current_block + 1).clamp (0, blocks.size - 1);
            scroll_to_row (blocks.get (current_block).first_row);
        }

        /** Index of the change block containing `row`, or -1 for an unchanged row. */
        public int block_at_row (int row) {
            for (int i = 0; i < blocks.size; i++) {
                var b = blocks.get (i);
                if (row >= b.first_row && row <= b.last_row) {
                    return i;
                }
            }
            return -1;
        }

        /**
         * Makes the change at `row` the target of Stage / Unstage / Discard (none for an unchanged
         * row), as a click in the diff does, without scrolling.
         */
        public void select_block_at_row (int row) {
            int i = block_at_row (row);
            if (current_block != i) {
                current_block = i;
            }
        }

        public void prev_change () {
            if (blocks.size == 0) {
                return;
            }
            current_block = (current_block <= 0) ? 0 : current_block - 1;
            scroll_to_row (blocks.get (current_block).first_row);
        }

        private void clear_rich_state () {
            large_file_over_limit = false;
            large_file_can_show_anyway = false;
            large_file_can_open_compare = false;
            large_file_size_bytes = 0;
            large_file_notice = null;
            image_preview_bytes = null;
            lfs_pointer = null;
            lfs_old_pointer = null;
            is_submodule_change = false;
            submodule_change = null;
        }

        public async void reload () {
            reload_count++;
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            clear_rich_state ();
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
                    title = working.is_conflict ? _("Conflict — %s").printf (path) : _("Untracked — %s").printf (path);
                    yield show_whole_file (path, working.is_conflict, cancel);
                    return;
                }
                title = working.staged ? _("HEAD vs. Index — %s").printf (path) : _("Index vs. Working Tree — %s").printf (path);
                spec.kind = working.staged ? DiffKind.INDEX_VS_HEAD : DiffKind.WORKTREE_VS_INDEX;
            }
            file_path = path;
            spec.paths.add (path);
            if (old_path != null && old_path != path) {
                spec.paths.add (old_path);
            }
            spec.context_lines = FULL_CONTEXT;
            spec.whitespace = ignore_whitespace ? DiffWhitespace.IGNORE_ALL : DiffWhitespace.NONE;
            uint64 soft_limit = (settings.max_diff_bytes > 0)
                ? (uint64) settings.max_diff_bytes
                : LargeFileGuard.DEFAULT_SOFT_LIMIT_BYTES;
            spec.max_bytes = allow_large_for_current ? LargeFileGuard.HARD_LIMIT_BYTES : soft_limit;
            busy = true;
            try {
                // Pre-check size so >200 MB objects are blocked without streaming huge stdout.
                int64 est_sz = yield estimate_new_side_size (spec, path, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (est_sz > (int64) LargeFileGuard.HARD_LIMIT_BYTES) {
                    var dec = LargeFileGuard.evaluate_diff (
                        (uint64) est_sz, soft_limit, false, allow_large_for_current, true
                    );
                    apply_large_decision (dec, null);
                    error_message = null;
                    busy = false;
                    return;
                }

                var diffs = yield session.backend.diff (session.info, spec, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                yield apply_async (diffs, spec, soft_limit, est_sz, cancel);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    string msg = format_diff_error (e);
                    error_message = msg;
                    notice = msg;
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
                uint64 soft_limit = (settings.max_diff_bytes > 0)
                    ? (uint64) settings.max_diff_bytes
                    : LargeFileGuard.DEFAULT_SOFT_LIMIT_BYTES;
                int64 wt_sz = yield session.backend.object_size (
                    session.info, new BlobSpec (BlobKind.WORKTREE, path), cancel
                );
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (wt_sz > 0) {
                    var dec = LargeFileGuard.evaluate_file (
                        (uint64) wt_sz, soft_limit, false, allow_large_for_current, _("diff")
                    );
                    if (dec.blocked) {
                        apply_large_decision (dec, null);
                        error_message = null;
                        busy = false;
                        return;
                    }
                }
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
                    uint64 sz = (wt_sz >= 0) ? (uint64) wt_sz : (uint64) data.length;
                    notice = _("Binary file, %s").printf (ByteSizeFormat.format (sz));
                    if (LargeFileGuard.is_previewable_image_path (path) && data.length > 0 && (uint64) data.length < LargeFileGuard.IMAGE_PREVIEW_MAX_BYTES) {
                        image_preview_bytes = bytes;
                    }
                    replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                } else {
                    var ptr = LfsPointerInfo.parse_bytes (bytes);
                    if (ptr != null) {
                        lfs_pointer = ptr;
                        current_diff = null;
                        unified_line_refs = new Gee.ArrayList<LineRef?> ();
                        notice = ptr.format_card ();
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
                }
                error_message = conflict ? _("Conflicted: resolve the markers, then stage the file") : null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    current_diff = null;
                    unified_line_refs = new Gee.ArrayList<LineRef?> ();
                    notice = format_diff_error (e);
                    replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
        }

        private async int64 estimate_new_side_size (DiffSpec spec, string path, GLib.Cancellable cancel) {
            try {
                if (spec.kind == DiffKind.COMMIT && spec.oid_a != null) {
                    return yield session.backend.object_size (
                        session.info, new BlobSpec (BlobKind.REVISION, path, spec.oid_a.hex), cancel
                    );
                }
                if (spec.kind == DiffKind.INDEX_VS_HEAD) {
                    return yield session.backend.object_size (
                        session.info, new BlobSpec (BlobKind.INDEX, path), cancel
                    );
                }
                return yield session.backend.object_size (
                    session.info, new BlobSpec (BlobKind.WORKTREE, path), cancel
                );
            } catch (GLib.Error e) {
                return -1;
            }
        }

        private async int64 measure_old_side_size (DiffSpec spec, FileDiff? fd, GLib.Cancellable cancel) {
            string p = (fd != null && fd.old_path != null) ? fd.old_path : file_path;
            try {
                if (spec.kind == DiffKind.WORKTREE_VS_INDEX) {
                    return yield session.backend.object_size (
                        session.info, new BlobSpec (BlobKind.INDEX, p), cancel
                    );
                }
                if (spec.kind == DiffKind.INDEX_VS_HEAD || spec.kind == DiffKind.WORKTREE_VS_HEAD) {
                    return yield session.backend.object_size (
                        session.info, new BlobSpec (BlobKind.REVISION, p, "HEAD"), cancel
                    );
                }
                if (spec.kind == DiffKind.COMMIT && spec.oid_a != null) {
                    return yield session.backend.object_size (
                        session.info, new BlobSpec (BlobKind.REVISION, p, spec.oid_a.hex + "^"), cancel
                    );
                }
            } catch (GLib.Error e) {
                // ignore missing parent/HEAD object
            }
            return -1;
        }

        private BlobSpec make_new_blob_spec (DiffSpec spec, string path) {
            if (spec.kind == DiffKind.COMMIT && spec.oid_a != null) {
                return new BlobSpec (BlobKind.REVISION, path, spec.oid_a.hex);
            }
            if (spec.kind == DiffKind.INDEX_VS_HEAD) {
                return new BlobSpec (BlobKind.INDEX, path);
            }
            return new BlobSpec (BlobKind.WORKTREE, path);
        }

        private void apply_large_decision (LargeFileDecision dec, FileDiff? fd) {
            truncated = true;
            large_file_size_bytes = dec.size_bytes;
            large_file_over_limit = dec.over_hard_limit;
            large_file_can_show_anyway = dec.can_show_anyway;
            large_file_can_open_compare = dec.can_open_in_compare && source != Source.TARGET;
            large_file_notice = dec.notice_text;
            if (dec.over_hard_limit || fd == null) {
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                notice = dec.notice_text;
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
            }
        }

        private async void apply_async (
            Gee.List<FileDiff> diffs,
            DiffSpec spec,
            uint64 soft_limit,
            int64 est_new_sz,
            GLib.Cancellable cancel
        ) {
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
            bool is_sub = (fd != null && (fd.old_mode == "160000" || fd.new_mode == "160000"))
                || (source == Source.WORKING && working != null && working.is_submodule)
                || (source == Source.COMMIT && file != null && file.is_submodule);
            if (is_sub) {
                current_diff = fd;
                is_submodule_change = true;
                var sc = new SubmoduleChangeViewModel (
                    session,
                    file_path,
                    source == Source.WORKING,
                    source == Source.WORKING && working != null && working.staged
                );
                submodule_change = sc;
                yield sc.load (fd, working, file, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                notice = null;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            truncated = fd != null && fd.truncated;
            if (fd != null && fd.truncated && !allow_large_for_current) {
                int64 old_sz = yield measure_old_side_size (spec, fd, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                int64 max_sz = int64.max (est_new_sz, old_sz);
                uint64 sz = (max_sz > 0) ? (uint64) max_sz : soft_limit;
                var dec = LargeFileGuard.evaluate_diff (sz, soft_limit, fd.binary, allow_large_for_current, true);
                if (dec.blocked) {
                    apply_large_decision (dec, fd);
                    if (dec.over_hard_limit) {
                        return;
                    }
                }
            }
            if (fd == null || (fd.hunks.size == 0 && !fd.binary)) {
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                notice = ignore_whitespace ? _("No changes (whitespace ignored)") : _("No content changes");
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            if (fd.binary) {
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                int64 old_sz = yield measure_old_side_size (spec, fd, cancel);
                int64 new_sz = est_new_sz >= 0 ? est_new_sz : yield estimate_new_side_size (spec, fd.new_path ?? file_path, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (old_sz >= 0 && new_sz >= 0) {
                    notice = _("Binary file, %s → %s").printf (
                        ByteSizeFormat.format ((uint64) old_sz),
                        ByteSizeFormat.format ((uint64) new_sz)
                    );
                } else if (new_sz >= 0) {
                    notice = _("Binary file, %s").printf (ByteSizeFormat.format ((uint64) new_sz));
                } else if (old_sz >= 0) {
                    notice = _("Binary file, %s (deleted)").printf (ByteSizeFormat.format ((uint64) old_sz));
                } else {
                    notice = _("Binary file");
                }
                string img_path = fd.new_path ?? fd.old_path ?? file_path;
                int64 preview_sz = (new_sz >= 0) ? new_sz : old_sz;
                if (LargeFileGuard.is_previewable_image_path (img_path)
                    && preview_sz > 0 && (uint64) preview_sz < LargeFileGuard.IMAGE_PREVIEW_MAX_BYTES) {
                    try {
                        BlobSpec bspec = (new_sz >= 0)
                            ? make_new_blob_spec (spec, fd.new_path ?? file_path)
                            : new BlobSpec (BlobKind.REVISION, fd.old_path ?? file_path,
                                (spec.kind == DiffKind.COMMIT && spec.oid_a != null) ? (spec.oid_a.hex + "^") : "HEAD");
                        var img_bytes = yield session.backend.read_blob (session.info, bspec, cancel);
                        if (!cancel.is_cancelled ()) {
                            image_preview_bytes = img_bytes;
                        }
                    } catch (GLib.Error e) {
                        // best-effort preview
                    }
                }
                replace_rows (new Gee.ArrayList<DiffRow> (), new Gee.ArrayList<DiffBlock> (), "");
                return;
            }
            LfsPointerInfo? old_ptr;
            var new_ptr = LfsPointerInfo.from_diff (fd, out old_ptr);
            if (new_ptr != null) {
                current_diff = fd;
                unified_line_refs = new Gee.ArrayList<LineRef?> ();
                lfs_pointer = new_ptr;
                lfs_old_pointer = old_ptr;
                notice = new_ptr.format_card ();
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
            recompute_folds (true);
            update_patch_flags ();
            diff_changed ();
        }

        private void update_worktree_path () {
            string? wp = null;
            if (source == Source.WORKING && working != null && !working.staged && !working.is_conflict
                && !working.is_submodule && working.entry.worktree_status != FileStatus.DELETED
                && notice == null && !large_file_over_limit && image_preview_bytes == null
                && lfs_pointer == null && (current_diff == null || !current_diff.binary)) {
                wp = working.path;
            }
            if (worktree_path != wp) {
                worktree_path = wp;
            }
        }

        private void update_patch_flags () {
            update_worktree_path ();
            bool head_worktree = source == Source.TARGET && target != null && target.commit == null
                && !target.untracked;
            bool working_ok = source == Source.WORKING && working != null && !working.is_untracked
                && !working.is_conflict;
            if ((!working_ok && !head_worktree) || current_diff == null || blocks.size == 0 || patching_locked) {
                patch_source = PatchSource.NONE;
                can_stage_hunk = false;
                can_unstage_hunk = false;
                can_revert_hunk = false;
                return;
            }
            if (head_worktree) {
                patch_source = PatchSource.HEAD_WORKTREE;
            } else {
                patch_source = working.staged ? PatchSource.STAGED : PatchSource.UNSTAGED;
            }
            bool ops_busy = ops != null && ops.busy;
            bool partial_ok = !current_diff.binary
                && current_diff.kind != ChangeKind.RENAMED
                && current_diff.kind != ChangeKind.COPIED
                && current_diff.old_mode != "160000"
                && current_diff.new_mode != "160000";
            // A diff cut at the size limit is incomplete: a patch from it could apply partially.
            bool usable = (ops != null) && !ops_busy && partial_ok && !current_diff.truncated;
            can_stage_hunk = usable && patch_source == PatchSource.UNSTAGED;
            can_revert_hunk = usable
                && (patch_source == PatchSource.UNSTAGED || patch_source == PatchSource.HEAD_WORKTREE);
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
            if (ops == null || ops.busy || current_diff == null) {
                return null;
            }
            string patch_path;
            string? patch_old_path;
            DiffKind patch_kind;
            if (patch_source == PatchSource.HEAD_WORKTREE) {
                // Compare editor: HEAD vs. working tree only rolls lines back in the working tree.
                if (source != Source.TARGET || target == null || dir != PatchDirection.REVERT) {
                    return null;
                }
                patch_path = target.path;
                patch_old_path = target.old_path;
                patch_kind = DiffKind.WORKTREE_VS_HEAD;
            } else {
                if (source != Source.WORKING || working == null) {
                    return null;
                }
                patch_path = working.path;
                patch_old_path = working.old_path;
                patch_kind = working.staged ? DiffKind.INDEX_VS_HEAD : DiffKind.WORKTREE_VS_INDEX;
            }
            if ((dir == PatchDirection.UNSTAGE) != (patch_source == PatchSource.STAGED)) {
                return null;
            }
            if (patch_source == PatchSource.NONE) {
                return null;
            }
            if (current_diff.truncated) {
                refused (_("Cannot Apply Patch"),
                         _("This diff was cut at the size limit, so parts of the file cannot be staged line by line. Stage or discard the whole file instead."));
                return null;
            }
            int lo = int.max (0, first_row);
            int hi = int.min (rows.size - 1, last_row);
            if (lo > hi) {
                refused (_("Cannot Apply Patch"), _("No changed lines selected."));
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
                patch_kind,
                patch_path, patch_old_path,
                selected_refs, selected_old_lines, selected_new_lines,
                dir, ignore_whitespace
            );
            if (prep.patch == null) {
                if (prep.refused_message != null) {
                    error_message = prep.refused_message;
                    refused (prep.refused_title ?? _("Cannot Apply Patch"), prep.refused_message);
                    if (prep.needs_reload) {
                        yield reload ();
                    }
                }
                return null;
            }

            ApplyTarget target = (dir == PatchDirection.REVERT) ? ApplyTarget.WORKTREE : ApplyTarget.INDEX;
            bool reverse = (dir == PatchDirection.UNSTAGE || dir == PatchDirection.REVERT);
            uint reloads_before = reload_count;
            // Stage changes the index (old side of WORKTREE_VS_INDEX); unstage changes the index
            // (new side of INDEX_VS_HEAD) and discard the worktree (new side): the other side's
            // line numbers still identify the lines the user revealed.
            pending_anchor = (dir == PatchDirection.STAGE) ? FoldAnchorSide.NEW : FoldAnchorSide.OLD;
            var outcome = yield ops.apply_patch (prep.patch, target, reverse);
            if (!outcome.ok) {
                error_message = outcome.error != null ? outcome.error.message : _("Patch failed to apply");
            }
            // The status refresh reloads the diff when the file's status changed; when it did not
            // (still modified on both sides) the diff has to be reloaded here.
            // A Compare target is always reloaded: its file can stay "modified" (no status change).
            if (reload_count == reloads_before
                && (!outcome.ok || source == Source.TARGET || working_entry_exists ())) {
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
                    _("Cannot Apply Patch"),
                    _("This diff was cut at the size limit, so parts of the file cannot be staged line by line. Stage or discard the whole file instead.")
                );
            }
            FileDiff diff_for_patch = current_diff;
            Gee.Set<LineRef> selected_refs = selected_refs_in;
            if (ignore_whitespace && !current_diff.binary && current_diff.kind != ChangeKind.RENAMED) {
                try {
                    diff_for_patch = yield fetch_exact_diff_for (session, settings, kind, path, old_path);
                    if (diff_for_patch == null) {
                        return new PatchPrepResult.refuse (
                            _("Cannot Apply Patch"),
                            _("No changes match the current file state."),
                            true
                        );
                    }
                    selected_refs = match_lines_in_diff (diff_for_patch, selected_old_lines, selected_new_lines);
                } catch (GLib.Error e) {
                    return new PatchPrepResult.refuse (_("Cannot Apply Patch"), e.message);
                }
            }
            try {
                var patch = PatchBuilder.for_lines (diff_for_patch, selected_refs, dir);
                return new PatchPrepResult.ok (patch);
            } catch (GLib.Error e) {
                return new PatchPrepResult.refuse (_("Cannot Apply Patch"), e.message);
            }
        }

        private static string format_diff_error (GLib.Error e) {
            if (e is GitError.CORRUPT) {
                try {
                    var re = new GLib.Regex ("\\b([0-9a-fA-F]{7,64})\\b");
                    GLib.MatchInfo mi;
                    if (re.match (e.message ?? "", 0, out mi)) {
                        string full = mi.fetch (1);
                        string short_oid = full.length > 7 ? full.substring (0, 7) : full;
                        return _("Object %s is missing or corrupt. Run `git fsck`").printf (short_oid);
                    }
                } catch (GLib.RegexError re_err) {
                    // ignore
                }
                return _("Object is missing or corrupt. Run `git fsck`");
            }
            return e.message;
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
