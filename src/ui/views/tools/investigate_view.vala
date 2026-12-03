using NoGit.Fixtures;

namespace NoGit.UI {

    /** Investigate: blame + origins perspectives with candidate list. */
    public class InvestigateView : View {

        protected override void configure () {
            configure_investigate_window (builder);
        }

        internal static void configure_investigate_window (Gtk.Builder builder) {
            var nav_commits = SampleData.investigate_nav_commits ();
            Widgets.bind_drawing_area (builder, "investigate_nav_canvas", (a, cr, w, h) => {
                Renderers.draw_commit_graph (a, cr, w, h, nav_commits);
            });
            Widgets.populate_blame_code_view (
                builder.get_object ("investigate_blame_view") as Gtk.TextView,
                SampleData.blame_lines (),
                true
            );

            var candidates = SampleData.investigate_candidates ();
            var cand_list = builder.get_object ("investigate_candidates_list") as Gtk.ListBox;
            if (cand_list != null) {
                Widgets.clear_listbox (cand_list);
                for (int idx = 0; idx < candidates.size; idx++) {
                    var cand = candidates.get (idx);
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 3);
                    var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    int pct = cand.similarity_pct;
                    string sim_css = (pct >= 90)
                        ? "sg-badge-pass"
                        : ((pct >= 60) ? "sg-badge-ahead" : "sg-pill-remote");
                    top.append (Widgets.make_pill (cand.similarity, sim_css));
                    top.append (Widgets.make_pill (cand.sha, (idx == 0) ? "sg-pill-local" : "sg-pill-remote"));
                    top.append (Widgets.make_label (cand.file_path, null, 0.0f, true, Pango.EllipsizeMode.END));
                    top.append (Widgets.make_label (cand.date, "sg-muted"));
                    col.append (top);

                    string sub = "%s · %s · %s".printf (cand.author, cand.line_range, cand.commit_subject);
                    col.append (Widgets.make_label (
                        sub,
                        (idx == 0) ? "sg-secondary" : "sg-muted",
                        0.0f,
                        false,
                        Pango.EllipsizeMode.END
                    ));
                    row.set_child (col);
                    cand_list.append (row);
                }
                Widgets.select_row (cand_list, 0);
            }

            if (candidates.size > 0) {
                var first = candidates.get (0);
                string old_lines = ViewHelpers.prefix_lines ("-    ", first.snippet_old);
                string new_lines = ViewHelpers.prefix_lines ("+    ", first.snippet_new);
                string diff_text =
                    "--- a/%s  (%s, %s)\n".printf (first.file_path, first.sha, first.line_range) +
                    "+++ b/console/web/templates/propulsion.html (52a7d91c, lines 10–16)\n" +
                    "@@ -18,5 +10,7 @@\n" +
                    "  <div class=\"telemetry-grid\">\n" +
                    old_lines + "\n" +
                    new_lines + "\n" +
                    "+    <div class=\"metric shortcut-hint\">Arm Preset: Ctrl+Shift+P</div>\n" +
                    "+    <div class=\"metric guard-status\">Abort Guard: Armed (RCS Ready)</div>\n" +
                    "+    <div class=\"metric thermal-margin\">Thermal Margin: +180 K</div>\n" +
                    "  </div>";
                Widgets.populate_unified_diff_view (
                    builder.get_object ("investigate_diff_view") as Gtk.TextView,
                    diff_text
                );
            }
        }
    }
}
