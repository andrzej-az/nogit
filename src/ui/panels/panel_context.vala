using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Dependencies passed to catalog panel binders when mounting panels into a DockWorkspace.
     * Binders must read from this context synchronously and avoid capturing it in signal
     * handlers; hold widgets/VMs through weak references instead.
     */
    public class PanelContext : GLib.Object {
        public Gtk.Builder builder { get; construct; }
        public Gtk.Window? window { get; construct; }
        public string prefix { get; construct; }
        public string screen_id { get; construct; }
        public ViewContext view_context { get; construct; }
        public GLib.SimpleActionGroup repo_actions { get; construct; }
        public GLib.SimpleActionGroup view_actions { get; construct; }
        public DockWorkspace? workspace { get; set; default = null; }
        public MainWindowModels? models { get; set; default = null; }

        public RepositoriesPanelViewModel? repositories_vm { get; set; default = null; }
        public BranchesPanelViewModel? branches_vm { get; set; default = null; }
        public WorktreesPanelViewModel? worktrees_vm { get; set; default = null; }
        public GraphPanelViewModel? graph_vm { get; set; default = null; }
        public CommitDetailsViewModel? details_vm { get; set; default = null; }
        public FilesPanelViewModel? files_vm { get; set; default = null; }
        public ChangesPanelViewModel? changes_vm { get; set; default = null; }
        /** Working-tree Changes panels only: in-place editing of the right side. */
        public WorktreeEditViewModel? worktree_edit_vm { get; set; default = null; }
        public CommitBoxViewModel? commit_box_vm { get; set; default = null; }
        public WorkingTreeViewModel? working_tree_vm { get; set; default = null; }
        public JournalPanelViewModel? journal_vm { get; set; default = null; }
        public RepositoryStatusViewModel? status_vm { get; set; default = null; }
        public ReflogListViewModel? reflog_vm { get; set; default = null; }
        public AgentRepoTabViewModel? agents_tab_vm { get; set; default = null; }

        public PanelContext (
            Gtk.Builder builder,
            Gtk.Window? window,
            string prefix,
            string screen_id,
            ViewContext view_context,
            GLib.SimpleActionGroup repo_actions,
            GLib.SimpleActionGroup view_actions
        ) {
            Object (
                builder: builder,
                window: window,
                prefix: prefix,
                screen_id: screen_id,
                view_context: view_context,
                repo_actions: repo_actions,
                view_actions: view_actions
            );
        }
    }
}
