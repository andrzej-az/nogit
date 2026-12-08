using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * The file a tool window (Compare, Blame, Index Editor, scoped log) opens for: a file of a
     * commit (`commit` set) or of the working tree (`commit` null; `staged` when picked from the
     * staged list).
     */
    public class FileTarget : GLib.Object {
        public string path { get; construct; }
        public string? old_path { get; construct; }
        public Oid? commit { get; private set; }
        public bool staged { get; construct; }
        public bool untracked { get; construct; }
        public int start_line { get; set; default = 0; }
        public int end_line { get; set; default = 0; }
        public string? reflog_ref { get; set; default = null; }

        public FileTarget (string path, string? old_path = null, Oid? commit = null, bool staged = false,
                           bool untracked = false, int start_line = 0, int end_line = 0,
                           string? reflog_ref = null) {
            Object (path: path, old_path: old_path, staged: staged, untracked: untracked);
            this.commit = commit;
            this.start_line = start_line;
            this.end_line = end_line;
            this.reflog_ref = reflog_ref;
        }

        public FileTarget.from_file_row (Oid commit, FileRow row) {
            this (row.path, row.change.old_path, commit);
        }

        public FileTarget.from_working_row (WorkingFileRow row) {
            this (row.path, row.old_path, null, row.staged, row.is_untracked);
        }

        public bool is_working_tree { get { return commit == null; } }
        public string name { owned get { return GLib.Path.get_basename (path); } }
    }
}
