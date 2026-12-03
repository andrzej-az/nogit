namespace NoGit.Core {

    public class ReflogEntry : GLib.Object {
        public Oid new_oid { get; private set; }
        public Oid? old_oid { get; private set; }
        public string selector { get; construct; }
        public string message { get; construct; }
        public Signature committer { get; construct; }

        public ReflogEntry (
            Oid new_oid,
            Oid? old_oid,
            string selector,
            string message,
            Signature committer
        ) {
            Object (selector: selector, message: message, committer: committer);
            this.new_oid = new_oid;
            this.old_oid = old_oid;
        }
    }
}
