using NoGit.Core;
using NoGit.Git;
using NoGit.Services;

namespace NoGit.ViewModels {

    /**
     * One unstaged file row in the Stage Changes dialog, with a check box.
     */
    public class StageFileRow : GLib.Object {
        public StatusEntry entry { get; construct; }
        public bool checked { get; set; }
        public uint position { get; set; }

        public string path { owned get { return entry.path; } }
        public string name { owned get { return GLib.Path.get_basename (entry.path); } }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (entry.path);
                return dir == "." ? "." : dir;
            }
        }
        public bool is_untracked { get { return entry.worktree_status == FileStatus.UNTRACKED; } }
        public bool is_conflict { get { return entry.conflict != ConflictKind.NONE; } }

        public string state_text {
            owned get {
                if (is_conflict) {
                    return "Conflict";
                }
                switch (entry.worktree_status) {
                    case FileStatus.UNTRACKED: return "Untracked";
                    case FileStatus.DELETED: return "Deleted";
                    case FileStatus.ADDED: return "Added";
                    case FileStatus.RENAMED: return "Renamed";
                    case FileStatus.TYPE_CHANGED: return "Type changed";
                    default: return "Modified";
                }
            }
        }

        public StageFileRow (StatusEntry entry, bool checked) {
            Object (entry: entry, checked: checked);
        }
    }

    /**
     * View model for the Stage Changes dialog (`stage_view`): lists unstaged files with
     * checkboxes, loads an inline unified diff preview for the selected file, and stages
     * the checked files.
     */
    public class StageDialogViewModel : RepositoryViewModel {
        public GLib.ListStore files { get; private set; }
        public StageFileRow? selected { get; set; }
        public uint total_count { get; private set; default = 0; }
        public uint checked_count { get; private set; default = 0; }
        public string count_text { get; private set; default = "0 of 0 files selected"; }
        /** Unstaged files left out of the list (same limit as the Working Tree lists). */
        public uint hidden_count { get; private set; default = 0; }
        public bool all_checked { get; private set; default = false; }
        public bool can_stage { get; private set; default = false; }
        public string preview_title { get; private set; default = "Inline Diff Preview"; }
        public string preview_diff { get; private set; default = ""; }

        private RepositoryOperations? ops = null;
        private string last_signature = "";
        private GLib.Cancellable? preview_cancel = null;
        private uint preview_generation = 0;

        public StageDialogViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            files = new GLib.ListStore (typeof (StageFileRow));
            ops = session.operations;
            if (ops != null) {
                ops.notify["busy"].connect (on_ops_busy_changed);
                busy = ops.busy;
            }
            notify["selected"].connect (on_selected_changed);
            sync_from_session ();
            update_counts ();
        }

        public override void dispose_vm () {
            if (preview_cancel != null) {
                preview_cancel.cancel ();
                preview_cancel = null;
            }
            if (ops != null) {
                ops.notify["busy"].disconnect (on_ops_busy_changed);
                ops = null;
            }
            base.dispose_vm ();
        }

        private void on_ops_busy_changed () {
            busy = ops != null && ops.busy;
            update_counts ();
        }

        protected override void on_status_changed () {
            rebuild ();
        }

        public void set_row_checked (StageFileRow row, bool is_checked) {
            if (row.checked == is_checked) {
                return;
            }
            row.checked = is_checked;
            update_counts ();
        }

        public void check_all (bool is_checked) {
            for (uint i = 0; i < files.get_n_items (); i++) {
                var r = (StageFileRow) files.get_item (i);
                r.checked = is_checked;
            }
            update_counts ();
        }

        public async OpOutcome? stage_checked () {
            if (ops == null || busy) {
                return null;
            }
            var paths = new Gee.ArrayList<string> ();
            for (uint i = 0; i < files.get_n_items (); i++) {
                var r = (StageFileRow) files.get_item (i);
                if (r.checked) {
                    paths.add (r.path);
                }
            }
            if (paths.size == 0) {
                return null;
            }
            var conflicted = new Gee.ArrayList<string> ();
            for (uint i = 0; i < files.get_n_items (); i++) {
                var r = (StageFileRow) files.get_item (i);
                if (r.checked && r.is_conflict) {
                    conflicted.add (r.path);
                }
            }
            if (conflicted.size > 0) {
                var marked = yield ConflictMarkers.files_with_markers (session, conflicted);
                if (marked.size > 0) {
                    refused ("Conflicts Not Resolved", ConflictMarkers.refusal_text (marked));
                    return null;
                }
            }
            return yield ops.stage (paths);
        }

        /** Staging was refused before running (conflict markers); the view tells the user. */
        public signal void refused (string title, string message);

        private void rebuild () {
            // A refresh without changes keeps the rows (and the user's check marks) as they are.
            string signature = signature_of (session.status);
            if (signature == last_signature) {
                return;
            }
            last_signature = signature;
            var checked_by_path = new Gee.HashMap<string, bool> ();
            for (uint i = 0; i < files.get_n_items (); i++) {
                var existing = (StageFileRow) files.get_item (i);
                checked_by_path.set (existing.path, existing.checked);
            }
            string? keep_path = selected != null ? selected.path : null;

            var items = new Gee.ArrayList<GLib.Object> ();
            StageFileRow? reselect = null;
            uint hidden = 0;
            if (session.status != null) {
                foreach (var e in session.status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    bool in_worktree = e.worktree_status != FileStatus.UNMODIFIED || e.conflict != ConflictKind.NONE;
                    if (!in_worktree) {
                        continue;
                    }
                    if (items.size >= WorkingTreeViewModel.MAX_LIST_ROWS) {
                        hidden++;
                        continue;
                    }
                    bool chk = checked_by_path.has_key (e.path)
                        ? checked_by_path.get (e.path)
                        : (e.worktree_status != FileStatus.UNTRACKED && e.conflict == ConflictKind.NONE);
                    var row = new StageFileRow (e, chk);
                    row.position = (uint) items.size;
                    items.add (row);
                    if (keep_path != null && e.path == keep_path) {
                        reselect = row;
                    }
                }
            }
            files.splice (0, files.get_n_items (), items.to_array ());
            hidden_count = hidden;
            if (reselect == null && items.size > 0) {
                reselect = (StageFileRow) items.get (0);
            }
            selected = reselect;
            update_counts ();
        }

        private void update_counts () {
            uint total = files.get_n_items ();
            uint chk = 0;
            for (uint i = 0; i < total; i++) {
                if (((StageFileRow) files.get_item (i)).checked) {
                    chk++;
                }
            }
            total_count = total;
            checked_count = chk;
            all_checked = total > 0 && chk == total;
            can_stage = !busy && chk > 0;
            count_text = "%u of %u %s selected".printf (
                chk, total, total == 1 ? "file" : "files"
            );
            if (hidden_count > 0) {
                count_text += " (%u more not listed)".printf (hidden_count);
            }
        }

        private static string signature_of (StatusSnapshot? status) {
            if (status == null) {
                return "(none)";
            }
            var sb = new GLib.StringBuilder ();
            foreach (var e in status.entries) {
                sb.append (e.path).append_printf ("\x1e%d%d%d\x1f", (int) e.index_status,
                                                  (int) e.worktree_status, (int) e.conflict);
            }
            return sb.str;
        }

        private void on_selected_changed () {
            if (preview_cancel != null) {
                preview_cancel.cancel ();
                preview_cancel = null;
            }
            preview_generation++;
            uint gen = preview_generation;
            var row = selected;
            if (row == null) {
                preview_title = "Inline Diff Preview";
                preview_diff = "";
                return;
            }
            preview_title = "Inline Diff Preview — %s".printf (row.path);
            preview_cancel = new GLib.Cancellable ();
            load_preview.begin (row, gen, preview_cancel);
        }

        private async void load_preview (StageFileRow row, uint gen, GLib.Cancellable c) {
            try {
                string text = "";
                if (row.is_untracked) {
                    var bytes = yield session.backend.read_blob (
                        session.info,
                        new BlobSpec (BlobKind.WORKTREE, row.path),
                        c
                    );
                    text = format_added_blob (bytes);
                } else {
                    var spec = new DiffSpec ();
                    spec.kind = DiffKind.WORKTREE_VS_INDEX;
                    spec.paths.add (row.path);
                    var diffs = yield session.backend.diff (session.info, spec, c);
                    if (diffs.size > 0) {
                        text = format_file_diff (diffs.get (0));
                    }
                }
                if (gen == preview_generation && !c.is_cancelled ()) {
                    preview_diff = text;
                }
            } catch (GLib.IOError.CANCELLED e) {
                // Superseded by newer selection.
            } catch (GLib.Error e) {
                if (gen == preview_generation && !c.is_cancelled ()) {
                    preview_diff = "";
                }
            }
        }

        private static string format_file_diff (FileDiff fd) {
            if (fd.binary) {
                return "Binary file differs";
            }
            var sb = new GLib.StringBuilder ();
            foreach (var h in fd.hunks) {
                if (sb.len > 0) {
                    sb.append_c ('\n');
                }
                sb.append_printf ("@@ -%d,%d +%d,%d @@%s\n",
                                  h.old_start, h.old_count, h.new_start, h.new_count,
                                  h.header != "" ? " " + h.header : "");
                foreach (var ln in h.lines) {
                    switch (ln.kind) {
                        case DiffLineKind.ADDED:
                            sb.append_c ('+');
                            sb.append (ln.text);
                            sb.append_c ('\n');
                            break;
                        case DiffLineKind.REMOVED:
                            sb.append_c ('-');
                            sb.append (ln.text);
                            sb.append_c ('\n');
                            break;
                        case DiffLineKind.CONTEXT:
                            sb.append_c (' ');
                            sb.append (ln.text);
                            sb.append_c ('\n');
                            break;
                        case DiffLineKind.NO_NEWLINE_MARKER:
                            sb.append (ln.text);
                            sb.append_c ('\n');
                            break;
                    }
                }
            }
            return sb.str.chomp ();
        }

        private static string format_added_blob (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            if (data.length == 0) {
                return "";
            }
            foreach (uint8 b in data) {
                if (b == 0) {
                    return "Binary file";
                }
            }
            string raw = ((string) data).make_valid ((ssize_t) data.length);
            string trimmed = raw.has_suffix ("\n") ? raw.substring (0, raw.length - 1) : raw;
            string[] lines = trimmed == "" ? new string[] {} : trimmed.split ("\n");
            var sb = new GLib.StringBuilder ();
            sb.append_printf ("@@ -0,0 +1,%d @@\n", lines.length);
            foreach (unowned string line in lines) {
                sb.append_c ('+');
                sb.append (line);
                sb.append_c ('\n');
            }
            return sb.str.chomp ();
        }
    }
}
