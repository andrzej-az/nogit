using NoGit.Core;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Lazy owner of all panel, chrome, and banner view models for a main window.
     * Each layout instantiates only the VMs its visible mode and panels read, and
     * disposes every live VM together on window teardown.
     */
    public class MainWindowModels : GLib.Object {
        private ViewContext? _context;
        private RepositoriesPanelViewModel? _repositories_vm;
        private BranchesPanelViewModel? _branches_vm;
        private ReflogListViewModel? _reflog_vm;
        private GraphPanelViewModel? _graph_vm;
        private CommitDetailsViewModel? _details_vm;
        private FilesPanelViewModel? _files_vm;
        private ChangesPanelViewModel? _history_changes_vm;
        private WorkingTreeViewModel? _working_tree_vm;
        private ChangesPanelViewModel? _local_changes_vm;
        private JournalPanelViewModel? _journal_vm;
        private CommitBoxViewModel? _commit_box_vm;
        private RepositoryStatusViewModel? _status_vm;
        private StandardWindowViewModel? _window_vm;
        private OperationBannerViewModel? _banner_vm;
        private SubmoduleSyncBannerViewModel? _sync_banner_vm;
        private AgentRepoTabViewModel? _agents_tab_vm;
        private RepositorySwitcherViewModel? _repo_switcher_vm;

        public MainWindowModels (ViewContext context) {
            _context = context;
        }

        private RepositorySession? session_or_null () {
            return (_context != null) ? _context.session : null;
        }

        public RepositoriesPanelViewModel? repositories_vm {
            get {
                var s = session_or_null ();
                if (_repositories_vm == null && s != null && _context != null) {
                    _repositories_vm = new RepositoriesPanelViewModel (_context.services, s);
                }
                return _repositories_vm;
            }
        }

        public BranchesPanelViewModel? branches_vm {
            get {
                var s = session_or_null ();
                if (_branches_vm == null && s != null) {
                    _branches_vm = new BranchesPanelViewModel (s);
                }
                return _branches_vm;
            }
        }

        public ReflogListViewModel? reflog_vm {
            get {
                var s = session_or_null ();
                if (_reflog_vm == null && s != null) {
                    _reflog_vm = new ReflogListViewModel (s);
                }
                return _reflog_vm;
            }
        }

        public GraphPanelViewModel? graph_vm {
            get {
                var s = session_or_null ();
                if (_graph_vm == null && s != null && _context != null) {
                    _graph_vm = new GraphPanelViewModel (s, _context.services.settings);
                }
                return _graph_vm;
            }
        }

        public CommitDetailsViewModel? details_vm {
            get {
                var s = session_or_null ();
                if (_details_vm == null && s != null) {
                    _details_vm = new CommitDetailsViewModel (s);
                }
                return _details_vm;
            }
        }

        public FilesPanelViewModel? files_vm {
            get {
                if (_files_vm == null && session_or_null () != null) {
                    _files_vm = new FilesPanelViewModel ();
                }
                return _files_vm;
            }
        }

        public ChangesPanelViewModel? history_changes_vm {
            get {
                var s = session_or_null ();
                if (_history_changes_vm == null && s != null && _context != null) {
                    _history_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
                }
                return _history_changes_vm;
            }
        }

        public WorkingTreeViewModel? working_tree_vm {
            get {
                var s = session_or_null ();
                if (_working_tree_vm == null && s != null) {
                    _working_tree_vm = new WorkingTreeViewModel (s);
                }
                return _working_tree_vm;
            }
        }

        public ChangesPanelViewModel? local_changes_vm {
            get {
                var s = session_or_null ();
                if (_local_changes_vm == null && s != null && _context != null) {
                    _local_changes_vm = new ChangesPanelViewModel (s, _context.services.settings);
                }
                return _local_changes_vm;
            }
        }

        public JournalPanelViewModel? journal_vm {
            get {
                var s = session_or_null ();
                if (_journal_vm == null && s != null) {
                    _journal_vm = new JournalPanelViewModel (s);
                }
                return _journal_vm;
            }
        }

        public CommitBoxViewModel? commit_box_vm {
            get {
                var s = session_or_null ();
                if (_commit_box_vm == null && s != null && _context != null) {
                    _commit_box_vm = new CommitBoxViewModel (s, _context.services.settings);
                }
                return _commit_box_vm;
            }
        }

        public StandardWindowViewModel? window_vm {
            get {
                var s = session_or_null ();
                if (_window_vm == null && s != null) {
                    _window_vm = new StandardWindowViewModel (s);
                }
                return _window_vm;
            }
        }

        public RepositoryStatusViewModel? status_vm {
            get {
                if (_window_vm != null) {
                    return _window_vm;
                }
                var s = session_or_null ();
                if (_status_vm == null && s != null) {
                    _status_vm = new RepositoryStatusViewModel (s);
                }
                return _status_vm;
            }
        }

        public OperationBannerViewModel? banner_vm {
            get {
                var s = session_or_null ();
                if (_banner_vm == null && s != null) {
                    _banner_vm = new OperationBannerViewModel (s);
                }
                return _banner_vm;
            }
        }

        public SubmoduleSyncBannerViewModel? sync_banner_vm {
            get {
                var s = session_or_null ();
                if (_sync_banner_vm == null && s != null && _context != null) {
                    _sync_banner_vm = new SubmoduleSyncBannerViewModel (s, _context.services.settings);
                }
                return _sync_banner_vm;
            }
        }

        public AgentRepoTabViewModel? agents_tab_vm {
            get {
                var s = session_or_null ();
                if (_agents_tab_vm == null && s != null && _context != null) {
                    _agents_tab_vm = new AgentRepoTabViewModel (s, _context.services.agents, _context.services.settings);
                }
                return _agents_tab_vm;
            }
        }

        public RepositorySwitcherViewModel? repo_switcher_vm {
            get {
                var s = session_or_null ();
                if (_repo_switcher_vm == null && s != null && _context != null) {
                    _repo_switcher_vm = new RepositorySwitcherViewModel (_context.services, s);
                }
                return _repo_switcher_vm;
            }
        }

        /** Links graph row selection to Commit Details, Files, and History Changes panels. */
        public void link_commit_selection (Commit? initial_override = null) {
            if (graph_vm == null || details_vm == null || files_vm == null || history_changes_vm == null) {
                return;
            }
            CommitPanels.bind_links (graph_vm, details_vm, files_vm, history_changes_vm, initial_override);
        }

        /** Links branch visibility checkboxes in the Branches panel to Graph filtering. */
        public void link_branch_visibility () {
            if (branches_vm == null || graph_vm == null) {
                return;
            }
            var b_ref = new WeakObjectRef (branches_vm);
            var g_ref = new WeakObjectRef (graph_vm);
            branches_vm.graph_visibility_changed.connect (() => {
                var b = b_ref.get_obj () as BranchesPanelViewModel;
                var g = g_ref.get_obj () as GraphPanelViewModel;
                if (b != null && g != null) {
                    g.set_hidden_branches (b.hidden_branches ());
                }
            });
        }

        /** Populates only the VMs required by the given DockProfile onto `ctx`. */
        public void populate_panel_context (PanelContext ctx, DockProfile profile) {
            ctx.models = this;
            switch (profile.id_prefix) {
                case "log":
                    ctx.repositories_vm = repositories_vm;
                    ctx.branches_vm = branches_vm;
                    ctx.graph_vm = graph_vm;
                    ctx.details_vm = details_vm;
                    ctx.files_vm = files_vm;
                    ctx.changes_vm = history_changes_vm;
                    break;
                case "wt":
                    ctx.repositories_vm = repositories_vm;
                    ctx.branches_vm = branches_vm;
                    ctx.changes_vm = local_changes_vm;
                    ctx.commit_box_vm = commit_box_vm;
                    ctx.working_tree_vm = working_tree_vm;
                    ctx.journal_vm = journal_vm;
                    ctx.status_vm = status_vm;
                    break;
                case "std_history":
                    ctx.branches_vm = branches_vm;
                    ctx.reflog_vm = reflog_vm;
                    ctx.agents_tab_vm = agents_tab_vm;
                    ctx.details_vm = details_vm;
                    ctx.graph_vm = graph_vm;
                    ctx.files_vm = files_vm;
                    ctx.changes_vm = history_changes_vm;
                    break;
                case "std_local":
                    ctx.changes_vm = local_changes_vm;
                    ctx.commit_box_vm = commit_box_vm;
                    ctx.working_tree_vm = working_tree_vm;
                    ctx.journal_vm = journal_vm;
                    ctx.status_vm = status_vm;
                    break;
                case "std_agents":
                    ctx.agents_tab_vm = agents_tab_vm;
                    break;
                default:
                    break;
            }
        }

        public void dispose_all () {
            ViewModel?[] vms = {
                _repositories_vm,
                _branches_vm,
                _reflog_vm,
                _graph_vm,
                _details_vm,
                _files_vm,
                _history_changes_vm,
                _working_tree_vm,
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
            _reflog_vm = null;
            _graph_vm = null;
            _details_vm = null;
            _files_vm = null;
            _history_changes_vm = null;
            _working_tree_vm = null;
            _local_changes_vm = null;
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
