using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Installs the `win.configure_toolbar` action and attaches the "Configure Toolbar…"
     * right-click context menu to each toolbar box.
     */
    public class ToolbarActions : GLib.Object {

        public static void install (
            Gtk.Window window,
            Gee.Map<string, Gtk.Box> boxes_by_key,
            SettingsService settings
        ) {
            var win_ref = new WeakWindowRef (window);
            var settings_ref = new WeakObjectRef (settings);
            ActionRegistry.add_to_map (
                (GLib.ActionMap) window,
                "configure_toolbar",
                GLib.VariantType.STRING,
                (param) => {
                    var w = win_ref.get_window ();
                    var s = settings_ref.get_obj () as SettingsService;
                    if (w == null || s == null || param == null) {
                        return;
                    }
                    string key = param.get_string ();
                    ConfigureToolbarView.present (w, s, key, ToolbarDefaults.for_key (key));
                }
            );

            foreach (var entry in boxes_by_key.entries) {
                var menu = new GLib.Menu ();
                menu.append (_("Configure Toolbar…"), "win.configure_toolbar('%s')".printf (entry.key));
                entry.value.set_data ("nogit-toolbar-menu", menu);
                ContextMenu.attach_with_hook (entry.value, menu);
            }
        }
    }
}
