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
     * The Standard window's repository button (Stage 11.6): shows the repository and branch, and
     * lists the recent repositories other than this one.
     */
    public class RepositorySwitcherViewModel : RepositoryViewModel {
        /** "name · branch" (or just the name when HEAD has no branch). */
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
            refresh_label ();
        }

        protected override void on_head_changed () {
            refresh_label ();
        }

        private void refresh_label () {
            string? branch = session.head != null ? session.head.branch : null;
            label = label_for (repo_name, branch);
        }
    }
}
