using NoGit.Fixtures;

namespace NoGit.UI {

    /** Blame window: annotated document plus history of the current line. */
    public class BlameView : View {

        protected override void configure () {
            configure_blame_window (builder);
        }

        internal static void configure_blame_window (Gtk.Builder builder) {
            var blame_lines = SampleData.blame_lines ();
            var info_list = builder.get_object ("blame_info_list") as Gtk.ListBox;
            if (info_list != null) {
                Widgets.clear_listbox (info_list);
                int sel_idx = 0;
                for (int idx = 0; idx < blame_lines.size; idx++) {
                    var line = blame_lines.get (idx);
                    if (line.line_no == 4) {
                        sel_idx = idx;
                    }
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                    bool is_head_sha = (line.sha == "4e1167f1");

                    if (line.line_no == 4) {
                        box.append (Widgets.make_pill (line.sha, "sg-pill-head", 74));
                    } else if (is_head_sha) {
                        box.append (Widgets.make_pill (line.sha, "sg-badge-ahead", 74));
                    } else {
                        box.append (Widgets.make_label (line.sha, "sg-secondary", 0.0f, false, null, false, 74));
                    }

                    if (is_head_sha) {
                        box.append (Widgets.make_pill (line.status, "sg-badge-ahead", 44));
                    } else {
                        box.append (Widgets.make_label (
                            line.status,
                            (line.status == "M") ? "sg-secondary" : "sg-muted",
                            0.0f,
                            false,
                            null,
                            false,
                            44
                        ));
                    }

                    box.append (Widgets.make_label (line.author, null, 0.0f, true, Pango.EllipsizeMode.END));

                    if (is_head_sha) {
                        var date_wrap = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
                        date_wrap.set_size_request (40, -1);
                        date_wrap.set_valign (Gtk.Align.CENTER);
                        var date_pill = Widgets.make_label (line.date, "sg-badge-ahead", 0.0f, true);
                        date_pill.set_halign (Gtk.Align.END);
                        date_pill.set_valign (Gtk.Align.CENTER);
                        date_wrap.append (date_pill);
                        box.append (date_wrap);
                    } else {
                        box.append (Widgets.make_label (line.date, "sg-muted", 1.0f, false, null, false, 40));
                    }

                    box.append (Widgets.make_label (line.line_no.to_string (), "sg-muted", 1.0f, false, null, false, 36));
                    row.set_child (box);
                    info_list.append (row);
                }
                Widgets.select_row (info_list, sel_idx);
            }

            Widgets.populate_blame_code_view (
                builder.get_object ("blame_code_view") as Gtk.TextView,
                blame_lines,
                false
            );

            var line_hist = builder.get_object ("blame_line_history_list") as Gtk.ListBox;
            if (line_hist != null) {
                Widgets.clear_listbox (line_hist);
                string[,] revisions = {
                    {
                        "4e1167f1",
                        "sg-pill-head",
                        "Today 14:22",
                        "Stuart Corrans",
                        "+ <span class=\"badge shortcut\" data-shortcut=\"Ctrl+Shift+P\">Preset Mode</span> — Bind Ctrl+Shift+P"
                    },
                    {
                        "21d0c4a7",
                        "sg-pill-local",
                        "11d ago",
                        "Daria Novak",
                        "~ <span class=\"badge\">Manual Mode</span> — Archive legacy controls.html markup"
                    },
                    {
                        "01c9d311",
                        "sg-pill-remote",
                        "21d ago",
                        "Stuart Corrans",
                        "+ <span class=\"mode-pill\">Manual</span> — Initialize Odyssey flight console propulsion module"
                    }
                };
                for (int idx = 0; idx < revisions.length[0]; idx++) {
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    box.append (Widgets.make_pill (revisions[idx, 0], revisions[idx, 1], 88));
                    box.append (Widgets.make_label (
                        revisions[idx, 2],
                        (idx == 0) ? "sg-secondary" : "sg-muted",
                        0.0f,
                        false,
                        null,
                        false,
                        100
                    ));
                    box.append (Widgets.make_label (
                        revisions[idx, 3],
                        (idx > 0) ? "sg-secondary" : null,
                        0.0f,
                        false,
                        null,
                        false,
                        130
                    ));
                    box.append (Widgets.make_label (revisions[idx, 4], null, 0.0f, true, Pango.EllipsizeMode.END));
                    row.set_child (box);
                    line_hist.append (row);
                }
                Widgets.select_row (line_hist, 0);
            }
        }
    }
}
