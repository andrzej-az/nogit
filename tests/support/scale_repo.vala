namespace NoGitTests {

    /**
     * Generates and caches large fixture repositories for `scale_workflow` using `git fast-import`:
     * 1) `scale-v1`: 1,000,000 commits (merges every ~20 commits, up to 8 lanes), 3,000 branches,
     *    5,000 tags, 20,000 files, checked out working tree, and commit-graph file.
     * 2) `status50k-v1`: 50,000 dirty files (25,000 modified tracked + 25,000 untracked).
     */
    public class ScaleRepo : GLib.Object {
        public const int DEFAULT_COMMITS = 1000000;
        public const int DEFAULT_BRANCHES = 3000;
        public const int DEFAULT_TAGS = 5000;
        public const int DEFAULT_FILES = 20000;
        public const int STATUS_FILES = 50000;

        private const string SCALE_CACHE_VERSION = "scale-v1";
        private const string STATUS_CACHE_VERSION = "status50k-v1";

        public static string cache_root () {
            string base_dir = GLib.Environment.get_user_cache_dir ();
            return GLib.Path.build_filename (base_dir, "nogit-tests");
        }

        public static string ensure_1m_repo () {
            int commits = env_int ("NOGIT_SCALE_COMMITS", DEFAULT_COMMITS);
            int branches = env_int ("NOGIT_SCALE_BRANCHES", DEFAULT_BRANCHES);
            int tags = env_int ("NOGIT_SCALE_TAGS", DEFAULT_TAGS);
            string suffix = (commits == DEFAULT_COMMITS && branches == DEFAULT_BRANCHES && tags == DEFAULT_TAGS)
                ? SCALE_CACHE_VERSION
                : "%s-c%d-b%d-t%d".printf (SCALE_CACHE_VERSION, commits, branches, tags);

            string target = GLib.Path.build_filename (cache_root (), suffix);
            string marker = GLib.Path.build_filename (target, ".ready");
            if (GLib.FileUtils.test (marker, GLib.FileTest.EXISTS)) {
                return target;
            }

            string tmp = target + ".building-%d".printf ((int) Posix.getpid ());
            remove_recursive (tmp);
            remove_recursive (target);
            GLib.DirUtils.create_with_parents (tmp, 0755);

            int64 t0 = GLib.get_monotonic_time ();
            GLib.Test.message ("Building %d-commit scale fixture at %s ...", commits, target);
            run_git (tmp, { "init", "-b", "main" });
            run_git (tmp, { "config", "gc.auto", "0" });
            run_git (tmp, { "config", "user.name", "Scale Author" });
            run_git (tmp, { "config", "user.email", "scale@example.com" });

            generate_fast_import_1m (tmp, commits, branches, tags, DEFAULT_FILES);

            // Drop temporary lane refs used to build parallel branches before merge.
            var del_sb = new GLib.StringBuilder ();
            for (int l = 1; l < 8; l++) {
                del_sb.append_printf ("delete refs/heads/_lane_%d\n", l);
            }
            run_git_stdin (tmp, { "update-ref", "--stdin" }, del_sb.str);

            run_git (tmp, { "checkout", "-f", "main" });
            run_git (tmp, { "commit-graph", "write", "--reachable" });

            if (GLib.FileUtils.rename (tmp, target) != 0) {
                error ("Failed to move built scale repo %s -> %s", tmp, target);
            }
            try {
                GLib.FileUtils.set_contents (marker, "ok\n");
            } catch (GLib.FileError e) {
                error ("Failed to write scale marker: %s", e.message);
            }
            double secs = (GLib.get_monotonic_time () - t0) / 1000000.0;
            GLib.Test.message ("Built scale fixture (%d commits) in %.1f s", commits, secs);
            return target;
        }

        public static string ensure_50k_status_repo () {
            int total = env_int ("NOGIT_SCALE_STATUS_FILES", STATUS_FILES);
            string suffix = (total == STATUS_FILES)
                ? STATUS_CACHE_VERSION
                : "%s-%d".printf (STATUS_CACHE_VERSION, total);
            string target = GLib.Path.build_filename (cache_root (), suffix);
            string marker = GLib.Path.build_filename (target, ".ready");
            if (GLib.FileUtils.test (marker, GLib.FileTest.EXISTS)) {
                return target;
            }

            string tmp = target + ".building-%d".printf ((int) Posix.getpid ());
            remove_recursive (tmp);
            remove_recursive (target);
            GLib.DirUtils.create_with_parents (tmp, 0755);

            int64 t0 = GLib.get_monotonic_time ();
            run_git (tmp, { "init", "-b", "main" });
            run_git (tmp, { "config", "gc.auto", "0" });
            run_git (tmp, { "config", "user.name", "Scale Author" });
            run_git (tmp, { "config", "user.email", "scale@example.com" });

            int tracked_count = total / 2;
            int untracked_count = total - tracked_count;
            generate_status_tree_import (tmp, tracked_count);
            run_git (tmp, { "checkout", "-f", "main" });

            // Modify all tracked files + create untracked files so git status sees `total` dirty entries.
            for (int i = 0; i < tracked_count; i++) {
                string rel = "t%03d/f%03d.txt".printf (i / 250, i % 250);
                write_file_fast (GLib.Path.build_filename (tmp, rel), "modified %d\n".printf (i));
            }
            for (int i = 0; i < untracked_count; i++) {
                string dir = GLib.Path.build_filename (tmp, "u%03d".printf (i / 250));
                if (i % 250 == 0) {
                    GLib.DirUtils.create_with_parents (dir, 0755);
                }
                string full = GLib.Path.build_filename (dir, "u%03d.txt".printf (i % 250));
                write_file_fast (full, "untracked %d\n".printf (i));
            }

            if (GLib.FileUtils.rename (tmp, target) != 0) {
                error ("Failed to move built 50k status repo %s -> %s", tmp, target);
            }
            try {
                GLib.FileUtils.set_contents (marker, "ok\n");
            } catch (GLib.FileError e) {
                error ("Failed to write 50k marker: %s", e.message);
            }
            double secs = (GLib.get_monotonic_time () - t0) / 1000000.0;
            GLib.Test.message ("Built 50k status fixture (%d files) in %.1f s", total, secs);
            return target;
        }

        private static int env_int (string name, int fallback) {
            unowned string? v = GLib.Environment.get_variable (name);
            if (v == null || v == "") {
                return fallback;
            }
            int parsed = int.parse (v);
            return parsed > 0 ? parsed : fallback;
        }

        private static void generate_fast_import_1m (
            string repo_dir,
            int commits,
            int branches,
            int tags,
            int files
        ) {
            var launcher = make_git_launcher (repo_dir, true);
            GLib.Subprocess proc;
            try {
                proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            } catch (GLib.Error e) {
                error ("Failed to spawn git fast-import: %s", e.message);
            }

            GLib.OutputStream? stdin_stream = proc.get_stdin_pipe ();
            if (stdin_stream == null) {
                error ("No stdin pipe on git fast-import");
            }
            var bos = new GLib.BufferedOutputStream.sized (stdin_stream, 1024 * 1024);

            // 1. Pre-populate 100 base blobs (marks :1..:100) for the 20,000 initial files.
            int blob_count = 100;
            for (int b = 1; b <= blob_count; b++) {
                string body = "seed blob %03d\n".printf (b);
                write_str (bos, "blob\nmark :%d\ndata %d\n%s\n".printf (b, body.length, body));
            }

            int64 mark_base = blob_count;
            int64 epoch = 1600000000;
            string[] authors = {
                "Ada Lovelace <ada@example.com>",
                "Grace Hopper <grace@example.com>",
                "Linus Torvalds <linus@example.com>",
                "Margaret Hamilton <margaret@example.com>",
                "Ken Thompson <ken@example.com>",
                "Dennis Ritchie <dennis@example.com>",
                "Barbara Liskov <barbara@example.com>",
                "Donald Knuth <don@example.com>",
                "Alan Turing <alan@example.com>",
                "Frances Allen <frances@example.com>"
            };

            // 2. Commit 1: root commit on main with `files` files.
            int64 m1 = mark_base + 1;
            write_str (bos,
                "commit refs/heads/main\nmark :%lld\nauthor %s %lld +0000\ncommitter %s %lld +0000\ndata 12\nInitial tree\n".printf (
                    m1, authors[0], epoch, authors[0], epoch
                )
            );
            for (int f = 0; f < files; f++) {
                int blob_mark = 1 + (f % blob_count);
                write_str (bos, "M 100644 :%d d%03d/f%03d.txt\n".printf (blob_mark, f / 100, f % 100));
            }
            write_str (bos, "\n");

            int64 main_tip = m1;
            int64[] lane_tip = { m1, 0, 0, 0, 0, 0, 0, 0 };
            int merge_cursor = 1;

            int branch_targets = int.max (0, branches - 1);
            int branch_step = branch_targets > 0 ? int.max (1, commits / branch_targets) : commits + 1;
            int tag_step = tags > 0 ? int.max (1, commits / tags) : commits + 1;
            var branch_marks = new Gee.ArrayList<int> ();
            var tag_marks = new Gee.ArrayList<int> ();

            // 3. Commits 2..commits with merges every 20 commits and up to 8 concurrent lanes.
            int drain_start = int.max (2, commits - 7);
            for (int i = 2; i <= commits; i++) {
                int64 m = mark_base + i;
                int64 ts = epoch + i * 30;
                unowned string auth = authors[i % authors.length];
                int f_idx = i % files;
                string f_path = "d%03d/f%03d.txt".printf (f_idx / 100, f_idx % 100);
                string payload = "c%d\n".printf (i);

                int merge_lane = -1;
                if (i >= drain_start) {
                    for (int l = 1; l < 8; l++) {
                        if (lane_tip[l] != 0) {
                            merge_lane = l;
                            break;
                        }
                    }
                } else if (i % 20 == 0) {
                    for (int k = 0; k < 7; k++) {
                        int cand = 1 + ((merge_cursor + k - 1) % 7);
                        if (lane_tip[cand] != 0) {
                            merge_lane = cand;
                            merge_cursor = 1 + (cand % 7);
                            break;
                        }
                    }
                }

                if (merge_lane > 0) {
                    string msg = "Merge lane %d at %d".printf (merge_lane, i);
                    write_str (bos,
                        "commit refs/heads/main\nmark :%lld\nauthor %s %lld +0000\ncommitter %s %lld +0000\ndata %d\n%s\nfrom :%lld\nmerge :%lld\nM 100644 inline %s\ndata %d\n%s\n".printf (
                            m, auth, ts, auth, ts, msg.length, msg, main_tip, lane_tip[merge_lane], f_path, payload.length, payload
                        )
                    );
                    main_tip = m;
                    lane_tip[0] = m;
                    lane_tip[merge_lane] = 0;
                } else {
                    int lane = (i >= drain_start) ? 0 : (i % 8);
                    string ref_name = (lane == 0) ? "refs/heads/main" : "refs/heads/_lane_%d".printf (lane);
                    int64 parent_m = (lane == 0) ? main_tip : (lane_tip[lane] != 0 ? lane_tip[lane] : main_tip);
                    string msg = (lane == 0)
                        ? "Commit %d on main".printf (i)
                        : "Feature work %d (lane %d)".printf (i, lane);
                    write_str (bos,
                        "commit %s\nmark :%lld\nauthor %s %lld +0000\ncommitter %s %lld +0000\ndata %d\n%s\nfrom :%lld\nM 100644 inline %s\ndata %d\n%s\n".printf (
                            ref_name, m, auth, ts, auth, ts, msg.length, msg, parent_m, f_path, payload.length, payload
                        )
                    );
                    if (lane == 0) {
                        main_tip = m;
                        lane_tip[0] = m;
                    } else {
                        lane_tip[lane] = m;
                    }
                }

                if (branch_marks.size < branch_targets && (i % branch_step == 0 || i == commits)) {
                    branch_marks.add ((int) m);
                }
                if (tag_marks.size < tags && (i % tag_step == 0 || i == commits)) {
                    tag_marks.add ((int) m);
                }
            }

            // Fill remaining branch/tag marks if commits < branches/tags.
            while (branch_marks.size < branch_targets) {
                branch_marks.add ((int) main_tip);
            }
            while (tag_marks.size < tags) {
                tag_marks.add ((int) main_tip);
            }

            for (int b = 0; b < branch_marks.size; b++) {
                write_str (bos, "reset refs/heads/branch-%04d\nfrom :%d\n\n".printf (b + 1, branch_marks.get (b)));
            }
            for (int t = 0; t < tag_marks.size; t++) {
                write_str (bos, "reset refs/tags/tag-%04d\nfrom :%d\n\n".printf (t + 1, tag_marks.get (t)));
            }

            try {
                bos.flush ();
                bos.close ();
                var err_stream = proc.get_stderr_pipe ();
                string err_txt = read_all_text (err_stream);
                proc.wait (null);
                if (!proc.get_successful ()) {
                    error ("git fast-import failed: %s", err_txt);
                }
            } catch (GLib.Error e) {
                error ("git fast-import stream error: %s", e.message);
            }
        }

        private static void generate_status_tree_import (string repo_dir, int file_count) {
            var launcher = make_git_launcher (repo_dir, true);
            GLib.Subprocess proc;
            try {
                proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            } catch (GLib.Error e) {
                error ("Failed to spawn git fast-import for 50k tree: %s", e.message);
            }
            var bos = new GLib.BufferedOutputStream.sized (proc.get_stdin_pipe (), 512 * 1024);
            write_str (bos, "blob\nmark :1\ndata 5\nseed\n");
            write_str (bos,
                "commit refs/heads/main\nmark :2\nauthor Scale Author <scale@example.com> 1700000000 +0000\ncommitter Scale Author <scale@example.com> 1700000000 +0000\ndata 10\nBase tree\n"
            );
            for (int i = 0; i < file_count; i++) {
                write_str (bos, "M 100644 :1 t%03d/f%03d.txt\n".printf (i / 250, i % 250));
            }
            write_str (bos, "\n");
            try {
                bos.flush ();
                bos.close ();
                var err_stream = proc.get_stderr_pipe ();
                string err_txt = read_all_text (err_stream);
                proc.wait (null);
                if (!proc.get_successful ()) {
                    error ("git fast-import (50k) failed: %s", err_txt);
                }
            } catch (GLib.Error e) {
                error ("git fast-import (50k) error: %s", e.message);
            }
        }

        private static string read_all_text (GLib.InputStream? stream) {
            if (stream == null) {
                return "";
            }
            var sb = new GLib.StringBuilder ();
            uint8[] buf = new uint8[4096];
            try {
                while (true) {
                    ssize_t n = stream.read (buf, null);
                    if (n <= 0) {
                        break;
                    }
                    sb.append_len ((string) buf, n);
                }
            } catch (GLib.Error e) {
                // ignore
            }
            return sb.str;
        }

        private static void write_str (GLib.OutputStream os, string s) {
            try {
                size_t written = 0;
                os.write_all (s.data, out written);
            } catch (GLib.Error e) {
                error ("write_str failed: %s", e.message);
            }
        }

        private static void write_file_fast (string path, string content) {
            try {
                GLib.FileUtils.set_contents (path, content);
            } catch (GLib.FileError e) {
                error ("write_file_fast(%s) failed: %s", path, e.message);
            }
        }

        private static GLib.SubprocessLauncher make_git_launcher (string cwd, bool stdin_pipe) {
            var flags = GLib.SubprocessFlags.STDERR_PIPE;
            if (stdin_pipe) {
                flags |= GLib.SubprocessFlags.STDIN_PIPE;
            } else {
                flags |= GLib.SubprocessFlags.STDOUT_PIPE;
            }
            var launcher = new GLib.SubprocessLauncher (flags);
            launcher.set_cwd (cwd);
            launcher.unsetenv ("GIT_DIR");
            launcher.unsetenv ("GIT_WORK_TREE");
            launcher.unsetenv ("GIT_INDEX_FILE");
            launcher.setenv ("GIT_CONFIG_GLOBAL", "/dev/null", true);
            launcher.setenv ("GIT_CONFIG_NOSYSTEM", "1", true);
            launcher.setenv ("LC_ALL", "C", true);
            return launcher;
        }

        private static void run_git (string cwd, string[] args) {
            run_git_stdin (cwd, args, null);
        }

        private static void run_git_stdin (string cwd, string[] args, string? stdin_text) {
            var flags = GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE;
            if (stdin_text != null) {
                flags |= GLib.SubprocessFlags.STDIN_PIPE;
            }
            var launcher = new GLib.SubprocessLauncher (flags);
            launcher.set_cwd (cwd);
            launcher.unsetenv ("GIT_DIR");
            launcher.unsetenv ("GIT_WORK_TREE");
            launcher.unsetenv ("GIT_INDEX_FILE");
            launcher.setenv ("GIT_CONFIG_GLOBAL", "/dev/null", true);
            launcher.setenv ("GIT_CONFIG_NOSYSTEM", "1", true);
            launcher.setenv ("LC_ALL", "C", true);
            var argv = new string[1 + args.length];
            argv[0] = "git";
            for (int i = 0; i < args.length; i++) {
                argv[i + 1] = args[i];
            }
            try {
                var proc = launcher.spawnv (argv);
                string out_buf;
                string err_buf;
                proc.communicate_utf8 (stdin_text, null, out out_buf, out err_buf);
                if (!proc.get_successful ()) {
                    error ("ScaleRepo git %s failed in %s: %s", string.joinv (" ", args), cwd, err_buf);
                }
            } catch (GLib.Error e) {
                error ("ScaleRepo failed running git %s: %s", string.joinv (" ", args), e.message);
            }
        }

        private static void remove_recursive (string path) {
            if (GLib.FileUtils.test (path, GLib.FileTest.IS_DIR) && !GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                GLib.FileUtils.chmod (path, 0755);
                try {
                    var dir = GLib.Dir.open (path);
                    string? name;
                    while ((name = dir.read_name ()) != null) {
                        remove_recursive (GLib.Path.build_filename (path, name));
                    }
                } catch (GLib.FileError e) {
                    // ignore
                }
                GLib.DirUtils.remove (path);
            } else if (GLib.FileUtils.test (path, GLib.FileTest.EXISTS) || GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                if (!GLib.FileUtils.test (path, GLib.FileTest.IS_SYMLINK)) {
                    GLib.FileUtils.chmod (path, 0644);
                }
                GLib.FileUtils.unlink (path);
            }
        }
    }
}
