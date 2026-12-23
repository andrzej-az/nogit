namespace NoGit.Core {

    /**
     * Small security primitives whose implementation differs per platform: a CSPRNG, and on
     * Windows an owner-only folder (the counterpart of a Unix 0700 directory).
     */
    public class PlatformSecurity : GLib.Object {

#if WINDOWS
        /* Defined in win32_security.c. */
        [CCode (cname = "nogit_win32_random_bytes")]
        private static extern bool win32_random_bytes ([CCode (array_length = false)] uint8[] buf, size_t len);
        [CCode (cname = "nogit_win32_secure_dir")]
        private static extern bool win32_secure_dir (string path, out string? error_message);
#endif

        /**
         * Fills `buf` from the system CSPRNG (BCryptGenRandom on Windows, /dev/urandom
         * elsewhere). False when that source is unavailable.
         */
        public static bool random_bytes (uint8[] buf) {
            if (buf.length == 0) {
                return true;
            }
#if WINDOWS
            return win32_random_bytes (buf, buf.length);
#else
            try {
                var stream = GLib.File.new_for_path ("/dev/urandom").read (null);
                size_t bytes_read = 0;
                bool filled = stream.read_all (buf, out bytes_read, null) && bytes_read == buf.length;
                stream.close (null);
                return filled;
            } catch (GLib.Error e) {
                return false;
            }
#endif
        }

#if WINDOWS
        /**
         * Creates `path` (and missing parents) as a folder only the current user can open, or
         * checks that an existing one is a plain folder owned by the user (or Administrators) and resets its ACL to
         * owner-only. Throws when that is not possible.
         */
        public static void ensure_private_dir (string path) throws GLib.Error {
            string parent = GLib.Path.get_dirname (path);
            if (!GLib.FileUtils.test (parent, GLib.FileTest.IS_DIR)
                && GLib.DirUtils.create_with_parents (parent, 0700) != 0) {
                throw new GLib.IOError.FAILED ("Unable to create folder '%s'.", parent);
            }
            string? why;
            if (!win32_secure_dir (path, out why)) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    "Folder '%s' can't be made private: %s.", path, why ?? "unknown error"
                );
            }
        }
#endif
    }
}
