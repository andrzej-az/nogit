namespace NoGit.Services {

    /**
     * Moves discarded untracked files to the desktop trash, or deletes them permanently when the
     * user agreed for files the trash refused. Async so many files never stall the main loop.
     * Pure GIO; no GTK.
     */
    public interface TrashService : GLib.Object {
        /**
         * Moves `file` to the trash. A missing file is not an error. Throws
         * `GLib.IOError.NOT_SUPPORTED` when this file's filesystem has no trash.
         */
        public abstract async void trash (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error;
        /** Deletes `file` (a directory with its contents); symlinks are removed, not followed. */
        public abstract async void delete_permanently (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error;
    }

    /**
     * Default {@link TrashService}: `GLib.File.trash_async`, and permanent deletion in a worker
     * thread.
     */
    public class GioTrashService : GLib.Object, TrashService {
        public async void trash (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            if (!exists_nofollow (file)) {
                return;
            }
            yield file.trash_async (GLib.Priority.DEFAULT, c);
        }

        public async void delete_permanently (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            GLib.SourceFunc resume = delete_permanently.callback;
            GLib.Error? failure = null;
            var target = file;
            new GLib.Thread<bool> ("nogit-delete", () => {
                try {
                    delete_recursive (target, c);
                } catch (GLib.Error e) {
                    failure = e;
                }
                GLib.Idle.add ((owned) resume);
                return true;
            });
            yield;
            if (failure != null) {
                throw failure;
            }
        }

        /* Existence of the path itself: a dangling symlink still exists (and gets trashed). */
        public static bool exists_nofollow (GLib.File file) {
            return file.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null) != GLib.FileType.UNKNOWN;
        }

        private static void delete_recursive (GLib.File file, GLib.Cancellable? c) throws GLib.Error {
            var ftype = file.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, c);
            if (ftype == GLib.FileType.UNKNOWN) {
                return;   // already gone
            }
            if (ftype == GLib.FileType.DIRECTORY) {
                var en = file.enumerate_children (GLib.FileAttribute.STANDARD_NAME,
                                                  GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, c);
                GLib.FileInfo? info;
                while ((info = en.next_file (c)) != null) {
                    delete_recursive (file.get_child (info.get_name ()), c);
                }
            }
            try {
                file.delete (c);
            } catch (GLib.IOError.NOT_FOUND e) {
                // Removed meanwhile.
            }
        }
    }
}
