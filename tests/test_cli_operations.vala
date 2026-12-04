using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private class TestCliOps : CliOperations {
        public TestCliOps (CliBackend backend) {
            base (backend);
        }

        public async GitResult run_paths_test (RepoInfo r, string[] prefix_args, Gee.List<string> paths) throws GLib.Error {
            return yield run_with_paths (r, prefix_args, paths, null);
        }

        public async GitResult run_write_test (RepoInfo r, string[] args) throws GLib.Error {
            return yield run_write (r, args, null, { 0, 1, 128 }, null);
        }

        public async GitResult run_hooks_test (RepoInfo r, string[] args, string[] hooks) throws GLib.Error {
            return yield run_with_hooks (r, args, null, hooks, null);
        }
    }

    private static RepoInfo open_info (CliBackend backend, string dir) {
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            backend.open.begin (File.new_for_path (dir), null, (o, r) => {
                try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return info;
    }

    private static StatusSnapshot status_of (CliBackend backend, RepoInfo info) {
        StatusSnapshot? snap = null;
        TestAsync.run ((done) => {
            backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return snap;
    }

    /* Review fix: an index lock that goes away within the retry delay does not fail the write. */
    private static void test_index_lock_retry () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_linear ();
            builder.write_text (repo, "file.txt", "edited\n");
            string lock_path = Path.build_filename (repo, ".git", "index.lock");
            FileUtils.set_contents (lock_path, "");
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            ops.index_lock_retry_ms = 300;
            var info = open_info (backend, repo);
            GLib.Timeout.add (100, () => {
                FileUtils.remove (lock_path);   // another tool finishes
                return GLib.Source.REMOVE;
            });
            var paths = new Gee.ArrayList<string> ();
            paths.add ("file.txt");
            TestAsync.run ((done) => {
                ops.stage.begin (info, paths, null, (o, r) => {
                    try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (status_of (backend, info).entries[0].index_status == FileStatus.MODIFIED);
            // A lock that stays is reported as INDEX_LOCKED after the one retry.
            FileUtils.set_contents (lock_path, "");
            builder.write_text (repo, "file.txt", "edited again\n");
            GLib.Error? err = null;
            TestAsync.run ((done) => {
                ops.stage.begin (info, paths, null, (o, r) => {
                    try { ops.stage.end (r); } catch (GLib.Error e) { err = e; }
                    done ();
                });
            });
            assert (err is GitError.INDEX_LOCKED);
            FileUtils.remove (lock_path);
        } catch (GLib.Error e) {
            error ("index lock test failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    /* Review fix: discard with staged changes never deletes a file that is not in HEAD. */
    private static void test_discard_keeps_new_files () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_linear ();
            builder.write_text (repo, "new.txt", "precious\n");
            builder.write_text (repo, "file.txt", "edited\n");
            builder.git (repo, { "add", "new.txt", "file.txt" });
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);
            var paths = new Gee.ArrayList<string> ();
            paths.add ("new.txt");
            paths.add ("file.txt");
            Gee.List<string>? left = null;
            TestAsync.run ((done) => {
                ops.discard.begin (info, paths, true, null, (o, r) => {
                    try { left = ops.discard.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (left.size == 1 && left[0] == "new.txt");
            string content;
            FileUtils.get_contents (Path.build_filename (repo, "new.txt"), out content);
            assert (content == "precious\n");                     // still on disk
            FileUtils.get_contents (Path.build_filename (repo, "file.txt"), out content);
            assert (content == "line 5\n");                       // restored from HEAD
            var snap = status_of (backend, info);
            assert (snap.entries.size == 1 && snap.entries[0].path == "new.txt"
                    && snap.entries[0].worktree_status == FileStatus.UNTRACKED);
        } catch (GLib.Error e) {
            error ("discard test failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    /* Review fix: git prints nothing itself when a hook fails; the installed hook decides. */
    private static void test_hook_failure_detected () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_linear ();
            string hook = Path.build_filename (repo, ".git", "hooks", "pre-commit");
            FileUtils.set_contents (hook, "#!/bin/sh\necho 'lint: 3 problems' >&2\nexit 1\n");
            FileUtils.chmod (hook, 0755);
            builder.write_text (repo, "file.txt", "edited\n");
            builder.git (repo, { "add", "file.txt" });
            var backend = new CliBackend ();
            var ops = new TestCliOps (backend);
            var info = open_info (backend, repo);
            GLib.Error? err = null;
            TestAsync.run ((done) => {
                ops.run_hooks_test.begin (info, { "commit", "-q", "-m", "x" }, { "pre-commit", "commit-msg" }, (o, r) => {
                    try { ops.run_hooks_test.end (r); } catch (GLib.Error e) { err = e; }
                    done ();
                });
            });
            assert (err is GitError.HOOK_FAILED);
            assert ("pre-commit" in err.message && "lint: 3 problems" in err.message);
            // Without the hook, the same failure kind stays what git reported.
            FileUtils.remove (hook);
            err = null;
            TestAsync.run ((done) => {
                ops.run_hooks_test.begin (info, { "commit", "-q", "-m", "x", "--", "no-such-file" }, { "pre-commit" }, (o, r) => {
                    try { ops.run_hooks_test.end (r); } catch (GLib.Error e) { err = e; }
                    done ();
                });
            });
            assert (err != null && !(err is GitError.HOOK_FAILED));
        } catch (GLib.Error e) {
            error ("hook test failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    /* Review fix: index entries keep their mode, and glob characters in names are literal. */
    private static void test_write_index_entry_literal_and_mode () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.write_text (repo, "[ab].txt", "glob\n");
            builder.write_text (repo, "a.txt", "plain\n", true);    // executable; matches the glob
            builder.write_text (repo, "b.txt", "plain\n");
            builder.git (repo, { "add", "." });
            builder.git (repo, { "update-index", "--chmod=+x", "a.txt" });
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "[ab].txt", new Bytes ("edited\n".data), null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string ls = builder.git (repo, { "ls-files", "-s", "--", ":(literal)[ab].txt" });
            assert (ls.has_prefix ("100644 "));
            assert (builder.git (repo, { "show", ":[ab].txt" }) == "edited\n");
            // An executable file keeps its mode.
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "a.txt", new Bytes ("new\n".data), null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "ls-files", "-s", "--", "a.txt" }).has_prefix ("100755 "));
        } finally {
            builder.cleanup ();
        }
    }

    /* Review fix: patches are bytes, so files that are not UTF-8 can be staged. */
    private static void test_apply_patch_non_utf8 () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            uint8[] latin1 = { 'c', 'a', 'f', 0xe9, '\n' };
            builder.write_bytes (repo, "latin1.txt", latin1);
            builder.git (repo, { "add", "latin1.txt" });
            builder.git (repo, { "commit", "-q", "-m", "base" });
            var patch = new ByteArray ();
            patch.append ("--- a/latin1.txt\n+++ b/latin1.txt\n@@ -1 +1 @@\n-caf".data);
            patch.append ({ 0xe9, '\n' });
            patch.append ("+caf".data);
            patch.append ({ 0xe9, '!', '\n' });
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);
            TestAsync.run ((done) => {
                ops.apply_patch.begin (info, ByteArray.free_to_bytes ((owned) patch), ApplyTarget.INDEX, false, null, (o, r) => {
                    try { ops.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Bytes? staged = null;
            TestAsync.run ((done) => {
                backend.read_blob.begin (info, new BlobSpec (BlobKind.INDEX, "latin1.txt"), null, (o, r) => {
                    try { staged = backend.read_blob.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            unowned uint8[] data = staged.get_data ();
            assert (data.length == 6 && data[3] == 0xe9 && data[4] == '!');
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_noop_refresh_and_write_env () {
        var builder = new RepoBuilder ();
        try {
            string repo_dir = builder.build_linear ();
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (repo_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            // Poison EDITOR / GIT_EDITOR / GIT_SEQUENCE_EDITOR: writes must force ':' and never invoke them.
            string? saved_editor = Environment.get_variable ("EDITOR");
            string? saved_git_editor = Environment.get_variable ("GIT_EDITOR");
            string? saved_seq_editor = Environment.get_variable ("GIT_SEQUENCE_EDITOR");
            string sentinel = Path.build_filename (repo_dir, "editor_was_called");
            string fake_editor = Path.build_filename (builder.root_tmp, "fail-editor");
            FileUtils.set_contents (fake_editor, "#!/bin/sh\ntouch '%s'\nexit 1\n".printf (sentinel));
            FileUtils.chmod (fake_editor, 0755);
            Environment.set_variable ("EDITOR", fake_editor, true);
            Environment.set_variable ("GIT_EDITOR", fake_editor, true);
            Environment.set_variable ("GIT_SEQUENCE_EDITOR", fake_editor, true);

            // No-op write: git update-index --refresh works both on clean and dirty worktree.
            TestAsync.run ((done) => {
                ops.refresh_index.begin (info, null, (o, r) => {
                    try { ops.refresh_index.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.write_text (repo_dir, "file.txt", "dirty\n");
            TestAsync.run ((done) => {
                ops.refresh_index.begin (info, null, (o, r) => {
                    try { ops.refresh_index.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!FileUtils.test (sentinel, FileTest.EXISTS));

            // Check that create_launcher sets GIT_EDITOR=: and GIT_SEQUENCE_EDITOR=: and GIT_TERMINAL_PROMPT=0.
            var probe = backend.runner;
            GitResult? env_res = null;
            TestAsync.run ((done) => {
                probe.run.begin (File.new_for_path (repo_dir), { "var", "GIT_EDITOR" }, null, null, (o, r) => {
                    try { env_res = probe.run.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (env_res.stdout_text.strip () == ":");

            // The whole write environment, as a git child process sees it.
            var tops = new TestCliOps (backend);
            GitResult? envs = null;
            TestAsync.run ((done) => {
                tops.run_write_test.begin (info, { "-c", "alias.showenv=!env", "showenv" }, (o, r) => {
                    try { envs = tops.run_write_test.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string env_text = envs.stdout_text;
            assert ("\nGIT_EDITOR=:\n" in "\n" + env_text);
            assert ("\nGIT_SEQUENCE_EDITOR=:\n" in "\n" + env_text);
            assert ("\nGIT_TERMINAL_PROMPT=0\n" in "\n" + env_text);
            assert ("\nLC_ALL=C\n" in "\n" + env_text);
            assert (!("\nGIT_OPTIONAL_LOCKS=0\n" in "\n" + env_text));   // writes take locks

            // A command that would open an editor (commit without a message) must not start it.
            GitResult? commit_res = null;
            TestAsync.run ((done) => {
                tops.run_write_test.begin (info, { "commit", "--allow-empty" }, (o, r) => {
                    try { commit_res = tops.run_write_test.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (commit_res.exit_status != 0);   // empty message: git aborts
            assert (!FileUtils.test (sentinel, FileTest.EXISTS));

            restore_env ("EDITOR", saved_editor);
            restore_env ("GIT_EDITOR", saved_git_editor);
            restore_env ("GIT_SEQUENCE_EDITOR", saved_seq_editor);
        } catch (GLib.Error e) {
            error ("test_noop_refresh_and_write_env failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    private static void restore_env (string name, string? value) {
        if (value != null) {
            Environment.set_variable (name, value, true);
        } else {
            Environment.unset_variable (name);
        }
    }

    private static void test_stdin_special_paths () {
        var builder = new RepoBuilder ();
        try {
            string repo_dir = builder.build_empty ();
            builder.write_text (repo_dir, "with space.txt", "space\n");
            builder.write_text (repo_dir, "with\nnewline.txt", "nl\n");
            builder.write_text (repo_dir, "-leading-dash.txt", "dash\n");

            var backend = new CliBackend ();
            var ops = new TestCliOps (backend);

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (repo_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var paths = new Gee.ArrayList<string> ();
            paths.add ("with space.txt");
            paths.add ("with\nnewline.txt");
            paths.add ("-leading-dash.txt");

            TestAsync.run ((done) => {
                ops.run_paths_test.begin (info, { "add", "--" }, paths, (o, r) => {
                    try { ops.run_paths_test.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            StatusSnapshot? snap = null;
            TestAsync.run ((done) => {
                backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                    try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (snap.entries.size == 3);
            foreach (var entry in snap.entries) {
                assert (entry.index_status == FileStatus.ADDED);
            }
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage_unstage_renames_deletions_unborn () {
        var builder = new RepoBuilder ();
        try {
            // 1. Unborn repository: stage & unstage paths with spaces and leading '-'
            string unborn_dir = builder.build_empty ();
            builder.write_text (unborn_dir, "hello world.txt", "hi\n");
            builder.write_text (unborn_dir, "-dash.txt", "dash\n");

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);

            RepoInfo? u_info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (unborn_dir), null, (o, r) => {
                    try { u_info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var u_paths = new Gee.ArrayList<string> ();
            u_paths.add ("hello world.txt");
            u_paths.add ("-dash.txt");
            TestAsync.run ((done) => {
                ops.stage.begin (u_info, u_paths, null, (o, r) => {
                    try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            StatusSnapshot? u_snap = null;
            TestAsync.run ((done) => {
                backend.status.begin (u_info, new StatusOptions (), null, (o, r) => {
                    try { u_snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (u_snap.entries.size == 2);
            foreach (var e in u_snap.entries) {
                assert (e.index_status == FileStatus.ADDED);
            }

            // Unstage on unborn HEAD uses git rm --cached -r
            TestAsync.run ((done) => {
                ops.unstage.begin (u_info, u_paths, null, (o, r) => {
                    try { ops.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.status.begin (u_info, new StatusOptions (), null, (o, r) => {
                    try { u_snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (u_snap.entries.size == 2);
            foreach (var e in u_snap.entries) {
                assert (e.worktree_status == FileStatus.UNTRACKED);
            }

            // 2. Committed repo: modification, deletion, rename, special path
            string repo_dir = builder.new_dir ("stage_ops");
            builder.git (repo_dir, { "init" });
            builder.write_text (repo_dir, "mod.txt", "v1\n");
            builder.write_text (repo_dir, "del.txt", "bye\n");
            builder.write_text (repo_dir, "old_name.txt", "rename line 1\nrename line 2\nrename line 3\n");
            builder.git (repo_dir, { "add", "." });
            builder.git (repo_dir, { "commit", "-m", "init" });

            builder.write_text (repo_dir, "mod.txt", "v2\n");
            FileUtils.unlink (Path.build_filename (repo_dir, "del.txt"));
            FileUtils.rename (
                Path.build_filename (repo_dir, "old_name.txt"),
                Path.build_filename (repo_dir, "new name.txt")
            );
            builder.write_text (repo_dir, "-extra.txt", "extra\n");

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (repo_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var to_stage = new Gee.ArrayList<string> ();
            to_stage.add ("mod.txt");
            to_stage.add ("del.txt");
            to_stage.add ("old_name.txt");
            to_stage.add ("new name.txt");
            to_stage.add ("-extra.txt");

            TestAsync.run ((done) => {
                ops.stage.begin (info, to_stage, null, (o, r) => {
                    try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            StatusSnapshot? snap = null;
            TestAsync.run ((done) => {
                backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                    try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            bool saw_mod = false, saw_del = false, saw_ren = false, saw_add = false;
            foreach (var e in snap.entries) {
                assert (e.worktree_status == FileStatus.UNMODIFIED);
                if (e.path == "mod.txt" && e.index_status == FileStatus.MODIFIED) saw_mod = true;
                if (e.path == "del.txt" && e.index_status == FileStatus.DELETED) saw_del = true;
                if (e.path == "new name.txt" && e.index_status == FileStatus.RENAMED && e.orig_path == "old_name.txt") saw_ren = true;
                if (e.path == "-extra.txt" && e.index_status == FileStatus.ADDED) saw_add = true;
            }
            assert (saw_mod && saw_del && saw_ren && saw_add);

            // Unstage everything including the rename
            TestAsync.run ((done) => {
                ops.unstage.begin (info, to_stage, null, (o, r) => {
                    try { ops.unstage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                    try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            foreach (var e in snap.entries) {
                assert (e.index_status == FileStatus.UNMODIFIED || e.index_status == FileStatus.UNTRACKED);
            }

            // stage_all stages everything again
            TestAsync.run ((done) => {
                ops.stage_all.begin (info, null, (o, r) => {
                    try { ops.stage_all.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                    try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (snap.entries.size == 4);
            foreach (var e in snap.entries) {
                assert (e.worktree_status == FileStatus.UNMODIFIED);
            }
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage_6000_files_no_main_loop_stall () {
        var builder = new RepoBuilder ();
        try {
            string repo_dir = builder.build_linear ();
            var paths = new Gee.ArrayList<string> ();
            for (int i = 0; i < 6000; i++) {
                string rel = "bulk/dir-%02d/file-%04d.txt".printf (i % 20, i);
                builder.write_text (repo_dir, rel, "content %d\n".printf (i));
                paths.add (rel);
            }

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (repo_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Measure max main-loop gap while staging 6000 paths via stdin.
            int64 last_us = GLib.get_monotonic_time ();
            int64 max_gap_us = 0;
            uint tick_id = GLib.Timeout.add (5, () => {
                int64 now = GLib.get_monotonic_time ();
                int64 gap = now - last_us;
                if (gap > max_gap_us) {
                    max_gap_us = gap;
                }
                last_us = now;
                return GLib.Source.CONTINUE;
            });

            TestAsync.run ((done) => {
                ops.stage.begin (info, paths, null, (o, r) => {
                    try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            }, 30000);
            GLib.Source.remove (tick_id);

            assert (max_gap_us < 50 * 1000);

            StatusSnapshot? snap = null;
            TestAsync.run ((done) => {
                backend.status.begin (info, new StatusOptions (), null, (o, r) => {
                    try { snap = backend.status.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (snap.entries.size == 6000);
            foreach (var e in snap.entries) {
                assert (e.index_status == FileStatus.ADDED);
            }
        } finally {
            builder.cleanup ();
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/cli_ops/noop_refresh_and_write_env", test_noop_refresh_and_write_env);
        Test.add_func ("/cli_ops/stdin_special_paths", test_stdin_special_paths);
        Test.add_func ("/cli_ops/index_lock_retry", test_index_lock_retry);
        Test.add_func ("/cli_ops/discard_keeps_new_files", test_discard_keeps_new_files);
        Test.add_func ("/cli_ops/hook_failure_detected", test_hook_failure_detected);
        Test.add_func ("/cli_ops/write_index_entry_literal_and_mode", test_write_index_entry_literal_and_mode);
        Test.add_func ("/cli_ops/apply_patch_non_utf8", test_apply_patch_non_utf8);
        Test.add_func ("/cli_ops/stage_unstage_renames_deletions_unborn", test_stage_unstage_renames_deletions_unborn);
        Test.add_func ("/cli_ops/stage_6000_files_no_main_loop_stall", test_stage_6000_files_no_main_loop_stall);

        return Test.run ();
    }
}
