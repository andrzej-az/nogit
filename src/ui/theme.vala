namespace NoGit.UI {

    public class ThemeLoadResult : GLib.Object {
        public Gtk.CssProvider provider { get; private set; }
        public Gee.ArrayList<string> errors { get; private set; }

        public ThemeLoadResult (Gtk.CssProvider provider, Gee.ArrayList<string> errors) {
            this.provider = provider;
            this.errors = errors;
        }
    }

    public class Theme : GLib.Object {
        // Must match NoGit.Core.RESOURCE_BASE (C macros cannot reference constants across layer libraries).
        public const string RESOURCE_PREFIX = "/dev/nogit/NoGit";
        public const string STYLESHEET_RESOURCE = "/dev/nogit/NoGit/styles/nogit-dark.css";
        public const string ICON_RESOURCE_PATH = "/dev/nogit/NoGit/icons/hicolor";

        public const string[] REQUIRED_ICONS = {
            "sg-pull-symbolic",
            "sg-fetch-symbolic",
            "sg-push-symbolic",
            "sg-sync-symbolic",
            "sg-stage-symbolic",
            "sg-unstage-symbolic",
            "sg-index-editor-symbolic",
            "sg-discard-symbolic",
            "sg-delete-symbolic",
            "sg-stash-symbolic",
            "sg-apply-symbolic",
            "sg-branch-symbolic",
            "sg-tag-symbolic",
            "sg-merge-symbolic",
            "sg-rebase-symbolic",
            "sg-cherry-pick-symbolic",
            "sg-revert-symbolic",
            "sg-blame-symbolic",
            "sg-investigate-symbolic",
            "sg-git-flow-symbolic",
            "sg-discover-symbolic",
            "sg-local-files-symbolic",
            "sg-history-symbolic",
            "sg-agents-symbolic",
            "sg-save-symbolic",
            "sg-repo-symbolic",
            "sg-submodule-symbolic",
            "sg-folder-symbolic",
            "sg-file-modified-symbolic",
            "sg-file-added-symbolic",
            "sg-file-removed-symbolic",
            "sg-file-untracked-symbolic",
            "sg-file-conflict-symbolic",
            "sg-ai-sparkle-symbolic",
            "sg-commit-dialog-symbolic"
        };

        private static Gee.HashMap<Gdk.Display, Gtk.CssProvider>? active_providers = null;

        /** Fonts the stylesheet is written for; the font preferences start from these. */
        public const string DEFAULT_UI_FAMILY = "Noto Sans";
        public const string DEFAULT_CODE_FAMILY = "JetBrains Mono";
        public const int DEFAULT_FONT_SIZE_PX = 15;
        private const string DEFAULT_CODE_STACK = "\"JetBrains Mono\", \"Noto Sans Mono\", monospace";

        /* Current font preferences, set by apply_fonts. Static field initializers only run once
         * the class is initialized, so null family / 0 size mean "built-in" (see the getters). */
        private static string? ui_family_pref;
        private static int ui_size_pref;
        private static string? code_family_pref;
        private static int code_size_pref;
        private static double code_spacing_pref;

        private static string ui_family { get { return ui_family_pref ?? ""; } }
        private static int ui_size { get { return ui_size_pref > 0 ? ui_size_pref : DEFAULT_FONT_SIZE_PX; } }
        private static string code_family { get { return code_family_pref ?? ""; } }
        private static int code_size { get { return code_size_pref > 0 ? code_size_pref : DEFAULT_FONT_SIZE_PX; } }
        private static double code_spacing { get { return code_spacing_pref > 0.0 ? code_spacing_pref : 1.0; } }
        private static Gee.HashMap<Gdk.Display, Gtk.CssProvider>? code_providers = null;
        private static GLib.WeakRef font_settings_ref;

        [CCode (cheader_filename = "nogit-resources.h", cname = "nogit_get_resource")]
        private static extern unowned GLib.Resource? nogit_get_resource ();

        public static void ensure_resources () {
            nogit_get_resource ();
        }

        [CCode (cheader_filename = "gtk/gtk.h", cname = "gtk_style_context_add_provider_for_display")]
        private static extern void gtk_add_provider_for_display (
            Gdk.Display display,
            Gtk.StyleProvider provider,
            uint priority
        );

        [CCode (cheader_filename = "gtk/gtk.h", cname = "gtk_style_context_remove_provider_for_display")]
        private static extern void gtk_remove_provider_for_display (
            Gdk.Display display,
            Gtk.StyleProvider provider
        );

        private static Gdk.Display resolve_display (Gdk.Display? display) throws GLib.Error {
            if (!Gtk.is_initialized ()) {
                Gtk.init ();
            }
            var resolved = display != null ? display : Gdk.Display.get_default ();
            if (resolved == null) {
                throw new GLib.IOError.FAILED ("No default Gdk.Display available for GTK 4");
            }
            return resolved;
        }

        private static void prefer_dark_color_scheme (Gdk.Display display) {
            var settings = Gtk.Settings.get_for_display (display);
            if (settings == null) {
                return;
            }
            unowned var obj_class = settings.get_class ();
            var pspec = obj_class.find_property ("gtk-interface-color-scheme");
            if (pspec != null && pspec.value_type.is_enum ()) {
                var enum_class = (GLib.EnumClass) pspec.value_type.class_ref ();
                unowned GLib.EnumValue? dark_val = enum_class.get_value_by_nick ("dark");
                if (dark_val != null) {
                    var val = GLib.Value (pspec.value_type);
                    val.set_enum (dark_val.value);
                    settings.set_property ("gtk-interface-color-scheme", val);
                    return;
                }
            }
            if (obj_class.find_property ("gtk-application-prefer-dark-theme") != null) {
                settings.set_property ("gtk-application-prefer-dark-theme", true);
            }
        }

        /**
         * Registers resources, the dark stylesheet and the icon theme once per display.
         * Called from Application.startup and (for windows built without an application, e.g.
         * tests and --render-all) by the navigator; repeated calls are no-ops.
         */
        public static void ensure_applied (Gdk.Display? display = null) throws GLib.Error {
            var resolved = resolve_display (display);
            if (active_providers != null && active_providers.has_key (resolved)) {
                return;
            }
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            int64 t0 = profiler.is_enabled () ? GLib.get_monotonic_time () : 0;
            apply_dark_theme (resolved);
            apply_code_font (resolved);
            register_icon_theme (resolved);
            if (t0 != 0) {
                profiler.add_phase_us ("theme", GLib.get_monotonic_time () - t0);
            }
        }

        public static ThemeLoadResult apply_dark_theme (Gdk.Display? display = null) throws GLib.Error {
            ensure_resources ();
            var bytes = GLib.resources_lookup_data (
                STYLESHEET_RESOURCE,
                GLib.ResourceLookupFlags.NONE
            );

            var resolved_display = resolve_display (display);
            prefer_dark_color_scheme (resolved_display);

            var provider = new Gtk.CssProvider ();
            var errors = new Gee.ArrayList<string> ();

            provider.parsing_error.connect ((section, err) => {
                errors.add ("%s: %s".printf (section.to_string (), err.message));
            });

            if (ui_font_customized ()) {
                unowned uint8[] data = bytes.get_data ();
                var css = new GLib.StringBuilder.sized (data.length + 1);
                css.append_len ((string) data, data.length);
                provider.load_from_string (scale_stylesheet (css.str));
            } else {
                provider.load_from_bytes (bytes);
            }

            if (active_providers == null) {
                active_providers = new Gee.HashMap<Gdk.Display, Gtk.CssProvider> ();
            }

            if (active_providers.has_key (resolved_display)) {
                var previous = active_providers.get (resolved_display);
                if (previous != null) {
                    gtk_remove_provider_for_display (resolved_display, previous);
                }
            }

            gtk_add_provider_for_display (
                resolved_display,
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
            active_providers.set (resolved_display, provider);

            return new ThemeLoadResult (provider, errors);
        }

        /**
         * The family the built-in interface (or code) font resolves to on this system: the
         * stylesheet's first installed family, or the generic fallback when none is installed.
         */
        public static string builtin_family (bool code) {
            string[] candidates = code
                ? new string[] { DEFAULT_CODE_FAMILY, "Noto Sans Mono", "DejaVu Sans Mono" }
                : new string[] { DEFAULT_UI_FAMILY };
            var installed = new Gee.HashSet<string> ();
            Pango.FontFamily[] families;
            Pango.CairoFontMap.get_default ().list_families (out families);
            foreach (var f in families) {
                installed.add (f.get_name ().down ());
            }
            foreach (unowned string c in candidates) {
                if (installed.contains (c.down ())) {
                    return c;
                }
            }
            return code ? "Monospace" : "Sans";
        }

        private static bool ui_font_customized () {
            return ui_family != "" || ui_size != DEFAULT_FONT_SIZE_PX;
        }

        private static bool code_font_customized () {
            return code_family != "" || code_size != DEFAULT_FONT_SIZE_PX;
        }

        private static bool code_spacing_customized () {
            return GLib.Math.fabs (code_spacing - 1.0) > 0.001;
        }

        /*
         * Code line height in pixels: the code font's normal line height (as Pango lays it out
         * when no line-height is set) times the spacing, so 1.0 matches the built-in look.
         */
        private static double code_line_height_px () {
            var desc = new Pango.FontDescription ();
            desc.set_family (code_family != "" ? code_family : builtin_family (true));
            desc.set_absolute_size (code_size * Pango.SCALE);
            var ctx = Pango.CairoFontMap.get_default ().create_context ();
            var metrics = ctx.get_metrics (desc, null);
            int h = metrics.get_height ();
            if (h <= 0) {
                h = metrics.get_ascent () + metrics.get_descent ();
            }
            double normal = h > 0 ? (double) h / Pango.SCALE : code_size * 1.2;
            return GLib.Math.round (normal * code_spacing);
        }

        private static string css_family (string family) {
            return "\"%s\"".printf (family.replace ("\\", "").replace ("\"", ""));
        }

        private static string px (double v) {
            double r = GLib.Math.round (v * 100.0) / 100.0;
            if (r == GLib.Math.floor (r)) {
                return "%dpx".printf ((int) r);
            }
            char[] buf = new char[double.DTOSTR_BUF_SIZE];
            return r.format (buf, "%.2f") + "px";
        }

        /**
         * The stylesheet with the interface font: its UI family swapped and every pixel font size
         * scaled by size / 15. Code views get their own font from apply_code_font.
         */
        public static string scale_stylesheet (string css) {
            string text = css;
            if (ui_family != "") {
                text = text.replace ("\"Noto Sans\", sans-serif", css_family (ui_family) + ", sans-serif");
            }
            double factor = (double) ui_size / DEFAULT_FONT_SIZE_PX;
            if (factor == 1.0) {
                return text;
            }
            try {
                var re = new GLib.Regex ("font-size:\\s*([0-9]+(?:\\.[0-9]+)?)px");
                return re.replace_eval (text, -1, 0, 0, (mi, result) => {
                    double v = double.parse (mi.fetch (1));
                    result.append ("font-size: " + px (v * factor));
                    return false;
                });
            } catch (GLib.RegexError e) {
                warning ("Could not scale stylesheet fonts: %s", e.message);
                return text;
            }
        }

        /**
         * CSS for code views at a priority above the stylesheet, or null when nothing differs
         * from the stylesheet. Code views keep the code size even when the interface size changes;
         * other monospace text (plain monospace text views, short ids) follows a chosen code family.
         */
        public static string? code_font_css () {
            if (!ui_font_customized () && !code_font_customized () && !code_spacing_customized ()) {
                return null;
            }
            string stack = code_family != "" ? css_family (code_family) + ", monospace" : DEFAULT_CODE_STACK;
            var sb = new GLib.StringBuilder ();
            sb.append_printf (".sg-code-view, .sg-code-view text { font-family: %s; font-size: %s; }\n",
                stack, px (code_size));
            sb.append_printf (".sg-gutter { font-family: %s; font-size: %s; }\n",
                stack, px (code_size * 14.0 / DEFAULT_FONT_SIZE_PX));
            if (code_font_customized ()) {
                sb.append_printf ("textview.monospace, textview.monospace text { font-family: %s; font-size: %s; }\n",
                    stack, px (code_size));
                sb.append_printf (".monospace, .sg-mono, .sg-monospace { font-family: %s; }\n", stack);
            }
            if (code_spacing_customized ()) {
                sb.append_printf (".sg-code-view, .sg-code-view text, textview.monospace, textview.monospace text { line-height: %s; }\n",
                    px (code_line_height_px ()));
            }
            return sb.str;
        }

        private static void apply_code_font (Gdk.Display display) {
            if (code_providers == null) {
                code_providers = new Gee.HashMap<Gdk.Display, Gtk.CssProvider> ();
            }
            var previous = code_providers.get (display);
            if (previous != null) {
                gtk_remove_provider_for_display (display, previous);
                code_providers.unset (display);
            }
            string? css = code_font_css ();
            if (css == null) {
                return;
            }
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (css);
            gtk_add_provider_for_display (display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
            code_providers.set (display, provider);
        }

        /**
         * Sets the interface and code fonts ("" family = built-in) and restyles every display the
         * theme is on; canvases (graph, journal, ribbons) are redrawn with the new fonts.
         */
        public static void apply_fonts (string interface_family, int interface_size,
                                        string code_font_family, int code_font_size,
                                        double code_line_spacing = 1.0) {
            string uf = interface_family.strip ();
            string cf = code_font_family.strip ();
            if (uf == ui_family && interface_size == ui_size && cf == code_family && code_font_size == code_size
                && GLib.Math.fabs (code_line_spacing - code_spacing) < 0.001) {
                return;
            }
            code_spacing_pref = code_line_spacing;
            ui_family_pref = uf;
            ui_size_pref = interface_size;
            code_family_pref = cf;
            code_size_pref = code_font_size;
            Renderers.set_fonts (uf != "" ? uf : DEFAULT_UI_FAMILY,
                (double) ui_size / DEFAULT_FONT_SIZE_PX,
                cf != "" ? cf : DEFAULT_CODE_FAMILY);
            if (active_providers == null) {
                return;
            }
            foreach (var display in active_providers.keys.to_array ()) {
                try {
                    apply_dark_theme (display);
                } catch (GLib.Error e) {
                    warning ("Theme reload failed: %s", e.message);
                }
                apply_code_font (display);
            }
            for (uint i = 0; i < Gtk.Window.get_toplevels ().get_n_items (); i++) {
                var w = Gtk.Window.get_toplevels ().get_item (i) as Gtk.Widget;
                if (w != null) {
                    queue_draw_tree (w);
                }
            }
        }

        private static void queue_draw_tree (Gtk.Widget w) {
            w.queue_draw ();
            for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
                queue_draw_tree (c);
            }
        }

        /** Applies the font preferences now and again whenever they change. */
        public static void bind_fonts (NoGit.Services.SettingsService settings) {
            font_settings_ref.set (settings);
            apply_fonts_from (settings);
            settings.changed.connect (on_font_setting_changed);
        }

        private static uint font_idle_id;

        /* OK in Preferences writes all four keys: restyle once, after the last of them. */
        private static void on_font_setting_changed (string key) {
            if (!key.has_suffix ("-font-family") && !key.has_suffix ("-font-size") && key != "code-line-spacing") {
                return;
            }
            if (font_idle_id != 0) {
                return;
            }
            font_idle_id = GLib.Idle.add (() => {
                font_idle_id = 0;
                var s = font_settings_ref.get () as NoGit.Services.SettingsService;
                if (s != null) {
                    apply_fonts_from (s);
                }
                return GLib.Source.REMOVE;
            });
        }

        private static void apply_fonts_from (NoGit.Services.SettingsService s) {
            apply_fonts (s.interface_font_family, s.interface_font_size, s.code_font_family, s.code_font_size,
                s.code_line_spacing);
        }

        public static Gtk.IconTheme register_icon_theme (Gdk.Display? display = null) {
            ensure_resources ();
            if (!Gtk.is_initialized ()) {
                Gtk.init ();
            }
            var resolved_display = display != null ? display : Gdk.Display.get_default ();
            if (resolved_display == null) {
                GLib.error ("No default Gdk.Display available for GTK 4");
            }

            var icon_theme = Gtk.IconTheme.get_for_display (resolved_display);
            var existing = icon_theme.get_resource_path ();
            bool already_added = false;
            if (existing != null) {
                foreach (unowned string path in existing) {
                    if (path == ICON_RESOURCE_PATH) {
                        already_added = true;
                        break;
                    }
                }
            }
            if (!already_added) {
                icon_theme.add_resource_path (ICON_RESOURCE_PATH);
            }
            return icon_theme;
        }

        public static Gee.HashMap<string, string> load_palette () {
            ensure_resources ();
            var palette = new Gee.HashMap<string, string> ();
            palette.set ("bg_app", "#1e1e21");
            palette.set ("bg_recessed", "#17171a");
            palette.set ("bg_toolbar", "#27272b");
            palette.set ("bg_titlebar", "#2e2e33");
            palette.set ("bg_row_alt", "#212124");
            palette.set ("bg_selection", "#434e90");
            palette.set ("border_subtle", "#353535");
            palette.set ("border_control", "#515259");
            palette.set ("text_primary", "#e0e0e0");
            palette.set ("text_secondary", "#cfcfcf");
            palette.set ("text_muted", "#a0a0a0");
            palette.set ("accent_primary", "#2b72d6");
            palette.set ("ref_head", "#b95835");
            palette.set ("ref_local", "#3b4b6b");
            palette.set ("ref_remote", "#2b2b30");
            palette.set ("ref_tag", "#3a382c");
            palette.set ("status_ahead", "#e07b39");
            palette.set ("status_incoming", "#4ea854");
            palette.set ("status_conflict", "#d94a38");
            palette.set ("diff_added_bg", "#364736");
            palette.set ("diff_added_inline", "#006600");
            palette.set ("diff_modified_bg", "#3a3428");
            palette.set ("diff_modified_inline", "#805500");
            palette.set ("diff_conflict_bg", "#80200d");
            palette.set ("graph_common", "#7a7a82");
            // Worktree colors (WorktreeColors.PALETTE)
            palette.set ("wt_blue", "#5b9cf0");
            palette.set ("wt_teal", "#3fb8a8");
            palette.set ("wt_orange", "#e07b39");
            palette.set ("wt_purple", "#a07be0");
            palette.set ("wt_yellow", "#d9b44a");
            palette.set ("wt_pink", "#e06fa8");
            palette.set ("wt_green", "#4ea854");
            palette.set ("wt_red", "#d94a38");

            try {
                var stream = GLib.resources_open_stream (
                    STYLESHEET_RESOURCE,
                    GLib.ResourceLookupFlags.NONE
                );
                var dis = new GLib.DataInputStream (stream);
                var re = new GLib.Regex (
                    "@define-color\\s+sg_([a-z0-9_]+)\\s+(#[0-9a-fA-F]{6})\\s*;"
                );
                string? line;
                while ((line = dis.read_line (null)) != null) {
                    GLib.MatchInfo match_info;
                    if (re.match (line, 0, out match_info)) {
                        string key = match_info.fetch (1);
                        string hex_value = match_info.fetch (2).ascii_down ();
                        palette.set (key, hex_value);
                    }
                }
            } catch (GLib.Error e) {
                // Keep default fallback palette
            }

            return palette;
        }
    }
}
