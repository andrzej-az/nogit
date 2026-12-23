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
         *
         * On Windows the result also has backslash separators, an upper-case drive letter, and the
         * on-disk spelling of its existing part (case, 8.3 names, junctions), so git's `C:/x/y` and
         * GLib's `c:\X\y` give the same key.
         */
        public static string canonical_path (string raw_path) {
#if WINDOWS
            return canonical_windows_path (raw_path);
#else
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
#endif
        }

        /** Whether this build follows Windows path rules (drive letters, `\`, case-insensitive). */
#if WINDOWS
        public const bool WINDOWS_PATHS = true;
#else
        public const bool WINDOWS_PATHS = false;
#endif

        /** Whether two canonical paths name the same location. */
        public static bool same_path (string a, string b) {
            return same_path_for (a, b, WINDOWS_PATHS);
        }

        /** Whether canonical path `child` is `parent` itself or lies under it. */
        public static bool is_inside_or_same (string parent, string child) {
            return is_inside_for (parent, child, true, WINDOWS_PATHS);
        }

        /** Whether canonical path `child` lies under `parent` (and is not `parent` itself). */
        public static bool is_strictly_inside (string parent, string child) {
            return is_inside_for (parent, child, false, WINDOWS_PATHS);
        }

        /** {@link same_path} with the platform rules given explicitly (for tests). */
        public static bool same_path_for (string a, string b, bool windows) {
            if (!windows) {
                return a == b;
            }
            return normalize_windows_path (a).down () == normalize_windows_path (b).down ();
        }

        /**
         * {@link is_inside_or_same} / {@link is_strictly_inside} with the platform rules given
         * explicitly (for tests). Unix compares bytes; Windows compares normalized paths without
         * regard to case or to which separator was used.
         */
        public static bool is_inside_for (string parent, string child, bool allow_same, bool windows) {
            string par = windows ? normalize_windows_path (parent).down () : parent;
            string chi = windows ? normalize_windows_path (child).down () : child;
            if (par == chi) {
                return allow_same;
            }
            string sep = windows ? "\\" : "/";
            string prefix = par.has_suffix (sep) ? par : par + sep;
            return chi.has_prefix (prefix);
        }

        /**
         * `parent.get_relative_path (file)` with `/` separators, the form git uses for paths
         * inside a repository on every platform.
         */
        public static string? git_relative_path (GLib.File parent, GLib.File file) {
            string? rel = parent.get_relative_path (file);
#if WINDOWS
            if (rel != null) {
                rel = rel.replace ("\\", "/");
            }
#endif
            return rel;
        }

        /**
         * `path` single-quoted for the POSIX shell git runs helper commands with
         * (`credential.helper=!...`, `GIT_SEQUENCE_EDITOR`). On Windows that shell is Git for
         * Windows' MSYS sh, which reliably takes `C:/x` but not every `C:\x`, so separators become
         * `/` there.
         */
        public static string git_shell_quote_path (string path) {
            return git_shell_quote_path_for (path, WINDOWS_PATHS);
        }

        /** {@link git_shell_quote_path} with the platform rule given explicitly (for tests). */
        public static string git_shell_quote_path_for (string path, bool windows) {
            string p = windows ? path.replace ("\\", "/") : path;
            return "'" + p.replace ("'", "'\\''") + "'";
        }

        /**
         * Whether `s` is a Windows absolute path: `X:\...` / `X:/...` or a UNC `\\server\share`
         * path (either separator).
         */
        public static bool is_windows_absolute (string s) {
            if (s.length >= 3 && s[1] == ':' && s[0].isalpha () && (s[2] == '\\' || s[2] == '/')) {
                return true;
            }
            return s.has_prefix ("\\\\") || s.has_prefix ("//");
        }

        /**
         * Whether a clone/remote URL is written as a Windows local path (`C:\repo`, `C:/repo`,
         * `\\server\share`, `\repo` on the current drive, `.\repo`, `..\repo`) rather than a URL or
         * `host:path`. Callers check it only when {@link WINDOWS_PATHS} is set: elsewhere `C:/repo`
         * is an scp-style host.
         */
        public static bool is_windows_style_local_path (string s) {
            return is_windows_absolute (s) || s.has_prefix ("\\") || s.has_prefix (".\\") || s.has_prefix ("..\\");
        }

        /**
         * Lexical normalization of a Windows path: `/` becomes `\`, repeated separators and `.`
         * collapse, `..` is applied, the drive letter is upper-cased, an extended-length `\\?\`
         * prefix is dropped, and no trailing separator is kept except on a drive root (`C:\`).
         * Relative paths only get their separators converted. Pure, so it runs on any platform.
         */
        public static string normalize_windows_path (string raw) {
            string s = raw.replace ("/", "\\");
            if (s.has_prefix ("\\\\?\\UNC\\")) {
                s = "\\\\" + s.substring (8);
            } else if (s.has_prefix ("\\\\?\\")) {
                s = s.substring (4);
            }
            string prefix;
            string rest;
            if (s.length >= 2 && s[1] == ':' && s[0].isalpha ()) {
                string drive = s.substring (0, 1).ascii_up () + ":";
                if (s.length == 2 || s[2] != '\\') {
                    // Drive-relative ("C:foo"): not absolute, keep it as written.
                    return drive + s.substring (2);
                }
                prefix = drive + "\\";
                rest = s.substring (3);
            } else if (s.has_prefix ("\\\\")) {
                string[] parts = s.substring (2).split ("\\", 3);
                if (parts.length < 2 || parts[0] == "" || parts[1] == "") {
                    return s;
                }
                prefix = "\\\\" + parts[0] + "\\" + parts[1];
                rest = (parts.length > 2) ? parts[2] : "";
            } else {
                return s;
            }
            var stack = new Gee.ArrayList<string> ();
            foreach (unowned string part in rest.split ("\\")) {
                if (part == "" || part == ".") {
                    continue;
                }
                if (part == "..") {
                    if (stack.size > 0) {
                        stack.remove_at (stack.size - 1);
                    }
                    continue;
                }
                stack.add (part);
            }
            if (stack.size == 0) {
                return prefix;
            }
            string joined = string.joinv ("\\", stack.to_array ());
            return prefix.has_suffix ("\\") ? prefix + joined : prefix + "\\" + joined;
        }

#if WINDOWS
        /* Defined in win32_path.c: GetFinalPathNameByHandleW for an existing path, else NULL. */
        [CCode (cname = "nogit_win32_final_path")]
        private static extern string? win32_final_path (string path);

        private static string canonical_windows_path (string raw_path) {
            string norm = normalize_windows_path (raw_path);
            if (!is_windows_absolute (norm)) {
                return norm;
            }
            // Resolve the longest existing ancestor on disk, then put back the part that does
            // not exist yet.
            string head = norm;
            var tail = new Gee.ArrayList<string> ();
            while (true) {
                string? real = win32_final_path (head);
                if (real != null) {
                    string result = real;
                    for (int i = tail.size - 1; i >= 0; i--) {
                        result = GLib.Path.build_filename (result, tail[i]);
                    }
                    return normalize_windows_path (result);
                }
                string parent = normalize_windows_path (GLib.Path.get_dirname (head));
                if (parent == head || !is_windows_absolute (parent)) {
                    return norm;
                }
                tail.add (GLib.Path.get_basename (head));
                head = parent;
            }
        }
#endif
    }
}
