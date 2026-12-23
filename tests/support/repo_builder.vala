namespace NoGitTests {

#if WINDOWS
    [CCode (cname = "CreateSymbolicLinkW", cheader_filename = "windows.h")]
    private extern uint8 win32_create_symbolic_link (void* link_path, void* target_path, uint32 flags);
#endif

    /**
     * `FileUtils.symlink` on every platform: 0 on success. On Windows this needs Developer Mode
     * (or an elevated process), as git's own symlink support does, and `directory` must say
     * whether the target is a folder; elsewhere it is ignored.
     */
    public static int make_symlink (string target, string link_path, bool directory = false) {
#if WINDOWS
        try {
            string16 wlink = link_path.to_utf16 ();
            string16 wtarget = target.replace ("/", "\\").to_utf16 ();
            // 0x2 = SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE (Developer Mode); 0x1 = directory.
            uint32 flags = 0x2 | (directory ? 0x1 : 0x0);
            return win32_create_symbolic_link ((void*) wlink, (void*) wtarget, flags) != 0 ? 0 : -1;
        } catch (GLib.ConvertError e) {
            return -1;
        }
#else
        return FileUtils.symlink (target, link_path);
#endif
    }

    /**
     * Synchronous fixture repository builder using real `git` with deterministic
     * dates, author/committer identities, and isolated config.
     */
    public class RepoBuilder : GLib.Object {
        public string root_tmp { get; private set; }
        public string home_dir { get; private set; }
        private int64 commit_epoch = 1700000000;
        private int repo_seq = 0;

        public RepoBuilder () {
            try {
                root_tmp = GLib.DirUtils.make_tmp ("nogit-repos-XXXXXX");
            } catch (GLib.FileError e) {
                error ("Failed to create temp dir: %s", e.message);
            }
            home_dir = Path.build_filename (root_tmp, "home");
            DirUtils.create_with_parents (home_dir, 0755);
        }

        public void cleanup () {
            remove_recursive (root_tmp);
        }

        public string new_dir (string name) {
            string p = Path.build_filename (root_tmp, "%02d-%s".printf (++repo_seq, name));
            DirUtils.create_with_parents (p, 0755);
            return p;
        }

        public string git (
            string cwd,
            string[] args,
            string? author_name = null,
            string? author_email = null,
            bool allow_nonzero = false,
            string? sequence_editor = null
        ) {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.set_cwd (cwd);
            launcher.unsetenv ("GIT_DIR");
            launcher.unsetenv ("GIT_WORK_TREE");
            launcher.unsetenv ("GIT_INDEX_FILE");
            launcher.setenv ("HOME", home_dir, true);
            launcher.setenv ("GIT_CONFIG_GLOBAL", "/dev/null", true);
            launcher.setenv ("GIT_CONFIG_NOSYSTEM", "1", true);
            launcher.setenv ("LC_ALL", "C", true);

            string aname = author_name ?? "Test Author";
            string aemail = author_email ?? "author@example.com";
            string date_str = "%lld +0000".printf (commit_epoch);
            commit_epoch += 60;

            launcher.setenv ("GIT_AUTHOR_NAME", aname, true);
            launcher.setenv ("GIT_AUTHOR_EMAIL", aemail, true);
            launcher.setenv ("GIT_AUTHOR_DATE", date_str, true);
            launcher.setenv ("GIT_COMMITTER_NAME", aname, true);
            launcher.setenv ("GIT_COMMITTER_EMAIL", aemail, true);
            launcher.setenv ("GIT_COMMITTER_DATE", date_str, true);
            if (sequence_editor != null) {
                launcher.setenv ("GIT_SEQUENCE_EDITOR", sequence_editor, true);
            }

            var argv = new string[7 + args.length];
            argv[0] = "git";
            argv[1] = "-c";
            argv[2] = "init.defaultBranch=main";
            argv[3] = "-c";
            argv[4] = "commit.gpgsign=false";
            argv[5] = "-c";
            argv[6] = "tag.gpgsign=false";
            for (int i = 0; i < args.length; i++) {
                argv[7 + i] = args[i];
            }

            try {
                var proc = launcher.spawnv (argv);
                string stdout_buf;
                string stderr_buf;
                proc.communicate_utf8 (null, null, out stdout_buf, out stderr_buf);
                if (!allow_nonzero && !proc.get_successful ()) {
                    error ("RepoBuilder git %s failed in %s: %s", string.joinv (" ", args), cwd, stderr_buf);
                }
                return stdout_buf;
            } catch (GLib.Error e) {
                error ("RepoBuilder failed to run git: %s", e.message);
            }
        }

        public void write_text (string repo, string rel_path, string content, bool executable = false) {
            string full = Path.build_filename (repo, rel_path);
            string? parent = Path.get_dirname (full);
            if (parent != null) {
                DirUtils.create_with_parents (parent, 0755);
            }
            try {
                FileUtils.set_contents (full, content);
                if (executable) {
                    FileUtils.chmod (full, 0755);
                }
            } catch (GLib.FileError e) {
                error ("write_text failed: %s", e.message);
            }
        }

        public void write_bytes (string repo, string rel_path, uint8[] data) {
            string full = Path.build_filename (repo, rel_path);
            string? parent = Path.get_dirname (full);
            if (parent != null) {
                DirUtils.create_with_parents (parent, 0755);
            }
            try {
                FileUtils.set_data (full, data);
            } catch (GLib.FileError e) {
                error ("write_bytes failed: %s", e.message);
            }
        }

        public void commit_file (string repo, string rel_path, string content, string msg, string? author = null) {
            write_text (repo, rel_path, content);
            git (repo, { "add", "--", rel_path });
            git (repo, { "commit", "-m", msg }, author);
        }

        public string build_empty () {
            string r = new_dir ("empty");
            git (r, { "init" });
            return r;
        }

        public string build_linear () {
            string r = new_dir ("linear");
            git (r, { "init" });
            for (int i = 1; i <= 5; i++) {
                commit_file (r, "file.txt", "line %d\n".printf (i), "Commit %d\n\nBody for commit %d.".printf (i, i));
            }
            return r;
        }

        public string build_branches_merge () {
            string r = new_dir ("branches_merge");
            git (r, { "init" });
            commit_file (r, "base.txt", "base\n", "Base commit");
            git (r, { "tag", "v0.1" });
            git (r, { "checkout", "-b", "feature" });
            commit_file (r, "feat.txt", "feature\n", "Feature work");
            git (r, { "checkout", "main" });
            commit_file (r, "main.txt", "main\n", "Main work");
            git (r, { "merge", "--no-ff", "feature", "-m", "Merge feature" });
            git (r, { "tag", "-a", "v1.0", "-m", "Release 1.0" });
            git (r, { "update-ref", "refs/remotes/origin/topic", git (r, { "rev-parse", "feature" }).strip () });
            return r;
        }

        public string build_worktree_changes () {
            string r = new_dir ("worktree_changes");
            git (r, { "init" });
            write_text (r, ".gitignore", "*.ignored\n");
            write_text (r, "modified_wt.txt", "orig\n");
            write_text (r, "modified_staged.txt", "orig\n");
            write_text (r, "both.txt", "orig\n");
            write_text (r, "deleted_wt.txt", "orig\n");
            write_text (r, "deleted_staged.txt", "orig\n");
            write_text (r, "rename_src.txt", "unique line 1\nunique line 2\nunique line 3\nunique line 4\n");
            write_text (r, "type_chg.txt", "plain file\n");
            write_text (r, "script.sh", "#!/bin/sh\necho hi\n");
            git (r, { "add", "." });
            git (r, { "commit", "-m", "Initial" });

            write_text (r, "modified_wt.txt", "wt change\n");
            write_text (r, "modified_staged.txt", "staged change\n");
            git (r, { "add", "modified_staged.txt" });

            write_text (r, "both.txt", "staged\n");
            git (r, { "add", "both.txt" });
            write_text (r, "both.txt", "unstaged\n");

            FileUtils.unlink (Path.build_filename (r, "deleted_wt.txt"));
            git (r, { "rm", "deleted_staged.txt" });
            git (r, { "mv", "rename_src.txt", "rename_dst.txt" });

            FileUtils.unlink (Path.build_filename (r, "type_chg.txt"));
            if (make_symlink ("modified_wt.txt", Path.build_filename (r, "type_chg.txt")) != 0) {
                error ("symlink failed");
            }

            FileUtils.chmod (Path.build_filename (r, "script.sh"), 0755);
            write_text (r, "untracked.txt", "new\n");
            write_text (r, "skip.ignored", "ignored\n");
            return r;
        }

        public string build_special_paths () {
            string r = new_dir ("special_paths");
            git (r, { "init" });
            write_text (r, "dir with spaces/file name.txt", "spaces\n");
            write_text (r, "žluťoučký.txt", "unicode\n");
            write_text (r, "has\ttab.txt", "tab\n");
            write_text (r, "has\nnewline.txt", "nl\n");
            write_text (r, "-leading-dash.txt", "dash\n");
            write_text (r, "has\"quote.txt", "quote\n");
            write_text (r, "a/b/c/d/deep.txt", "deep\n");
            // Non-UTF-8 Latin-1 filename: "caf\xe9.txt"
            uint8[] latin1_name = {
                (uint8) 'c', (uint8) 'a', (uint8) 'f', (uint8) 0xe9,
                (uint8) '.', (uint8) 't', (uint8) 'x', (uint8) 't', 0
            };
            string latin1_path = Path.build_filename (r, (string) latin1_name);
            try {
                FileUtils.set_contents (latin1_path, "latin1\n");
            } catch (GLib.FileError e) {
                error ("write latin1 failed: %s", e.message);
            }
            git (r, { "add", "--all" });
            git (r, { "commit", "-m", "Special paths" });

            write_text (r, "žluťoučký.txt", "unicode v2\n");
            write_text (r, "-leading-dash.txt", "dash v2\n");
            write_text (r, "has\"quote.txt", "quote v2\n");
            try {
                FileUtils.set_contents (latin1_path, "latin1 modified\n");
            } catch (GLib.FileError e) {
                error ("modify latin1 failed: %s", e.message);
            }
            return r;
        }

        public string build_binary_and_large () {
            string r = new_dir ("binary_and_large");
            git (r, { "init" });
            // Minimal PNG signature + IHDR bytes
            uint8[] png = { 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d };
            write_bytes (r, "image.png", png);
            write_text (r, "no_newline.txt", "line1");
            write_text (r, "crlf.txt", "one\r\ntwo\r\n");

            var big = new GLib.StringBuilder ();
            for (int i = 0; i < 120000; i++) {
                big.append ("0123456789abcdef0123456789abcdef0123456789ab\n");
            }
            write_text (r, "large.txt", big.str);
            git (r, { "add", "." });
            git (r, { "commit", "-m", "Add binary and large" });

            write_text (r, "no_newline.txt", "line1_changed");
            write_text (r, "crlf.txt", "one\r\ntwo_changed\r\n");
            return r;
        }

        public string build_upstream () {
            string bare = new_dir ("upstream_bare");
            git (bare, { "init", "--bare" });

            string r = new_dir ("upstream_local");
            git (r, { "init" });
            commit_file (r, "a.txt", "1\n", "First");
            git (r, { "remote", "add", "origin", bare });
            git (r, { "push", "-u", "origin", "main" });

            // Another clone pushes one commit to origin/main -> local behind 1
            string other = new_dir ("upstream_other");
            git (other, { "clone", bare, "." });
            commit_file (other, "b.txt", "remote\n", "Remote commit");
            git (other, { "push", "origin", "main" });

            // Local makes 2 commits -> ahead 2, behind 1
            git (r, { "fetch", "origin" });
            commit_file (r, "c.txt", "l1\n", "Local 1");
            commit_file (r, "d.txt", "l2\n", "Local 2");

            // Gone branch
            git (r, { "checkout", "-b", "gone-branch", "HEAD~2" });
            git (r, { "push", "-u", "origin", "gone-branch" });
            git (r, { "push", "origin", "--delete", "gone-branch" });
            git (r, { "fetch", "--prune", "origin" });
            git (r, { "checkout", "main" });
            return r;
        }

        public string build_conflict_merge () {
            string r = new_dir ("conflict_merge");
            git (r, { "init" });
            write_text (r, "uu.txt", "base\n");
            write_text (r, "du.txt", "base_du\n");
            git (r, { "add", "." });
            git (r, { "commit", "-m", "Base" });

            git (r, { "checkout", "-b", "side" });
            write_text (r, "uu.txt", "theirs\n");
            write_text (r, "aa.txt", "theirs aa\n");
            git (r, { "add", "." });
            git (r, { "commit", "-m", "Side" });

            git (r, { "checkout", "main" });
            write_text (r, "uu.txt", "ours\n");
            write_text (r, "aa.txt", "ours aa\n");
            git (r, { "rm", "du.txt" });
            git (r, { "add", "uu.txt", "aa.txt" });
            git (r, { "commit", "-m", "Ours" });

            // Modify du.txt on side? Wait: for DU, ours deleted and theirs modified!
            git (r, { "checkout", "side" });
            commit_file (r, "du.txt", "modified by theirs\n", "Modify du");
            git (r, { "checkout", "main" });

            git (r, { "merge", "side" }, null, null, true);
            return r;
        }

        public void build_rebase_in_progress (out string interactive_repo, out string conflict_repo) {
            interactive_repo = new_dir ("rebase_interactive");
            git (interactive_repo, { "init" });
            commit_file (interactive_repo, "a.txt", "1\n", "C1");
            commit_file (interactive_repo, "a.txt", "2\n", "C2");
            commit_file (interactive_repo, "a.txt", "3\n", "C3");
            git (interactive_repo, { "rebase", "-i", "HEAD~2" }, null, null, false, "sed -i '1s/^pick/edit/'");

            conflict_repo = new_dir ("rebase_plain");
            git (conflict_repo, { "init" });
            commit_file (conflict_repo, "x.txt", "base\n", "Base");
            git (conflict_repo, { "checkout", "-b", "topic" });
            commit_file (conflict_repo, "x.txt", "topic\n", "Topic");
            git (conflict_repo, { "checkout", "main" });
            commit_file (conflict_repo, "x.txt", "main\n", "Main");
            git (conflict_repo, { "checkout", "topic" });
            git (conflict_repo, { "rebase", "--apply", "main" }, null, null, true);
        }

        public void build_cherry_pick_and_revert (out string cp_repo, out string rev_repo) {
            cp_repo = new_dir ("cherry_pick");
            git (cp_repo, { "init" });
            commit_file (cp_repo, "f.txt", "base\n", "Base");
            git (cp_repo, { "checkout", "-b", "side" });
            commit_file (cp_repo, "f.txt", "side\n", "Side change");
            string side_oid = git (cp_repo, { "rev-parse", "HEAD" }).strip ();
            git (cp_repo, { "checkout", "main" });
            commit_file (cp_repo, "f.txt", "main\n", "Main change");
            git (cp_repo, { "cherry-pick", side_oid }, null, null, true);

            rev_repo = new_dir ("revert");
            git (rev_repo, { "init" });
            commit_file (rev_repo, "g.txt", "one\n", "C1");
            commit_file (rev_repo, "g.txt", "two\n", "C2");
            string c2 = git (rev_repo, { "rev-parse", "HEAD" }).strip ();
            commit_file (rev_repo, "g.txt", "three\n", "C3");
            git (rev_repo, { "revert", c2 }, null, null, true);
        }

        public string build_detached () {
            string r = new_dir ("detached");
            git (r, { "init" });
            commit_file (r, "a.txt", "1\n", "One");
            git (r, { "tag", "v1" });
            commit_file (r, "a.txt", "2\n", "Two");
            git (r, { "checkout", "v1" });
            return r;
        }

        public string build_stash () {
            string r = new_dir ("stash");
            git (r, { "init" });
            commit_file (r, "a.txt", "0\n", "Base");

            write_text (r, "a.txt", "1\n");
            git (r, { "stash", "push", "-m", "first stash" });

            write_text (r, "a.txt", "2\n");
            git (r, { "stash", "push", "-m", "second stash" });

            write_text (r, "a.txt", "3\n");
            write_text (r, "untracked.txt", "u\n");
            git (r, { "stash", "push", "-u", "-m", "third stash untracked" });
            return r;
        }

        public string build_bare () {
            string src = build_linear ();
            string bare = new_dir ("bare");
            git (bare, { "init", "--bare" });
            git (src, { "remote", "add", "origin", bare });
            git (src, { "push", "origin", "main" });
            return bare;
        }

        public void build_linked_worktree (out string main_repo, out string wt_dir) {
            main_repo = build_linear ();
            git (main_repo, { "branch", "wt-branch" });
            wt_dir = new_dir ("linked_wt");
            // Remove empty dir so `git worktree add` creates it cleanly
            DirUtils.remove (wt_dir);
            git (main_repo, { "worktree", "add", wt_dir, "wt-branch" });
        }

        public string build_submodule () {
            string sub = new_dir ("sub_src");
            git (sub, { "init" });
            commit_file (sub, "lib.txt", "v1\n", "Sub init");

            string r = new_dir ("with_sub");
            git (r, { "init" });
            commit_file (r, "root.txt", "root\n", "Root init");
            git (r, { "-c", "protocol.file.allow=always", "submodule", "add", sub, "deps/sub" });
            git (r, { "commit", "-m", "Add submodule" });

            write_text (Path.build_filename (r, "deps/sub"), "lib.txt", "dirty\n");
            return r;
        }

        public string build_sha256 () {
            string r = new_dir ("sha256");
            git (r, { "init", "--object-format=sha256" });
            commit_file (r, "a.txt", "hello sha256\n", "SHA-256 initial");
            commit_file (r, "a.txt", "hello sha256 v2\n", "SHA-256 second");
            return r;
        }

        public string build_blame () {
            string r = new_dir ("blame");
            git (r, { "init" });
            commit_file (r, "source.txt",
                "alpha line 1\nalpha line 2\nalpha line 3\n" +
                "beta line 1\nbeta line 2\nbeta line 3\n",
                "Initial source", "Alice");

            commit_file (r, "main.txt",
                "header 1\nheader 2\nheader 3\nheader 4\n",
                "Create main.txt", "Bob");

            // Copy block from source.txt into main.txt + add new line by Carol
            commit_file (r, "main.txt",
                "header 1\nheader 2\nheader 3\nheader 4\n" +
                "alpha line 1\nalpha line 2\nalpha line 3\n" +
                "carol line\n",
                "Copy alpha block and add carol line", "Carol");

            // Move beta block from source.txt into main.txt
            write_text (r, "source.txt", "alpha line 1\nalpha line 2\nalpha line 3\n");
            write_text (r, "main.txt",
                "header 1\nheader 2\nheader 3\nheader 4\n" +
                "alpha line 1\nalpha line 2\nalpha line 3\n" +
                "carol line\n" +
                "beta line 1\nbeta line 2\nbeta line 3\n");
            git (r, { "add", "source.txt", "main.txt" });
            git (r, { "commit", "-m", "Move beta block" }, "Bob");
            return r;
        }

        public string build_reflog () {
            string r = new_dir ("reflog");
            git (r, { "init" });
            commit_file (r, "a.txt", "1\n", "First");
            commit_file (r, "a.txt", "2\n", "Second");
            git (r, { "commit", "--amend", "-m", "Second amended" });
            git (r, { "reset", "--hard", "HEAD~1" });
            return r;
        }

        public string build_not_a_repo () {
            return new_dir ("not_a_repo");
        }

        private static void remove_recursive (string path) {
            if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
                FileUtils.chmod (path, 0755);
                try {
                    var dir = Dir.open (path);
                    string? name;
                    while ((name = dir.read_name ()) != null) {
                        remove_recursive (Path.build_filename (path, name));
                    }
                } catch (GLib.FileError e) {
                    // ignore
                }
                DirUtils.remove (path);
            } else if (FileUtils.test (path, FileTest.EXISTS) || FileUtils.test (path, FileTest.IS_SYMLINK)) {
                if (!FileUtils.test (path, FileTest.IS_SYMLINK)) {
                    FileUtils.chmod (path, 0644);
                }
                FileUtils.unlink (path);
            }
        }
    }
}
