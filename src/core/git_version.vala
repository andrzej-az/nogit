namespace NoGit.Core {

    /**
     * Parsed git executable version (major.minor.patch).
     */
    public struct GitVersion {
        public int major;
        public int minor;
        public int patch;

        public GitVersion (int major, int minor, int patch = 0) {
            this.major = major;
            this.minor = minor;
            this.patch = patch;
        }

        public static GitVersion? parse (string git_version_output) {
            string s = git_version_output.strip ();
            if (s.has_prefix ("git version ")) {
                s = s.substring ("git version ".length).strip ();
            }
            if (s.length == 0) {
                return null;
            }
            string[] parts = s.split (".");
            if (parts.length < 2) {
                return null;
            }
            int maj;
            int min;
            if (!parse_leading_int (parts[0], out maj)) {
                return null;
            }
            bool had_suffix = false;
            if (!parse_leading_int (parts[1], out min, out had_suffix)) {
                return null;
            }
            int pat = 0;
            if (!had_suffix && parts.length >= 3) {
                if (!parse_leading_int (parts[2], out pat)) {
                    pat = 0;
                }
            }
            return GitVersion (maj, min, pat);
        }

        private static bool parse_leading_int (string token, out int val, out bool had_suffix = null) {
            val = 0;
            had_suffix = false;
            if (token.length == 0) {
                return false;
            }
            int i = 0;
            while (i < token.length && token[i] >= '0' && token[i] <= '9') {
                i++;
            }
            if (i == 0) {
                return false;
            }
            if (i < token.length) {
                had_suffix = true;
            }
            uint64 parsed = 0;
            if (!uint64.try_parse (token.substring (0, i), out parsed, null, 10) || parsed > int.MAX) {
                return false;
            }
            val = (int) parsed;
            return true;
        }

        public bool at_least (int major, int minor, int patch = 0) {
            if (this.major != major) {
                return this.major > major;
            }
            if (this.minor != minor) {
                return this.minor > minor;
            }
            return this.patch >= patch;
        }

        public string to_string () {
            return "%d.%d.%d".printf (major, minor, patch);
        }
    }
}
