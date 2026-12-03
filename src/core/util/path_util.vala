namespace NoGit.Core {

    /**
     * Utilities for decoding raw git path bytes and C-quoted diff header paths.
     */
    public class PathUtil : GLib.Object {

        /**
         * Decode raw bytes from git (-z output) into a valid UTF-8 display string.
         * If the bytes are valid UTF-8, `raw_bytes` is set to null.
         * Otherwise `raw_bytes` preserves the exact original byte sequence and the
         * returned string uses replacement characters for invalid UTF-8 sequences.
         */
        public static string decode_bytes (uint8[] raw, out GLib.Bytes? raw_bytes) {
            if (raw.length == 0) {
                raw_bytes = null;
                return "";
            }
            unowned string str_view = (string) raw;
            if (str_view.validate ((ssize_t) raw.length)) {
                raw_bytes = null;
                return str_view.make_valid ((ssize_t) raw.length);
            }
            raw_bytes = new GLib.Bytes (raw);
            return str_view.make_valid ((ssize_t) raw.length);
        }

        /**
         * Decode a C-quoted path (if surrounded by double quotes) into raw bytes,
         * handling octal escapes (\NNN), \a, \b, \f, \n, \r, \t, \v, \\, \".
         * If the input is not enclosed in quotes, returns its UTF-8 bytes as-is.
         */
        public static uint8[] unquote_c_bytes (string input) {
            if (input.length < 2 || input[0] != '"' || input[input.length - 1] != '"') {
                return input.data;
            }
            var buf = new GLib.ByteArray ();
            int i = 1;
            int end = input.length - 1;
            while (i < end) {
                uint8 c = (uint8) input[i];
                if (c != '\\') {
                    buf.append ({ c });
                    i++;
                    continue;
                }
                i++;
                if (i >= end) {
                    buf.append ({ (uint8) '\\' });
                    break;
                }
                uint8 esc = (uint8) input[i];
                switch (esc) {
                    case 'a':
                        buf.append ({ 0x07 });
                        i++;
                        break;
                    case 'b':
                        buf.append ({ 0x08 });
                        i++;
                        break;
                    case 'f':
                        buf.append ({ 0x0c });
                        i++;
                        break;
                    case 'n':
                        buf.append ({ 0x0a });
                        i++;
                        break;
                    case 'r':
                        buf.append ({ 0x0d });
                        i++;
                        break;
                    case 't':
                        buf.append ({ 0x09 });
                        i++;
                        break;
                    case 'v':
                        buf.append ({ 0x0b });
                        i++;
                        break;
                    case '\\':
                        buf.append ({ (uint8) '\\' });
                        i++;
                        break;
                    case '"':
                        buf.append ({ (uint8) '"' });
                        i++;
                        break;
                    default:
                        if (esc >= '0' && esc <= '7') {
                            int val = 0;
                            int digits = 0;
                            while (i < end && digits < 3) {
                                uint8 d = (uint8) input[i];
                                if (d < '0' || d > '7') {
                                    break;
                                }
                                val = (val << 3) | (d - '0');
                                i++;
                                digits++;
                            }
                            buf.append ({ (uint8) (val & 0xff) });
                        } else {
                            buf.append ({ esc });
                            i++;
                        }
                        break;
                }
            }
            return buf.data;
        }

        /**
         * Unquote a C-style quoted git path into a valid UTF-8 string.
         */
        public static string unquote_c (string input) {
            uint8[] bytes = unquote_c_bytes (input);
            GLib.Bytes? raw_bytes;
            return decode_bytes (bytes, out raw_bytes);
        }

        /**
         * Unquote a C-style quoted git path and also capture raw_bytes if non-UTF-8.
         */
        public static string unquote_c_to_path (string input, out GLib.Bytes? raw_bytes) {
            uint8[] bytes = unquote_c_bytes (input);
            return decode_bytes (bytes, out raw_bytes);
        }

        /**
         * Split NUL-terminated bytes into UTF-8 strings (omitting a trailing empty element).
         */
        public static string[] split_nul (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            if (data.length == 0) {
                return {};
            }
            var list = new Gee.ArrayList<string> ();
            int start = 0;
            for (int i = 0; i < data.length; i++) {
                if (data[i] == 0) {
                    GLib.Bytes? ignored_raw;
                    list.add (decode_bytes (data[start:i], out ignored_raw));
                    start = i + 1;
                }
            }
            if (start < data.length) {
                GLib.Bytes? ignored_raw;
                list.add (decode_bytes (data[start:data.length], out ignored_raw));
            }
            return list.to_array ();
        }

        /**
         * Resolves "." / ".." and existing ancestor/leaf symlinks into a normalized
         * canonical path without requiring the leaf path to already exist.
         */
        public static string canonical_path (string raw_path) {
            string norm = GLib.File.new_for_path (raw_path).get_path () ?? raw_path;
            if (!norm.has_prefix ("/")) {
                return norm;
            }
            string resolved = "/";
            string[] parts = norm.substring (1).split ("/");
            int hops = 0;
            int idx = 0;
            var stack = new Gee.ArrayList<string> ();
            foreach (var p in parts) {
                if (p != "" && p != ".") {
                    stack.add (p);
                }
            }
            while (idx < stack.size) {
                string part = stack.get (idx);
                idx++;
                if (part == "" || part == ".") {
                    continue;
                }
                if (part == "..") {
                    if (resolved != "/") {
                        resolved = GLib.Path.get_dirname (resolved);
                    }
                    continue;
                }
                string candidate = (resolved == "/") ? "/" + part : resolved + "/" + part;
                if (GLib.FileUtils.test (candidate, GLib.FileTest.IS_SYMLINK) && hops < 32) {
                    try {
                        string link_target = GLib.FileUtils.read_link (candidate);
                        hops++;
                        string next_full;
                        if (link_target.has_prefix ("/")) {
                            next_full = GLib.File.new_for_path (link_target).get_path () ?? link_target;
                        } else {
                            var base_file = GLib.File.new_for_path (resolved);
                            next_full = base_file.resolve_relative_path (link_target).get_path () ?? candidate;
                        }
                        var rest = new Gee.ArrayList<string> ();
                        for (int j = idx; j < stack.size; j++) {
                            rest.add (stack.get (j));
                        }
                        resolved = "/";
                        stack.clear ();
                        foreach (var np in next_full.split ("/")) {
                            if (np != "" && np != ".") {
                                stack.add (np);
                            }
                        }
                        stack.add_all (rest);
                        idx = 0;
                        continue;
                    } catch (GLib.FileError e) {
                        // Fall through with literal candidate when read_link fails.
                    }
                }
                resolved = candidate;
            }
            return resolved;
        }
    }
}
