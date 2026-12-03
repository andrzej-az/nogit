namespace NoGit.Core {

    public class IndexStageEntry : GLib.Object {
        public string mode { get; construct; }
        public Oid oid { get; private set; }

        public IndexStageEntry (string mode, Oid oid) {
            Object (mode: mode);
            this.oid = oid;
        }
    }

    public class ConflictEntry : GLib.Object {
        public string path { get; construct; }
        public IndexStageEntry? base_entry { get; construct; }
        public IndexStageEntry? ours { get; construct; }
        public IndexStageEntry? theirs { get; construct; }

        public ConflictEntry (
            string path,
            IndexStageEntry? base_entry,
            IndexStageEntry? ours,
            IndexStageEntry? theirs
        ) {
            Object (path: path, base_entry: base_entry, ours: ours, theirs: theirs);
        }
    }

    public class ConflictSet : GLib.Object {
        private Gee.ArrayList<ConflictEntry> _entries;

        public Gee.List<ConflictEntry> entries { owned get { return _entries.read_only_view; } }

        public ConflictSet (Gee.List<ConflictEntry> entries) {
            _entries = new Gee.ArrayList<ConflictEntry> ();
            _entries.add_all (entries);
        }
    }
}
