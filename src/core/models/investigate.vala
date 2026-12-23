namespace NoGit.Core {

    public enum InvestigateMatchKind {
        LINE_HISTORY,
        BLAME_ORIGIN,
        SEARCH_EXACT,
        SEARCH_SIMILAR
    }

    /**
     * A commit hit discovered by the Investigate tool (either exact line
     * history or pickaxe + similarity block search).
     */
    public class InvestigateHit : GLib.Object {
        public Commit commit { get; construct; }
        public string path { get; construct; }
        public int start_line { get; construct; }
        public int end_line { get; construct; }
        public double similarity { get; construct; }
        public InvestigateMatchKind kind { get; construct; }
        public string snippet { get; construct; }

        public InvestigateHit (
            Commit commit,
            string path,
            int start_line,
            int end_line,
            double similarity,
            InvestigateMatchKind kind,
            string snippet = ""
        ) {
            Object (
                commit: commit,
                path: path,
                start_line: start_line,
                end_line: end_line,
                similarity: similarity,
                kind: kind,
                snippet: snippet
            );
        }
    }
}
