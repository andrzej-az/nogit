using NoGit.Core;

namespace NoGit.Services {

    /**
     * Manages one spawned agent subprocess with:
     * - process-group isolation (setpgid 0,0) and SIGINT -> SIGTERM -> SIGKILL escalation
     *   (on Windows: a Job Object, terminated as a whole on stop),
     * - strict environment scrubbing (NOGIT_*, *_ASKPASS, GIT_*EDITOR),
     * - non-blocking async stdout NDJSON line reading (offloading >64 KiB lines to worker thread),
     * - bounded 64 KiB stderr ring buffer.
     */
    public class AgentProcess : GLib.Object {
        public const int LARGE_LINE_THRESHOLD_BYTES = 65536;
        public const int STDERR_RING_MAX_BYTES = 65536;

        public uint stop_int_ms { get; set; default = 3000; }
        public uint stop_term_ms { get; set; default = 10000; }

        public bool running { get; private set; default = false; }
        public int pid { get; private set; default = 0; }
        public int exit_status { get; private set; default = 0; }
        public string? provider_session_id { get; private set; default = null; }

        public signal void event_received (AgentEvent ev);
        public signal void raw_line_received (string raw_line);
        public signal void exited (int status, string stderr_tail);

        private AgentProvider provider;
        private AgentRunRequest req;
        private string? resolved_binary;
        private GLib.Subprocess? proc = null;
        private GLib.DataInputStream? stdout_dis = null;
        private GLib.DataOutputStream? stdin_dos = null;
        private GLib.InputStream? stderr_is = null;
        private GLib.ByteArray stderr_ring = new GLib.ByteArray ();
        private GLib.Cancellable? io_cancel = null;
        private bool stop_requested = false;
        private uint stop_sig = 0;
        private int pending_streams = 0;
        private int active_turns = 0;
        private bool wait_done = false;
        private Gee.ArrayList<string> stdin_queue = new Gee.ArrayList<string> ();
        private bool stdin_writing = false;
        private bool stdin_close_requested = false;
#if WINDOWS
        /* Job Object holding the agent and everything it starts (win32_job.c); null if none. */
        private void* job = null;

        [CCode (cname = "nogit_win32_job_attach")]
        private static extern void* win32_job_attach (int pid);
        [CCode (cname = "nogit_win32_job_terminate")]
        private static extern bool win32_job_terminate (void* job, uint exit_code);
        [CCode (cname = "nogit_win32_job_close")]
        private static extern void win32_job_close (void* job);
#endif

        public AgentProcess (
            AgentProvider provider,
            AgentRunRequest req,
            string? resolved_binary = null
        ) {
            this.provider = provider;
            this.req = req;
            this.resolved_binary = resolved_binary;
        }

        public static bool is_scrubbed_key (string key) {
            if (key.has_prefix ("NOGIT_")) {
                return true;
            }
            switch (key) {
                case "GIT_ASKPASS":
                case "SSH_ASKPASS":
                case "SSH_ASKPASS_REQUIRE":
                case "GIT_EDITOR":
                case "GIT_SEQUENCE_EDITOR":
                    return true;
                default:
                    return false;
            }
        }

        public static GLib.SubprocessLauncher build_scrubbed_launcher (
            AgentProvider provider,
            AgentRunRequest req,
            bool want_stdin
        ) {
            var flags = GLib.SubprocessFlags.STDOUT_PIPE | GLib.SubprocessFlags.STDERR_PIPE;
            if (want_stdin) {
                flags |= GLib.SubprocessFlags.STDIN_PIPE;
            }
            var launcher = new GLib.SubprocessLauncher (flags);
            if (req.working_dir != null) {
                string? cwd = req.working_dir.get_path ();
                if (cwd != null && cwd != "") {
                    launcher.set_cwd (cwd);
                }
            }
            foreach (string env_key in GLib.Environment.list_variables ()) {
                if (is_scrubbed_key (env_key)) {
                    launcher.unsetenv (env_key);
                }
            }
            launcher.setenv ("GIT_TERMINAL_PROMPT", "0", true);
            foreach (var ent in req.extra_env.entries) {
                if (!is_scrubbed_key (ent.key)) {
                    launcher.setenv (ent.key, ent.value, true);
                }
            }
            provider.configure_env (req, launcher);
#if !WINDOWS
            // Own process group, so stop_async () can signal the agent and everything it started.
            launcher.set_child_setup (() => {
                Posix.setpgid (0, 0);
            });
#endif
            return launcher;
        }

        protected AgentProcess.for_subclass (
            AgentProvider provider,
            AgentRunRequest req,
            string? resolved_binary = null
        ) {
            this.provider = provider;
            this.req = req;
            this.resolved_binary = resolved_binary;
        }

        protected void emit_event_from_subclass (AgentEvent ev) {
            if (ev.provider_session_id != null && ev.provider_session_id != "") {
                provider_session_id = ev.provider_session_id;
            }
            raw_line_received (ev.to_json_line ());
            event_received (ev);
        }

        protected void finish_from_subclass (int status, string stderr_tail = "") {
            exit_status = status;
            running = false;
            exited (status, stderr_tail);
        }

        protected void set_running_from_subclass (bool val) {
            running = val;
        }

        public virtual void start () throws GLib.Error {
            if (running) {
                return;
            }
            string[] argv = provider.build_command (req, resolved_binary);
            bool is_one_shot = (req.max_turns == 1);
            bool write_initial_stdin = provider.writes_initial_prompt_to_stdin (req);
            bool can_steer = !is_one_shot && provider.supports_stdin_steer ();
            bool want_stdin = write_initial_stdin || can_steer;
            var launcher = build_scrubbed_launcher (provider, req, want_stdin);
            io_cancel = new GLib.Cancellable ();
            stop_requested = false;
            wait_done = false;
            pending_streams = 2;
            active_turns = 1;

            proc = launcher.spawnv (WindowsLaunch.prepare_argv (argv));
            string? id_str = proc.get_identifier ();
            pid = (id_str != null) ? int.parse (id_str) : 0;
#if WINDOWS
            // GSubprocess can't start a process suspended, so anything the agent starts in the
            // moment before this call stays outside the job.
            close_job ();
            if (pid > 0) {
                job = win32_job_attach (pid);
                if (job == null) {
                    GLib.message ("Agent %d is not in a Job Object; stopping it leaves its child processes running.", pid);
                }
            }
#endif
            running = true;

            var out_pipe = proc.get_stdout_pipe ();
            stdout_dis = new GLib.DataInputStream (out_pipe);
            stdout_dis.set_newline_type (GLib.DataStreamNewlineType.ANY);

            stderr_is = proc.get_stderr_pipe ();
            if (want_stdin) {
                var in_pipe = proc.get_stdin_pipe ();
                if (in_pipe != null) {
                    stdin_dos = new GLib.DataOutputStream (in_pipe);
                }
            }

            read_stdout_loop.begin ();
            read_stderr_loop.begin ();
            wait_exit.begin ();

            stdin_queue.clear ();
            stdin_writing = false;
            stdin_close_requested = !can_steer;

            if (write_initial_stdin && stdin_dos != null) {
                string? first = (req.prompt != "") ? provider.format_initial_input (req) : null;
                if (first != null && first != "") {
                    stdin_queue.add (first);
                }
                drain_stdin_queue_async.begin ();
            } else if (stdin_close_requested && stdin_dos != null) {
                close_stdin_now ();
            }
        }

        private async void drain_stdin_queue_async () {
            if (stdin_writing) {
                return;
            }
            stdin_writing = true;
            try {
                while (running && stdin_dos != null && stdin_queue.size > 0) {
                    string payload = stdin_queue.remove_at (0);
                    uint8[] bytes = payload.data;
                    size_t written = 0;
                    yield stdin_dos.write_all_async (bytes, GLib.Priority.DEFAULT, io_cancel, out written);
                    yield stdin_dos.flush_async (GLib.Priority.DEFAULT, io_cancel);
                }
            } catch (GLib.Error e) {
            } finally {
                stdin_writing = false;
                if (stdin_close_requested && stdin_queue.size == 0) {
                    close_stdin_now ();
                } else if (running && stdin_dos != null && stdin_queue.size > 0) {
                    drain_stdin_queue_async.begin ();
                }
            }
        }

        private void close_stdin_now () {
            if (stdin_dos == null) {
                return;
            }
            try {
                stdin_dos.close (null);
            } catch (GLib.Error e) {
            }
            stdin_dos = null;
        }

        public virtual bool send_steer (string message) {
            if (!running || stdin_dos == null || stdin_close_requested ||
                req.max_turns == 1 || !provider.supports_stdin_steer ()) {
                return false;
            }
            string? formatted = provider.format_steer_input (message);
            if (formatted == null) {
                return false;
            }
            active_turns++;
            stdin_queue.add (formatted);
            if (!stdin_writing) {
                drain_stdin_queue_async.begin ();
            }
            return true;
        }

        private void close_stdin_if_idle () {
            if (stdin_dos == null || active_turns > 0) {
                return;
            }
            stdin_close_requested = true;
            if (!stdin_writing && stdin_queue.size == 0) {
                close_stdin_now ();
            }
        }

        public string stderr_tail () {
            if (stderr_ring.len == 0) {
                return "";
            }
            GLib.Bytes? ignored;
            return PathUtil.decode_bytes (stderr_ring.data, out ignored);
        }

        public virtual async void stop_async () {
            if (!running) {
                return;
            }
            stop_requested = true;
            if (pid <= 0) {
                if (proc != null) {
                    proc.force_exit ();
                }
                return;
            }

#if WINDOWS
            // No graceful interrupt reaches a console-less agent on Windows: end its whole Job
            // Object (the agent and every process it started), as SIGKILL to the group does.
            if (job != null) {
                win32_job_terminate (job, 1);
            }
            if (proc != null) {
                proc.force_exit ();
            }
#else
            // First ask nicely: SIGINT to the process group
            Posix.kill (-((Posix.pid_t) pid), Posix.Signal.INT);
            yield wait_interval (stop_int_ms);
            if (!running) {
                return;
            }

            // Still running: SIGTERM to the process group
            Posix.kill (-((Posix.pid_t) pid), Posix.Signal.TERM);
            yield wait_interval (stop_term_ms);
            if (!running) {
                return;
            }

            // Still running: SIGKILL to the process group
            Posix.kill (-((Posix.pid_t) pid), Posix.Signal.KILL);
            if (proc != null) {
                proc.force_exit ();
            }
#endif
        }

#if !WINDOWS
        private async void wait_interval (uint ms) {
            if (!running) {
                return;
            }
            bool resumed = false;
            GLib.SourceFunc? cb = wait_interval.callback;
            uint timer_id = 0;
            ulong exit_id = 0;

            exit_id = exited.connect (() => {
                if (!resumed) {
                    resumed = true;
                    if (timer_id != 0) {
                        GLib.Source.remove (timer_id);
                        timer_id = 0;
                    }
                    if (cb != null) {
                        var r = (owned) cb;
                        r ();
                    }
                }
            });

            timer_id = GLib.Timeout.add (ms, () => {
                timer_id = 0;
                if (!resumed) {
                    resumed = true;
                    if (cb != null) {
                        var r = (owned) cb;
                        r ();
                    }
                }
                return GLib.Source.REMOVE;
            });

            yield;
            if (exit_id != 0) {
                disconnect (exit_id);
            }
            if (timer_id != 0) {
                GLib.Source.remove (timer_id);
            }
        }
#endif

        private async void read_stdout_loop () {
            try {
                while (stdout_dis != null) {
                    size_t len = 0;
                    string? raw_line = yield stdout_dis.read_line_async (
                        GLib.Priority.DEFAULT, io_cancel, out len
                    );
                    if (raw_line == null) {
                        break;
                    }
                    string line = raw_line.validate ((ssize_t) len)
                        ? raw_line
                        : raw_line.make_valid ((ssize_t) len);
                    string trimmed = line.strip ();
                    if (trimmed == "") {
                        continue;
                    }
                    Gee.ArrayList<AgentEvent> batch;
                    string? next_sid = provider_session_id;
                    if (len > LARGE_LINE_THRESHOLD_BYTES) {
                        string line_copy = trimmed;
                        string? sid_copy = next_sid;
                        AgentProvider prov = provider;
                        var parsed = new Gee.ArrayList<AgentEvent> ();
                        yield AsyncUtil.run_in_thread<bool> (() => {
                            prov.parse_output_line (line_copy, parsed, ref sid_copy);
                            return true;
                        }, io_cancel);
                        batch = parsed;
                        next_sid = sid_copy;
                    } else {
                        batch = new Gee.ArrayList<AgentEvent> ();
                        provider.parse_output_line (trimmed, batch, ref next_sid);
                    }
                    if (next_sid != null && next_sid != "") {
                        provider_session_id = next_sid;
                    }
                    raw_line_received (trimmed);
                    bool saw_result = false;
                    foreach (var ev in batch) {
                        if (ev.kind == AgentEventKind.RESULT) {
                            saw_result = true;
                        }
                        event_received (ev);
                    }
                    if (saw_result) {
                        active_turns = int.max (0, active_turns - 1);
                        close_stdin_if_idle ();
                    }
                }
            } catch (GLib.Error e) {
                // Stream closed or cancelled cleanly on stop.
            } finally {
                on_stream_finished ();
            }
        }

        private async void read_stderr_loop () {
            try {
                while (stderr_is != null) {
                    var bytes = yield stderr_is.read_bytes_async (8192, GLib.Priority.DEFAULT, io_cancel);
                    if (bytes == null || bytes.get_size () == 0) {
                        break;
                    }
                    append_stderr_ring (bytes.get_data ());
                }
            } catch (GLib.Error e) {
                // Stream closed or cancelled cleanly.
            } finally {
                on_stream_finished ();
            }
        }

        private void append_stderr_ring (uint8[] chunk) {
            if (chunk.length == 0) {
                return;
            }
            if (chunk.length >= STDERR_RING_MAX_BYTES) {
                stderr_ring.set_size (0);
                uint start = (uint) (chunk.length - STDERR_RING_MAX_BYTES);
                stderr_ring.append (chunk[start:chunk.length]);
                return;
            }
            stderr_ring.append (chunk);
            if (stderr_ring.len > STDERR_RING_MAX_BYTES) {
                uint drop = stderr_ring.len - STDERR_RING_MAX_BYTES;
                stderr_ring.remove_range (0, drop);
            }
        }

        private async void wait_exit () {
            if (proc == null) {
                wait_done = true;
                maybe_finish ();
                return;
            }
            try {
                yield proc.wait_async (null);
                if (proc.get_if_exited ()) {
                    exit_status = proc.get_exit_status ();
                } else if (proc.get_if_signaled ()) {
                    exit_status = 128 + proc.get_term_sig ();
                } else {
                    exit_status = 1;
                }
            } catch (GLib.Error e) {
                exit_status = 1;
            } finally {
                wait_done = true;
                maybe_finish ();
            }
        }

        private void on_stream_finished () {
            pending_streams--;
            maybe_finish ();
        }

        private void maybe_finish () {
            if (!wait_done || pending_streams > 0 || !running) {
                return;
            }
            if (stop_sig != 0) {
                GLib.Source.remove (stop_sig);
                stop_sig = 0;
            }
            running = false;
            stdin_queue.clear ();
            stdin_dos = null;
#if WINDOWS
            close_job ();
#endif
            exited (exit_status, stderr_tail ());
        }

#if WINDOWS
        /* Releases the job handle; processes still in it keep running, as after a Unix exit. */
        private void close_job () {
            if (job != null) {
                win32_job_close (job);
                job = null;
            }
        }

        ~AgentProcess () {
            close_job ();
        }
#endif
    }
}
