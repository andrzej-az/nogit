using NoGit.Core;

namespace NoGit.ViewModels {

    /** One changed file of a commit or working tree/index entry. */
    public class FileRow : GLib.Object {
        public FileChange change { get; construct; }
        public WorkingFileRow? working_row { get; construct; default = null; }
        public uint position { get; set; }

        public string path { owned get { return change.path; } }
        public string row_key { owned get { return working_row != null ? working_row.row_key : path; } }
        public string name { owned get { return GLib.Path.get_basename (change.path); } }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (change.path);
                return dir == "." ? "" : dir;
            }
        }
        /** "Modified", "Added", "Deleted", "Renamed", "Copied", "Type changed", "Conflict", "Staged", "Untracked". */
        public string state_text {
            owned get {
                return working_row != null ? working_row.state_text : FilesPanelViewModel.state_label (change.kind);
            }
        }
        /** State name for icons / CSS (see Format.file_state). */
        public string state_key {
            owned get {
                if (working_row != null && working_row.is_untracked) {
                    return "untracked";
                }
                return FilesPanelViewModel.state_key_of (change.kind);
            }
        }

        public FileRow (FileChange change) {
            Object (change: change);
        }

        public FileRow.for_working (FileChange change, WorkingFileRow working_row) {
            Object (change: change, working_row: working_row);
        }
    }

    /**
     * Changed files of the selected commit or working tree/index, with a name filter. The first
     * file is selected when the list changes (if the previous selection is gone).
     */
    public class FilesPanelViewModel : ViewModel {
        public const int MAX_LIST_ROWS = 200;

        public GLib.ListStore files { get; private set; }
        public string filter_text { get; set; default = ""; }
        public FileRow? selected { get; set; }
        /** Commit the files belong to (null when nothing or working tree is shown). */
        public Oid? commit_oid { get; private set; }
        public bool is_working_tree { get; private set; default = false; }
        public uint total_count { get; private set; default = 0; }
        /** Matching files omitted from `files` by `MAX_LIST_ROWS` (computed after filtering). */
        public uint hidden_count { get; private set; default = 0; }
        public string hidden_text { get; private set; default = ""; }
        /** Selected when the previously selected file is not in the list (scoped log: its file). */
        public string? preferred_path { get; set; default = null; }

        private Gee.List<FileChange> changes = new Gee.ArrayList<FileChange> ();
        private Gee.List<WorkingFileRow> working_rows = new Gee.ArrayList<WorkingFileRow> ();

        construct {
            files = new GLib.ListStore (typeof (FileRow));
            notify["filter-text"].connect (on_filter_changed);
        }

        internal static bool path_matches_scope (string? p, string? scope_path) {
            if (p == null) {
                return false;
            }
            if (scope_path == null || p == scope_path) {
                return true;
            }
            string prefix = scope_path.has_suffix ("/") ? scope_path : scope_path + "/";
            return p.has_prefix (prefix);
        }

        public void show_changes (Oid? commit, Gee.List<FileChange>? list) {
            commit_oid = commit;
            is_working_tree = false;
            working_rows.clear ();
            changes = list ?? new Gee.ArrayList<FileChange> ();
            total_count = changes.size;
            rebuild ();
        }

        public void show_working_status (StatusSnapshot? status, string? scope_path = null) {
            commit_oid = null;
            is_working_tree = true;
            changes = new Gee.ArrayList<FileChange> ();
            working_rows.clear ();
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    if (scope_path != null && !path_matches_scope (e.path, scope_path)
                        && !path_matches_scope (e.orig_path, scope_path)) {
                        continue;
                    }
                    if (e.staged && e.conflict == ConflictKind.NONE) {
                        working_rows.add (new WorkingFileRow (e, true));
                    }
                    if (e.unstaged || e.conflict != ConflictKind.NONE) {
                        working_rows.add (new WorkingFileRow (e, false));
                    }
                }
            }
            total_count = working_rows.size;
            rebuild ();
        }

        private void on_filter_changed () {
            rebuild ();
        }

        private void rebuild () {
            string needle = filter_text.strip ().casefold ();
            string? keep = selected != null ? selected.row_key : null;
            var items = new Gee.ArrayList<GLib.Object> ();
            FileRow? reselect = null;
            FileRow? preferred = null;
            uint cut = 0;
            if (is_working_tree) {
                foreach (var wr in working_rows) {
                    if (needle != "" && !(needle in wr.path.casefold ())) {
                        continue;
                    }
                    if (items.size >= MAX_LIST_ROWS) {
                        cut++;
                        continue;
                    }
                    var ch = new FileChange (
                        change_kind_for (wr.status),
                        wr.path,
                        wr.old_path,
                        wr.entry.similarity > 0 ? wr.entry.similarity : 0,
                        0, 0, false, "", "",
                        wr.entry.path_bytes,
                        wr.entry.orig_path_bytes
                    );
                    var row = new FileRow.for_working (ch, wr);
                    row.position = (uint) items.size;
                    if (keep != null && row.row_key == keep) {
                        reselect = row;
                    }
                    if (preferred == null && preferred_path != null
                        && (wr.path == preferred_path || wr.old_path == preferred_path)) {
                        preferred = row;
                    }
                    items.add (row);
                }
            } else {
                foreach (var ch in changes) {
                    if (needle != "" && !(needle in ch.path.casefold ())) {
                        continue;
                    }
                    if (items.size >= MAX_LIST_ROWS) {
                        cut++;
                        continue;
                    }
                    var row = new FileRow (ch);
                    row.position = (uint) items.size;
                    if (keep != null && row.row_key == keep) {
                        reselect = row;
                    }
                    if (preferred == null && preferred_path != null
                        && (ch.path == preferred_path || ch.old_path == preferred_path)) {
                        preferred = row;
                    }
                    items.add (row);
                }
            }
            files.splice (0, files.get_n_items (), items.to_array ());
            hidden_count = cut;
            hidden_text = cut == 0 ? "" : "%u more %s — use the filter".printf (cut, cut == 1 ? "file" : "files");
            selected = reselect ?? preferred ?? (items.size > 0 ? (FileRow) items.get (0) : null);
        }

        private static ChangeKind change_kind_for (FileStatus s) {
            switch (s) {
                case FileStatus.ADDED:
                case FileStatus.UNTRACKED:
                    return ChangeKind.ADDED;
                case FileStatus.DELETED:
                    return ChangeKind.DELETED;
                case FileStatus.RENAMED:
                    return ChangeKind.RENAMED;
                case FileStatus.COPIED:
                    return ChangeKind.COPIED;
                case FileStatus.TYPE_CHANGED:
                    return ChangeKind.TYPE_CHANGED;
                case FileStatus.UNMERGED:
                    return ChangeKind.UNMERGED;
                default:
                    return ChangeKind.MODIFIED;
            }
        }

        public static string state_label (ChangeKind kind) {
            switch (kind) {
                case ChangeKind.ADDED: return "Added";
                case ChangeKind.DELETED: return "Deleted";
                case ChangeKind.RENAMED: return "Renamed";
                case ChangeKind.COPIED: return "Copied";
                case ChangeKind.TYPE_CHANGED: return "Type changed";
                case ChangeKind.UNMERGED: return "Conflict";
                default: return "Modified";
            }
        }

        public static string state_key_of (ChangeKind kind) {
            switch (kind) {
                case ChangeKind.ADDED: return "added";
                case ChangeKind.COPIED: return "added";
                case ChangeKind.DELETED: return "removed";
                case ChangeKind.RENAMED: return "renamed";
                case ChangeKind.UNMERGED: return "conflict";
                default: return "modified";
            }
        }
    }
}
