namespace NoGit.Core {

    public enum RefKind {
        LOCAL_BRANCH,
        REMOTE_BRANCH,
        TAG,
        STASH,
        NOTE,
        OTHER
    }

    public class UpstreamTrack : GLib.Object {
        public string upstream_ref { get; construct; }
        public int ahead { get; construct; }
        public int behind { get; construct; }
        public bool gone { get; construct; }

        public UpstreamTrack (string upstream_ref, int ahead, int behind, bool gone) {
            Object (upstream_ref: upstream_ref, ahead: ahead, behind: behind, gone: gone);
        }

        public bool equal_to (UpstreamTrack? other) {
            if (other == null) {
                return false;
            }
            return upstream_ref == other.upstream_ref
                && ahead == other.ahead
                && behind == other.behind
                && gone == other.gone;
        }
    }

    public class Ref : GLib.Object {
        public string full_name { get; construct; }
        public string short_name { get; construct; }
        public RefKind kind { get; construct; }
        public Oid target { get; private set; }
        public Oid peeled { get; private set; }
        public bool is_head { get; construct; }
        public string? symref_target { get; construct; }
        public UpstreamTrack? upstream { get; construct; }
        public string? remote_name { get; construct; }

        public Ref (
            string full_name,
            string short_name,
            RefKind kind,
            Oid target,
            Oid peeled,
            bool is_head,
            string? symref_target = null,
            UpstreamTrack? upstream = null,
            string? remote_name = null
        ) {
            Object (
                full_name: full_name,
                short_name: short_name,
                kind: kind,
                is_head: is_head,
                symref_target: symref_target,
                upstream: upstream,
                remote_name: remote_name
            );
            this.target = target;
            this.peeled = peeled;
        }

        public bool equal_to (Ref? other) {
            if (other == null) {
                return false;
            }
            bool up_eq = (upstream == null && other.upstream == null)
                || (upstream != null && upstream.equal_to (other.upstream));
            return full_name == other.full_name
                && short_name == other.short_name
                && kind == other.kind
                && Oid.equal (target, other.target)
                && Oid.equal (peeled, other.peeled)
                && is_head == other.is_head
                && symref_target == other.symref_target
                && remote_name == other.remote_name
                && up_eq;
        }

        public static bool list_equal (Gee.List<Ref>? a, Gee.List<Ref>? b) {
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
