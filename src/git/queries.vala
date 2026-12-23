using NoGit.Core;

namespace NoGit.Git {

    public enum LogOrder {
        TOPO,
        DATE
    }

    /**
     * Where a graph walk starts, by category, in place of the default `--branches --remotes
     * --tags HEAD`. A whole category is one flag; single refs and commit ids go in `tips`,
     * which travel over stdin so thousands of them cannot overflow argv.
     */
    public class RefSelection : GLib.Object {
        /** Every local branch (`--branches`). */
        public bool branches { get; set; default = false; }
        /** Every tag (`--tags`). */
        public bool tags { get; set; default = false; }
        /** HEAD, when it resolves to a commit. */
        public bool head { get; set; default = false; }
        /** Remotes whose branches are all walked (`--remotes=<name>`). */
        public Gee.ArrayList<string> remotes { get; set; default = new Gee.ArrayList<string> (); }
        /** Further full ref names or commit ids. */
        public Gee.ArrayList<string> tips { get; set; default = new Gee.ArrayList<string> (); }

        public bool is_empty {
            get { return !branches && !tags && !head && remotes.size == 0 && tips.size == 0; }
        }
    }

    public class LogQuery : GLib.Object {
        public Gee.ArrayList<string> revisions { get; set; default = new Gee.ArrayList<string> (); }
        /** When set (and `revisions` is empty), the walk starts only from these refs. */
        public RefSelection? selection { get; set; default = null; }
        public Gee.ArrayList<string> extra_revisions { get; set; default = new Gee.ArrayList<string> (); }
        public Gee.ArrayList<string> paths { get; set; default = new Gee.ArrayList<string> (); }
        public int max_count { get; set; default = -1; }
        public int skip { get; set; default = 0; }
        public LogOrder order { get; set; default = LogOrder.TOPO; }
        public bool first_parent { get; set; default = false; }
        public bool follow { get; set; default = false; }
        public bool include_reflog { get; set; default = false; }
        public bool walk_reflogs { get; set; default = false; }
        public bool no_walk { get; set; default = false; }
        public string? author { get; set; default = null; }
        public string? grep { get; set; default = null; }
        public GLib.DateTime? since { get; set; default = null; }
        public GLib.DateTime? until { get; set; default = null; }
    }

    public class PickaxeQuery : GLib.Object {
        public string search { get; set; default = ""; }
        public Gee.ArrayList<string> paths { get; set; default = new Gee.ArrayList<string> (); }
        public bool is_regex { get; set; default = false; }
        public int max_count { get; set; default = 200; }
        public string? revision { get; set; default = null; }
    }

    public enum DiffKind {
        WORKTREE_VS_INDEX,
        INDEX_VS_HEAD,
        WORKTREE_VS_HEAD,
        COMMIT,
        RANGE
    }

    public enum DiffWhitespace {
        NONE,
        IGNORE_ALL,
        IGNORE_CHANGE,
        IGNORE_EOL
    }

    public class DiffSpec : GLib.Object {
        public DiffKind kind { get; set; default = DiffKind.WORKTREE_VS_INDEX; }
        public Oid? oid_a { get; set; default = null; }
        public Oid? oid_b { get; set; default = null; }
        public Gee.ArrayList<string> paths { get; set; default = new Gee.ArrayList<string> (); }
        public int context_lines { get; set; default = 3; }
        public DiffWhitespace whitespace { get; set; default = DiffWhitespace.NONE; }
        public bool find_renames { get; set; default = true; }
        public uint64 max_bytes { get; set; default = 16 * 1024 * 1024; }
    }

    public class BlameQuery : GLib.Object {
        public string path { get; set; default = ""; }
        public string? revision { get; set; default = null; }
        public int start_line { get; set; default = -1; }
        public int end_line { get; set; default = -1; }
        public bool ignore_whitespace { get; set; default = false; }
        public bool detect_moves { get; set; default = false; }
        public int detect_copies { get; set; default = 0; }

        public BlameQuery (string path = "") {
            this.path = path;
        }
    }

    public enum BlobKind {
        WORKTREE,
        INDEX,
        INDEX_STAGE,
        REVISION
    }

    public class BlobSpec : GLib.Object {
        public BlobKind kind { get; set; default = BlobKind.REVISION; }
        public string? revision { get; set; default = null; }
        public string path { get; set; default = ""; }
        public int stage { get; set; default = 0; }

        public BlobSpec (BlobKind kind = BlobKind.REVISION, string path = "", string? revision = null, int stage = 0) {
            this.kind = kind;
            this.path = path;
            this.revision = revision;
            this.stage = stage;
        }
    }

    public enum UntrackedMode {
        NONE,
        NORMAL,
        ALL
    }

    public class StatusOptions : GLib.Object {
        public UntrackedMode untracked { get; set; default = UntrackedMode.ALL; }
        public bool ignored { get; set; default = false; }
        public bool show_stash { get; set; default = true; }
    }
}
