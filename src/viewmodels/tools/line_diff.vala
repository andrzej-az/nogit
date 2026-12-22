namespace NoGit.ViewModels {

    /** Lines `[a_start, a_end)` of the old text become lines `[b_start, b_end)` of the new one. */
    public class LineDiffHunk : GLib.Object {
        public int a_start { get; construct; }
        public int a_end { get; construct; }
        public int b_start { get; construct; }
        public int b_end { get; construct; }

        public LineDiffHunk (int a_start, int a_end, int b_start, int b_end) {
            Object (a_start: a_start, a_end: a_end, b_start: b_start, b_end: b_end);
        }

        /** How many lines the hunk adds (negative: removes). */
        public int delta {
            get { return (b_end - b_start) - (a_end - a_start); }
        }
    }

    /** Line diff (Myers, after trimming the common head and tail). No GTK. */
    public class LineDiff : GLib.Object {

        /**
         * Hunks turning `a` into `b`, in order, separated by at least one equal line; null when
         * more than `max_edits` inserted plus deleted lines would be needed.
         */
        public static Gee.ArrayList<LineDiffHunk>? diff (Gee.List<string> a, Gee.List<string> b,
                                                          int max_edits = 4000) {
            var hunks = new Gee.ArrayList<LineDiffHunk> ();
            int n = a.size;
            int m = b.size;
            int pre = 0;
            while (pre < n && pre < m && a.get (pre) == b.get (pre)) {
                pre++;
            }
            int suf = 0;
            while (suf < n - pre && suf < m - pre && a.get (n - 1 - suf) == b.get (m - 1 - suf)) {
                suf++;
            }
            int big_n = n - pre - suf;
            int big_m = m - pre - suf;
            if (big_n == 0 && big_m == 0) {
                return hunks;
            }
            if (big_n == 0 || big_m == 0) {
                if (big_n + big_m > max_edits) {
                    return null;
                }
                hunks.add (new LineDiffHunk (pre, pre + big_n, pre, pre + big_m));
                return hunks;
            }

            // Lines as ids, so the inner loop compares ints.
            var ids = new Gee.HashMap<string, int> ();
            var av = new int[big_n];
            var bv = new int[big_m];
            for (int i = 0; i < big_n; i++) {
                av[i] = line_id (ids, a.get (pre + i));
            }
            for (int i = 0; i < big_m; i++) {
                bv[i] = line_id (ids, b.get (pre + i));
            }

            int limit = int.min (big_n + big_m, max_edits);
            int off = limit + 1;
            var v = new int[2 * limit + 3];
            var trace = new Gee.ArrayList<IntArray> ();
            int found = -1;
            for (int d = 0; d <= limit && found < 0; d++) {
                trace.add (new IntArray.copy_of (v));
                for (int k = -d; k <= d; k += 2) {
                    int x;
                    if (k == -d || (k != d && v[off + k - 1] < v[off + k + 1])) {
                        x = v[off + k + 1];
                    } else {
                        x = v[off + k - 1] + 1;
                    }
                    int y = x - k;
                    while (x < big_n && y < big_m && av[x] == bv[y]) {
                        x++;
                        y++;
                    }
                    v[off + k] = x;
                    if (x >= big_n && y >= big_m) {
                        found = d;
                        break;
                    }
                }
            }
            if (found < 0) {
                return null;
            }

            // Walk back from the end; each step of d is one inserted or deleted line.
            var edits = new Gee.ArrayList<LineDiffHunk> ();
            int cx = big_n;
            int cy = big_m;
            for (int d = found; d > 0; d--) {
                var tv = trace.get (d).data;
                int k = cx - cy;
                int prev_k = (k == -d || (k != d && tv[off + k - 1] < tv[off + k + 1])) ? k + 1 : k - 1;
                int prev_x = tv[off + prev_k];
                int prev_y = prev_x - prev_k;
                while (cx > prev_x && cy > prev_y) {
                    cx--;
                    cy--;
                }
                edits.add (new LineDiffHunk (prev_x, cx, prev_y, cy));
                cx = prev_x;
                cy = prev_y;
            }

            // Join touching edits into hunks, in forward order.
            int hs = -1, he = 0, hbs = 0, hbe = 0;
            for (int i = edits.size - 1; i >= 0; i--) {
                var e = edits.get (i);
                if (hs >= 0 && e.a_start == he && e.b_start == hbe) {
                    he = e.a_end;
                    hbe = e.b_end;
                    continue;
                }
                if (hs >= 0) {
                    hunks.add (new LineDiffHunk (pre + hs, pre + he, pre + hbs, pre + hbe));
                }
                hs = e.a_start;
                he = e.a_end;
                hbs = e.b_start;
                hbe = e.b_end;
            }
            if (hs >= 0) {
                hunks.add (new LineDiffHunk (pre + hs, pre + he, pre + hbs, pre + hbe));
            }
            return hunks;
        }

        private static int line_id (Gee.HashMap<string, int> ids, string line) {
            if (ids.has_key (line)) {
                return ids.get (line);
            }
            int id = ids.size;
            ids.set (line, id);
            return id;
        }

        /* One snapshot of the furthest-reaching x per diagonal. */
        private class IntArray : GLib.Object {
            public int[] data;

            public IntArray.copy_of (int[] src) {
                data = new int[src.length];
                GLib.Memory.copy (data, src, sizeof (int) * src.length);
            }
        }
    }
}
