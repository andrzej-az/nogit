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
            var info_dir = common_dir.get_child ("objects").get_child ("info");
            bool has_cg = info_dir.get_child ("commit-graph").query_exists ()
                || info_dir.get_child ("commit-graphs").query_exists ();

            return new RepoInfo (
                is_bare ? null : work_tree,
                git_dir,
                common_dir,
                is_bare,
                obj_fmt,
                is_worktree,
                has_cg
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
            return detect_operation (git_dir, null).kind;
        }

        public static OperationState detect_operation (
            GLib.File git_dir,
            StatusSnapshot? status = null,
            int seq_done_count = -1
        ) {
            uint conflict_count = 0;
            var conflicted_paths = new Gee.ArrayList<string> ();
            bool has_staged = false;
            if (status != null) {
                conflict_count = status.conflict_count;
                has_staged = status.has_staged;
                foreach (var e in status.entries) {
                    if (e.conflict != ConflictKind.NONE) {
                        conflicted_paths.add (e.path);
                        if (conflicted_paths.size >= OperationState.MAX_CONFLICTED_PATHS) {
                            break;
                        }
                    }
                }
            }

            if (child_exists (git_dir, "rebase-merge")) {
                var rm = git_dir.get_child ("rebase-merge");
                RepoState kind = child_exists (rm, "interactive")
                    ? RepoState.REBASE_INTERACTIVE
                    : RepoState.REBASING;
                string? head_name = strip_refs_heads (read_trimmed (rm, "head-name"));
                Oid? onto_oid = read_oid (rm, "onto");
                Oid? stopped_oid = read_oid (rm, "stopped-sha");
                int step = read_int (rm, "msgnum", 0);
                int total = read_int (rm, "end", 0);
                OperationStopReason reason;
                if (conflict_count > 0) {
                    reason = OperationStopReason.CONFLICTS;
                } else if (child_exists (rm, "amend")) {
                    reason = OperationStopReason.EDIT;
                } else {
                    string? last_done = last_non_empty_line (read_text (rm, "done"));
                    if (last_done != null && last_done.has_prefix ("exec ")) {
                        reason = OperationStopReason.EXEC_FAILED;
                    } else if (stopped_oid != null && last_done != null && last_done.has_prefix ("edit ")) {
                        reason = OperationStopReason.EDIT;
                    } else if (stopped_oid != null && !has_staged) {
                        reason = OperationStopReason.EMPTY;
                    } else {
                        reason = OperationStopReason.NONE;
                    }
                }
                bool can_skip = (reason != OperationStopReason.EDIT);
                return new OperationState (
                    kind,
                    conflict_count,
                    conflicted_paths,
                    head_name,
                    onto_oid,
                    stopped_oid,
                    step,
                    total,
                    reason,
                    null,
                    null,
                    conflict_count == 0,
                    can_skip,
                    true,
                    false
                );
            }

            if (child_exists (git_dir, "rebase-apply")) {
                var ra = git_dir.get_child ("rebase-apply");
                if (child_exists (ra, "applying")) {
                    return new OperationState (
                        RepoState.APPLYING_MAILBOX,
                        conflict_count,
                        conflicted_paths,
                        null, null, null, 0, 0,
                        conflict_count > 0 ? OperationStopReason.CONFLICTS : OperationStopReason.NONE,
                        null, null,
                        false, false, true, false
                    );
                }
                string? head_name = strip_refs_heads (read_trimmed (ra, "head-name"));
                Oid? onto_oid = read_oid (ra, "onto");
                Oid? stopped_oid = read_oid (ra, "original-commit");
                int step = read_int (ra, "next", 0);
                int total = read_int (ra, "last", 0);
                OperationStopReason reason = (conflict_count > 0)
                    ? OperationStopReason.CONFLICTS
                    : OperationStopReason.NONE;
                return new OperationState (
                    RepoState.REBASING,
                    conflict_count,
                    conflicted_paths,
                    head_name,
                    onto_oid,
                    stopped_oid,
                    step,
                    total,
                    reason,
                    null,
                    null,
                    conflict_count == 0,
                    true,
                    true,
                    false
                );
            }

            if (child_exists (git_dir, "MERGE_HEAD")) {
                Oid? stopped_oid = read_oid (git_dir, "MERGE_HEAD");
                string? merge_source = first_non_empty_line (read_text (git_dir, "MERGE_MSG"));
                return new OperationState (
                    RepoState.MERGING,
                    conflict_count,
                    conflicted_paths,
                    null,
                    null,
                    stopped_oid,
                    0,
                    0,
                    conflict_count > 0 ? OperationStopReason.CONFLICTS : OperationStopReason.NONE,
                    merge_source,
                    null,
                    false,
                    false,
                    true,
                    true
                );
            }

            string? raw_autostash = read_trimmed (git_dir, "nogit-autostash");
            string? autostash_ref = null;
            string? autostash_op = null;
            if (raw_autostash != null && raw_autostash != "") {
                int sep = raw_autostash.index_of_char ('|');
                if (sep >= 0) {
                    autostash_ref = raw_autostash.substring (0, sep).strip ();
                    string op_part = raw_autostash.substring (sep + 1).strip ();
                    autostash_op = op_part != "" ? op_part : null;
                } else {
                    autostash_ref = raw_autostash;
                }
                if (autostash_ref == "") {
                    autostash_ref = null;
                }
            }
            var seq_lines = read_todo_lines (git_dir.get_child ("sequencer").get_child ("todo"));
            int seq_saved_total = read_int (git_dir, "nogit-sequencer-total", 0);

            if (child_exists (git_dir, "CHERRY_PICK_HEAD") || child_exists (git_dir, "REVERT_HEAD")) {
                bool is_cp = child_exists (git_dir, "CHERRY_PICK_HEAD");
                RepoState kind = is_cp ? RepoState.CHERRY_PICKING : RepoState.REVERTING;
                Oid? stopped_oid = read_oid (git_dir, is_cp ? "CHERRY_PICK_HEAD" : "REVERT_HEAD");
                int total = 0;
                int step = 0;
                if (seq_lines.size > 0) {
                    if (seq_saved_total > 0) {
                        total = int.max (seq_saved_total, seq_lines.size);
                        step = total - seq_lines.size + 1;
                    } else if (seq_done_count >= 0) {
                        total = seq_done_count + seq_lines.size;
                        step = seq_done_count + 1;
                    }
                }
                OperationStopReason reason;
                bool needs_commit = false;
                if (conflict_count > 0) {
                    reason = OperationStopReason.CONFLICTS;
                } else if (has_staged) {
                    reason = OperationStopReason.CONFLICTS;
                    needs_commit = true;
                } else {
                    reason = OperationStopReason.EMPTY;
                }
                return new OperationState (
                    kind,
                    conflict_count,
                    conflicted_paths,
                    null,
                    null,
                    stopped_oid,
                    step,
                    total,
                    reason,
                    null,
                    autostash_ref,
                    conflict_count == 0,
                    true,
                    true,
                    needs_commit,
                    autostash_op
                );
            }

            if (seq_lines.size > 0) {
                string first_line = seq_lines.get (0);
                RepoState kind = first_line.has_prefix ("revert")
                    ? RepoState.REVERTING
                    : RepoState.CHERRY_PICKING;
                int total = 0;
                int step = 0;
                if (seq_saved_total > 0) {
                    total = int.max (seq_saved_total, seq_lines.size);
                    step = total - seq_lines.size + 1;
                } else if (seq_done_count > 0) {
                    total = seq_done_count - 1 + seq_lines.size;
                    step = seq_done_count;
                }
                return new OperationState (
                    kind,
                    conflict_count,
                    conflicted_paths,
                    null,
                    null,
                    null,
                    step,
                    total,
                    OperationStopReason.COMMITTED_AWAITING_CONTINUE,
                    null,
                    autostash_ref,
                    conflict_count == 0,
                    true,
                    true,
                    false,
                    autostash_op
                );
            }

            if (child_exists (git_dir, "SQUASH_MSG")
                && (conflict_count > 0 || has_staged || child_exists (git_dir, "AUTO_MERGE"))) {
                string? merge_source = first_non_empty_line (read_text (git_dir, "SQUASH_MSG"));
                return new OperationState (
                    RepoState.SQUASH_MERGING,
                    conflict_count,
                    conflicted_paths,
                    null,
                    null,
                    null,
                    0,
                    0,
                    conflict_count > 0 ? OperationStopReason.CONFLICTS : OperationStopReason.NONE,
                    merge_source,
                    null,
                    false,
                    false,
                    true,
                    true
                );
            }

            if (conflict_count > 0) {
                return new OperationState (
                    RepoState.UNMERGED,
                    conflict_count,
                    conflicted_paths,
                    null,
                    null,
                    null,
                    0,
                    0,
                    OperationStopReason.CONFLICTS,
                    null,
                    null,
                    false,
                    false,
                    true,
                    false
                );
            }

            if (child_exists (git_dir, "BISECT_LOG")) {
                return new OperationState (
                    RepoState.BISECTING,
                    0,
                    conflicted_paths,
                    null,
                    null,
                    null,
                    0,
                    0,
                    OperationStopReason.NONE,
                    null,
                    null,
                    false,
                    false,
                    false,
                    false
                );
            }

            if (autostash_ref != null) {
                return new OperationState (
                    RepoState.CLEAN,
                    0,
                    conflicted_paths,
                    null,
                    null,
                    null,
                    0,
                    0,
                    OperationStopReason.NONE,
                    null,
                    autostash_ref,
                    false,
                    false,
                    false,
                    false,
                    autostash_op
                );
            }

            return OperationState.clean ();
        }

        private static bool child_exists (GLib.File parent, string name) {
            return parent.get_child (name).query_exists (null);
        }

        private static string? read_text (GLib.File parent, string name) {
            var child = parent.get_child (name);
            string? path = child.get_path ();
            if (path == null) {
                return null;
            }
            try {
                string contents;
                if (GLib.FileUtils.get_contents (path, out contents)) {
                    return contents;
                }
            } catch (GLib.FileError e) {
                // missing or unreadable
            }
            return null;
        }

        private static string? read_trimmed (GLib.File parent, string name) {
            string? text = read_text (parent, name);
            if (text == null) {
                return null;
            }
            string t = text.strip ();
            return t != "" ? t : null;
        }

        private static Oid? read_oid (GLib.File parent, string name) {
            string? text = read_trimmed (parent, name);
            if (text == null) {
                return null;
            }
            string first = first_non_empty_line (text) ?? "";
            return first != "" ? Oid.parse (first) : null;
        }

        private static int read_int (GLib.File parent, string name, int fallback) {
            string? text = read_trimmed (parent, name);
            if (text == null) {
                return fallback;
            }
            int v = fallback;
            return int.try_parse (text, out v, null, 10) ? v : fallback;
        }

        private static string? strip_refs_heads (string? val) {
            if (val == null) {
                return null;
            }
            if (val.has_prefix ("refs/heads/")) {
                return val.substring ("refs/heads/".length);
            }
            return val;
        }

        private static string? first_non_empty_line (string? text) {
            if (text == null) {
                return null;
            }
            foreach (unowned string raw in text.split ("\n")) {
                string t = raw.strip ();
                if (t != "" && !t.has_prefix ("#")) {
                    return t;
                }
            }
            return null;
        }

        private static string? last_non_empty_line (string? text) {
            if (text == null) {
                return null;
            }
            string? last = null;
            foreach (unowned string raw in text.split ("\n")) {
                string t = raw.strip ();
                if (t != "" && !t.has_prefix ("#")) {
                    last = t;
                }
            }
            return last;
        }

        private static Gee.ArrayList<string> read_todo_lines (GLib.File todo_file) {
            var list = new Gee.ArrayList<string> ();
            string? path = todo_file.get_path ();
            if (path == null) {
                return list;
            }
            try {
                string contents;
                if (!GLib.FileUtils.get_contents (path, out contents)) {
                    return list;
                }
                foreach (unowned string raw in contents.split ("\n")) {
                    string t = raw.strip ();
                    if (t != "" && !t.has_prefix ("#")) {
                        list.add (t);
                    }
                }
            } catch (GLib.FileError e) {
                // ignore
            }
            return list;
        }
    }
}
