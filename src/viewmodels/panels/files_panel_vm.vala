using NoGit.Core;

namespace NoGit.ViewModels {

    /** One changed file of a commit. */
    public class FileRow : GLib.Object {
        public FileChange change { get; construct; }
        public uint position { get; set; }

        public string path { owned get { return change.path; } }
        public string name { owned get { return GLib.Path.get_basename (change.path); } }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (change.path);
                return dir == "." ? "" : dir;
            }
        }
        /** "Modified", "Added", "Deleted", "Renamed", "Copied", "Type changed", "Conflict". */
        public string state_text { owned get { return FilesPanelViewModel.state_label (change.kind); } }
        /** State name for icons / CSS (see Format.file_state). */
        public string state_key { owned get { return FilesPanelViewModel.state_key_of (change.kind); } }

        public FileRow (FileChange change) {
            Object (change: change);
        }
    }

    /**
     * Changed files of the selected commit, with a name filter. The first file is selected when
     * the list changes (if the previous selection is gone).
     */
    public class FilesPanelViewModel : ViewModel {
        public const int MAX_LIST_ROWS = 200;

        public GLib.ListStore files { get; private set; }
        public string filter_text { get; set; default = ""; }
        public FileRow? selected { get; set; }
        /** Commit the files belong to (null when nothing is shown). */
        public Oid? commit_oid { get; private set; }
        public uint total_count { get; private set; default = 0; }
        /** Matching files omitted from `files` by `MAX_LIST_ROWS` (computed after filtering). */
        public uint hidden_count { get; private set; default = 0; }
        public string hidden_text { get; private set; default = ""; }
        /** Selected when the previously selected file is not in the list (scoped log: its file). */
        public string? preferred_path { get; set; default = null; }

        private Gee.List<FileChange> changes = new Gee.ArrayList<FileChange> ();

        construct {
            files = new GLib.ListStore (typeof (FileRow));
            notify["filter-text"].connect (on_filter_changed);
        }

        public void show_changes (Oid? commit, Gee.List<FileChange>? list) {
            commit_oid = commit;
            changes = list ?? new Gee.ArrayList<FileChange> ();
            total_count = changes.size;
            rebuild ();
        }

        private void on_filter_changed () {
            rebuild ();
        }

        private void rebuild () {
            string needle = filter_text.strip ().casefold ();
            string? keep = selected != null ? selected.path : null;
            var items = new Gee.ArrayList<GLib.Object> ();
            FileRow? reselect = null;
            FileRow? preferred = null;
            uint cut = 0;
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
                if (keep != null && ch.path == keep) {
                    reselect = row;
                }
                if (preferred == null && preferred_path != null
                    && (ch.path == preferred_path || ch.old_path == preferred_path)) {
                    preferred = row;
                }
                items.add (row);
            }
            files.splice (0, files.get_n_items (), items.to_array ());
            hidden_count = cut;
            hidden_text = cut == 0 ? "" : "%u more %s — use the filter".printf (cut, cut == 1 ? "file" : "files");
            selected = reselect ?? preferred ?? (items.size > 0 ? (FileRow) items.get (0) : null);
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
