using NoGit.Core;

namespace NoGit.Git {

    /**
     * Builds the `git worktree …` argument lists. The CLI backend runs exactly these lists, and
     * the New Worktree dialog shows them (via {@link preview}), so the two can never differ.
     */
    public class WorktreeCommands : GLib.Object {

        /** The arguments after `git` for `req`; throws when the request is incomplete or unsafe. */
        public static string[] add_args (WorktreeAddRequest req) throws GitError {
            string? p = req.path != null ? req.path.get_path () : null;
            if (p == null || p.strip () == "") {
                throw new GitError.FAILED ("Worktree path cannot be empty.");
            }
            var args = new Gee.ArrayList<string> ();
            args.add ("worktree");
            args.add ("add");
            switch (req.mode) {
                case WorktreeAddMode.NEW_BRANCH: {
                    string b = valid_branch (req.branch);
                    if (req.track) {
                        args.add ("--track");
                    }
                    args.add ("-b");
                    args.add (b);
                    args.add ("--");
                    args.add (p);
                    string? sp = trimmed (req.start_point);
                    if (sp != null) {
                        reject_option_like (sp);
                        args.add (sp);
                    } else if (req.track) {
                        throw new GitError.FAILED ("A tracking branch needs a remote branch to start from.");
                    }
                    break;
                }
                case WorktreeAddMode.EXISTING_BRANCH: {
                    string b = valid_branch (req.branch);
                    args.add ("--");
                    args.add (p);
                    args.add (b);
                    break;
                }
                case WorktreeAddMode.DETACHED: {
                    string? sp = trimmed (req.start_point);
                    if (sp == null) {
                        throw new GitError.FAILED ("A detached worktree needs a commit to check out.");
                    }
                    reject_option_like (sp);
                    args.add ("--detach");
                    args.add ("--");
                    args.add (p);
                    args.add (sp);
                    break;
                }
            }
            return args.to_array ();
        }

        /**
         * The command line for `req` as the user would type it ("git worktree add …"), with
         * shell quoting where needed; empty when the request is not complete yet.
         */
        public static string preview (WorktreeAddRequest req) {
            try {
                return command_line (add_args (req));
            } catch (GitError e) {
                return "";
            }
        }

        /** "git " plus `args`, each quoted for a POSIX shell only when it needs it. */
        public static string command_line (string[] args) {
            var sb = new StringBuilder ("git");
            foreach (string a in args) {
                sb.append_c (' ');
                sb.append (needs_quoting (a) ? GLib.Shell.quote (a) : a);
            }
            return sb.str;
        }

        private static bool needs_quoting (string s) {
            if (s == "") {
                return true;
            }
            for (int i = 0; i < s.length; i++) {
                char ch = s[i];
                bool safe = ch.isalnum () || "-_./~:@%+=,".index_of_char (ch) >= 0;
                if (!safe) {
                    return true;
                }
            }
            return false;
        }

        private static string? trimmed (string? s) {
            if (s == null) {
                return null;
            }
            string t = s.strip ();
            return t != "" ? t : null;
        }

        private static string valid_branch (string? branch) throws GitError {
            string b = trimmed (branch) ?? "";
            string? err = RefNameRules.validate_branch_name (b);
            if (err != null) {
                throw new GitError.FAILED ("%s", err);
            }
            reject_option_like (b);
            return b;
        }

        private static void reject_option_like (string revision) throws GitError {
            if (revision.has_prefix ("-")) {
                throw new GitError.INVALID_REF_NAME ("Invalid revision '%s'", revision);
            }
        }
    }
}
