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

            provider.load_from_bytes (bytes);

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
