using NoGit.Core;

namespace NoGit.Git {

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
            if ("index.lock': file exists" in lower || is_index_lock_error (lower)) {
                return new GitError.INDEX_LOCKED ("%s", msg);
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
            if (("conflict (" in lower && "stash" in lower)
                || "could not restore untracked files from stash" in lower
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
            if ("you have unmerged files" in lower
                || "resolve your current index first" in lower
                || "because you have unmerged files" in lower) {
                return new GitError.CONFLICT ("%s", msg);
            }
            if ("unknown revision or path" in lower
                || "bad revision" in lower
                || "ambiguous argument" in lower
                || "does not exist in" in lower
                || "not a valid object name" in lower
                || "no such path" in lower) {
                return new GitError.NOT_FOUND ("%s", msg);
            }
            if ("authentication failed" in lower
                || "could not read username" in lower
                || "permission denied (publickey" in lower) {
                return new GitError.AUTH_FAILED ("%s", msg);
            }
            if ("could not resolve host" in lower
                || "connection timed out" in lower
                || "unable to access" in lower) {
                return new GitError.NETWORK ("%s", msg);
            }

            return new GitError.FAILED ("%s", msg);
        }

        public static Gee.List<string> parse_would_overwrite_paths (string text) {
            var paths = new Gee.ArrayList<string> ();
            bool in_list = false;
            foreach (unowned string raw in text.split ("\n")) {
                string line = raw.chomp ();
                string lower = line.ascii_down ();
                if ("would be overwritten by" in lower) {
                    in_list = true;
                    continue;
                }
                if (!in_list) {
                    continue;
                }
                if (line.has_prefix ("\t")) {
                    string p = line.substring (1).strip ();
                    if (p != "") {
                        paths.add (p);
                    }
                } else if (line.has_prefix ("Please ") || line == "Aborting" || line.strip () == "") {
                    break;
                }
            }
            return paths;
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
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < args.length; i++) {
                if (i > 0) {
                    sb.append_c (' ');
                }
                sb.append (args[i]);
            }
            if (sb.len > 0) {
                return "%s (git %s)".printf (body, sb.str);
            }
            return body;
        }
    }
}
