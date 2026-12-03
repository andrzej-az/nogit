using NoGit.Core;

namespace NoGit.Git {

    /**
     * Shared byte-splitting and timestamp helpers for git output parsers.
     */
    internal class ParserUtil : GLib.Object {

        /**
         * Split NUL-terminated bytes into an array of C strings (preserving raw non-UTF-8 bytes).
         * A trailing NUL terminates the final record without creating a phantom empty trailing item.
         */
        public static string[] split_nul_bytes (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            if (data.length == 0) {
                return {};
            }
            var list = new Gee.ArrayList<string> ();
            int start = 0;
            for (int i = 0; i < data.length; i++) {
                if (data[i] == 0) {
                    list.add (copy_cstr (data, start, i));
                    start = i + 1;
                }
            }
            if (start < data.length) {
                list.add (copy_cstr (data, start, data.length));
            }
            return list.to_array ();
        }

        /**
         * Split LF-separated bytes into lines, preserving any '\r' characters inside lines.
         */
        public static string[] split_lines_preserve_cr (string text) {
            if (text.length == 0) {
                return {};
            }
            var list = new Gee.ArrayList<string> ();
            int start = 0;
            for (int i = 0; i < text.length; i++) {
                if (text[i] == '\n') {
                    list.add (text.substring (start, i - start));
                    start = i + 1;
                }
            }
            if (start < text.length) {
                list.add (text.substring (start));
            }
            return list.to_array ();
        }

        /**
         * Split LF-separated raw bytes into lines without validating UTF-8 (the returned strings
         * may hold arbitrary bytes; decode them with decode_text before exposing them).
         * `ends_with_partial` is true when the data does not end with '\n'.
         */
        public static string[] split_lines_bytes (GLib.Bytes bytes, out bool ends_with_partial) {
            unowned uint8[] data = bytes.get_data ();
            ends_with_partial = data.length > 0 && data[data.length - 1] != '\n';
            if (data.length == 0) {
                return {};
            }
            var list = new Gee.ArrayList<string> ();
            int start = 0;
            for (int i = 0; i < data.length; i++) {
                if (data[i] == '\n') {
                    list.add (copy_cstr (data, start, i));
                    start = i + 1;
                }
            }
            if (start < data.length) {
                list.add (copy_cstr (data, start, data.length));
            }
            return list.to_array ();
        }

        /** Valid UTF-8 for display; raw_bytes keeps the exact bytes when they were not valid. */
        public static string decode_text (string raw, out GLib.Bytes? raw_bytes) {
            return PathUtil.decode_bytes (raw.data, out raw_bytes);
        }

        /** Valid UTF-8 for display, dropping the raw bytes. */
        public static string valid_text (string raw) {
            GLib.Bytes? unused;
            return PathUtil.decode_bytes (raw.data, out unused);
        }

        public static string copy_cstr (uint8[] data, int start, int end) {
            if (end <= start) {
                return "";
            }
            int len = end - start;
            var buf = new uint8[len + 1];
            GLib.Memory.copy (buf, (uint8*) data + start, len);
            buf[len] = 0;
            return ((string) buf).dup ();
        }

        public static Oid parse_oid_or_throw (string token, string context) throws GitError {
            Oid? oid = Oid.parse (token);
            if (oid == null) {
                throw new GitError.PARSE ("Invalid OID '%s' in %s", token, context);
            }
            return oid;
        }

        public static int parse_int_or_throw (string token, string context) throws GitError {
            int64 v;
            if (!int64.try_parse (token, out v, null, 10) || v < int.MIN || v > int.MAX) {
                throw new GitError.PARSE ("Invalid integer '%s' in %s", token, context);
            }
            return (int) v;
        }

        public static int64 parse_int64_or_throw (string token, string context) throws GitError {
            int64 v;
            if (!int64.try_parse (token, out v, null, 10)) {
                throw new GitError.PARSE ("Invalid int64 '%s' in %s", token, context);
            }
            return v;
        }

        public static GLib.DateTime parse_unix_utc (string token, string context) throws GitError {
            int64 ts = parse_int64_or_throw (token, context);
            var dt = new GLib.DateTime.from_unix_utc (ts);
            if (dt == null) {
                throw new GitError.PARSE ("Invalid unix timestamp '%s' in %s", token, context);
            }
            return dt;
        }

        public static GLib.DateTime parse_iso_or_unix (string iso_token, string unix_token, string context) throws GitError {
            if (iso_token.length > 0) {
                var dt = new GLib.DateTime.from_iso8601 (iso_token, null);
                if (dt != null) {
                    return dt;
                }
            }
            return parse_unix_utc (unix_token, context);
        }

        public static GLib.DateTime parse_unix_with_tz (string unix_token, string tz_token, string context) throws GitError {
            var utc = parse_unix_utc (unix_token, context);
            if (tz_token.length > 0) {
                try {
                    var tz = new GLib.TimeZone.identifier (tz_token);
                    return utc.to_timezone (tz);
                } catch (GLib.Error e) {
                    return utc;
                }
            }
            return utc;
        }
    }
}
