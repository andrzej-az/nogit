namespace NoGit.Core {

    /**
     * Atomic JSON file persistence with corrupt-file backup.
     */
    public class JsonStore : GLib.Object {

        /**
         * Load and parse a JSON file. Returns null if the file does not exist.
         * If the file exists but cannot be read or parsed, renames it to
         * `<path>.corrupt-<timestamp>`, logs a message, and returns null.
         */
        public static Json.Node? load_or_backup (string path, out string? backup_path = null) {
            backup_path = null;
            if (!GLib.FileUtils.test (path, GLib.FileTest.IS_REGULAR)) {
                return null;
            }
            try {
                uint8[] contents;
                GLib.File.new_for_path (path).load_contents (null, out contents, null);
                var parser = new Json.Parser ();
                parser.load_from_data ((string) contents, (ssize_t) contents.length);
                return parser.get_root ();
            } catch (GLib.Error e) {
                backup_path = backup_corrupt_file (path);
                GLib.message (
                    "Corrupt JSON file '%s' (%s); moved to '%s'",
                    path, e.message, backup_path ?? "(backup failed)"
                );
                return null;
            }
        }

        /**
         * Serialize `root` as pretty JSON and replace `path` atomically.
         */
        public static void save_atomic (string path, Json.Node root) throws GLib.Error {
            var gen = new Json.Generator ();
            gen.pretty = true;
            gen.indent = 2;
            gen.set_root (root);
            string payload = gen.to_data (null);

            string parent_dir = GLib.Path.get_dirname (path);
            if (GLib.DirUtils.create_with_parents (parent_dir, 0755) != 0) {
                throw new GLib.FileError.FAILED ("Unable to create directory '%s'", parent_dir);
            }

            GLib.File.new_for_path (path).replace_contents (
                payload.data,
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null,
                null
            );
        }

        public static string? backup_corrupt_file (string path) {
            var now = new GLib.DateTime.now_utc ();
            string stamp = now.format ("%Y%m%d-%H%M%S");
            string candidate = "%s.corrupt-%s".printf (path, stamp);
            int suffix = 1;
            while (GLib.FileUtils.test (candidate, GLib.FileTest.EXISTS)) {
                candidate = "%s.corrupt-%s-%d".printf (path, stamp, suffix++);
            }
            try {
                GLib.File.new_for_path (path).move (
                    GLib.File.new_for_path (candidate),
                    GLib.FileCopyFlags.OVERWRITE,
                    null,
                    null
                );
                return candidate;
            } catch (GLib.Error e) {
                return null;
            }
        }
    }
}
