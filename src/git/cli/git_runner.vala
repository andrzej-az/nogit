using NoGit.Core;

namespace NoGit.Git {

    public interface GitLineSink : GLib.Object {
        public abstract void line (string text);
    }

    public class RunOptions : GLib.Object {
        public bool optional_locks { get; set; default = false; }
        public uint64 max_output_bytes { get; set; default = 256 * 1024 * 1024; }
        public GLib.Bytes? stdin_bytes { get; set; default = null; }
        /**
         * When stdout exceeds max_output_bytes: false (default) throws GitError.TOO_LARGE;
         * true keeps the first max_output_bytes, stops git and returns a result with
         * `truncated = true` (run() only; used for diffs).
         */
        public bool truncate_at_limit { get; set; default = false; }
        /** GIT_INDEX_FILE for this command (a temporary index), null = the repository's index. */
        public string? index_file { get; set; default = null; }
        /** Optional line sink receiving stderr split on `\r` and `\n` while still capturing full stderr. */
        public GitLineSink? stderr_sink { get; set; default = null; }
        /** Extra environment variables applied after the scrub list (scrubbed keys remain blocked). Empty string sets the variable to "". */
        public Gee.HashMap<string, string>? extra_env { get; set; default = null; }
        /** Environment variables to explicitly unset before spawning. */
        public Gee.List<string>? unset_env { get; set; default = null; }
        /** Optional backpressure controller for long-lived streams (git log). */
        public LogStream? log_stream { get; set; default = null; }
        public int[] ok_exit_codes = {};
    }

    public class GitResult : GLib.Object {
        public int exit_status { get; construct; }
        public GLib.Bytes stdout_bytes { get; construct; }
        public string stderr_text { get; construct; }
        /** stdout was cut at RunOptions.max_output_bytes (see RunOptions.truncate_at_limit). */
        public bool truncated { get; construct; }

        public string stdout_text {
            owned get {
                unowned uint8[] data = stdout_bytes.get_data ();
                if (data.length == 0) {
                    return "";
                }
                return ((string) data).make_valid ((ssize_t) data.length);
            }
        }

        public GitResult (int exit_status, GLib.Bytes stdout_bytes, string stderr_text, bool truncated = false) {
            Object (
                exit_status: exit_status,
                stdout_bytes: stdout_bytes,
                stderr_text: stderr_text,
                truncated: truncated
            );
        }
    }

    /**
     * Async git subprocess runner with environment isolation, streaming, cancellation,
     * output limits, and structured error mapping.
     */
    public class GitRunner : GLib.Object {
        private const uint64 CHUNK_SIZE = 65536;
        private static string[] UNSET_ENV = {
            "GIT_DIR",
            "GIT_WORK_TREE",
            "GIT_INDEX_FILE",
            "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES",
            "GIT_NAMESPACE",
            "GIT_CEILING_DIRECTORIES"
        };

        public string git_path { get; construct; }
        public GitVersion? cached_version { get; private set; default = null; }
        /** The executable and environment that start git_path (see GitLaunch). */
        public GitLaunch launch { get; private set; }

        construct {
            launch = GitLaunch.resolve (git_path);
        }

        public GitRunner (string? git_path = null) {
            string resolved = (git_path != null && git_path != "") ? git_path : default_git_command ();
            Object (git_path: resolved);
        }

        /**
         * The git to run when none is configured: `git` from PATH. On Windows, when PATH has
         * none (Git for Windows installed without its PATH option), also Git for Windows'
         * standard machine-wide and per-user locations.
         */
        public static string default_git_command () {
#if WINDOWS
            if (GLib.Environment.find_program_in_path ("git") != null) {
                return "git";
            }
            string[,] places = {
                { "ProgramW6432", "Git\\cmd\\git.exe" },
                { "ProgramFiles", "Git\\cmd\\git.exe" },
                { "LOCALAPPDATA", "Programs\\Git\\cmd\\git.exe" },
            };
            for (int i = 0; i < places.length[0]; i++) {
                unowned string? base_dir = GLib.Environment.get_variable (places[i, 0]);
                if (base_dir == null || base_dir == "") {
                    continue;
                }
                string candidate = GLib.Path.build_filename (base_dir, places[i, 1]);
                if (GLib.FileUtils.test (candidate, GLib.FileTest.IS_EXECUTABLE)) {
                    return candidate;
                }
            }
#endif
            return "git";
        }

        public static GLib.SubprocessLauncher create_launcher (
            GLib.File? cwd,
            bool need_stdin,
            bool optional_locks
        ) {
            var flags = GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE;
            if (need_stdin) {
                flags |= GLib.SubprocessFlags.STDIN_PIPE;
            }
            var launcher = new GLib.SubprocessLauncher (flags);
            if (cwd != null) {
                string? dir = cwd.get_path ();
                if (dir != null) {
                    launcher.set_cwd (dir);
                }
            }
            foreach (unowned string key in UNSET_ENV) {
                launcher.unsetenv (key);
            }
            launcher.setenv ("LC_ALL", "C", true);
            launcher.setenv ("LANGUAGE", "", true);
            launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
            if (!optional_locks) {
                launcher.setenv ("GIT_OPTIONAL_LOCKS", "0", true);
            }
            launcher.setenv ("GIT_PAGER", "cat", true);
            launcher.setenv ("PAGER", "cat", true);
            launcher.setenv ("GIT_EDITOR", ":", true);
            launcher.setenv ("GIT_SEQUENCE_EDITOR", ":", true);
            return launcher;
        }

        private static bool is_scrubbed_env_key (string key) {
            foreach (unowned string k in UNSET_ENV) {
                if (k == key) {
                    return true;
                }
            }
            return false;
        }

        private static void apply_extra_env (GLib.SubprocessLauncher launcher, RunOptions opts) {
            if (opts.index_file != null) {
                launcher.setenv ("GIT_INDEX_FILE", opts.index_file, true);
            }
            if (opts.unset_env != null) {
                foreach (string key in opts.unset_env) {
                    if (!is_scrubbed_env_key (key)) {
                        launcher.unsetenv (key);
                    }
                }
            }
            if (opts.extra_env != null) {
                foreach (var entry in opts.extra_env.entries) {
                    if (is_scrubbed_env_key (entry.key)) {
                        continue;
                    }
                    launcher.setenv (entry.key, entry.value, true);
                }
            }
        }

        public async GitVersion version (GLib.Cancellable? c = null) throws Error {
            if (cached_version != null) {
                return cached_version;
            }
            var opts = new RunOptions ();
            string[] argv = { launch.exe, "version" };
            var res = yield exec_raw (null, argv, new string[] { "version" }, opts, c);
            GitVersion? parsed = GitVersion.parse (res.stdout_text);
            if (parsed == null) {
                throw new GitError.PARSE ("Unable to parse git version output: '%s'", res.stdout_text.strip ());
            }
            cached_version = parsed;
            return cached_version;
        }

        public async void ensure_supported (GLib.Cancellable? c = null) throws Error {
            GitVersion ver = yield version (c);
            GitVersion? min = GitVersion.parse (MIN_GIT_VERSION);
            if (min == null) {
                throw new GitError.PARSE ("Invalid MIN_GIT_VERSION constant: %s", MIN_GIT_VERSION);
            }
            if (!ver.at_least (min.major, min.minor, min.patch)) {
                throw new GitError.UNSUPPORTED_VERSION (
                    "Git %s is older than required minimum %s",
                    ver.to_string (),
                    min.to_string ()
                );
            }
        }

        public async GitResult run (
            GLib.File? cwd,
            string[] args,
            RunOptions? opts = null,
            GLib.Cancellable? c = null
        ) throws Error {
            RunOptions effective = opts ?? new RunOptions ();
            string[] argv = build_argv (args);
            string[] owned_args = copy_args (args);
            return yield exec_raw (cwd, argv, owned_args, effective, c);
        }

        public async void stream (
            GLib.File? cwd,
            string[] args,
            uint8 delimiter,
            RecordSink sink,
            RunOptions? opts = null,
            GLib.Cancellable? c = null
        ) throws Error {
            RunOptions effective = opts ?? new RunOptions ();
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            string[] owned_args = copy_args (args);
            string[] argv = build_argv (owned_args);
            int64 t0 = GLib.get_monotonic_time ();
            var launcher = create_launcher (cwd, effective.stdin_bytes != null, effective.optional_locks);
            launch.apply (launcher);
            apply_extra_env (launcher, effective);
            GLib.Subprocess proc;
            try {
                proc = launcher.spawnv (argv);
            } catch (GLib.Error e) {
                throw ErrorMapper.map_spawn_error (e, git_path);
            }

            var cancel_state = new CancelWatch (proc, c);
            var io = new ProcessIo (proc, effective, c, delimiter, sink);
            int exit_code = 0;

            try {
                yield io.run ();
                yield proc.wait_async (null);
                exit_code = proc.get_if_exited () ? proc.get_exit_status () : -1;
            } finally {
                cancel_state.cleanup ();
            }

            log_debug (owned_args, exit_code, t0, effective);

            if (c != null && c.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Operation cancelled");
            }
            if (io.op_error != null) {
                throw io.op_error;
            }
            if (!is_ok_exit (exit_code, effective)) {
                throw ErrorMapper.map (exit_code, io.stderr_text, owned_args);
            }
        }

        public BatchReader open_batch (GLib.File cwd) throws GitError {
            return new BatchReader (git_path, cwd, launch);
        }

        private static string[] copy_args (string[] args) {
            var copy = new string[args.length];
            for (int i = 0; i < args.length; i++) {
                copy[i] = args[i];
            }
            return copy;
        }

        private string[] build_argv (string[] args) {
            var arr = new string[8 + args.length];
            arr[0] = launch.exe;
            arr[1] = "--no-pager";
            arr[2] = "-c";
            arr[3] = "core.quotepath=off";
            arr[4] = "-c";
            arr[5] = "color.ui=false";
            arr[6] = "-c";
            arr[7] = "log.showSignature=false";
            for (int i = 0; i < args.length; i++) {
                arr[8 + i] = args[i];
            }
            return arr;
        }

        private async GitResult exec_raw (
            GLib.File? cwd,
            string[] argv,
            string[] display_args,
            RunOptions opts,
            GLib.Cancellable? c
        ) throws Error {
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            string[] owned_display = copy_args (display_args);
            int64 t0 = GLib.get_monotonic_time ();
            var launcher = create_launcher (cwd, opts.stdin_bytes != null, opts.optional_locks);
            launch.apply (launcher);
            apply_extra_env (launcher, opts);
            GLib.Subprocess proc;
            try {
                proc = launcher.spawnv (argv);
            } catch (GLib.Error e) {
                throw ErrorMapper.map_spawn_error (e, git_path);
            }

            var cancel_state = new CancelWatch (proc, c);
            var io = new ProcessIo (proc, opts, c, 0, null);
            int exit_code = 0;

            try {
                yield io.run ();
                yield proc.wait_async (null);
                exit_code = proc.get_if_exited () ? proc.get_exit_status () : -1;
            } finally {
                cancel_state.cleanup ();
            }

            log_debug (owned_display, exit_code, t0, opts);

            if (c != null && c.is_cancelled ()) {
                throw new GLib.IOError.CANCELLED ("Operation cancelled");
            }
            if (io.op_error != null) {
                throw io.op_error;
            }
            // A truncated run was stopped by us, so its exit status says nothing about success.
            if (!io.truncated && !is_ok_exit (exit_code, opts)) {
                throw ErrorMapper.map (exit_code, io.stderr_text, owned_display);
            }
            return new GitResult (exit_code, io.stdout_bytes ?? new GLib.Bytes ({}), io.stderr_text, io.truncated);
        }

        private static bool is_ok_exit (int exit_code, RunOptions opts) {
            if (opts.ok_exit_codes.length == 0) {
                return exit_code == 0;
            }
            foreach (int ok in opts.ok_exit_codes) {
                if (exit_code == ok) {
                    return true;
                }
            }
            return false;
        }

        public static string format_debug_line (string[] args, RunOptions? opts = null) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < args.length; i++) {
                if (i > 0) {
                    sb.append_c (' ');
                }
                sb.append (args[i]);
            }
            if (opts != null && opts.extra_env != null && opts.extra_env.size > 0) {
                sb.append (" [env:");
                foreach (var entry in opts.extra_env.entries) {
                    string val = (entry.key == "NOGIT_ASKPASS_TOKEN") ? "***" : entry.value;
                    sb.append_printf (" %s=%s", entry.key, val);
                }
                sb.append_c (']');
            }
            return sb.str;
        }

        private static void log_debug (string[] args, int exit_code, int64 start_us, RunOptions? opts = null) {
            unowned string? dbg = GLib.Environment.get_variable ("NOGIT_DEBUG");
            if (dbg != null && "git" in dbg) {
                double ms = (GLib.get_monotonic_time () - start_us) / 1000.0;
                GLib.debug ("git %s -> exit %d (%.1f ms)", format_debug_line (args, opts), exit_code, ms);
            }
        }

        private static async void write_stdin_async (
            GLib.OutputStream? stdin_pipe,
            GLib.Bytes data,
            GLib.Cancellable? c
        ) throws Error {
            if (stdin_pipe == null) {
                return;
            }
            try {
                if (data.get_size () > 0) {
                    size_t written;
                    yield stdin_pipe.write_all_async (data.get_data (), GLib.Priority.DEFAULT, c, out written);
                }
            } catch (GLib.IOError.BROKEN_PIPE e) {
                // Process closed stdin early (e.g. failed before reading input); let exit_code + stderr report it.
            } finally {
                try {
                    yield stdin_pipe.close_async (GLib.Priority.DEFAULT, null);
                } catch (GLib.Error e) {
                    // ignore close error on broken pipe
                }
            }
        }

        private static async string read_stderr_async (
            GLib.InputStream? stream,
            GitLineSink? line_sink,
            GLib.Cancellable? c
        ) throws Error {
            if (stream == null) {
                return "";
            }
            var acc = new GLib.ByteArray ();
            var line_buf = (line_sink != null) ? new GLib.ByteArray () : null;
            var buf = new uint8[4096];
            while (true) {
                ssize_t n = yield stream.read_async (buf, GLib.Priority.DEFAULT, c);
                if (n <= 0) {
                    break;
                }
                unowned uint8[] slice = buf[0:n];
                acc.append (slice);
                if (line_sink != null && line_buf != null) {
                    for (ssize_t i = 0; i < n; i++) {
                        uint8 b = slice[i];
                        if (b == '\r' || b == '\n') {
                            if (line_buf.len > 0) {
                                string txt = ((string) line_buf.data).make_valid ((ssize_t) line_buf.len);
                                line_buf.set_size (0);
                                line_sink.line (txt);
                            }
                        } else {
                            line_buf.append ({ b });
                        }
                    }
                }
            }
            if (line_sink != null && line_buf != null && line_buf.len > 0) {
                string txt = ((string) line_buf.data).make_valid ((ssize_t) line_buf.len);
                line_buf.set_size (0);
                line_sink.line (txt);
            }
            if (acc.len == 0) {
                return "";
            }
            return ((string) acc.data).make_valid ((ssize_t) acc.len);
        }

        private static async GLib.Bytes read_all_bytes_async (
            GLib.InputStream? stream,
            uint64 max_output_bytes,
            bool truncate_at_limit,
            GLib.Cancellable? c,
            out bool truncated
        ) throws Error {
            truncated = false;
            if (stream == null) {
                return new GLib.Bytes ({});
            }
            var acc = new GLib.ByteArray ();
            var buf = new uint8[CHUNK_SIZE];
            while (true) {
                ssize_t n = yield stream.read_async (buf, GLib.Priority.DEFAULT, c);
                if (n <= 0) {
                    break;
                }
                if (max_output_bytes > 0 && (uint64) acc.len + (uint64) n > max_output_bytes) {
                    if (!truncate_at_limit) {
                        throw new GitError.TOO_LARGE (
                            "Git output exceeded limit of %" + uint64.FORMAT + " bytes",
                            max_output_bytes
                        );
                    }
                    ssize_t keep = (ssize_t) (max_output_bytes - (uint64) acc.len);
                    if (keep > 0) {
                        unowned uint8[] head = buf[0:keep];
                        acc.append (head);
                    }
                    truncated = true;
                    break;
                }
                unowned uint8[] slice = buf[0:n];
                acc.append (slice);
            }
            return GLib.ByteArray.free_to_bytes ((owned) acc);
        }

        /*
         * Drives stdin/stdout/stderr of one git process. All pipe I/O uses an internal
         * cancellable (`io_cancel`), cancelled when the caller cancels or when we abort: an error
         * on stdout (output cap, sink error) or truncation. Aborting kills git and stops waiting
         * for the pipes, because a child of git (hook, helper, or a shell's subprocess) may keep
         * them open after git itself has died.
         */
        private class ProcessIo : GLib.Object {
            private GLib.Subprocess proc;
            private RunOptions opts;
            private GLib.Cancellable? cancellable;
            private GLib.Cancellable io_cancel = new GLib.Cancellable ();
            private ulong external_handler = 0;
            private bool aborted = false;
            private uint8 delimiter;
            private RecordSink? sink;
            private int remaining = 0;
            private GLib.SourceFunc? resume = null;

            public GLib.Bytes? stdout_bytes = null;
            public bool truncated = false;
            public string stderr_text = "";
            public GLib.Error? op_error = null;

            public ProcessIo (
                GLib.Subprocess proc,
                RunOptions opts,
                GLib.Cancellable? cancellable,
                uint8 delimiter,
                RecordSink? sink
            ) {
                this.proc = proc;
                this.opts = opts;
                this.cancellable = cancellable;
                this.delimiter = delimiter;
                this.sink = sink;
            }

            public async void run () {
                remaining = 2 + (opts.stdin_bytes != null ? 1 : 0);
                resume = run.callback;
                if (cancellable != null) {
                    external_handler = cancellable.connect (on_external_cancel);
                }
                start_io ();
                if (remaining > 0) {
                    yield;
                }
                if (cancellable != null && external_handler != 0) {
                    cancellable.disconnect (external_handler);
                    external_handler = 0;
                }
            }

            private void on_external_cancel () {
                io_cancel.cancel ();
            }

            private void abort () {
                if (aborted) {
                    return;
                }
                aborted = true;
                proc.force_exit ();
                io_cancel.cancel ();
            }

            private void start_io () {
                if (opts.stdin_bytes != null) {
                    write_stdin_async.begin (proc.get_stdin_pipe (), opts.stdin_bytes, io_cancel, on_stdin_done);
                }
                read_stderr_async.begin (proc.get_stderr_pipe (), opts.stderr_sink, io_cancel, on_stderr_done);
                if (sink != null) {
                    RecordReader.read_all.begin (
                        proc.get_stdout_pipe (),
                        delimiter,
                        sink,
                        opts.max_output_bytes,
                        io_cancel,
                        opts.log_stream,
                        on_stream_done
                    );
                } else {
                    read_all_bytes_async.begin (
                        proc.get_stdout_pipe (),
                        opts.max_output_bytes,
                        opts.truncate_at_limit,
                        io_cancel,
                        on_stdout_bytes_done
                    );
                }
            }

            private void on_stdin_done (GLib.Object? o, GLib.AsyncResult r) {
                try {
                    write_stdin_async.end (r);
                } catch (GLib.Error e) {
                    record_secondary_error (e);
                }
                finish_one ();
            }

            private void on_stderr_done (GLib.Object? o, GLib.AsyncResult r) {
                try {
                    stderr_text = read_stderr_async.end (r);
                } catch (GLib.Error e) {
                    record_secondary_error (e);
                }
                finish_one ();
            }

            private void on_stream_done (GLib.Object? o, GLib.AsyncResult r) {
                try {
                    RecordReader.read_all.end (r);
                } catch (GLib.Error e) {
                    record_error (e);
                    // Only SIGKILL immediately on output cap or sink failure; external
                    // cancellation lets CancelWatch's SIGTERM (+ 2s SIGKILL fallback) let git
                    // unlink lockfiles (such as .git/index.lock) before exiting.
                    if (!(e is GLib.IOError.CANCELLED && cancellable != null && cancellable.is_cancelled ())) {
                        abort ();
                    }
                }
                finish_one ();
            }

            private void on_stdout_bytes_done (GLib.Object? o, GLib.AsyncResult r) {
                try {
                    stdout_bytes = read_all_bytes_async.end (r, out truncated);
                    if (truncated) {
                        abort ();   // stop reading; git must not block on the pipe
                    }
                } catch (GLib.Error e) {
                    record_error (e);
                    if (!(e is GLib.IOError.CANCELLED && cancellable != null && cancellable.is_cancelled ())) {
                        abort ();
                    }
                }
                finish_one ();
            }

            /* stdin/stderr errors caused by our own abort are expected, not failures. */
            private void record_secondary_error (GLib.Error e) {
                if (aborted && e is GLib.IOError.CANCELLED) {
                    return;
                }
                record_error (e);
            }

            private void record_error (GLib.Error e) {
                if (op_error == null) {
                    op_error = e;
                }
            }

            private void finish_one () {
                remaining--;
                if (remaining == 0 && resume != null) {
                    var cb = (owned) resume;
                    resume = null;
                    cb ();
                }
            }
        }

        private class CancelWatch : GLib.Object {
            private GLib.Subprocess proc;
            private GLib.Cancellable? cancellable;
            private ulong handler_id = 0;
            private GLib.TimeoutSource? kill_timer_src = null;
            private GLib.MainContext main_ctx;

            public CancelWatch (GLib.Subprocess proc, GLib.Cancellable? cancellable) {
                this.proc = proc;
                this.cancellable = cancellable;
                this.main_ctx = GLib.MainContext.ref_thread_default ();
                if (cancellable != null) {
                    handler_id = cancellable.connect (on_cancelled);
                }
            }

            private void on_cancelled () {
#if WINDOWS
                // No SIGTERM on Windows: TerminateProcess right away.
                proc.force_exit ();
#else
                proc.send_signal (15);
                var src = new GLib.TimeoutSource (2000);
                src.set_callback (() => {
                    kill_timer_src = null;
                    proc.force_exit ();
                    return GLib.Source.REMOVE;
                });
                kill_timer_src = src;
                src.attach (main_ctx);
#endif
            }

            public void cleanup () {
                if (cancellable != null && handler_id != 0) {
                    cancellable.disconnect (handler_id);
                    handler_id = 0;
                }
                if (kill_timer_src != null) {
                    kill_timer_src.destroy ();
                    kill_timer_src = null;
                }
            }
        }
    }
}
