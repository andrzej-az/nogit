using NoGit.Fixtures;

namespace NoGit.UI {

    /** Log window: repositories, branches, graph, commit, files, comments and changes panels. */
    public class LogWindowView : View {

        protected override void configure () {
            configure_log_window (builder, window);
        }

        internal static DockWorkspace? configure_log_window (
            Gtk.Builder builder,
            Gtk.Window? window = null,
            string? layout_path = null
        ) {
            var repos = SampleData.repositories ();
            var sub_repos = new Gee.ArrayList<RepoEntry> ();
            for (int i = 0; i < int.min (4, repos.size); i++) {
                sub_repos.add (repos.get (i));
            }
            Widgets.populate_repo_list (
                builder.get_object ("log_repos_list") as Gtk.ListBox,
                sub_repos,
                "features-odyssey"
            );

            var branch_tree = SampleData.branch_tree ();
            var extra = new Gee.ArrayList<ExtraBranchRow> ();
            extra.add (new ExtraBranchRow ("Recyclable Commits (2)", null, false));
            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("log_branches_list") as Gtk.ListBox,
                branch_tree.get ("Local Branches"),
                true,
                extra
            );

            var graph_commits = SampleData.graph_commits ();
            Widgets.bind_drawing_area (builder, "log_graph_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, graph_commits);
            });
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
