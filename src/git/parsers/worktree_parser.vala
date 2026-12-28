using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses NUL-separated `git worktree list --porcelain -z` output.
     */
    public class WorktreeParser : GLib.Object {

        /**
         * `admin_ids` maps a worktree folder to its admin name (see {@link admin_ids_from});
         * without it every `admin_id` is empty.
         */
        public static Gee.ArrayList<WorktreeInfo> parse_bytes (GLib.Bytes bytes, Gee.Map<string, string>? admin_ids = null) {
            var list = new Gee.ArrayList<WorktreeInfo> ();
            string[] tokens = PathUtil.split_nul (bytes);
            if (tokens.length == 0) {
                return list;
            }

            string? cur_path = null;
            Oid? cur_head = null;
            string? cur_branch = null;
            bool cur_bare = false;
            bool cur_detached = false;
            bool cur_locked = false;
            string? cur_lock_reason = null;
            bool cur_prunable = false;
            string? cur_prune_reason = null;

            for (int i = 0; i < tokens.length; i++) {
                string tok = tokens[i];
                if (tok == "") {
                    if (cur_path != null) {
                        bool is_main = (list.size == 0);
                        list.add (new WorktreeInfo (
                            GLib.File.new_for_path (cur_path),
                            cur_head,
                            cur_branch,
                            is_main,
                            cur_bare,
                            cur_detached,
                            cur_locked,
                            cur_lock_reason,
                            cur_prunable,
                            cur_prune_reason,
                            admin_id_for (admin_ids, cur_path, is_main)
                        ));
                    }
                    cur_path = null;
                    cur_head = null;
                    cur_branch = null;
                    cur_bare = false;
                    cur_detached = false;
                    cur_locked = false;
                    cur_lock_reason = null;
                    cur_prunable = false;
                    cur_prune_reason = null;
                    continue;
                }

                if (tok.has_prefix ("worktree ")) {
                    cur_path = tok.substring (9);
                } else if (tok.has_prefix ("HEAD ")) {
                    Oid? parsed = Oid.parse (tok.substring (5).strip ());
                    if (parsed != null) {
                        cur_head = parsed;
                    }
                } else if (tok.has_prefix ("branch ")) {
                    string b = tok.substring (7).strip ();
                    if (b.has_prefix ("refs/heads/")) {
                        b = b.substring (11);
                    }
                    cur_branch = b;
                } else if (tok == "bare") {
                    cur_bare = true;
                } else if (tok == "detached") {
                    cur_detached = true;
                } else if (tok == "locked") {
                    cur_locked = true;
                } else if (tok.has_prefix ("locked ")) {
                    cur_locked = true;
                    cur_lock_reason = tok.substring (7);
                } else if (tok == "prunable") {
                    cur_prunable = true;
                } else if (tok.has_prefix ("prunable ")) {
                    cur_prunable = true;
                    cur_prune_reason = tok.substring (9);
                }
            }

            if (cur_path != null) {
                bool is_main = (list.size == 0);
                list.add (new WorktreeInfo (
                    GLib.File.new_for_path (cur_path),
                    cur_head,
                    cur_branch,
                    is_main,
                    cur_bare,
                    cur_detached,
                    cur_locked,
                    cur_lock_reason,
                    cur_prunable,
                    cur_prune_reason,
                    admin_id_for (admin_ids, cur_path, is_main)
                ));
            }

            return list;
        }

        private static string admin_id_for (Gee.Map<string, string>? admin_ids, string path, bool is_main) {
            if (is_main || admin_ids == null) {
                return "";
            }
            string? id = admin_ids.get (strip_trailing_slash (path));
            return id ?? "";
        }

        /**
         * Maps each linked worktree folder to its admin name by reading
         * `<common_dir>/worktrees/<id>/gitdir`, which holds `<folder>/.git`. Works for missing
         * folders too. Unreadable entries are skipped.
         */
        public static Gee.HashMap<string, string> admin_ids_from (GLib.File common_dir) {
            var map = new Gee.HashMap<string, string> ();
            var admin = common_dir.get_child ("worktrees");
            try {
                var en = admin.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    null
                );
                GLib.FileInfo? fi;
                while ((fi = en.next_file (null)) != null) {
                    if (fi.get_file_type () != GLib.FileType.DIRECTORY) {
                        continue;
                    }
                    string id = fi.get_name ();
                    string contents = "";
                    string? gitdir_path = admin.get_child (id).get_child ("gitdir").get_path ();
                    if (gitdir_path == null) {
                        continue;
                    }
                    try {
                        GLib.FileUtils.get_contents (gitdir_path, out contents);
                    } catch (GLib.FileError fe) {
                        continue;
                    }
                    string dotgit = contents.strip ();
                    if (dotgit == "") {
                        continue;
                    }
                    if (!GLib.Path.is_absolute (dotgit)) {
                        // worktree.useRelativePaths (git 2.48+) stores the path relative to the admin folder
                        string? base_dir = admin.get_child (id).get_path ();
                        if (base_dir == null) {
                            continue;
                        }
                        dotgit = GLib.File.new_for_path (base_dir).resolve_relative_path (dotgit).get_path () ?? dotgit;
                    }
                    string folder = GLib.Path.get_basename (dotgit) == ".git" ? GLib.Path.get_dirname (dotgit) : dotgit;
                    map.set (strip_trailing_slash (folder), id);
                }
            } catch (GLib.Error e) {
                // no linked worktrees, or the admin folder is unreadable
            }
            return map;
        }

        private static string strip_trailing_slash (string p) {
            string s = p;
            while (s.length > 1 && (s.has_suffix ("/") || s.has_suffix ("\\"))) {
                s = s.substring (0, s.length - 1);
            }
            return s;
        }
    }
}
