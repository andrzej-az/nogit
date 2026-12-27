using NoGit.UI;
using NoGit.App;
using NoGit.ViewModels;

// Deprecated-free spellings of the display-wide provider calls (as in src/ui/theme.vala).
[CCode (cheader_filename = "gtk/gtk.h", cname = "gtk_style_context_add_provider_for_display")]
extern void add_provider_for_display (Gdk.Display display, Gtk.StyleProvider provider, uint priority);
[CCode (cheader_filename = "gtk/gtk.h", cname = "gtk_style_context_remove_provider_for_display")]
extern void remove_provider_for_display (Gdk.Display display, Gtk.StyleProvider provider);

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
        assert (Theme.REQUIRED_ICONS.length == 35);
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

    /* The repositories tree reserves an indent where a row with no children would have its expander
       arrow, so top-level repositories share one icon column. GTK themes size indents and arrows
       differently (GTK's Default theme: 8 px indents; adw-gtk3: 16 px), so `.sg-repo-tree` pins both.
       Lay out real tree expanders under several emulated themes and check the columns line up. */
    Test.add_func ("/theme/repo_tree_rows_align_under_any_theme", () => {
        var display = Gdk.Display.get_default ();
        assert (display != null);
        try {
            Theme.apply_dark_theme (display);
        } catch (Error e) {
            error ("Unexpected error loading CSS: %s", e.message);
        }

        string[] emulated_themes = {
            "treeexpander indent { -gtk-icon-size: 8px; }",
            "treeexpander indent { -gtk-icon-size: 16px; } expander { min-width: 16px; min-height: 16px; }",
            "treeexpander { border-spacing: 6px; } treeexpander indent { -gtk-icon-size: 24px; margin: 0 3px; }"
            + " treeexpander > expander { min-width: 20px; padding: 2px; }",
        };
        var failures = new StringBuilder ();
        foreach (string css in emulated_themes) {
            var theme = new Gtk.CssProvider ();
            theme.load_from_string (css);
            add_provider_for_display (display, theme, Gtk.STYLE_PROVIDER_PRIORITY_THEME + 50);

            // Root: "parent" (one child) and "leaf" (none); autoexpand shows the child.
            var child_items = new GLib.ListStore (typeof (Gtk.StringObject));
            child_items.append (new Gtk.StringObject ("child"));
            var root_items = new GLib.ListStore (typeof (Gtk.StringObject));
            root_items.append (new Gtk.StringObject ("parent"));
            root_items.append (new Gtk.StringObject ("leaf"));
            var tree = new Gtk.TreeListModel (root_items, false, true, (item) => {
                return ((Gtk.StringObject) item).get_string () == "parent" ? child_items : null;
            });
            assert (tree.get_n_items () == 3);

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            box.add_css_class ("sg-repo-tree");
            var labels = new Gtk.Label[3];
            for (uint i = 0; i < 3; i++) {
                var trow = tree.get_row (i);
                var exp = new Gtk.TreeExpander ();
                // As the repository row factory binds a row: always indent for the icon, hide the
                // arrow of a row without children.
                exp.set_indent_for_icon (true);
                exp.set_hide_expander (!trow.is_expandable ());
                exp.set_list_row (trow);
                labels[i] = new Gtk.Label (((Gtk.StringObject) trow.get_item ()).get_string ());
                exp.set_child (labels[i]);
                box.append (exp);
            }
            var win = new Gtk.Window ();
            win.set_child (box);
            win.present ();
            int64 deadline = GLib.get_monotonic_time () + 5 * 1000000;
            while (labels[2].get_width () == 0 && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
            }
            assert (labels[2].get_width () > 0);

            float[] x = new float[3];
            for (int i = 0; i < 3; i++) {
                Graphene.Point p;
                assert (labels[i].compute_point (box, Graphene.Point () { x = 0, y = 0 }, out p));
                x[i] = p.x;
            }
            // Row 0 "parent" (arrow), row 1 "child" (depth 1), row 2 "leaf" (no arrow).
            if (x[2] != x[0] || x[1] != 2 * x[0]) {
                failures.append ("\n  theme '%s': parent at %g, leaf at %g, child at %g".printf (css, x[0], x[2], x[1]));
            }
            win.destroy ();
            remove_provider_for_display (display, theme);
        }
        if (failures.len > 0) {
            Test.fail_printf ("repository rows misaligned (want leaf == parent, child == 2 * parent):%s", failures.str);
        }
    });

    Test.add_func ("/theme/font_preferences_restyle_ui_and_code", () => {
        var display = Gdk.Display.get_default ();
        assert (display != null);
        try {
            Theme.ensure_applied (display);
        } catch (Error e) {
            error ("theme: %s", e.message);
        }
        // Built-in fonts: the stylesheet is used as written and no code override is installed.
        assert (Theme.code_font_css () == null);
        string css = "window { font-family: \"Noto Sans\", sans-serif; font-size: 15px; } .x { font-size: 14px; }";
        assert (Theme.scale_stylesheet (css) == css);

        Theme.apply_fonts ("Cantarell", 20, "Fira Code", 18);
        string scaled = Theme.scale_stylesheet (css);
        assert ("\"Cantarell\", sans-serif" in scaled);
        assert ("font-size: 20px" in scaled);
        assert ("font-size: 18.67px" in scaled);
        string? code = Theme.code_font_css ();
        assert (code != null);
        assert (".sg-code-view" in code && "\"Fira Code\", monospace" in code && "font-size: 18px" in code);
        assert ("textview.monospace" in code);
        var provider = new Gtk.CssProvider ();
        int errors = 0;
        provider.parsing_error.connect (() => { errors++; });
        provider.load_from_string (code);
        assert (errors == 0);

        // Interface size alone: code views keep the code size, other monospace text is untouched.
        Theme.apply_fonts ("", 18, "", 15);
        code = Theme.code_font_css ();
        assert (code != null && "font-size: 15px" in code && !("textview.monospace" in code));

        // Line spacing alone: only a line height, from the code font's normal line height.
        Theme.apply_fonts ("", 15, "", 15, 1.5);
        code = Theme.code_font_css ();
        assert (code != null && "line-height: " in code && !("textview.monospace text { font-family" in code));
        var spacing_provider = new Gtk.CssProvider ();
        spacing_provider.parsing_error.connect (() => { errors++; });
        spacing_provider.load_from_string (code);
        assert (errors == 0);

        Theme.apply_fonts ("", 15, "", 15);
        assert (Theme.code_font_css () == null);
    });

    Test.add_func ("/theme/font_settings_apply_when_changed", () => {
        var settings = new NoGit.Services.SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        Theme.bind_fonts (settings);
        assert (Theme.code_font_css () == null);
        settings.code_font_family = "DejaVu Sans Mono";
        settings.code_font_size = 17;
        var ctx = GLib.MainContext.default ();
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
        string? code = Theme.code_font_css ();
        assert (code != null && "\"DejaVu Sans Mono\"" in code && "font-size: 17px" in code);
        settings.code_font_family = "";
        settings.code_font_size = NoGit.Services.SettingsService.DEFAULT_FONT_SIZE;
        while (ctx.pending ()) {
            ctx.iteration (false);
        }
        assert (Theme.code_font_css () == null);
    });

    Test.add_func ("/theme/palette_defaults", () => {
        var palette = Theme.load_palette ();
        assert (palette.get ("bg_app") == "#1e1e21");
        assert (palette.get ("bg_selection") == "#434e90");
        assert (palette.get ("accent_primary") == "#2b72d6");
    });

    return Test.run ();
}
