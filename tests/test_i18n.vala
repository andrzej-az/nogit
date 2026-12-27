using NoGit.App;
using NoGit.Core;
using NoGit.UI;

namespace NoGitTests {

    private static void setup_pseudo_locale () {
        GLib.Environment.set_variable ("LANGUAGE", "en@pseudo", true);
        GLib.Environment.unset_variable ("LC_ALL");
        GLib.Environment.set_variable ("LC_MESSAGES", "en_US.UTF-8", true);
        string? locale_dir = GLib.Environment.get_variable ("NOGIT_LOCALE_DIR");
        assert (locale_dir != null && locale_dir != "");
        Intl.setlocale (LocaleCategory.MESSAGES, "");
        Intl.bindtextdomain (NoGit.Core.GETTEXT_DOMAIN, locale_dir);
        Intl.bind_textdomain_codeset (NoGit.Core.GETTEXT_DOMAIN, "UTF-8");
        Intl.textdomain (NoGit.Core.GETTEXT_DOMAIN);
    }

    private static void test_gettext_and_ngettext () {
        setup_pseudo_locale ();

        string single = ngettext ("%d commit shown", "%d commits shown", 1).printf (1);
        string plural = ngettext ("%d commit shown", "%d commits shown", 3).printf (3);
        assert (single.has_prefix ("⟦"));
        assert (plural.has_prefix ("⟦"));
        assert (single != plural);
        assert (single.contains ("1"));
        assert (plural.contains ("3"));

        string ui_str = _("Empty commit graph");
        assert (ui_str.has_prefix ("⟦") && ui_str.has_suffix ("⟧"));
    }

    private static bool subtree_contains_pseudo (Gtk.Widget w) {
        if (w is Gtk.Label) {
            string? t = ((Gtk.Label) w).get_text ();
            if (t != null && t.contains ("⟦")) {
                return true;
            }
        }
        Gtk.Widget? c = w.get_first_child ();
        while (c != null) {
            if (subtree_contains_pseudo (c)) {
                return true;
            }
            c = c.get_next_sibling ();
        }
        return false;
    }

    private static void collect_unwrapped_strings (Gtk.Widget w, string screen_id, Gee.HashSet<string> out_set) {
        string? raw = null;
        if (w is Gtk.Window) {
            raw = ((Gtk.Window) w).get_title ();
            check_i18n_string (raw, screen_id, "window-title", out_set);
        }
        if (w is Gtk.Label) {
            raw = ((Gtk.Label) w).get_text ();
            check_i18n_string (raw, screen_id, "label", out_set);
        } else if (w is Gtk.Button) {
            raw = ((Gtk.Button) w).get_label ();
            check_i18n_string (raw, screen_id, "button", out_set);
        } else if (w is Gtk.CheckButton) {
            raw = ((Gtk.CheckButton) w).get_label ();
            check_i18n_string (raw, screen_id, "check", out_set);
        } else if (w is Gtk.Expander) {
            raw = ((Gtk.Expander) w).get_label ();
            check_i18n_string (raw, screen_id, "expander", out_set);
        } else if (w is Gtk.Entry) {
            raw = ((Gtk.Entry) w).get_placeholder_text ();
            check_i18n_string (raw, screen_id, "placeholder", out_set);
        } else if (w is Gtk.SearchEntry) {
            raw = ((Gtk.SearchEntry) w).get_placeholder_text ();
            check_i18n_string (raw, screen_id, "search-placeholder", out_set);
        }
        string? tip = w.get_tooltip_text ();
        check_i18n_string (tip, screen_id, "tooltip", out_set);

        Gtk.Widget? c = w.get_first_child ();
        while (c != null) {
            collect_unwrapped_strings (c, screen_id, out_set);
            c = c.get_next_sibling ();
        }
    }

    private static bool has_alpha (string s) {
        for (int i = 0; i < s.length; i++) {
            unichar ch = s[i];
            if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')) {
                return true;
            }
        }
        return false;
    }

    /*
     * Data that is allowed to stay untranslated in the pseudo-locale walk, built from the sources
     * so it can't drift: every string literal in the sample data / demo services, and every
     * .ui property or item that is deliberately not marked translatable (mockup sample data).
     */
    private static Gee.HashSet<string>? data_strings = null;
    private static string? sample_sources = null;
    private static string? sample_plain = null;

    /** Markdown-rendered sample text loses `code`, **bold** and bullet markers; compare without them. */
    private static string plain (string s) {
        return s.replace ("`", "").replace ("**", "").replace ("\\n", "\n").replace ("•", "").strip ();
    }

    private static void load_data_allowlist () {
        if (data_strings != null) {
            return;
        }
        data_strings = new Gee.HashSet<string> ();
        string? root = GLib.Environment.get_variable ("NOGIT_SOURCE_ROOT");
        assert (root != null && root != "");
        try {
            var sb = new GLib.StringBuilder ();
            foreach (string rel in new string[] { "src/fixtures/sample_data.vala", "src/app/demo_services.vala" }) {
                string txt;
                GLib.FileUtils.get_contents (GLib.Path.build_filename (root, rel), out txt);
                sb.append (txt);
            }
            sample_sources = sb.str;
            sample_plain = plain (sb.str);
            var lit = new GLib.Regex ("\"((?:\\\\.|[^\"\\\\])*)\"");
            GLib.MatchInfo mi;
            if (lit.match (sample_sources, 0, out mi)) {
                do {
                    data_strings.add (mi.fetch (1));
                } while (mi.next ());
            }
            var ui_prop = new GLib.Regex ("<(property|item)\\b([^>]*)>([^<]*)</\\1>");
            var dir = GLib.Dir.open (GLib.Path.build_filename (root, "ui"));
            string? name;
            while ((name = dir.read_name ()) != null) {
                if (!name.has_suffix (".ui")) {
                    continue;
                }
                string ui;
                GLib.FileUtils.get_contents (GLib.Path.build_filename (root, "ui", name), out ui);
                if (ui_prop.match (ui, 0, out mi)) {
                    do {
                        if (!("translatable=\"yes\"" in mi.fetch (2))) {
                            data_strings.add (unescape_xml (mi.fetch (3)).strip ());
                        }
                    } while (mi.next ());
                }
            }
        } catch (GLib.Error e) {
            error ("i18n allowlist: %s", e.message);
        }
    }

    private static string unescape_xml (string s) {
        return s.replace ("&lt;", "<").replace ("&gt;", ">").replace ("&quot;", "\"").replace ("&apos;", "'").replace ("&amp;", "&");
    }

    /** One token of a composed label: sample data, an identifier/ref/path, a number, or a product name. */
    private static bool is_data_token (string t) {
        if (t == "" || !has_alpha (t)) {
            return true;
        }
        if (t in new string[] { "NoGit", "Git", "GTK", "Claude", "Claude Code", "Codex" }) {
            return true;
        }
        if (data_strings.contains (t) || (t.length > 3 && (t in sample_sources || plain (t) in sample_plain))) {
            return true;
        }
        foreach (string d in data_strings) {
            if (t.length > 3 && t in d) {
                return true;
            }
        }
        // lowercase identifiers, refs, paths, file names, settings keys, git config keys
        return GLib.Regex.match_simple ("^[a-z0-9_./@{}~^#-]+(\\.[A-Za-z]+)?:?$", t)
            || GLib.Regex.match_simple ("^[A-Za-z0-9_.-]+\\.[a-z]{1,5}$", t);
    }

    private static Gee.HashSet<string>? font_families = null;

    /* Font family names (shown by the font pickers in Preferences) are system data. */
    private static bool is_font_family (string s) {
        if (font_families == null) {
            font_families = new Gee.HashSet<string> ();
            font_families.add ("Sans");
            font_families.add ("Monospace");
            Pango.FontFamily[] families;
            Pango.CairoFontMap.get_default ().list_families (out families);
            foreach (var f in families) {
                font_families.add (f.get_name ());
            }
        }
        return s in font_families;
    }

    private static bool is_allowed_untranslated (string s) {
        if (s == "" || s.contains ("⟦") || !has_alpha (s)) {
            return true;
        }
        if (is_font_family (s)) {
            return true;
        }
        // GTK's own strings (gtk40 domain) and accelerator labels GTK renders from accels.
        if (s in new string[] { "Clear Entry", "Search…", "(None)" }) {
            return true;
        }
        if (GLib.Regex.match_simple (
            "^((Shift|Ctrl|Alt|Super|Meta)\\+)*([A-Z0-9]|F[0-9]+|Up|Down|Left|Right|Home|End|Page_?Up|Page_?Down|Return|Enter|Escape|Space|Tab|Delete|Backspace|Insert|Menu|[?,.=+-])$", s)) {
            return true;
        }
        if (s.has_prefix ("http://") || s.has_prefix ("https://") || s.has_prefix ("/") || s.has_prefix ("~")) {
            return true;
        }
        load_data_allowlist ();
        if (is_data_token (s)) {
            return true;
        }
        if ("\n" in s) {
            // Multi-line rendered text (agent transcript sample): every line must be data.
            foreach (string line in s.split ("\n")) {
                string l = line.strip ();
                while (l.has_prefix ("#")) {
                    l = l.substring (1).strip ();
                }
                if (l != "" && !is_allowed_untranslated (l)) {
                    return false;
                }
            }
            return true;
        }
        // Composed labels such as "Codex · agent/codex-2284 · gpt-6.1-sol", "origin (5)",
        // "(11df8768: poky)", "21d0c4a7 — Add shortcut overlay tooltips", "▶ 2284-keyboard" (the
        // checked-out branch's marker): every part must itself be data.
        foreach (string part in GLib.Regex.split_simple (":\\s+|\\s+[·—]\\s+|[()]|^#+\\s+|^▶\\s+", s)) {
            if (!is_data_token (part.strip ())) {
                return false;
            }
        }
        return true;
    }

    private static void check_i18n_string (string? text, string screen_id, string kind, Gee.HashSet<string> out_set) {
        if (text == null) {
            return;
        }
        string t = text.strip ();
        if (is_allowed_untranslated (t)) {
            return;
        }
        out_set.add ("%s [%s]: %s".printf (screen_id, kind, t));
    }

    private static void test_builder_pseudo_translation_and_screens () {
        setup_pseudo_locale ();
        Theme.ensure_resources ();
        try {
            Theme.ensure_applied ();
        } catch (GLib.Error e) {
            error (e.message);
        }

        try {
            var win = Navigator.build_window ("welcome_wizard");
            assert (win != null);
            string? title = win.get_title ();
            assert (title != null && title.contains ("⟦"));
            assert (subtree_contains_pseudo (win));
            win.close ();
            win.destroy ();

            // Ensure all 27 screens render cleanly with pseudo-locale active and no unwrapped strings.
            var unwrapped = new Gee.HashSet<string> ();
            foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
                var w = Navigator.build_window (sid);
                assert (w != null);
                collect_unwrapped_strings (w, sid, unwrapped);
                w.close ();
                w.destroy ();
            }
            if (unwrapped.size > 0) {
                foreach (string u in unwrapped) {
                    GLib.Test.message ("UNWRAPPED_I18N: %s", u);
                }
                error ("%d user-visible strings are not marked for translation (see UNWRAPPED_I18N lines); "
                       + "wrap them in _() / ngettext () or, if they are sample data, keep them untranslatable in the .ui file",
                       unwrapped.size);
            }
        } catch (GLib.Error e) {
            error (e.message);
        }
    }

    /* The allowlist must not swallow real UI text (otherwise the screen walk proves nothing). */
    private static void test_allowlist_rules () {
        foreach (unowned string ui_text in new string[] { "Rebuild Index…", "Copy Details", "Object Not Found", "3 files changed" }) {
            if (is_allowed_untranslated (ui_text)) {
                error ("UI text treated as data: %s", ui_text);
            }
        }
        foreach (unowned string data in new string[] {
            "Shift+Ctrl+L", "F7", "Clear Entry", "origin (5)", "console/web/templates/propulsion.html",
            "Codex · agent/codex-2284 · gpt-6.1-sol", "init.defaultBranch:", "v4.2.0-rc2"
        }) {
            if (!is_allowed_untranslated (data)) {
                error ("data treated as UI text: %s", data);
            }
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Gtk.init ();
        Test.add_func ("/i18n/gettext_and_ngettext", test_gettext_and_ngettext);
        Test.add_func ("/i18n/allowlist_rules", test_allowlist_rules);
        Test.add_func ("/i18n/builder_pseudo_translation_and_screens", test_builder_pseudo_translation_and_screens);
        return Test.run ();
    }
}
