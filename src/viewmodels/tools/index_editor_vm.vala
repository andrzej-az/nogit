using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * One row of the Index Editor's three aligned panes. A pane without a line here has number -1
     * and null text. `staged_kind` is the change between HEAD and the index, `unstaged_kind` the
     * change between the index and the working tree.
     */
    public class IndexRow : GLib.Object {
        public int head_no;
        public string? head_text;
        public int index_no;
        public string? index_text;
        public int wt_no;
        public string? wt_text;
        public DiffRowKind staged_kind;
        public DiffRowKind unstaged_kind;

        public IndexRow (int head_no, string? head_text, int index_no, string? index_text,
                         int wt_no, string? wt_text, DiffRowKind staged_kind, DiffRowKind unstaged_kind) {
            this.head_no = head_no;
            this.head_text = head_text;
            this.index_no = index_no;
            this.index_text = index_text;
            this.wt_no = wt_no;
            this.wt_text = wt_text;
            this.staged_kind = staged_kind;
            this.unstaged_kind = unstaged_kind;
        }
    }

    /**
     * Index Editor (read side): HEAD | Index | Working Tree of one file, aligned on the index
     * lines. Staged blocks (HEAD vs. index) feed the left ribbons, unstaged blocks (index vs.
     * working tree) the right ones. Editing and hunk staging arrive in Stage 5.
     */
    public class IndexEditorViewModel : RepositoryViewModel {
        public FileTarget? target { get; construct; }
        public SettingsService settings { get; construct; }
        public Gee.List<IndexRow> rows { get; private set; }
        /** Staged blocks over `rows` (left ribbons); kinds as in DiffBlock. */
        public Gee.List<DiffBlock> staged_blocks { get; private set; }
        /** Unstaged blocks over `rows` (right ribbons). */
        public Gee.List<DiffBlock> unstaged_blocks { get; private set; }
        public string window_title { get; private set; default = "Index Editor"; }
        /** "2 staged · 1 unstaged hunk", "No changes". */
        public string summary_text { get; private set; default = ""; }
        public string head_id { get; private set; default = ""; }
        /** Shown instead of the panes (no file, binary, not in the index). */
        public string? notice { get; private set; }

        public signal void rows_changed ();

        private GLib.Cancellable? load_cancel = null;

        public IndexEditorViewModel (RepositorySession session, SettingsService settings, FileTarget? target) {
            Object (session: session, settings: settings, target: target);
        }

        construct {
            rows = new Gee.ArrayList<IndexRow> ();
            staged_blocks = new Gee.ArrayList<DiffBlock> ();
            unstaged_blocks = new Gee.ArrayList<DiffBlock> ();
            window_title = target != null ? "Index Editor — " + target.name : "Index Editor";
            reload.begin ();
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            base.dispose_vm ();
        }

        protected override void on_status_changed () {
            reload.begin ();
        }

        protected override void on_head_changed () {
            reload.begin ();
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            head_id = (session.head != null && session.head.oid != null) ? session.head.oid.short_hex () : "";
            if (target == null) {
                set_result (new Gee.ArrayList<IndexRow> (), "Open the Index Editor for a file of the working tree");
                return;
            }
            if (target.untracked) {
                set_result (new Gee.ArrayList<IndexRow> (), "%s is not in the index (untracked)".printf (target.path));
                return;
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            busy = true;
            try {
                var staged = yield diff_rows (DiffKind.INDEX_VS_HEAD, cancel);
                var unstaged = yield diff_rows (DiffKind.WORKTREE_VS_INDEX, cancel);
                if (staged == null || unstaged == null) {
                    // No changes on a side: that side is the index content on both of its panes.
                    var bytes = yield session.backend.read_blob (session.info, new BlobSpec (BlobKind.INDEX, target.path), cancel);
                    string? text = DiffAlign.text_of (bytes);
                    if (text == null) {
                        set_result (new Gee.ArrayList<IndexRow> (), "Binary file");
                        busy = false;
                        return;
                    }
                    var same = DiffAlign.context_rows (text);
                    staged = staged ?? same;
                    unstaged = unstaged ?? same;
                }
                if (cancel.is_cancelled ()) {
                    return;
                }
                set_result (merge (staged, unstaged), null);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                    set_result (new Gee.ArrayList<IndexRow> (), e.message);
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
        }

        /* Aligned rows of one diff of the file, or null when it has no changes. */
        private async Gee.List<DiffRow>? diff_rows (DiffKind kind, GLib.Cancellable cancel) throws GLib.Error {
            var spec = new DiffSpec ();
            spec.kind = kind;
            spec.paths.add (target.path);
            spec.context_lines = ChangesPanelViewModel.FULL_CONTEXT;
            spec.max_bytes = (uint64) settings.max_diff_bytes;
            var diffs = yield session.backend.diff (session.info, spec, cancel);
            foreach (var fd in diffs) {
                if (fd.new_path == target.path || fd.old_path == target.path) {
                    if (fd.binary) {
                        throw new GLib.IOError.INVALID_DATA ("Binary file");
                    }
                    return fd.hunks.size > 0 ? DiffAlign.rows_of (fd) : null;
                }
            }
            return null;
        }

        /*
         * Joins HEAD→index rows (left = HEAD, right = index) and index→working tree rows
         * (left = index, right = working tree) on the index lines both walk in order.
         */
        public static Gee.List<IndexRow> merge (Gee.List<DiffRow> staged, Gee.List<DiffRow> unstaged) {
            var result = new Gee.ArrayList<IndexRow> ();
            int a = 0;
            int b = 0;
            while (a < staged.size || b < unstaged.size) {
                DiffRow? sa = a < staged.size ? staged.get (a) : null;
                DiffRow? ub = b < unstaged.size ? unstaged.get (b) : null;
                if (sa != null && (sa.right_text == null || ub == null)) {
                    // Only in HEAD (removed from the index), or the other side ran out.
                    result.add (new IndexRow (sa.left_no, sa.left_text, sa.right_no, sa.right_text, -1, null,
                                              sa.kind, DiffRowKind.CONTEXT));
                    a++;
                } else if (ub != null && (ub.left_text == null || sa == null)) {
                    // Only in the working tree (added after the index).
                    result.add (new IndexRow (-1, null, ub.left_no, ub.left_text, ub.right_no, ub.right_text,
                                              DiffRowKind.CONTEXT, ub.kind));
                    b++;
                } else {
                    result.add (new IndexRow (sa.left_no, sa.left_text, sa.right_no, sa.right_text,
                                              ub.right_no, ub.right_text, sa.kind, ub.kind));
                    a++;
                    b++;
                }
            }
            return result;
        }

        private void set_result (Gee.List<IndexRow> new_rows, string? new_notice) {
            rows = new_rows;
            var staged_view = new Gee.ArrayList<DiffRow> ();
            var unstaged_view = new Gee.ArrayList<DiffRow> ();
            foreach (var r in new_rows) {
                staged_view.add (new DiffRow (r.staged_kind, 0, null, 0, null));
                unstaged_view.add (new DiffRow (r.unstaged_kind, 0, null, 0, null));
            }
            staged_blocks = DiffAlign.compute_blocks (staged_view);
            unstaged_blocks = DiffAlign.compute_blocks (unstaged_view);
            notice = new_notice;
            int s = staged_blocks.size;
            int u = unstaged_blocks.size;
            if (new_notice != null) {
                summary_text = "";
            } else if (s == 0 && u == 0) {
                summary_text = "No changes";
            } else {
                summary_text = "%d staged · %d unstaged %s".printf (s, u, (s + u) == 1 ? "hunk" : "hunks");
            }
            rows_changed ();
        }
    }
}
