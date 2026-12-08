using NoGit.Core;

namespace NoGit.Services {

    /**
     * Snapshot of a working-tree file read for editing, carrying its content bytes and the
     * version tokens (`mtime_sec`/`mtime_usec`/`etag`) checked before writing back.
     */
    public class WorktreeSnapshot : GLib.Object {
        public GLib.Bytes bytes { get; construct; }
        public int64 mtime_sec { get; construct; }
        public uint32 mtime_usec { get; construct; }
        public string? etag { get; construct; }

        public WorktreeSnapshot (GLib.Bytes bytes, int64 mtime_sec = 0, uint32 mtime_usec = 0, string? etag = null) {
            Object (bytes: bytes, mtime_sec: mtime_sec, mtime_usec: mtime_usec, etag: etag);
        }
    }

    /**
     * Service for reading and safely writing working-tree regular files without following
     * symlinks. Demo mode swaps in an in-memory implementation backed by the fake repository.
     */
    public interface WorktreeWriter : GLib.Object {
        public abstract async GLib.FileType file_type (RepoInfo r, string path, GLib.Cancellable? c = null);
        public abstract async WorktreeSnapshot read (RepoInfo r, string path, int64 max_bytes = -1, GLib.Cancellable? c = null) throws GLib.Error;
        public abstract async WorktreeSnapshot write (RepoInfo r, string path, GLib.Bytes content, WorktreeSnapshot expected, GLib.Cancellable? c = null) throws GLib.Error;
    }

    /**
     * Real-filesystem {@link WorktreeWriter} using GIO with `NOFOLLOW_SYMLINKS` and
     * mtime + etag conflict detection.
     */
    public class GioWorktreeWriter : GLib.Object, WorktreeWriter {
        private const string READ_ATTRS =
            GLib.FileAttribute.STANDARD_TYPE + "," +
            GLib.FileAttribute.STANDARD_SIZE + "," +
            GLib.FileAttribute.TIME_MODIFIED + "," +
            GLib.FileAttribute.TIME_MODIFIED_USEC + "," +
            GLib.FileAttribute.ETAG_VALUE;

        private const string STAT_ATTRS =
            GLib.FileAttribute.STANDARD_TYPE + "," +
            GLib.FileAttribute.TIME_MODIFIED + "," +
            GLib.FileAttribute.TIME_MODIFIED_USEC + "," +
            GLib.FileAttribute.ETAG_VALUE;

        private static GLib.File resolve (RepoInfo r, string path) throws GLib.Error {
            if (r.work_tree == null) {
                throw new GitError.BARE_REPOSITORY ("Cannot edit working-tree files in a bare repository");
            }
            return r.work_tree.resolve_relative_path (path);
        }

        private static void ensure_regular (GLib.FileType ft, string path) throws GLib.Error {
            if (ft == GLib.FileType.SYMBOLIC_LINK) {
                throw new GLib.IOError.FAILED ("Symbolic links cannot be edited (%s).", path);
            }
            if (ft == GLib.FileType.DIRECTORY) {
                throw new GLib.IOError.IS_DIRECTORY ("%s is a directory.", path);
            }
            if (ft != GLib.FileType.REGULAR) {
                throw new GLib.IOError.FAILED ("Only regular files can be edited (%s).", path);
            }
        }

        public async GLib.FileType file_type (RepoInfo r, string path, GLib.Cancellable? c = null) {
            try {
                var f = resolve (r, path);
                var info = yield f.query_info_async (
                    GLib.FileAttribute.STANDARD_TYPE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    GLib.Priority.DEFAULT,
                    c
                );
                return info.get_file_type ();
            } catch (GLib.Error e) {
                return GLib.FileType.UNKNOWN;
            }
        }

        public async WorktreeSnapshot read (RepoInfo r, string path, int64 max_bytes = -1, GLib.Cancellable? c = null) throws GLib.Error {
            var f = resolve (r, path);
            GLib.FileInfo info;
            try {
                info = yield f.query_info_async (
                    READ_ATTRS,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    GLib.Priority.DEFAULT,
                    c
                );
            } catch (GLib.IOError.NOT_FOUND e) {
                throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
            }
            ensure_regular (info.get_file_type (), path);
            int64 sz = info.get_size ();
            if (max_bytes > 0 && sz > max_bytes) {
                throw new GitError.TOO_LARGE ("File is too large to edit (%lld bytes; limit is %lld).", sz, max_bytes);
            }
            uint8[] raw;
            string? etag = null;
            try {
                yield f.load_contents_async (c, out raw, out etag);
            } catch (GLib.IOError.NOT_FOUND e) {
                throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
            }
            if (max_bytes > 0 && (int64) raw.length > max_bytes) {
                throw new GitError.TOO_LARGE ("File is too large to edit (%d bytes; limit is %lld).", raw.length, max_bytes);
            }
            // Re-check type without following links in case a symlink replaced the file during load.
            var verify = yield f.query_info_async (
                STAT_ATTRS,
                GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                GLib.Priority.DEFAULT,
                c
            );
            ensure_regular (verify.get_file_type (), path);
            return new WorktreeSnapshot (
                new GLib.Bytes (raw),
                (int64) verify.get_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED),
                verify.get_attribute_uint32 (GLib.FileAttribute.TIME_MODIFIED_USEC),
                etag ?? verify.get_attribute_string (GLib.FileAttribute.ETAG_VALUE)
            );
        }

        public async WorktreeSnapshot write (RepoInfo r, string path, GLib.Bytes content, WorktreeSnapshot expected, GLib.Cancellable? c = null) throws GLib.Error {
            var f = resolve (r, path);
            GLib.FileInfo cur;
            try {
                cur = yield f.query_info_async (
                    STAT_ATTRS,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    GLib.Priority.DEFAULT,
                    c
                );
            } catch (GLib.IOError.NOT_FOUND e) {
                throw new GLib.IOError.NOT_FOUND ("%s no longer exists on disk.", path);
            }
            ensure_regular (cur.get_file_type (), path);
            int64 cur_sec = (int64) cur.get_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED);
            uint32 cur_usec = cur.get_attribute_uint32 (GLib.FileAttribute.TIME_MODIFIED_USEC);
            string? cur_etag = cur.get_attribute_string (GLib.FileAttribute.ETAG_VALUE);
            if (cur_sec != expected.mtime_sec || cur_usec != expected.mtime_usec ||
                (expected.etag != null && cur_etag != null && cur_etag != expected.etag)) {
                throw new GLib.IOError.WRONG_ETAG ("%s changed on disk since it was loaded. Reload before saving.", path);
            }
            string? next_etag = null;
            if (content.get_size () == 0) {
                var os = yield f.replace_async (
                    expected.etag, false, GLib.FileCreateFlags.NONE, GLib.Priority.DEFAULT, c
                );
                yield os.close_async (GLib.Priority.DEFAULT, c);
            } else {
                yield f.replace_contents_bytes_async (
                    content, expected.etag, false, GLib.FileCreateFlags.NONE, c, out next_etag
                );
            }
            var post = yield f.query_info_async (
                STAT_ATTRS,
                GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                GLib.Priority.DEFAULT,
                c
            );
            return new WorktreeSnapshot (
                content,
                (int64) post.get_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED),
                post.get_attribute_uint32 (GLib.FileAttribute.TIME_MODIFIED_USEC),
                next_etag ?? post.get_attribute_string (GLib.FileAttribute.ETAG_VALUE)
            );
        }
    }
}
