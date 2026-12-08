namespace NoGit.Core {

    public enum ChangeKind {
        ADDED,
        MODIFIED,
        DELETED,
        RENAMED,
        COPIED,
        TYPE_CHANGED,
        UNMERGED,
        UNKNOWN
    }

    public class Commit : GLib.Object {
        private Oid[] _parent_arr;
        private Gee.List<Oid?>? _parents_ro = null;

        public Oid oid { get; private set; }
        public int parent_count { get { return _parent_arr.length; } }
        public Gee.List<Oid?> parents {
            owned get {
                if (_parents_ro == null) {
                    var list = new Gee.ArrayList<Oid?> ((Gee.EqualDataFunc<Oid?>) Oid.equal);
                    for (int i = 0; i < _parent_arr.length; i++) {
                        list.add (_parent_arr[i]);
                    }
                    _parents_ro = list.read_only_view;
                }
                return _parents_ro;
            }
        }
        public Signature author { get; construct; }
        public Signature committer { get; construct; }
        public string subject { get; construct; }
        public string? reflog_selector { get; construct; }
        public string? reflog_message { get; construct; }
        public bool is_merge { get { return _parent_arr.length > 1; } }

        public Commit (
            Oid oid,
            Gee.List<Oid?> parents,
            Signature author,
            Signature committer,
            string subject,
            string? reflog_selector = null,
            string? reflog_message = null
        ) {
            Object (
                author: author,
                committer: committer,
                subject: subject,
                reflog_selector: reflog_selector,
                reflog_message: reflog_message
            );
            this.oid = oid;
            var arr = new Oid[parents.size];
            int n = 0;
            for (int i = 0; i < parents.size; i++) {
                Oid? p = parents.get (i);
                if (p != null) {
                    arr[n++] = p;
                }
            }
            arr.resize (n);
            _parent_arr = (owned) arr;
        }

        public unowned string parent_hex (int index) {
            return _parent_arr[index].hex;
        }
    }

    public class FileChange : GLib.Object {
        public ChangeKind kind { get; construct; }
        public string path { get; construct; }
        public string? old_path { get; construct; }
        public int similarity { get; construct; }
        public int additions { get; construct; }
        public int deletions { get; construct; }
        public bool binary { get; construct; }
        public string old_mode { get; construct; }
        public string new_mode { get; construct; }
        public GLib.Bytes? path_bytes { get; construct; }
        public GLib.Bytes? old_path_bytes { get; construct; }

        public FileChange (
            ChangeKind kind,
            string path,
            string? old_path,
            int similarity,
            int additions,
            int deletions,
            bool binary,
            string old_mode,
            string new_mode,
            GLib.Bytes? path_bytes = null,
            GLib.Bytes? old_path_bytes = null
        ) {
            Object (
                kind: kind,
                path: path,
                old_path: old_path,
                similarity: similarity,
                additions: additions,
                deletions: deletions,
                binary: binary,
                old_mode: old_mode,
                new_mode: new_mode,
                path_bytes: path_bytes,
                old_path_bytes: old_path_bytes
            );
        }
    }

    public class CommitDetails : GLib.Object {
        private Gee.ArrayList<FileChange> _changes;

        public Commit commit { get; construct; }
        public string message { get; construct; }
        public string body { get; construct; }
        public Gee.List<FileChange> changes { owned get { return _changes.read_only_view; } }
        public Oid? diff_parent { get; private set; }

        public CommitDetails (
            Commit commit,
            string message,
            string body,
            Gee.List<FileChange> changes,
            Oid? diff_parent = null
        ) {
            Object (commit: commit, message: message, body: body);
            _changes = new Gee.ArrayList<FileChange> ();
            _changes.add_all (changes);
            this.diff_parent = diff_parent;
        }
    }
}
