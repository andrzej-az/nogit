using NoGit.Core;

namespace NoGit.Git {

    /**
     * Parsed file lists from a git "would be overwritten by" checkout/switch failure,
     * split into tracked local modifications and untracked working-tree files.
     */
    public class WouldOverwriteFiles : GLib.Object {
        public Gee.List<string> tracked { get; private set; }
        public Gee.List<string> untracked { get; private set; }
        public Gee.List<string> all { get; private set; }

        public WouldOverwriteFiles () {
            tracked = new Gee.ArrayList<string> ();
            untracked = new Gee.ArrayList<string> ();
            all = new Gee.ArrayList<string> ();
        }
    }

    /**
     * Maps git process failures and spawn errors to NoGit.Core.GitError.
     */
    public class ErrorMapper : GLib.Object {

        public static GitError map_spawn_error (GLib.Error err, string git_path) {
            if (err is GLib.SpawnError.NOENT || err is GLib.IOError.NOT_FOUND) {
                return new GitError.GIT_NOT_FOUND (
                    "Git executable '%s' not found: %s", git_path, err.message
                );
            }
            return new GitError.FAILED (
                "Failed to spawn '%s': %s", git_path, err.message
            );
        }

        public static GitError map (int exit_status, string stderr_text, string[] args) {
            string msg = format_message (exit_status, stderr_text, args);
            string lower = stderr_text.ascii_down ();

            if ("not a git repository" in lower) {
                return new GitError.NOT_A_REPOSITORY ("%s", msg);
            }
            if ("this operation must be run in a work tree" in lower) {
                return new GitError.BARE_REPOSITORY ("%s", msg);
            }
            bool is_ssh_auth_denied = "permission denied (publickey" in lower
                || "permission denied (password" in lower
                || "permission denied (keyboard-interactive" in lower
                || "permission denied (gssapi" in lower
                || "permission denied, please try again" in lower;
            if (!is_ssh_auth_denied && ("permission denied" in lower
                || "read-only file system" in lower
                || "insufficient permission" in lower)) {
                return new GitError.PERMISSION ("%s", msg);
            }
            // A bare "bad object <oid>" is also what git prints for a well-formed oid it simply
            // doesn't have, so it means corruption only with another signal (checked on 2.56.1:
            // a deleted loose commit adds "Could not read <oid>" / "Failed to traverse parents" /
            // "unable to parse commit"; a truncated one "header for <oid> too long").
            if (("loose object" in lower && "corrupt" in lower)
                || has_oid_after (lower, "could not read ")
                || "failed to traverse parents" in lower
                || "unable to parse commit" in lower
                || ("header for " in lower && "too long" in lower)
                || "index file corrupt" in lower
                || "index file smaller than expected" in lower
                || "bad index file" in lower
                || "unable to read tree" in lower
                || "unable to unpack" in lower
                || "inflate: data stream error" in lower
                || has_oid_after (lower, "unable to read ")) {
                return new GitError.CORRUPT ("%s", msg);
            }
            if ("bad object" in lower) {
                return new GitError.NOT_FOUND ("%s", msg);
            }
            if ("index.lock': file exists" in lower || is_index_lock_error (lower)) {
                return new GitError.INDEX_LOCKED ("%s", msg);
            }
            // git 2.42+: "used by worktree at '<path>'"; 2.38-2.41: "(already) checked out at '<path>'"
            if ("used by worktree at '" in lower || "checked out at '" in lower) {
                return new GitError.CHECKED_OUT_ELSEWHERE ("%s", format_worktree_in_use (stderr_text, lower, args, msg));
            }
            if ("cannot lock ref" in lower || is_lock_file_error (lower)) {
                return new GitError.LOCKED ("%s", msg);
            }
            if ("nothing to commit" in lower
                || "no changes added to commit" in lower
                || "nothing added to commit" in lower) {
                return new GitError.NOTHING_TO_COMMIT ("%s", msg);
            }
            if ("would be overwritten by" in lower) {
                return new GitError.WOULD_OVERWRITE ("%s", msg);
            }
            if ("already exists, no checkout" in lower
                || "could not restore untracked files from stash" in lower) {
                return new GitError.STASH_UNTRACKED_EXISTS ("%s", format_stash_untracked_error (stderr_text));
            }
            if (("conflict (" in lower && "stash" in lower)
                || (args.length > 0 && args[0] == "stash" && "conflict" in lower)) {
                return new GitError.STASH_CONFLICT ("%s", msg);
            }
            if ("hook failed" in lower
                || "hook declined" in lower
                || "pre-commit hook" in lower
                || "commit-msg hook" in lower
                || "prepare-commit-msg hook" in lower) {
                return new GitError.HOOK_FAILED ("%s", msg);
            }
            if (("a branch named" in lower && "already exists" in lower)
                || (args.length > 0
                    && (args[0] == "branch" || args[0] == "switch" || args[0] == "checkout")
                    && "already exists" in lower)) {
                return new GitError.BRANCH_EXISTS ("%s", msg);
            }
            if ("is not a valid branch name" in lower
                || "is not a valid tag name" in lower
                || "not a valid ref name" in lower) {
                return new GitError.INVALID_REF_NAME ("%s", msg);
            }
            if ("is not fully merged" in lower) {
                return new GitError.NOT_FULLY_MERGED ("%s", msg);
            }
            if ("not currently on a branch" in lower
                || "ref head is not a symbolic ref" in lower
                || "when it does not point to any branch" in lower) {
                return new GitError.NOT_ON_BRANCH ("%s", msg);
            }
            if ("gpg failed to sign" in lower
                || "failed to sign the data" in lower
                || "cannot run gpg" in lower) {
                return new GitError.SIGNING_FAILED ("%s", msg);
            }
            if ("is a merge but no -m option was given" in lower) {
                return new GitError.MERGE_COMMIT_NEEDS_MAINLINE ("%s", msg);
            }
            if ("refusing to merge unrelated histories" in lower) {
                return new GitError.UNRELATED_HISTORIES ("%s", msg);
            }
            if ("no rebase in progress" in lower
                || "no cherry-pick or revert in progress" in lower
                || "no cherry-pick in progress" in lower
                || "no revert in progress" in lower
                || "there is no merge to abort" in lower
                || "no merge in progress" in lower) {
                return new GitError.NOTHING_TO_CONTINUE ("%s", msg);
            }
            if ("execution failed:" in lower
                || "warning: execution failed" in lower) {
                return new GitError.EXEC_FAILED ("%s", msg);
            }
            if ("you have unmerged files" in lower
                || "resolve your current index first" in lower
                || "because you have unmerged files" in lower
                || "is not possible because you have unmerged files" in lower) {
                return new GitError.UNMERGED_FILES ("%s", msg);
            }
            if ("contains modified or untracked files" in lower
                || "is a dirty working tree" in lower) {
                return new GitError.WORKTREE_DIRTY ("%s", msg);
            }
            if ("unknown revision or path" in lower
                || "bad revision" in lower
                || "ambiguous argument" in lower
                || "does not exist in" in lower
                || "not a valid object name" in lower
                || "invalid reference" in lower
                || ("log for '" in lower && "only has " in lower)
                || "no such remote" in lower
                || "no such path" in lower) {
                return new GitError.NOT_FOUND ("%s", msg);
            }
            if ("not a valid submodule name" in lower || "already exists in the index" in lower) {
                return new GitError.VALIDATION ("%s", msg);
            }
            if ("unable to checkout" in lower && "in submodule path" in lower) {
                return new GitError.FAILED ("%s", format_submodule_checkout_error (stderr_text, lower, msg));
            }
            if ("server does not allow request for unadvertised object" in lower
                || ("did not contain" in lower && "direct fetching of that commit failed" in lower)
                || "upload-pack: not our ref" in lower) {
                return new GitError.NOT_FOUND ("%s", format_submodule_unadvertised_error (stderr_text, msg));
            }
            if ("not possible to fast-forward" in lower
                || "non-fast-forward updates were rejected" in lower) {
                return new GitError.NOT_FAST_FORWARD ("%s", msg);
            }
            if ("host key verification failed" in lower) {
                return new GitError.HOST_KEY ("%s", msg);
            }
            if ("authentication failed" in lower
                || "could not read username" in lower
                || "could not read password" in lower
                || "invalid username or password" in lower
                || "terminal prompts disabled" in lower
                || "permission denied (publickey" in lower) {
                return new GitError.AUTH_FAILED ("%s", msg);
            }
            if (("repository" in lower && "not found" in lower)
                || "does not appear to be a git repository" in lower) {
                return new GitError.REMOTE_NOT_FOUND ("%s", msg);
            }
            if ("has no upstream branch" in lower
                || "no upstream configured" in lower
                || "there is no tracking information for the current branch" in lower) {
                return new GitError.NO_UPSTREAM ("%s", msg);
            }
            if ("could not resolve host" in lower
                || "connection timed out" in lower
                || "connection refused" in lower
                || "network is unreachable" in lower
                || "unable to access" in lower
                || "failed to connect to" in lower
                || "the remote end hung up unexpectedly" in lower
                || "could not read from remote repository" in lower) {
                return new GitError.NETWORK ("%s", msg);
            }

            return new GitError.FAILED ("%s", msg);
        }

        /**
         * Parses both tracked and untracked sections of git's "would be overwritten by" error text.
         */
        public static WouldOverwriteFiles parse_would_overwrite_details (string text) {
            var info = new WouldOverwriteFiles ();
            bool in_list = false;
            bool in_untracked = false;
            foreach (unowned string raw in text.split ("\n")) {
                string line = raw.chomp ();
                string lower = line.ascii_down ();
                if ("would be overwritten by" in lower) {
                    in_list = true;
                    in_untracked = ("untracked" in lower);
                    continue;
                }
                if (!in_list) {
                    continue;
                }
                if (line.has_prefix ("\t")) {
                    string p = line.substring (1).strip ();
                    if (p != "") {
                        info.all.add (p);
                        if (in_untracked) {
                            info.untracked.add (p);
                        } else {
                            info.tracked.add (p);
                        }
                    }
                } else if (line.has_prefix ("Please ") || line == "Aborting" || line.strip () == "") {
                    in_list = false;
                }
            }
            return info;
        }

        public static string format_stash_untracked_error (string text) {
            const string SUFFIX = " already exists, no checkout";
            var files = new Gee.ArrayList<string> ();
            foreach (unowned string raw in text.split ("\n")) {
                string line = raw.chomp ().strip ();
                if (line.has_suffix (SUFFIX) && line.length > SUFFIX.length) {
                    files.add (line.substring (0, line.length - SUFFIX.length));
                }
            }
            if (files.size > 0) {
                var sb = new GLib.StringBuilder ();
                for (int i = 0; i < files.size; i++) {
                    if (i > 0) sb.append (", ");
                    sb.append (files.get (i));
                }
                return "Tracked changes were applied, but these untracked files already exist and were not restored: %s. The stash was kept.".printf (
                    sb.str
                );
            }
            return "Tracked changes were applied, but untracked files already exist and were not restored. The stash was kept.";
        }

        private static string format_worktree_in_use (
            string stderr_text,
            string lower,
            string[] args,
            string fallback
        ) {
            string marker = "used by worktree at '";
            int idx = lower.index_of (marker);
            if (idx < 0) {
                marker = "checked out at '";
                idx = lower.index_of (marker);
            }
            if (idx < 0) {
                return fallback;
            }
            int path_start = idx + marker.length;
            int path_end = stderr_text.index_of_char ('\'', path_start);
            if (path_end <= path_start) {
                return fallback;
            }
            string wt_path = stderr_text.substring (path_start, path_end - path_start);
            string before = stderr_text.substring (0, idx);
            int br_end = before.last_index_of_char ('\'');
            if (br_end <= 0) {
                return fallback;
            }
            int br_start = before.substring (0, br_end).last_index_of_char ('\'');
            if (br_start < 0 || br_start + 1 >= br_end) {
                return fallback;
            }
            string branch = before.substring (br_start + 1, br_end - (br_start + 1));
            string cmd = format_cmd_suffix (args);
            string summary = "Branch '%s' is checked out in another worktree (%s).".printf (branch, wt_path);
            return cmd != "" ? "%s %s".printf (summary, cmd) : summary;
        }

        private static string format_submodule_checkout_error (string stderr_text, string lower, string fallback) {
            string marker = "in submodule path '";
            int idx = lower.index_of (marker);
            if (idx >= 0) {
                int p0 = idx + marker.length;
                int p1 = stderr_text.index_of_char ('\'', p0);
                if (p1 > p0) {
                    string sub_path = stderr_text.substring (p0, p1 - p0);
                    string? oid = extract_short_oid_token (stderr_text);
                    if (oid != null) {
                        return "Unable to check out commit %s in submodule '%s'. %s".printf (oid, sub_path, fallback);
                    }
                    return "Unable to check out commit in submodule '%s'. %s".printf (sub_path, fallback);
                }
            }
            return fallback;
        }

        private static string format_submodule_unadvertised_error (string stderr_text, string fallback_msg) {
            string fallback = unadvertised_detail_line (stderr_text) ?? fallback_msg;
            string? oid = extract_short_oid_token (stderr_text);
            string? sub_path = extract_single_quoted_after (stderr_text, "submodule path '");
            if (oid != null && sub_path != null) {
                return "The parent records commit %s for '%s', which the submodule's remote doesn't have. Was it pushed? %s".printf (oid, sub_path, fallback);
            }
            if (oid != null) {
                return "The parent records commit %s, which the submodule's remote doesn't have. Was it pushed? %s".printf (oid, fallback);
            }
            if (sub_path != null) {
                return "The parent records a commit for '%s', which the submodule's remote doesn't have. Was it pushed? %s".printf (sub_path, fallback);
            }
            return "The parent records a commit which the submodule's remote doesn't have. Was it pushed? %s".printf (fallback);
        }

        /**
         * Picks the stderr line that explains the missing commit, rather than whatever git printed
         * first (often "Submodule 'x' (url) registered for path 'x'").
         */
        private static string? unadvertised_detail_line (string stderr_text) {
            string[] needles = { "did not contain", "unadvertised object", "not our ref" };
            foreach (string needle in needles) {
                foreach (unowned string raw in stderr_text.split ("\n")) {
                    string line = raw.strip ();
                    if (needle in line.ascii_down ()) {
                        foreach (string pfx in new string[] { "fatal: ", "error: ", "remote error: " }) {
                            if (line.ascii_down ().has_prefix (pfx)) {
                                line = line.substring (pfx.length).strip ();
                                break;
                            }
                        }
                        return line != "" ? line : null;
                    }
                }
            }
            return null;
        }

        private static string? extract_single_quoted_after (string text, string marker) {
            int idx = text.ascii_down ().index_of (marker.ascii_down ());
            if (idx < 0) {
                return null;
            }
            int p0 = idx + marker.length;
            int p1 = text.index_of_char ('\'', p0);
            if (p1 > p0) {
                return text.substring (p0, p1 - p0);
            }
            return null;
        }

        private static string? extract_short_oid_token (string text) {
            foreach (unowned string raw in text.split ("\n")) {
                string line = raw.chomp ();
                int start = -1;
                for (int i = 0; i <= line.length; i++) {
                    bool is_hex = (i < line.length)
                        && ((line[i] >= '0' && line[i] <= '9')
                            || (line[i] >= 'a' && line[i] <= 'f')
                            || (line[i] >= 'A' && line[i] <= 'F'));
                    if (is_hex) {
                        if (start < 0) {
                            start = i;
                        }
                    } else if (start >= 0) {
                        int len = i - start;
                        if (len == 40 || len == 64) {
                            return line.substring (start, 7);
                        }
                        start = -1;
                    }
                }
            }
            return null;
        }

        private static string format_cmd_suffix (string[] args) {
            if (args.length == 0) {
                return "";
            }
            var sb = new GLib.StringBuilder ("(git");
            for (int i = 0; i < args.length; i++) {
                sb.append_c (' ');
                if (args[i] != null) {
                    sb.append (redact_arg (args[i]));
                } else {
                    sb.append ("<null>");
                }
            }
            sb.append_c (')');
            return sb.str;
        }

        private static string redact_arg (string arg) {
            if ("://" in arg || (arg.index_of_char ('@') >= 0 && arg.index_of_char (':') >= 0)) {
                return RefNameRules.redact_url (arg);
            }
            return arg;
        }

        /** Redacts embedded credentials from URLs inside multi-line stderr or error strings. */
        public static string redact_text (string text) {
            if (!("://" in text)) {
                return text;
            }
            var sb = new GLib.StringBuilder ();
            int pos = 0;
            int len = text.length;
            while (pos < len) {
                int scheme = text.index_of ("://", pos);
                if (scheme < 0) {
                    sb.append (text.substring (pos));
                    break;
                }
                int start = scheme;
                while (start > pos && (text[start - 1].isalnum () || text[start - 1] == '+' || text[start - 1] == '-' || text[start - 1] == '.')) {
                    start--;
                }
                int end = scheme + 3;
                while (end < len && !text[end].isspace () && text[end] != '\'' && text[end] != '"' && text[end] != '>' && text[end] != ')') {
                    end++;
                }
                sb.append (text.substring (pos, start - pos));
                sb.append (RefNameRules.redact_url (text.substring (start, end - start)));
                pos = end;
            }
            return sb.str;
        }

        /** True when `marker` is followed by at least 7 hex digits ("could not read 1a2b3c4…"),
         * so "Could not read from remote repository" / "could not read Username" don't match. */
        private static bool has_oid_after (string lower_stderr, string marker) {
            int idx = lower_stderr.index_of (marker);
            if (idx < 0) {
                return false;
            }
            int start = idx + marker.length;
            int hex_count = 0;
            for (int i = start; i < lower_stderr.length && i < start + 64; i++) {
                char c = lower_stderr[i];
                if (c.isxdigit ()) {
                    hex_count++;
                } else {
                    break;
                }
            }
            return hex_count >= 7;
        }

        public static string summary_of (string err_message) {
            string body = err_message.strip ();
            int cmd_idx = body.last_index_of (" (git ");
            if (cmd_idx > 0 && body.has_suffix (")")) {
                body = body.substring (0, cmd_idx).strip ();
            }
            var lines = new Gee.ArrayList<string> ();
            foreach (unowned string line in body.split ("\n")) {
                string t = line.strip ();
                if (t != "") {
                    lines.add (t);
                    if (lines.size >= 2) {
                        break;
                    }
                }
            }
            return lines.size > 0 ? string.joinv ("\n", lines.to_array ()) : err_message;
        }

        private static bool is_index_lock_error (string lower_stderr) {
            string? path = extract_unable_to_create_path (lower_stderr);
            return path != null && (path.has_suffix ("/index.lock") || path == "index.lock");
        }

        private static bool is_lock_file_error (string lower_stderr) {
            string? path = extract_unable_to_create_path (lower_stderr);
            return path != null && path.has_suffix (".lock");
        }

        private static string? extract_unable_to_create_path (string lower_stderr) {
            int idx = lower_stderr.index_of ("unable to create '");
            if (idx < 0) {
                return null;
            }
            int start = idx + "unable to create '".length;
            int end = lower_stderr.index_of_char ('\'', start);
            if (end < 0) {
                return null;
            }
            return lower_stderr.substring (start, end - start);
        }

        private static string format_message (int exit_status, string stderr_text, string[] args) {
            string trimmed = stderr_text.strip ();
            string body = trimmed;
            if (trimmed.length > 0) {
                string[] lines = trimmed.split ("\n");
                if (lines.length > 30) {
                    var sb_lines = new GLib.StringBuilder ();
                    for (int i = 0; i < 30; i++) {
                        if (i > 0) {
                            sb_lines.append_c ('\n');
                        }
                        sb_lines.append (lines[i]);
                    }
                    sb_lines.append ("\n…");
                    body = sb_lines.str;
                }
                if (body.length > 4096) {
                    body = body.substring (0, 4096) + "…";
                }
            } else {
                body = "git exited with status %d".printf (exit_status);
            }
            string cmd = format_cmd_suffix (args);
            return cmd != "" ? "%s %s".printf (body, cmd) : body;
        }
    }
}
