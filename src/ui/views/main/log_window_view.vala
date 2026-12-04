using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Log window: repositories, branches, graph, commit, files, comments and changes panels.
     * Stage 4.3: the repositories and branches panels are bound to view models over the window's
     * repository session; the other panels still show sample data (Stages 4.4–4.5).
     */
    public class LogWindowView : View {
        public RepositoriesPanelViewModel? repositories_vm { get; private set; }
        public BranchesPanelViewModel? branches_vm { get; private set; }
        public GraphPanelViewModel? graph_vm { get; private set; }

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
            configure_log_window (builder, window);
        }

        /* Branches unchecked in the branches panel are left out of the graph. */
        private static void link_branch_visibility (BranchesPanelViewModel branches, GraphPanelViewModel graph) {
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
        }

        internal static DockWorkspace? configure_log_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {

            var graph_commits = SampleData.graph_commits ();
            Widgets.populate_commit_header (
                builder.get_object ("log_commit_header") as Gtk.Box,
                graph_commits.get (0),
                false
            );
            ViewHelpers.populate_commit_files_list (
                builder.get_object ("log_files_list") as Gtk.ListBox,
                graph_commits.get (0).files
            );

            var comments_list = builder.get_object ("log_comments_list") as Gtk.ListBox;
            if (comments_list != null) {
                Widgets.clear_listbox (comments_list);
                string[,] comments = {
                    {
                        "PR #419 · Review Comment (Maya Singh)",
                        "Verified Ctrl+Shift+P shortcut aria-hint on HIL console bench."
                    },
                    {
                        "PR #419 · CI Gate (Odyssey HIL Bench)",
                        "All 14 keyboard shortcut checks and throttle step transitions passed."
                    }
                };
                for (int i = 0; i < comments.length[0]; i++) {
                    var row = new Gtk.ListBoxRow ();
                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
                    col.append (Widgets.make_label (comments[i, 0]));
                    col.append (Widgets.make_label (comments[i, 1], "sg-muted", 0.0f, false, null, true));
                    row.set_child (col);
                    comments_list.append (row);
                }
            }

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            Widgets.populate_diff_side (
                builder.get_object ("log_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("log_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "log_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });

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
                "propulsion.html (Modified)",
                false,
                true
            );
            return mounted.workspace;
        }
    }
}
