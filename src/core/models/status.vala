namespace NoGit.Core {

    public enum FileStatus {
        UNMODIFIED,
        MODIFIED,
        TYPE_CHANGED,
        ADDED,
        DELETED,
        RENAMED,
        COPIED,
        UNMERGED,
        UNTRACKED,
        IGNORED
    }

    public enum ConflictKind {
        NONE,
        BOTH_DELETED,    // DD
        ADDED_BY_US,     // AU
        DELETED_BY_THEM, // UD
        ADDED_BY_THEM,   // UA
        DELETED_BY_US,   // DU
        BOTH_ADDED,      // AA
        BOTH_MODIFIED    // UU
    }

    public class StatusEntry : GLib.Object {
        public string path { get; construct; }
        public string? orig_path { get; construct; }
        public FileStatus index_status { get; construct; }
        public FileStatus worktree_status { get; construct; }
        public ConflictKind conflict { get; construct; }
        public bool is_submodule { get; construct; }
        public int similarity { get; construct; }
        public GLib.Bytes? path_bytes { get; construct; }
        public GLib.Bytes? orig_path_bytes { get; construct; }

        public bool staged {
            get {
                return index_status != FileStatus.UNMODIFIED
                    && index_status != FileStatus.UNTRACKED
                    && index_status != FileStatus.IGNORED
                    && index_status != FileStatus.UNMERGED;
            }
        }

        public bool unstaged {
            get {
                return worktree_status != FileStatus.UNMODIFIED
                    && worktree_status != FileStatus.IGNORED;
            }
        }

        public StatusEntry (
            string path,
            string? orig_path,
            FileStatus index_status,
            FileStatus worktree_status,
            ConflictKind conflict = ConflictKind.NONE,
            bool is_submodule = false,
            int similarity = -1,
            GLib.Bytes? path_bytes = null,
            GLib.Bytes? orig_path_bytes = null
        ) {
            Object (
                path: path,
                orig_path: orig_path,
                index_status: index_status,
                worktree_status: worktree_status,
                conflict: conflict,
                is_submodule: is_submodule,
                similarity: similarity,
                path_bytes: path_bytes,
                orig_path_bytes: orig_path_bytes
            );
        }

        private static bool bytes_equal (GLib.Bytes? a, GLib.Bytes? b) {
            if (a == b) {
                return true;
            }
            if (a == null || b == null) {
                return false;
            }
            return a.compare (b) == 0;
        }

        public bool equal_to (StatusEntry? other) {
            if (other == null) {
                return false;
            }
            return path == other.path
                && orig_path == other.orig_path
                && index_status == other.index_status
                && worktree_status == other.worktree_status
                && conflict == other.conflict
                && is_submodule == other.is_submodule
                && similarity == other.similarity
                && bytes_equal (path_bytes, other.path_bytes)
                && bytes_equal (orig_path_bytes, other.orig_path_bytes);
        }
    }

    public class BranchStatus : GLib.Object {
        public Oid? oid { get; private set; }
        public string? head { get; construct; }
        public string? upstream { get; construct; }
        public int ahead { get; construct; }
        public int behind { get; construct; }
        public int stash_count { get; construct; }

        public BranchStatus (
            Oid? oid,
            string? head,
            string? upstream,
            int ahead,
            int behind,
            int stash_count
        ) {
            Object (
                head: head,
                upstream: upstream,
                ahead: ahead,
                behind: behind,
                stash_count: stash_count
            );
            this.oid = oid;
        }

        public bool equal_to (BranchStatus? other) {
            if (other == null) {
                return false;
            }
            return Oid.equal (oid, other.oid)
                && head == other.head
                && upstream == other.upstream
                && ahead == other.ahead
                && behind == other.behind
                && stash_count == other.stash_count;
        }
    }

    public class StatusSnapshot : GLib.Object {
        private Gee.ArrayList<StatusEntry> _entries;

        public BranchStatus branch { get; construct; }
        public Gee.List<StatusEntry> entries { owned get { return _entries.read_only_view; } }
        public bool has_staged { get; private set; default = false; }
        public uint conflict_count { get; private set; default = 0; }

        public StatusSnapshot (BranchStatus branch, Gee.List<StatusEntry> entries) {
            Object (branch: branch);
            _entries = new Gee.ArrayList<StatusEntry> ();
            _entries.add_all (entries);
            uint conflicts = 0;
            bool staged = false;
            foreach (var e in _entries) {
                if (!staged && e.index_status != FileStatus.UNMODIFIED && e.index_status != FileStatus.UNTRACKED) {
                    staged = true;
                }
                if (e.conflict != ConflictKind.NONE) {
                    conflicts++;
                }
            }
            has_staged = staged;
            conflict_count = conflicts;
        }

        public bool equal_to (StatusSnapshot? other) {
            if (other == null) {
                return false;
            }
            if (!branch.equal_to (other.branch) || _entries.size != other._entries.size) {
                return false;
            }
            for (int i = 0; i < _entries.size; i++) {
                if (!_entries.get (i).equal_to (other._entries.get (i))) {
                    return false;
                }
            }
            return true;
        }
    }
}
