using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Working Tree window: repositories, branches, unstaged / staged files, commit box, diff and
     * journal panels. Stage 4.6: read-only, bound to view models over the window's repository
     * session (staging and committing arrive in Stage 5).
     */
    public class WorkingTreeView : View {
        protected override bool owns_title { get { return true; } }

        private MainWindowModels? models = null;

        public RepositoriesPanelViewModel? repositories_vm { get { return models != null ? models.repositories_vm : null; } }
        public BranchesPanelViewModel? branches_vm { get { return models != null ? models.branches_vm : null; } }
        public WorkingTreeViewModel? working_tree_vm { get { return models != null ? models.working_tree_vm : null; } }
        public ChangesPanelViewModel? changes_vm { get { return models != null ? models.local_changes_vm : null; } }
        public JournalPanelViewModel? journal_vm { get { return models != null ? models.journal_vm : null; } }
        public CommitBoxViewModel? commit_box_vm { get { return models != null ? models.commit_box_vm : null; } }
        public RepositoryStatusViewModel? status_vm { get { return models != null ? models.status_vm : null; } }
        public OperationBannerViewModel? banner_vm { get { return models != null ? models.banner_vm : null; } }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get { return models != null ? models.sync_banner_vm : null; } }

        protected override void configure () {
            var session = context.session;
            models = new MainWindowModels (context);

            bind_status_bar (builder, working_tree_vm, status_vm, session);
            install_tools (window, repo_actions, working_tree_vm);
            WorkingTreeActions.install (window, repo_actions, working_tree_vm, session.operations);
            BranchActions.install (window, repo_actions, session, branches_vm);
            TagAndStashActions.install (window, repo_actions, session, branches_vm);
            HistoryActions.install (window, repo_actions, view_actions, session, context.services.settings, status_vm, null, null, commit_box_vm);
            RemoteActions.install (window, repo_actions, session, context.services.settings);
            SubmoduleActions.install (window, repo_actions, context.services, session);
            OperationBanner.attach_before (
                builder.get_object ("wt_workspace_paned") as Gtk.Widget,
                window,
                banner_vm,
                builder.get_object ("wt_abort_btn") as Gtk.Button
            );
            SubmoduleSyncBanner.attach_before (
                builder.get_object ("wt_workspace_paned") as Gtk.Widget,
                window,
                sync_banner_vm,
                context.services
            );
            NetworkStatusBar.attach_after (builder.get_object ("wt_status_activity_label") as Gtk.Widget, status_vm);
            if (session.operations != null) {
                OperationFeedback.attach (window, session.operations);
            }
            window.set_title (status_vm.title_for (_("Working Tree")));
            var activity = builder.get_object ("wt_status_activity_label") as Gtk.Label;
            if (activity != null) {
                status_vm.bind_property ("activity-text", activity, "label", GLib.BindingFlags.SYNC_CREATE);
            }

            var panel_ctx = new PanelContext (
                builder,
                window,
                Docking.WORKING_TREE_PROFILE.id_prefix,
                screen_id,
                context,
                repo_actions,
                view_actions
            );
            models.populate_panel_context (panel_ctx, Docking.WORKING_TREE_PROFILE);
            configure_working_tree_window (builder, window, null, panel_ctx);
            MainMenus.install (builder, "wt_menubar", "wt");
        }

        protected override void cleanup () {
            if (models != null) {
                models.dispose_all ();
                models = null;
            }
        }

        /* Tool windows open for the selected working-tree file. */
        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup group, WorkingTreeViewModel vm) {
            var vm_ref = new WeakObjectRef (vm);
            ToolActions.install (window, group, () => {
                var v = vm_ref.get_obj () as WorkingTreeViewModel;
                return (v != null && v.selected != null) ? new FileTarget.from_working_row (v.selected) : null;
            });
        }

        // ---- status bar --------------------------------------------------------------------------

        private static void bind_status_bar (Gtk.Builder builder, WorkingTreeViewModel vm, RepositoryStatusViewModel status_vm, NoGit.Services.RepositorySession session) {
            var counts = builder.get_object ("wt_status_counts_label") as Gtk.Label;
            if (counts != null) {
                vm.bind_property ("summary-text", counts, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var right = builder.get_object ("wt_status_right_label") as Gtk.Label;
            if (right != null) {
                var dir = session.info.work_tree ?? session.info.git_dir;
                string base_name = dir.get_basename () ?? "";
                var r_ref = new WeakObjectRef (right);
                var s_ref = new WeakObjectRef (status_vm);
                status_vm.notify["is-sparse-checkout"].connect (() => {
                    var l = r_ref.get_obj () as Gtk.Label;
                    var sv = s_ref.get_obj () as RepositoryStatusViewModel;
                    if (l != null && sv != null) {
                        l.set_label (format_right_status (base_name, sv));
                    }
                });
                status_vm.notify["is-network-polling"].connect (() => {
                    var l = r_ref.get_obj () as Gtk.Label;
                    var sv = s_ref.get_obj () as RepositoryStatusViewModel;
                    if (l != null && sv != null) {
                        l.set_label (format_right_status (base_name, sv));
                    }
                });
                right.set_label (format_right_status (base_name, status_vm));
            }
        }

        private static string format_right_status (string base_name, RepositoryStatusViewModel sv) {
            string sparse = sv.is_sparse_checkout ? _(" · Sparse checkout") : "";
            string net = sv.is_network_polling ? _(" · Polling (network folder)") : "";
            /* TRANSLATORS: %s is the repository folder basename followed by mode/sparse/polling suffixes. */
            return _("%s · Index vs. Working Tree%s%s").printf (base_name, sparse, net);
        }

        internal static DockWorkspace? configure_working_tree_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null,
            PanelContext? panel_ctx = null
        ) {
            var mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "wt_workspace_paned",
                {
                    new PanelMountEntry ("repositories", "wt_panel_repositories"),
                    new PanelMountEntry ("branches", "wt_panel_branches"),
                    new PanelMountEntry ("files", "wt_panel_files"),
                    new PanelMountEntry ("commit", "wt_panel_commit"),
                    new PanelMountEntry ("changes", "wt_panel_changes"),
                    new PanelMountEntry ("journal", "wt_panel_journal")
                },
                Docking.WORKING_TREE_PROFILE,
                window,
                layout_path,
                true,
                true,
                panel_ctx
            );
            if (mounted == null) {
                return null;
            }

            return mounted.workspace;
        }

        public override bool has_unsaved_edits () {
            return commit_box_vm != null && commit_box_vm.amend_message_dirty;
        }

        public override string? carried_repos_filter () {
            var e = builder.get_object ("wt_repos_filter") as Gtk.SearchEntry;
            return e != null ? e.get_text () : null;
        }

        public override void restore_repos_filter (string text) {
            var e = builder.get_object ("wt_repos_filter") as Gtk.SearchEntry;
            if (e != null) {
                e.set_text (text);
            }
        }
    }
}
