namespace NoGit.Git {

    public enum ProgressOpKind {
        FETCH,
        CLONE,
        PUSH,
        REBASE,
        MAINTENANCE
    }

    public class ProgressUpdate : GLib.Object {
        public string phase { get; construct; }
        /** Normalized [0.0, 1.0], or -1.0 when indeterminate. */
        public double fraction { get; construct; }
        public string detail { get; construct; }
        public bool is_server_message { get; construct; }
        public string? server_message { get; construct; }

        public ProgressUpdate (
            string phase,
            double fraction,
            string detail,
            bool is_server_message = false,
            string? server_message = null
        ) {
            Object (
                phase: phase,
                fraction: fraction,
                detail: detail,
                is_server_message: is_server_message,
                server_message: server_message
            );
        }
    }

    /**
     * Pure parser for `git --progress` stderr lines (fetch, clone, push).
     */
    public class ProgressParser : GLib.Object {
        public ProgressOpKind op_kind { get; construct; }
        private double last_fraction = -1.0;

        public ProgressParser (ProgressOpKind op_kind) {
            Object (op_kind: op_kind);
        }

        public ProgressUpdate? parse_line (string raw_line) {
            string line = raw_line.strip ();
            if (line == "") {
                return null;
            }

            if (line.has_prefix ("remote:")) {
                string body = line.substring ("remote:".length).strip ();
                if (body == "") {
                    return null;
                }
                if (body.has_prefix ("Total ")) {
                    return null;
                }
                var progress = try_parse_phase (body, true);
                if (progress != null) {
                    return progress;
                }
                return new ProgressUpdate ("", -1.0, "", true, body);
            }

            var local_prog = try_parse_phase (line, false);
            if (local_prog != null) {
                return local_prog;
            }

            if (line.has_prefix ("Cloning into ")) {
                return new ProgressUpdate ("Cloning", -1.0, "");
            }

            if (line.has_prefix ("Rebasing (")) {
                return parse_rebasing_progress (line);
            }

            if (is_known_git_status_line (line)) {
                return null;
            }

            return null;
        }

        private ProgressUpdate? parse_rebasing_progress (string line) {
            int lparen = line.index_of_char ('(');
            int rparen = (lparen >= 0) ? line.index_of_char (')', lparen) : -1;
            if (lparen < 0 || rparen <= lparen) {
                return null;
            }
            string inner = line.substring (lparen + 1, rparen - lparen - 1).strip ();
            string[] parts = inner.split ("/", 2);
            if (parts.length != 2) {
                return null;
            }
            int n = 0;
            int m = 0;
            if (!int.try_parse (parts[0].strip (), out n, null, 10)
                || !int.try_parse (parts[1].strip (), out m, null, 10)) {
                return null;
            }
            double frac = (m > 0 && n >= 0) ? ((double) n / (double) m).clamp (0.0, 1.0) : -1.0;
            if (frac >= 0.0) {
                if (frac < last_fraction) {
                    frac = last_fraction;
                } else {
                    last_fraction = frac;
                }
            }
            return new ProgressUpdate ("Rebasing", frac, "%d/%d".printf (n, m));
        }

        private ProgressUpdate? try_parse_phase (string text, bool from_remote) {
            string[] phases = {
                "Enumerating objects",
                "Counting objects",
                "Compressing objects",
                "Receiving objects",
                "Unpacking objects",
                "Resolving deltas",
                "Updating files",
                "Writing objects",
                "Expanding reachable commits in commit graph",
                "Finding extra edges in commit graph",
                "Computing commit graph generation numbers",
                "Writing out commit graph"
            };
            foreach (unowned string p in phases) {
                if (text.has_prefix (p + ":")) {
                    string rest = text.substring (p.length + 1).strip ();
                    double pct = -1.0;
                    string detail = parse_pct_and_detail (rest, out pct);
                    double weighted = weight_fraction (p, from_remote, pct);
                    if (weighted >= 0.0) {
                        if (weighted < last_fraction) {
                            weighted = last_fraction;
                        } else {
                            last_fraction = weighted;
                        }
                    }
                    string phase_label = from_remote ? "Remote: " + p : p;
                    return new ProgressUpdate (phase_label, weighted, detail);
                }
            }

            if (!from_remote && text.has_prefix ("Delta compression using up to ")) {
                double frac = (op_kind == ProgressOpKind.PUSH) ? 0.1 : -1.0;
                if (frac >= 0.0) {
                    if (frac < last_fraction) {
                        frac = last_fraction;
                    } else {
                        last_fraction = frac;
                    }
                }
                return new ProgressUpdate ("Compressing deltas", frac, "");
            }

            return null;
        }

        private static string parse_pct_and_detail (string rest, out double pct) {
            pct = -1.0;
            // Forms:
            //   "45% (450/1000), 1.2 MiB | 2.1 MiB/s"
            //   "100% (450/450), done."
            //   "5, done." (Enumerating objects)
            int pct_idx = rest.index_of_char ('%');
            if (pct_idx > 0) {
                string num_str = rest.substring (0, pct_idx).strip ();
                int val = 0;
                if (int.try_parse (num_str, out val, null, 10) && val >= 0 && val <= 100) {
                    pct = val / 100.0;
                }
            }

            string counts = "";
            string transfer = "";
            int lparen = rest.index_of_char ('(');
            int rparen = (lparen >= 0) ? rest.index_of_char (')', lparen) : -1;
            if (lparen >= 0 && rparen > lparen) {
                counts = rest.substring (lparen, rparen - lparen + 1);
                string after = rest.substring (rparen + 1).strip ();
                if (after.has_prefix (",")) {
                    after = after.substring (1).strip ();
                }
                if (after.has_suffix (", done.")) {
                    after = after.substring (0, after.length - ", done.".length).strip ();
                } else if (after == "done.") {
                    after = "";
                }
                transfer = after;
            } else {
                string cleaned = rest;
                if (cleaned.has_suffix (", done.")) {
                    cleaned = cleaned.substring (0, cleaned.length - ", done.".length).strip ();
                } else if (cleaned == "done.") {
                    cleaned = "";
                }
                transfer = cleaned;
            }

            if (counts != "" && transfer != "") {
                return "%s, %s".printf (counts, transfer);
            }
            if (counts != "") {
                return counts;
            }
            return transfer;
        }

        private double weight_fraction (string phase, bool from_remote, double pct) {
            if (pct < 0.0) {
                return -1.0;
            }
            switch (op_kind) {
                case ProgressOpKind.FETCH:
                    if (from_remote) {
                        return -1.0;
                    }
                    if (phase == "Receiving objects" || phase == "Unpacking objects") {
                        return 0.0 + pct * 0.8;
                    }
                    if (phase == "Resolving deltas") {
                        return 0.8 + pct * 0.2;
                    }
                    return pct;
                case ProgressOpKind.CLONE:
                    if (from_remote) {
                        return -1.0;
                    }
                    if (phase == "Receiving objects" || phase == "Unpacking objects") {
                        return 0.0 + pct * 0.7;
                    }
                    if (phase == "Resolving deltas") {
                        return 0.7 + pct * 0.15;
                    }
                    if (phase == "Updating files") {
                        return 0.85 + pct * 0.15;
                    }
                    return pct;
                case ProgressOpKind.PUSH:
                    if (phase == "Counting objects") {
                        return 0.0 + pct * 0.1;
                    }
                    if (phase == "Compressing objects") {
                        return 0.1 + pct * 0.2;
                    }
                    if (phase == "Writing objects") {
                        return 0.3 + pct * 0.7;
                    }
                    return -1.0;
                default:
                    return pct;
            }
        }

        private static bool is_known_git_status_line (string line) {
            return line == "done."
                || line == "Done"
                || line.has_prefix ("Total ")
                || line.has_prefix ("From ")
                || line.has_prefix ("To ")
                || line.has_prefix ("hint:")
                || line.has_prefix ("warning:")
                || line.has_prefix ("error:")
                || line.has_prefix ("fatal:")
                || line.has_prefix ("* ")
                || line.has_prefix ("- ")
                || line.has_prefix ("+ ")
                || line.has_prefix ("= ")
                || line.has_prefix ("! ")
                || line.has_prefix ("t ")
                || " -> " in line;
        }
    }
}
