namespace NoGit.Core {

    /**
     * Line-normalization and fast block similarity scoring for Investigate search.
     */
    public class Similarity : GLib.Object {

        public static string normalize_line (string line, bool ignore_whitespace) {
            string trimmed_cr = line;
            if (trimmed_cr.has_suffix ("\r")) {
                trimmed_cr = trimmed_cr.substring (0, trimmed_cr.length - 1);
            }
            if (!ignore_whitespace) {
                return trimmed_cr;
            }
            var sb = new GLib.StringBuilder ();
            bool in_ws = false;
            bool seen_non_ws = false;
            for (int i = 0; i < trimmed_cr.length; i++) {
                char c = trimmed_cr[i];
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                    if (seen_non_ws) {
                        in_ws = true;
                    }
                } else {
                    if (in_ws) {
                        sb.append_c (' ');
                        in_ws = false;
                    }
                    sb.append_c (c);
                    seen_non_ws = true;
                }
            }
            return sb.str;
        }

        private class SubstringCandidate {
            public string text;
            public int score;
            public SubstringCandidate (string text, int score) {
                this.text = text;
                this.score = score;
            }
        }

        /**
         * Extract up to `max_count` distinctive non-trivial lines from `selection`
         * for `git log -S` pre-filtering.
         */
        public static Gee.ArrayList<string> distinctive_substrings (string selection, int max_count = 3) {
            var result = new Gee.ArrayList<string> ();
            if (selection == "" || max_count <= 0) {
                return result;
            }

            string[] lines = selection.split ("\n");
            var seen = new Gee.HashSet<string> ();
            var candidates = new Gee.ArrayList<SubstringCandidate> ();

            for (int i = 0; i < lines.length; i++) {
                string clean = lines[i].strip ();
                if (clean.length < 4 || seen.contains (clean)) {
                    continue;
                }
                int alnum_count = 0;
                int unique_chars = 0;
                bool[] used = new bool[128];
                for (int j = 0; j < clean.length; j++) {
                    char c = clean[j];
                    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
                        alnum_count++;
                    }
                    uint8 ub = (uint8) c;
                    if (ub < 128 && !used[ub]) {
                        used[ub] = true;
                        unique_chars++;
                    }
                }
                if (alnum_count < 3) {
                    continue;
                }
                seen.add (clean);
                int score = clean.length + alnum_count * 2 + unique_chars * 3;
                candidates.add (new SubstringCandidate (clean, score));
            }

            // Fallback: if all lines were very short, keep longest non-empty line >= 2 chars.
            if (candidates.size == 0) {
                for (int i = 0; i < lines.length; i++) {
                    string clean = lines[i].strip ();
                    if (clean.length >= 2 && !seen.contains (clean)) {
                        seen.add (clean);
                        candidates.add (new SubstringCandidate (clean, clean.length));
                    }
                }
            }

            candidates.sort ((a, b) => {
                if (b.score != a.score) {
                    return b.score - a.score;
                }
                return strcmp (a.text, b.text);
            });

            int limit = int.min (max_count, candidates.size);
            for (int i = 0; i < limit; i++) {
                result.add (candidates[i].text);
            }
            return result;
        }

        /**
         * Find the best matching window in `haystack_lines` for `needle_lines`.
         * Sets 1-based inclusive `best_start` / `best_end` (0 when empty) and
         * returns similarity in [0.0, 1.0].
         */
        public static double best_window (
            string[] needle_lines,
            string[] haystack_lines,
            bool ignore_whitespace,
            out int best_start,
            out int best_end
        ) {
            best_start = 0;
            best_end = 0;
            if (needle_lines.length == 0 || haystack_lines.length == 0) {
                return 0.0;
            }

            string[] needle = new string[needle_lines.length];
            bool any_non_empty = false;
            for (int i = 0; i < needle_lines.length; i++) {
                needle[i] = normalize_line (needle_lines[i], ignore_whitespace);
                if (needle[i] != "") {
                    any_non_empty = true;
                }
            }
            if (!any_non_empty) {
                return 0.0;
            }

            string[] hay = new string[haystack_lines.length];
            for (int i = 0; i < haystack_lines.length; i++) {
                hay[i] = normalize_line (haystack_lines[i], ignore_whitespace);
            }

            if (needle.length == 1) {
                return best_single_line (needle[0], hay, out best_start, out best_end);
            }

            // Fast exact contiguous scan first.
            if (hay.length >= needle.length) {
                for (int start = 0; start <= hay.length - needle.length; start++) {
                    bool match = true;
                    for (int k = 0; k < needle.length; k++) {
                        if (hay[start + k] != needle[k]) {
                            match = false;
                            break;
                        }
                    }
                    if (match) {
                        best_start = start + 1;
                        best_end = start + needle.length;
                        return 1.0;
                    }
                }
            }

            // Sliding multiset overlap to shortlist top candidate windows in O(hay.length).
            var needle_counts = new Gee.HashMap<string, int> ();
            int needle_total = 0;
            for (int i = 0; i < needle.length; i++) {
                if (needle[i] == "") {
                    continue;
                }
                needle_total++;
                needle_counts[needle[i]] = (needle_counts.has_key (needle[i]) ? needle_counts[needle[i]] : 0) + 1;
            }
            if (needle_total == 0) {
                return 0.0;
            }

            int win = int.min (needle.length, hay.length);
            var win_counts = new Gee.HashMap<string, int> ();
            int overlap = 0;

            for (int i = 0; i < win; i++) {
                string s = hay[i];
                if (s != "" && needle_counts.has_key (s)) {
                    int prev = win_counts.has_key (s) ? win_counts[s] : 0;
                    if (prev < needle_counts[s]) {
                        overlap++;
                    }
                    win_counts[s] = prev + 1;
                }
            }

            const int MAX_CANDIDATES = 16;
            int[] cand_starts = new int[MAX_CANDIDATES];
            int[] cand_scores = new int[MAX_CANDIDATES];
            int cand_count = 0;

            int max_start = hay.length - win;
            for (int start = 0; start <= max_start; start++) {
                if (start > 0) {
                    string outgoing = hay[start - 1];
                    if (outgoing != "" && needle_counts.has_key (outgoing)) {
                        int prev = win_counts[outgoing];
                        if (prev <= needle_counts[outgoing]) {
                            overlap--;
                        }
                        if (prev <= 1) {
                            win_counts.unset (outgoing);
                        } else {
                            win_counts[outgoing] = prev - 1;
                        }
                    }
                    string incoming = hay[start + win - 1];
                    if (incoming != "" && needle_counts.has_key (incoming)) {
                        int prev = win_counts.has_key (incoming) ? win_counts[incoming] : 0;
                        if (prev < needle_counts[incoming]) {
                            overlap++;
                        }
                        win_counts[incoming] = prev + 1;
                    }
                }

                if (overlap > 0) {
                    if (cand_count < MAX_CANDIDATES) {
                        cand_starts[cand_count] = start;
                        cand_scores[cand_count] = overlap;
                        cand_count++;
                    } else {
                        int min_idx = 0;
                        for (int c = 1; c < cand_count; c++) {
                            if (cand_scores[c] < cand_scores[min_idx]) {
                                min_idx = c;
                            }
                        }
                        if (overlap > cand_scores[min_idx]) {
                            cand_starts[min_idx] = start;
                            cand_scores[min_idx] = overlap;
                        }
                    }
                }
            }

            double best_sim = 0.0;
            for (int c = 0; c < cand_count; c++) {
                int s0 = cand_starts[c];
                int e0 = s0 + win;
                double sim = score_block (needle, hay, s0, e0);
                if (sim > best_sim) {
                    best_sim = sim;
                    best_start = s0 + 1;
                    best_end = e0;
                }
            }

            // If no full normalized line overlapped (e.g. every line in a small block was tweaked),
            // anchor around the best matching line and score around it.
            if (cand_count == 0 && hay.length <= 20000) {
                int anchor_start;
                int anchor_end;
                double line_sim = best_single_line (needle[0], hay, out anchor_start, out anchor_end);
                if (line_sim > 0.3 && anchor_start > 0) {
                    int s0 = (anchor_start - 1).clamp (0, hay.length - win);
                    int e0 = s0 + win;
                    best_sim = score_block (needle, hay, s0, e0);
                    best_start = s0 + 1;
                    best_end = e0;
                }
            }

            return best_sim;
        }

        private static double best_single_line (
            string needle,
            string[] hay,
            out int best_start,
            out int best_end
        ) {
            best_start = 0;
            best_end = 0;
            if (needle == "") {
                return 0.0;
            }
            for (int i = 0; i < hay.length; i++) {
                if (hay[i] == needle) {
                    best_start = i + 1;
                    best_end = i + 1;
                    return 1.0;
                }
            }
            double best = 0.0;
            int min_len = needle.length / 3;
            int max_len = needle.length * 3 + 8;
            for (int i = 0; i < hay.length; i++) {
                string h = hay[i];
                if (h == "" || h.length < min_len || h.length > max_len) {
                    continue;
                }
                double sim = token_dice (needle, h);
                if (sim > best) {
                    best = sim;
                    best_start = i + 1;
                    best_end = i + 1;
                }
            }
            return best;
        }

        private static double score_block (string[] needle, string[] hay, int start, int end) {
            int len_h = end - start;
            if (len_h <= 0 || needle.length == 0) {
                return 0.0;
            }
            int limit_n = needle.length;
            double total = 0.0;
            for (int i = 0; i < limit_n; i++) {
                string n = needle[i];
                if (i < len_h && hay[start + i] == n) {
                    total += 1.0;
                    continue;
                }
                double best_line = 0.0;
                int search_lo = int.max (0, i - 2);
                int search_hi = int.min (len_h - 1, i + 2);
                for (int j = search_lo; j <= search_hi; j++) {
                    if (hay[start + j] == n) {
                        best_line = 0.95;
                        break;
                    }
                    double d = token_dice (n, hay[start + j]);
                    if (d > best_line) {
                        best_line = d;
                    }
                }
                total += best_line;
            }
            return (total / (double) limit_n).clamp (0.0, 1.0);
        }

        private static double token_dice (string a, string b) {
            if (a == b) {
                return 1.0;
            }
            if (a.length < 2 || b.length < 2) {
                return 0.0;
            }
            var bigrams_a = new Gee.HashMap<uint16, int> ();
            int count_a = a.length - 1;
            for (int i = 0; i < count_a; i++) {
                uint16 bg = ((uint16) (uint8) a[i] << 8) | (uint8) a[i + 1];
                bigrams_a[bg] = (bigrams_a.has_key (bg) ? bigrams_a[bg] : 0) + 1;
            }
            int matches = 0;
            int count_b = b.length - 1;
            for (int i = 0; i < count_b; i++) {
                uint16 bg = ((uint16) (uint8) b[i] << 8) | (uint8) b[i + 1];
                int avail = bigrams_a.has_key (bg) ? bigrams_a[bg] : 0;
                if (avail > 0) {
                    matches++;
                    bigrams_a[bg] = avail - 1;
                }
            }
            return (2.0 * matches) / (double) (count_a + count_b);
        }
    }
}
