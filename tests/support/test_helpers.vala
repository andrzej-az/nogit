namespace NoGitTests {

    /*
     * Helpers that several test files used to define privately. There is one copy here.
     */
    public class TestHelpers : GLib.Object {

        /* Delete a file or a directory tree. Missing paths are ignored. Cleanup is best effort. */
        public static void remove_tree (string path) {
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR) && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                GLib.FileUtils.chmod (path, 0755);
                try {
                    var dir = GLib.Dir.open (path);
                    string? name;
                    while ((name = dir.read_name ()) != null) {
                        remove_tree (GLib.Path.build_filename (path, name));
                    }
                } catch (GLib.FileError e) {
                    // Best effort: the directory may have vanished underneath us.
                }
                GLib.DirUtils.remove (path);
            } else if (GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                GLib.FileUtils.chmod (path, 0644);
                GLib.FileUtils.unlink (path);
            }
        }

        /* A new empty directory under the temp dir, named prefix-XXXXXX. */
        public static string make_temp_dir (string prefix) {
            try {
                return GLib.DirUtils.make_tmp (prefix + "-XXXXXX");
            } catch (GLib.FileError e) {
                error ("make_temp_dir failed: %s", e.message);
            }
        }

        /* One branch of commits written with git fast-import: count files, each with content_prefix-NNNN. */
        public static void import_branch_files (string repo, string branch, string content_prefix, int count, int64 epoch) {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.set_cwd (repo);
            launcher.setenv ("LC_ALL", "C", true);
            var stream = new GLib.StringBuilder ();
            stream.append_printf ("commit refs/heads/%s\n", branch);
            stream.append_printf ("committer Perf <perf@example.com> %d +0000\n", (int) epoch);
            string msg = "Import %s\n".printf (branch);
            stream.append_printf ("data %d\n%s\n", msg.length, msg);
            for (int i = 0; i < count; i++) {
                string payload = "%s-%04d\n".printf (content_prefix, i);
                stream.append_printf ("M 100644 inline switch/f%04d.txt\n", i);
                stream.append_printf ("data %d\n%s\n", payload.length, payload);
            }
            stream.append ("done\n");
            try {
                string[] cmd = { "git", "fast-import", "--quiet" };
                var proc = launcher.spawnv (cmd);
                string out_s;
                string err_s;
                proc.communicate_utf8 (stream.str, null, out out_s, out err_s);
                if (!proc.get_successful ()) {
                    error ("fast-import failed: %s", err_s);
                }
            } catch (GLib.Error e) {
                error ("fast-import spawn failed: %s", e.message);
            }
        }

        public static Gee.ArrayList<string> str_list (string[] items) {
            var list = new Gee.ArrayList<string> ();
            foreach (string s in items) {
                list.add (s);
            }
            return list;
        }
    }
}
