using NoGit.Fixtures;

namespace NoGit.UI {

    /** Working Tree window: status lists, commit box, diff and journal panels. */
    public class WorkingTreeView : View {

        protected override void configure () {
            configure_working_tree_window (builder, window);
        }

        internal static DockWorkspace? configure_working_tree_window (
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
                builder.get_object ("wt_repos_list") as Gtk.ListBox,
                sub_repos,
                "working-tree-odyssey",
                false
            );

            var branch_tree = SampleData.branch_tree ();
            var extra = new Gee.ArrayList<ExtraBranchRow> ();
            extra.add (new ExtraBranchRow ("origin (%d)".printf (branch_tree.get ("origin").size)));
            extra.add (new ExtraBranchRow ("Tags (%d)".printf (branch_tree.get ("Tags").size)));
            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("wt_branches_list") as Gtk.ListBox,
                branch_tree.get ("Local Branches"),
                false,
                extra
            );

            var unstaged = new Gee.ArrayList<FileEntry> ();
            var staged = new Gee.ArrayList<FileEntry> ();
            foreach (var f in SampleData.local_files ()) {
                if (f.staged) {
                    staged.add (f);
                } else {
                    unstaged.add (f);
                }
            }

            ViewHelpers.populate_commit_files_list (builder.get_object ("wt_unstaged_list") as Gtk.ListBox, unstaged);
            ViewHelpers.populate_commit_files_list (builder.get_object ("wt_staged_list") as Gtk.ListBox, staged);

            var wt_commit_tv = builder.get_object ("wt_commit_text") as Gtk.TextView;
            if (wt_commit_tv != null) {
                wt_commit_tv.get_buffer ().set_text (
                    "Document keyboard safeguards and refine throttle preset review",
                    -1
                );
            }

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            var journal_commits = SampleData.journal_commits ();

            Widgets.populate_diff_side (
                builder.get_object ("wt_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("wt_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            var wt_diff_da = Widgets.bind_drawing_area (builder, "wt_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });
            if (wt_diff_da != null) {
                wt_diff_da.set_content_height (48);
            }
            var journal_da = Widgets.bind_drawing_area (builder, "wt_journal_canvas", (a, cr, w, h) => {
                Renderers.draw_journal_graph (a, cr, w, h, journal_commits);
            });
            if (journal_da != null) {
                journal_da.set_content_height (int.max (180, journal_commits.size * 26));
            }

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
                "Index vs. Working Tree (EOL: Unix)",
                false,
                true
            );
            ViewHelpers.convert_to_subtoolbar (builder, "wt_journal_toolbar", "wt_journal_title_label", null, true);

            var repo_actions = (window != null) ? View.repo_actions_of (window) : null;
            if (repo_actions != null && repo_actions.lookup_action ("commit") == null) {
                var win_ref = new WeakWindowRef (window);
                var act_commit = new GLib.SimpleAction ("commit", null);
                act_commit.activate.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        View.open_from (w, "commit_dialog", true);
                    }
                });
                repo_actions.add_action (act_commit);
            }
            return mounted.workspace;
        }
    }
}
