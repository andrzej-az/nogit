namespace NoGit.Core {

    /**
     * Git object identifier (40-char SHA-1 or 64-char SHA-256 hex, lowercase).
     */
    public struct Oid {
        public string hex;

        public Oid (string hex) {
            this.hex = hex.ascii_down ();
        }

        public static Oid? parse (string s) {
            if (s.length != 40 && s.length != 64) {
                return null;
            }
            for (int i = 0; i < s.length; i++) {
                char c = s[i];
                bool is_hex = (c >= '0' && c <= '9')
                    || (c >= 'a' && c <= 'f')
                    || (c >= 'A' && c <= 'F');
                if (!is_hex) {
                    return null;
                }
            }
            return Oid (s);
        }

        public string short_hex (int len = 8) {
            if (hex == null || len <= 0) {
                return "";
            }
            if (len >= hex.length) {
                return hex;
            }
            return hex.substring (0, len);
        }

        public bool is_null () {
            if (hex == null || hex.length == 0) {
                return true;
            }
            for (int i = 0; i < hex.length; i++) {
                if (hex[i] != '0') {
                    return false;
                }
            }
            return true;
        }

        public string to_string () {
            return hex ?? "";
        }

        public static uint hash (Oid? o) {
            if (o == null || o.hex == null) {
                return 0;
            }
            return str_hash (o.hex);
        }

        public static bool equal (Oid? a, Oid? b) {
            if (a == null && b == null) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return a.hex == b.hex;
        }
    }
}
