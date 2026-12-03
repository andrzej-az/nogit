namespace NoGit.Core {

    /**
     * Author or committer identity + timestamp (retains original timezone offset).
     */
    public class Signature : GLib.Object {
        public string name { get; construct; }
        public string email { get; construct; }
        public GLib.DateTime when { get; construct; }

        public Signature (string name, string email, GLib.DateTime when) {
            Object (name: name, email: email, when: when);
        }
    }
}
