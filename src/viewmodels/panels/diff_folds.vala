namespace NoGit.ViewModels {

    /**
     * One collapsible run of unchanged lines/rows `[first_row..last_row]` (inclusive).
     * Indices refer to `ChangesPanelViewModel.rows` in side-by-side mode or 0-based line
     * indices of `unified_text` in unified mode.
     */
    public class DiffFold : GLib.Object {
        public int first_row { get; private set; }
        public int last_row { get; private set; }
        public int line_count { get { return last_row - first_row + 1; } }

        public DiffFold (int first_row, int last_row) {
            this.first_row = first_row;
            this.last_row = last_row;
        }
    }

    /** Which part of a fold the user asked to show. */
    public enum FoldReveal { TOP, BOTTOM, ALL }

    /**
     * Which line numbers identify a revealed line when the diff is reloaded:
     * BOTH while neither file changed, NEW / OLD after an operation that changed only the
     * other side (stage changes the index = old side of WORKTREE_VS_INDEX; unstage and discard
     * change the index / worktree = new side).
     */
    public enum FoldAnchorSide { BOTH, OLD, NEW }

    /**
     * Unchanged lines the user revealed inside folds, keyed by their old/new line numbers (not
     * row indices), so a reload of the same file can keep them revealed and a different fold
     * never inherits them. GTK-free; shared by the side-by-side and unified views.
     */
    public class FoldRevealState : GLib.Object {
        private Gee.HashSet<string> pairs = new Gee.HashSet<string> ();

        public bool is_empty { get { return pairs.size == 0; } }
        public int size { get { return pairs.size; } }

        private static string key (int old_no, int new_no) {
            return "%d:%d".printf (old_no, new_no);
        }

        public void clear () {
            pairs.clear ();
        }

        public void reveal (DiffRow row) {
            if (row.kind == DiffRowKind.CONTEXT) {
                pairs.add (key (row.left_no, row.right_no));
            }
        }

        public bool is_revealed (DiffRow row) {
            return row.kind == DiffRowKind.CONTEXT && pairs.contains (key (row.left_no, row.right_no));
        }

        /**
         * Carries the revealed lines over to `rows` (a reload of the same file). With BOTH a line
         * stays revealed only when both numbers match; with OLD / NEW, the numbers of that side
         * decide (the other side shifted). Entries without a matching row are dropped.
         */
        public void rebase (Gee.List<DiffRow> rows, FoldAnchorSide side) {
            if (pairs.size == 0) {
                return;
            }
            var olds = new Gee.HashSet<int> ();
            var news = new Gee.HashSet<int> ();
            foreach (var k in pairs) {
                string[] parts = k.split (":");
                olds.add (int.parse (parts[0]));
                news.add (int.parse (parts[1]));
            }
            var next = new Gee.HashSet<string> ();
            foreach (var r in rows) {
                if (r.kind != DiffRowKind.CONTEXT) {
                    continue;
                }
                string k = key (r.left_no, r.right_no);
                bool keep;
                switch (side) {
                    case FoldAnchorSide.OLD: keep = olds.contains (r.left_no); break;
                    case FoldAnchorSide.NEW: keep = news.contains (r.right_no); break;
                    default: keep = pairs.contains (k); break;
                }
                if (keep) {
                    next.add (k);
                }
            }
            pairs = next;
        }
    }

    /**
     * Pure (GTK-free) computation of collapsible unchanged-line runs for diff views.
     */
    public class DiffFolds : GLib.Object {
        public const int DEFAULT_MIN_FOLD = 4;
        /** Lines shown per ▲ / ▼ click. */
        public const int REVEAL_STEP = 20;

        /**
         * Row index (into `rows`) of each line of `unified_text`, for context lines only; -1 for
         * headers, added / removed lines and markers. Context lines and CONTEXT rows come from the
         * same hunk walk (DiffAlign.align_hunk), so they pair up in order. Returns an empty array
         * when the counts do not match.
         */
        public static int[] unified_context_rows (string unified_text, Gee.List<DiffRow> rows) {
            if (unified_text.length == 0) {
                return new int[0];
            }
            string[] lines = unified_text.split ("\n");
            int count = unified_text.has_suffix ("\n") ? lines.length - 1 : lines.length;
            var result = new int[int.max (0, count)];
            int r = 0;
            for (int i = 0; i < count; i++) {
                result[i] = -1;
                if (!lines[i].has_prefix (" ")) {
                    continue;
                }
                while (r < rows.size && rows.get (r).kind != DiffRowKind.CONTEXT) {
                    r++;
                }
                if (r >= rows.size) {
                    return new int[0];
                }
                result[i] = r;
                r++;
            }
            while (r < rows.size && rows.get (r).kind != DiffRowKind.CONTEXT) {
                r++;
            }
            if (r != rows.size) {
                return new int[0];
            }
            return result;
        }

        /**
         * The folds that are still collapsed: each fold split around its revealed lines.
         * `line_rows` maps fold indices to rows (null: the indices are rows already).
         */
        public static Gee.List<DiffFold> visible (
            Gee.List<DiffFold> folds,
            Gee.List<DiffRow> rows,
            FoldRevealState state,
            int[]? line_rows = null
        ) {
            var result = new Gee.ArrayList<DiffFold> ();
            foreach (var f in folds) {
                int start = -1;
                for (int i = f.first_row; i <= f.last_row + 1; i++) {
                    bool hidden = false;
                    if (i <= f.last_row) {
                        int r = (line_rows == null) ? i : (i < line_rows.length ? line_rows[i] : -1);
                        hidden = r < 0 || r >= rows.size || !state.is_revealed (rows.get (r));
                    }
                    if (hidden && start < 0) {
                        start = i;
                    } else if (!hidden && start >= 0) {
                        result.add (new DiffFold (start, i - 1));
                        start = -1;
                    }
                }
            }
            return result;
        }

        /** The index range of `fold` that `how` reveals. */
        public static void reveal_range (DiffFold fold, FoldReveal how, out int first, out int last) {
            first = fold.first_row;
            last = fold.last_row;
            if (how == FoldReveal.TOP) {
                last = int.min (fold.last_row, fold.first_row + REVEAL_STEP - 1);
            } else if (how == FoldReveal.BOTTOM) {
                first = int.max (fold.first_row, fold.last_row - REVEAL_STEP + 1);
            }
        }

        /**
         * Compute folds for side-by-side `DiffRow` lists.
         * Returns an empty list if there are no changed rows at all.
         */
        public static Gee.List<DiffFold> compute (
            Gee.List<DiffRow> rows,
            int context,
            int min_fold = DEFAULT_MIN_FOLD
        ) {
            var result = new Gee.ArrayList<DiffFold> ();
            if (rows.size == 0) {
                return result;
            }
            bool has_changes = false;
            foreach (var r in rows) {
                if (r.kind != DiffRowKind.CONTEXT) {
                    has_changes = true;
                    break;
                }
            }
            if (!has_changes) {
                return result;
            }

            int ctx = int.max (0, context);
            int min_len = int.max (1, min_fold);
            int i = 0;
            while (i < rows.size) {
                if (rows.get (i).kind != DiffRowKind.CONTEXT) {
                    i++;
                    continue;
                }
                int a = i;
                while (i < rows.size && rows.get (i).kind == DiffRowKind.CONTEXT) {
                    i++;
                }
                int b = i - 1;
                int keep_top = (a == 0) ? 0 : ctx;
                int keep_bottom = (b == rows.size - 1) ? 0 : ctx;
                int fold_first = a + keep_top;
                int fold_last = b - keep_bottom;
                if (fold_last - fold_first + 1 >= min_len) {
                    result.add (new DiffFold (fold_first, fold_last));
                }
            }
            return result;
        }

        /**
         * Compute folds for unified diff text. Only lines starting with `' '` are context;
         * `@@` hunk headers and `\ No newline` markers break runs and are never folded.
         * Returns an empty list if there are no `+` / `-` lines.
         */
        public static Gee.List<DiffFold> compute_unified (
            string unified_text,
            int context,
            int min_fold = DEFAULT_MIN_FOLD
        ) {
            var result = new Gee.ArrayList<DiffFold> ();
            if (unified_text.length == 0) {
                return result;
            }
            string[] lines = unified_text.split ("\n");
            int count = unified_text.has_suffix ("\n") ? lines.length - 1 : lines.length;
            if (count <= 0) {
                return result;
            }

            bool has_changes = false;
            for (int k = 0; k < count; k++) {
                if (lines[k].has_prefix ("+") || lines[k].has_prefix ("-")) {
                    has_changes = true;
                    break;
                }
            }
            if (!has_changes) {
                return result;
            }

            int ctx = int.max (0, context);
            int min_len = int.max (1, min_fold);
            int i = 0;
            while (i < count) {
                if (!lines[i].has_prefix (" ")) {
                    i++;
                    continue;
                }
                int a = i;
                while (i < count && lines[i].has_prefix (" ")) {
                    i++;
                }
                int b = i - 1;
                bool at_top = (a == 0) || lines[a - 1].has_prefix ("@@");
                bool at_bottom = (b == count - 1) || lines[b + 1].has_prefix ("@@") || lines[b + 1].has_prefix ("\\");
                int keep_top = at_top ? 0 : ctx;
                int keep_bottom = at_bottom ? 0 : ctx;
                int fold_first = a + keep_top;
                int fold_last = b - keep_bottom;
                if (fold_last - fold_first + 1 >= min_len) {
                    result.add (new DiffFold (fold_first, fold_last));
                }
            }
            return result;
        }
    }
}
