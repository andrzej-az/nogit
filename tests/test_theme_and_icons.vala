using NoGit.UI;
using NoGit.App;
using NoGit.ViewModels;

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
        foreach (var item in ToolbarCatalog.all ()) {
            assert (icon_theme.has_icon (item.icon_name));
            var paintable = icon_theme.lookup_icon (
                item.icon_name, null, 16, 1, Gtk.TextDirection.LTR, 0
            );
            assert (paintable != null);
        }
    });

    Test.add_func ("/theme/palette_defaults", () => {
        var palette = Theme.load_palette ();
        assert (palette.get ("bg_app") == "#1e1e21");
        assert (palette.get ("bg_selection") == "#434e90");
        assert (palette.get ("accent_primary") == "#2b72d6");
    });

    return Test.run ();
}
