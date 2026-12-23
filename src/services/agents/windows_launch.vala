using NoGit.Core;

namespace NoGit.Services {

    /**
     * Turns an agent command line into one that Windows starts safely.
     *
     * npm installs agent CLIs (`claude`, `codex`) as `.cmd` shims, and Windows runs a batch file
     * through cmd.exe, which parses the command line again: `&`, `|`, `%`... in an argument take
     * effect ("BatBadBut", CVE-2024-24576). So a recognized npm shim is replaced by the
     * `node <script>` it would run, and any other batch file is started only when no argument
     * holds a character cmd.exe would act on. On other platforms argv is returned unchanged.
     */
    public class WindowsLaunch : GLib.Object {

        /** argv to spawn for an agent command line on this platform. */
        public static string[] prepare_argv (string[] argv) throws GLib.Error {
#if WINDOWS
            if (argv.length == 0 || !is_batch_file (argv[0])) {
                return argv;
            }
            string? content = null;
            try {
                GLib.FileUtils.get_contents (argv[0], out content);
            } catch (GLib.FileError e) {
                content = null;
            }
            // npm puts node.exe next to the shim when it bundles one; otherwise node from PATH.
            string local_node = windows_dirname (argv[0]) + "\\node.exe";
            string? node = GLib.FileUtils.test (local_node, GLib.FileTest.IS_REGULAR)
                ? local_node : GLib.Environment.find_program_in_path ("node");
            return prepare_windows_argv (argv, content, node);
#else
            return argv;
#endif
        }

        /**
         * The Windows rules of {@link prepare_argv}, given the batch file's text and the node
         * executable (pure, so tests run it anywhere).
         */
        public static string[] prepare_windows_argv (
            string[] argv,
            string? batch_content,
            string? node_exe
        ) throws GLib.Error {
            if (argv.length == 0 || !is_batch_file (argv[0])) {
                return argv;
            }
            string? script = (batch_content != null)
                ? npm_shim_script (batch_content, windows_dirname (argv[0])) : null;
            if (script != null && node_exe != null && node_exe != "") {
                string[] result = { node_exe, script };
                for (int i = 1; i < argv.length; i++) {
                    result += argv[i];
                }
                return result;
            }
            foreach (unowned string arg in argv) {
                if (cmd_unsafe (arg)) {
                    throw new GLib.IOError.NOT_SUPPORTED (
                        "Can't safely start '%s' with the argument '%s': cmd.exe would interpret it. "
                        + "Point the agent's path setting at its .exe instead.",
                        argv[0], arg
                    );
                }
            }
            return argv;
        }

        /** Whether `path` names a batch file (`.cmd` / `.bat`), which Windows runs via cmd.exe. */
        public static bool is_batch_file (string path) {
            string low = path.ascii_down ();
            return low.has_suffix (".cmd") || low.has_suffix (".bat");
        }

        /**
         * The script an npm cmd-shim runs with node (`"%dp0%\...\cli.js"`, or `"%~dp0\..."` in
         * older shims), as a path under `shim_dir`; null when `content` is not such a shim.
         */
        public static string? npm_shim_script (string content, string shim_dir) {
            try {
                var re = new GLib.Regex (
                    "\"%~?dp0%?\\\\([^\"]+?\\.[cm]?js)\"",
                    GLib.RegexCompileFlags.CASELESS
                );
                GLib.MatchInfo mi;
                if (!re.match (content, 0, out mi)) {
                    return null;
                }
                string rel = mi.fetch (1);
                if (rel == null || rel == "" || ".." in rel.split ("\\")) {
                    return null;
                }
                return shim_dir.has_suffix ("\\") ? shim_dir + rel : shim_dir + "\\" + rel;
            } catch (GLib.RegexError e) {
                return null;
            }
        }

        /**
         * Whether cmd.exe would act on part of `arg` when a batch file gets it. `"`, `%`, `!` and
         * line breaks always count. `& | < > ^ ( )` count only in an argument GLib leaves unquoted:
         * GLib wraps an argument holding a space or tab, or an empty one, in double quotes, and
         * inside quotes cmd.exe takes them literally.
         */
        public static bool cmd_unsafe (string arg) {
            bool quoted = arg == "" || " " in arg || "\t" in arg;
            for (int i = 0; i < arg.length; i++) {
                char c = arg[i];
                if (c == '"' || c == '%' || c == '!' || c == '\n' || c == '\r') {
                    return true;
                }
                if (!quoted && (c == '&' || c == '|' || c == '<' || c == '>' || c == '^' || c == '(' || c == ')')) {
                    return true;
                }
            }
            return false;
        }

        /* Folder part of a Windows path (either separator), or "." when there is none. */
        private static string windows_dirname (string path) {
            int idx = int.max (path.last_index_of_char ('\\'), path.last_index_of_char ('/'));
            return (idx > 0) ? path.substring (0, idx) : ".";
        }
    }
}
