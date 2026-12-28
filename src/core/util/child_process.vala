namespace NoGit.Core {

    /**
     * Starts child processes: a GLib.SubprocessLauncher with the subset of its API NoGit uses.
     *
     * On Windows it does not use GSubprocess. GLib starts children of a GUI program through
     * gspawn-win64-helper.exe, which gives every console program (git, ssh, hooks) a console
     * window of its own, so one flashes up for each git command. win32_spawn.c starts the child
     * with CREATE_NO_WINDOW instead. Elsewhere this wraps GLib.SubprocessLauncher.
     *
     * Only STDIN_PIPE, STDOUT_PIPE and STDERR_PIPE are honoured; on Windows a stream without a
     * pipe is the NUL device.
     */
    public class ProcessLauncher : GLib.Object {
        private GLib.SubprocessFlags flags;
        private string? cwd = null;
        private Gee.ArrayList<string> env = new Gee.ArrayList<string> ();

        public ProcessLauncher (GLib.SubprocessFlags flags) {
            this.flags = flags;
            foreach (string entry in GLib.Environ.get ()) {
                env.add (entry);
            }
        }

        public void set_cwd (string cwd) {
            this.cwd = cwd;
        }

        /** The child's value of `name`, or null. Names ignore case on Windows, as Windows does. */
        public string? getenv (string name) {
            int i = find_env (name);
            if (i < 0) {
                return null;
            }
            string entry = env[i];
            return entry.substring (name.length + 1);
        }

        public void setenv (string name, string value, bool overwrite) {
            if (find_env (name) >= 0) {
                if (!overwrite) {
                    return;
                }
                unsetenv (name);
            }
            env.add (name + "=" + value);
        }

        public void unsetenv (string name) {
            int i;
            while ((i = find_env (name)) >= 0) {
                env.remove_at (i);
            }
        }

        /** The child's environment, as "NAME=value" strings (NULL-terminated, unlike Gee's to_array). */
        public string[] get_environ () {
            string[] result = {};
            foreach (string entry in env) {
                result += entry;
            }
            return result;
        }

        private int find_env (string name) {
            for (int i = 0; i < env.size; i++) {
                string entry = env[i];
                // Skip the first character: Windows keeps entries such as "=C:=C:\dir".
                int eq = entry.index_of_char ('=', 1);
                if (eq != name.length) {
                    continue;
                }
#if WINDOWS
                if (entry.substring (0, eq).ascii_casecmp (name) == 0) {
                    return i;
                }
#else
                if (entry.has_prefix (name)) {
                    return i;
                }
#endif
            }
            return -1;
        }

        public ChildProcess spawnv (string[] argv) throws GLib.Error {
            if (argv.length == 0) {
                throw new GLib.SpawnError.FAILED ("No program to run");
            }
#if WINDOWS
            string exe = find_program (argv[0]);
            string cmdline = win32_command_line (argv);
            string[] envp = get_environ ();
            uint pid;
            GLib.OutputStream? stdin_pipe;
            GLib.InputStream? stdout_pipe;
            GLib.InputStream? stderr_pipe;
            void* process = win32_spawn (
                exe, cmdline, envp, cwd,
                GLib.SubprocessFlags.STDIN_PIPE in flags,
                GLib.SubprocessFlags.STDOUT_PIPE in flags,
                GLib.SubprocessFlags.STDERR_PIPE in flags,
                out pid, out stdin_pipe, out stdout_pipe, out stderr_pipe
            );
            return new ChildProcess.win32 (process, pid, stdin_pipe, stdout_pipe, stderr_pipe);
#else
            var launcher = new GLib.SubprocessLauncher (flags);
            launcher.set_environ (get_environ ());
            if (cwd != null) {
                launcher.set_cwd (cwd);
            }
            return new ChildProcess.wrap (launcher.spawnv (argv));
#endif
        }

        /**
         * `argv` as one Windows command line, quoted the way the C runtime's argument parser
         * (and CommandLineToArgvW) splits it back. Pure, so tests run it anywhere.
         */
        public static string win32_command_line (string[] argv) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < argv.length; i++) {
                if (i > 0) {
                    sb.append_c (' ');
                }
                if (i == 0) {
                    // The program name ends at the next quote; backslashes are not escapes.
                    sb.append_c ('"');
                    sb.append (argv[0]);
                    sb.append_c ('"');
                } else {
                    append_quoted_arg (sb, argv[i]);
                }
            }
            return sb.str;
        }

        private static void append_quoted_arg (GLib.StringBuilder sb, string arg) {
            bool needs_quotes = arg == "";
            for (int i = 0; i < arg.length && !needs_quotes; i++) {
                char ch = arg[i];
                needs_quotes = ch == ' ' || ch == '\t' || ch == '\n' || ch == '\v' || ch == '"';
            }
            if (!needs_quotes) {
                sb.append (arg);
                return;
            }
            sb.append_c ('"');
            int pos = 0;
            while (true) {
                int backslashes = 0;
                while (pos < arg.length && arg[pos] == '\\') {
                    pos++;
                    backslashes++;
                }
                if (pos >= arg.length) {
                    // Double them, so the closing quote stays a quote.
                    append_backslashes (sb, backslashes * 2);
                    break;
                }
                if (arg[pos] == '"') {
                    append_backslashes (sb, backslashes * 2 + 1);
                    sb.append_c ('"');
                } else {
                    append_backslashes (sb, backslashes);
                    sb.append_c (arg[pos]);
                }
                pos++;
            }
            sb.append_c ('"');
        }

        private static void append_backslashes (GLib.StringBuilder sb, int n) {
            for (int i = 0; i < n; i++) {
                sb.append_c ('\\');
            }
        }

#if WINDOWS
        /* Defined in win32_spawn.c. */
        [CCode (cname = "nogit_win32_spawn")]
        private static extern void* win32_spawn (
            string exe,
            string cmdline,
            string[] envp,
            string? cwd,
            bool pipe_stdin,
            bool pipe_stdout,
            bool pipe_stderr,
            out uint pid,
            out GLib.OutputStream? stdin_pipe,
            out GLib.InputStream? stdout_pipe,
            out GLib.InputStream? stderr_pipe
        ) throws GLib.Error;

        /*
         * `program` as a full path: as it is when it names a folder, else looked up in the
         * child's PATH (then NoGit's), trying it as given and with ".exe".
         */
        private string find_program (string program) throws GLib.SpawnError {
            if ("\\" in program || "/" in program) {
                return program;
            }
            string? path = getenv ("PATH");
            if (path != null) {
                foreach (string dir in path.split (";")) {
                    if (dir == "") {
                        continue;
                    }
                    foreach (string name in new string[] { program, program + ".exe" }) {
                        string candidate = GLib.Path.build_filename (dir, name);
                        if (GLib.FileUtils.test (candidate, GLib.FileTest.IS_REGULAR)) {
                            return candidate;
                        }
                    }
                }
            }
            string? found = GLib.Environment.find_program_in_path (program);
            if (found == null) {
                throw new GLib.SpawnError.NOENT ("Failed to find program “%s”", program);
            }
            return found;
        }
#endif
    }

    /**
     * A running child process from ProcessLauncher: the subset of GLib.Subprocess NoGit uses.
     */
    public class ChildProcess : GLib.Object {
        private GLib.OutputStream? stdin_pipe = null;
        private GLib.InputStream? stdout_pipe = null;
        private GLib.InputStream? stderr_pipe = null;

#if WINDOWS
        private void* process = null;
        private uint pid = 0;
        private bool exited = false;
        private int exit_code = -1;
        private Gee.ArrayList<Waiter> waiters = new Gee.ArrayList<Waiter> ();

        private delegate void Win32ExitFunc (int exit_code);

        [CCode (cname = "nogit_win32_watch_exit")]
        private static extern uint win32_watch_exit (void* process, GLib.MainContext? context, owned Win32ExitFunc func);
        [CCode (cname = "nogit_win32_process_wait")]
        private static extern int win32_process_wait (void* process);
        [CCode (cname = "nogit_win32_process_terminate")]
        private static extern bool win32_process_terminate (void* process);
        [CCode (cname = "nogit_win32_process_close")]
        private static extern void win32_process_close (void* process);

        /* One wait_async call: resumed once, by the exit or by its cancellable. */
        private class Waiter {
            private GLib.SourceFunc? resume;

            public Waiter (owned GLib.SourceFunc resume) {
                this.resume = (owned) resume;
            }

            public void fire () {
                if (resume == null) {
                    return;
                }
                var cb = (owned) resume;
                resume = null;
                var src = new GLib.IdleSource ();
                src.set_callback ((owned) cb);
                src.attach (GLib.MainContext.ref_thread_default ());
            }
        }

        internal ChildProcess.win32 (
            void* process,
            uint pid,
            GLib.OutputStream? stdin_pipe,
            GLib.InputStream? stdout_pipe,
            GLib.InputStream? stderr_pipe
        ) {
            this.process = process;
            this.pid = pid;
            this.stdin_pipe = stdin_pipe;
            this.stdout_pipe = stdout_pipe;
            this.stderr_pipe = stderr_pipe;
            // The watch holds a reference until the process ends, so the handle outlives it.
            win32_watch_exit (process, GLib.MainContext.ref_thread_default (), on_exit);
        }

        private void on_exit (int code) {
            exit_code = code;
            exited = true;
            var pending = waiters;
            waiters = new Gee.ArrayList<Waiter> ();
            foreach (var w in pending) {
                w.fire ();
            }
        }

        ~ChildProcess () {
            win32_process_close (process);
        }
#else
        private GLib.Subprocess proc;

        internal ChildProcess.wrap (GLib.Subprocess proc) {
            this.proc = proc;
            this.stdin_pipe = proc.get_stdin_pipe ();
            this.stdout_pipe = proc.get_stdout_pipe ();
            this.stderr_pipe = proc.get_stderr_pipe ();
        }
#endif

        public unowned GLib.OutputStream? get_stdin_pipe () {
            return stdin_pipe;
        }

        public unowned GLib.InputStream? get_stdout_pipe () {
            return stdout_pipe;
        }

        public unowned GLib.InputStream? get_stderr_pipe () {
            return stderr_pipe;
        }

        public string? get_identifier () {
#if WINDOWS
            return exited ? null : pid.to_string ();
#else
            return proc.get_identifier ();
#endif
        }

        /** Waits for the process to end; throws IOError.CANCELLED when `c` is cancelled first. */
        public async bool wait_async (GLib.Cancellable? c = null) throws GLib.Error {
#if WINDOWS
            if (c != null) {
                c.set_error_if_cancelled ();
            }
            if (exited) {
                return true;
            }
            var waiter = new Waiter (wait_async.callback);
            waiters.add (waiter);
            ulong handler = 0;
            if (c != null) {
                handler = c.connect (() => {
                    waiter.fire ();
                });
            }
            yield;
            if (c != null) {
                c.disconnect (handler);
            }
            if (!exited) {
                waiters.remove (waiter);
                c.set_error_if_cancelled ();
            }
            return true;
#else
            return yield proc.wait_async (c);
#endif
        }

        /** Whether the process ended by exiting (not by a signal). Only meaningful once it has ended. */
        public bool get_if_exited () {
#if WINDOWS
            return exited;
#else
            return proc.get_if_exited ();
#endif
        }

        public int get_exit_status () {
#if WINDOWS
            return exit_code;
#else
            return proc.get_exit_status ();
#endif
        }

        public bool get_successful () {
            return get_if_exited () && get_exit_status () == 0;
        }

        /** Kills the process (SIGKILL, TerminateProcess on Windows). */
        public void force_exit () {
#if WINDOWS
            if (!exited) {
                win32_process_terminate (process);
            }
#else
            proc.force_exit ();
#endif
        }

#if !WINDOWS
        public void send_signal (int signal_num) {
            proc.send_signal (signal_num);
        }
#endif

        /**
         * Reads stdout and stderr to their end, then waits for the process to end. A stream
         * that is not a pipe comes back as null.
         */
        public async void communicate_utf8_async (
            GLib.Cancellable? c,
            out string? stdout_buf,
            out string? stderr_buf
        ) throws GLib.Error {
#if WINDOWS
            stdout_buf = null;
            stderr_buf = null;
            GLib.MemoryOutputStream? out_mem = null;
            GLib.MemoryOutputStream? err_mem = null;
            GLib.Error? failure = null;
            int pending = 0;
            GLib.SourceFunc resume = communicate_utf8_async.callback;
            GLib.AsyncReadyCallback done = (o, r) => {
                try {
                    ((GLib.OutputStream) o).splice_async.end (r);
                } catch (GLib.Error e) {
                    if (failure == null) {
                        failure = e;
                    }
                }
                if (--pending == 0) {
                    resume ();
                }
            };
            var splice_flags = GLib.OutputStreamSpliceFlags.CLOSE_SOURCE | GLib.OutputStreamSpliceFlags.CLOSE_TARGET;
            if (stdout_pipe != null) {
                pending++;
                out_mem = new GLib.MemoryOutputStream.resizable ();
                out_mem.splice_async.begin (stdout_pipe, splice_flags, GLib.Priority.DEFAULT, c, done);
            }
            if (stderr_pipe != null) {
                pending++;
                err_mem = new GLib.MemoryOutputStream.resizable ();
                err_mem.splice_async.begin (stderr_pipe, splice_flags, GLib.Priority.DEFAULT, c, done);
            }
            if (pending > 0) {
                yield;
            }
            if (failure != null) {
                throw failure;
            }
            yield wait_async (c);
            stdout_buf = memory_text (out_mem);
            stderr_buf = memory_text (err_mem);
#else
            yield proc.communicate_utf8_async (null, c, out stdout_buf, out stderr_buf);
#endif
        }

        /**
         * Blocking: reads stdout and stderr to their end, then waits for the process to end.
         * For worker threads; never call it on the main thread.
         */
        public void communicate (out GLib.Bytes? stdout_buf, out GLib.Bytes? stderr_buf) throws GLib.Error {
#if WINDOWS
            stdout_buf = null;
            stderr_buf = null;
            GLib.Thread<GLib.Bytes?>? err_thread = null;
            if (stderr_pipe != null) {
                // Drain stderr alongside stdout, so a child filling one pipe never blocks.
                var err_stream = stderr_pipe;
                err_thread = new GLib.Thread<GLib.Bytes?> ("nogit-stderr", () => {
                    try {
                        return read_all_bytes (err_stream);
                    } catch (GLib.Error e) {
                        return null;
                    }
                });
            }
            GLib.Error? failure = null;
            if (stdout_pipe != null) {
                try {
                    stdout_buf = read_all_bytes (stdout_pipe);
                } catch (GLib.Error e) {
                    failure = e;
                }
            }
            if (err_thread != null) {
                stderr_buf = err_thread.join ();
            }
            if (failure != null) {
                throw failure;
            }
            exit_code = win32_process_wait (process);
            exited = true;
#else
            proc.communicate (null, null, out stdout_buf, out stderr_buf);
#endif
        }

#if WINDOWS
        private static GLib.Bytes read_all_bytes (GLib.InputStream stream) throws GLib.Error {
            var mem = new GLib.MemoryOutputStream.resizable ();
            mem.splice (stream, GLib.OutputStreamSpliceFlags.CLOSE_SOURCE | GLib.OutputStreamSpliceFlags.CLOSE_TARGET, null);
            return mem.steal_as_bytes ();
        }

        private static string? memory_text (GLib.MemoryOutputStream? mem) {
            if (mem == null) {
                return null;
            }
            GLib.Bytes bytes = mem.steal_as_bytes ();
            unowned uint8[] data = bytes.get_data ();
            if (data.length == 0) {
                return "";
            }
            return ((string) data).make_valid ((ssize_t) data.length);
        }
#endif
    }
}
