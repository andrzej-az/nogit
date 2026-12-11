namespace NoGit.UI {

    /** Shared widget plumbing used by several views (moved from WindowLoader). */
    public class ViewHelpers : GLib.Object {

        public static void strip_simple_header (Gtk.Widget panel_box) {
            var first = panel_box.get_first_child () as Gtk.Box;
            var box = panel_box as Gtk.Box;
            if (first != null && box != null && first.has_css_class ("sg-panel-header")) {
                box.remove (first);
            }
        }

        public static void convert_to_subtoolbar (
            Gtk.Builder builder,
            string toolbar_id,
            string? title_label_id = null,
            string? new_title = null,
            bool hide_title = true,
            bool mute_title = false
        ) {
            if (title_label_id != null) {
                var title_obj = builder.get_object (title_label_id);
                var title_widget = title_obj as Gtk.Widget;
                var title_lbl = title_obj as Gtk.Label;
                if (hide_title && title_widget != null) {
                    title_widget.set_visible (false);
                } else if (title_lbl != null) {
                    if (new_title != null) {
                        title_lbl.set_text (new_title);
                    }
                    if (mute_title) {
                        title_lbl.add_css_class ("sg-muted");
                    }
                }
            }
            var tb = builder.get_object (toolbar_id) as Gtk.Widget;
            if (tb != null) {
                tb.remove_css_class ("sg-panel-header");
                tb.remove_css_class ("active");
                tb.add_css_class ("sg-toolbar");
                tb.add_css_class ("sg-dock-subtoolbar");
            }
        }

        internal static DockMountResult? mount_dock_workspace (
            Gtk.Builder builder,
            string workspace_paned_id,
            PanelMountEntry[] panel_entries,
            DockProfile profile,
            Gtk.Window? window = null,
            string? layout_path = null,
            bool install_actions = true,
            bool attach_close_flush = true,
            PanelContext? panel_ctx = null
        ) {
            var profiler = NoGit.Core.StartupProfiler.get_default ();
            int64 t0 = profiler.is_enabled () ? GLib.get_monotonic_time () : 0;
            var workspace_paned = builder.get_object (workspace_paned_id) as Gtk.Paned;
            if (workspace_paned == null) {
                return null;
            }
            var main_box = workspace_paned.get_parent () as Gtk.Box;
            if (main_box == null) {
                return null;
            }

            PanelMountEntry[] resolved;
            if (panel_entries.length > 0) {
                resolved = panel_entries;
            } else {
                resolved = new PanelMountEntry[profile.panel_order.length];
                for (int i = 0; i < profile.panel_order.length; i++) {
                    resolved[i] = new PanelMountEntry (profile.panel_order[i], "");
                }
            }

            var panel_widgets = new Gee.HashMap<string, Gtk.Widget> ();
            var specs = new Gee.ArrayList<PanelSpec> ();
            foreach (var entry in resolved) {
                var pref = profile.panel_kinds.get (entry.panel_id);
                Gtk.Widget? widget = null;
                if (pref != null && pref.kind != PanelKind.LEGACY) {
                    widget = PanelCatalog.load_widget (pref, builder, profile.id_prefix);
                } else {
                    widget = builder.get_object (entry.object_id) as Gtk.Widget;
                }
                if (widget == null) {
                    return null;
                }
                string title = profile.panel_titles.get (entry.panel_id);
                panel_widgets.set (entry.panel_id, widget);
                specs.add (new PanelSpec (entry.panel_id, title, widget));
            }

            foreach (var spec in specs) {
                var parent = spec.widget.get_parent ();
                var notebook = (parent != null) ? (parent.get_parent () as Gtk.Notebook) : null;
                if (notebook != null) {
                    int page_num = notebook.page_num (spec.widget);
                    if (page_num >= 0) {
                        notebook.remove_page (page_num);
                    }
                }
                Docking.detach_widget (spec.widget);
                spec.widget.set_size_request (-1, -1);
                spec.widget.set_hexpand (true);
                spec.widget.set_vexpand (true);
            }

            var prev_sibling = workspace_paned.get_prev_sibling ();
            main_box.remove (workspace_paned);

            var workspace = new DockWorkspace (specs, layout_path, profile);
            main_box.insert_child_after (workspace, prev_sibling);

            if (install_actions && window is Gtk.ApplicationWindow) {
                workspace.install_window_actions ((Gtk.ApplicationWindow) window);
            }
            if (attach_close_flush && window != null) {
                workspace.connect_close_flush (window);
                View.set_workspace_for (window, workspace);
            }
            if (panel_ctx != null) {
                panel_ctx.workspace = workspace;
                foreach (var entry in resolved) {
                    var pref = profile.panel_kinds.get (entry.panel_id);
                    if (pref != null && pref.kind != PanelKind.LEGACY) {
                        PanelCatalog.bind (pref, panel_ctx);
                    }
                }
            }
            if (t0 != 0) {
                profiler.add_phase_us ("docking", GLib.get_monotonic_time () - t0);
            }
            return new DockMountResult (workspace, panel_widgets);
        }

        internal static DockWorkspace? mount_empty_workspace (
            Gtk.Builder builder,
            string workspace_paned_id,
            DockProfile profile,
            Gtk.Window? window,
            string message,
            bool set_as_active = true
        ) {
            var workspace_paned = builder.get_object (workspace_paned_id) as Gtk.Paned;
            if (workspace_paned == null) {
                return null;
            }
            var main_box = workspace_paned.get_parent () as Gtk.Box;
            if (main_box == null) {
                return null;
            }
            var prev_sibling = workspace_paned.get_prev_sibling ();
            main_box.remove (workspace_paned);

            var workspace = new DockWorkspace (new Gee.ArrayList<PanelSpec> (), null, profile);
            workspace.set_empty_message (message, false);
            main_box.insert_child_after (workspace, prev_sibling);
            if (set_as_active && window != null) {
                View.set_workspace_for (window, workspace);
            }
            return workspace;
        }

        public static void activate_mode_workspace (
            Gtk.Window window,
            Gee.Map<string, DockWorkspace> mode_workspaces,
            GLib.Menu? panels_menu_sec,
            string page_name
        ) {
            if (!mode_workspaces.has_key (page_name)) {
                return;
            }
            var ws = mode_workspaces.get (page_name);
            var active_ws = View.workspace_of (window);
            var app_win = window as Gtk.ApplicationWindow;
            if (active_ws != null && active_ws != ws && app_win != null) {
                active_ws.uninstall_window_actions (app_win);
            }
            if (app_win != null && active_ws != ws) {
                ws.install_window_actions (app_win);
            }
            View.set_workspace_for (window, ws);
            if (panels_menu_sec != null) {
                panels_menu_sec.remove_all ();
                foreach (string pid in ws.profile.panel_order) {
                    panels_menu_sec.append (
                        ws.profile.panel_titles.get (pid),
                        "win.panel_%s".printf (pid)
                    );
                }
            }
        }

        public static void wire_close_button (Gtk.Builder builder, string button_id, Gtk.Window window) {
            var btn = builder.get_object (button_id) as Gtk.Button;
            if (btn != null) {
                var win_ref = new WeakWindowRef (window);
                btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    if (w != null) {
                        w.close ();
                    }
                });
            }
        }
    }
}
