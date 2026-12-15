using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Carries the window, session, services, and view-models needed by action installers.
     * Callers pass a short-lived instance to `install`; installers extract weak references
     * rather than capturing the context in closures.
     */
    public class ActionContext : GLib.Object {
        public Gtk.Window window { get; set; }
        public RepositorySession session { get; set; }
        public AppServices? services { get; set; default = null; }
        public SettingsService? settings { get; set; default = null; }
        public RepositoryStatusViewModel? status_vm { get; set; default = null; }
        public GraphPanelViewModel? graph { get; set; default = null; }
        public BranchesPanelViewModel? branches { get; set; default = null; }
        public WorkingTreeViewModel? working_tree { get; set; default = null; }
        public CommitBoxViewModel? commit_box { get; set; default = null; }
        public Gtk.Stack? mode_stack { get; set; default = null; }
        public string? required_page { get; set; default = null; }
    }
}
