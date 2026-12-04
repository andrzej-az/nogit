using NoGit.Core;
using NoGit.Services;

namespace NoGit.ViewModels {

    /** One repository in a window's repositories panel. */
    public class RepoListRow : GLib.Object {
        public string name { get; construct; }
        public string path { get; construct; }
        public bool is_current { get; construct; }
        public string branch { get; set; default = ""; }

        public RepoListRow (string name, string path, bool is_current, string branch) {
            Object (name: name, path: path, is_current: is_current, branch: branch);
        }
    }

    /**
     * Repositories panel of a repository window: this window's repository first (with its current
     * branch, kept up to date), then the other known repositories, most recently opened first.
     * Activating another repository emits open_requested (the view opens it in a new window).
     */
    public class RepositoriesPanelViewModel : RepositoryViewModel {
        public const uint MAX_OTHERS = 10;

        public AppServices services { get; construct; }
        public GLib.ListStore repositories { get; private set; }

        public signal void open_requested (string path);

        private RepoListRow? current_row = null;

        public RepositoriesPanelViewModel (AppServices services, RepositorySession session) {
            Object (services: services, session: session);
        }

        construct {
            repositories = new GLib.ListStore (typeof (RepoListRow));
            services.registry.entries.items_changed.connect (on_registry_changed);
            rebuild ();
            sync_from_session ();
        }

        public override void dispose_vm () {
            services.registry.entries.items_changed.disconnect (on_registry_changed);
            base.dispose_vm ();
        }

        /** Opens the repository at `position` unless it is this window's own. */
        public void activate (uint position) {
            var row = repositories.get_item (position) as RepoListRow;
            if (row != null && !row.is_current) {
                open_requested (row.path);
            }
        }

        protected override void on_head_changed () {
            if (current_row != null && session.head != null) {
                current_row.branch = branch_label (session.head);
            }
        }

        private void on_registry_changed () {
            rebuild ();
        }

        private void rebuild () {
            var root = session.info.work_tree ?? session.info.git_dir;
            string current_path = PathUtil.canonical_path (root.get_path () ?? "");
            string current_branch = session.head != null ? branch_label (session.head) : "";
            current_row = new RepoListRow (repository_name, current_path, true, current_branch);

            var items = new Gee.ArrayList<GLib.Object> ();
            items.add (current_row);
            foreach (var entry in services.registry.recent (MAX_OTHERS + 1)) {
                if (PathUtil.canonical_path (entry.path) == current_path || items.size > MAX_OTHERS) {
                    continue;
                }
                items.add (new RepoListRow (entry.name, entry.path, false, entry.last_branch ?? ""));
            }
            repositories.splice (0, repositories.get_n_items (), items.to_array ());
        }

        private static string branch_label (HeadInfo head) {
            if (head.branch != null) {
                return head.branch;
            }
            return head.oid != null ? head.oid.short_hex () : "";
        }
    }
}
