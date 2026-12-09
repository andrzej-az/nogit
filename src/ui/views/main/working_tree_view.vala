using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Working Tree window: repositories, branches, unstaged / staged files, commit box, diff and
     * journal panels. Stage 4.6: read-only, bound to view models over the window's repository
     * session (staging and committing arrive in Stage 5).
     */
    public class WorkingTreeView : View {
        protected override bool owns_title { get { return true; } }

        public RepositoriesPanelViewModel? repositories_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public WorkingTreeViewModel? working_tree_vm { get; private set; }
        public ChangesPanelViewModel? changes_vm { get; private set; }
        public JournalPanelViewModel? journal_vm { get; private set; }
        public CommitBoxViewModel? commit_box_vm { get; private set; }
        public RepositoryStatusViewModel? status_vm { get; private set; }
        public OperationBannerViewModel? banner_vm { get; private set; }
        public SubmoduleSyncBannerViewModel? sync_banner_vm { get; private set; }

        protected override void configure () {
            var session = context.session;
            repositories_vm = new RepositoriesPanelViewModel (context.services, session);
            branches_vm = new BranchesPanelViewModel (session);
            working_tree_vm = new WorkingTreeViewModel (session);
            changes_vm = new ChangesPanelViewModel (session, context.services.settings);
            journal_vm = new JournalPanelViewModel (session);
            commit_box_vm = new CommitBoxViewModel (session, context.services.settings);
            status_vm = new RepositoryStatusViewModel (session);
            banner_vm = new OperationBannerViewModel (session);
            sync_banner_vm = new SubmoduleSyncBannerViewModel (session, context.services.settings);

            var repos_list = builder.get_object ("wt_repos_list") as Gtk.ListView;
            PanelRows.bind_repositories (repos_list, repositories_vm, window, screen_id, false,
                                         builder.get_object ("wt_repos_filter") as Gtk.SearchEntry);
            PanelRows.bind_branches_with_groups (builder.get_object ("wt_branches_list") as Gtk.ListView, branches_vm);
            StatusLists.bind (builder.get_object ("wt_unstaged_list") as Gtk.ListView,
                              builder.get_object ("wt_staged_list") as Gtk.ListView,
                              builder.get_object ("wt_file_filter_entry") as Gtk.SearchEntry,
                              working_tree_vm, changes_vm,
                              builder.get_object ("wt_files_context_menu") as GLib.MenuModel);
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
            bind_journal (builder, journal_vm);

            CommitBoxBinder.bind (
                builder,
                window,
                commit_box_vm,
                "wt_commit_text",
                "wt_commit_amend_check",
                "wt_commit_btn",
                "wt_commit_status_box",
                "wt_commit_status_label",
                "wt_commit_settings_btn"
            );
            var left = builder.get_object ("wt_diff_left") as Gtk.TextView;
            var right = builder.get_object ("wt_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("wt_diff_ribbon") as Gtk.DrawingArea, changes_vm);
                DiffPanes.bind_patch_toolbar (
                    window,
                    left,
                    changes_vm,
                    builder.get_object ("wt_hunk_stage_btn") as Gtk.Button,
                    builder.get_object ("wt_hunk_unstage_btn") as Gtk.Button
                );
            }

            var ws = configure_working_tree_window (builder, window);
            PanelRows.bind_repos_workspace (repos_list, repositories_vm, ws);
            // After configure: the dock setup renames the changes toolbar title.
            DiffPanes.bind_toolbar (changes_vm,
                                    builder.get_object ("wt_changes_title_label") as Gtk.Label,
                                    builder.get_object ("wt_diff_unified") as Gtk.ToggleButton,
                                    builder.get_object ("wt_diff_side") as Gtk.ToggleButton,
                                    builder.get_object ("wt_diff_ignore_ws") as Gtk.ToggleButton,
                                    null, null);
        }

        protected override void cleanup () {
            if (repositories_vm != null) {
                repositories_vm.dispose_vm ();
                repositories_vm = null;
            }
            if (branches_vm != null) {
                branches_vm.dispose_vm ();
                branches_vm = null;
            }
            if (working_tree_vm != null) {
                working_tree_vm.dispose_vm ();
                working_tree_vm = null;
            }
            if (changes_vm != null) {
                changes_vm.dispose_vm ();
                changes_vm = null;
            }
            if (journal_vm != null) {
                journal_vm.dispose_vm ();
                journal_vm = null;
            }
            if (commit_box_vm != null) {
                commit_box_vm.dispose_vm ();
                commit_box_vm = null;
            }
            if (status_vm != null) {
                status_vm.dispose_vm ();
                status_vm = null;
            }
            if (banner_vm != null) {
                banner_vm.dispose_vm ();
                banner_vm = null;
            }
            if (sync_banner_vm != null) {
                sync_banner_vm.dispose_vm ();
                sync_banner_vm = null;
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
            // Files beyond the list limit (ignored files are not listed or counted yet).
            var hidden = builder.get_object ("wt_files_hidden_label") as Gtk.Label;
            if (hidden != null) {
                vm.bind_property ("hidden-text", hidden, "label", GLib.BindingFlags.SYNC_CREATE);
                vm.bind_property ("hidden-text", hidden, "visible", GLib.BindingFlags.SYNC_CREATE, not_empty);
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

        private static bool not_empty (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            unowned string? text = src.get_string ();
            dst.set_boolean (text != null && text != "");
            return true;
        }

        // ---- journal -----------------------------------------------------------------------------

        private static void bind_journal (Gtk.Builder builder, JournalPanelViewModel vm) {
            var branch = builder.get_object ("wt_journal_branch_label") as Gtk.Label;
            if (branch != null) {
                vm.bind_property ("branch-label", branch, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var tracking = builder.get_object ("wt_journal_tracking_label") as Gtk.Label;
            if (tracking != null) {
                vm.bind_property ("tracking-text", tracking, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var canvas = builder.get_object ("wt_journal_canvas") as Gtk.DrawingArea;
            if (canvas != null) {
                JournalCanvas.attach (canvas, vm);
            }
        }

        internal static DockWorkspace? configure_working_tree_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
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
                layout_path
            );
            if (mounted == null) {
                return null;
            }

            foreach (string pid in new string[] { "repositories", "branches" }) {
                var panel_w = mounted.panel_widgets.get (pid);
                ViewHelpers.strip_simple_header (panel_w);
                panel_w.add_css_class ("sg-pane-recessed");
            }
            foreach (string pid in new string[] { "files", "commit", "changes", "journal" }) {
                mounted.panel_widgets.get (pid).add_css_class ("sg-pane");
            }

            ViewHelpers.convert_to_subtoolbar (builder, "wt_files_toolbar", "wt_files_title_label", null, true);
            ViewHelpers.convert_to_subtoolbar (builder, "wt_commit_toolbar", "wt_commit_title_label", null, true);
            ViewHelpers.convert_to_subtoolbar (
                builder,
                "wt_changes_toolbar",
                "wt_changes_title_label",
                null,   // bound to the changes view model
                false,
                true
            );
            ViewHelpers.convert_to_subtoolbar (builder, "wt_journal_toolbar", "wt_journal_title_label", null, true);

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
