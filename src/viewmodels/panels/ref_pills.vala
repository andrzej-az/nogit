using NoGit.Core;

namespace NoGit.ViewModels {

    /**
     * Ref labels ("pills") per commit, shared by the graph and the journal. Kinds: "head"
     * (checked-out branch), "local", "remote", "tag" (other refs such as review refs show as
     * "remote"; stash and notes are left out). A local branch and its upstream on the same commit
     * show as one pill "origin = name".
     *
     * Each pill also has a switch target: the branch name for "head"/"local" (the local branch of
     * a merged "origin = name" pill), the short remote name ("origin/x") for remote branches, the
     * commit hex for tags, and "" for refs that cannot be switched to.
     *
     * A local branch open in another worktree also carries that worktree's palette color
     * ({@link set_worktree_colors}), and the checked-out branch carries this worktree's color
     * when the repository has more than one ({@link apply_worktrees}); every other pill's color
     * is "".
     */
    public class RefPills : GLib.Object {
        private Gee.HashMap<string, Gee.ArrayList<Ref>> refs_by_oid = new Gee.HashMap<string, Gee.ArrayList<Ref>> ();
        private Gee.Map<string, string> worktree_colors = new Gee.HashMap<string, string> ();
        private Gee.Map<string, string> worktree_folders = new Gee.HashMap<string, string> ();
        /** This worktree's color for the checked-out branch's pill, or "" with a single worktree. */
        public string head_color { get; private set; default = ""; }
        /** This worktree's folder name, with {@link head_color}. */
        public string head_folder { get; private set; default = ""; }

        /**
         * Takes the colors and folders of `svc`'s worktrees; true when a pill changes.
         */
        public bool apply_worktrees (NoGit.Services.WorktreeService svc) {
            var colors = new Gee.HashMap<string, string> ();
            var folders = new Gee.HashMap<string, string> ();
            string hc = "";
            string hf = "";
            uint n = svc.summaries.get_n_items ();
            for (uint i = 0; i < n; i++) {
                var s = (NoGit.Services.WorktreeSummary) svc.summaries.get_item (i);
                if (s.is_current) {
                    if (n > 1) {
                        hc = s.color;
                        hf = s.display_name;
                    }
                } else if (s.info.branch != null && s.info.branch != "") {
                    colors.set (s.info.branch, s.color);
                    folders.set (s.info.branch, s.display_name);
                }
            }
            bool changed = hc != head_color || hf != head_folder
                || !same_map (colors, worktree_colors) || !same_map (folders, worktree_folders);
            worktree_colors = colors;
            worktree_folders = folders;
            head_color = hc;
            head_folder = hf;
            return changed;
        }

        private static bool same_map (Gee.Map<string, string> a, Gee.Map<string, string> b) {
            if (a.size != b.size) {
                return false;
            }
            foreach (var e in a.entries) {
                if (b.get (e.key) != e.value) {
                    return false;
                }
            }
            return true;
        }

        /**
         * The tooltip of a pill with a worktree color: "Checked out in <folder>"; for the
         * checked-out branch, "Checked out here, in <folder>". "" for other pills.
         */
        public string worktree_tooltip (string kind, string target) {
            if (kind == "head") {
                /* TRANSLATORS: tooltip of the checked-out branch's pill; %s is this worktree's folder. */
                return head_color != "" ? _("Checked out here, in %s").printf (head_folder) : "";
            }
            if (kind == "local") {
                string? folder = worktree_folders.get (target);
                /* TRANSLATORS: tooltip of a branch pill; %s is the folder of the worktree that has it. */
                return folder != null ? _("Checked out in %s").printf (folder) : "";
            }
            return "";
        }

        /** Local branch name → color of the other worktree it is open in. */
        public void set_worktree_colors (Gee.Map<string, string>? colors) {
            worktree_colors = colors ?? new Gee.HashMap<string, string> ();
        }

        /** The branches open in worktrees other than this window's, with their colors. */
        public static Gee.Map<string, string> worktree_colors_from (NoGit.Services.WorktreeService svc) {
            var map = new Gee.HashMap<string, string> ();
            for (uint i = 0; i < svc.summaries.get_n_items (); i++) {
                var s = (NoGit.Services.WorktreeSummary) svc.summaries.get_item (i);
                if (!s.is_current && s.info.branch != null && s.info.branch != "") {
                    map.set (s.info.branch, s.color);
                }
            }
            return map;
        }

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
            string[] targets;
            string[] colors;
            pills_with_targets_for (oid, out labels, out kinds, out targets, out colors);
        }

        public void pills_with_targets_for (Oid oid, out string[] labels, out string[] kinds, out string[] targets,
                                            out string[] colors) {
            var list = refs_by_oid.get (oid.hex);
            var out_labels = new Gee.ArrayList<string> ();
            var out_kinds = new Gee.ArrayList<string> ();
            var out_targets = new Gee.ArrayList<string> ();
            var out_colors = new Gee.ArrayList<string> ();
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
                            out_targets.add (r.short_name);
                            out_colors.add (r.is_head ? head_color : (worktree_colors.get (r.short_name) ?? ""));
                            break;
                        case RefKind.REMOTE_BRANCH:
                            if (!merged_remotes.contains (r.full_name) && r.symref_target == null) {
                                out_labels.add (r.short_name);
                                out_kinds.add ("remote");
                                out_targets.add (r.short_name);
                                out_colors.add ("");
                            }
                            break;
                        case RefKind.TAG:
                            out_labels.add (r.short_name);
                            out_kinds.add ("tag");
                            out_targets.add (r.peeled.hex);
                            out_colors.add ("");
                            break;
                        case RefKind.OTHER:
                            out_labels.add (r.short_name);
                            out_kinds.add ("remote");
                            out_targets.add ("");
                            out_colors.add ("");
                            break;
                        default:
                            break;
                    }
                }
            }
            labels = out_labels.to_array ();
            kinds = out_kinds.to_array ();
            targets = out_targets.to_array ();
            colors = out_colors.to_array ();
        }

        public static string remote_name (string upstream_ref) {
            string rest = upstream_ref.has_prefix ("refs/remotes/") ? upstream_ref.substring ("refs/remotes/".length) : upstream_ref;
            int slash = rest.index_of_char ('/');
            return slash > 0 ? rest.substring (0, slash) : rest;
        }
    }
}
