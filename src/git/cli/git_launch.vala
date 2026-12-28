namespace NoGit.Git {

    /** Whether a file exists (FileUtils.test in the app, a fake in tests). */
    public delegate bool GitLaunchFileExists (string path);

    /**
     * How to start a git command: the executable to spawn, plus the environment it needs.
     *
     * On Windows, Git for Windows' `<Git>\cmd\git.exe` and `<Git>\bin\git.exe` are launchers: they
     * start the real `<Git>\mingw64\bin\git.exe` and pass it their Win32 standard handles
     * (GetStdHandle). NoGit is a GUI program with no console, so GLib starts children through
     * gspawn-win64-helper.exe, which hands them our pipes only as C runtime file descriptors and
     * never makes them the child's Win32 standard handles. The launcher then forwards handles that
     * don't reach the pipes, and git's output is lost: `git version` exits 0 with empty stdout.
     * The real git.exe reads its C runtime descriptors, so NoGit runs it directly and adds what the
     * launcher would have: its folders at the front of PATH, and MSYSTEM.
     *
     * Elsewhere, and for any other git, the command is run as given.
     */
    public class GitLaunch : GLib.Object {
        /* MSYS2 environments Git for Windows ships in, by folder name. */
        private const string[] PREFIXES = { "mingw64", "clangarm64", "mingw32" };
        private const string[] MSYSTEMS = { "MINGW64", "CLANGARM64", "MINGW32" };

        /** The executable to spawn. */
        public string exe { get; construct; }
        /** Folders to put in front of PATH (";"-separated), or null. */
        public string? path_prefix { get; construct; }
        /** MSYSTEM for the child, or null. */
        public string? msystem { get; construct; }

        public GitLaunch (string exe, string? path_prefix = null, string? msystem = null) {
            Object (exe: exe, path_prefix: path_prefix, msystem: msystem);
        }

        /** How to start `git`, a configured path or a command name looked up in PATH. */
        public static GitLaunch resolve (string git) {
#if WINDOWS
            string? full = git;
            if (!("\\" in git) && !("/" in git)) {
                full = GLib.Environment.find_program_in_path (git);
            }
            if (full != null) {
                GitLaunch? real = for_git_for_windows_launcher (full, (p) => {
                    return GLib.FileUtils.test (p, GLib.FileTest.IS_REGULAR);
                });
                if (real != null) {
                    return real;
                }
            }
#endif
            return new GitLaunch (git);
        }

        /**
         * For a Git for Windows launcher (`<Git>\cmd\git.exe`, `<Git>\bin\git.exe`), the real git
         * and the environment the launcher would give it; null for anything else. Pure apart from
         * `exists`, so tests run it anywhere.
         */
        public static GitLaunch? for_git_for_windows_launcher (string path, GitLaunchFileExists exists) {
            string[] parts = split_windows_path (path);
            int n = parts.length;
            if (n < 3 || parts[n - 1].ascii_down () != "git.exe") {
                return null;
            }
            string dir = parts[n - 2].ascii_down ();
            if (dir != "cmd" && dir != "bin") {
                return null;
            }
            string top = string.joinv ("\\", parts[0 : n - 2]);
            for (int i = 0; i < PREFIXES.length; i++) {
                string bin_dir = top + "\\" + PREFIXES[i] + "\\bin";
                string real = bin_dir + "\\git.exe";
                // `<Git>\mingw64\bin\git.exe` is itself under a "bin" folder; its "top" has no
                // mingw64 inside, so it is left as it is.
                if (exists (real)) {
                    return new GitLaunch (real, bin_dir + ";" + top + "\\usr\\bin", MSYSTEMS[i]);
                }
            }
            return null;
        }

        /** Adds this launch's environment to `launcher`; call before spawnv. */
        public void apply (GLib.SubprocessLauncher launcher) {
            if (path_prefix != null) {
                string? current = launcher.getenv ("PATH");
                string value = (current != null && current != "") ? path_prefix + ";" + current : path_prefix;
                launcher.setenv ("PATH", value, true);
            }
            if (msystem != null) {
                launcher.setenv ("MSYSTEM", msystem, true);
            }
        }

        /* Path components split on either separator; a leading "\\" of a UNC path is kept as "". */
        private static string[] split_windows_path (string path) {
            string normalized = path.replace ("/", "\\");
            while (normalized.has_suffix ("\\")) {
                normalized = normalized.substring (0, normalized.length - 1);
            }
            return normalized.split ("\\");
        }
    }
}
