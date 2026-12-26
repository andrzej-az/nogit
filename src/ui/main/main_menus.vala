namespace NoGit.UI {

    /**
     * Loads and attaches the unified main-window menubar, toolbar dropdowns, and shared
     * context menus, populating the Window switcher section per window type.
     */
    internal class MainMenus : GLib.Object {

        private struct ToolbarMenuBinding {
            public string widget_id;
            public string menu_id;
            /* Run by a click beside the "▾" (null: the whole button opens the menu). */
            public string? primary_action;
        }

        private const ToolbarMenuBinding[] TOOLBAR_BINDINGS = {
            { "std_history_pull_btn", "pull_menu", "repo.pull" },
            { "std_local_pull_btn", "pull_menu", "repo.pull" },
            { "chrome_pull_btn", "pull_menu", "repo.pull" },
            { "chrome_sync_btn", "sync_menu", "repo.sync" },
            { "chrome_push_btn", "push_menu", "repo.push_confirm" },
            { "chrome_stash_btn", "stash_menu", "repo.save_stash" },
            { "chrome_apply_btn", "apply_menu", "repo.apply_stash" },
            { "chrome_log_btn", "wt_log_menu", "app.open_log" },
            { "chrome_gitflow_btn", "gitflow_menu", null }
        };

        /** Ensures unified menu resources are loaded into `builder`. */
        public static void ensure_loaded (Gtk.Builder builder) {
            if (builder.get_object ("main_menu_model") != null) {
                return;
            }
            string[] resources = {
                Theme.RESOURCE_PREFIX + "/ui/main_menu.ui",
                Theme.RESOURCE_PREFIX + "/ui/menus/toolbar_menus.ui"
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
                    // Split button: its "▾" opens the menu, the rest runs the menu's main command.
                    if (binding.primary_action != null) {
                        SplitMenuButton.convert (btn, binding.primary_action, _("More options"));
                    }
                }
            }
        }

        /** Populates `View -> Panels` from `profile.panel_order`. */
        public static void populate_panels_menu (GLib.Menu? section, DockProfile profile) {
            if (section == null) {
                return;
            }
            section.remove_all ();
            foreach (string pid in profile.panel_order) {
                section.append (
                    profile.panel_titles.get (pid),
                    "win.panel_%s".printf (pid)
                );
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
