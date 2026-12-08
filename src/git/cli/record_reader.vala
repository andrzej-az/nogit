using NoGit.Core;

namespace NoGit.Git {

    public interface RecordSink : GLib.Object {
        public abstract void records (string[] batch) throws GitError;
    }

    /**
     * Reads delimiter-separated records ('\0' or '\n') asynchronously from an InputStream
     * and dispatches them to a RecordSink in batches of up to 512 records.
     */
    public class RecordReader : GLib.Object {
        private const int BATCH_LIMIT = 2000;
        private const size_t CHUNK_SIZE = 65536;

        public static async void read_all (
            GLib.InputStream stream,
            uint8 delimiter,
            RecordSink sink,
            uint64 max_output_bytes,
            GLib.Cancellable? cancellable,
            LogStream? log_stream = null
        ) throws Error {
            var buf = new uint8[CHUNK_SIZE];
            var pending = new GLib.ByteArray ();
            var batch = new Gee.ArrayList<string> ();
            uint64 total_bytes = 0;

            while (true) {
                if (log_stream != null && log_stream.paused) {
                    yield log_stream.wait_resumed (cancellable);
                }
                ssize_t n = yield stream.read_async (buf, GLib.Priority.DEFAULT, cancellable);
                if (n <= 0) {
                    break;
                }
                total_bytes += (uint64) n;
                if (max_output_bytes > 0 && total_bytes > max_output_bytes) {
                    throw new GitError.TOO_LARGE (
                        "Git output exceeded limit of %" + uint64.FORMAT + " bytes",
                        max_output_bytes
                    );
                }

                ssize_t start = 0;
                for (ssize_t i = 0; i < n; i++) {
                    if (buf[i] == delimiter) {
                        if (i > start) {
                            append_slice (pending, buf, start, i);
                        }
                        batch.add (take_cstring (pending));
                        if (batch.size >= BATCH_LIMIT) {
                            flush_batch (batch, sink);
                        }
                        start = i + 1;
                    }
                }
                if (start < n) {
                    append_slice (pending, buf, start, n);
                }

                // Flush partial batch when the stream pauses (short read) so callers get timely rows.
                if (batch.size > 0 && (size_t) n < CHUNK_SIZE) {
                    flush_batch (batch, sink);
                }
            }

            if (pending.len > 0) {
                batch.add (take_cstring (pending));
            }
            if (batch.size > 0) {
                flush_batch (batch, sink);
            }
        }

        private static void append_slice (GLib.ByteArray dst, uint8[] src, ssize_t start, ssize_t end) {
            if (end <= start) {
                return;
            }
            unowned uint8[] slice = src[start:end];
            dst.append (slice);
        }

        private static string take_cstring (GLib.ByteArray buf) {
            uint len = buf.len;
            if (len == 0) {
                return "";
            }
            buf.append ({ 0 });
            string res = (string) buf.data;
            // Copy into an owned string and reset buf.
            string owned_res = res.dup ();
            buf.set_size (0);
            return owned_res;
        }

        private static void flush_batch (Gee.ArrayList<string> batch, RecordSink sink) throws GitError {
            string[] arr = batch.to_array ();
            batch.clear ();
            sink.records (arr);
        }
    }
}
