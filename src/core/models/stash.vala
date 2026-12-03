namespace NoGit.Core {

    public class StashEntry : GLib.Object {
        public int index { get; construct; }
        public Oid oid { get; private set; }
        public string message { get; construct; }
        public GLib.DateTime when { get; construct; }

        public StashEntry (int index, Oid oid, string message, GLib.DateTime when) {
            Object (index: index, message: message, when: when);
            this.oid = oid;
        }

        public bool equal_to (StashEntry? other) {
            if (other == null) {
                return false;
            }
            return index == other.index
                && Oid.equal (oid, other.oid)
                && message == other.message
                && when.equal (other.when);
        }

        public static bool list_equal (Gee.List<StashEntry>? a, Gee.List<StashEntry>? b) {
            if (a == b) {
                return true;
            }
            if (a == null || b == null || a.size != b.size) {
                return false;
            }
            for (int i = 0; i < a.size; i++) {
                if (!a.get (i).equal_to (b.get (i))) {
                    return false;
                }
            }
            return true;
        }
    }
}
