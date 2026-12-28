using NoGit.Core;

namespace NoGit.Git {

    /**
     * Long-lived `git cat-file --batch -Z` reader per repository.
     * Serialises requests (one in flight) and auto-closes after 30 s idle.
     *
     * `-Z` (git >= 2.38, our minimum) makes requests and responses NUL-delimited, so a path
     * containing a newline is one request and cannot desynchronise later responses.
     * Response framing: `<oid> <type> <size>\0<content>\0` or `<rev> missing\0`.
     */
    public class BatchReader : GLib.Object {
        private const uint IDLE_TIMEOUT_SEC = 30;
        private const size_t READ_CHUNK = 65536;

        private string git_path;
        private GitLaunch launch;
        private GLib.File cwd;
        private GLib.Subprocess? proc = null;
        private GLib.OutputStream? stdin_stream = null;
        private GLib.InputStream? stdout_stream = null;
        private GLib.ByteArray read_buf = new GLib.ByteArray ();

        private bool busy = false;
        private Gee.ArrayQueue<Waiter> waiters = new Gee.ArrayQueue<Waiter> ();
        private uint idle_timer_id = 0;
        private bool closed_explicitly = false;

        private class Waiter {
            public GLib.SourceFunc callback;
            public Waiter (owned GLib.SourceFunc cb) {
                callback = (owned) cb;
            }
            public void schedule () {
                GLib.Idle.add (() => {
                    callback ();
                    return GLib.Source.REMOVE;
                });
            }
        }

        public BatchReader (string git_path, GLib.File cwd, GitLaunch? launch = null) {
            this.git_path = git_path;
            this.launch = launch ?? GitLaunch.resolve (git_path);
            this.cwd = cwd;
        }

        ~BatchReader () {
            close ();
        }

        public bool is_open {
            get { return proc != null; }
        }

        private void ensure_started () throws GitError {
            if (proc != null) {
                return;
            }
            closed_explicitly = false;
            var launcher = GitRunner.create_launcher (cwd, true, false);
            launch.apply (launcher);
            string[] argv = {
                launch.exe, "--no-pager",
                "-c", "core.quotepath=off",
                "-c", "color.ui=false",
                "cat-file", "--batch", "-Z"
            };
            try {
                proc = launcher.spawnv (argv);
            } catch (GLib.Error e) {
                throw ErrorMapper.map_spawn_error (e, git_path);
            }
            stdin_stream = proc.get_stdin_pipe ();
            stdout_stream = proc.get_stdout_pipe ();
            read_buf.set_size (0);
            drain_stderr_bg.begin (proc.get_stderr_pipe ());
        }

        private async void drain_stderr_bg (GLib.InputStream? stderr_stream) {
            if (stderr_stream == null) {
                return;
            }
            var buf = new uint8[4096];
            try {
                while (true) {
                    ssize_t n = yield stderr_stream.read_async (buf, GLib.Priority.DEFAULT, null);
                    if (n <= 0) {
                        break;
                    }
                }
            } catch (GLib.Error e) {
                // ignore stderr drain error on shutdown
            }
        }

        private void cancel_idle_timer () {
            if (idle_timer_id != 0) {
                GLib.Source.remove (idle_timer_id);
                idle_timer_id = 0;
            }
        }

        private void arm_idle_timer () {
            cancel_idle_timer ();
            idle_timer_id = GLib.Timeout.add_seconds (IDLE_TIMEOUT_SEC, () => {
                idle_timer_id = 0;
                if (!busy) {
                    close ();
                }
                return GLib.Source.REMOVE;
            });
        }

        private bool retiring = false;

        /**
         * Closes the reader once the current and already queued requests are done (an immediate
         * close would kill a read in flight). Callers stop handing it new requests.
         */
        public void retire () {
            if (!busy && waiters.is_empty) {
                close ();
            } else {
                retiring = true;
            }
        }

        public void close () {
            cancel_idle_timer ();
            closed_explicitly = true;
            if (stdin_stream != null) {
                try {
                    stdin_stream.close (null);
                } catch (GLib.Error e) {
                    // ignore close error
                }
                stdin_stream = null;
            }
            if (stdout_stream != null) {
                try {
                    stdout_stream.close (null);
                } catch (GLib.Error e) {
                    // ignore close error
                }
                stdout_stream = null;
            }
            if (proc != null) {
                proc.force_exit ();
                proc = null;
            }
            read_buf.set_size (0);
        }

        public async GLib.Bytes read_object (string rev, GLib.Cancellable? cancellable = null) throws Error {
            if (cancellable != null) {
                cancellable.set_error_if_cancelled ();
            }
            while (busy) {
                waiters.offer (new Waiter (read_object.callback));
                yield;
                if (cancellable != null) {
                    cancellable.set_error_if_cancelled ();
                }
            }

            busy = true;
            cancel_idle_timer ();
            try {
                ensure_started ();
                var req = new GLib.ByteArray ();
                req.append (rev.data);
                req.append ({ 0 });
                size_t written;
                yield stdin_stream.write_all_async (req.data, GLib.Priority.DEFAULT, cancellable, out written);
                yield stdin_stream.flush_async (GLib.Priority.DEFAULT, cancellable);

                string header = yield read_record_async (cancellable);
                if (header.has_suffix (" missing")) {
                    throw new GitError.NOT_FOUND ("Object '%s' not found", rev);
                }
                string[] parts = header.split (" ");
                if (parts.length != 3) {
                    throw new GitError.PARSE ("Unexpected cat-file --batch header: '%s'", header);
                }
                uint64 size = 0;
                if (!uint64.try_parse (parts[2], out size, null, 10)) {
                    throw new GitError.PARSE ("Invalid object size in cat-file --batch header: '%s'", header);
                }

                uint8[] payload = yield read_exact_async ((size_t) size, cancellable);
                // Consume the NUL terminator after the object payload.
                uint8[] term = yield read_exact_async (1, cancellable);
                if (term.length != 1 || term[0] != 0) {
                    throw new GitError.PARSE ("Missing NUL terminator after cat-file object");
                }
                return new GLib.Bytes.take ((owned) payload);
            } catch (GLib.Error e) {
                // On stream/cancel/parse corruption, reset subprocess so next request starts clean.
                if (!(e is GitError.NOT_FOUND)) {
                    close ();
                }
                throw e;
            } finally {
                busy = false;
                if (!waiters.is_empty) {
                    var next = waiters.poll ();
                    next.schedule ();
                } else if (retiring) {
                    close ();
                } else if (!closed_explicitly && proc != null) {
                    arm_idle_timer ();
                }
            }
        }

        /* Reads one NUL-terminated header record (-Z framing). */
        private async string read_record_async (GLib.Cancellable? cancellable) throws Error {
            while (true) {
                for (uint i = 0; i < read_buf.len; i++) {
                    if (read_buf.data[i] == 0) {
                        string line = (i == 0) ? "" : ((string) read_buf.data).make_valid ((ssize_t) i);
                        consume_front (i + 1);
                        return line;
                    }
                }
                ssize_t n = yield fill_buffer_async (cancellable);
                if (n <= 0) {
                    throw new GitError.FAILED ("Unexpected EOF from git cat-file --batch");
                }
            }
        }

        private async uint8[] read_exact_async (size_t count, GLib.Cancellable? cancellable) throws Error {
            while (read_buf.len < count) {
                ssize_t n = yield fill_buffer_async (cancellable);
                if (n <= 0) {
                    throw new GitError.FAILED ("Unexpected EOF reading object from git cat-file --batch");
                }
            }
            var out_bytes = new uint8[count];
            if (count > 0) {
                GLib.Memory.copy (out_bytes, read_buf.data, count);
                consume_front ((uint) count);
            }
            return out_bytes;
        }

        private async ssize_t fill_buffer_async (GLib.Cancellable? cancellable) throws Error {
            var tmp = new uint8[READ_CHUNK];
            ssize_t n = yield stdout_stream.read_async (tmp, GLib.Priority.DEFAULT, cancellable);
            if (n > 0) {
                unowned uint8[] slice = tmp[0:n];
                read_buf.append (slice);
            }
            return n;
        }

        private void consume_front (uint count) {
            if (count == 0) {
                return;
            }
            if (count >= read_buf.len) {
                read_buf.set_size (0);
            } else {
                read_buf.remove_range (0, count);
            }
        }
    }
}
