using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

int main (string[] args) {
    Gtk.init ();
    Test.init (ref args);

    Test.add_func ("/theme/css_loads_without_parsing_errors", () => {
        var display = Gdk.Display.get_default ();
        assert (display != null);
        try {
            var res = Theme.apply_dark_theme (display);
            assert (res.provider != null);
            assert (res.errors.size == 0);
            // Calling repeatedly should replace the prior provider cleanly
            var res2 = Theme.apply_dark_theme (display);
            assert (res2.provider != null);
            assert (res2.errors.size == 0);
        } catch (Error e) {
            error ("Unexpected error loading CSS: %s", e.message);
        }
    });

    Test.add_func ("/theme/required_svg_icons_resolve", () => {
        assert (Theme.REQUIRED_ICONS.length == 34);
        var display = Gdk.Display.get_default ();
        assert (display != null);
        var icon_theme = Theme.register_icon_theme (display);
        foreach (string name in Theme.REQUIRED_ICONS) {
            assert (icon_theme.has_icon (name));
            var paintable = icon_theme.lookup_icon (
                name, null, 16, 1, Gtk.TextDirection.LTR, 0
            );
            assert (paintable != null);
        }
    });

    Test.add_func ("/sample_data/odyssey_and_dialog_datasets", () => {
        var palette = Theme.load_palette ();
        assert (palette.get ("bg_app") == "#1e1e21");
        assert (palette.get ("bg_selection") == "#434e90");
        assert (palette.get ("accent_primary") == "#2b72d6");

        assert (SampleData.repositories ().size == 6);
        assert (SampleData.branch_tree ().has_key ("My History"));
        assert (SampleData.branch_tree ().has_key ("Local Branches"));
        assert (SampleData.branch_tree ().has_key ("origin"));
        assert (SampleData.branch_tree ().has_key ("Tags"));
        assert (SampleData.branch_tree ().has_key ("Other Refs"));
        assert (SampleData.branch_tree ().has_key ("Stashes"));
        assert (SampleData.branch_tree ().has_key ("Reflog"));
        assert (SampleData.branch_tree ().has_key ("Recyclable Commits"));

        assert (SampleData.graph_commits ().size >= 12);
        assert (SampleData.journal_commits ().size >= 5);
        assert (SampleData.local_files ().size == 10);
        assert (SampleData.propulsion_diff_left ().size == 17);
        assert (SampleData.propulsion_diff_right ().size == 17);
        assert (SampleData.conflict_panes ().ours.lines.size == 10);
        assert (SampleData.conflict_panes ().working.lines.size == 16);
        assert (SampleData.conflict_panes ().theirs.lines.size == 10);
        assert (SampleData.agent_sessions ().size == 4);
        assert (SampleData.blame_lines ().size == 16);
        assert (SampleData.investigate_candidates ().size == 4);

        assert (SampleData.commit_local_files ().size == 8);
        assert (SampleData.commit_staged_files ().size == 4);
        assert (SampleData.branch_suggestions ().length >= 4);
    });

    return Test.run ();
}
