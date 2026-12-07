namespace NoGit.Git {

    /**
     * Pure parser for `git push --porcelain` stdout lines:
     * `<flag>\t<src>:<dst>\t<summary>`.
     */
    public class PushParser : GLib.Object {

        public static PushResult parse (string stdout_text, Gee.List<string>? server_messages = null) {
            var refs = new Gee.ArrayList<PushRefResult> ();
            foreach (unowned string raw in stdout_text.split ("\n")) {
                string line = raw.chomp ();
                if (line == "" || line.has_prefix ("To ") || line == "Done") {
                    continue;
                }
                string[] parts = line.split ("\t");
                if (parts.length < 3) {
                    continue;
                }
                string flag_str = parts[0];
                string refspec = parts[1];
                string summary = parts[2].strip ();

                PushRefFlag flag = parse_flag (flag_str);
                string src = refspec;
                string dst = refspec;
                int colon = refspec.index_of_char (':');
                if (colon >= 0) {
                    src = refspec.substring (0, colon);
                    dst = refspec.substring (colon + 1);
                }

                string? reason = extract_reason (summary);
                refs.add (new PushRefResult (flag, src, dst, summary, reason));
            }
            return new PushResult (refs, server_messages);
        }

        private static PushRefFlag parse_flag (string flag_str) {
            switch (flag_str) {
                case "*": return PushRefFlag.NEW;
                case " ": return PushRefFlag.FAST_FORWARD;
                case "+": return PushRefFlag.FORCED;
                case "-": return PushRefFlag.DELETED;
                case "=": return PushRefFlag.UP_TO_DATE;
                case "!": return PushRefFlag.REJECTED;
                default: return PushRefFlag.OTHER;
            }
        }

        private static string? extract_reason (string summary) {
            int lparen = summary.last_index_of_char ('(');
            int rparen = (lparen >= 0) ? summary.last_index_of_char (')') : -1;
            if (lparen >= 0 && rparen > lparen) {
                string inner = summary.substring (lparen + 1, rparen - lparen - 1).strip ();
                return inner != "" ? inner : null;
            }
            return null;
        }
    }
}
