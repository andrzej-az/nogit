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
            if (!("pre-commit" in err.message && "lint: 3 problems" in err.message)) {
                // Seen once under parallel load and not reproduced since: keep git's text.
                error ("hook failure message lacks the hook name or output: [%s]", err.message);
            }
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
                ops.write_index_entry.begin (info, "[ab].txt", new Bytes ("edited\n".data), null, null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string ls = builder.git (repo, { "ls-files", "-s", "--", ":(literal)[ab].txt" });
            assert (ls.has_prefix ("100644 "));
            assert (builder.git (repo, { "show", ":[ab].txt" }) == "edited\n");
            // An executable file keeps its mode, and `git diff --cached` against HEAD shows the exact edit.
            builder.git (repo, { "commit", "-q", "-m", "initial executable" });
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "a.txt", new Bytes ("new\n".data), null, null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "ls-files", "-s", "--", "a.txt" }).has_prefix ("100755 "));
            string cached_diff = builder.git (repo, { "diff", "--cached", "--", "a.txt" });
            assert ("-plain" in cached_diff && "+new" in cached_diff);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_write_index_entry_no_filters_crlf_and_conflict () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            // Commit an existing CRLF blob first, then enable `*.txt text=auto`.
            builder.write_bytes (repo, "f.txt", "one\r\ntwo\r\nthree\r\n".data);
            builder.git (repo, { "add", "f.txt" });
            builder.git (repo, { "commit", "-q", "-m", "crlf base" });
            builder.write_text (repo, ".gitattributes", "*.txt text=auto\n");
            builder.git (repo, { "add", ".gitattributes" });
            builder.git (repo, { "commit", "-q", "-m", "enable text=auto" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            string? oid_before = null;
            TestAsync.run ((done) => {
                backend.index_entry_oid.begin (info, "f.txt", null, (o, r) => {
                    try { oid_before = backend.index_entry_oid.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (oid_before != null);

            // Editing one line preserves CRLF bytes (`--no-filters`), so numstat is `1\t1`.
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "f.txt", new Bytes ("one\r\nTWO\r\nthree\r\n".data), oid_before, null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "show", ":f.txt" }) == "one\r\nTWO\r\nthree\r\n");
            string numstat = builder.git (repo, { "diff", "--cached", "--numstat", "--", "f.txt" });
            assert (numstat.has_prefix ("1\t1\t"));

            // Lost-update guard: writing with stale expected_oid after index changed throws CONFLICT.
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "f.txt", new Bytes ("one\r\nTHREE\r\nthree\r\n".data), null, null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Error? conflict_err = null;
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "f.txt", new Bytes ("stale\r\n".data), oid_before, null, (o, r) => {
                    try { ops.write_index_entry.end (r); } catch (GLib.Error e) { conflict_err = e; }
                    done ();
                });
            });
            assert (conflict_err != null && conflict_err is GitError.CONFLICT);
            assert ("changed since editing started" in conflict_err.message);
            assert (builder.git (repo, { "show", ":f.txt" }) == "one\r\nTHREE\r\nthree\r\n");
        } finally {
            builder.cleanup ();
        }
    }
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

    private static void git_apply_check (RepoBuilder builder, string repo_dir, string[] extra_args, GLib.Bytes patch) {
        string patch_path = Path.build_filename (builder.root_tmp, "check.patch");
        try {
            FileUtils.set_data (patch_path, patch.get_data ());
        } catch (GLib.Error e) {
            error ("Failed to write check.patch: %s", e.message);
        }
        var argv = new Gee.ArrayList<string> ();
        argv.add ("apply");
        argv.add ("--check");
        argv.add ("--recount");
        foreach (unowned string a in extra_args) {
            argv.add (a);
        }
        argv.add (patch_path);
        builder.git (repo_dir, argv.to_array ());
    }

    private static Gee.HashSet<LineRef> find_changed_refs (Hunk h, int max_count = -1, bool from_end = false) {
        var list = new Gee.ArrayList<int> ();
        for (int i = 0; i < h.lines.size; i++) {
            var k = h.lines.get (i).kind;
            if (k == DiffLineKind.ADDED || k == DiffLineKind.REMOVED) {
                list.add (i);
            }
        }
        var set = LineRef.new_set ();
        if (max_count < 0 || max_count >= list.size) {
            foreach (int i in list) {
                set.add (new LineRef (0, i));
            }
            return set;
        }
        if (!from_end) {
            for (int k = 0; k < max_count; k++) {
                set.add (new LineRef (0, list.get (k)));
            }
        } else {
            for (int k = list.size - max_count; k < list.size; k++) {
                set.add (new LineRef (0, list.get (k)));
            }
        }
        return set;
    }

    private static FileDiff read_cli_diff (CliBackend backend, RepoInfo info, DiffKind kind, string path) {
        Gee.List<FileDiff>? diffs = null;
        TestAsync.run ((done) => {
            var spec = new DiffSpec ();
            spec.kind = kind;
            spec.paths.add (path);
            spec.context_lines = 1000000;
            backend.diff.begin (info, spec, null, (o, r) => {
                try { diffs = backend.diff.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (diffs != null && diffs.size == 1);
        return diffs.get (0);
    }

    private static void apply_via_cli (CliOperations ops, RepoInfo info, GLib.Bytes patch, ApplyTarget target, bool reverse) {
        TestAsync.run ((done) => {
            ops.apply_patch.begin (info, patch, target, reverse, null, (o, r) => {
                try { ops.apply_patch.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
    }

    private static string read_index_str (CliBackend backend, RepoInfo info, string path) {
        GLib.Bytes? b = null;
        TestAsync.run ((done) => {
            backend.read_blob.begin (info, new BlobSpec (BlobKind.INDEX, path), null, (o, r) => {
                try { b = backend.read_blob.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        unowned uint8[] data = b.get_data ();
        return data.length == 0 ? "" : ((string) data).substring (0, data.length);
    }

    private static Gee.HashSet<LineRef> pick_lines (FileDiff fd, DiffLineKind kind, string text) {
        var set = LineRef.new_set ();
        for (int h = 0; h < fd.hunks.size; h++) {
            for (int l = 0; l < fd.hunks[h].lines.size; l++) {
                var dl = fd.hunks[h].lines[l];
                if (dl.kind == kind && dl.text == text) {
                    set.add (new LineRef (h, l));
                }
            }
        }
        return set;
    }

    private static string read_worktree_str (string repo, string path) {
        string content;
        try {
            FileUtils.get_contents (Path.build_filename (repo, path), out content);
        } catch (GLib.Error e) {
            error ("%s", e.message);
        }
        return content;
    }

    /*
     * Review fix (5.3): a last line without a newline, split across the selection. Before the
     * fix, staging only "+z" glued the lines ("p\nqz").
     */
    private static void test_patch_builder_no_newline_splits () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.write_text (repo, "n.txt", "p\nq");      // last line without newline
            builder.git (repo, { "add", "n.txt" });
            builder.git (repo, { "commit", "-q", "-m", "base" });
            builder.write_text (repo, "n.txt", "p\nz");
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // a) stage only the added "z": q stays, z is added after it.
            var fd = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "n.txt");
            var p = PatchBuilder.for_lines (fd, pick_lines (fd, DiffLineKind.ADDED, "z"), PatchDirection.STAGE);
            git_apply_check (builder, repo, { "--cached" }, p);
            apply_via_cli (ops, info, p, ApplyTarget.INDEX, false);
            assert (read_index_str (backend, info, "n.txt") == "p\nq\nz");
            builder.git (repo, { "reset", "-q" });

            // b) stage only the removed "q": the file then ends after "p".
            fd = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "n.txt");
            p = PatchBuilder.for_lines (fd, pick_lines (fd, DiffLineKind.REMOVED, "q"), PatchDirection.STAGE);
            apply_via_cli (ops, info, p, ApplyTarget.INDEX, false);
            assert (read_index_str (backend, info, "n.txt") == "p\n");
            builder.git (repo, { "reset", "-q" });

            // c) discard only the removal of "q" in the work tree: q comes back before z.
            fd = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "n.txt");
            p = PatchBuilder.for_lines (fd, pick_lines (fd, DiffLineKind.REMOVED, "q"), PatchDirection.REVERT);
            git_apply_check (builder, repo, { "--reverse" }, p);
            apply_via_cli (ops, info, p, ApplyTarget.WORKTREE, true);
            assert (read_worktree_str (repo, "n.txt") == "p\nq\nz");
            builder.write_text (repo, "n.txt", "p\nz");

            // d) discard only the added "z": the file ends after "p".
            fd = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "n.txt");
            p = PatchBuilder.for_lines (fd, pick_lines (fd, DiffLineKind.ADDED, "z"), PatchDirection.REVERT);
            apply_via_cli (ops, info, p, ApplyTarget.WORKTREE, true);
            assert (read_worktree_str (repo, "n.txt") == "p\n");
            builder.write_text (repo, "n.txt", "p\nz");

            // e) everything staged, then unstage only the removal of "q": the index gets q back.
            builder.git (repo, { "add", "n.txt" });
            fd = read_cli_diff (backend, info, DiffKind.INDEX_VS_HEAD, "n.txt");
            p = PatchBuilder.for_lines (fd, pick_lines (fd, DiffLineKind.REMOVED, "q"), PatchDirection.UNSTAGE);
            git_apply_check (builder, repo, { "--cached", "--reverse" }, p);
            apply_via_cli (ops, info, p, ApplyTarget.INDEX, true);
            assert (read_index_str (backend, info, "n.txt") == "p\nq\nz");
        } catch (GitError e) {
            error ("no-newline split test failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    /* Review fix (5.3): a write retires the blob reader without failing a read in flight. */
    private static void test_write_does_not_break_reads_in_flight () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            var big = new StringBuilder ();
            for (int i = 0; i < 200000; i++) {
                big.append ("line %d of a large file\n".printf (i));
            }
            builder.write_text (repo, "big.txt", big.str);
            builder.write_text (repo, "small.txt", "old\n");
            builder.git (repo, { "add", "." });
            builder.git (repo, { "commit", "-q", "-m", "base" });
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);
            read_index_str (backend, info, "small.txt");   // starts the long-lived reader

            // A large read in flight while a write finishes (the write drops the reader).
            GLib.Bytes? big_read = null;
            GLib.Error? read_error = null;
            bool read_done = false;
            backend.read_blob.begin (info, new BlobSpec (BlobKind.INDEX, "big.txt"), null, (o, r) => {
                try { big_read = backend.read_blob.end (r); } catch (GLib.Error e) { read_error = e; }
                read_done = true;
            });
            TestAsync.run ((done) => {
                ops.write_index_entry.begin (info, "small.txt", new Bytes ("new\n".data), null, null, (o, r) => {
                    try { ops.write_index_entry.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            var ctx = MainContext.default ();
            while (!read_done) {
                ctx.iteration (true);
            }
            assert (read_error == null && big_read.get_size () == big.len);
            // Later reads see the write (a fresh reader, not the stale index).
            assert (read_index_str (backend, info, "small.txt") == "new\n");
        } finally {
            builder.cleanup ();
        }
    }

    private static Oid commit_via_cli (CliOperations ops, RepoInfo info, CommitRequest req) {
        Oid? oid = null;
        TestAsync.run ((done) => {
            ops.commit.begin (info, req, null, (o, r) => {
                try { oid = ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        return oid;
    }

    /* Review fixes (5.4): what each commit request records, checked against real git. */
    private static void test_commit_request_semantics () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            foreach (unowned string f in new string[] { "a.txt", "[ab].txt", "s.txt", "old.txt", "k.txt" }) {
                builder.write_text (repo, f, "1\n");
            }
            builder.git (repo, { "add", "." });
            builder.git (repo, { "commit", "-q", "-m", "base" });
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // Glob characters are literal: committing "[ab].txt" leaves a.txt out.
            builder.write_text (repo, "a.txt", "2\n");
            builder.write_text (repo, "[ab].txt", "2\n");
            var only = new Gee.ArrayList<string> ();
            only.add ("[ab].txt");
            commit_via_cli (ops, info, new CommitRequest () { message = "literal", only_paths = only });
            assert (builder.git (repo, { "show", "--name-only", "--format=", "HEAD" }).strip () == "[ab].txt");

            // Staged mode, part of the index: the staged content is committed, the rest stays staged.
            builder.write_text (repo, "s.txt", "staged\n");
            builder.git (repo, { "add", "s.txt", "k.txt", "a.txt" });
            builder.write_text (repo, "s.txt", "worktree\n");
            var idx = new Gee.ArrayList<string> ();
            idx.add ("s.txt");
            commit_via_cli (ops, info, new CommitRequest () { message = "partial index", index_paths = idx });
            assert (builder.git (repo, { "show", "HEAD:s.txt" }) == "staged\n");
            assert (builder.git (repo, { "show", "--name-only", "--format=", "HEAD" }).strip () == "s.txt");
            assert (builder.git (repo, { "diff", "--cached", "--name-only" }).strip () == "a.txt");

            // Amend with nothing checked (local mode): the message only, staged a.txt stays staged.
            commit_via_cli (ops, info, new CommitRequest () {
                message = "partial index, reworded", amend = true, only_paths = new Gee.ArrayList<string> ()
            });
            assert (builder.git (repo, { "log", "-1", "--format=%s" }).strip () == "partial index, reworded");
            assert (builder.git (repo, { "show", "--name-only", "--format=", "HEAD" }).strip () == "s.txt");
            assert (builder.git (repo, { "diff", "--cached", "--name-only" }).strip () == "a.txt");
            builder.git (repo, { "reset", "-q" });

            // A rename commits both sides when both paths are given.
            builder.git (repo, { "mv", "old.txt", "new.txt" });
            var ren = new Gee.ArrayList<string> ();
            ren.add ("new.txt");
            ren.add ("old.txt");
            commit_via_cli (ops, info, new CommitRequest () { message = "rename", only_paths = ren });
            assert (builder.git (repo, { "ls-tree", "--name-only", "HEAD", "old.txt" }).strip () == "");
            assert (builder.git (repo, { "status", "--porcelain", "--", "old.txt", "new.txt" }).strip () == "");

            // A failed commit leaves the index as it was (checked untracked files are unstaged again).
            string hook = Path.build_filename (repo, ".git", "hooks", "pre-commit");
            FileUtils.set_contents (hook, "#!/bin/sh\nexit 1\n");
            FileUtils.chmod (hook, 0755);
            builder.write_text (repo, "brand-new.txt", "n\n");
            var with_new = new Gee.ArrayList<string> ();
            with_new.add ("brand-new.txt");
            GLib.Error? err = null;
            TestAsync.run ((done) => {
                ops.commit.begin (info, new CommitRequest () { message = "x", only_paths = with_new }, null, (o, r) => {
                    try { ops.commit.end (r); } catch (GLib.Error e) { err = e; }
                    done ();
                });
            });
            assert (err is GitError.HOOK_FAILED);
            assert (builder.git (repo, { "status", "--porcelain", "--", "brand-new.txt" }).strip () == "?? brand-new.txt");
        } catch (GLib.Error e) {
            error ("commit request test failed: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_patch_builder_real_git_apply () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            // Commit multi-block file, crlf+tab file, empty file, file-to-empty, no-nl file, deleted file
            var base_multi = new StringBuilder ();
            for (int i = 1; i <= 15; i++) {
                base_multi.append ("line %d\n".printf (i));
            }
            builder.write_text (repo, "multi.txt", base_multi.str);
            builder.write_text (repo, "crlf.txt", "keep\r\nold\r\ntab\there\r\n");
            builder.write_text (repo, "empty_to_full.txt", "");
            builder.write_text (repo, "full_to_empty.txt", "bye1\nbye2\n");
            builder.write_bytes (repo, "nonl.txt", "head\nend_old".data);
            builder.write_text (repo, "del.txt", "d1\nd2\nd3\n");
            builder.git (repo, { "add", "." });
            builder.git (repo, { "commit", "-q", "-m", "base" });

            // Worktree edits
            var wt_multi = new StringBuilder ();
            for (int i = 1; i <= 15; i++) {
                if (i == 2) wt_multi.append ("line 2 edited\n");
                else if (i == 13) wt_multi.append ("line 13 edited\n");
                else wt_multi.append ("line %d\n".printf (i));
            }
            builder.write_text (repo, "multi.txt", wt_multi.str);
            builder.write_text (repo, "crlf.txt", "keep\r\nnew\r\ntab\there\r\n");
            builder.write_text (repo, "empty_to_full.txt", "a\nb\n");
            builder.write_text (repo, "full_to_empty.txt", "");
            builder.write_bytes (repo, "nonl.txt", "head\nend_new".data);
            FileUtils.remove (Path.build_filename (repo, "del.txt"));

            // Added file for partial unstage later
            builder.write_text (repo, "added.txt", "add1\nadd2\nadd3\n");
            builder.git (repo, { "add", "added.txt" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // 1. Multi-block: stage block 1 only, check index + remaining worktree diff, then revert block 2
            var fd_multi = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "multi.txt");
            var first_pair = find_changed_refs (fd_multi.hunks.get (0), 2, false);
            GLib.Bytes p_multi1;
            try {
                p_multi1 = PatchBuilder.for_lines (fd_multi, first_pair, PatchDirection.STAGE);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--cached" }, p_multi1);
            apply_via_cli (ops, info, p_multi1, ApplyTarget.INDEX, false);
            string idx_multi = read_index_str (backend, info, "multi.txt");
            assert ("line 2 edited" in idx_multi && !("line 13 edited" in idx_multi));

            // Revert line 13 in worktree
            var fd_multi_rem = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "multi.txt");
            var rem_pair = find_changed_refs (fd_multi_rem.hunks.get (0));
            GLib.Bytes p_rev;
            try {
                p_rev = PatchBuilder.for_lines (fd_multi_rem, rem_pair, PatchDirection.REVERT);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--reverse" }, p_rev);
            apply_via_cli (ops, info, p_rev, ApplyTarget.WORKTREE, true);
            string wt_after_rev;
            FileUtils.get_contents (Path.build_filename (repo, "multi.txt"), out wt_after_rev);
            assert ("line 2 edited" in wt_after_rev && !("line 13 edited" in wt_after_rev));

            // 2. Partial modified pair stage (only '-') + revert check
            var fd_crlf = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "crlf.txt");
            var p_crlf_all = find_changed_refs (fd_crlf.hunks.get (0));
            GLib.Bytes p_crlf;
            try {
                p_crlf = PatchBuilder.for_lines (fd_crlf, p_crlf_all, PatchDirection.STAGE);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--cached" }, p_crlf);
            apply_via_cli (ops, info, p_crlf, ApplyTarget.INDEX, false);
            assert ("new\r\n" in read_index_str (backend, info, "crlf.txt"));

            // 3. No newline both sides, empty->full, full->empty
            foreach (unowned string fname in new string[] { "nonl.txt", "empty_to_full.txt", "full_to_empty.txt" }) {
                var fd = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, fname);
                var all_refs = find_changed_refs (fd.hunks.get (0));
                GLib.Bytes p;
                try {
                    p = PatchBuilder.for_lines (fd, all_refs, PatchDirection.STAGE);
                } catch (GLib.Error e) { error (e.message); }
                git_apply_check (builder, repo, { "--cached" }, p);
                apply_via_cli (ops, info, p, ApplyTarget.INDEX, false);
            }
            assert (read_index_str (backend, info, "full_to_empty.txt") == "");
            assert (read_index_str (backend, info, "empty_to_full.txt") == "a\nb\n");
            assert (read_index_str (backend, info, "nonl.txt") == "head\nend_new");

            // 4. Removed file partial stage (delete only 'd2') then full stage remainder
            var fd_del = read_cli_diff (backend, info, DiffKind.WORKTREE_VS_INDEX, "del.txt");
            var del_one = LineRef.new_set ();
            del_one.add (new LineRef (0, 1));
            GLib.Bytes p_del_partial;
            try {
                p_del_partial = PatchBuilder.for_lines (fd_del, del_one, PatchDirection.STAGE);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--cached" }, p_del_partial);
            apply_via_cli (ops, info, p_del_partial, ApplyTarget.INDEX, false);
            assert (read_index_str (backend, info, "del.txt") == "d1\nd3\n");

            // 5. Added file partial unstage (line 2), then full unstage remainder
            var fd_add = read_cli_diff (backend, info, DiffKind.INDEX_VS_HEAD, "added.txt");
            var add_mid = LineRef.new_set ();
            add_mid.add (new LineRef (0, 1));
            GLib.Bytes p_add_partial;
            try {
                p_add_partial = PatchBuilder.for_lines (fd_add, add_mid, PatchDirection.UNSTAGE);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--cached", "--reverse" }, p_add_partial);
            apply_via_cli (ops, info, p_add_partial, ApplyTarget.INDEX, true);
            assert (read_index_str (backend, info, "added.txt") == "add1\nadd3\n");

            var fd_add_rem = read_cli_diff (backend, info, DiffKind.INDEX_VS_HEAD, "added.txt");
            GLib.Bytes p_add_all;
            try {
                p_add_all = PatchBuilder.for_lines (fd_add_rem, find_changed_refs (fd_add_rem.hunks.get (0)), PatchDirection.UNSTAGE);
            } catch (GLib.Error e) { error (e.message); }
            git_apply_check (builder, repo, { "--cached", "--reverse" }, p_add_all);
            apply_via_cli (ops, info, p_add_all, ApplyTarget.INDEX, true);
        } catch (GLib.Error e) {
            error ("Unexpected error in test_patch_builder_real_git_apply: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_commit_cli_amend_signoff_hooks_only_unborn_utf8_and_read_git_file () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // read_git_file on missing file returns null; on MERGE_MSG returns contents
            string? missing_git_file = null;
            TestAsync.run ((done) => {
                backend.read_git_file.begin (info, "MERGE_MSG", null, (o, r) => {
                    try { missing_git_file = backend.read_git_file.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (missing_git_file == null);

            FileUtils.set_contents (Path.build_filename (repo, ".git", "MERGE_MSG"), "Merge draft title\n");
            string? merge_msg = null;
            TestAsync.run ((done) => {
                backend.read_git_file.begin (info, "MERGE_MSG", null, (o, r) => {
                    try { merge_msg = backend.read_git_file.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (merge_msg == "Merge draft title\n");

            // 1. Unborn repo first commit with UTF-8 multi-line message + --only staging untracked file
            builder.write_text (repo, "first.txt", "hello\n");
            var only1 = new Gee.ArrayList<string> ();
            only1.add ("first.txt");
            var req1 = new CommitRequest () {
                message = "Feat: initial commit — café 🚀\n\nDetailed UTF-8 body: naïve résumé",
                only_paths = only1
            };
            Oid? oid1 = null;
            TestAsync.run ((done) => {
                ops.commit.begin (info, req1, null, (o, r) => {
                    try { oid1 = ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (oid1 != null);
            assert (oid1.hex == builder.git (repo, { "rev-parse", "HEAD" }).strip ());
            string msg1 = builder.git (repo, { "log", "-1", "--format=%B" }).strip ();
            assert ("café 🚀" in msg1);
            assert ("naïve résumé" in msg1);

            // 2. Amend keeps original author when author == null, then overrides when author specified
            builder.git (repo, { "commit", "--amend", "--author=Orig Author <orig@example.com>", "--no-edit" });
            var req_amend_keep = new CommitRequest () {
                message = "Amended keep author",
                amend = true
            };
            Oid? oid2 = null;
            TestAsync.run ((done) => {
                ops.commit.begin (info, req_amend_keep, null, (o, r) => {
                    try { oid2 = ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (oid2 != null && oid2.hex != oid1.hex);
            assert (builder.git (repo, { "log", "-1", "--format=%an <%ae>" }).strip () == "Orig Author <orig@example.com>");

            var req_amend_override = new CommitRequest () {
                message = "Amended new author",
                amend = true,
                sign_off = true,
                author = "New Author <new@example.com>"
            };
            TestAsync.run ((done) => {
                ops.commit.begin (info, req_amend_override, null, (o, r) => {
                    try { ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "log", "-1", "--format=%an <%ae>" }).strip () == "New Author <new@example.com>");
            assert ("Signed-off-by:" in builder.git (repo, { "log", "-1", "--format=%B" }));

            // 3. Hook failure returns HOOK_FAILED, and no_verify bypasses hook
            string hook = Path.build_filename (repo, ".git", "hooks", "pre-commit");
            FileUtils.set_contents (hook, "#!/bin/sh\necho 'hook blocked' >&2\nexit 1\n");
            FileUtils.chmod (hook, 0755);

            builder.write_text (repo, "staged.txt", "staged content\n");
            var st_list = new Gee.ArrayList<string> ();
            st_list.add ("staged.txt");
            TestAsync.run ((done) => {
                ops.stage.begin (info, st_list, null, (o, r) => {
                    try { ops.stage.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            GLib.Error? hook_err = null;
            TestAsync.run ((done) => {
                var r = new CommitRequest () { message = "Should fail hook" };
                ops.commit.begin (info, r, null, (o, res) => {
                    try { ops.commit.end (res); } catch (GLib.Error e) { hook_err = e; }
                    done ();
                });
            });
            assert (hook_err is GitError.HOOK_FAILED);

            // Commit --only on modified + untracked with no_verify leaves staged.txt still staged
            builder.write_text (repo, "first.txt", "changed for only\n");
            builder.write_text (repo, "untracked_only.txt", "only untracked\n");
            var only2 = new Gee.ArrayList<string> ();
            only2.add ("first.txt");
            only2.add ("untracked_only.txt");
            TestAsync.run ((done) => {
                var r = new CommitRequest () {
                    message = "Only selected paths",
                    no_verify = true,
                    only_paths = only2
                };
                ops.commit.begin (info, r, null, (o, res) => {
                    try { ops.commit.end (res); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            FileUtils.remove (hook);

            string committed_files = builder.git (repo, { "show", "--name-only", "--format=", "HEAD" });
            assert ("first.txt" in committed_files);
            assert ("untracked_only.txt" in committed_files);
            assert (!("staged.txt" in committed_files));

            var snap = status_of (backend, info);
            bool staged_kept = false;
            foreach (var e in snap.entries) {
                if (e.path == "staged.txt" && e.index_status == FileStatus.ADDED) {
                    staged_kept = true;
                }
            }
            assert (staged_kept);
        } catch (GLib.Error e) {
            error ("Unexpected error in test_commit_cli: %s", e.message);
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
        Test.add_func ("/cli_ops/write_index_entry_no_filters_crlf_and_conflict",
            test_write_index_entry_no_filters_crlf_and_conflict);
        Test.add_func ("/cli_ops/apply_patch_non_utf8", test_apply_patch_non_utf8);
        Test.add_func ("/cli_ops/stage_unstage_renames_deletions_unborn", test_stage_unstage_renames_deletions_unborn);
        Test.add_func ("/cli_ops/stage_6000_files_no_main_loop_stall", test_stage_6000_files_no_main_loop_stall);
        Test.add_func ("/cli_ops/patch_builder_real_git_apply", test_patch_builder_real_git_apply);
        Test.add_func ("/cli_ops/commit_request_semantics", test_commit_request_semantics);
        Test.add_func ("/cli_ops/patch_builder_no_newline_splits", test_patch_builder_no_newline_splits);
        Test.add_func ("/cli_ops/write_does_not_break_reads_in_flight", test_write_does_not_break_reads_in_flight);
        Test.add_func ("/cli_ops/commit_amend_signoff_hooks_only_unborn_utf8",
            test_commit_cli_amend_signoff_hooks_only_unborn_utf8_and_read_git_file);

        return Test.run ();
    }
}
