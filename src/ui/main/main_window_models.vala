using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Explicit owner of all panel, chrome, and banner view models for a main window.
     * Public properties peek without side effects; each layout allocates only the VMs
     * it uses during prepare_* and disposes them together on window teardown.
     */
    public class MainWindowModels : GLib.Object {
        private ViewContext? _context;
        private MainChromeKind _chrome;
        private RepositoriesPanelViewModel? _repositories_vm;
        private BranchesPanelViewModel? _branches_vm;
        private WorktreesPanelViewModel? _worktrees_vm;
        private WorktreeSwitcherViewModel? _worktree_switcher_vm;
        private ReflogListViewModel? _reflog_vm;
        private GraphPanelViewModel? _graph_vm;
        private CommitDetailsViewModel? _details_vm;
        private FilesPanelViewModel? _files_vm;
        private ChangesPanelViewModel? _history_changes_vm;
        private WorkingTreeViewModel? _working_tree_vm;
        private ChangesPanelViewModel? _local_changes_vm;
        private WorktreeEditViewModel? _local_edit_vm;
        private JournalPanelViewModel? _journal_vm;
        private CommitBoxViewModel? _commit_box_vm;
        private RepositoryStatusViewModel? _status_vm;
        private StandardWindowViewModel? _window_vm;
        private OperationBannerViewModel? _banner_vm;
        private SubmoduleSyncBannerViewModel? _sync_banner_vm;
        private AgentRepoTabViewModel? _agents_tab_vm;
        private RepositorySwitcherViewModel? _repo_switcher_vm;

        public MainWindowModels (ViewContext context, MainChromeKind chrome) {
            _context = context;
            _chrome = chrome;
        }

        private RepositorySession? session_or_null () {
            return (_context != null) ? _context.session : null;
        }

        public RepositoriesPanelViewModel? repositories_vm { get { return _repositories_vm; } }
        public BranchesPanelViewModel? branches_vm { get { return _branches_vm; } }
        public WorktreesPanelViewModel? worktrees_vm { get { return _worktrees_vm; } }
        public WorktreeSwitcherViewModel? worktree_switcher_vm { get { return _worktree_switcher_vm; } }
        public ReflogListViewModel? reflog_vm { get { return _reflog_vm; } }
        public GraphPanelViewModel? graph_vm { get { return _graph_vm; } }
        public CommitDetailsViewModel? details_vm { get { return _details_vm; } }
        public FilesPanelViewModel? files_vm { get { return _files_vm; } }
        public ChangesPanelViewModel? history_changes_vm { get { return _history_changes_vm; } }
        public WorkingTreeViewModel? working_tree_vm { get { return _working_tree_vm; } }
        public ChangesPanelViewModel? local_changes_vm { get { return _local_changes_vm; } }
        public WorktreeEditViewModel? local_edit_vm { get { return _local_edit_vm; } }
        public JournalPanelViewModel? journal_vm { get { return _journal_vm; } }
        public CommitBoxViewModel? commit_box_vm { get { return _commit_box_vm; } }
        public StandardWindowViewModel? window_vm { get { return _window_vm; } }
        public RepositoryStatusViewModel? status_vm {
            get {
                return (_chrome == MainChromeKind.STANDARD)
                    ? (RepositoryStatusViewModel?) _window_vm
                    : _status_vm;
            }
        }
        public OperationBannerViewModel? banner_vm { get { return _banner_vm; } }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get { return _sync_banner_vm; } }
        public AgentRepoTabViewModel? agents_tab_vm { get { return _agents_tab_vm; } }
        public RepositorySwitcherViewModel? repo_switcher_vm { get { return _repo_switcher_vm; } }

        public void prepare_log (Commit? initial_override = null) {
            var s = session_or_null ();
            if (s == null || _context == null) {
                return;
            }
            _repositories_vm = new RepositoriesPanelViewModel (_context.services, s);
            _branches_vm = new BranchesPanelViewModel (s, _context.services.graph_filters);
            _worktrees_vm = new WorktreesPanelViewModel (s);
            _worktree_switcher_vm = new WorktreeSwitcherViewModel (s);
            _graph_vm = new GraphPanelViewModel (s, _context.services.settings, null, null, _branches_vm.graph_filter);
            _details_vm = new CommitDetailsViewModel (s);
            _files_vm = new FilesPanelViewModel ();
            _history_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
            _context.services.settings.bind_property (
                "diff-compact", _history_changes_vm, "compact",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            _status_vm = new RepositoryStatusViewModel (s);
            _banner_vm = new OperationBannerViewModel (s);
            _sync_banner_vm = new SubmoduleSyncBannerViewModel (s, _context.services.settings);
            link_branch_visibility ();
            link_commit_selection (initial_override);
        }

        public void prepare_working_tree () {
            var s = session_or_null ();
            if (s == null || _context == null) {
                return;
            }
            _repositories_vm = new RepositoriesPanelViewModel (_context.services, s);
            _branches_vm = new BranchesPanelViewModel (s, _context.services.graph_filters);
            _worktrees_vm = new WorktreesPanelViewModel (s);
            _worktree_switcher_vm = new WorktreeSwitcherViewModel (s);
            _working_tree_vm = new WorkingTreeViewModel (s);
            _local_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
            _context.services.settings.bind_property (
                "diff-compact", _local_changes_vm, "compact",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            _local_edit_vm = new WorktreeEditViewModel (s, _context.services.settings, _local_changes_vm);
            _commit_box_vm = new CommitBoxViewModel (s, _context.services.settings);
            _journal_vm = new JournalPanelViewModel (s);
            _status_vm = new RepositoryStatusViewModel (s);
            _banner_vm = new OperationBannerViewModel (s);
            _sync_banner_vm = new SubmoduleSyncBannerViewModel (s, _context.services.settings);
        }

        public void prepare_standard () {
            var s = session_or_null ();
            if (s == null || _context == null) {
                return;
            }
            _repo_switcher_vm = new RepositorySwitcherViewModel (_context.services, s);
            _window_vm = new StandardWindowViewModel (s);
            _branches_vm = new BranchesPanelViewModel (s, _context.services.graph_filters);
            _worktrees_vm = new WorktreesPanelViewModel (s);
            _worktree_switcher_vm = new WorktreeSwitcherViewModel (s);
            _reflog_vm = new ReflogListViewModel (s);
            _graph_vm = new GraphPanelViewModel (s, _context.services.settings, null, null, _branches_vm.graph_filter);
            _details_vm = new CommitDetailsViewModel (s);
            _files_vm = new FilesPanelViewModel ();
            _history_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
            _context.services.settings.bind_property (
                "diff-compact", _history_changes_vm, "compact",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            _working_tree_vm = new WorkingTreeViewModel (s);
            _local_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
            _context.services.settings.bind_property (
                "diff-compact", _local_changes_vm, "compact",
                GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL
            );
            _local_edit_vm = new WorktreeEditViewModel (s, _context.services.settings, _local_changes_vm);
            _commit_box_vm = new CommitBoxViewModel (s, _context.services.settings);
            _journal_vm = new JournalPanelViewModel (s);
            _banner_vm = new OperationBannerViewModel (s);
            _sync_banner_vm = new SubmoduleSyncBannerViewModel (s, _context.services.settings);
            _agents_tab_vm = new AgentRepoTabViewModel (s, _context.services.agents, _context.services.settings);
            link_branch_visibility ();
            link_commit_selection ();
        }

        /** Links graph row selection to Commit Details, Files, and History Changes panels. */
        public void link_commit_selection (Commit? initial_override = null) {
            if (_graph_vm == null || _details_vm == null || _files_vm == null || _history_changes_vm == null) {
                return;
            }
            CommitPanels.bind_links (_graph_vm, _details_vm, _files_vm, _history_changes_vm, initial_override);
        }

        /** The Branches panel's check boxes choose what the graph walks; Recyclable follows Ctrl+R both ways. */
        public void link_branch_visibility () {
            if (_branches_vm == null || _graph_vm == null) {
                return;
            }
            MainWindowView.link_branch_visibility (_branches_vm, _graph_vm);
        }

        /** Populates only the VMs required by the given DockProfile onto `ctx`. */
        public void populate_panel_context (PanelContext ctx, DockProfile profile) {
            ctx.models = this;
            switch (profile.id_prefix) {
                case "log":
                    ctx.repositories_vm = _repositories_vm;
                    ctx.branches_vm = _branches_vm;
                    ctx.worktrees_vm = _worktrees_vm;
                    ctx.graph_vm = _graph_vm;
                    ctx.details_vm = _details_vm;
                    ctx.files_vm = _files_vm;
                    ctx.changes_vm = _history_changes_vm;
                    break;
                case "wt":
                    ctx.repositories_vm = _repositories_vm;
                    ctx.branches_vm = _branches_vm;
                    ctx.worktrees_vm = _worktrees_vm;
                    ctx.changes_vm = _local_changes_vm;
                    ctx.worktree_edit_vm = _local_edit_vm;
                    ctx.commit_box_vm = _commit_box_vm;
                    ctx.working_tree_vm = _working_tree_vm;
                    ctx.journal_vm = _journal_vm;
                    ctx.status_vm = status_vm;
                    break;
                case "std_history":
                    ctx.branches_vm = _branches_vm;
                    ctx.worktrees_vm = _worktrees_vm;
                    ctx.reflog_vm = _reflog_vm;
                    ctx.agents_tab_vm = _agents_tab_vm;
                    ctx.details_vm = _details_vm;
                    ctx.graph_vm = _graph_vm;
                    ctx.files_vm = _files_vm;
                    ctx.changes_vm = _history_changes_vm;
                    break;
                case "std_local":
                    ctx.changes_vm = _local_changes_vm;
                    ctx.worktree_edit_vm = _local_edit_vm;
                    ctx.commit_box_vm = _commit_box_vm;
                    ctx.working_tree_vm = _working_tree_vm;
                    ctx.journal_vm = _journal_vm;
                    ctx.status_vm = status_vm;
                    break;
                case "std_agents":
                    ctx.agents_tab_vm = _agents_tab_vm;
                    break;
                default:
                    break;
            }
        }

        public void dispose_all () {
            ViewModel?[] vms = {
                _repositories_vm,
                _branches_vm,
                _worktrees_vm,
                _worktree_switcher_vm,
                _reflog_vm,
                _graph_vm,
                _details_vm,
                _files_vm,
                _history_changes_vm,
                _working_tree_vm,
                _local_edit_vm,
                _local_changes_vm,
                _journal_vm,
                _commit_box_vm,
                _status_vm,
                _window_vm,
                _banner_vm,
                _sync_banner_vm,
                _agents_tab_vm,
                _repo_switcher_vm
            };
            _repositories_vm = null;
            _branches_vm = null;
            _worktrees_vm = null;
            _worktree_switcher_vm = null;
            _reflog_vm = null;
            _graph_vm = null;
            _details_vm = null;
            _files_vm = null;
            _history_changes_vm = null;
            _working_tree_vm = null;
            _local_changes_vm = null;
            _local_edit_vm = null;
            _journal_vm = null;
            _commit_box_vm = null;
            _status_vm = null;
            _window_vm = null;
            _banner_vm = null;
            _sync_banner_vm = null;
            _agents_tab_vm = null;
            _repo_switcher_vm = null;
            _context = null;
            foreach (var vm in vms) {
                if (vm != null) {
                    vm.dispose_vm ();
                }
            }
        }
    }
}
