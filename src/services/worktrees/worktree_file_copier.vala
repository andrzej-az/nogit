namespace NoGit.Services {

    /**
     * Copies local files that git does not carry (such as `.env` or `.vscode/`) from one worktree
     * into a new one, by the `nogit.worktree.copyFiles` patterns (D3). A pattern is a path
     * relative to the worktree root; a `*`/`?` glob is allowed in its last part, and a trailing
     * `/` names a folder. Never overwrites a file that exists, skips files over
     * {@link MAX_FILE_BYTES}, symbolic links and anything outside the worktree.
     */
    public class WorktreeFileCopier : GLib.Object {
        public const int64 MAX_FILE_BYTES = 10 * 1024 * 1024;

        public int copied { get; private set; default = 0; }
        public int skipped { get; private set; default = 0; }

        public void copy (GLib.File source_root, GLib.File dest_root, Gee.List<string> patterns, GLib.Cancellable? c = null) {
            foreach (string raw in patterns) {
                string pattern = raw.strip ().replace ("\\", "/");
                while (pattern.has_prefix ("./")) {
                    pattern = pattern.substring (2);
                }
                while (pattern.has_prefix ("/")) {
                    pattern = pattern.substring (1);
                }
                while (pattern.length > 1 && pattern.has_suffix ("/")) {
                    pattern = pattern.substring (0, pattern.length - 1);
                }
                if (pattern == "" || pattern == "." || unsafe (pattern)) {
                    continue;
                }
                string dir_part = GLib.Path.get_dirname (pattern);
                string name_part = GLib.Path.get_basename (pattern);
                if (dir_part == ".") {
                    dir_part = "";
                }
                var src_dir = dir_part != "" ? source_root.resolve_relative_path (dir_part) : source_root;
                var dst_dir = dir_part != "" ? dest_root.resolve_relative_path (dir_part) : dest_root;
                if (!("*" in name_part) && !("?" in name_part)) {
                    copy_entry (src_dir.get_child (name_part), dst_dir.get_child (name_part), c);
                    continue;
                }
                var spec = new GLib.PatternSpec (name_part);
                try {
                    var en = src_dir.enumerate_children (GLib.FileAttribute.STANDARD_NAME,
                                                         GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, c);
                    GLib.FileInfo? fi;
                    while ((fi = en.next_file (c)) != null) {
                        string n = fi.get_name ();
                        if (n == ".git" || !spec.match_string (n)) {
                            continue;
                        }
                        copy_entry (src_dir.get_child (n), dst_dir.get_child (n), c);
                    }
                } catch (GLib.Error e) {
                    // folder missing or unreadable: nothing to copy for this pattern
                }
            }
        }

        private static bool unsafe (string pattern) {
            foreach (unowned string part in pattern.split ("/")) {
                if (part == ".." || part == ".git") {
                    return true;
                }
            }
            return false;
        }

        private void copy_entry (GLib.File src, GLib.File dst, GLib.Cancellable? c) {
            GLib.FileInfo info;
            try {
                info = src.query_info (GLib.FileAttribute.STANDARD_TYPE + "," + GLib.FileAttribute.STANDARD_SIZE,
                                       GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, c);
            } catch (GLib.Error e) {
                return; // not there
            }
            var type = info.get_file_type ();
            if (type == GLib.FileType.DIRECTORY) {
                try {
                    dst.make_directory_with_parents (c);
                } catch (GLib.IOError.EXISTS e) {
                    // merge into the existing folder
                } catch (GLib.Error e) {
                    skipped++;
                    return;
                }
                try {
                    var en = src.enumerate_children (GLib.FileAttribute.STANDARD_NAME,
                                                     GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, c);
                    GLib.FileInfo? fi;
                    while ((fi = en.next_file (c)) != null) {
                        string n = fi.get_name ();
                        if (n == ".git") {
                            continue;
                        }
                        copy_entry (src.get_child (n), dst.get_child (n), c);
                    }
                } catch (GLib.Error e) {
                    skipped++;
                }
                return;
            }
            if (type != GLib.FileType.REGULAR) {
                skipped++; // symbolic links, sockets…
                return;
            }
            if (info.get_size () > MAX_FILE_BYTES || dst.query_exists (c)) {
                skipped++;
                return;
            }
            try {
                var parent = dst.get_parent ();
                if (parent != null && !parent.query_exists (c)) {
                    parent.make_directory_with_parents (c);
                }
                src.copy (dst, GLib.FileCopyFlags.NOFOLLOW_SYMLINKS, c, null);
                copied++;
            } catch (GLib.Error e) {
                skipped++;
            }
        }
    }
}
