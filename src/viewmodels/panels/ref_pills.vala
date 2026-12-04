using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * Ref labels ("pills") per commit, shared by the graph and the journal. Kinds: "head"
     * (checked-out branch), "local", "remote", "tag" (other refs such as review refs show as
     * "remote"; stash and notes are left out). A local branch and its upstream on the same commit
     * show as one pill "origin = name".
     */
    public class RefPills : GLib.Object {
        private Gee.HashMap<string, Gee.ArrayList<Ref>> refs_by_oid = new Gee.HashMap<string, Gee.ArrayList<Ref>> ();

        public void index (Gee.List<Ref>? refs) {
            refs_by_oid = new Gee.HashMap<string, Gee.ArrayList<Ref>> ();
            if (refs == null) {
                return;
            }
            foreach (var r in refs) {
                string key = r.peeled.hex;
                var list = refs_by_oid.get (key);
                if (list == null) {
                    list = new Gee.ArrayList<Ref> ();
                    refs_by_oid.set (key, list);
                }
                list.add (r);
            }
        }

        public void pills_for (Oid oid, out string[] labels, out string[] kinds) {
            var list = refs_by_oid.get (oid.hex);
            var out_labels = new Gee.ArrayList<string> ();
            var out_kinds = new Gee.ArrayList<string> ();
            if (list != null) {
                var merged_remotes = new Gee.HashSet<string> ();
                foreach (var r in list) {
                    if (r.kind == RefKind.LOCAL_BRANCH && r.upstream != null && !r.upstream.gone
                        && r.upstream.ahead == 0 && r.upstream.behind == 0) {
                        foreach (var other in list) {
                            if (other.full_name == r.upstream.upstream_ref) {
                                merged_remotes.add (other.full_name);
                            }
                        }
                    }
                }
                foreach (var r in list) {
                    switch (r.kind) {
                        case RefKind.LOCAL_BRANCH:
                            string name = r.is_head ? "▶ " + r.short_name : r.short_name;
                            string? remote = (r.upstream != null && merged_remotes.contains (r.upstream.upstream_ref))
                                ? remote_name (r.upstream.upstream_ref) : null;
                            out_labels.add (remote != null ? "%s = %s".printf (remote, name) : name);
                            out_kinds.add (r.is_head ? "head" : "local");
                            break;
                        case RefKind.REMOTE_BRANCH:
                            if (!merged_remotes.contains (r.full_name) && r.symref_target == null) {
                                out_labels.add (r.short_name);
                                out_kinds.add ("remote");
                            }
                            break;
                        case RefKind.TAG:
                            out_labels.add (r.short_name);
                            out_kinds.add ("tag");
                            break;
                        case RefKind.OTHER:
                            out_labels.add (r.short_name);
                            out_kinds.add ("remote");
                            break;
                        default:
                            break;
                    }
                }
            }
            labels = out_labels.to_array ();
            kinds = out_kinds.to_array ();
        }

        public static string remote_name (string upstream_ref) {
            string rest = upstream_ref.has_prefix ("refs/remotes/") ? upstream_ref.substring ("refs/remotes/".length) : upstream_ref;
            int slash = rest.index_of_char ('/');
            return slash > 0 ? rest.substring (0, slash) : rest;
        }
    }
}
