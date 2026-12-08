using NoGit.Core;
using NoGit.Git;

namespace NoGit.ViewModels {

    /**
     * Compact append-only column store for streamed commits (no GTK).
     * Holds OIDs as raw bytes, parent references as indices + raw bytes, interned
     * author/committer identities, Unix timestamps + timezone offsets, and a single
     * StringPool for commit subjects. Full {@link Commit} objects are constructed on
     * demand only for visible rows and the selection.
     */
    public class CommitStore : GLib.Object {
        public int oid_byte_len { get; private set; }
        public int count { get; private set; default = 0; }

        private int cap = 256;
        private uint8[] oid_bytes;
        private int[] parent_start;
        private uint16[] parent_len;

        private int p_count = 0;
        private int p_cap = 512;
        private uint8[] parent_oid_bytes;
        private int[] parent_index;

        private int[] author_id;
        private int[] committer_id;
        private int64[] author_time;
        private int16[] author_tz_min;
        private int64[] committer_time;
        private int[] subject_offset;
        private int[] subject_len;
        private GLib.ByteArray subject_pool = new GLib.ByteArray ();

        private Gee.ArrayList<string> sig_names = new Gee.ArrayList<string> ();
        private Gee.ArrayList<string> sig_emails = new Gee.ArrayList<string> ();
        private Gee.ArrayList<string> sig_names_folded = new Gee.ArrayList<string> ();
        private Gee.HashMap<string, int> sig_map = new Gee.HashMap<string, int> ();
        private Gee.HashMap<int, GLib.TimeZone>? tz_cache = null;

        private Gee.HashMap<int, string>? reflog_selectors = null;
        private Gee.HashMap<int, string>? reflog_messages = null;

        // Open-addressed OID -> commit index table (-1 = empty).
        private int[] hash_buckets;
        private int hash_cap = 1024;
        private uint8[] tmp_oid_buf;

        public CommitStore (bool sha256) {
            oid_byte_len = sha256 ? 32 : 20;
            tmp_oid_buf = new uint8[oid_byte_len];
            oid_bytes = new uint8[cap * oid_byte_len];
            parent_start = new int[cap];
            parent_len = new uint16[cap];
            parent_oid_bytes = new uint8[p_cap * oid_byte_len];
            parent_index = new int[p_cap];
            author_id = new int[cap];
            committer_id = new int[cap];
            author_time = new int64[cap];
            author_tz_min = new int16[cap];
            committer_time = new int64[cap];
            subject_offset = new int[cap];
            subject_len = new int[cap];
            init_hash_table (1024);
        }

        private void init_hash_table (int new_cap) {
            hash_cap = new_cap;
            hash_buckets = new int[new_cap];
            GLib.Memory.set (hash_buckets, 0xff, (size_t) new_cap * sizeof (int));
        }

        private void rehash (int new_cap) {
            init_hash_table (new_cap);
            int mask = hash_cap - 1;
            for (int i = 0; i < count; i++) {
                int off = i * oid_byte_len;
                uint32 slot = hash_oid_at (oid_bytes, off) & (uint32) mask;
                while (hash_buckets[slot] >= 0) {
                    slot = (slot + 1) & (uint32) mask;
                }
                hash_buckets[slot] = i;
            }
        }

        private inline uint32 hash_oid_at (uint8[] buf, int byte_off) {
            uint32 h = (uint32) buf[byte_off]
                | ((uint32) buf[byte_off + 1] << 8)
                | ((uint32) buf[byte_off + 2] << 16)
                | ((uint32) buf[byte_off + 3] << 24);
            return h;
        }

        private void insert_hash (int idx) {
            int mask = hash_cap - 1;
            int off = idx * oid_byte_len;
            uint32 slot = hash_oid_at (oid_bytes, off) & (uint32) mask;
            while (hash_buckets[slot] >= 0) {
                int existing = hash_buckets[slot];
                if (oids_equal (oid_bytes, existing * oid_byte_len, oid_bytes, off)) {
                    return;
                }
                slot = (slot + 1) & (uint32) mask;
            }
            hash_buckets[slot] = idx;
        }

        private int find_index_raw (uint8[] key_buf, int key_off) {
            int mask = hash_cap - 1;
            uint32 slot = hash_oid_at (key_buf, key_off) & (uint32) mask;
            while (hash_buckets[slot] >= 0) {
                int idx = hash_buckets[slot];
                if (oids_equal (oid_bytes, idx * oid_byte_len, key_buf, key_off)) {
                    return idx;
                }
                slot = (slot + 1) & (uint32) mask;
            }
            return -1;
        }

        private inline bool oids_equal (uint8[] a, int a_off, uint8[] b, int b_off) {
            for (int i = 0; i < oid_byte_len; i++) {
                if (a[a_off + i] != b[b_off + i]) {
                    return false;
                }
            }
            return true;
        }

        private void ensure_commit_capacity (int needed) {
            if (needed <= cap) {
                return;
            }
            int new_cap = cap * 2;
            while (new_cap < needed) {
                new_cap *= 2;
            }
            cap = new_cap;
            oid_bytes.resize (cap * oid_byte_len);
            parent_start.resize (cap);
            parent_len.resize (cap);
            author_id.resize (cap);
            committer_id.resize (cap);
            author_time.resize (cap);
            author_tz_min.resize (cap);
            committer_time.resize (cap);
            subject_offset.resize (cap);
            subject_len.resize (cap);
        }

        private void ensure_parent_capacity (int needed) {
            if (needed <= p_cap) {
                return;
            }
            int new_cap = p_cap * 2;
            while (new_cap < needed) {
                new_cap *= 2;
            }
            p_cap = new_cap;
            parent_oid_bytes.resize (p_cap * oid_byte_len);
            parent_index.resize (p_cap);
        }

        private int intern_signature (string name, string email) {
            string key = "%s\x01%s".printf (name, email);
            if (sig_map.has_key (key)) {
                return sig_map.get (key);
            }
            int id = sig_names.size;
            sig_names.add (name);
            sig_emails.add (email);
            sig_names_folded.add (name.casefold ());
            sig_map.set (key, id);
            return id;
        }

        private int append_subject (string subject) {
            int off = (int) subject_pool.len;
            if (subject.length > 0) {
                unowned uint8[] data = subject.data;
                subject_pool.append (data);
            }
            return off;
        }

        private static int16 parse_iso_tz_min (string iso) {
            int len = iso.length;
            if (len == 0) {
                return 0;
            }
            if (iso[len - 1] == 'Z') {
                return 0;
            }
            if (len >= 6 && iso[len - 3] == ':') {
                char sign_c = iso[len - 6];
                if (sign_c == '+' || sign_c == '-') {
                    int h0 = iso[len - 5] - '0';
                    int h1 = iso[len - 4] - '0';
                    int m0 = iso[len - 2] - '0';
                    int m1 = iso[len - 1] - '0';
                    if (h0 >= 0 && h0 <= 9 && h1 >= 0 && h1 <= 9
                        && m0 >= 0 && m0 <= 9 && m1 >= 0 && m1 <= 9) {
                        int mins = (h0 * 10 + h1) * 60 + (m0 * 10 + m1);
                        return (int16) (sign_c == '-' ? -mins : mins);
                    }
                }
            }
            return 0;
        }

        public int append_commit (Commit c) {
            int idx = count;
            ensure_commit_capacity (idx + 1);
            if ((idx + 1) * 10 >= hash_cap * 6) {
                rehash (hash_cap * 2);
            }

            if (!Oid.hex_to_bytes (c.oid.hex, oid_bytes, idx * oid_byte_len, oid_byte_len)) {
                for (int b = 0; b < oid_byte_len; b++) {
                    oid_bytes[idx * oid_byte_len + b] = 0;
                }
            }

            int n_p = c.parent_count;
            parent_start[idx] = p_count;
            parent_len[idx] = (uint16) n_p;
            ensure_parent_capacity (p_count + n_p);
            for (int i = 0; i < n_p; i++) {
                string p_hex = c.parent_hex (i);
                int p_pos = p_count + i;
                Oid.hex_to_bytes (p_hex, parent_oid_bytes, p_pos * oid_byte_len, oid_byte_len);
                parent_index[p_pos] = find_index_raw (parent_oid_bytes, p_pos * oid_byte_len);
            }
            p_count += n_p;

            author_id[idx] = intern_signature (c.author.name, c.author.email);
            committer_id[idx] = intern_signature (c.committer.name, c.committer.email);
            author_time[idx] = c.author.when.to_unix ();
            author_tz_min[idx] = (int16) (c.author.when.get_utc_offset () / (60 * 1000000));
            committer_time[idx] = c.committer.when.to_unix ();
            subject_offset[idx] = append_subject (c.subject);
            subject_len[idx] = c.subject.length;

            if (c.reflog_selector != null && c.reflog_selector != "") {
                if (reflog_selectors == null) {
                    reflog_selectors = new Gee.HashMap<int, string> ();
                }
                reflog_selectors.set (idx, c.reflog_selector);
            }
            if (c.reflog_message != null && c.reflog_message != "") {
                if (reflog_messages == null) {
                    reflog_messages = new Gee.HashMap<int, string> ();
                }
                reflog_messages.set (idx, c.reflog_message);
            }

            count = idx + 1;
            insert_hash (idx);
            return idx;
        }

        public int append_raw_fields (string[] fields, int offset, int stride) throws GitError {
            unowned string oid_hex = fields[offset];
            int idx = count;
            ensure_commit_capacity (idx + 1);
            if ((idx + 1) * 10 >= hash_cap * 6) {
                rehash (hash_cap * 2);
            }

            if (!Oid.hex_to_bytes (oid_hex, oid_bytes, idx * oid_byte_len, oid_byte_len)) {
                throw new GitError.PARSE ("Invalid OID '%s' in log oid", oid_hex);
            }

            // Parse space-separated parent hexes directly without split() allocations.
            unowned string p_str = fields[offset + 1];
            int plen = p_str.length;
            int n_p = 0;
            parent_start[idx] = p_count;
            int pos = 0;
            while (pos < plen) {
                while (pos < plen && (p_str[pos] == ' ' || p_str[pos] == '\t' || p_str[pos] == '\n' || p_str[pos] == '\r')) {
                    pos++;
                }
                if (pos >= plen) {
                    break;
                }
                int tok_start = pos;
                while (pos < plen && p_str[pos] != ' ' && p_str[pos] != '\t' && p_str[pos] != '\n' && p_str[pos] != '\r') {
                    pos++;
                }
                int tok_len = pos - tok_start;
                if (tok_len != oid_byte_len * 2) {
                    throw new GitError.PARSE ("Invalid parent OID length in log parent oid");
                }
                int p_slot = p_count + n_p;
                ensure_parent_capacity (p_slot + 1);
                if (!Oid.hex_to_bytes (p_str.substring (tok_start, tok_len), parent_oid_bytes, p_slot * oid_byte_len, oid_byte_len)) {
                    throw new GitError.PARSE ("Invalid parent OID in log parent oid");
                }
                parent_index[p_slot] = find_index_raw (parent_oid_bytes, p_slot * oid_byte_len);
                n_p++;
            }
            parent_len[idx] = (uint16) n_p;
            p_count += n_p;

            int64 at_ts;
            if (!int64.try_parse (fields[offset + 4], out at_ts, null, 10)) {
                throw new GitError.PARSE ("Invalid author unix timestamp '%s'", fields[offset + 4]);
            }
            int64 ct_ts;
            if (!int64.try_parse (fields[offset + 8], out ct_ts, null, 10)) {
                throw new GitError.PARSE ("Invalid committer unix timestamp '%s'", fields[offset + 8]);
            }

            author_id[idx] = intern_signature (fields[offset + 2], fields[offset + 3]);
            committer_id[idx] = intern_signature (fields[offset + 6], fields[offset + 7]);
            author_time[idx] = at_ts;
            author_tz_min[idx] = parse_iso_tz_min (fields[offset + 5]);
            committer_time[idx] = ct_ts;

            unowned string subj = fields[offset + 9];
            subject_offset[idx] = append_subject (subj);
            subject_len[idx] = subj.length;

            if (stride >= LogParser.REFLOG_FIELDS_PER_COMMIT && offset + 11 < fields.length) {
                unowned string sel = fields[offset + 10];
                unowned string rmsg = fields[offset + 11];
                if (sel != "") {
                    if (reflog_selectors == null) {
                        reflog_selectors = new Gee.HashMap<int, string> ();
                    }
                    reflog_selectors.set (idx, sel);
                }
                if (rmsg != "") {
                    if (reflog_messages == null) {
                        reflog_messages = new Gee.HashMap<int, string> ();
                    }
                    reflog_messages.set (idx, rmsg);
                }
            }

            count = idx + 1;
            insert_hash (idx);
            return idx;
        }

        public int index_of_hex (string hex) {
            if (!Oid.hex_to_bytes (hex, tmp_oid_buf, 0, oid_byte_len)) {
                return -1;
            }
            return find_index_raw (tmp_oid_buf, 0);
        }

        public Oid oid_at (int idx) {
            return Oid (Oid.bytes_to_hex (oid_bytes, idx * oid_byte_len, oid_byte_len));
        }

        public string oid_hex_at (int idx) {
            return Oid.bytes_to_hex (oid_bytes, idx * oid_byte_len, oid_byte_len);
        }

        public int parent_count_at (int idx) {
            return (int) parent_len[idx];
        }

        public string parent_hex_at (int idx, int p_idx) {
            int pos = parent_start[idx] + p_idx;
            return Oid.bytes_to_hex (parent_oid_bytes, pos * oid_byte_len, oid_byte_len);
        }

        public int parent_index_at (int idx, int p_idx) {
            int pos = parent_start[idx] + p_idx;
            int pi = parent_index[pos];
            if (pi < 0) {
                pi = find_index_raw (parent_oid_bytes, pos * oid_byte_len);
                if (pi >= 0) {
                    parent_index[pos] = pi;
                }
            }
            return pi;
        }

        public string subject_at (int idx) {
            int len = subject_len[idx];
            if (len <= 0) {
                return "";
            }
            int off = subject_offset[idx];
            var buf = new uint8[len + 1];
            GLib.Memory.copy (buf, (uint8*) subject_pool.data + off, len);
            buf[len] = 0;
            return ((string) buf).dup ();
        }

        public string author_name_at (int idx) {
            return sig_names.get (author_id[idx]);
        }

        public int64 author_time_at (int idx) {
            return author_time[idx];
        }

        public string? reflog_selector_at (int idx) {
            return (reflog_selectors != null && reflog_selectors.has_key (idx))
                ? reflog_selectors.get (idx) : null;
        }

        public string? reflog_message_at (int idx) {
            return (reflog_messages != null && reflog_messages.has_key (idx))
                ? reflog_messages.get (idx) : null;
        }

        private GLib.TimeZone timezone_for_offset (int16 tz_min) {
            if (tz_min == 0) {
                return new GLib.TimeZone.utc ();
            }
            if (tz_cache == null) {
                tz_cache = new Gee.HashMap<int, GLib.TimeZone> ();
            }
            if (tz_cache.has_key ((int) tz_min)) {
                return tz_cache.get ((int) tz_min);
            }
            int abs_m = tz_min < 0 ? -tz_min : tz_min;
            string ident = "%c%02d:%02d".printf (tz_min < 0 ? '-' : '+', abs_m / 60, abs_m % 60);
            GLib.TimeZone tz;
            try {
                tz = new GLib.TimeZone.identifier (ident);
            } catch (GLib.Error e) {
                tz = new GLib.TimeZone.utc ();
            }
            tz_cache.set ((int) tz_min, tz);
            return tz;
        }

        public Commit commit_at (int idx) {
            var oid = oid_at (idx);
            int n_p = (int) parent_len[idx];
            var parents = new Gee.ArrayList<Oid?> ();
            int p_base = parent_start[idx];
            for (int i = 0; i < n_p; i++) {
                parents.add (Oid (Oid.bytes_to_hex (parent_oid_bytes, (p_base + i) * oid_byte_len, oid_byte_len)));
            }

            int aid = author_id[idx];
            var a_utc = new GLib.DateTime.from_unix_utc (author_time[idx]);
            var a_when = (author_tz_min[idx] == 0) ? a_utc : a_utc.to_timezone (timezone_for_offset (author_tz_min[idx]));
            var author = new Signature (sig_names.get (aid), sig_emails.get (aid), a_when);

            int cid = committer_id[idx];
            var c_when = new GLib.DateTime.from_unix_utc (committer_time[idx]);
            var committer = new Signature (sig_names.get (cid), sig_emails.get (cid), c_when);

            return new Commit (
                oid,
                parents,
                author,
                committer,
                subject_at (idx),
                reflog_selector_at (idx),
                reflog_message_at (idx)
            );
        }

        public bool matches_filter (int idx, string lower_needle, bool needle_is_ascii) {
            if (lower_needle in sig_names_folded.get (author_id[idx])) {
                return true;
            }
            int len = subject_len[idx];
            int off = subject_offset[idx];
            if (len > 0) {
                if (needle_is_ascii && subject_is_ascii (off, len)) {
                    if (ascii_contains_ci (off, len, lower_needle)) {
                        return true;
                    }
                } else {
                    if (lower_needle in subject_at (idx).casefold ()) {
                        return true;
                    }
                }
            }
            return oid_has_prefix_ci (idx, lower_needle);
        }

        private bool subject_is_ascii (int off, int len) {
            unowned uint8[] pool = subject_pool.data;
            for (int i = 0; i < len; i++) {
                if (pool[off + i] >= 0x80) {
                    return false;
                }
            }
            return true;
        }

        private bool ascii_contains_ci (int off, int len, string lower_needle) {
            int nlen = lower_needle.length;
            if (nlen == 0) {
                return true;
            }
            if (nlen > len) {
                return false;
            }
            unowned uint8[] pool = subject_pool.data;
            int limit = len - nlen;
            for (int i = 0; i <= limit; i++) {
                bool ok = true;
                for (int j = 0; j < nlen; j++) {
                    uint8 c = pool[off + i + j];
                    if (c >= 'A' && c <= 'Z') {
                        c += 32;
                    }
                    if ((char) c != lower_needle[j]) {
                        ok = false;
                        break;
                    }
                }
                if (ok) {
                    return true;
                }
            }
            return false;
        }

        private bool oid_has_prefix_ci (int idx, string lower_needle) {
            int nlen = lower_needle.length;
            if (nlen == 0 || nlen > oid_byte_len * 2) {
                return false;
            }
            const string HEX = "0123456789abcdef";
            int base_off = idx * oid_byte_len;
            for (int i = 0; i < nlen; i++) {
                uint8 b = oid_bytes[base_off + (i >> 1)];
                char ch = ((i & 1) == 0) ? HEX[b >> 4] : HEX[b & 0x0f];
                if (ch != lower_needle[i]) {
                    return false;
                }
            }
            return true;
        }
    }

    /**
     * Compact column store for {@link GraphRow} lane & edge geometry.
     * Constructs {@link GraphRow} objects on demand only for visible rows.
     */
    public class GraphRowStore : GLib.Object {
        public int count { get; private set; default = 0; }

        private int cap = 256;
        private uint16[] lanes;
        private uint8[] colors;
        private uint16[] lane_counts;
        private uint8[] flags;
        private int[] edge_start;
        private uint16[] edge_len;

        private int e_count = 0;
        private int e_cap = 1024;
        private uint64[] edge_pool;

        public GraphRowStore () {
            lanes = new uint16[cap];
            colors = new uint8[cap];
            lane_counts = new uint16[cap];
            flags = new uint8[cap];
            edge_start = new int[cap];
            edge_len = new uint16[cap];
            edge_pool = new uint64[e_cap];
        }

        private void ensure_row_capacity (int needed) {
            if (needed <= cap) {
                return;
            }
            int new_cap = cap * 2;
            while (new_cap < needed) {
                new_cap *= 2;
            }
            cap = new_cap;
            lanes.resize (cap);
            colors.resize (cap);
            lane_counts.resize (cap);
            flags.resize (cap);
            edge_start.resize (cap);
            edge_len.resize (cap);
        }

        private void ensure_edge_capacity (int needed) {
            if (needed <= e_cap) {
                return;
            }
            int new_cap = e_cap * 2;
            while (new_cap < needed) {
                new_cap *= 2;
            }
            e_cap = new_cap;
            edge_pool.resize (e_cap);
        }

        private static inline uint64 pack_edge (GraphEdge e) {
            return ((uint64) (uint16) e.from_lane)
                | (((uint64) (uint16) e.to_lane) << 16)
                | (((uint64) (uint8) e.color) << 32)
                | (((uint64) (uint8) e.kind) << 40);
        }

        private static inline GraphEdge unpack_edge (uint64 packed) {
            return GraphEdge (
                (int) (uint16) (packed & 0xffff),
                (int) (uint16) ((packed >> 16) & 0xffff),
                (int) (uint8) ((packed >> 32) & 0xff),
                (EdgeKind) (uint8) ((packed >> 40) & 0xff)
            );
        }

        public void append_raw (
            int lane,
            int color,
            int lane_count,
            bool is_merge,
            bool is_root,
            GraphEdge[] edges,
            int n_edges
        ) {
            int idx = count;
            ensure_row_capacity (idx + 1);
            lanes[idx] = (uint16) lane;
            colors[idx] = (uint8) color;
            lane_counts[idx] = (uint16) lane_count;
            flags[idx] = (uint8) ((is_merge ? 1 : 0) | (is_root ? 2 : 0));
            edge_start[idx] = e_count;
            edge_len[idx] = (uint16) n_edges;

            ensure_edge_capacity (e_count + n_edges);
            for (int i = 0; i < n_edges; i++) {
                edge_pool[e_count + i] = pack_edge (edges[i]);
            }
            e_count += n_edges;
            count = idx + 1;
        }

        public void append_graph_row (GraphRow g) {
            int idx = count;
            ensure_row_capacity (idx + 1);
            lanes[idx] = (uint16) g.lane;
            colors[idx] = (uint8) g.color;
            lane_counts[idx] = (uint16) g.lane_count;
            flags[idx] = (uint8) ((g.is_merge ? 1 : 0) | (g.is_root ? 2 : 0));
            var list = g.edges;
            int n_edges = list.size;
            edge_start[idx] = e_count;
            edge_len[idx] = (uint16) n_edges;

            ensure_edge_capacity (e_count + n_edges);
            for (int i = 0; i < n_edges; i++) {
                edge_pool[e_count + i] = pack_edge (list.get (i));
            }
            e_count += n_edges;
            count = idx + 1;
        }

        public GraphRow row_at (int idx, Oid oid) {
            int n_edges = (int) edge_len[idx];
            int start = edge_start[idx];
            var out_edges = new GraphEdge[n_edges];
            for (int i = 0; i < n_edges; i++) {
                out_edges[i] = unpack_edge (edge_pool[start + i]);
            }
            uint8 fl = flags[idx];
            return new GraphRow (
                oid,
                (int) lanes[idx],
                (int) colors[idx],
                (owned) out_edges,
                (int) lane_counts[idx],
                (fl & 1) != 0,
                (fl & 2) != 0
            );
        }
    }
}
