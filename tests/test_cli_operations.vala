using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private class CliLogSink : GLib.Object, CommitSink {
        public Gee.ArrayList<Commit> commits_list = new Gee.ArrayList<Commit> ();
        public void commits (Gee.List<Commit> batch) {
            commits_list.add_all (batch);
        }
    }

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

    private static void test_branch_operations_cli () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.write_text (repo, "file.txt", "base\n");
            builder.git (repo, { "add", "file.txt" });
            builder.git (repo, { "commit", "-q", "-m", "c1 base" });
            string c1_hex = builder.git (repo, { "rev-parse", "HEAD" }).strip ();

            builder.write_text (repo, "file.txt", "second\n");
            builder.git (repo, { "commit", "-q", "-am", "c2 second" });
            string main_branch = builder.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip ();

            builder.git (repo, { "config", "remote.origin.url", "https://example.invalid/repo.git" });
            builder.git (repo, { "config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*" });
            builder.git (repo, { "update-ref", "refs/remotes/origin/topic", c1_hex });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // 1. Create branch at c1 without checking out
            TestAsync.run ((done) => {
                ops.create_branch.begin (info, "at-c1", c1_hex, false, null, (o, r) => {
                    try { ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip () == main_branch);
            assert (builder.git (repo, { "rev-parse", "at-c1" }).strip () == c1_hex);

            // Duplicate branch throws BRANCH_EXISTS
            GLib.Error? dup_err = null;
            TestAsync.run ((done) => {
                ops.create_branch.begin (info, "at-c1", "HEAD", false, null, (o, r) => {
                    try { ops.create_branch.end (r); } catch (GLib.Error e) { dup_err = e; }
                    done ();
                });
            });
            assert (dup_err is GitError.BRANCH_EXISTS);

            // 2. Switch local to at-c1
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.local ("at-c1"), null, (o, r) => {
                    try { ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip () == "at-c1");
            assert (read_worktree_str (repo, "file.txt") == "base\n");

            // 3. Create + checkout unmerged branch with commit, verify NOT_FULLY_MERGED then force delete
            TestAsync.run ((done) => {
                ops.create_branch.begin (info, "unmerged-topic", "HEAD", true, null, (o, r) => {
                    try { ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.write_text (repo, "topic.txt", "topic\n");
            builder.git (repo, { "add", "topic.txt" });
            builder.git (repo, { "commit", "-q", "-m", "topic commit" });

            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.local (main_branch), null, (o, r) => {
                    try { ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Error? del_err = null;
            TestAsync.run ((done) => {
                ops.delete_branch.begin (info, "unmerged-topic", false, null, (o, r) => {
                    try { ops.delete_branch.end (r); } catch (GLib.Error e) { del_err = e; }
                    done ();
                });
            });
            assert (del_err is GitError.NOT_FULLY_MERGED);
            TestAsync.run ((done) => {
                ops.delete_branch.begin (info, "unmerged-topic", true, null, (o, r) => {
                    try { ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 4. Rename & clean delete merged branch (including branch <-> nested branch/sub round-trip)
            TestAsync.run ((done) => {
                ops.rename_branch.begin (info, "at-c1", "at-c1/sub", null, (o, r) => {
                    try { ops.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "at-c1/sub" }).strip () == c1_hex);
            TestAsync.run ((done) => {
                ops.rename_branch.begin (info, "at-c1/sub", "renamed-c1", null, (o, r) => {
                    try { ops.rename_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "renamed-c1" }).strip () == c1_hex);
            TestAsync.run ((done) => {
                ops.delete_branch.begin (info, "renamed-c1", false, null, (o, r) => {
                    try { ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 5. Switch to remote tracking branch from update-ref
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.remote ("origin/topic"), null, (o, r) => {
                    try { ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip () == "topic");
            assert (builder.git (repo, { "rev-parse", "--abbrev-ref", "@{upstream}" }).strip () == "origin/topic");

            // 6. Detached checkout
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.detached (Oid.parse (c1_hex)), null, (o, r) => {
                    try { ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            HeadInfo? head_after = null;
            TestAsync.run ((done) => {
                backend.head.begin (info, null, (o, r) => {
                    try { head_after = backend.head.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (head_after != null && head_after.detached && Oid.equal (head_after.oid, Oid.parse (c1_hex)));

            // 7. Dirty worktree triggers WOULD_OVERWRITE parsed file list, then stash_push + switch succeeds
            builder.write_text (repo, "file.txt", "dirty worktree edit\n");
            GLib.Error? ovw_err = null;
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.local (main_branch), null, (o, r) => {
                    try { ops.switch_to.end (r); } catch (GLib.Error e) { ovw_err = e; }
                    done ();
                });
            });
            assert (ovw_err is GitError.WOULD_OVERWRITE);
            var ovw_paths = ErrorMapper.parse_would_overwrite_paths (ovw_err.message);
            assert (ovw_paths.size == 1 && ovw_paths.get (0) == "file.txt");

            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "Before switch", false, false, null, (o, r) => {
                    try { ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.local (main_branch), null, (o, r) => {
                    try { ops.switch_to.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip () == main_branch);
            assert ("Before switch" in builder.git (repo, { "stash", "list" }));

            // 8. Combined tracked + untracked WOULD_OVERWRITE parses both lists cleanly
            string combined_stderr =
                "error: Your local changes to the following files would be overwritten by checkout:\n" +
                "\ta.txt\n" +
                "Please commit your changes or stash them before you switch branches.\n" +
                "error: The following untracked working tree files would be overwritten by checkout:\n" +
                "\tu.txt\n" +
                "Please move or remove them before you switch branches.\n" +
                "Aborting";
            var combined = ErrorMapper.parse_would_overwrite_details (combined_stderr);
            assert (combined.tracked.size == 1 && combined.tracked.get (0) == "a.txt");
            assert (combined.untracked.size == 1 && combined.untracked.get (0) == "u.txt");
            assert (combined.all.size == 2 && combined.all.contains ("a.txt") && combined.all.contains ("u.txt"));

            // 9. delete_branch -d checks upstream reachability when configured
            builder.git (repo, { "checkout", "-q", "-b", "merged-to-up", main_branch });
            builder.write_text (repo, "up_only.txt", "u\n");
            builder.git (repo, { "add", "up_only.txt" });
            builder.git (repo, { "commit", "-q", "-m", "upstream only" });
            string up_hex = builder.git (repo, { "rev-parse", "HEAD" }).strip ();
            builder.git (repo, { "update-ref", "refs/remotes/origin/merged-to-up", up_hex });
            builder.git (repo, { "branch", "--set-upstream-to=origin/merged-to-up", "merged-to-up" });
            builder.git (repo, { "checkout", "-q", main_branch });
            TestAsync.run ((done) => {
                ops.delete_branch.begin (info, "merged-to-up", false, null, (o, r) => {
                    try { ops.delete_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Merged to HEAD but not its upstream -> refused with NOT_FULLY_MERGED
            builder.git (repo, { "checkout", "-q", "--orphan", "other-up" });
            builder.write_text (repo, "orphan.txt", "o\n");
            builder.git (repo, { "add", "orphan.txt" });
            builder.git (repo, { "commit", "-q", "-m", "orphan up" });
            string orph_hex = builder.git (repo, { "rev-parse", "HEAD" }).strip ();
            builder.git (repo, { "update-ref", "refs/remotes/origin/other-up", orph_hex });
            builder.git (repo, { "checkout", "-q", main_branch });
            builder.git (repo, { "branch", "-D", "other-up" });
            builder.git (repo, { "branch", "head-only", main_branch });
            builder.git (repo, { "branch", "--set-upstream-to=origin/other-up", "head-only" });
            GLib.Error? up_err = null;
            TestAsync.run ((done) => {
                ops.delete_branch.begin (info, "head-only", false, null, (o, r) => {
                    try { ops.delete_branch.end (r); } catch (GLib.Error e) { up_err = e; }
                    done ();
                });
            });
            assert (up_err is GitError.NOT_FULLY_MERGED);
            builder.git (repo, { "branch", "-D", "head-only" });

            // 10. Branch checked out in another worktree formats clear message
            string wt_dir = DirUtils.make_tmp ("nogit-wt-check-XXXXXX");
            builder.git (repo, { "branch", "wt-branch", main_branch });
            builder.git (repo, { "worktree", "add", "-q", wt_dir, "wt-branch" });
            GLib.Error? wt_err = null;
            TestAsync.run ((done) => {
                ops.switch_to.begin (info, new SwitchTarget.local ("wt-branch"), null, (o, r) => {
                    try { ops.switch_to.end (r); } catch (GLib.Error e) { wt_err = e; }
                    done ();
                });
            });
            builder.git (repo, { "worktree", "remove", "-f", wt_dir });
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (wt_dir));
            assert (wt_err is GitError.LOCKED);
            assert ("Branch 'wt-branch' is checked out in another worktree (" in wt_err.message);

            // 11. Empty/unborn repository: create_branch with empty start & checkout renames unborn branch
            string unborn = builder.build_empty ();
            var unborn_info = open_info (backend, unborn);
            GLib.Error? unborn_err = null;
            TestAsync.run ((done) => {
                ops.create_branch.begin (unborn_info, "no-chk", "", false, null, (o, r) => {
                    try { ops.create_branch.end (r); } catch (GLib.Error e) { unborn_err = e; }
                    done ();
                });
            });
            assert (unborn_err is GitError.NOT_FOUND);
            TestAsync.run ((done) => {
                ops.create_branch.begin (unborn_info, "feature/first", "", true, null, (o, r) => {
                    try { ops.create_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (unborn, { "branch", "--show-current" }).strip () == "feature/first");
        } catch (GLib.Error e) {
            error ("Unexpected error in test_branch_operations_cli: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_tags_and_stashes_cli () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.write_text (repo, "base.txt", "line1\n");
            builder.git (repo, { "add", "base.txt" });
            builder.git (repo, { "commit", "-q", "-m", "c1" });
            string c1_hex = builder.git (repo, { "rev-parse", "HEAD" }).strip ();

            builder.write_text (repo, "base.txt", "line2\n");
            builder.git (repo, { "commit", "-q", "-am", "c2" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // 1. Lightweight + annotated tags, invalid name, duplicate tag, delete tag
            TestAsync.run ((done) => {
                ops.create_tag.begin (info, "v0.1-lw", c1_hex, null, null, (o, r) => {
                    try { ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "cat-file", "-t", "v0.1-lw" }).strip () == "commit");
            assert (builder.git (repo, { "rev-parse", "v0.1-lw^{commit}" }).strip () == c1_hex);

            TestAsync.run ((done) => {
                ops.create_tag.begin (info, "v1.0-ann", "HEAD", "Release 1.0\n#123 fixed crash\nBody line", null, (o, r) => {
                    try { ops.create_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "cat-file", "-t", "v1.0-ann" }).strip () == "tag");
            string ann_obj = builder.git (repo, { "cat-file", "-p", "v1.0-ann" });
            assert ("Release 1.0" in ann_obj && "#123 fixed crash" in ann_obj && "Body line" in ann_obj);

            GLib.Error? dup_tag_err = null;
            TestAsync.run ((done) => {
                ops.create_tag.begin (info, "v1.0-ann", "HEAD", null, null, (o, r) => {
                    try { ops.create_tag.end (r); } catch (GLib.Error e) { dup_tag_err = e; }
                    done ();
                });
            });
            assert (dup_tag_err != null);

            GLib.Error? bad_tag_err = null;
            TestAsync.run ((done) => {
                ops.create_tag.begin (info, "bad..tag", "HEAD", null, null, (o, r) => {
                    try { ops.create_tag.end (r); } catch (GLib.Error e) { bad_tag_err = e; }
                    done ();
                });
            });
            assert (bad_tag_err is GitError.INVALID_REF_NAME);

            TestAsync.run ((done) => {
                ops.delete_tag.begin (info, "v0.1-lw", null, (o, r) => {
                    try { ops.delete_tag.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!("v0.1-lw" in builder.git (repo, { "tag", "--list" })));

            // 1b. Save stash refuses clean tree and untracked-only without -u (Review Finding 3)
            GLib.Error? clean_stash_err = null;
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "empty", false, false, null, (o, r) => {
                    try { ops.stash_push.end (r); } catch (GLib.Error e) { clean_stash_err = e; }
                    done ();
                });
            });
            assert (clean_stash_err is GitError.NOTHING_TO_COMMIT);

            builder.write_text (repo, "only_untracked.txt", "u\n");
            GLib.Error? untr_only_err = null;
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "untracked ignored", false, false, null, (o, r) => {
                    try { ops.stash_push.end (r); } catch (GLib.Error e) { untr_only_err = e; }
                    done ();
                });
            });
            assert (untr_only_err is GitError.NOTHING_TO_COMMIT);
            assert ("Include untracked files" in untr_only_err.message);
            FileUtils.remove (Path.build_filename (repo, "only_untracked.txt"));

            // 2. Stash push with --include-untracked and --keep-index
            builder.write_text (repo, "base.txt", "staged-keep\n");
            builder.git (repo, { "add", "base.txt" });
            builder.write_text (repo, "base.txt", "staged-keep\nunstaged-part\n");
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "keep idx", false, true, null, (o, r) => {
                    try { ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (repo, "base.txt") == "staged-keep\n");
            assert ("staged-keep\n" in builder.git (repo, { "diff", "--cached" }));

            builder.git (repo, { "reset", "-q", "--hard", "HEAD" });
            builder.write_text (repo, "base.txt", "tracked-with-untr\n");
            builder.write_text (repo, "new_untracked.txt", "u-content\n");
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "with untracked", true, false, null, (o, r) => {
                    try { ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!FileUtils.test (Path.build_filename (repo, "new_untracked.txt"), FileTest.EXISTS));
            Oid untr_stash_oid = Oid.parse (builder.git (repo, { "rev-parse", "stash@{0}" }).strip ());

            // Stash commit_details + diff includes 3rd-parent untracked file (Finding 5)
            CommitDetails? cli_sdet = null;
            TestAsync.run ((done) => {
                backend.commit_details.begin (info, untr_stash_oid, null, (o, r) => {
                    try { cli_sdet = backend.commit_details.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            bool saw_base_c = false;
            bool saw_untr_c = false;
            foreach (var ch in cli_sdet.changes) {
                if (ch.path == "base.txt") saw_base_c = true;
                if (ch.path == "new_untracked.txt") saw_untr_c = true;
            }
            assert (saw_base_c && saw_untr_c);

            // Review Finding 2: Stale stash entry OID mismatch refuses apply/pop/drop after push
            Oid shifted_oid = Oid.parse (builder.git (repo, { "rev-parse", "stash@{1}" }).strip ());
            foreach (int mode in new int[] { 0, 1, 2 }) {
                GLib.Error? stale_err = null;
                TestAsync.run ((done) => {
                    if (mode == 2) {
                        ops.stash_drop.begin (info, 0, null, shifted_oid, (o, r) => {
                            try { ops.stash_drop.end (r); } catch (GLib.Error e) { stale_err = e; }
                            done ();
                        });
                    } else {
                        ops.stash_apply.begin (info, 0, mode == 1, null, shifted_oid, (o, r) => {
                            try { ops.stash_apply.end (r); } catch (GLib.Error e) { stale_err = e; }
                            done ();
                        });
                    }
                });
                assert (stale_err is GitError.CONFLICT);
            }
            assert ("stash@{1}" in builder.git (repo, { "stash", "list" }));

            // Review Finding 4: Untracked collision applies tracked changes first, throws STASH_UNTRACKED_EXISTS, keeps stash
            builder.write_text (repo, "new_untracked.txt", "existing-untracked\n");
            GLib.Error? untr_coll_err = null;
            TestAsync.run ((done) => {
                ops.stash_apply.begin (info, 0, true, null, untr_stash_oid, (o, r) => {
                    try { ops.stash_apply.end (r); } catch (GLib.Error e) { untr_coll_err = e; }
                    done ();
                });
            });
            assert (untr_coll_err is GitError.STASH_UNTRACKED_EXISTS);
            assert ("new_untracked.txt" in untr_coll_err.message);
            assert (read_worktree_str (repo, "base.txt") == "tracked-with-untr\n");
            assert (read_worktree_str (repo, "new_untracked.txt") == "existing-untracked\n");
            assert ("stash@{1}" in builder.git (repo, { "stash", "list" }));
            builder.git (repo, { "checkout", "--", "base.txt" });
            FileUtils.remove (Path.build_filename (repo, "new_untracked.txt"));

            // 3. Apply by index (pop=false keeps both stashes), pop by index, drop by index
            TestAsync.run ((done) => {
                ops.stash_apply.begin (info, 0, false, null, null, (o, r) => {
                    try { ops.stash_apply.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (repo, "new_untracked.txt") == "u-content\n");
            assert ("stash@{1}" in builder.git (repo, { "stash", "list" }));

            builder.git (repo, { "checkout", "--", "base.txt" });
            FileUtils.remove (Path.build_filename (repo, "new_untracked.txt"));
            TestAsync.run ((done) => {
                ops.stash_apply.begin (info, 0, true, null, null, (o, r) => {
                    try { ops.stash_apply.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (repo, "new_untracked.txt") == "u-content\n");
            assert (!("stash@{1}" in builder.git (repo, { "stash", "list" })));

            TestAsync.run ((done) => {
                ops.stash_drop.begin (info, 0, null, null, (o, r) => {
                    try { ops.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "stash", "list" }).strip () == "");

            // 4. Conflicting stash apply throws STASH_CONFLICT, leaves conflict, keeps stash
            FileUtils.remove (Path.build_filename (repo, "new_untracked.txt"));
            builder.write_text (repo, "base.txt", "stash-branch-val\n");
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "conflict stash", false, false, null, (o, r) => {
                    try { ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.write_text (repo, "base.txt", "upstream-val\n");
            builder.git (repo, { "commit", "-q", "-am", "c3 diverge" });

            GLib.Error? conflict_err = null;
            TestAsync.run ((done) => {
                ops.stash_apply.begin (info, 0, true, null, null, (o, r) => {
                    try { ops.stash_apply.end (r); } catch (GLib.Error e) { conflict_err = e; }
                    done ();
                });
            });
            assert (conflict_err is GitError.STASH_CONFLICT);
            assert ("conflict stash" in builder.git (repo, { "stash", "list" }));
            assert ("UU base.txt" in builder.git (repo, { "status", "--short" }));
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_reset_revert_abort_and_recyclable_cli () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_empty ();
            builder.write_text (repo, "file.txt", "c1\n");
            builder.git (repo, { "add", "file.txt" });
            builder.git (repo, { "commit", "-q", "-m", "c1" });
            Oid c1 = Oid.parse (builder.git (repo, { "rev-parse", "HEAD" }).strip ());

            builder.write_text (repo, "file.txt", "c2\n");
            builder.git (repo, { "commit", "-q", "-am", "c2" });
            Oid c2 = Oid.parse (builder.git (repo, { "rev-parse", "HEAD" }).strip ());

            builder.write_text (repo, "file.txt", "c3\n");
            builder.git (repo, { "commit", "-q", "-am", "c3" });
            Oid c3 = Oid.parse (builder.git (repo, { "rev-parse", "HEAD" }).strip ());

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // 1. Soft reset c3 -> c2 keeps c3 change staged
            TestAsync.run ((done) => {
                ops.reset.begin (info, c2, ResetMode.SOFT, null, (o, r) => {
                    try { ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "HEAD" }).strip () == c2.hex);
            assert ("M  file.txt" in builder.git (repo, { "status", "--short" }));

            // 2. Mixed reset c2 -> c1 unstages into working tree
            TestAsync.run ((done) => {
                ops.reset.begin (info, c1, ResetMode.MIXED, null, (o, r) => {
                    try { ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "rev-parse", "HEAD" }).strip () == c1.hex);
            assert (" M file.txt" in builder.git (repo, { "status", "--short" }));
            assert (read_worktree_str (repo, "file.txt") == "c3\n");

            // 3. Hard reset discards tracked changes, leaves untracked file alone
            builder.write_text (repo, "keep_untr.txt", "keep\n");
            TestAsync.run ((done) => {
                ops.reset.begin (info, c1, ResetMode.HARD, null, (o, r) => {
                    try { ops.reset.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (repo, "file.txt") == "c1\n");
            assert (read_worktree_str (repo, "keep_untr.txt") == "keep\n");
            FileUtils.remove (Path.build_filename (repo, "keep_untr.txt"));

            // 4. Recyclable commits & LogQuery.include_reflog find c2 & c3 after hard reset, excluding live stashes
            builder.write_text (repo, "file.txt", "stashed-work\n");
            TestAsync.run ((done) => {
                ops.stash_push.begin (info, "live stash", true, false, null, (o, r) => {
                    try { ops.stash_push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            Gee.Set<string>? rec = null;
            TestAsync.run ((done) => {
                backend.recyclable_commits.begin (info, null, (o, r) => {
                    try { rec = backend.recyclable_commits.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rec != null && rec.size == 2);
            assert (rec.contains (c2.hex) && rec.contains (c3.hex) && !rec.contains (c1.hex));

            var norm_sink = new CliLogSink ();
            TestAsync.run ((done) => {
                backend.log.begin (info, new LogQuery (), norm_sink, null, (o, r) => {
                    try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (norm_sink.commits_list.size == 1);

            var reflog_sink = new CliLogSink ();
            TestAsync.run ((done) => {
                backend.log.begin (info, new LogQuery () { include_reflog = true }, reflog_sink, null, (o, r) => {
                    try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (reflog_sink.commits_list.size == 3);

            Oid? stash0_oid = null;
            TestAsync.run ((done) => {
                backend.stashes.begin (info, null, (o, r) => {
                    try {
                        var sl = backend.stashes.end (r);
                        if (sl.size > 0) stash0_oid = sl.get (0).oid;
                        done ();
                    } catch (GLib.Error e) { done (e); }
                });
            });
            assert (stash0_oid != null);
            foreach (var cm_item in reflog_sink.commits_list) {
                assert (!Oid.equal (cm_item.oid, stash0_oid));
            }
            TestAsync.run ((done) => {
                ops.stash_drop.begin (info, 0, null, stash0_oid, (o, r) => {
                    try { ops.stash_drop.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Huge extra_revisions list (>2.4MB > E2BIG argv limit) streams cleanly via --stdin
            var huge_q = new LogQuery ();
            for (int i = 0; i < 60000; i++) {
                huge_q.extra_revisions.add ((i % 2 == 0) ? c2.hex : c3.hex);
            }
            var huge_sink = new CliLogSink ();
            TestAsync.run ((done) => {
                backend.log.begin (info, huge_q, huge_sink, null, (o, r) => {
                    try { backend.log.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (huge_sink.commits_list.size == 3);

            // 5. Clean revert + conflicting revert + abort
            builder.write_text (repo, "other.txt", "v1\n");
            builder.git (repo, { "add", "other.txt" });
            builder.git (repo, { "commit", "-q", "-m", "add other" });
            Oid add_other = Oid.parse (builder.git (repo, { "rev-parse", "HEAD" }).strip ());

            OpStatus rev_ok = OpStatus.CONFLICTS;
            TestAsync.run ((done) => {
                ops.revert.begin (info, add_other, null, (o, r) => {
                    try { rev_ok = ops.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rev_ok == OpStatus.OK);
            assert (!FileUtils.test (Path.build_filename (repo, "other.txt"), FileTest.EXISTS));
            assert ("Revert \"add other\"" in builder.git (repo, { "log", "-1", "--format=%s" }));

            // Conflicting revert on file.txt: commit A ("file.txt" = a), then B ("file.txt" = b), revert A -> conflict
            builder.write_text (repo, "file.txt", "side-a\n");
            builder.git (repo, { "commit", "-q", "-am", "edit a" });
            Oid edit_a = Oid.parse (builder.git (repo, { "rev-parse", "HEAD" }).strip ());
            builder.write_text (repo, "file.txt", "side-b\n");
            builder.git (repo, { "commit", "-q", "-am", "edit b" });

            OpStatus rev_conf = OpStatus.OK;
            TestAsync.run ((done) => {
                ops.revert.begin (info, edit_a, null, (o, r) => {
                    try { rev_conf = ops.revert.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rev_conf == OpStatus.CONFLICTS);
            assert (RepoInfoParser.detect_state (info.git_dir) == RepoState.REVERTING);

            TestAsync.run ((done) => {
                ops.abort_operation.begin (info, null, (o, r) => {
                    try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (RepoInfoParser.detect_state (info.git_dir) == RepoState.CLEAN);
            assert (read_worktree_str (repo, "file.txt") == "side-b\n");
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_config_remotes_and_init_cli () {
        var builder = new RepoBuilder ();
        string? orig_cfg_global = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        string? orig_cfg_nosys = Environment.get_variable ("GIT_CONFIG_NOSYSTEM");
        string? extra_tmp = null;
        try {
            extra_tmp = DirUtils.make_tmp ("nogit-cli-step59-XXXXXX");
            string repo = builder.build_empty ();
            builder.write_text (repo, "f.txt", "1\n");
            builder.git (repo, { "add", "f.txt" });
            builder.git (repo, { "commit", "-q", "-m", "c1" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);

            // 1. Config set & unset (local overrides, exit 5 unset when missing tolerated)
            TestAsync.run ((done) => {
                ops.set_config.begin (info, "user.name", "-Dash Local Name", null, (o, r) => {
                    try { ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.set_config.begin (info, "user.email", "cli59@example.com", null, (o, r) => {
                    try { ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ConfigSnapshot? cfg = null;
            TestAsync.run ((done) => {
                backend.config.begin (info, null, (o, r) => {
                    try { cfg = backend.config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cfg != null && cfg.get_string ("user.name") == "-Dash Local Name");
            assert (cfg.get_string ("user.email") == "cli59@example.com");

            TestAsync.run ((done) => {
                ops.set_config.begin (info, "user.name", null, null, (o, r) => {
                    try { ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            // Unsetting an already unset key succeeds cleanly
            TestAsync.run ((done) => {
                ops.set_config.begin (info, "user.name", null, null, (o, r) => {
                    try { ops.set_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.config.begin (info, null, (o, r) => {
                    try { cfg = backend.config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            bool has_local_name = false;
            foreach (var e in cfg.entries) {
                if (e.scope == ConfigScope.LOCAL && e.key.ascii_down () == "user.name") {
                    has_local_name = true;
                }
            }
            assert (!has_local_name);

            // 2. Remotes: add / set-url / rename / remove + missing error
            TestAsync.run ((done) => {
                ops.remote_add.begin (info, "origin", "https://example.com/a.git", null, (o, r) => {
                    try { ops.remote_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert ("https://example.com/a.git" in builder.git (repo, { "remote", "-v" }));

            TestAsync.run ((done) => {
                ops.remote_set_url.begin (info, "origin", "git@example.com:team/b.git", null, (o, r) => {
                    try { ops.remote_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert ("git@example.com:team/b.git" in builder.git (repo, { "remote", "-v" }));

            TestAsync.run ((done) => {
                ops.remote_rename.begin (info, "origin", "upstream", null, (o, r) => {
                    try { ops.remote_rename.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert ("upstream\tgit@example.com:team/b.git" in builder.git (repo, { "remote", "-v" }));

            TestAsync.run ((done) => {
                ops.remote_remove.begin (info, "upstream", null, (o, r) => {
                    try { ops.remote_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (repo, { "remote" }).strip () == "");

            GLib.Error? miss_err = null;
            TestAsync.run ((done) => {
                ops.remote_remove.begin (info, "upstream", null, (o, r) => {
                    try { ops.remote_remove.end (r); } catch (GLib.Error e) { miss_err = e; }
                    done ();
                });
            });
            assert (miss_err is GitError.NOT_FOUND);

            // 3. Init: explicit branch, global init.defaultBranch fallback, and default 'main'
            string gcfg = Path.build_filename (extra_tmp, "gitconfig");
            FileUtils.set_contents (gcfg, "[init]\n\tdefaultBranch = trunk\n");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", gcfg, true);
            Environment.set_variable ("GIT_CONFIG_NOSYSTEM", "1", true);

            string init_trunk = Path.build_filename (extra_tmp, "repo-trunk");
            RepoInfo? trunk_info = null;
            TestAsync.run ((done) => {
                ops.init.begin (File.new_for_path (init_trunk), null, null, (o, r) => {
                    try { trunk_info = ops.init.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (trunk_info != null);
            assert (builder.git (init_trunk, { "symbolic-ref", "--short", "HEAD" }).strip () == "trunk");

            // Empty defaultBranch falls back to 'main'
            FileUtils.set_contents (gcfg, "");
            string init_main = Path.build_filename (extra_tmp, "repo-main");
            RepoInfo? main_info = null;
            TestAsync.run ((done) => {
                ops.init.begin (File.new_for_path (init_main), null, null, (o, r) => {
                    try { main_info = ops.init.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (main_info != null);
            assert (builder.git (init_main, { "symbolic-ref", "--short", "HEAD" }).strip () == "main");

            string init_explicit = Path.build_filename (extra_tmp, "repo-dev");
            TestAsync.run ((done) => {
                ops.init.begin (File.new_for_path (init_explicit), "develop", null, (o, r) => {
                    try { ops.init.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (init_explicit, { "symbolic-ref", "--short", "HEAD" }).strip () == "develop");
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            restore_env ("GIT_CONFIG_GLOBAL", orig_cfg_global);
            restore_env ("GIT_CONFIG_NOSYSTEM", orig_cfg_nosys);
            if (extra_tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (extra_tmp)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private class TestProgressSink : GLib.Object, ProgressSink {
        public int report_count = 0;
        public Gee.ArrayList<string> phases = new Gee.ArrayList<string> ();
        public Gee.ArrayList<string> messages = new Gee.ArrayList<string> ();
        public double max_fraction = -1.0;
        public GLib.Cancellable? cancel_on_first = null;

        public void report (string phase, double fraction, string detail) {
            report_count++;
            phases.add (phase);
            if (fraction > max_fraction) {
                max_fraction = fraction;
            }
            if (cancel_on_first != null && !cancel_on_first.is_cancelled ()) {
                cancel_on_first.cancel ();
            }
        }

        public void server_message (string line) {
            messages.add (line);
        }
    }

    private static void test_fetch_progress_and_cancel_cli () {
        var builder = new RepoBuilder ();
        string? bare = null;
        string? clone_dir = null;
        try {
            bare = DirUtils.make_tmp ("nogit-bare-61-XXXXXX");
            clone_dir = DirUtils.make_tmp ("nogit-clone-61-XXXXXX");
            builder.git (bare, { "init", "--bare", "--initial-branch=main" });

            string seed = builder.build_empty ();
            builder.write_text (seed, "a.txt", "v1\n");
            builder.git (seed, { "add", "a.txt" });
            builder.git (seed, { "commit", "-m", "initial" });
            builder.git (seed, { "push", bare, "HEAD:refs/heads/main" });

            builder.git (clone_dir, { "clone", "file://" + bare, "." });
            string tip_before = builder.git (clone_dir, { "rev-parse", "refs/remotes/origin/main" }).strip ();

            // Push 40 commits to bare so fetch has real work and progress lines
            for (int i = 0; i < 40; i++) {
                builder.write_text (seed, "a.txt", "line-%d\n".printf (i));
                builder.git (seed, { "commit", "-am", "c-%d".printf (i) });
            }
            builder.git (seed, { "push", bare, "HEAD:refs/heads/main" });
            string bare_tip = builder.git (bare, { "rev-parse", "refs/heads/main" }).strip ();
            assert (bare_tip != tip_before);

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (clone_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            var sink = new TestProgressSink ();
            TestAsync.run ((done) => {
                ops.fetch.begin (info, new FetchRequest () { remote = "origin" }, sink, null, null, (o, r) => {
                    try { ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sink.report_count > 0);
            string tip_after = builder.git (clone_dir, { "rev-parse", "refs/remotes/origin/main" }).strip ();
            assert (tip_after == bare_tip);

            // Cancel a pre-cancelled fetch: refs remain untouched
            builder.write_text (seed, "a.txt", "more\n");
            builder.git (seed, { "commit", "-am", "after-fetch" });
            builder.git (seed, { "push", bare, "HEAD:refs/heads/main" });
            var cancel = new GLib.Cancellable ();
            cancel.cancel ();
            GLib.Error? cancel_err = null;
            TestAsync.run ((done) => {
                ops.fetch.begin (info, new FetchRequest () { remote = "origin" }, null, cancel, null, (o, r) => {
                    try { ops.fetch.end (r); } catch (GLib.Error e) { cancel_err = e; }
                    done ();
                });
            });
            assert (cancel_err is GLib.IOError.CANCELLED);
            assert (builder.git (clone_dir, { "rev-parse", "refs/remotes/origin/main" }).strip () == bare_tip);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (bare != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (bare)); } catch (GLib.Error _e) {}
            }
            if (clone_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (clone_dir)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void test_fetch_new_updated_deleted_and_prune_cli () {
        var builder = new RepoBuilder ();
        string? bare = null;
        string? clone_dir = null;
        try {
            bare = DirUtils.make_tmp ("nogit-bare-63-XXXXXX");
            clone_dir = DirUtils.make_tmp ("nogit-clone-63-XXXXXX");
            builder.git (bare, { "init", "--bare", "--initial-branch=main" });

            string seed = builder.build_empty ();
            builder.write_text (seed, "a.txt", "v1\n");
            builder.git (seed, { "add", "a.txt" });
            builder.git (seed, { "commit", "-m", "initial" });
            builder.git (seed, { "checkout", "-b", "topic" });
            builder.write_text (seed, "topic.txt", "t1\n");
            builder.git (seed, { "add", "topic.txt" });
            builder.git (seed, { "commit", "-m", "topic1" });
            builder.git (seed, { "push", bare, "main", "topic" });

            builder.git (clone_dir, { "clone", "file://" + bare, "." });

            // Remote: update main, create new-branch, delete topic
            builder.git (seed, { "checkout", "main" });
            builder.write_text (seed, "a.txt", "v2\n");
            builder.git (seed, { "commit", "-am", "main-v2" });
            builder.git (seed, { "checkout", "-b", "new-branch" });
            builder.write_text (seed, "new.txt", "n1\n");
            builder.git (seed, { "add", "new.txt" });
            builder.git (seed, { "commit", "-m", "new1" });
            builder.git (seed, { "push", bare, "main", "new-branch" });
            builder.git (seed, { "push", bare, "--delete", "topic" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (clone_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Fetch without prune: origin/topic still exists, origin/new-branch created, origin/main updated
            TestAsync.run ((done) => {
                ops.fetch.begin (info, new FetchRequest () { remote = "origin", prune = false }, null, null, null, (o, r) => {
                    try { ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string refs_no_prune = builder.git (clone_dir, { "for-each-ref", "--format=%(refname)", "refs/remotes/origin/" });
            assert ("refs/remotes/origin/main" in refs_no_prune);
            assert ("refs/remotes/origin/new-branch" in refs_no_prune);
            assert ("refs/remotes/origin/topic" in refs_no_prune);

            // Fetch with prune: origin/topic is removed
            TestAsync.run ((done) => {
                ops.fetch.begin (info, new FetchRequest () { remote = "origin", prune = true }, null, null, null, (o, r) => {
                    try { ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string refs_pruned = builder.git (clone_dir, { "for-each-ref", "--format=%(refname)", "refs/remotes/origin/" });
            assert ("refs/remotes/origin/new-branch" in refs_pruned);
            assert (!("refs/remotes/origin/topic" in refs_pruned));
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (bare != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (bare)); } catch (GLib.Error _e) {}
            }
            if (clone_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (clone_dir)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void test_push_ff_rejected_force_lease_hooks_tags_and_delete_cli () {
        var builder = new RepoBuilder ();
        string? bare = null;
        string? clone_dir = null;
        try {
            bare = DirUtils.make_tmp ("nogit-bare-64-XXXXXX");
            clone_dir = DirUtils.make_tmp ("nogit-clone-64-XXXXXX");
            builder.git (bare, { "init", "--bare", "--initial-branch=main" });

            string seed = builder.build_empty ();
            builder.write_text (seed, "a.txt", "v1\n");
            builder.git (seed, { "add", "a.txt" });
            builder.git (seed, { "commit", "-m", "initial" });
            builder.git (seed, { "push", bare, "main" });

            builder.git (clone_dir, { "clone", "file://" + bare, "." });
            builder.git (clone_dir, { "config", "user.name", "Test User" });
            builder.git (clone_dir, { "config", "user.email", "test@example.org" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (clone_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 1. Push new branch with -u
            builder.git (clone_dir, { "checkout", "-b", "feat/push-test" });
            builder.write_text (clone_dir, "feat.txt", "f1\n");
            builder.git (clone_dir, { "add", "feat.txt" });
            builder.git (clone_dir, { "commit", "-m", "feat 1" });

            PushResult? res1 = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/feat/push-test",
                    dst_ref = "refs/heads/feat/push-test",
                    set_upstream = true
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { res1 = ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res1 != null && res1.refs.size == 1 && res1.refs.get (0).flag == PushRefFlag.NEW);
            string up = builder.git (clone_dir, { "config", "--get", "branch.feat/push-test.merge" }).strip ();
            assert (up == "refs/heads/feat/push-test");

            // 2. Fast-forward push
            builder.write_text (clone_dir, "feat.txt", "f2\n");
            builder.git (clone_dir, { "commit", "-am", "feat 2" });
            PushResult? res_ff = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/feat/push-test",
                    dst_ref = "refs/heads/feat/push-test"
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { res_ff = ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_ff != null && res_ff.refs.size >= 1 && res_ff.refs.get (0).flag == PushRefFlag.FAST_FORWARD);

            // 3. Push rejected non-fast-forward when seed pushed conflicting commit
            string stale_oid = builder.git (clone_dir, { "rev-parse", "refs/remotes/origin/main" }).strip ();
            builder.git (clone_dir, { "checkout", "main" });
            builder.git (seed, { "checkout", "main" });
            builder.write_text (seed, "seed.txt", "from seed\n");
            builder.git (seed, { "add", "seed.txt" });
            builder.git (seed, { "commit", "-m", "seed main 2" });
            builder.git (seed, { "push", bare, "main" });
            string remote_main_oid = builder.git (bare, { "rev-parse", "refs/heads/main" }).strip ();

            builder.write_text (clone_dir, "local.txt", "from clone\n");
            builder.git (clone_dir, { "add", "local.txt" });
            builder.git (clone_dir, { "commit", "-m", "clone main diverge" });

            GLib.Error? non_ff_err = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main"
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { ops.push.end (r); } catch (GLib.Error e) { non_ff_err = e; }
                    done ();
                });
            });
            assert (non_ff_err != null && non_ff_err is GitError.REJECTED_NON_FF);

            // 4. Force-with-lease fails with stale oid, succeeds with matching oid after fetch
            GLib.Error? lease_fail_err = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    force_with_lease_oid = stale_oid
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { ops.push.end (r); } catch (GLib.Error e) { lease_fail_err = e; }
                    done ();
                });
            });
            assert (lease_fail_err != null && lease_fail_err is GitError.REJECTED_NON_FF);

            PushResult? lease_ok = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    force_with_lease_oid = remote_main_oid
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { lease_ok = ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (lease_ok != null && lease_ok.refs.get (0).flag == PushRefFlag.FORCED);

            // 5. Push tags (--tags)
            builder.git (clone_dir, { "tag", "-a", "v1.0", "-m", "Release 1.0" });
            PushResult? tag_res = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main",
                    tags = true
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { tag_res = ops.push.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (tag_res != null);
            assert ("v1.0" in builder.git (bare, { "tag", "-l" }));

            // 6. Delete remote branch & delete remote tag
            PushResult? del_br = null;
            TestAsync.run ((done) => {
                ops.push_delete.begin (info, "origin", "refs/heads/feat/push-test", null, null, null, (o, r) => {
                    try { del_br = ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (del_br != null && del_br.refs.get (0).flag == PushRefFlag.DELETED);
            assert (!("refs/heads/feat/push-test" in builder.git (bare, { "show-ref", "--heads" })));

            PushResult? del_tag = null;
            TestAsync.run ((done) => {
                ops.push_delete.begin (info, "origin", "refs/tags/v1.0", null, null, null, (o, r) => {
                    try { del_tag = ops.push_delete.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (del_tag != null && del_tag.refs.get (0).flag == PushRefFlag.DELETED);
            assert (!("v1.0" in builder.git (bare, { "tag", "-l" })));

            // 7. pre-receive hook rejection maps to REMOTE_REJECTED with hook message
            string hook_path = Path.build_filename (bare, "hooks", "pre-receive");
            FileUtils.set_contents (hook_path, "#!/bin/sh\necho 'Protected branch: direct push disallowed' >&2\nexit 1\n");
            FileUtils.chmod (hook_path, 0755);

            builder.write_text (clone_dir, "local.txt", "hooked\n");
            builder.git (clone_dir, { "commit", "-am", "trigger pre-receive" });
            GLib.Error? hook_err = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin",
                    src_ref = "refs/heads/main",
                    dst_ref = "refs/heads/main"
                };
                ops.push.begin (info, req, null, null, null, (o, r) => {
                    try { ops.push.end (r); } catch (GLib.Error e) { hook_err = e; }
                    done ();
                });
            });
            assert (hook_err != null && hook_err is GitError.REMOTE_REJECTED);
            assert ("Protected branch: direct push disallowed" in hook_err.message);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (bare != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (bare)); } catch (GLib.Error _e) {}
            }
            if (clone_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (clone_dir)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void test_pull_ff_merge_rebase_ffonly_conflicts_abort_and_autostash_cli () {
        var builder = new RepoBuilder ();
        string? bare = null;
        string? clone_dir = null;
        try {
            bare = DirUtils.make_tmp ("nogit-bare-65-XXXXXX");
            clone_dir = DirUtils.make_tmp ("nogit-clone-65-XXXXXX");
            builder.git (bare, { "init", "--bare", "--initial-branch=main" });

            string seed = builder.build_empty ();
            builder.write_text (seed, "a.txt", "base\n");
            builder.write_text (seed, "shared.txt", "line1\nline2\n");
            builder.git (seed, { "add", "a.txt", "shared.txt" });
            builder.git (seed, { "commit", "-m", "base" });
            builder.git (seed, { "push", bare, "main" });

            builder.git (clone_dir, { "clone", "file://" + bare, "." });
            builder.git (clone_dir, { "config", "user.name", "Test User" });
            builder.git (clone_dir, { "config", "user.email", "test@example.org" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (clone_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 1. Fast-forward pull
            builder.write_text (seed, "a.txt", "ff1\n");
            builder.git (seed, { "commit", "-am", "remote ff" });
            builder.git (seed, { "push", bare, "main" });

            PullResult? res_ff = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () { remote = "origin", branch = "main", mode = PullMode.MERGE };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { res_ff = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_ff != null && res_ff.status == PullStatus.OK && res_ff.fast_forward);

            // 2. Diverged: ff-only fails with NOT_FAST_FORWARD, then merge creates 2-parent merge commit
            builder.write_text (seed, "remote_only.txt", "r2\n");
            builder.git (seed, { "add", "remote_only.txt" });
            builder.git (seed, { "commit", "-m", "remote diverge" });
            builder.git (seed, { "push", bare, "main" });

            builder.write_text (clone_dir, "local_only.txt", "l2\n");
            builder.git (clone_dir, { "add", "local_only.txt" });
            builder.git (clone_dir, { "commit", "-m", "local diverge" });

            GLib.Error? ff_err = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () { remote = "origin", branch = "main", mode = PullMode.FF_ONLY };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { ops.pull.end (r); } catch (GLib.Error e) { ff_err = e; }
                    done ();
                });
            });
            assert (ff_err != null && ff_err is GitError.NOT_FAST_FORWARD);

            PullResult? res_merge = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () { remote = "origin", branch = "main", mode = PullMode.MERGE };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { res_merge = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_merge != null && res_merge.status == PullStatus.OK && !res_merge.fast_forward);
            assert ("Merged origin/main" == res_merge.summary);
            assert (builder.git (clone_dir, { "rev-list", "--parents", "-n", "1", "HEAD" }).strip ().split (" ").length == 3);

            // 3. Rebase pull with autostash over a dirty tracked file
            builder.write_text (seed, "remote_only.txt", "r3\n");
            builder.git (seed, { "commit", "-am", "remote rebase target" });
            builder.git (seed, { "push", bare, "main" });

            builder.write_text (clone_dir, "local_only.txt", "l3\n");
            builder.git (clone_dir, { "commit", "-am", "local rebase commit" });
            builder.write_text (clone_dir, "a.txt", "dirty local change\n");

            PullResult? res_rebase = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () {
                    remote = "origin",
                    branch = "main",
                    mode = PullMode.REBASE,
                    autostash = true
                };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { res_rebase = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_rebase != null && res_rebase.status == PullStatus.OK);
            string dirty_after = "";
            FileUtils.get_contents (Path.build_filename (clone_dir, "a.txt"), out dirty_after);
            assert (dirty_after == "dirty local change\n");
            builder.git (clone_dir, { "checkout", "--", "a.txt" });

            // 4. Conflicting merge -> MERGING, then abort
            builder.write_text (seed, "shared.txt", "remote conflict\n");
            builder.git (seed, { "commit", "-am", "remote conflict" });
            builder.git (seed, { "push", bare, "main" });

            builder.write_text (clone_dir, "shared.txt", "local conflict\n");
            builder.git (clone_dir, { "commit", "-am", "local conflict" });

            PullResult? res_mc = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () { remote = "origin", branch = "main", mode = PullMode.MERGE };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { res_mc = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_mc != null && res_mc.status == PullStatus.CONFLICTS);
            assert ("Conflict Solver" in res_mc.summary);
            RepoState state_m = RepoState.CLEAN;
            TestAsync.run ((done) => {
                backend.state.begin (info, null, (o, r) => {
                    try { state_m = backend.state.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (state_m == RepoState.MERGING);
            TestAsync.run ((done) => {
                ops.abort_operation.begin (info, null, (o, r) => {
                    try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 5. Conflicting rebase -> REBASING, then abort
            PullResult? res_rc = null;
            TestAsync.run ((done) => {
                var req = new PullRequest () { remote = "origin", branch = "main", mode = PullMode.REBASE };
                ops.pull.begin (info, req, null, null, null, (o, r) => {
                    try { res_rc = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res_rc != null && res_rc.status == PullStatus.CONFLICTS);
            RepoState state_r = RepoState.CLEAN;
            TestAsync.run ((done) => {
                backend.state.begin (info, null, (o, r) => {
                    try { state_r = backend.state.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (state_r == RepoState.REBASING || state_r == RepoState.REBASE_INTERACTIVE);
            TestAsync.run ((done) => {
                ops.abort_operation.begin (info, null, (o, r) => {
                    try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (bare != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (bare)); } catch (GLib.Error _e) {}
            }
            if (clone_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (clone_dir)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void test_clone_options_cancel_and_validation_cli () {
        var builder = new RepoBuilder ();
        string? bare = null;
        string? target_full = null;
        string? target_opts = null;
        string? target_cancel = null;
        string? target_nonempty = null;
        try {
            bare = DirUtils.make_tmp ("nogit-bare-66-XXXXXX");
            builder.git (bare, { "init", "--bare", "--initial-branch=main" });

            string seed = builder.build_empty ();
            builder.write_text (seed, "a.txt", "c1\n");
            builder.git (seed, { "add", "a.txt" });
            builder.git (seed, { "commit", "-m", "c1" });
            builder.git (seed, { "tag", "v1.0" });
            builder.write_text (seed, "a.txt", "c2\n");
            builder.git (seed, { "commit", "-am", "c2" });
            builder.git (seed, { "checkout", "-b", "topic" });
            builder.write_text (seed, "topic.txt", "t1\n");
            builder.git (seed, { "add", "topic.txt" });
            builder.git (seed, { "commit", "-m", "topic1" });
            builder.git (seed, { "push", bare, "main", "topic", "v1.0" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);

            // 1. Refuse non-empty target directory before running git
            target_nonempty = DirUtils.make_tmp ("nogit-nonempty-66-XXXXXX");
            FileUtils.set_contents (Path.build_filename (target_nonempty, "keep.txt"), "data");
            GLib.Error? nonempty_err = null;
            TestAsync.run ((done) => {
                var req = new CloneRequest () {
                    url = "file://" + bare,
                    directory = File.new_for_path (target_nonempty)
                };
                ops.clone.begin (req, null, null, null, (o, r) => {
                    try { ops.clone.end (r); } catch (GLib.Error e) { nonempty_err = e; }
                    done ();
                });
            });
            assert (nonempty_err != null && nonempty_err is GitError.FAILED);
            assert (FileUtils.test (Path.build_filename (target_nonempty, "keep.txt"), FileTest.EXISTS));

            // 2. Clone with branch + depth 1 + single_branch + no_tags + recurse_submodules
            string base_tmp = DirUtils.make_tmp ("nogit-clonebase-66-XXXXXX");
            target_opts = Path.build_filename (base_tmp, "opts-clone");
            RepoInfo? cloned_opts = null;
            TestAsync.run ((done) => {
                var req = new CloneRequest () {
                    url = "file://" + bare,
                    directory = File.new_for_path (target_opts),
                    branch = "topic",
                    depth = 1,
                    recurse_submodules = true,
                    single_branch = true,
                    no_tags = true
                };
                ops.clone.begin (req, null, null, null, (o, r) => {
                    try { cloned_opts = ops.clone.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cloned_opts != null && cloned_opts.work_tree != null);
            string head_b = builder.git (target_opts, { "rev-parse", "--abbrev-ref", "HEAD" }).strip ();
            assert (head_b == "topic");
            assert (builder.git (target_opts, { "tag", "-l" }).strip () == "");
            assert (builder.git (target_opts, { "rev-list", "--count", "HEAD" }).strip () == "1");
            assert (!("refs/remotes/origin/main" in builder.git (target_opts, { "for-each-ref", "--format=%(refname)" })));

            // 3. Cancel a slow clone (larger pack) -> leaves no leftover directory
            string big_seed = builder.build_empty ();
            for (int i = 0; i < 60; i++) {
                var sb = new GLib.StringBuilder ();
                for (int j = 0; j < 200; j++) {
                    sb.append_printf ("line-%d-%d\n", i, j);
                }
                builder.write_text (big_seed, "blob_%d.txt".printf (i), sb.str);
                builder.git (big_seed, { "add", "blob_%d.txt".printf (i) });
                builder.git (big_seed, { "commit", "-m", "bulk %d".printf (i) });
            }
            string big_bare = DirUtils.make_tmp ("nogit-bigbare-66-XXXXXX");
            builder.git (big_bare, { "init", "--bare" });
            builder.git (big_seed, { "push", big_bare, "HEAD:refs/heads/main" });

            target_cancel = Path.build_filename (base_tmp, "cancelled-clone");
            var cancel = new GLib.Cancellable ();
            var prog_sink = new TestProgressSink ();
            prog_sink.cancel_on_first = cancel;
            GLib.Error? cancel_err = null;
            TestAsync.run ((done) => {
                var req = new CloneRequest () {
                    url = "file://" + big_bare,
                    directory = File.new_for_path (target_cancel)
                };
                ops.clone.begin (req, prog_sink, cancel, null, (o, r) => {
                    try { ops.clone.end (r); } catch (GLib.Error e) { cancel_err = e; }
                    done ();
                });
            });
            try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (big_bare)); } catch (GLib.Error _e) {}
            assert (cancel_err != null && cancel_err is GLib.IOError.CANCELLED);
            assert (!FileUtils.test (target_cancel, FileTest.EXISTS));
            target_full = base_tmp;
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (bare != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (bare)); } catch (GLib.Error _e) {}
            }
            if (target_full != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (target_full)); } catch (GLib.Error _e) {}
            }
            if (target_nonempty != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (target_nonempty)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void run_autostash_conflict_mode_case (RepoBuilder builder, string bare, PullMode mode) {
        string peer = builder.new_dir (mode == PullMode.REBASE ? "peer-rb" : "peer-mg");
        string local = builder.new_dir (mode == PullMode.REBASE ? "local-rb" : "local-mg");
        builder.git (builder.root_tmp, { "clone", "file://" + bare, local });
        builder.git (local, { "config", "user.name", "Local" });
        builder.git (local, { "config", "user.email", "local@example.com" });

        builder.git (builder.root_tmp, { "clone", "file://" + bare, peer });
        builder.git (peer, { "config", "user.name", "Peer" });
        builder.git (peer, { "config", "user.email", "peer@example.com" });
        string peer_txt = (mode == PullMode.REBASE) ? "peer-rebase\n" : "peer-merge\n";
        builder.commit_file (peer, "shared.txt", peer_txt, "Peer edits shared.txt");
        builder.git (peer, { "push", "origin", "main" });

        // Local repo has conflicting uncommitted change in shared.txt and pulls with autostash=true
        builder.write_text (local, "shared.txt", "local-uncommitted-change\n");
        var cli = new CliBackend ();
        var ops = new CliOperations (cli);
        RepoInfo? info = null;
        TestAsync.run ((done) => {
            cli.open.begin (File.new_for_path (local), null, (o, r) => {
                try { info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (info != null);

        PullResult? res = null;
        TestAsync.run ((done) => {
            ops.pull.begin (info, new PullRequest () {
                remote = "origin", branch = "main", mode = mode, autostash = true
            }, null, null, null, (o, r) => {
                try { res = ops.pull.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (res != null && res.status == PullStatus.AUTOSTASH_CONFLICT);
        assert ("kept in the stash" in res.summary);
        assert (builder.git (local, { "ls-files", "--unmerged" }).strip () != "");
        assert (builder.git (local, { "stash", "list" }).strip () != "");
    }

    private static void test_pull_autostash_conflict_and_lease_cli () {
        var builder = new RepoBuilder ();
        string bare = builder.new_dir ("bare-auto.git");
        string seed = builder.new_dir ("seed-auto");
        try {
            builder.git (builder.root_tmp, { "init", "--bare", "--initial-branch=main", bare });
            builder.git (builder.root_tmp, { "init", "--initial-branch=main", seed });
            builder.git (seed, { "config", "user.name", "Seed" });
            builder.git (seed, { "config", "user.email", "seed@example.com" });
            builder.commit_file (seed, "shared.txt", "base\n", "Base shared");
            builder.git (seed, { "remote", "add", "origin", "file://" + bare });
            builder.git (seed, { "push", "-u", "origin", "main" });

            // 1. Finding 5: merge & rebase autostash conflict reported cleanly
            run_autostash_conflict_mode_case (builder, bare, PullMode.MERGE);
            run_autostash_conflict_mode_case (builder, bare, PullMode.REBASE);

            // 2. Finding 4: captured lease oid rejects stale-info after tracking ref moves
            string w = builder.new_dir ("lease-w");
            builder.git (builder.root_tmp, { "clone", "file://" + bare, w });
            builder.git (w, { "config", "user.name", "W" });
            builder.git (w, { "config", "user.email", "w@example.com" });
            string old_tracking = builder.git (w, { "rev-parse", "refs/remotes/origin/main" }).strip ();
            // Move tracking ref via fetch after another clone pushes
            string lease_peer = builder.new_dir ("lease-peer");
            builder.git (builder.root_tmp, { "clone", "file://" + bare, lease_peer });
            builder.git (lease_peer, { "config", "user.name", "LeasePeer" });
            builder.git (lease_peer, { "config", "user.email", "lp@example.com" });
            builder.commit_file (lease_peer, "upstream-move.txt", "another-upstream\n", "Upstream move");
            builder.git (lease_peer, { "push", "origin", "main" });
            builder.git (w, { "fetch", "origin" });
            builder.commit_file (w, "local.txt", "local-force\n", "Local diverged");

            var cli = new CliBackend ();
            var ops = new CliOperations (cli);
            RepoInfo? w_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (w), null, (o, r) => {
                    try { w_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Error? lease_err = null;
            TestAsync.run ((done) => {
                var req = new PushRequest () {
                    remote = "origin", src_ref = "HEAD", dst_ref = "refs/heads/main",
                    force_with_lease_oid = old_tracking
                };
                ops.push.begin (w_info, req, null, null, null, (o, r) => {
                    try { ops.push.end (r); } catch (GLib.Error e) { lease_err = e; }
                    done ();
                });
            });
            assert (lease_err != null && lease_err is GitError.REJECTED_NON_FF);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage7_merge_rebase_cherry_pick_revert_and_conflicts_cli () {
        var builder = new RepoBuilder ();
        try {
            var cli = new CliBackend ();
            var ops = new CliOperations (cli);

            // 1. Merge: FF, NO_FF, FF_ONLY error, SQUASH conflict -> abort, conflict -> resolve_conflict + restore_conflict -> commit
            string repo = builder.new_dir ("s7_merge");
            builder.git (repo, { "init", "-b", "main" });
            builder.commit_file (repo, "f.txt", "base\n", "Base");
            builder.commit_file (repo, "du.txt", "base\n", "Base DU");
            builder.git (repo, { "checkout", "-b", "topic" });
            builder.commit_file (repo, "f.txt", "topic\n", "Topic f");
            builder.commit_file (repo, "du.txt", "theirs\n", "Theirs du");
            builder.git (repo, { "checkout", "main" });
            builder.commit_file (repo, "f.txt", "main\n", "Main f");
            builder.git (repo, { "rm", "du.txt" });
            builder.git (repo, { "commit", "-m", "Main rm du" });

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (repo), null, (o, r) => {
                    try { info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // --ff-only fails on diverged branch
            GLib.Error? ff_err = null;
            TestAsync.run ((done) => {
                var req = new MergeRequest () { target = "topic", mode = MergeMode.FF_ONLY };
                ops.merge.begin (info, req, null, (o, r) => {
                    try { ops.merge.end (r); } catch (GLib.Error e) { ff_err = e; }
                    done ();
                });
            });
            assert (ff_err != null && ff_err is GitError.NOT_FAST_FORWARD);

            // --squash stops on conflicts -> SQUASH_MERGING -> abort returns to CLEAN
            SequenceResult? sq_res = null;
            TestAsync.run ((done) => {
                var req = new MergeRequest () { target = "topic", mode = MergeMode.SQUASH };
                ops.merge.begin (info, req, null, (o, r) => {
                    try { sq_res = ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sq_res != null && sq_res.status == SequenceStatus.CONFLICTS);
            assert (RepoInfoParser.detect_state (info.git_dir) == RepoState.SQUASH_MERGING);
            TestAsync.run ((done) => {
                ops.abort_operation.begin (info, null, (o, r) => {
                    try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (RepoInfoParser.detect_state (info.git_dir) == RepoState.CLEAN);

            // Regular merge stops on conflicts -> resolve_conflict + restore_conflict -> resolve -> commit
            SequenceResult? m_res = null;
            TestAsync.run ((done) => {
                var req = new MergeRequest () { target = "topic", mode = MergeMode.DEFAULT };
                ops.merge.begin (info, req, null, (o, r) => {
                    try { m_res = ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
            // Restore conflict in f.txt recreates diff3 markers
            TestAsync.run ((done) => {
                ops.restore_conflict.begin (info, "f.txt", null, (o, r) => {
                    try { ops.restore_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string f_marked = "";
            try { FileUtils.get_contents (Path.build_filename (repo, "f.txt"), out f_marked); }
            catch (GLib.Error e) { error ("%s", e.message); }
            assert ("|||||||" in f_marked);
            // Resolve both conflicts: f.txt with CONTENT, du.txt with USE_CURRENT (deletes it cleanly)
            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (info, "f.txt", ConflictResolution.with_content (new Bytes ("merged\n".data)), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (info, "du.txt", ConflictResolution.use_current (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            // Restoring after staging refuses
            GLib.Error? restore_err = null;
            TestAsync.run ((done) => {
                ops.restore_conflict.begin (info, "f.txt", null, (o, r) => {
                    try { ops.restore_conflict.end (r); } catch (GLib.Error e) { restore_err = e; }
                    done ();
                });
            });
            assert (restore_err != null && restore_err is GitError.CONFLICT);
            // Conclude merge via commit
            TestAsync.run ((done) => {
                ops.commit.begin (info, new CommitRequest () { message = "Merge topic" }, null, (o, r) => {
                    try { ops.commit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (RepoInfoParser.detect_state (info.git_dir) == RepoState.CLEAN);

            // Unrelated histories error
            string unrel = builder.new_dir ("s7_unrelated");
            builder.git (unrel, { "init", "-b", "main" });
            builder.commit_file (unrel, "a.txt", "a\n", "A");
            builder.git (unrel, { "checkout", "--orphan", "other" });
            builder.commit_file (unrel, "b.txt", "b\n", "B");
            builder.git (unrel, { "checkout", "main" });
            RepoInfo? u_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (unrel), null, (o, r) => {
                    try { u_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            GLib.Error? u_err = null;
            TestAsync.run ((done) => {
                ops.merge.begin (u_info, new MergeRequest () { target = "other" }, null, (o, r) => {
                    try { ops.merge.end (r); } catch (GLib.Error e) { u_err = e; }
                    done ();
                });
            });
            assert (u_err != null && u_err is GitError.UNRELATED_HISTORIES);

            // 2. Rebase conflict -> resolve -> continue -> OK, and abort
            string rb_dir = builder.new_dir ("s7_rebase");
            builder.git (rb_dir, { "init", "-b", "main" });
            builder.commit_file (rb_dir, "f.txt", "base\n", "Base");
            builder.git (rb_dir, { "checkout", "-b", "feat" });
            builder.commit_file (rb_dir, "c1.txt", "1\n", "C1");
            builder.commit_file (rb_dir, "f.txt", "feat\n", "C2 conflict");
            builder.commit_file (rb_dir, "c3.txt", "3\n", "C3");
            builder.git (rb_dir, { "checkout", "main" });
            builder.commit_file (rb_dir, "f.txt", "main\n", "Main f");
            builder.git (rb_dir, { "checkout", "feat" });
            string pre_rb_head = builder.git (rb_dir, { "rev-parse", "HEAD" }).strip ();
            RepoInfo? rb_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (rb_dir), null, (o, r) => {
                    try { rb_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            SequenceResult? rb_res = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (rb_info, new RebaseRequest () { upstream = "main" }, null, null, (o, r) => {
                    try { rb_res = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rb_res != null && rb_res.status == SequenceStatus.CONFLICTS && rb_res.step == 2 && rb_res.total == 3);
            // Abort returns to pre_rb_head
            TestAsync.run ((done) => {
                ops.abort_operation.begin (rb_info, null, (o, r) => {
                    try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (rb_dir, { "rev-parse", "HEAD" }).strip () == pre_rb_head);
            // Re-run rebase, resolve, continue
            TestAsync.run ((done) => {
                ops.rebase.begin (rb_info, new RebaseRequest () { upstream = "main" }, null, null, (o, r) => {
                    try { rb_res = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rb_res.status == SequenceStatus.CONFLICTS);
            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (rb_info, "f.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            SequenceResult? cont_res = null;
            TestAsync.run ((done) => {
                ops.continue_operation.begin (rb_info, null, (o, r) => {
                    try { cont_res = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cont_res != null && cont_res.status == SequenceStatus.OK);
            assert (RepoInfoParser.detect_state (rb_info.git_dir) == RepoState.CLEAN);

            // 3. Cherry-pick: merge commit without -m error, multi-commit with autostash + empty pick -> skip
            string cp_dir = builder.new_dir ("s7_cp");
            builder.git (cp_dir, { "init", "-b", "main" });
            builder.commit_file (cp_dir, "base.txt", "base\n", "Base");
            builder.git (cp_dir, { "checkout", "-b", "side" });
            builder.commit_file (cp_dir, "base.txt", "side1\n", "Side 1");
            string s1 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (cp_dir, "extra.txt", "extra\n", "Side 2");
            string s2 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.git (cp_dir, { "checkout", "main" });
            builder.git (cp_dir, { "merge", "--no-ff", "-m", "Merge side", "side" });
            string merge_oid = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.git (cp_dir, { "reset", "--hard", "HEAD~1" });
            builder.commit_file (cp_dir, "base.txt", "main\n", "Main base");

            RepoInfo? cp_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (cp_dir), null, (o, r) => {
                    try { cp_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Merge commit without -m -> MERGE_COMMIT_NEEDS_MAINLINE
            GLib.Error? mm_err = null;
            TestAsync.run ((done) => {
                var req = new CherryPickRequest ();
                req.commits.add (Oid.parse (merge_oid));
                ops.cherry_pick.begin (cp_info, req, null, null, (o, r) => {
                    try { ops.cherry_pick.end (r); } catch (GLib.Error e) { mm_err = e; }
                    done ();
                });
            });
            assert (mm_err != null && mm_err is GitError.MERGE_COMMIT_NEEDS_MAINLINE);

            // Multi-commit cherry-pick with dirty worktree + autostash
            try { FileUtils.set_contents (Path.build_filename (cp_dir, "dirty.txt"), "local wip\n"); }
            catch (GLib.Error e) { error ("%s", e.message); }
            SequenceResult? cp_res = null;
            TestAsync.run ((done) => {
                var req = new CherryPickRequest () { autostash = true, append_origin = true };
                req.commits.add (Oid.parse (s1));
                req.commits.add (Oid.parse (s2));
                ops.cherry_pick.begin (cp_info, req, null, null, (o, r) => {
                    try { cp_res = ops.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cp_res != null && cp_res.status == SequenceStatus.CONFLICTS);
            assert (RepoInfoParser.detect_operation (cp_info.git_dir, null).autostash_ref != null);
            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (cp_info, "base.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.continue_operation.begin (cp_info, null, (o, r) => {
                    try { cp_res = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cp_res != null && cp_res.status == SequenceStatus.OK);
            assert (FileUtils.test (Path.build_filename (cp_dir, "dirty.txt"), FileTest.EXISTS));
            assert (RepoInfoParser.detect_state (cp_info.git_dir) == RepoState.CLEAN);

            // Empty cherry-pick + skip
            string head_oid = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            TestAsync.run ((done) => {
                var req = new CherryPickRequest ();
                req.commits.add (Oid.parse (head_oid));
                ops.cherry_pick.begin (cp_info, req, null, null, (o, r) => {
                    try { cp_res = ops.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cp_res != null && cp_res.status == SequenceStatus.EMPTY);
            TestAsync.run ((done) => {
                ops.skip_operation.begin (cp_info, null, (o, r) => {
                    try { cp_res = ops.skip_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cp_res != null && cp_res.status == SequenceStatus.OK);
            assert (RepoInfoParser.detect_state (cp_info.git_dir) == RepoState.CLEAN);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_conflict_base_resolutions_and_restore_cli () {
        var builder = new RepoBuilder ();
        try {
            string dir = builder.new_dir ("cli_conflict_base");
            builder.git (dir, { "init", "-b", "main" });
            builder.commit_file (dir, "two.txt",
                "h1\nbase-1\nmid\n" + string.nfill (20, 'x') + "\nbase-2\nend\n", "Base");
            builder.commit_file (dir, "du.txt", "du-base\n", "Base DU");
            builder.commit_file (dir, "dt.txt", "dt-base\n", "Base DT");
            builder.commit_file (dir, "bd.txt", "bd-base\n", "Base BD");

            builder.git (dir, { "checkout", "-b", "topic" });
            builder.commit_file (dir, "two.txt",
                "h1\ntopic-1\nmid\n" + string.nfill (20, 'x') + "\ntopic-2\nend\n", "Topic 2-region");
            builder.commit_file (dir, "du.txt", "du-topic\n", "Topic modify DU");
            builder.git (dir, { "rm", "-q", "dt.txt" });
            builder.commit_file (dir, "ba.txt", "ba-topic\n", "Topic add BA");
            builder.git (dir, { "rm", "-q", "bd.txt" });
            builder.git (dir, { "commit", "-q", "-m", "Topic deletes" });

            builder.git (dir, { "checkout", "main" });
            builder.commit_file (dir, "two.txt",
                "h1\nmain-1\nmid\n" + string.nfill (20, 'x') + "\nmain-2\nend\n", "Main 2-region");
            builder.git (dir, { "rm", "-q", "du.txt" });
            builder.commit_file (dir, "dt.txt", "dt-main\n", "Main modify DT");
            builder.commit_file (dir, "ba.txt", "ba-main\n", "Main add BA");
            builder.git (dir, { "rm", "-q", "bd.txt" });
            builder.git (dir, { "commit", "-q", "-m", "Main deletes" });

            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            SequenceResult? mr = null;
            TestAsync.run ((done) => {
                ops.merge.begin (info, new MergeRequest () { target = "topic" }, null, (o, r) => {
                    try { mr = ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (mr != null && mr.status == SequenceStatus.CONFLICTS);

            ConflictSet? cset = null;
            TestAsync.run ((done) => {
                backend.conflicts.begin (info, null, (o, r) => {
                    try { cset = backend.conflicts.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (cset != null);
            ConflictEntry? two_entry = null;
            foreach (var e in cset.entries) {
                if (e.path == "two.txt") {
                    two_entry = e;
                    break;
                }
            }
            assert (two_entry != null);

            // 1. Base regions alignment for two.txt (2 regions -> base-1, base-2)
            Gee.ArrayList<Gee.ArrayList<string>?>? bases = null;
            TestAsync.run ((done) => {
                ops.conflict_base_regions.begin (info, two_entry, null, (o, r) => {
                    try { bases = ops.conflict_base_regions.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (bases != null && bases.size == 2);
            assert (bases.get (0) != null && bases.get (0).get (0) == "base-1");
            assert (bases.get (1) != null && bases.get (1).get (0) == "base-2");

            // 2. restore_conflict recreates markers & refuses once staged
            builder.write_text (dir, "two.txt", "manually mangled\n");
            TestAsync.run ((done) => {
                ops.restore_conflict.begin (info, "two.txt", null, (o, r) => {
                    try { ops.restore_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string restored = read_worktree_str (dir, "two.txt");
            assert ("<<<<<<<" in restored && "base-1" in restored);

            // Resolve DU (use_incoming), DT (use_current), BA (delete_file), two.txt (CONTENT)
            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (info, "du.txt", ConflictResolution.use_incoming (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (dir, "du.txt") == "du-topic\n");

            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (info, "dt.txt", ConflictResolution.use_current (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (read_worktree_str (dir, "dt.txt") == "dt-main\n");

            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (info, "ba.txt", ConflictResolution.delete_file (), null, (o, r) => {
                    try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!FileUtils.test (Path.build_filename (dir, "ba.txt"), FileTest.EXISTS));

            TestAsync.run ((done) => {
                ops.resolve_conflict.begin (
                    info, "two.txt", ConflictResolution.with_content (new GLib.Bytes ("resolved\n".data)),
                    null, (o, r) => {
                        try { ops.resolve_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });

            // restore_conflict on resolved path refuses
            bool threw = false;
            TestAsync.run ((done) => {
                ops.restore_conflict.begin (info, "two.txt", null, (o, r) => {
                    try { ops.restore_conflict.end (r); } catch (GLib.Error e) { threw = true; }
                    done ();
                });
            });
            assert (threw);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_interactive_rebase_cli () {
        var builder = new RepoBuilder ();
        try {
            // 1. Reorder + Squash with custom message + Fixup + Reword + Drop
            string dir = builder.new_dir ("s7_irebase");
            builder.git (dir, { "init", "-b", "main" });
            builder.commit_file (dir, "a.txt", "base\n", "Base");
            string base_oid = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "f1.txt", "1\n", "Commit One");
            string c1 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "f2.txt", "2\n", "Commit Two");
            string c2 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "f3.txt", "3\n", "Commit Three");
            string c3 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "f4.txt", "4\n", "Commit Four");
            string c4 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "f5.txt", "5\n", "Commit Five");
            string c5 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();

            var cli = new CliBackend ();
            var ops = new CliOperations (cli);
            RepoInfo? info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (dir), null, (o, r) => {
                    try { info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);
            var plan_dir = Path.build_filename (dir, ".git", "nogit-rebase-test1");
            DirUtils.create_with_parents (plan_dir, 0700);
            FileUtils.set_contents (
                Path.build_filename (plan_dir, "expected"),
                "%s\n%s\n%s\n%s\n%s\n".printf (c1, c2, c3, c4, c5)
            );
            string msg_sq = Path.build_filename (plan_dir, "msg-1");
            string msg_rw = Path.build_filename (plan_dir, "msg-2");
            FileUtils.set_contents (msg_sq, "Squashed One+Five\n\nBody kept.\n");
            FileUtils.set_contents (msg_rw, "Reworded Three\n");
            // Reorder: pick C1 + fixup C5 + exec amend, drop C2, pick C3 + exec amend, fixup C4 folded? Keep C4 standalone pick -> Wait test Drop C2, Reword C3, Pick C4!
            string todo = "pick %s\nfixup %s\nexec git commit --amend --no-verify -q -F '%s'\ndrop %s\npick %s\nexec git commit --amend --no-verify -q -F '%s'\npick %s\n".printf (
                c1, c5, msg_sq, c2, c3, msg_rw, c4
            );
            FileUtils.set_contents (Path.build_filename (plan_dir, "todo"), todo);

            SequenceResult? res = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (info, new RebaseRequest () { upstream = base_oid, interactive_dir = plan_dir },
                    null, null, (o, r) => {
                        try { res = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
            });
            assert (res != null && res.status == SequenceStatus.OK);
            assert (!FileUtils.test (Path.build_filename (dir, "f2.txt"), FileTest.EXISTS));
            assert (FileUtils.test (Path.build_filename (dir, "f5.txt"), FileTest.EXISTS));
            string log_s = builder.git (dir, { "log", "--format=%s", base_oid + "..HEAD" }).strip ();
            assert ("Squashed One+Five" in log_s && "Reworded Three" in log_s && "Commit Four" in log_s);
            assert (!("Commit Two" in log_s) && !("Commit Five" in log_s));

            // 2. Mismatching plan history -> refused, no rebase-merge left
            string stale_dir = Path.build_filename (dir, ".git", "nogit-rebase-stale");
            DirUtils.create_with_parents (stale_dir, 0700);
            FileUtils.set_contents (Path.build_filename (stale_dir, "expected"), "%s\n".printf (c1));
            FileUtils.set_contents (Path.build_filename (stale_dir, "todo"), "pick %s\n".printf (c1));
            GLib.Error? stale_err = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (info, new RebaseRequest () { upstream = base_oid, interactive_dir = stale_dir },
                    null, null, (o, r) => {
                        try { ops.rebase.end (r); } catch (GLib.Error e) { stale_err = e; }
                        done ();
                    });
            });
            assert (stale_err != null && "History changed" in stale_err.message);
            assert (!FileUtils.test (Path.build_filename (dir, ".git", "rebase-merge"), FileTest.EXISTS));

            // 3. Edit stop -> amend -> continue + Conflict mid-squash continued with exec amend still applied
            string e_dir = builder.new_dir ("s7_irebase_edit");
            builder.git (e_dir, { "init", "-b", "main" });
            builder.commit_file (e_dir, "shared.txt", "v0\n", "Init");
            string e_base = builder.git (e_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (e_dir, "shared.txt", "v1\n", "EditTarget");
            string ec1 = builder.git (e_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (e_dir, "other.txt", "o1\n", "SqHead");
            string ec2 = builder.git (e_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (e_dir, "shared.txt", "v2\n", "SqFollower");
            string ec3 = builder.git (e_dir, { "rev-parse", "HEAD" }).strip ();
            RepoInfo? e_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (e_dir), null, (o, r) => {
                    try { e_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_info != null);

            string e_plan = Path.build_filename (e_dir, ".git", "nogit-rebase");
            DirUtils.create_with_parents (e_plan, 0700);
            FileUtils.set_contents (
                Path.build_filename (e_plan, "expected"),
                "%s\n%s\n%s\n".printf (ec1, ec2, ec3)
            );
            string sq_amend_file = Path.build_filename (e_plan, "msg-sq");
            FileUtils.set_contents (sq_amend_file, "Final Squashed With Exec After Conflict\n");
            // Edit ec1, then pick ec2 + fixup ec3 (will conflict if we edit shared.txt to v_edit) + exec amend
            FileUtils.set_contents (
                Path.build_filename (e_plan, "todo"),
                "edit %s\npick %s\nfixup %s\nexec git commit --amend --no-verify -q -F '%s'\n".printf (
                    ec1, ec2, ec3, sq_amend_file
                )
            );

            SequenceResult? e_res = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (e_info, new RebaseRequest () { upstream = e_base, interactive_dir = e_plan },
                    null, null, (o, r) => {
                        try { e_res = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
            });
            assert (e_res != null && e_res.status == SequenceStatus.STOPPED
                && e_res.stop_reason == OperationStopReason.EDIT);

            // Amend shared.txt cleanly at edit stop so fixup of ec3 conflicts!
            builder.write_text (e_dir, "shared.txt", "v-edited-at-stop\n");
            builder.git (e_dir, { "add", "shared.txt" });
            builder.git (e_dir, { "commit", "--amend", "-m", "EditTarget (amended)" });

            TestAsync.run ((done) => {
                ops.continue_operation.begin (e_info, null, (o, r) => {
                    try { e_res = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_res != null && e_res.status == SequenceStatus.CONFLICTS);

            builder.write_text (e_dir, "shared.txt", "v-resolved\n");
            builder.git (e_dir, { "add", "shared.txt" });
            TestAsync.run ((done) => {
                ops.continue_operation.begin (e_info, null, (o, r) => {
                    try { e_res = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (e_res != null && e_res.status == SequenceStatus.OK);
            string final_log = builder.git (e_dir, { "log", "--format=%s", e_base + "..HEAD" }).strip ();
            assert ("Final Squashed With Exec After Conflict" in final_log);
            assert ("EditTarget (amended)" in final_log);
        } catch (GLib.Error e) {
            error ("Unexpected error in interactive rebase CLI test: %s", e.message);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage7_review_cli_ops () {
        var builder = new RepoBuilder ();
        try {
            var cli = new CliBackend ();
            var ops = new CliOperations (cli);

            // 1. Finding 5: interactive rebase with rebase.autoSquash=true preserves plan
            string dir = builder.new_dir ("s7_rev_rebase");
            builder.git (dir, { "init", "-b", "main" });
            builder.git (dir, { "config", "rebase.autoSquash", "true" });
            builder.commit_file (dir, "a.txt", "base\n", "MainBase");
            builder.git (dir, { "checkout", "-b", "topic" });
            builder.commit_file (dir, "a.txt", "feat\n", "MainFeat");
            string c1 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir, "b.txt", "b\n", "fixup! MainFeat");
            string c2 = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.git (dir, { "checkout", "main" });
            builder.commit_file (dir, "m.txt", "main-up\n", "MainAdvance");
            string new_main = builder.git (dir, { "rev-parse", "HEAD" }).strip ();
            builder.git (dir, { "checkout", "topic" });

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (dir), null, (o, r) => {
                    try { info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            string plan_dir = Path.build_filename (dir, ".git", "nogit-rebase");
            var plan_files = new Gee.HashMap<string, string> ();
            plan_files.set ("expected", "%s\n%s\n".printf (c1, c2));
            string m1 = Path.build_filename (plan_dir, "msg-1");
            string m2 = Path.build_filename (plan_dir, "msg-2");
            plan_files.set ("msg-1", "Kept Feature\n");
            plan_files.set ("msg-2", "Kept Fixup Commit\n");
            plan_files.set ("todo",
                "pick %s MainFeat\nexec git commit --amend --no-verify -q -F '%s'\n".printf (c1, m1)
                + "pick %s fixup\nexec git commit --amend --no-verify -q -F '%s'\n".printf (c2, m2));
            var r_req = new RebaseRequest () {
                upstream = new_main,
                interactive_dir = plan_dir,
                interactive_plan_files = plan_files
            };
            SequenceResult? rb_res = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (info, r_req, null, null, (o, r) => {
                    try { rb_res = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rb_res != null && rb_res.status == SequenceStatus.OK);
            string subjects = builder.git (dir, { "log", "--format=%s", new_main + "..HEAD" }).strip ();
            assert ("Kept Feature" in subjects);
            assert ("Kept Fixup Commit" in subjects);

            // 1b. Finding 6: commit already cherry-picked onto base is NOT refused by sequence-editor
            string dir6 = builder.new_dir ("s7_rev_cp_base");
            builder.git (dir6, { "init", "-b", "main" });
            builder.commit_file (dir6, "a.txt", "base\n", "Base");
            string base_oid = builder.git (dir6, { "rev-parse", "HEAD" }).strip ();
            builder.git (dir6, { "checkout", "-b", "topic" });
            builder.commit_file (dir6, "x.txt", "x\n", "UniqueFeat");
            string f1 = builder.git (dir6, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (dir6, "y.txt", "y\n", "CherryFeat");
            string f2 = builder.git (dir6, { "rev-parse", "HEAD" }).strip ();
            builder.git (dir6, { "checkout", "main" });
            builder.git (dir6, { "cherry-pick", f2 });
            string m6 = builder.git (dir6, { "rev-parse", "HEAD" }).strip ();
            builder.git (dir6, { "checkout", "topic" });

            RepoInfo? info6 = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (dir6), null, (o, r) => {
                    try { info6 = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info6 != null);
            string pdir6 = Path.build_filename (dir6, ".git", "nogit-rebase");
            var pf6 = new Gee.HashMap<string, string> ();
            pf6.set ("expected", "%s\n%s\n".printf (f1, f2));
            string m6_1 = Path.build_filename (pdir6, "msg-1");
            pf6.set ("msg-1", "Reworded UniqueFeat\n");
            pf6.set ("todo",
                "pick %s UniqueFeat\nexec git commit --amend --no-verify -q -F '%s'\n".printf (f1, m6_1)
                + "drop %s CherryFeat\n".printf (f2));
            SequenceResult? rb6 = null;
            TestAsync.run ((done) => {
                ops.rebase.begin (info6, new RebaseRequest () {
                    upstream = m6,
                    interactive_dir = pdir6,
                    interactive_plan_files = pf6
                }, null, null, (o, r) => {
                    try { rb6 = ops.rebase.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (rb6 != null && rb6.status == SequenceStatus.OK);
            string sub6 = builder.git (dir6, { "log", "--format=%s", m6 + "..HEAD" }).strip ();
            assert ("Reworded UniqueFeat" in sub6);

            // 2. Finding 16: terminal-started multi-commit cherry-pick step & total in CliBackend
            string cp_dir = builder.new_dir ("s7_rev_term_cp");
            builder.git (cp_dir, { "init", "-b", "main" });
            builder.commit_file (cp_dir, "f.txt", "base\n", "Base");
            builder.git (cp_dir, { "checkout", "-b", "side" });
            builder.commit_file (cp_dir, "f.txt", "s1\n", "S1");
            string s1 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (cp_dir, "f.txt", "s2\n", "S2");
            string s2 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.commit_file (cp_dir, "g.txt", "s3\n", "S3");
            string s3 = builder.git (cp_dir, { "rev-parse", "HEAD" }).strip ();
            builder.git (cp_dir, { "checkout", "main" });
            builder.commit_file (cp_dir, "f.txt", "main1\n", "Main1");
            builder.git (cp_dir, { "cherry-pick", s1, s2, s3 }, null, null, true);

            RepoInfo? cp_info = null;
            TestAsync.run ((done) => {
                cli.open.begin (File.new_for_path (cp_dir), null, (o, r) => {
                    try { cp_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            OperationState? op1 = null;
            TestAsync.run ((done) => {
                cli.status.begin (cp_info, new StatusOptions (), null, (o, r) => {
                    try {
                        var snap = cli.status.end (r);
                        cli.operation_state.begin (cp_info, snap, null, (o2, r2) => {
                            try { op1 = cli.operation_state.end (r2); done (); } catch (GLib.Error e) { done (e); }
                        });
                    } catch (GLib.Error e) { done (e); }
                });
            });
            assert (op1 != null && op1.kind == RepoState.CHERRY_PICKING && op1.step == 1 && op1.total == 3);

            builder.write_text (cp_dir, "f.txt", "res1\n");
            builder.git (cp_dir, { "add", "f.txt" });
            builder.git (cp_dir, { "commit", "--no-edit" });
            builder.git (cp_dir, { "cherry-pick", "--continue" }, null, null, true);
            OperationState? op2 = null;
            TestAsync.run ((done) => {
                cli.status.begin (cp_info, new StatusOptions (), null, (o, r) => {
                    try {
                        var snap = cli.status.end (r);
                        cli.operation_state.begin (cp_info, snap, null, (o2, r2) => {
                            try { op2 = cli.operation_state.end (r2); done (); } catch (GLib.Error e) { done (e); }
                        });
                    } catch (GLib.Error e) { done (e); }
                });
            });
            assert (op2 != null && op2.kind == RepoState.CHERRY_PICKING && op2.step == 2 && op2.total == 3);

            // 3. Item A: stale nogit-autostash is cleared and NOT popped by next non-stashing cherry-pick
            builder.git (cp_dir, { "cherry-pick", "--abort" });
            builder.write_text (cp_dir, "old-wip.txt", "stale\n");
            builder.git (cp_dir, { "add", "old-wip.txt" });
            builder.git (cp_dir, { "stash", "push", "-m", "Old WIP" });
            string stale_stash_oid = builder.git (cp_dir, { "rev-parse", "stash@{0}" }).strip ();
            try {
                FileUtils.set_contents (
                    Path.build_filename (cp_dir, ".git", "nogit-autostash"),
                    "%s|cherry_pick\n".printf (stale_stash_oid)
                );
            } catch (FileError e) {
                error (e.message);
            }
            var clean_cp_req = new CherryPickRequest () { autostash = false };
            clean_cp_req.commits.add (Oid (s1));
            SequenceResult? stale_cp = null;
            TestAsync.run ((done) => {
                ops.cherry_pick.begin (cp_info, clean_cp_req, null, null, (o, r) => {
                    try { stale_cp = ops.cherry_pick.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (stale_cp != null && stale_cp.status == SequenceStatus.CONFLICTS);
            builder.write_text (cp_dir, "f.txt", "clean-resolved\n");
            builder.git (cp_dir, { "add", "f.txt" });
            SequenceResult? stale_cont = null;
            TestAsync.run ((done) => {
                ops.continue_operation.begin (cp_info, null, (o, r) => {
                    try { stale_cont = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (stale_cont != null && stale_cont.status == SequenceStatus.OK);
            assert (!FileUtils.test (Path.build_filename (cp_dir, "old-wip.txt"), FileTest.EXISTS));
            assert ("Old WIP" in builder.git (cp_dir, { "stash", "list" }));

            // 4. Item D: revert with autostash that stops on a conflict restores the stash on
            //    Continue and on Abort (the marker is tagged "revert", not "cherry_pick").
            foreach (bool do_abort in new bool[] { false, true }) {
                string rv_dir = builder.new_dir (do_abort ? "s7_rev_autostash_abort" : "s7_rev_autostash_cont");
                builder.git (rv_dir, { "init", "-b", "main" });
                builder.commit_file (rv_dir, "r.txt", "a\n", "Base");
                builder.commit_file (rv_dir, "r.txt", "a\nx\n", "C1 add x");
                string rv_c1 = builder.git (rv_dir, { "rev-parse", "HEAD" }).strip ();
                builder.commit_file (rv_dir, "r.txt", "a\ny\n", "C2 x to y");
                string rv_tip = builder.git (rv_dir, { "rev-parse", "HEAD" }).strip ();
                builder.write_text (rv_dir, "wip.txt", "my wip\n");
                builder.git (rv_dir, { "add", "wip.txt" });

                RepoInfo? rv_info = null;
                TestAsync.run ((done) => {
                    cli.open.begin (File.new_for_path (rv_dir), null, (o, r) => {
                        try { rv_info = cli.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (rv_info != null);
                var rv_req = new RevertRequest () { autostash = true };
                rv_req.commits.add (Oid (rv_c1));
                SequenceResult? rv_res = null;
                TestAsync.run ((done) => {
                    ops.revert_many.begin (rv_info, rv_req, null, null, (o, r) => {
                        try { rv_res = ops.revert_many.end (r); done (); } catch (GLib.Error e) { done (e); }
                    });
                });
                assert (rv_res != null && rv_res.status == SequenceStatus.CONFLICTS);
                assert (!FileUtils.test (Path.build_filename (rv_dir, "wip.txt"), FileTest.EXISTS));
                string marker = "";
                try {
                    FileUtils.get_contents (Path.build_filename (rv_dir, ".git", "nogit-autostash"), out marker);
                } catch (FileError e) {
                    error (e.message);
                }
                assert (marker.strip ().has_suffix ("|revert"));

                if (do_abort) {
                    TestAsync.run ((done) => {
                        ops.abort_operation.begin (rv_info, null, (o, r) => {
                            try { ops.abort_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                        });
                    });
                    assert (builder.git (rv_dir, { "rev-parse", "HEAD" }).strip () == rv_tip);
                } else {
                    builder.write_text (rv_dir, "r.txt", "a\n");
                    builder.git (rv_dir, { "add", "r.txt" });
                    SequenceResult? rv_cont = null;
                    TestAsync.run ((done) => {
                        ops.continue_operation.begin (rv_info, null, (o, r) => {
                            try { rv_cont = ops.continue_operation.end (r); done (); } catch (GLib.Error e) { done (e); }
                        });
                    });
                    assert (rv_cont != null && rv_cont.status == SequenceStatus.OK);
                    assert ("Revert" in builder.git (rv_dir, { "log", "-1", "--format=%s" }));
                }
                string wip = "";
                try {
                    FileUtils.get_contents (Path.build_filename (rv_dir, "wip.txt"), out wip);
                } catch (FileError e) {
                    error (e.message);
                }
                assert (wip == "my wip\n");
                assert (builder.git (rv_dir, { "stash", "list" }).strip () == "");
                assert (!FileUtils.test (Path.build_filename (rv_dir, ".git", "nogit-autostash"), FileTest.EXISTS));
            }

            // Suppress unused warning on base_oid if not needed
            assert (base_oid.length > 0);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage8_worktree_and_global_config_cli () {
        var builder = new RepoBuilder ();
        var backend = new CliBackend ();
        var ops = new CliOperations (backend);
        string? orig_gcfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        string? orig_nosys = Environment.get_variable ("GIT_CONFIG_NOSYSTEM");
        string? extra_tmp = null;
        try {
            extra_tmp = DirUtils.make_tmp ("nogit-stage8-ops-XXXXXX");
            string repo_dir = builder.new_dir ("main");
            builder.git (repo_dir, { "init", "-b", "main" });
            builder.commit_file (repo_dir, "a.txt", "hello\n", "Initial");

            RepoInfo? info = null;
            TestAsync.run ((done) => {
                backend.open.begin (File.new_for_path (repo_dir), null, (o, r) => {
                    try { info = backend.open.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info != null);

            string managed_root = Path.build_filename (extra_tmp, "managed");
            string wt1 = Path.build_filename (managed_root, "wt-1");
            TestAsync.run ((done) => {
                ops.worktree_add.begin (info, File.new_for_path (wt1), "nogit/agent/demo-1", null, true, null, (o, r) => {
                    try { ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (FileUtils.test (Path.build_filename (wt1, "a.txt"), FileTest.IS_REGULAR));

            // Dirty worktree refuses non-force remove with WORKTREE_DIRTY
            FileUtils.set_contents (Path.build_filename (wt1, "dirty.txt"), "unsaved\n");
            GLib.Error? rm_err = null;
            TestAsync.run ((done) => {
                ops.worktree_remove.begin (info, File.new_for_path (wt1), false, null, (o, r) => {
                    try { ops.worktree_remove.end (r); } catch (GLib.Error e) { rm_err = e; }
                    done ();
                });
            });
            assert (rm_err is GitError.WORKTREE_DIRTY);

            // Forced remove succeeds
            TestAsync.run ((done) => {
                ops.worktree_remove.begin (info, File.new_for_path (wt1), true, null, (o, r) => {
                    try { ops.worktree_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // Prune limited strictly to only_under_prefix
            string wt_managed_prunable = Path.build_filename (managed_root, "wt-gone");
            string wt_external_prunable = Path.build_filename (extra_tmp, "external-gone");
            TestAsync.run ((done) => {
                ops.worktree_add.begin (info, File.new_for_path (wt_managed_prunable), "nogit/agent/gone-1", null, true, null, (o, r) => {
                    try { ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.worktree_add.begin (info, File.new_for_path (wt_external_prunable), "user/external-branch", null, true, null, (o, r) => {
                    try { ops.worktree_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (wt_managed_prunable));
            Process.spawn_command_line_sync ("rm -rf " + Shell.quote (wt_external_prunable));

            TestAsync.run ((done) => {
                ops.worktree_prune.begin (info, File.new_for_path (managed_root), null, (o, r) => {
                    try { ops.worktree_prune.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            Gee.List<WorktreeInfo>? remaining_wts = null;
            TestAsync.run ((done) => {
                backend.worktrees.begin (info, null, (o, r) => {
                    try { remaining_wts = backend.worktrees.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (remaining_wts != null);
            bool saw_managed = false;
            bool saw_external = false;
            foreach (var w in remaining_wts) {
                string wp = w.path.get_path () ?? "";
                if (wp == wt_managed_prunable) saw_managed = true;
                if (wp == wt_external_prunable) saw_external = true;
            }
            assert (!saw_managed);
            assert (saw_external);

            // set_global_config + unset using isolated GIT_CONFIG_GLOBAL
            string isolated_gcfg = Path.build_filename (extra_tmp, "isolated-gitconfig");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", isolated_gcfg, true);
            Environment.set_variable ("GIT_CONFIG_NOSYSTEM", "1", true);

            TestAsync.run ((done) => {
                ops.set_global_config.begin ("user.name", "Stage8 Tester", null, (o, r) => {
                    try { ops.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            ConfigSnapshot? gsnap = null;
            TestAsync.run ((done) => {
                backend.global_config.begin (null, (o, r) => {
                    try { gsnap = backend.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (gsnap != null && gsnap.get_string ("user.name") == "Stage8 Tester");

            TestAsync.run ((done) => {
                ops.set_global_config.begin ("user.name", null, null, (o, r) => {
                    try { ops.set_global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.global_config.begin (null, (o, r) => {
                    try { gsnap = backend.global_config.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (gsnap != null && gsnap.get_string ("user.name") == null);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            restore_env ("GIT_CONFIG_GLOBAL", orig_gcfg);
            restore_env ("GIT_CONFIG_NOSYSTEM", orig_nosys);
            if (extra_tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (extra_tmp)); } catch (GLib.Error _e) {}
            }
            builder.cleanup ();
        }
    }

    private static void test_commit_graph_and_ancestor_cli () {
        var builder = new RepoBuilder ();
        try {
            string repo = builder.build_branches_merge ();
            var backend = new CliBackend ();
            var ops = new CliOperations (backend);
            var info = open_info (backend, repo);
            assert (!info.has_commit_graph);

            TestAsync.run ((done) => {
                ops.write_commit_graph.begin (info, null, null, (o, r) => {
                    try { ops.write_commit_graph.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (info.has_commit_graph);

            var reopened = open_info (backend, repo);
            assert (reopened.has_commit_graph);

            string head_hex = builder.git (repo, { "rev-parse", "HEAD" }).strip ();
            bool hit = false;
            bool miss = true;
            TestAsync.run ((done) => {
                backend.is_ancestor_of_any.begin (reopened, Oid (head_hex), {}, null, (o, r) => {
                    try { hit = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                backend.is_ancestor_of_any.begin (reopened, Oid (string.nfill (40, 'a')), {}, null, (o, r) => {
                    try { miss = backend.is_ancestor_of_any.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (hit && !miss);

            bool uc_tested = false;
            bool uc_result = false;
            TestAsync.run ((done) => {
                ops.test_untracked_cache.begin (reopened, null, (o, r) => {
                    try { uc_result = ops.test_untracked_cache.end (r); uc_tested = true; done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (uc_tested && uc_result);
        } finally {
            builder.cleanup ();
        }
    }

    private static void test_stage9_submodule_operations_cli () {
        var builder = new RepoBuilder ();
        try {
            string sub_src = builder.build_empty ();
            builder.commit_file (sub_src, "s.txt", "s1\n", "Sub v1");
            builder.git (sub_src, { "checkout", "-b", "develop" });
            string sub_v1 = builder.git (sub_src, { "rev-parse", "HEAD" }).strip ();
            string sub_bare = builder.new_dir ("sub.git");
            builder.git (sub_bare, { "init", "--bare" });
            builder.git (sub_src, { "push", sub_bare, "develop:refs/heads/develop" });
            builder.git (sub_bare, { "symbolic-ref", "HEAD", "refs/heads/develop" });

            string parent = builder.build_empty ();
            builder.commit_file (parent, "p.txt", "p1\n", "Parent init");
            builder.git (parent, { "config", "protocol.file.allow", "always" });

            var cli = new CliBackend ();
            var ops = new CliOperations (cli);
            var info = open_info (cli, parent);

            // 1. Add submodule with branch
            TestAsync.run ((done) => {
                ops.submodule_add.begin (info, "file://" + sub_bare, "libs/mod", "develop", null, true, null, null, null, (o, r) => {
                    try { ops.submodule_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.git (parent, { "commit", "-m", "Add libs/mod" });
            assert (FileUtils.test (Path.build_filename (parent, "libs", "mod", "s.txt"), FileTest.EXISTS));

            // 2. Push new commit to bare remote -> submodule_init_update REMOTE_CHECKOUT updates to it
            builder.commit_file (sub_src, "s.txt", "s2\n", "Sub v2");
            string sub_v2 = builder.git (sub_src, { "rev-parse", "HEAD" }).strip ();
            builder.git (sub_src, { "push", sub_bare, "develop:refs/heads/develop" });

            TestAsync.run ((done) => {
                ops.submodule_init_update.begin (info, { "libs/mod" }, true, true, SubmoduleUpdateMode.REMOTE_CHECKOUT, 2, null, null, null, (o, r) => {
                    try { ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string checked_hex = builder.git (Path.build_filename (parent, "libs", "mod"), { "rev-parse", "HEAD" }).strip ();
            assert (checked_hex == sub_v2);

            // 3. Update back to recorded commit
            TestAsync.run ((done) => {
                ops.submodule_init_update.begin (info, { "libs/mod" }, false, true, SubmoduleUpdateMode.RECORDED, 2, null, null, null, (o, r) => {
                    try { ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            checked_hex = builder.git (Path.build_filename (parent, "libs", "mod"), { "rev-parse", "HEAD" }).strip ();
            assert (checked_hex == sub_v1);

            // 4. Set branch + default, set URL + sync
            TestAsync.run ((done) => {
                ops.submodule_set_branch.begin (info, "libs/mod", "release", null, (o, r) => {
                    try { ops.submodule_set_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (parent, { "config", "-f", ".gitmodules", "--get", "submodule.libs/mod.branch" }).strip () == "release");

            TestAsync.run ((done) => {
                ops.submodule_set_branch.begin (info, "libs/mod", null, null, (o, r) => {
                    try { ops.submodule_set_branch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.submodule_set_url.begin (info, "libs/mod", "file://" + sub_bare, null, (o, r) => {
                    try { ops.submodule_set_url.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            TestAsync.run ((done) => {
                ops.submodule_sync.begin (info, "libs/mod", true, null, (o, r) => {
                    try { ops.submodule_sync.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.git (parent, { "commit", "-am", "Sync config" });

            // 5. Deinit cleanly -> UNINITIALIZED
            TestAsync.run ((done) => {
                ops.submodule_deinit.begin (info, "libs/mod", false, null, (o, r) => {
                    try { ops.submodule_deinit.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!FileUtils.test (Path.build_filename (parent, "libs", "mod", "s.txt"), FileTest.EXISTS));
            string mod_git_dir = Path.build_filename (parent, ".git", "modules", "libs", "mod");
            assert (FileUtils.test (mod_git_dir, FileTest.IS_DIR));

            // 6. Re-init, create pointer conflict via merge, and resolve_submodule_conflict
            TestAsync.run ((done) => {
                ops.submodule_init_update.begin (info, { "libs/mod" }, true, true, SubmoduleUpdateMode.RECORDED, 2, null, null, null, (o, r) => {
                    try { ops.submodule_init_update.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string mod_wt = Path.build_filename (parent, "libs", "mod");
            builder.git (parent, { "checkout", "-b", "branch-b" });
            builder.commit_file (mod_wt, "b.txt", "b\n", "Commit B");
            string oid_b = builder.git (mod_wt, { "rev-parse", "HEAD" }).strip ();
            builder.git (parent, { "add", "libs/mod" });
            builder.git (parent, { "commit", "-m", "Move mod B" });

            builder.git (parent, { "checkout", "main" });
            builder.git (mod_wt, { "checkout", sub_v1 });
            builder.commit_file (mod_wt, "a.txt", "a\n", "Commit A");
            builder.git (parent, { "add", "libs/mod" });
            builder.git (parent, { "commit", "-m", "Move mod A" });

            SequenceResult? m_res = null;
            TestAsync.run ((done) => {
                ops.merge.begin (info, new MergeRequest () { target = "branch-b" }, null, (o, r) => {
                    try { m_res = ops.merge.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (m_res != null && m_res.status == SequenceStatus.CONFLICTS);
            assert (builder.git (parent, { "ls-files", "-u", "libs/mod" }).strip () != "");

            TestAsync.run ((done) => {
                ops.resolve_submodule_conflict.begin (info, "libs/mod", Oid (oid_b), true, null, (o, r) => {
                    try { ops.resolve_submodule_conflict.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (builder.git (parent, { "ls-files", "-u", "libs/mod" }).strip () == "");
            assert (builder.git (mod_wt, { "rev-parse", "HEAD" }).strip () == oid_b);
            builder.git (parent, { "commit", "--no-edit" });

            // 7. Fetch with recurse_submodules = true
            var f_req = new FetchRequest () { recurse_submodules = true };
            // Ensure origin exists on parent cleanly using parent itself or a bare clone
            string p_bare = builder.new_dir ("p.git");
            builder.git (p_bare, { "init", "--bare" });
            builder.git (parent, { "remote", "add", "origin", "file://" + p_bare });
            builder.git (parent, { "push", "origin", "main" });
            TestAsync.run ((done) => {
                ops.fetch.begin (info, f_req, null, null, null, (o, r) => {
                    try { ops.fetch.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });

            // 8. Remove keeping .git/modules vs deleting .git/modules
            TestAsync.run ((done) => {
                ops.submodule_remove.begin (info, "libs/mod", true, false, null, (o, r) => {
                    try { ops.submodule_remove.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (!FileUtils.test (mod_wt, FileTest.EXISTS));
            assert (FileUtils.test (mod_git_dir, FileTest.IS_DIR));

            // Add another submodule and remove WITH delete_module_dir=true:
            // On /tmp (no Trash support), trash fails safely instead of permanently deleting .git/modules!
            TestAsync.run ((done) => {
                ops.submodule_add.begin (info, "file://" + sub_bare, "libs/mod2", "develop", null, true, null, null, null, (o, r) => {
                    try { ops.submodule_add.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            builder.git (parent, { "commit", "-m", "Add mod2" });
            string mod2_git_dir = Path.build_filename (parent, ".git", "modules", "libs", "mod2");
            assert (FileUtils.test (mod2_git_dir, FileTest.IS_DIR));
            bool trash_failed = false;
            TestAsync.run ((done) => {
                ops.submodule_remove.begin (info, "libs/mod2", true, true, null, (o, r) => {
                    try {
                        ops.submodule_remove.end (r);
                        done ();
                    } catch (GLib.Error e) {
                        trash_failed = (e is GitError.FAILED);
                        done ();
                    }
                });
            });
            if (trash_failed) {
                assert (FileUtils.test (mod2_git_dir, FileTest.IS_DIR));
            } else {
                assert (!FileUtils.test (mod2_git_dir, FileTest.EXISTS));
            }
            cli.close_all_batches ();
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
        Test.add_func ("/cli_ops/branch_operations_cli", test_branch_operations_cli);
        Test.add_func ("/cli_ops/tags_and_stashes_cli", test_tags_and_stashes_cli);
        Test.add_func ("/cli_ops/reset_revert_abort_and_recyclable_cli",
            test_reset_revert_abort_and_recyclable_cli);
        Test.add_func ("/cli_ops/config_remotes_and_init_cli", test_config_remotes_and_init_cli);
        Test.add_func ("/cli_ops/fetch_progress_and_cancel_cli", test_fetch_progress_and_cancel_cli);
        Test.add_func ("/cli_ops/fetch_new_updated_deleted_and_prune_cli", test_fetch_new_updated_deleted_and_prune_cli);
        Test.add_func ("/cli_ops/push_ff_rejected_force_lease_hooks_tags_and_delete",
            test_push_ff_rejected_force_lease_hooks_tags_and_delete_cli);
        Test.add_func ("/cli_ops/pull_ff_merge_rebase_ffonly_conflicts_abort_and_autostash",
            test_pull_ff_merge_rebase_ffonly_conflicts_abort_and_autostash_cli);
        Test.add_func ("/cli_ops/clone_options_cancel_and_validation",
            test_clone_options_cancel_and_validation_cli);
        Test.add_func ("/cli_ops/pull_autostash_conflict_and_lease",
            test_pull_autostash_conflict_and_lease_cli);
        Test.add_func ("/cli_ops/stage7_merge_rebase_cherry_pick_revert_and_conflicts",
            test_stage7_merge_rebase_cherry_pick_revert_and_conflicts_cli);
        Test.add_func ("/cli_ops/conflict_base_resolutions_and_restore",
            test_conflict_base_resolutions_and_restore_cli);
        Test.add_func ("/cli_ops/interactive_rebase",
            test_interactive_rebase_cli);
        Test.add_func ("/cli_ops/stage7_review_cli_ops",
            test_stage7_review_cli_ops);
        Test.add_func ("/cli_ops/stage8_worktree_and_global_config_cli",
            test_stage8_worktree_and_global_config_cli);
        Test.add_func ("/cli_ops/commit_graph_and_ancestor_cli",
            test_commit_graph_and_ancestor_cli);
        Test.add_func ("/cli_ops/stage9_submodule_operations",
            test_stage9_submodule_operations_cli);

        return Test.run ();
    }
}
