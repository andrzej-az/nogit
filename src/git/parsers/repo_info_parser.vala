using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parses `git rev-parse --path-format=absolute --git-dir --git-common-dir --is-bare-repository --show-object-format`,
     * HEAD state, and repository in-progress operation markers in git_dir.
     */
    public class RepoInfoParser : GLib.Object {

        public static RepoInfo parse (string rev_parse_output, GLib.File? work_tree) throws GitError {
            string[] lines = ParserUtil.split_lines_preserve_cr (rev_parse_output.strip ());
            if (lines.length != 4) {
                throw new GitError.PARSE (
                    "Expected 4 lines from rev-parse, got %d", lines.length
                );
            }
            string git_dir_path = lines[0].strip ();
            string common_dir_path = lines[1].strip ();
            string bare_str = lines[2].strip ();
            string obj_fmt = lines[3].strip ();

            if (git_dir_path.length == 0 || common_dir_path.length == 0) {
                throw new GitError.PARSE ("Empty git_dir or common_dir in rev-parse output");
            }
            if (bare_str != "true" && bare_str != "false") {
                throw new GitError.PARSE ("Invalid --is-bare-repository value '%s'", bare_str);
            }
            if (obj_fmt != "sha1" && obj_fmt != "sha256") {
                throw new GitError.PARSE ("Unsupported object format '%s'", obj_fmt);
            }

            bool is_bare = (bare_str == "true");
            var git_dir = GLib.File.new_for_path (git_dir_path);
            var common_dir = GLib.File.new_for_path (common_dir_path);
            bool is_worktree = !git_dir.equal (common_dir);

            return new RepoInfo (
                is_bare ? null : work_tree,
                git_dir,
                common_dir,
                is_bare,
                obj_fmt,
                is_worktree
            );
        }

        public static HeadInfo parse_head (string? symbolic_ref_stdout, string? rev_parse_head_stdout) throws GitError {
            string? branch = null;
            bool detached = true;
            if (symbolic_ref_stdout != null && symbolic_ref_stdout.strip ().length > 0) {
                string sym = symbolic_ref_stdout.strip ();
                if (sym.has_prefix ("refs/heads/")) {
                    branch = sym.substring ("refs/heads/".length);
                } else {
                    branch = sym;
                }
                detached = false;
            }

            Oid? oid = null;
            bool unborn = true;
            if (rev_parse_head_stdout != null && rev_parse_head_stdout.strip ().length > 0) {
                oid = ParserUtil.parse_oid_or_throw (rev_parse_head_stdout.strip (), "HEAD");
                unborn = false;
            }

            if (unborn) {
                detached = false;
            }

            return new HeadInfo (branch, oid, detached, unborn);
        }

        public static RepoState detect_state (GLib.File git_dir) {
            if (child_exists (git_dir, "rebase-merge")) {
                var rebase_merge = git_dir.get_child ("rebase-merge");
                if (child_exists (rebase_merge, "interactive")) {
                    return RepoState.REBASE_INTERACTIVE;
                }
                return RepoState.REBASING;
            }
            if (child_exists (git_dir, "rebase-apply")) {
                var rebase_apply = git_dir.get_child ("rebase-apply");
                if (child_exists (rebase_apply, "applying")) {
                    return RepoState.APPLYING_MAILBOX;
                }
                return RepoState.REBASING;
            }
            if (child_exists (git_dir, "MERGE_HEAD")) {
                return RepoState.MERGING;
            }
            if (child_exists (git_dir, "CHERRY_PICK_HEAD")) {
                return RepoState.CHERRY_PICKING;
            }
            if (child_exists (git_dir, "REVERT_HEAD")) {
                return RepoState.REVERTING;
            }
            if (child_exists (git_dir, "BISECT_LOG")) {
                return RepoState.BISECTING;
            }
            return RepoState.CLEAN;
        }

        private static bool child_exists (GLib.File parent, string name) {
            return parent.get_child (name).query_exists (null);
        }
    }
}
