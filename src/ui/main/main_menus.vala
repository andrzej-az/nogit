namespace NoGit.UI {

    /**
     * Loads and attaches the unified main-window menubar, toolbar dropdowns, and shared
     * context menus, populating the Window switcher section per window type.
     */
    internal class MainMenus : GLib.Object {

        private struct ToolbarMenuBinding {
            public string widget_id;
            public string menu_id;
        }

        private const ToolbarMenuBinding[] TOOLBAR_BINDINGS = {
            { "log_pull_btn", "pull_menu" },
            { "log_sync_btn", "sync_menu" },
            { "log_push_btn", "push_menu" },
            { "log_stash_btn", "stash_menu" },
            { "log_apply_btn", "apply_menu" },
            { "log_gitflow_btn", "gitflow_menu" },
            { "wt_pull_btn", "pull_menu" },
            { "wt_sync_btn", "sync_menu" },
            { "wt_push_btn", "push_menu" },
            { "wt_stash_btn", "stash_menu" },
            { "wt_apply_btn", "apply_menu" },
            { "wt_log_btn", "wt_log_menu" },
            { "wt_gitflow_btn", "gitflow_menu" },
            { "std_history_pull_btn", "pull_menu" },
            { "std_local_pull_btn", "pull_menu" },
            { "chrome_pull_btn", "pull_menu" },
            { "chrome_sync_btn", "sync_menu" },
            { "chrome_push_btn", "push_menu" },
            { "chrome_stash_btn", "stash_menu" },
            { "chrome_apply_btn", "apply_menu" },
            { "chrome_log_btn", "wt_log_menu" },
            { "chrome_gitflow_btn", "gitflow_menu" }
        };

        /** Ensures unified menu resources are loaded into `builder`. */
        public static void ensure_loaded (Gtk.Builder builder) {
            if (builder.get_object ("main_menu_model") != null) {
                return;
            }
            string[] resources = {
                Theme.RESOURCE_PREFIX + "/ui/main_menu.ui",
                Theme.RESOURCE_PREFIX + "/ui/menus/toolbar_menus.ui",
                Theme.RESOURCE_PREFIX + "/ui/menus/files_context.ui"
            };
            foreach (unowned string res in resources) {
                try {
                    builder.add_from_resource (res);
                } catch (GLib.Error e) {
                    warning ("Failed to load menu resource '%s': %s", res, e.message);
                }
            }
        }

        /** Attaches menubar, toolbar dropdown models, and Window submenu entries for `window_kind`. */
        public static void install (Gtk.Builder builder, string menubar_id, string window_kind) {
            ensure_loaded (builder);
            var main_model = builder.get_object ("main_menu_model") as GLib.MenuModel;
            var menubar = builder.get_object (menubar_id) as Gtk.PopoverMenuBar;
            if (menubar != null && main_model != null) {
                menubar.set_menu_model (main_model);
            }
            populate_window_section (builder.get_object ("window_switch_section") as GLib.Menu, window_kind);
            foreach (var binding in TOOLBAR_BINDINGS) {
                var btn = builder.get_object (binding.widget_id) as Gtk.MenuButton;
                if (btn != null) {
                    var model = builder.get_object (binding.menu_id) as GLib.MenuModel;
                    if (model != null) {
                        btn.set_menu_model (model);
                    }
                }
            }
        }

        /** Populates `Window -> <other windows>` for "log", "wt", or "standard". */
        public static void populate_window_section (GLib.Menu? section, string window_kind) {
            if (section == null) {
                return;
            }
            section.remove_all ();
            switch (window_kind) {
                case "log":
                    section.append (_("Standard Window"), "app.open_standard");
                    section.append (_("Working Tree Window"), "app.open_wt");
                    break;
                case "wt":
                    section.append (_("Standard Window"), "app.open_standard");
                    section.append (_("Log Window"), "app.open_log");
                    break;
                default:
                    section.append (_("Log Window"), "app.open_log");
                    section.append (_("Working Tree Window"), "app.open_wt");
                    break;
            }
        }
    }
}
