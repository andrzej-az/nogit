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

        private static inline int hex_nibble (char c) {
            if (c >= '0' && c <= '9') return c - '0';
            if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
            if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
            return -1;
        }

        public static bool hex_to_bytes (string hex, uint8[] dst, int dst_offset, int expected_bytes) {
            if (hex.length != expected_bytes * 2) {
                return false;
            }
            for (int i = 0; i < expected_bytes; i++) {
                int hi = hex_nibble (hex[i * 2]);
                int lo = hex_nibble (hex[i * 2 + 1]);
                if (hi < 0 || lo < 0) {
                    return false;
                }
                dst[dst_offset + i] = (uint8) ((hi << 4) | lo);
            }
            return true;
        }

        public static string bytes_to_hex (uint8[] src, int src_offset, int byte_len) {
            const string HEX = "0123456789abcdef";
            var buf = new uint8[byte_len * 2 + 1];
            for (int i = 0; i < byte_len; i++) {
                uint8 b = src[src_offset + i];
                buf[i * 2] = (uint8) HEX[b >> 4];
                buf[i * 2 + 1] = (uint8) HEX[b & 0x0f];
            }
            buf[byte_len * 2] = 0;
            return ((string) buf).dup ();
        }
    }
}
