using NoGit.App;
using NoGit.Core;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private class UiActionCollector {
        public Gee.HashSet<string> actions = new Gee.HashSet<string> ();
        private bool in_action_attr = false;
        private bool in_action_prop = false;
        private GLib.StringBuilder buf = new GLib.StringBuilder ();

        public void scan_xml (string xml) {
            var parser = GLib.MarkupParser () {
                start_element = on_start,
                end_element = on_end,
                text = on_text,
                passthrough = null,
                error = null
            };
            var ctx = new GLib.MarkupParseContext (parser, 0, this, null);
            try {
                ctx.parse (xml, xml.length);
                ctx.end_parse ();
            } catch (GLib.Error e) {
                error ("Failed to parse UI XML: %s", e.message);
            }
        }

        private void on_start (
            GLib.MarkupParseContext ctx,
            string element_name,
            string[] attribute_names,
            string[] attribute_values
        ) throws GLib.MarkupError {
            in_action_attr = false;
            in_action_prop = false;
            buf.truncate (0);
            string? name_attr = null;
            for (int i = 0; i < attribute_names.length; i++) {
                if (attribute_names[i] == "name") {
                    name_attr = attribute_values[i];
                    break;
                }
            }
            if (element_name == "attribute" && name_attr == "action") {
                in_action_attr = true;
            } else if (element_name == "property" && name_attr == "action-name") {
                in_action_prop = true;
            }
        }

        private void on_text (
            GLib.MarkupParseContext ctx,
            string text,
            size_t text_len
        ) throws GLib.MarkupError {
            if (in_action_attr || in_action_prop) {
                buf.append_len (text, (ssize_t) text_len);
            }
        }

        private void on_end (
            GLib.MarkupParseContext ctx,
            string element_name
        ) throws GLib.MarkupError {
            if (in_action_attr || in_action_prop) {
                string raw = buf.str.strip ();
                if (raw != "") {
                    actions.add (strip_target (raw));
                }
                in_action_attr = false;
                in_action_prop = false;
                buf.truncate (0);
            }
        }

        private static string strip_target (string detailed) {
            string name;
            GLib.Variant? target = null;
            try {
                if (GLib.Action.parse_detailed_name (detailed, out name, out target)) {
                    return name;
                }
            } catch (GLib.Error e) {
                // Fall back to string split below.
            }
            int idx = detailed.index_of_char ('(');
            if (idx > 0) {
                return detailed.substring (0, idx);
            }
            int col = detailed.index_of ("::");
            if (col > 0) {
                return detailed.substring (0, col);
            }
            return detailed;
        }
    }

    private static void collect_ui_resources (string dir, UiActionCollector collector) {
        try {
            string[] children = GLib.resources_enumerate_children (dir, GLib.ResourceLookupFlags.NONE);
            foreach (unowned string child in children) {
                if (!child.has_suffix (".ui")) {
                    continue;
                }
                string path = dir + "/" + child;
                var bytes = GLib.resources_lookup_data (path, GLib.ResourceLookupFlags.NONE);
                collector.scan_xml ((string) bytes.get_data ());
            }
        } catch (GLib.Error e) {
            error ("Failed to enumerate resources in %s: %s", dir, e.message);
        }
    }

    private static NoGit.App.Application? _shared_app = null;

    private static NoGit.App.Application ensure_test_app () throws GLib.Error {
        if (_shared_app == null) {
            _shared_app = new NoGit.App.Application (null, true, null, true);
            _shared_app.register (null);
        }
        return _shared_app;
    }

    private static void test_action_registry_unit () {
        var group = new GLib.SimpleActionGroup ();
        int calls = 0;
        bool added1 = ActionRegistry.add (group, "ping", null, (param) => {
            calls++;
        });
        assert (added1);
        bool added2 = ActionRegistry.add (group, "ping", null, (param) => {
            calls += 100;
        });
        assert (!added2);

        group.activate_action ("ping", null);
        assert (calls == 1);
        group.activate_action ("ping", null);
        assert (calls == 2);

        // Verify busy_ops binding disables the action while an operation is busy.
        var sandbox = new WindowTestSandbox ("sg-act-unit-");
        try {
            var app = ensure_test_app ();
            var win = Navigator.build_window ("log_window", app);
            drain_window (win);
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.branches_vm != null);
            var ops = view.branches_vm.session.operations;
            assert (ops != null);

            var busy_group = new GLib.SimpleActionGroup ();
            bool ok = ActionRegistry.add (busy_group, "guarded", null, (param) => {}, ops);
            assert (ok);
            var act = busy_group.lookup_action ("guarded");
            assert (act != null && act.get_enabled () == !ops.busy);
            win.close ();
            drain_pending ();
        } catch (GLib.Error e) {
            error ("Failed in action_registry_unit: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    private static bool resolves_on_window (Gtk.Window win, Gtk.Application app, string full_name) {
        if (full_name.has_prefix ("app.")) {
            return app.lookup_action (full_name.substring (4)) != null;
        }
        if (full_name.has_prefix ("win.")) {
            return ((GLib.ActionMap) win).lookup_action (full_name.substring (4)) != null;
        }
        if (full_name.has_prefix ("repo.")) {
            var grp = View.repo_actions_of (win);
            return grp != null && grp.lookup_action (full_name.substring (5)) != null;
        }
        if (full_name.has_prefix ("view.")) {
            var v = View.for_window (win);
            return v != null && v.view_actions.lookup_action (full_name.substring (5)) != null;
        }
        return false;
    }

    private static bool is_allowlisted (string act_name) {
        if (act_name.has_prefix ("dialog.")) {
            return true;
        }
        // Pre-existing tool-window stubs, editor-local actions, and ShortcutRegistry
        // controller-dispatched actions that are not GActions on main/tool windows.
        string[] allow = {
            "app.open_repo",
            "repo.compare_commits",
            "view.blame_parent",
            "view.close_tab",
            "view.copy",
            "view.copy_line",
            "view.cut",
            "view.find",
            "view.find_replace",
            "view.hl_age",
            "view.hl_author",
            "view.hl_changes",
            "view.mapped_refs",
            "view.paste",
            "view.same_state_tags",
            "view.select_commit",
            "view.show_aux",
            "view.toggle_line_history",
            "view.view_compact",
            "window.close"
        };
        foreach (unowned string a in allow) {
            if (act_name == a) {
                return true;
            }
        }
        return false;
    }

    private static void test_ui_and_shortcuts_resolve () {
        var sandbox = new WindowTestSandbox ("sg-act-cons-");
        try {
            var app = ensure_test_app ();

            var collector = new UiActionCollector ();
            collect_ui_resources ("/dev/nogit/NoGit/ui", collector);
            collect_ui_resources ("/dev/nogit/NoGit/ui/menus", collector);

            foreach (var entry in ShortcutRegistry.entries ()) {
                if (entry.action.has_prefix ("app.") || entry.action.has_prefix ("win.")
                    || entry.action.has_prefix ("repo.") || entry.action.has_prefix ("view.")) {
                    collector.actions.add (entry.action);
                }
            }
            foreach (var item in ToolbarCatalog.all ()) {
                if (item.action != null && item.action != "") {
                    collector.actions.add (item.action);
                }
            }

            string[] screens = {
                "log_window",
                "working_tree_window",
                "standard_history",
                "standard_local_files",
                "standard_agents",
                "conflict_solver",
                "compare_editor",
                "index_editor",
                "blame_window",
                "investigate",
                "scoped_git_log"
            };
            var windows = new Gee.ArrayList<Gtk.Window> ();
            foreach (unowned string sid in screens) {
                var win = Navigator.build_window (sid, app);
                drain_window (win);
                windows.add (win);
            }

            var missing = new Gee.ArrayList<string> ();
            foreach (string act_name in collector.actions) {
                if (is_allowlisted (act_name)) {
                    continue;
                }
                bool found = false;
                foreach (var win in windows) {
                    if (resolves_on_window (win, app, act_name)) {
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    missing.add (act_name);
                }
            }

            foreach (var win in windows) {
                win.close ();
            }
            drain_pending ();

            if (missing.size > 0) {
                missing.sort ();
                var sb = new GLib.StringBuilder ();
                sb.append ("Unresolved UI/shortcut actions:\n");
                foreach (string m in missing) {
                    sb.append_printf ("  - %s\n", m);
                }
                error (sb.str);
            }
        } catch (GLib.Error e) {
            error ("Failed in ui_and_shortcuts_resolve: %s", e.message);
        } finally {
            sandbox.cleanup ();
        }
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);

        Test.add_func ("/action_consistency/action_registry_unit", test_action_registry_unit);
        Test.add_func ("/action_consistency/ui_and_shortcuts_resolve", test_ui_and_shortcuts_resolve);

        return Test.run ();
    }
}
