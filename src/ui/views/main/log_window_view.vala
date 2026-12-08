using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Log window: repositories, branches, graph, commit, files, comments and changes panels.
     * Stage 4.3: the repositories and branches panels are bound to view models over the window's
     * repository session; the other panels still show sample data (Stages 4.4–4.5).
     */
    public class LogWindowView : View {
        protected override bool owns_title { get { return true; } }

        public RepositoriesPanelViewModel? repositories_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public GraphPanelViewModel? graph_vm { get; private set; }
        public CommitDetailsViewModel? details_vm { get; private set; }
        public FilesPanelViewModel? files_vm { get; private set; }
        public ChangesPanelViewModel? changes_vm { get; private set; }
        public RepositoryStatusViewModel? status_vm { get; private set; }
        public OperationBannerViewModel? banner_vm { get; private set; }

        protected override void configure () {
            repositories_vm = new RepositoriesPanelViewModel (context.services, context.session);
            branches_vm = new BranchesPanelViewModel (context.session);
            PanelRows.bind_repositories (builder.get_object ("log_repos_list") as Gtk.ListBox,
                                         repositories_vm, window, screen_id);
            PanelRows.bind_local_branches (builder.get_object ("log_branches_list") as Gtk.ListBox,
                                           branches_vm, true);
            graph_vm = new GraphPanelViewModel (context.session, context.services.settings);
            var canvas = builder.get_object ("log_graph_canvas") as Gtk.DrawingArea;
            if (canvas != null) {
                GraphCanvas.attach (canvas, graph_vm);
            }
            GraphCanvas.bind_toolbar (builder.get_object ("log_graph_filter_entry") as Gtk.SearchEntry,
                                      builder.get_object ("log_graph_head_btn") as Gtk.Button, graph_vm);
            link_branch_visibility (branches_vm, graph_vm);

            details_vm = new CommitDetailsViewModel (context.session);
            files_vm = new FilesPanelViewModel ();
            changes_vm = new ChangesPanelViewModel (context.session, context.services.settings);
            bind_commit_panels (builder, graph_vm, details_vm, files_vm, changes_vm, context.inspect_commit);
            install_tools (window, repo_actions, files_vm);
            foreach (unowned string name in new string[] { "stage", "unstage", "discard" }) {
                var act = new GLib.SimpleAction (name, null);
                act.set_enabled (false);
                repo_actions.add_action (act);
            }
            status_vm = new RepositoryStatusViewModel (context.session);
            banner_vm = new OperationBannerViewModel (context.session);
            BranchActions.install (window, repo_actions, context.session, branches_vm, graph_vm);
            TagAndStashActions.install (window, repo_actions, context.session, branches_vm, graph_vm);
            HistoryActions.install (
                window, repo_actions, view_actions, context.session, context.services.settings, status_vm, graph_vm
            );
            RemoteActions.install (window, repo_actions, context.session, context.services.settings);
            OperationBanner.attach_before (
                builder.get_object ("log_workspace_paned") as Gtk.Widget,
                window,
                banner_vm,
                builder.get_object ("log_abort_btn") as Gtk.Button
            );
            NetworkStatusBar.attach_after (builder.get_object ("log_status_activity_label") as Gtk.Widget, status_vm);
            if (context.session.operations != null) {
                OperationFeedback.attach (window, context.session.operations);
            }
            bind_status_bar (builder, window, status_vm, graph_vm, files_vm);
            configure_log_window (builder, window);
            // After configure: the dock setup renames the changes toolbar title.
            DiffPanes.bind_toolbar (changes_vm,
                                    builder.get_object ("log_changes_title_label") as Gtk.Label,
                                    builder.get_object ("log_diff_unified") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_side") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_ignore_ws") as Gtk.ToggleButton,
                                    builder.get_object ("log_diff_prev_btn") as Gtk.Button,
                                    builder.get_object ("log_diff_next_btn") as Gtk.Button);
        }

        private static void bind_commit_panels (Gtk.Builder builder, GraphPanelViewModel graph,
                                                CommitDetailsViewModel details, FilesPanelViewModel files,
                                                ChangesPanelViewModel changes,
                                                NoGit.Core.Commit? initial_override = null) {
            CommitPanels.bind (graph, details, files, changes,
                               builder.get_object ("log_commit_header") as Gtk.Box,
                               builder.get_object ("log_files_list") as Gtk.ListBox,
                               builder.get_object ("log_files_filter_entry") as Gtk.SearchEntry,
                               true, initial_override,
                               builder.get_object ("log_files_hidden_label") as Gtk.Label);

            var comments = builder.get_object ("log_comments_list") as Gtk.ListBox;
            if (comments != null) {
                // Review comments need a hosting integration (not part of git); none yet.
                Widgets.clear_listbox (comments);
                var row = new Gtk.ListBoxRow ();
                row.set_child (Widgets.make_label ("No review comments", "sg-muted"));
                comments.append (row);
            }

            var left = builder.get_object ("log_diff_left") as Gtk.TextView;
            var right = builder.get_object ("log_diff_right") as Gtk.TextView;
            if (left != null && right != null) {
                DiffPanes.attach (left, right, builder.get_object ("log_diff_ribbon") as Gtk.DrawingArea, changes);
            }
        }

        /* Title, activity, the selected commit's file count and how many commits the graph shows. */
        private static void bind_status_bar (Gtk.Builder builder, Gtk.Window window, RepositoryStatusViewModel status,
                                             GraphPanelViewModel graph, FilesPanelViewModel files) {
            window.set_title (status.title_for ("Log"));
            var activity = builder.get_object ("log_status_activity_label") as Gtk.Label;
            if (activity != null) {
                status.bind_property ("activity-text", activity, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            var count = builder.get_object ("log_status_files_label") as Gtk.Label;
            if (count != null) {
                files.bind_property ("total-count", count, "label", GLib.BindingFlags.SYNC_CREATE, files_text);
            }
            var right = builder.get_object ("log_status_right_label") as Gtk.Label;
            if (right != null) {
                var right_ref = new WeakObjectRef (right);
                var g_ref = new WeakObjectRef (graph);
                string repo = status.repo_name;
                graph.rows_changed.connect (() => {
                    update_commit_count (right_ref.get_obj () as Gtk.Label, g_ref.get_obj () as GraphPanelViewModel, repo);
                });
                update_commit_count (right, graph, repo);
            }
        }

        private static void update_commit_count (Gtk.Label? label, GraphPanelViewModel? graph, string repo) {
            if (label == null || graph == null) {
                return;
            }
            int shown_commits = int.max (0, graph.row_count - (graph.has_working_tree_row ? 1 : 0));
            string shown = graph.filter_active
                ? "%d of %d commits shown".printf (shown_commits, graph.commit_count)
                : (graph.commit_count == 1 ? "1 commit shown" : "%d commits shown".printf (graph.commit_count));
            label.set_label ("%s · %s".printf (repo, shown));
        }

        private static bool files_text (GLib.Binding b, GLib.Value src, ref GLib.Value dst) {
            uint n = src.get_uint ();
            dst.set_string (n == 1 ? "1 file" : "%u files".printf (n));
            return true;
        }

        /* Tool windows open for the selected file of the selected commit. */
        private static void install_tools (Gtk.Window window, GLib.SimpleActionGroup group, FilesPanelViewModel files) {
            var f_ref = new WeakObjectRef (files);
            ToolActions.install (window, group, () => {
                var f = f_ref.get_obj () as FilesPanelViewModel;
                if (f == null || f.selected == null) {
                    return null;
                }
                if (f.selected.working_row != null) {
                    return new FileTarget.from_working_row (f.selected.working_row);
                }
                return f.commit_oid != null ? new FileTarget.from_file_row (f.commit_oid, f.selected) : null;
            });
        }

        /* Branches unchecked in the branches panel are left out of the graph. */
        internal static void link_branch_visibility (BranchesPanelViewModel branches, GraphPanelViewModel graph) {
            var b_ref = new WeakObjectRef (branches);
            var g_ref = new WeakObjectRef (graph);
            branches.graph_visibility_changed.connect (() => {
                var b = b_ref.get_obj () as BranchesPanelViewModel;
                var g = g_ref.get_obj () as GraphPanelViewModel;
                if (b != null && g != null) {
                    g.set_hidden_branches (b.hidden_branches ());
                }
            });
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
            if (graph_vm != null) {
                graph_vm.dispose_vm ();
                graph_vm = null;
            }
            if (details_vm != null) {
                details_vm.dispose_vm ();
                details_vm = null;
            }
            if (files_vm != null) {
                files_vm.dispose_vm ();
                files_vm = null;
            }
            if (changes_vm != null) {
                changes_vm.dispose_vm ();
                changes_vm = null;
            }
            if (status_vm != null) {
                status_vm.dispose_vm ();
                status_vm = null;
            }
            if (banner_vm != null) {
                banner_vm.dispose_vm ();
                banner_vm = null;
            }
        }

        internal static DockWorkspace? configure_log_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {

            var mounted = ViewHelpers.mount_dock_workspace (
                builder,
                "log_workspace_paned",
                {
                    new PanelMountEntry ("repositories", "log_panel_repositories"),
                    new PanelMountEntry ("branches", "log_panel_branches"),
                    new PanelMountEntry ("graph", "log_panel_graph"),
                    new PanelMountEntry ("commit", "log_panel_commit"),
                    new PanelMountEntry ("files", "log_panel_files"),
                    new PanelMountEntry ("comments", "log_panel_comments"),
                    new PanelMountEntry ("changes", "log_panel_changes")
                },
                Docking.LOG_PROFILE,
                window,
                layout_path
            );
            if (mounted == null) {
                return null;
            }

            foreach (string pid in new string[] { "repositories", "branches", "commit" }) {
                var panel_w = mounted.panel_widgets.get (pid);
                ViewHelpers.strip_simple_header (panel_w);
                panel_w.add_css_class (
                    (pid == "repositories" || pid == "branches") ? "sg-pane-recessed" : "sg-pane"
                );
            }

            ViewHelpers.convert_to_subtoolbar (builder, "log_graph_toolbar", "log_graph_title_label", null, true);
            ViewHelpers.convert_to_subtoolbar (
                builder,
                "log_changes_toolbar",
                "log_changes_title_label",
                null,   // bound to the changes view model
                false,
                true
            );
            return mounted.workspace;
        }
    }
}
