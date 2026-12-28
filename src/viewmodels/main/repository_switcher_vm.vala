using NoGit.Services;

namespace NoGit.ViewModels {

    /** One entry of the Standard window's recent-repositories popover. */
    public class RecentRepoItem : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public bool missing { get; construct; }

        public RecentRepoItem (string name, string path, bool missing) {
            Object (name: name, path: path, missing: missing);
        }
    }

    /**
     * The Standard window's repository button: shows the repository's name (its main
     * worktree's folder; the branch is on the worktree half of the button) and lists the
     * recent repositories other than this one.
     */
    public class RepositorySwitcherViewModel : RepositoryViewModel {
        /** The repository's name: the main worktree's folder, also in a linked worktree. */
        public string label { get; private set; default = ""; }
        public string repo_name { get; private set; default = ""; }

        public AppServices services { get; construct; }

        public RepositorySwitcherViewModel (AppServices services, RepositorySession session) {
            Object (services: services, session: session);
        }

        /** The recent repositories, most recent first, without the repository at `current_path`. */
        public static Gee.List<RecentRepoItem> recent_for (RepositoryRegistry registry,
                                                           string current_path,
                                                           uint limit = 10) {
            var out_list = new Gee.ArrayList<RecentRepoItem> ();
            foreach (var entry in registry.recent (limit + 1)) {
                if (entry.path == current_path) {
                    continue;
                }
                if (out_list.size >= (int) limit) {
                    break;
                }
                out_list.add (new RecentRepoItem (entry.name, entry.path, entry.missing));
            }
            return out_list;
        }

        public static string label_for (string name, string? branch) {
            return (branch != null && branch != "") ? "%s · %s".printf (name, branch) : name;
        }

        public string current_path {
            owned get {
                var root = session.info.work_tree ?? session.info.git_dir;
                return root.get_path () ?? "";
            }
        }

        construct {
            repo_name = GLib.Path.get_basename (current_path);
            session.worktrees.changed.connect (refresh_label);
            refresh_label ();
        }

        public override void dispose_vm () {
            session.worktrees.changed.disconnect (refresh_label);
            base.dispose_vm ();
        }

        private void refresh_label () {
            var main_wt = session.worktrees.main_worktree;
            string name = main_wt != null ? main_wt.display_name : repo_name;
            if (label != name) {
                label = name;
            }
        }
    }
}
