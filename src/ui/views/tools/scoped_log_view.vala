using NoGit.Fixtures;

namespace NoGit.UI {

    /** Log scoped to a single file. */
    public class ScopedLogView : View {

        protected override void configure () {
            configure_scoped_log_window (builder);
        }

        internal static void configure_scoped_log_window (Gtk.Builder builder) {
            var branch_tree = SampleData.branch_tree ();
            var branch_rows = new Gee.ArrayList<BranchEntry> ();
            foreach (var b in branch_tree.get ("Local Branches")) {
                branch_rows.add (b);
            }
            var tags = branch_tree.get ("Tags");
            for (int idx = 0; idx < int.min (3, tags.size); idx++) {
                var tag = tags.get (idx);
                branch_rows.add (new BranchEntry (
                    tag.name,
                    tag.sha,
                    idx + 4,
                    tag.same_state ? "#B9A64C" : "#67B7B1",
                    false,
                    true
                ));
            }

            Widgets.populate_branch_rows_with_swatches (
                builder.get_object ("scoped_log_branches_list") as Gtk.ListBox,
                branch_rows,
                true
            );

            var scoped_commits = SampleData.scoped_log_commits ();
            Widgets.bind_drawing_area (builder, "scoped_log_graph_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, scoped_commits);
            });

            var same_tags = new Gee.ArrayList<string> ();
            foreach (var t in tags) {
                if (t.same_state) {
                    same_tags.add (t.name);
                }
            }
            Widgets.populate_commit_header (
                builder.get_object ("scoped_log_commit_header") as Gtk.Box,
                SampleData.graph_commits ().get (0),
                false,
                same_tags
            );

            ViewHelpers.populate_commit_files_list (
                builder.get_object ("scoped_log_files_list") as Gtk.ListBox,
                SampleData.scoped_log_files (),
                68,
                20
            );

            var diff_left = SampleData.propulsion_diff_left ();
            var diff_right = SampleData.propulsion_diff_right ();
            var ribbons = SampleData.propulsion_ribbons ();
            Widgets.populate_diff_side (
                builder.get_object ("scoped_log_diff_left") as Gtk.TextView,
                diff_left,
                diff_right,
                false
            );
            Widgets.populate_diff_side (
                builder.get_object ("scoped_log_diff_right") as Gtk.TextView,
                diff_right,
                diff_left,
                true
            );
            Widgets.bind_drawing_area (builder, "scoped_log_diff_ribbon", (a, cr, w, h) => {
                Renderers.draw_diff_ribbons (a, cr, w, h, ribbons);
            });
        }
    }
}
