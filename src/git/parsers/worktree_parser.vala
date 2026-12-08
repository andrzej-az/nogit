using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses NUL-separated `git worktree list --porcelain -z` output.
     */
    public class WorktreeParser : GLib.Object {

        public static Gee.ArrayList<WorktreeInfo> parse_bytes (GLib.Bytes bytes) {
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
                            cur_prune_reason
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
                    cur_prune_reason
                ));
            }

            return list;
        }
    }
}
