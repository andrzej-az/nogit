using NoGit.Core;
using NoGit.Git;

namespace NoGitTests {

    private static string run_sync_git (string cwd, string[] args) {
        var launcher = new GLib.SubprocessLauncher (
            GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE
        );
        launcher.set_cwd (cwd);
        launcher.unsetenv ("GIT_DIR");
        launcher.unsetenv ("GIT_WORK_TREE");
        launcher.setenv ("HOME", cwd, true);
        launcher.setenv ("GIT_CONFIG_GLOBAL", "/dev/null", true);
        launcher.setenv ("GIT_CONFIG_NOSYSTEM", "1", true);
        launcher.setenv ("GIT_AUTHOR_NAME", "Tester", true);
        launcher.setenv ("GIT_AUTHOR_EMAIL", "tester@example.com", true);
        launcher.setenv ("GIT_COMMITTER_NAME", "Tester", true);
        launcher.setenv ("GIT_COMMITTER_EMAIL", "tester@example.com", true);
        launcher.setenv ("LC_ALL", "C", true);
        var argv = new string[1 + args.length];
        argv[0] = "git";
        for (int i = 0; i < args.length; i++) {
            argv[1 + i] = args[i];
        }
        try {
            var proc = launcher.spawnv (argv);
            string stdout_buf;
            string stderr_buf;
            proc.communicate_utf8 (null, null, out stdout_buf, out stderr_buf);
            if (!proc.get_successful ()) {
                error ("git %s failed: %s", string.joinv (" ", args), stderr_buf);
            }
            return stdout_buf;
        } catch (GLib.Error e) {
            error ("Failed to run git: %s", e.message);
        }
    }

    private class CollectSink : GLib.Object, RecordSink {
        public Gee.ArrayList<string> items = new Gee.ArrayList<string> ();
        public int batch_count = 0;

        public void records (string[] batch) throws GitError {
            batch_count++;
            foreach (unowned string rec in batch) {
                items.add (rec);
            }
        }
    }

    private class ThrowingSink : GLib.Object, RecordSink {
        public int calls = 0;

        public void records (string[] batch) throws GitError {
            calls++;
            throw new GitError.PARSE ("sink rejects the batch");
        }
    }

    /* Regression: when the sink throws, stream() used to stop reading stdout without stopping
       git, which then blocked on the full pipe forever. */
    private static void test_stream_sink_error_stops_git () {
        string tmp = TestHelpers.make_temp_dir ("nogit-runner-sinkerr");
        try {
            string script = Path.build_filename (tmp, "fake-git");
            // ~600 KB of output: far more than a pipe buffer.
            FileUtils.set_contents (script, """#!/bin/sh
awk 'BEGIN { for (i = 0; i < 50000; i++) printf "record-%06d%c", i, 0 }'
""");
            FileUtils.chmod (script, 0755);
            var runner = new GitRunner (script);
            var sink = new ThrowingSink ();
            int64 t0 = GLib.get_monotonic_time ();
            TestAsync.run ((done) => {
                runner.stream.begin (null, { "anything" }, 0, sink, null, null, (o, r) => {
                    try {
                        runner.stream.end (r);
                        error ("Expected the sink's PARSE error");
                    } catch (GLib.Error e) {
                        assert (e is GitError.PARSE);
                        done ();
                    }
                });
            }, 10000);
            assert (sink.calls == 1);
            assert ((GLib.get_monotonic_time () - t0) < 5 * 1000000);
        } catch (GLib.Error e) {
            error ("sink error test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_error_mapper () {
        var e1 = ErrorMapper.map (128, "fatal: not a git repository (or any of the parent directories): .git", { "status" });
        assert (e1 is GitError.NOT_A_REPOSITORY);

        var e2 = ErrorMapper.map (128, "fatal: this operation must be run in a work tree", { "status" });
        assert (e2 is GitError.BARE_REPOSITORY);

        var e3 = ErrorMapper.map (128, "fatal: ambiguous argument 'nope': unknown revision or path not in the working tree.", { "log" });
        assert (e3 is GitError.NOT_FOUND);

        var e4 = ErrorMapper.map (128, "fatal: bad revision 'xyz'", { "log" });
        assert (e4 is GitError.NOT_FOUND);

        var e5 = ErrorMapper.map (128, "fatal: path 'foo' does not exist in 'HEAD'", { "show" });
        assert (e5 is GitError.NOT_FOUND);

        var e6 = ErrorMapper.map (128, "fatal: Not a valid object name HEAD:missing", { "cat-file" });
        assert (e6 is GitError.NOT_FOUND);

        var e7 = ErrorMapper.map (128, "fatal: Unable to create '/tmp/r/.git/index.lock': File exists.", { "add" });
        assert (e7 is GitError.INDEX_LOCKED);

        var e7b = ErrorMapper.map (128, "fatal: Unable to create '/tmp/r/.git/HEAD.lock': File exists.", { "checkout" });
        assert (e7b is GitError.LOCKED);

        var e8 = ErrorMapper.map (128, "error: cannot lock ref 'refs/heads/main': is at abc", { "update-ref" });
        assert (e8 is GitError.LOCKED);

        var e_nothing = ErrorMapper.map (1, "On branch main\nnothing to commit, working tree clean", { "commit" });
        assert (e_nothing is GitError.NOTHING_TO_COMMIT);

        var e_hook = ErrorMapper.map (1, "pre-commit hook failed (add --no-verify to bypass)", { "commit" });
        assert (e_hook is GitError.HOOK_FAILED);

        var e_exists = ErrorMapper.map (128, "fatal: a branch named 'main' already exists", { "branch", "main" });
        assert (e_exists is GitError.BRANCH_EXISTS);

        var e_invalid_ref = ErrorMapper.map (128, "fatal: 'bad..name' is not a valid branch name", { "branch", "bad..name" });
        assert (e_invalid_ref is GitError.INVALID_REF_NAME);

        var e_not_merged = ErrorMapper.map (1, "error: the branch 'feat' is not fully merged", { "branch", "-d", "feat" });
        assert (e_not_merged is GitError.NOT_FULLY_MERGED);

        string ow_stderr = "error: Your local changes to the following files would be overwritten by checkout:\n\ta.txt\n\tdir/b.txt\nPlease commit your changes or stash them before you switch branches.\nAborting";
        var e_ow = ErrorMapper.map (1, ow_stderr, { "switch", "feat" });
        assert (e_ow is GitError.WOULD_OVERWRITE);
        assert ("a.txt" in e_ow.message && "dir/b.txt" in e_ow.message);

        var e_stash_c = ErrorMapper.map (1, "CONFLICT (content): Merge conflict in a.txt", { "stash", "apply" });
        assert (e_stash_c is GitError.STASH_CONFLICT);

        var e_not_branch = ErrorMapper.map (128, "fatal: ref HEAD is not a symbolic ref", { "symbolic-ref", "HEAD" });
        assert (e_not_branch is GitError.NOT_ON_BRANCH);

        var e_gpg = ErrorMapper.map (128, "error: gpg failed to sign the data:\nfatal: failed to write commit object", { "commit" });
        assert (e_gpg is GitError.SIGNING_FAILED);

        var e9 = ErrorMapper.map (128, "fatal: Authentication failed for 'https://example.com/'", { "fetch" });
        assert (e9 is GitError.AUTH_FAILED);

        var e10 = ErrorMapper.map (128, "fatal: could not read Username for 'https://example.com': terminal prompts disabled", { "fetch" });
        assert (e10 is GitError.AUTH_FAILED);

        var e11 = ErrorMapper.map (128, "Permission denied (publickey).", { "fetch" });
        assert (e11 is GitError.AUTH_FAILED);

        var e12 = ErrorMapper.map (128, "fatal: unable to access 'https://example.com/': Could not resolve host: example.com", { "fetch" });
        assert (e12 is GitError.NETWORK);

        var e13 = ErrorMapper.map (128, "fatal: Connection timed out", { "fetch" });
        assert (e13 is GitError.NETWORK);

        var e14 = ErrorMapper.map (1, "some weird error\nline2", { "foo", "bar" });
        assert (e14 is GitError.FAILED);
        assert ("some weird error" in e14.message);
        assert ("foo bar" in e14.message);

        // Stage 7 ErrorMapper codes
        var e_mm = ErrorMapper.map (128, "error: commit abc1234 is a merge but no -m option was given.", { "cherry-pick" });
        assert (e_mm is GitError.MERGE_COMMIT_NEEDS_MAINLINE);

        var e_uh = ErrorMapper.map (128, "fatal: refusing to merge unrelated histories", { "merge" });
        assert (e_uh is GitError.UNRELATED_HISTORIES);

        var e_nc = ErrorMapper.map (128, "fatal: no rebase in progress", { "rebase", "--continue" });
        assert (e_nc is GitError.NOTHING_TO_CONTINUE);

        var e_ex = ErrorMapper.map (1, "warning: execution failed: false", { "rebase", "--continue" });
        assert (e_ex is GitError.EXEC_FAILED);

        var e_um = ErrorMapper.map (128, "error: Committing is not possible because you have unmerged files.\nhint: Fix them up in the work tree", { "rebase", "--continue" });
        assert (e_um is GitError.UNMERGED_FILES);
    }

    private static void test_version_and_missing_git () {
        var runner = new GitRunner ();
        TestAsync.run ((done) => {
            runner.ensure_supported.begin (null, (o, r) => {
                try {
                    runner.ensure_supported.end (r);
                    done ();
                } catch (GLib.Error e) {
                    done (e);
                }
            });
        });

        // Missing executable -> GIT_NOT_FOUND
        var missing_runner = new GitRunner ("/nonexistent/path/to/nogit-missing-git");
        TestAsync.run ((done) => {
            missing_runner.version.begin (null, (o, r) => {
                try {
                    missing_runner.version.end (r);
                    error ("Expected GIT_NOT_FOUND");
                } catch (GLib.Error e) {
                    assert (e is GitError.GIT_NOT_FOUND);
                    done ();
                }
            });
        });

        // Fake old git script -> UNSUPPORTED_VERSION
        string tmp = TestHelpers.make_temp_dir ("nogit-oldgit");
        try {
            string script = Path.build_filename (tmp, "git");
            FileUtils.set_contents (script, "#!/bin/sh\necho 'git version 2.30.0'\n");
            FileUtils.chmod (script, 0755);
            var old_runner = new GitRunner (script);
            TestAsync.run ((done) => {
                old_runner.ensure_supported.begin (null, (o, r) => {
                    try {
                        old_runner.ensure_supported.end (r);
                        error ("Expected UNSUPPORTED_VERSION");
                    } catch (GLib.Error e) {
                        assert (e is GitError.UNSUPPORTED_VERSION);
                        done ();
                    }
                });
            });
        } catch (GLib.Error e) {
            error ("Test setup failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_env_isolation_and_stdin_and_errors () {
        string tmp = TestHelpers.make_temp_dir ("nogit-runner-env");
        string repo = Path.build_filename (tmp, "repo");
        string other = Path.build_filename (tmp, "other");
        DirUtils.create_with_parents (repo, 0755);
        DirUtils.create_with_parents (other, 0755);
        try {
            run_sync_git (repo, { "init", "-b", "main" });
            FileUtils.set_contents (Path.build_filename (repo, "hello.txt"), "hello world\n");
            run_sync_git (repo, { "add", "hello.txt" });
            run_sync_git (repo, { "commit", "-m", "init" });
            string expected_blob = run_sync_git (repo, { "rev-parse", "HEAD:hello.txt" }).strip ();

            // Poison GIT_DIR and LC_ALL in the parent process; GitRunner must ignore/override them.
            Environment.set_variable ("GIT_DIR", Path.build_filename (other, ".git"), true);
            Environment.set_variable ("LC_ALL", "de_DE.UTF-8", true);

            var runner = new GitRunner ();
            var repo_file = File.new_for_path (repo);
            TestAsync.run ((done) => {
                runner.run.begin (repo_file, { "rev-parse", "--show-toplevel" }, null, null, (o, r) => {
                    try {
                        var res = runner.run.end (r);
                        assert (res.stdout_text.strip () == repo);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });

            // Stdin passed to hash-object --stdin
            var opts = new RunOptions ();
            opts.stdin_bytes = new GLib.Bytes ("hello world\n".data);
            TestAsync.run ((done) => {
                runner.run.begin (repo_file, { "hash-object", "--stdin" }, opts, null, (o, r) => {
                    try {
                        var res = runner.run.end (r);
                        assert (res.stdout_text.strip () == expected_blob);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });

            // Non-zero exit mapped through ErrorMapper (with LC_ALL=C English message)
            TestAsync.run ((done) => {
                runner.run.begin (File.new_for_path (other), { "status" }, null, null, (o, r) => {
                    try {
                        runner.run.end (r);
                        error ("Expected NOT_A_REPOSITORY");
                    } catch (GLib.Error e) {
                        assert (e is GitError.NOT_A_REPOSITORY);
                        done ();
                    }
                });
            });

            // Output cap -> TOO_LARGE
            var small_opts = new RunOptions ();
            small_opts.max_output_bytes = 10;
            TestAsync.run ((done) => {
                runner.run.begin (repo_file, { "rev-parse", "HEAD" }, small_opts, null, (o, r) => {
                    try {
                        runner.run.end (r);
                        error ("Expected TOO_LARGE");
                    } catch (GLib.Error e) {
                        assert (e is GitError.TOO_LARGE);
                        done ();
                    }
                });
            });
        } catch (GLib.Error e) {
            error ("Test failed: %s", e.message);
        } finally {
            Environment.unset_variable ("GIT_DIR");
            Environment.set_variable ("LC_ALL", "C", true);
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_streaming_50k_and_cancellation () {
        string tmp = TestHelpers.make_temp_dir ("nogit-runner-stream");
        try {
            // Use a fast helper script acting as git for deterministic 50,000-record streaming
            // and slow-stream cancellation without creating 50,000 commits on disk.
            string script = Path.build_filename (tmp, "fake-git");
            FileUtils.set_contents (script, """#!/bin/sh
for arg in "$@"; do
  case "$arg" in
    stream50k)
      awk 'BEGIN { for (i = 0; i < 50000; i++) printf "rec-%05d%c", i, 0 }'
      exit 0
      ;;
    slow)
      i=0
      while [ "$i" -lt 1000 ]; do
        printf "line-%d\n" "$i"
        sleep 0.1
        i=$((i + 1))
      done
      exit 0
      ;;
  esac
done
exit 1
""");
            FileUtils.chmod (script, 0755);

            var runner = new GitRunner (script);
            var sink = new CollectSink ();
            TestAsync.run ((done) => {
                runner.stream.begin (null, { "stream50k" }, 0, sink, null, null, (o, r) => {
                    try {
                        runner.stream.end (r);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });

            assert (sink.items.size == 50000);
            assert (sink.batch_count > 1);
            for (int i = 0; i < 50000; i++) {
                assert (sink.items.get (i) == "rec-%05d".printf (i));
            }

            // Cancellation stops slow stream within 3s and throws CANCELLED.
            var cancellable = new GLib.Cancellable ();
            var slow_sink = new CollectSink ();
            int64 t0 = GLib.get_monotonic_time ();
            GLib.Timeout.add (100, () => {
                cancellable.cancel ();
                return GLib.Source.REMOVE;
            });
            TestAsync.run ((done) => {
                runner.stream.begin (null, { "slow" }, '\n', slow_sink, null, cancellable, (o, r) => {
                    try {
                        runner.stream.end (r);
                        error ("Expected CANCELLED");
                    } catch (GLib.Error e) {
                        assert (e is GLib.IOError.CANCELLED);
                        int64 elapsed_ms = (GLib.get_monotonic_time () - t0) / 1000;
                        assert (elapsed_ms < 3000);
                        done ();
                    }
                });
            });
        } catch (GLib.Error e) {
            error ("Streaming test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_batch_reader () {
        string tmp = TestHelpers.make_temp_dir ("nogit-runner-batch");
        try {
            run_sync_git (tmp, { "init", "-b", "main" });
            FileUtils.set_contents (Path.build_filename (tmp, "a.txt"), "alpha content\n");
            uint8[] bin_data = {
                (uint8) 'b', (uint8) 'e', (uint8) 't', (uint8) 'a',
                0,
                (uint8) 'b', (uint8) 'i', (uint8) 'n', (uint8) 'a', (uint8) 'r', (uint8) 'y'
            };
            FileUtils.set_data (Path.build_filename (tmp, "b.bin"), bin_data);
            run_sync_git (tmp, { "add", "." });
            run_sync_git (tmp, { "commit", "-m", "blobs" });

            var runner = new GitRunner ();
            var batch = runner.open_batch (File.new_for_path (tmp));

            TestAsync.run ((done) => {
                int pending = 3;
                string? a_text = null;
                GLib.Bytes? b_bytes = null;
                bool missing_ok = false;

                batch.read_object.begin ("HEAD:a.txt", null, (o, r) => {
                    try {
                        var bytes = batch.read_object.end (r);
                        a_text = (string) bytes.get_data ();
                        assert (bytes.get_size () == "alpha content\n".length);
                    } catch (GLib.Error e) {
                        done (e);
                        return;
                    }
                    if (--pending == 0) {
                        assert (a_text.has_prefix ("alpha content\n"));
                        assert (b_bytes != null && b_bytes.get_size () == 11);
                        assert (missing_ok);
                        done ();
                    }
                });

                batch.read_object.begin ("HEAD:b.bin", null, (o, r) => {
                    try {
                        b_bytes = batch.read_object.end (r);
                    } catch (GLib.Error e) {
                        done (e);
                        return;
                    }
                    if (--pending == 0) {
                        assert (a_text != null);
                        assert (b_bytes.get_size () == 11);
                        assert (missing_ok);
                        done ();
                    }
                });

                batch.read_object.begin ("HEAD:missing.txt", null, (o, r) => {
                    try {
                        batch.read_object.end (r);
                        done (new GitError.FAILED ("Expected NOT_FOUND"));
                        return;
                    } catch (GLib.Error e) {
                        assert (e is GitError.NOT_FOUND);
                        missing_ok = true;
                    }
                    if (--pending == 0) {
                        assert (a_text != null);
                        assert (b_bytes != null && b_bytes.get_size () == 11);
                        assert (missing_ok);
                        done ();
                    }
                });
            });

        batch.close ();
            assert (!batch.is_open);
        } catch (GLib.Error e) {
            error ("BatchReader test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    private class LineCollector : GLib.Object, GitLineSink {
        public Gee.ArrayList<string> lines = new Gee.ArrayList<string> ();
        public void line (string text) {
            lines.add (text);
        }
    }

    private static void test_stderr_streaming_extra_env_and_remote_errors () {
        // 1. ErrorMapper remote codes
        assert (ErrorMapper.map (128, "fatal: Authentication failed for 'https://x/y.git/'", { "fetch" }) is GitError.AUTH_FAILED);
        assert (ErrorMapper.map (128, "Permission denied (publickey).\nfatal: Could not read from remote repository.", { "fetch" }) is GitError.AUTH_FAILED);
        assert (ErrorMapper.map (128, "Host key verification failed.\nfatal: Could not read from remote repository.", { "fetch" }) is GitError.HOST_KEY);
        assert (ErrorMapper.map (128, "fatal: Could not resolve host: github.com", { "fetch" }) is GitError.NETWORK);
        assert (ErrorMapper.map (128, "fatal: repository 'https://x/missing.git/' not found", { "clone" }) is GitError.REMOTE_NOT_FOUND);
        assert (ErrorMapper.map (128, "fatal: The current branch main has no upstream branch.", { "push" }) is GitError.NO_UPSTREAM);
        assert (ErrorMapper.map (128, "fatal: Not possible to fast-forward, aborting.", { "merge" }) is GitError.NOT_FAST_FORWARD);

        // 2. Debug line masks NOGIT_ASKPASS_TOKEN
        var dbg_opts = new RunOptions ();
        dbg_opts.extra_env = new Gee.HashMap<string, string> ();
        dbg_opts.extra_env.set ("NOGIT_ASKPASS_TOKEN", "super-secret-token-value");
        dbg_opts.extra_env.set ("GIT_ASKPASS", "/usr/libexec/nogit-askpass");
        string dbg_line = GitRunner.format_debug_line ({ "fetch", "origin" }, dbg_opts);
        assert (!("super-secret-token-value" in dbg_line));
        assert ("NOGIT_ASKPASS_TOKEN=***" in dbg_line);

        // 3. stderr_sink splits on \r and \n and extra_env cannot re-introduce GIT_DIR
        string tmp = TestHelpers.make_temp_dir ("nogit-runner-stderr");
        try {
            string script = Path.build_filename (tmp, "fake-git.sh");
            FileUtils.set_contents (
                script,
                "#!/bin/sh\n" +
                "printf 'alpha\\rbeta\\rgamma\\n' >&2\n" +
                "printf 'GIT_DIR=%s\\n' \"$GIT_DIR\"\n" +
                "printf 'TOKEN=%s\\n' \"$NOGIT_ASKPASS_TOKEN\"\n"
            );
            FileUtils.chmod (script, 0755);

            var runner = new GitRunner (script);
            var collector = new LineCollector ();
            var opts = new RunOptions ();
            opts.stderr_sink = collector;
            opts.extra_env = new Gee.HashMap<string, string> ();
            opts.extra_env.set ("GIT_DIR", "/should/be/blocked");
            opts.extra_env.set ("NOGIT_ASKPASS_TOKEN", "tok-123");

            GitResult? res = null;
            TestAsync.run ((done) => {
                runner.run.begin (null, { "status" }, opts, null, (o, r) => {
                    try { res = runner.run.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (res != null);
            assert ("GIT_DIR=\n" in res.stdout_text);
            assert ("TOKEN=tok-123\n" in res.stdout_text);
            assert (collector.lines.size == 3);
            assert (collector.lines.get (0) == "alpha");
            assert (collector.lines.get (1) == "beta");
            assert (collector.lines.get (2) == "gamma");
            assert ("alpha\rbeta\rgamma\n" == res.stderr_text);
        } catch (GLib.Error e) {
            error ("stderr_sink test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    // ProcessLauncher: Windows command-line quoting, environment edits, and a real spawn.
    private static void test_process_launcher () {
        // Each argument must split back exactly as the C runtime / CommandLineToArgvW parse it.
        assert (ProcessLauncher.win32_command_line ({ "C:\\Git\\git.exe", "status" })
            == "\"C:\\Git\\git.exe\" status");
        assert (ProcessLauncher.win32_command_line ({ "g", "" }) == "\"g\" \"\"");
        assert (ProcessLauncher.win32_command_line ({ "g", "a b" }) == "\"g\" \"a b\"");
        assert (ProcessLauncher.win32_command_line ({ "g", "a\"b" }) == "\"g\" \"a\\\"b\"");
        assert (ProcessLauncher.win32_command_line ({ "g", "C:\\dir\\" }) == "\"g\" C:\\dir\\");
        assert (ProcessLauncher.win32_command_line ({ "g", "C:\\my dir\\" }) == "\"g\" \"C:\\my dir\\\\\"");
        assert (ProcessLauncher.win32_command_line ({ "g", "a\\\"b c" }) == "\"g\" \"a\\\\\\\"b c\"");
        assert (ProcessLauncher.win32_command_line ({ "g", "--format=%H%x00" }) == "\"g\" --format=%H%x00");

        var l = new ProcessLauncher (GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE);
        l.setenv ("NOGIT_PL_A", "1", true);
        l.setenv ("NOGIT_PL_A", "2", false);
        assert (l.getenv ("NOGIT_PL_A") == "1");
        l.setenv ("NOGIT_PL_A", "x=y", true);
        assert (l.getenv ("NOGIT_PL_A") == "x=y");
        l.setenv ("NOGIT_PL_AB", "3", true);
        l.unsetenv ("NOGIT_PL_A");
        assert (l.getenv ("NOGIT_PL_A") == null);
        assert (l.getenv ("NOGIT_PL_AB") == "3");

        // A real spawn: environment, working folder, both pipes, exit code.
        string tmp = TestHelpers.make_temp_dir ("nogit-pl-");
        try {
            l.set_cwd (tmp);
#if WINDOWS
            // cmd strips the outer quotes our quoting adds around the script.
            var p = l.spawnv ({ "cmd.exe", "/d", "/c", "echo %NOGIT_PL_AB%^|& cd& echo oops 1>&2& exit 3" });
#else
            var p = l.spawnv ({ "sh", "-c", "printf '%s|\\n%s\\n' \"$NOGIT_PL_AB\" \"$(pwd)\"; echo oops >&2; exit 3" });
#endif
            string? out_s = null;
            string? err_s = null;
            TestAsync.run ((done) => {
                p.communicate_utf8_async.begin (null, (o, r) => {
                    try { p.communicate_utf8_async.end (r, out out_s, out err_s); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            string norm_out = out_s.replace ("\r\n", "\n");
            assert (norm_out.has_prefix ("3|\n"));
            assert (norm_out.substring (3).strip ().ascii_down () == tmp.ascii_down ());
            assert (err_s.replace ("\r\n", "\n").strip () == "oops");
            assert (p.get_if_exited () && p.get_exit_status () == 3 && !p.get_successful ());

            try {
                l.spawnv ({ "nogit-no-such-program-xyz" });
                assert_not_reached ();
            } catch (GLib.Error e) {
                assert (e is GLib.SpawnError.NOENT || e is GLib.IOError.NOT_FOUND);
            }
        } catch (GLib.Error e) {
            error ("process launcher test failed: %s", e.message);
        } finally {
            TestHelpers.remove_tree (tmp);
        }
    }

    private static void test_git_for_windows_launch () {
        string[] installed = {
            "C:\\Program Files\\Git\\mingw64\\bin\\git.exe",
            "D:\\Tools\\GitArm\\clangarm64\\bin\\git.exe",
        };
        GitLaunchFileExists exists = (p) => {
            foreach (unowned string f in installed) {
                if (f == p) {
                    return true;
                }
            }
            return false;
        };

        // cmd\ and bin\ launchers map to the real git with the launcher's PATH and MSYSTEM.
        foreach (unowned string launcher in new string[] {
            "C:\\Program Files\\Git\\cmd\\git.exe",
            "C:\\Program Files\\Git\\bin\\git.exe",
            "C:/Program Files/Git/bin/GIT.EXE",
        }) {
            var l = GitLaunch.for_git_for_windows_launcher (launcher, exists);
            assert (l != null);
            assert (l.exe == "C:\\Program Files\\Git\\mingw64\\bin\\git.exe");
            assert (l.path_prefix == "C:\\Program Files\\Git\\mingw64\\bin;C:\\Program Files\\Git\\usr\\bin");
            assert (l.msystem == "MINGW64");
        }
        var arm = GitLaunch.for_git_for_windows_launcher ("D:\\Tools\\GitArm\\cmd\\git.exe", exists);
        assert (arm != null && arm.msystem == "CLANGARM64");

        // The real git, other gits and other programs are run as given.
        assert (GitLaunch.for_git_for_windows_launcher ("C:\\Program Files\\Git\\mingw64\\bin\\git.exe", exists) == null);
        assert (GitLaunch.for_git_for_windows_launcher ("C:\\scoop\\shims\\git.exe", exists) == null);
        assert (GitLaunch.for_git_for_windows_launcher ("C:\\Program Files\\Git\\cmd\\gitk.exe", exists) == null);
        assert (GitLaunch.for_git_for_windows_launcher ("E:\\NoMingw\\bin\\git.exe", exists) == null);
        assert (GitLaunch.for_git_for_windows_launcher ("git.exe", exists) == null);
        assert (GitLaunch.for_git_for_windows_launcher ("/usr/bin/git", exists) == null);

        // apply() puts the folders in front of PATH and sets MSYSTEM.
        var launch = new GitLaunch ("x", "A;B", "MINGW64");
        var sl = new ProcessLauncher (GLib.SubprocessFlags.NONE);
        sl.setenv ("PATH", "C", true);
        launch.apply (sl);
        assert (sl.getenv ("PATH") == "A;B;C");
        assert (sl.getenv ("MSYSTEM") == "MINGW64");

        // Off Windows, resolve() leaves the command alone.
#if !WINDOWS
        var plain = GitLaunch.resolve ("git");
        assert (plain.exe == "git" && plain.path_prefix == null && plain.msystem == null);
#endif
    }

    public static int main (string[] args) {
        Test.init (ref args);

        Test.add_func ("/git/error_mapper", test_error_mapper);
        Test.add_func ("/git/git_for_windows_launch", test_git_for_windows_launch);
        Test.add_func ("/git/process_launcher", test_process_launcher);
        Test.add_func ("/git/version_and_missing", test_version_and_missing_git);
        Test.add_func ("/git/env_stdin_errors_cap", test_env_isolation_and_stdin_and_errors);
        Test.add_func ("/git/streaming_50k_and_cancel", test_streaming_50k_and_cancellation);
        Test.add_func ("/git/batch_reader", test_batch_reader);
        Test.add_func ("/git/stream_sink_error_stops_git", test_stream_sink_error_stops_git);
        Test.add_func ("/git/stderr_streaming_extra_env_and_remote_errors", test_stderr_streaming_extra_env_and_remote_errors);

        return Test.run ();
    }
}
