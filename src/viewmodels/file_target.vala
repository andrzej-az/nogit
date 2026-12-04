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

        public FileTarget (string path, string? old_path = null, Oid? commit = null, bool staged = false,
                           bool untracked = false) {
            Object (path: path, old_path: old_path, staged: staged, untracked: untracked);
            this.commit = commit;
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
