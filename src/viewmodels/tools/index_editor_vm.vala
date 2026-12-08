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
        public Gee.List<LineRef> staged_refs;
        public Gee.List<LineRef> unstaged_refs;

        public IndexRow (int head_no, string? head_text, int index_no, string? index_text,
                         int wt_no, string? wt_text, DiffRowKind staged_kind, DiffRowKind unstaged_kind,
                         Gee.List<LineRef>? staged_refs = null, Gee.List<LineRef>? unstaged_refs = null) {
            this.head_no = head_no;
            this.head_text = head_text;
            this.index_no = index_no;
            this.index_text = index_text;
            this.wt_no = wt_no;
            this.wt_text = wt_text;
            this.staged_kind = staged_kind;
            this.unstaged_kind = unstaged_kind;
            var sr = new Gee.ArrayList<LineRef> ();
            if (staged_refs != null) {
                sr.add_all (staged_refs);
            }
            this.staged_refs = sr.read_only_view;
            var ur = new Gee.ArrayList<LineRef> ();
            if (unstaged_refs != null) {
                ur.add_all (unstaged_refs);
            }
            this.unstaged_refs = ur.read_only_view;
        }
    }

    /**
     * Index Editor: HEAD | Index | Working Tree of one file, aligned on the index lines.
     * Supports plain-text editing of the Index entry (Stage 5.5) and partial hunk/line stage,
     * unstage, and revert via PatchBuilder.
     */
    public class IndexEditorViewModel : RepositoryViewModel, EditableBufferModel, DirtyClosable {
        public FileTarget? target { get; construct; }
        public SettingsService settings { get; construct; }
        public Gee.List<IndexRow> rows { get; private set; }
        /** Staged blocks over `rows` (left ribbons); kinds as in DiffBlock. */
        public Gee.List<DiffBlock> staged_blocks { get; private set; }
        /** Unstaged blocks over `rows` (right ribbons). */
        public Gee.List<DiffBlock> unstaged_blocks { get; private set; }
        public string window_title { get; private set; default = ""; }
        /** "2 staged · 1 unstaged hunk", "No changes". */
        public string summary_text { get; private set; default = ""; }
        public string head_id { get; private set; default = ""; }
        /** Shown instead of the panes (no file, binary, not in the index). */
        public string? notice { get; private set; }

        public bool ignore_whitespace { get; set; default = false; }
        public bool can_edit { get; private set; default = false; }
        public bool editing { get; private set; default = false; }
        public bool dirty { get; private set; default = false; }
        public bool can_save { get; private set; default = false; }
        public bool saving { get; private set; default = false; }
        public string editable_text { get; set; default = ""; }
        public string? edit_error { get; private set; default = null; }

        public int current_staged_block { get; private set; default = -1; }
        public int current_unstaged_block { get; private set; default = -1; }
        public bool can_stage_hunk { get; private set; default = false; }
        public bool can_unstage_hunk { get; private set; default = false; }
        public bool can_revert_hunk { get; private set; default = false; }

        public signal void rows_changed ();
        public signal void scroll_to_row (int row);
        public signal void refused (string title, string message);
        public signal void edit_content_loaded (string text);

        private string base_title = "";
        private EditBufferState edit_state = new EditBufferState ();
        private EditTextProviderBox? text_provider_box = null;
        private string? loaded_oid = null;
        private bool internal_text_sync = false;
        private FileDiff? staged_diff = null;
        private FileDiff? unstaged_diff = null;
        private int cursor_row = -1;
        private GLib.Cancellable? load_cancel = null;
        private RepositoryOperations? ops = null;
        private ulong ops_sig = 0;
        private ulong ws_sig = 0;
        private ulong text_sig = 0;

        public IndexEditorViewModel (RepositorySession session, SettingsService settings, FileTarget? target) {
            Object (session: session, settings: settings, target: target);
        }

        construct {
            rows = new Gee.ArrayList<IndexRow> ();
            staged_blocks = new Gee.ArrayList<DiffBlock> ();
            unstaged_blocks = new Gee.ArrayList<DiffBlock> ();
            base_title = target != null ? _("Index Editor — %s").printf (target.name) : _("Index Editor");
            window_title = base_title;
            ignore_whitespace = settings.diff_whitespace != DiffWhitespace.NONE;
            ops = session.operations;
            if (ops != null) {
                ops_sig = ops.notify["busy"].connect (update_capabilities);
            }
            ws_sig = notify["ignore-whitespace"].connect (on_ignore_ws_changed);
            text_sig = notify["editable-text"].connect (on_editable_text_changed);
            add_command ("next_change").activate.connect (() => next_change ());
            add_command ("prev_change").activate.connect (() => prev_change ());
            reload.begin ();
        }

        public override void dispose_vm () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            if (ops_sig != 0 && ops != null) {
                ops.disconnect (ops_sig);
                ops_sig = 0;
                ops = null;
            }
            if (ws_sig != 0) {
                disconnect (ws_sig);
                ws_sig = 0;
            }
            if (text_sig != 0) {
                disconnect (text_sig);
                text_sig = 0;
            }
            base.dispose_vm ();
        }

        public bool is_dirty () {
            return dirty;
        }

        public string dirty_target_name () {
            return target != null ? target.path : "index entry";
        }

        public void discard_edits () {
            stop_editing ();
        }

        public void set_buffer_text_provider (owned EditTextProvider? provider) {
            text_provider_box = (provider == null) ? null : new EditTextProviderBox ((owned) provider);
        }

        public void set_buffer_dirty (bool is_dirty) {
            if (edit_state.mark_dirty (is_dirty)) {
                edit_error = null;
                sync_edit_properties ();
            }
        }

        private string current_buffer_text () {
            if (text_provider_box != null) {
                return text_provider_box.provider () ?? "";
            }
            return editable_text;
        }

        private void set_editable_text_internal (string value) {
            internal_text_sync = true;
            editable_text = value;
            internal_text_sync = false;
        }

        private StatusEntry? status_entry_for_target () {
            if (target == null || session.status == null) {
                return null;
            }
            foreach (var e in session.status.entries) {
                if (e.path == target.path) {
                    return e;
                }
            }
            return null;
        }

        private string? blocked_index_notice () {
            if (target == null) {
                return "Open the Index Editor for a file of the working tree";
            }
            if (target.untracked) {
                return "%s is not in the index (untracked)".printf (target.path);
            }
            var e = status_entry_for_target ();
            if (e != null) {
                if (e.conflict != ConflictKind.NONE) {
                    return "Resolve the conflict first (Conflict Solver)";
                }
                if (e.index_status == FileStatus.DELETED) {
                    return "Deleted in the index";
                }
            }
            return null;
        }

        protected override void on_status_changed () {
            reload.begin ();
        }

        protected override void on_head_changed () {
            reload.begin ();
        }

        private void on_ignore_ws_changed () {
            settings.diff_whitespace = ignore_whitespace ? DiffWhitespace.IGNORE_ALL : DiffWhitespace.NONE;
            reload.begin ();
        }

        private void on_editable_text_changed () {
            if (internal_text_sync) {
                return;
            }
            if (edit_state.update_text (editable_text)) {
                edit_error = null;
                sync_edit_properties ();
            }
        }

        private void sync_edit_properties () {
            editing = edit_state.editing;
            dirty = edit_state.dirty;
            saving = edit_state.saving;
            window_title = EditBufferState.format_title (base_title, dirty);
            update_capabilities ();
        }

        private void update_capabilities () {
            bool op_busy = (ops != null && ops.busy);
            string? blocked = blocked_index_notice ();
            can_edit = (target != null && !target.untracked && notice == null && blocked == null);
            can_save = (ops != null && !op_busy && editing && dirty && !saving && target != null);

            bool staged_ok = (ops != null && !op_busy && !editing && notice == null &&
                staged_diff != null && !staged_diff.binary &&
                staged_diff.kind != ChangeKind.RENAMED && staged_blocks.size > 0);
            bool unstaged_ok = (ops != null && !op_busy && !editing && notice == null &&
                unstaged_diff != null && !unstaged_diff.binary &&
                unstaged_diff.kind != ChangeKind.RENAMED && unstaged_blocks.size > 0);

            can_unstage_hunk = staged_ok;
            can_stage_hunk = unstaged_ok;
            can_revert_hunk = unstaged_ok;
        }

        public async bool begin_edit () {
            return yield begin_edit_impl (false);
        }

        public async bool reload_edit_from_index () {
            return yield begin_edit_impl (true);
        }

        private async bool begin_edit_impl (bool force_reload) {
            string? blocked = blocked_index_notice ();
            if (blocked != null) {
                edit_error = blocked;
                refused ("Cannot Edit Index Entry", blocked);
                return false;
            }
            if (notice != null) {
                edit_error = notice;
                refused ("Cannot Edit Index Entry", notice);
                return false;
            }
            if (editing && !force_reload) {
                return true;
            }
            edit_error = null;
            var cancel = new GLib.Cancellable ();
            try {
                string? oid_after;
                var bytes = yield read_index_consistent (cancel, out oid_after);
                unowned uint8[] data = bytes.get_data ();
                if ((int64) data.length > settings.max_diff_bytes) {
                    edit_error = "File is too large to edit in the viewer (exceeds %d bytes).".printf (settings.max_diff_bytes);
                    refused ("Cannot Edit File", edit_error);
                    return false;
                }
                if (EditBufferState.is_binary_data (data)) {
                    edit_error = "Binary file cannot be edited.";
                    refused ("Cannot Edit File", edit_error);
                    return false;
                }
                string? text;
                if (!EditBufferState.decode_utf8 (data, out text) || text == null) {
                    edit_error = "Only UTF-8 text files can be edited";
                    refused ("Cannot Edit File", edit_error);
                    return false;
                }
                loaded_oid = oid_after;
                edit_state.begin_with (text);
                set_editable_text_internal (text);
                sync_edit_properties ();
                buffer_loaded (text);
                edit_content_loaded (text);
                return true;
            } catch (GLib.Error e) {
                edit_error = e.message;
                refused ("Cannot Edit Index Entry", e.message);
                return false;
            }
        }

        /*
         * The staged blob of the target and its oid, read so they belong together: the oid is read
         * before and after the blob and must match (the index may change in between). The
         * lost-update guard then compares against the version the buffer really holds.
         */
        private async GLib.Bytes read_index_consistent (GLib.Cancellable? cancel, out string? oid) throws GLib.Error {
            for (int attempt = 0; ; attempt++) {
                string? before = yield session.backend.index_entry_oid (session.info, target.path, cancel);
                var bytes = yield session.backend.read_blob (session.info, new BlobSpec (BlobKind.INDEX, target.path), cancel);
                string? after = yield session.backend.index_entry_oid (session.info, target.path, cancel);
                if (before == after) {
                    oid = after;
                    return bytes;
                }
                if (attempt == 2) {
                    throw new GitError.CONFLICT ("The staged content of %s keeps changing; try again.", target.path);
                }
            }
        }

        public void stop_editing () {
            bool was_editing = edit_state.editing || dirty;
            edit_state.end_editing ();
            loaded_oid = null;
            set_editable_text_internal ("");
            edit_error = null;
            sync_edit_properties ();
            if (was_editing) {
                reload.begin ();
            }
        }

        public async OpOutcome? save () {
            if (!can_save || target == null || ops == null) {
                return null;
            }
            edit_state.saving = true;
            edit_error = null;
            sync_edit_properties ();

            string saved_snapshot = current_buffer_text ();
            var outcome = yield ops.write_index_entry (target.path, new GLib.Bytes (saved_snapshot.data), loaded_oid, true);
            edit_state.saving = false;
            if (outcome.ok) {
                string actual = saved_snapshot;
                try {
                    string? stored_oid;
                    var stored = yield read_index_consistent (null, out stored_oid);
                    string? decoded;
                    if (EditBufferState.decode_utf8 (stored.get_data (), out decoded) && decoded != null) {
                        actual = decoded;
                    }
                    loaded_oid = stored_oid;
                } catch (GLib.Error _e) {
                }
                edit_state.mark_saved (actual);
                set_editable_text_internal (actual);
                buffer_saved (actual);
                sync_edit_properties ();
                yield reload ();
            } else {
                edit_error = outcome.error != null ? outcome.error.message : "Failed to save index entry";
                sync_edit_properties ();
            }
            return outcome;
        }

        public async void reload () {
            if (load_cancel != null) {
                load_cancel.cancel ();
            }
            head_id = (session.head != null && session.head.oid != null) ? session.head.oid.short_hex () : "";
            string? blocked = blocked_index_notice ();
            if (blocked != null) {
                staged_diff = null;
                unstaged_diff = null;
                set_result (new Gee.ArrayList<IndexRow> (), blocked);
                busy = false;
                return;
            }
            var cancel = new GLib.Cancellable ();
            load_cancel = cancel;
            busy = true;
            try {
                FileDiff? sd;
                FileDiff? ud;
                var staged = yield diff_rows (DiffKind.INDEX_VS_HEAD, cancel, out sd);
                var unstaged = yield diff_rows (DiffKind.WORKTREE_VS_INDEX, cancel, out ud);
                if (staged == null || unstaged == null) {
                    // No changes on a side: that side is the index content on both of its panes.
                    var bytes = yield session.backend.read_blob (session.info, new BlobSpec (BlobKind.INDEX, target.path), cancel);
                    string? text = DiffAlign.text_of (bytes);
                    if (text == null) {
                        staged_diff = null;
                        unstaged_diff = null;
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
                staged_diff = sd;
                unstaged_diff = ud;
                set_result (merge (staged, unstaged), null);
                error_message = null;
            } catch (GLib.IOError.CANCELLED e) {
                return;
            } catch (GLib.Error e) {
                if (!cancel.is_cancelled ()) {
                    error_message = e.message;
                    staged_diff = null;
                    unstaged_diff = null;
                    set_result (new Gee.ArrayList<IndexRow> (), e.message);
                }
            }
            if (!cancel.is_cancelled ()) {
                busy = false;
            }
        }

        /* Aligned rows of one diff of the file, or null when it has no changes. */
        private async Gee.List<DiffRow>? diff_rows (DiffKind kind, GLib.Cancellable cancel, out FileDiff? matched) throws GLib.Error {
            matched = null;
            var spec = new DiffSpec ();
            spec.kind = kind;
            spec.paths.add (target.path);
            if (target.old_path != null && target.old_path != target.path) {
                spec.paths.add (target.old_path);
            }
            spec.context_lines = ChangesPanelViewModel.FULL_CONTEXT;
            spec.whitespace = ignore_whitespace ? DiffWhitespace.IGNORE_ALL : DiffWhitespace.NONE;
            spec.max_bytes = (uint64) settings.max_diff_bytes;
            var diffs = yield session.backend.diff (session.info, spec, cancel);
            foreach (var fd in diffs) {
                if (fd.new_path == target.path || fd.old_path == target.path) {
                    if (fd.binary) {
                        throw new GLib.IOError.INVALID_DATA ("Binary file");
                    }
                    if (fd.hunks.size > 0) {
                        matched = fd;
                        return DiffAlign.rows_of (fd);
                    }
                    return null;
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
                                              sa.kind, DiffRowKind.CONTEXT, sa.refs, null));
                    a++;
                } else if (ub != null && (ub.left_text == null || sa == null)) {
                    // Only in the working tree (added after the index).
                    result.add (new IndexRow (-1, null, ub.left_no, ub.left_text, ub.right_no, ub.right_text,
                                              DiffRowKind.CONTEXT, ub.kind, null, ub.refs));
                    b++;
                } else {
                    result.add (new IndexRow (sa.left_no, sa.left_text, sa.right_no, sa.right_text,
                                              ub.right_no, ub.right_text, sa.kind, ub.kind, sa.refs, ub.refs));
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
            current_staged_block = staged_blocks.size > 0
                ? (current_staged_block >= 0 ? current_staged_block : 0).clamp (0, staged_blocks.size - 1)
                : -1;
            current_unstaged_block = unstaged_blocks.size > 0
                ? (current_unstaged_block >= 0 ? current_unstaged_block : 0).clamp (0, unstaged_blocks.size - 1)
                : -1;
            notice = new_notice;
            int s = staged_blocks.size;
            int u = unstaged_blocks.size;
            if (new_notice != null) {
                summary_text = "";
            } else if (s == 0 && u == 0) {
                summary_text = _("No changes");
            } else {
                /* TRANSLATORS: %d staged hunks, %d unstaged hunks in Index Editor summary. */
                summary_text = ngettext ("%d staged · %d unstaged hunk", "%d staged · %d unstaged hunks", (ulong) (s + u)).printf (s, u);
            }
            update_capabilities ();
            rows_changed ();
        }

        public void next_change () {
            step_change (1);
        }

        public void prev_change () {
            step_change (-1);
        }

        private void step_change (int delta) {
            var stops = new Gee.TreeSet<int> ();
            foreach (var b in staged_blocks) {
                stops.add (b.first_row);
            }
            foreach (var b in unstaged_blocks) {
                stops.add (b.first_row);
            }
            if (stops.size == 0) {
                return;
            }
            var ordered = new Gee.ArrayList<int> ();
            ordered.add_all (stops);
            int target_row;
            if (delta > 0) {
                target_row = ordered.get (0);
                foreach (int r in ordered) {
                    if (r > cursor_row) {
                        target_row = r;
                        break;
                    }
                }
            } else {
                target_row = ordered.get (ordered.size - 1);
                for (int i = ordered.size - 1; i >= 0; i--) {
                    if (ordered.get (i) < cursor_row) {
                        target_row = ordered.get (i);
                        break;
                    }
                }
            }
            cursor_row = target_row;
            int s_idx = block_at_or_nearest (staged_blocks, target_row);
            if (s_idx >= 0) {
                current_staged_block = s_idx;
            }
            int u_idx = block_at_or_nearest (unstaged_blocks, target_row);
            if (u_idx >= 0) {
                current_unstaged_block = u_idx;
            }
            scroll_to_row (target_row);
        }

        private static int block_at_or_nearest (Gee.List<DiffBlock> list, int row) {
            for (int i = 0; i < list.size; i++) {
                var b = list.get (i);
                if (row >= b.first_row && row <= b.last_row) {
                    return i;
                }
            }
            return -1;
        }

        public int count_changed_lines (int first_row, int last_row, bool staged_side) {
            if (rows.size == 0) {
                return 0;
            }
            int lo = int.max (0, first_row);
            int hi = int.min (rows.size - 1, last_row);
            int n = 0;
            for (int i = lo; i <= hi; i++) {
                var r = rows.get (i);
                var kind = staged_side ? r.staged_kind : r.unstaged_kind;
                if (kind != DiffRowKind.CONTEXT) {
                    n++;
                }
            }
            return n;
        }

        public async OpOutcome? stage_block (int block_index) {
            if (block_index < 0 || block_index >= unstaged_blocks.size) {
                return null;
            }
            var b = unstaged_blocks.get (block_index);
            return yield stage_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? stage_rows (int first_row, int last_row) {
            return yield apply_side_rows (first_row, last_row, PatchDirection.STAGE);
        }

        public async OpOutcome? unstage_block (int block_index) {
            if (block_index < 0 || block_index >= staged_blocks.size) {
                return null;
            }
            var b = staged_blocks.get (block_index);
            return yield unstage_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? unstage_rows (int first_row, int last_row) {
            return yield apply_side_rows (first_row, last_row, PatchDirection.UNSTAGE);
        }

        public async OpOutcome? revert_block (int block_index) {
            if (block_index < 0 || block_index >= unstaged_blocks.size) {
                return null;
            }
            var b = unstaged_blocks.get (block_index);
            return yield revert_rows (b.first_row, b.last_row);
        }

        public async OpOutcome? revert_rows (int first_row, int last_row) {
            return yield apply_side_rows (first_row, last_row, PatchDirection.REVERT);
        }

        private async OpOutcome? apply_side_rows (int first_row, int last_row, PatchDirection dir) {
            bool staged_side = (dir == PatchDirection.UNSTAGE);
            FileDiff? fd = staged_side ? staged_diff : unstaged_diff;
            if (ops == null || ops.busy || editing || target == null || fd == null || notice != null) {
                return null;
            }
            int lo = int.max (0, first_row);
            int hi = int.min (rows.size - 1, last_row);
            if (lo > hi) {
                refused ("Cannot Apply Patch", "No changed lines selected.");
                return null;
            }

            var selected_refs = LineRef.new_set ();
            var old_lines = new Gee.HashSet<int> ();
            var new_lines = new Gee.HashSet<int> ();
            for (int i = lo; i <= hi; i++) {
                var r = rows.get (i);
                var kind = staged_side ? r.staged_kind : r.unstaged_kind;
                if (kind == DiffRowKind.CONTEXT) {
                    continue;
                }
                var row_refs = staged_side ? r.staged_refs : r.unstaged_refs;
                foreach (var lr in row_refs) {
                    selected_refs.add (lr);
                }
                int lno = staged_side ? r.head_no : r.index_no;
                int rno = staged_side ? r.index_no : r.wt_no;
                if (lno > 0) {
                    old_lines.add (lno);
                }
                if (rno > 0) {
                    new_lines.add (rno);
                }
            }
            if (selected_refs.size == 0) {
                refused ("Cannot Apply Patch", "No changed lines selected.");
                return null;
            }

            var prep = yield ChangesPanelViewModel.prepare_patch_for_selection (
                session, settings, fd,
                staged_side ? DiffKind.INDEX_VS_HEAD : DiffKind.WORKTREE_VS_INDEX,
                target.path, target.old_path,
                selected_refs, old_lines, new_lines,
                dir, ignore_whitespace
            );
            if (prep.patch == null) {
                if (prep.refused_message != null) {
                    error_message = prep.refused_message;
                    refused (prep.refused_title ?? "Cannot Apply Patch", prep.refused_message);
                }
                return null;
            }

            ApplyTarget apply_target = (dir == PatchDirection.REVERT) ? ApplyTarget.WORKTREE : ApplyTarget.INDEX;
            bool reverse = (dir == PatchDirection.UNSTAGE || dir == PatchDirection.REVERT);
            var outcome = yield ops.apply_patch (prep.patch, apply_target, reverse);
            if (!outcome.ok) {
                error_message = outcome.error != null ? outcome.error.message : "Patch failed to apply";
            }
            yield reload ();
            return outcome;
        }
    }
}
