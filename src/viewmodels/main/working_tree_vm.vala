using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One file of the working tree status (unstaged or staged list). */
    public class WorkingFileRow : GLib.Object {
        public StatusEntry entry { get; construct; }
        public bool staged { get; construct; }
        public uint position { get; set; }

        public string path { owned get { return entry.path; } }
        public string? old_path { owned get { return entry.orig_path; } }
        public string name { owned get { return GLib.Path.get_basename (entry.path); } }
        public string relative_dir {
            owned get {
                string dir = GLib.Path.get_dirname (entry.path);
                return dir == "." ? "." : dir;
            }
        }
        public FileStatus status { get { return staged ? entry.index_status : entry.worktree_status; } }
        public bool is_conflict { get { return entry.conflict != ConflictKind.NONE; } }
        public bool is_untracked { get { return entry.worktree_status == FileStatus.UNTRACKED; } }

        /** "Modified", "Conflict", "Untracked", "Deleted", ... for unstaged rows; "Staged" for staged rows. */
        public string state_text {
            owned get {
                if (staged) {
                    return "Staged";
                }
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

        public WorkingFileRow (StatusEntry entry, bool staged) {
            Object (entry: entry, staged: staged);
        }

        public bool same_file (WorkingFileRow? other) {
            return other != null && other.staged == staged && other.path == path;
        }
    }

    /** A directory with changes ("" is the repository root, which shows every file). */
    public class DirectoryRow : GLib.Object {
        public string path { get; construct; }
        public string label { get; construct; }

        public DirectoryRow (string path, string label) {
            Object (path: path, label: label);
        }
    }

    /**
     * Working Tree window: unstaged and staged files from the live repository status, a name
     * filter, one selection across both lists (kept across refreshes) and the change counts.
     */
    public class WorkingTreeViewModel : RepositoryViewModel {
        /**
         * Rows per list. Longer lists are cut (`unstaged_hidden`, `staged_hidden` say how many
         * files are not listed): building thousands of rows would stall the window, and a list
         * that long is read through the filter anyway.
         */
        public const int MAX_LIST_ROWS = 500;

        public GLib.ListStore unstaged { get; private set; }
        public GLib.ListStore staged { get; private set; }
        public string filter_text { get; set; default = ""; }
        /** Directories with changes: the root first, then the others by path. */
        public GLib.ListStore directories { get; private set; }
        /** Shows only files in this directory and below ("" = all files). */
        public string directory { get; set; default = ""; }
        public WorkingFileRow? selected { get; set; }
        /** Distinct changed paths (a file changed in both index and work tree counts once). */
        public uint changed_count { get; private set; default = 0; }
        public uint staged_count { get; private set; default = 0; }
        /** "9 changed files", "1 changed file", "No changes". */
        public string summary_text { get; private set; default = ""; }
        /** Files left out of the lists by MAX_LIST_ROWS (after filtering). */
        public uint unstaged_hidden { get; private set; default = 0; }
        public uint staged_hidden { get; private set; default = 0; }
        /** "5500 files not listed (use the filter)", "" when everything is listed. */
        public string hidden_text { get; private set; default = ""; }

        private string last_signature = "";

        public WorkingTreeViewModel (RepositorySession session) {
            Object (session: session);
        }

        construct {
            unstaged = new GLib.ListStore (typeof (WorkingFileRow));
            staged = new GLib.ListStore (typeof (WorkingFileRow));
            directories = new GLib.ListStore (typeof (DirectoryRow));
            notify["filter-text"].connect (on_filter_changed);
            notify["directory"].connect (on_filter_changed);
            sync_from_session ();
        }

        protected override void on_status_changed () {
            rebuild ();
        }

        private void on_filter_changed () {
            rebuild ();
        }

        private void rebuild () {
            var status = session.status;
            // A refresh without changes (the watcher fires often) must not rebuild every row.
            string signature = signature_of (status);
            if (signature == last_signature) {
                return;
            }
            last_signature = signature;
            string needle = filter_text.strip ().casefold ();
            var keep = selected;
            var unstaged_items = new Gee.ArrayList<GLib.Object> ();
            var staged_items = new Gee.ArrayList<GLib.Object> ();
            WorkingFileRow? reselect = null;
            uint changed = 0;
            uint staged_n = 0;
            var dirs = new Gee.TreeSet<string> ();
            uint unstaged_cut = 0;
            uint staged_cut = 0;
            string dir_prefix = directory == "" ? "" : directory + "/";
            if (status != null) {
                foreach (var e in status.entries) {
                    if (e.worktree_status == FileStatus.IGNORED) {
                        continue;
                    }
                    bool in_worktree = e.worktree_status != FileStatus.UNMODIFIED || e.conflict != ConflictKind.NONE;
                    bool in_index = e.index_status != FileStatus.UNMODIFIED && e.conflict == ConflictKind.NONE;
                    if (in_worktree || in_index) {
                        changed++;
                    }
                    if (in_index) {
                        staged_n++;
                    }
                    if (in_worktree || in_index) {
                        string dir = GLib.Path.get_dirname (e.path);
                        if (dir != ".") {
                            dirs.add (dir);
                        }
                    }
                    if (needle != "" && !(needle in e.path.casefold ())) {
                        continue;
                    }
                    if (dir_prefix != "" && !e.path.has_prefix (dir_prefix)) {
                        continue;
                    }
                    if (in_worktree) {
                        if (unstaged_items.size >= MAX_LIST_ROWS) {
                            unstaged_cut++;
                        } else {
                            var row = new WorkingFileRow (e, false);
                            row.position = (uint) unstaged_items.size;
                            unstaged_items.add (row);
                            if (row.same_file (keep)) {
                                reselect = row;
                            }
                        }
                    }
                    if (in_index) {
                        if (staged_items.size >= MAX_LIST_ROWS) {
                            staged_cut++;
                        } else {
                            var row = new WorkingFileRow (e, true);
                            row.position = (uint) staged_items.size;
                            staged_items.add (row);
                            if (row.same_file (keep)) {
                                reselect = row;
                            }
                        }
                    }
                }
            }
            update_directories (dirs);
            unstaged.splice (0, unstaged.get_n_items (), unstaged_items.to_array ());
            staged.splice (0, staged.get_n_items (), staged_items.to_array ());
            changed_count = changed;
            staged_count = staged_n;
            unstaged_hidden = unstaged_cut;
            staged_hidden = staged_cut;
            uint cut = unstaged_cut + staged_cut;
            hidden_text = cut == 0 ? "" : "%u %s not listed (use the filter)".printf (cut, cut == 1 ? "file" : "files");
            summary_text = changed == 0 ? "No changes"
                : (changed == 1 ? "1 changed file" : "%u changed files".printf (changed));
            if (reselect == null) {
                if (unstaged_items.size > 0) {
                    reselect = (WorkingFileRow) unstaged_items.get (0);
                } else if (staged_items.size > 0) {
                    reselect = (WorkingFileRow) staged_items.get (0);
                }
            }
            selected = reselect;
        }

        /* Everything the rows depend on: entries, filter, directory. */
        private string signature_of (StatusSnapshot? status) {
            var sb = new GLib.StringBuilder ();
            sb.append (filter_text).append_c ('\x1f').append (directory).append_c ('\x1f');
            if (status != null) {
                foreach (var e in status.entries) {
                    sb.append (e.path).append_c ('\x1e').append (e.orig_path ?? "")
                      .append_printf ("\x1e%d%d%d\x1f", (int) e.index_status, (int) e.worktree_status, (int) e.conflict);
                }
            } else {
                sb.append ("(none)");
            }
            return sb.str;
        }

        /* Replaced only when the set of directories changes, so a list selection survives refreshes. */
        private void update_directories (Gee.SortedSet<string> dirs) {
            var items = new Gee.ArrayList<GLib.Object> ();
            items.add (new DirectoryRow ("", ". (%s)".printf (repo_name ())));
            foreach (string d in dirs) {
                items.add (new DirectoryRow (d, d));
            }
            bool same = items.size == directories.get_n_items ();
            for (int i = 0; same && i < items.size; i++) {
                same = ((DirectoryRow) items.get (i)).path == ((DirectoryRow) directories.get_item (i)).path;
            }
            if (!same) {
                directories.splice (0, directories.get_n_items (), items.to_array ());
            }
        }

        private string repo_name () {
            var dir = session.info.work_tree ?? session.info.git_dir;
            return dir.get_basename () ?? "";
        }
    }
}
