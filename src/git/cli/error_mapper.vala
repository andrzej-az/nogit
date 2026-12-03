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
            if ("unknown revision or path" in lower
                || "bad revision" in lower
                || "ambiguous argument" in lower
                || "does not exist in" in lower
                || "not a valid object name" in lower
                || "no such path" in lower) {
                return new GitError.NOT_FOUND ("%s", msg);
            }
            if ("index.lock': file exists" in lower
                || "cannot lock ref" in lower
                || is_lock_file_error (lower)) {
                return new GitError.LOCKED ("%s", msg);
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

        private static bool is_lock_file_error (string lower_stderr) {
            int idx = lower_stderr.index_of ("unable to create '");
            if (idx < 0) {
                return false;
            }
            int end = lower_stderr.index_of_char ('\'', idx + "unable to create '".length);
            if (end < 0) {
                return false;
            }
            string path = lower_stderr.substring (idx, end - idx);
            return path.has_suffix (".lock");
        }

        private static string format_message (int exit_status, string stderr_text, string[] args) {
            string trimmed = stderr_text.strip ();
            string first_lines = trimmed;
            if (trimmed.length > 0) {
                string[] lines = trimmed.split ("\n");
                if (lines.length > 3) {
                    first_lines = "%s\n%s\n%s".printf (lines[0], lines[1], lines[2]);
                }
            } else {
                first_lines = "git exited with status %d".printf (exit_status);
            }
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < args.length; i++) {
                if (i > 0) {
                    sb.append_c (' ');
                }
                sb.append (args[i]);
            }
            if (sb.len > 0) {
                return "%s (git %s)".printf (first_lines, sb.str);
            }
            return first_lines;
        }
    }
}
