using NoGit.App;
using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.UI;
using NoGit.ViewModels;

namespace NoGitTests {

    private static Gtk.Application? _a11y_app = null;

    private static void ensure_theme () {
        Theme.ensure_resources ();
        try {
            Theme.ensure_applied ();
        } catch (GLib.Error e) {
            error ("Theme failed: %s", e.message);
        }
    }

    private static Gtk.Application make_a11y_app () {
        if (_a11y_app == null) {
            _a11y_app = new Gtk.Application ("dev.nogit.NoGit.A11yTest", ApplicationFlags.NON_UNIQUE);
            try {
                _a11y_app.register (null);
            } catch (GLib.Error e) {
                error ("Failed to register Gtk.Application: %s", e.message);
            }
            ShortcutRegistry.install_app_accels (_a11y_app);
        }
        return _a11y_app;
    }

    private delegate bool A11yCond ();

    private static Gtk.ScrolledWindow? find_scrolled_window (Gtk.Widget w) {
        if (w is Gtk.ScrolledWindow) {
            return (Gtk.ScrolledWindow) w;
        }
        for (var c = w.get_first_child (); c != null; c = c.get_next_sibling ()) {
            var found = find_scrolled_window (c);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private static void drain_a11y (int passes = 20) {
        var ctx = GLib.MainContext.default ();
        for (int i = 0; i < passes; i++) {
            while (ctx.pending ()) {
                ctx.iteration (false);
            }
            Thread.usleep (1000);
        }
    }

    private static void wait_a11y (string what, A11yCond fn, int timeout_ms = 8000) {
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        while (!fn () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (false);
            if (!fn ()) {
                Thread.usleep (2000);
            }
        }
        if (!fn ()) {
            error ("Timed out waiting for: %s", what);
        }
    }

    private static string make_a11y_cfg () {
        try {
            return GLib.DirUtils.make_tmp ("nogit-a11y-cfg-XXXXXX");
        } catch (GLib.FileError e) {
            error (e.message);
        }
    }

    private static RepositorySession open_repo_sync (AppServices services, string repo_path) {
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (repo_path), null, (o, r) => {
            try {
                session = services.open_repository.end (r);
            } catch (GLib.Error e) {
                error (e.message);
            }
        });
        wait_a11y ("session ready", () =>
            session != null && session.head != null && session.refs != null && !session.is_refreshing);
        return session;
    }

    private static bool activate_matching_shortcut (
        Gtk.Widget w,
        uint keyval,
        Gdk.ModifierType state,
        bool capture_only
    ) {
        var ctrls = w.observe_controllers ();
        uint n = ctrls.get_n_items ();
        for (uint i = 0; i < n; i++) {
            var sc = ctrls.get_item (i) as Gtk.ShortcutController;
            if (sc == null) {
                continue;
            }
            bool is_capture = (sc.get_propagation_phase () == Gtk.PropagationPhase.CAPTURE);
            if (is_capture != capture_only) {
                continue;
            }
            uint sn = sc.get_n_items ();
            for (uint j = 0; j < sn; j++) {
                var s = sc.get_item (j) as Gtk.Shortcut;
                if (s == null) {
                    continue;
                }
                var act = s.get_action ();
                if (!(act is Gtk.NamedAction) && !(act is Gtk.CallbackAction)) {
                    continue;
                }
                var trig = s.get_trigger () as Gtk.KeyvalTrigger;
                if (trig != null && trig.get_keyval () == keyval && trig.get_modifiers () == state) {
                    if (act.activate (Gtk.ShortcutActionFlags.EXCLUSIVE, w, null)) {
                        return true;
                    }
                }
            }
        }
        return false;
    }

    private static bool dispatch_key_or_shortcut (
        Gtk.Widget target,
        Gtk.Window win,
        uint keyval,
        Gdk.ModifierType state = 0
    ) {
        // Build ancestor chain [target, ..., win]
        var chain = new Gee.ArrayList<Gtk.Widget> ();
        Gtk.Widget? cur = target;
        while (cur != null) {
            chain.add (cur);
            if (cur == win) {
                break;
            }
            cur = cur.get_parent ();
        }

        // 1. Capture phase (win down to target)
        for (int i = chain.size - 1; i >= 0; i--) {
            if (activate_matching_shortcut (chain.get (i), keyval, state, true)) {
                return true;
            }
        }

        // 2. Target EventControllerKey / LOCAL shortcuts
        var t_ctrls = target.observe_controllers ();
        uint tn = t_ctrls.get_n_items ();
        for (uint i = 0; i < tn; i++) {
            var ek = t_ctrls.get_item (i) as Gtk.EventControllerKey;
            if (ek != null) {
                bool handled = false;
                GLib.Signal.emit_by_name (ek, "key-pressed", keyval, (uint) 0, state, out handled);
                if (handled) {
                    return true;
                }
            }
        }

        // 3. Bubble phase shortcuts (target up to win)
        for (int i = 0; i < chain.size; i++) {
            if (activate_matching_shortcut (chain.get (i), keyval, state, false)) {
                return true;
            }
        }
        return false;
    }

    private static void audit_widget_tree (string screen_id, Gtk.Widget root, Gee.List<string> issues) {
        // GTK's built-in composite controls manage their own internal chrome & accessibility.
        if (root is Gtk.WindowControls || root is Gtk.DropDown || root is Gtk.SearchEntry
            || root is Gtk.SpinButton || root is Gtk.PopoverMenuBar || root is Gtk.Scrollbar) {
            return;
        }
        if (root is Gtk.Button || root is Gtk.MenuButton) {
            if (!AccessibilityHelper.button_has_visible_text (root)) {
                string? tip = root.get_tooltip_text ();
                if (tip == null || tip.strip () == "") {
                    var b = root as Gtk.Buildable;
                    string? name = (b != null) ? b.get_buildable_id () : null;
                    string ptype = (root.get_parent () != null) ? root.get_parent ().get_type ().name () : "?";
                    issues.add ("%s: unlabeled icon button '%s' (parent=%s) missing tooltip-text".printf (
                        screen_id, name ?? root.get_type ().name (), ptype));
                }
            }
            if (root is Gtk.MenuButton) {
                return;
            }
        } else if (root is Gtk.DrawingArea) {
            var role = root.accessible_role;
            if (role == Gtk.AccessibleRole.GENERIC || role == Gtk.AccessibleRole.WIDGET) {
                var b = root as Gtk.Buildable;
                string? name = (b != null) ? b.get_buildable_id () : null;
                issues.add ("%s: DrawingArea '%s' missing accessible-role".printf (
                    screen_id, name ?? "<anon>"));
            }
        }
        Gtk.Widget? child = root.get_first_child ();
        while (child != null) {
            audit_widget_tree (screen_id, child, issues);
            child = child.get_next_sibling ();
        }
    }

    private static void test_shortcut_registry_no_conflicts () {
        var list = ShortcutRegistry.entries ();
        assert (list.size >= 45);
        var conflicts = ShortcutRegistry.find_conflicts ();
        if (conflicts.size > 0) {
            foreach (var c in conflicts) {
                stderr.printf ("SHORTCUT CONFLICT: %s\n", c);
            }
        }
        assert (conflicts.size == 0);
    }

    /*
     * Fails when a shortcut controller registered with `win`'s shortcut manager is not attached
     * to any widget. GTK 4.24 crashes on such a controller at the next key press (Ctrl+S in the
     * Compare editor did).
     */
    private static void assert_shortcut_controllers_attached (Gtk.Window win, string where) {
        foreach (unowned string key in new string[] { "gtk-shortcut-manager-bubble", "gtk-shortcut-manager-capture" }) {
            var model = win.get_data<Gtk.FlattenListModel> (key);
            if (model == null) {
                continue;
            }
            var store = model.get_model ();
            for (uint i = 0; i < store.get_n_items (); i++) {
                var c = store.get_item (i) as Gtk.EventController;
                if (c == null || c.get_widget () == null) {
                    error ("%s: shortcut controller %u of %s has no widget", where, i, key);
                }
            }
        }
    }

    private static void test_shortcuts_window_filter () {
        var sw = new ShortcutsWindow (null);
        drain_a11y ();
        assert_shortcut_controllers_attached (sw, "shortcuts window");
        int total = sw.visible_row_count ();
        assert (total == ShortcutRegistry.entries ().size);

        sw.filter_query = "conflict";
        drain_a11y ();
        int filtered = sw.visible_row_count ();
        assert (filtered > 0 && filtered < total);

        sw.filter_query = "zzzz-no-such-shortcut-zzzz";
        drain_a11y ();
        assert (sw.visible_row_count () == 0);

        // The worktree switcher (D4) is listed under its own keys.
        sw.filter_query = "Switch Worktree";
        drain_a11y ();
        assert (sw.visible_row_count () == 1);
        bool listed = false;
        foreach (var e in ShortcutRegistry.entries ()) {
            if (e.action == "repo.worktree_switcher") {
                assert (ShortcutRegistry.format_accel_label (e.accel) == "Ctrl+Alt+W");
                listed = true;
            }
        }
        assert (listed);

        sw.destroy ();
        drain_a11y ();
    }

    private static void test_audit_all_ui_screens () {
        ensure_theme ();
        var app = make_a11y_app ();
        var issues = new Gee.ArrayList<string> ();
        foreach (string sid in ScreenRegistry.SCREEN_ORDER) {
            Gtk.Window win;
            try {
                win = Navigator.build_window (sid, app);
            } catch (GLib.Error e) {
                error ("Failed to build screen %s: %s", sid, e.message);
            }
            drain_a11y (10);
            audit_widget_tree (sid, win, issues);
            win.close ();
            win.destroy ();
            drain_a11y (5);
        }
        if (issues.size > 0) {
            foreach (var iss in issues) {
                stderr.printf ("A11Y AUDIT ISSUE: %s\n", iss);
            }
        }
        assert (issues.size == 0);
    }

    private static void test_keyboard_log_workflow () {
        ensure_theme ();
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("a11y-log");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Test User" });
        rb.git (repo, { "config", "user.email", "test@example.com" });
        rb.commit_file (repo, "a.txt", "one\n", "First commit");
        rb.commit_file (repo, "a.txt", "two\n", "Second commit");
        rb.commit_file (repo, "a.txt", "three\n", "Third commit");
        rb.commit_file (repo, "a.txt", "four\n", "Fourth commit");

        string cfg = make_a11y_cfg ();
        var app = make_a11y_app ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;
        try {
            var session = open_repo_sync (services, repo);
            var ctx = new ViewContext (services, session, false);
            Gtk.Window win;
            try {
                win = nav.build_window_for ("log_window", app, ctx);
            } catch (GLib.Error e) {
                error (e.message);
            }
            win.present ();
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.graph_vm != null);
            wait_a11y ("graph rows", () => view.graph_vm.row_count >= 4);
            drain_a11y (15);

            var canvas = view.builder.get_object ("log_graph_canvas") as Gtk.DrawingArea;
            assert (canvas != null);
            assert (canvas.accessible_role == Gtk.AccessibleRole.LIST);
            canvas.grab_focus ();

            view.graph_vm.selected_index = 0;
            for (int step = 1; step <= 3; step++) {
                assert (dispatch_key_or_shortcut (canvas, win, Gdk.Key.Down));
                drain_a11y (5);
                assert (view.graph_vm.selected_index == step);
            }

            assert (dispatch_key_or_shortcut (canvas, win, Gdk.Key.Return));
            drain_a11y (10);
            var pop = canvas.get_data<Gtk.PopoverMenu> ("nogit-context-popover");
            assert (pop != null);
            // The menu fits its popover: no item hides behind a scroll (separators included).
            var menu_scroller = find_scrolled_window (pop);
            assert (menu_scroller != null);
            var vadj = menu_scroller.get_vadjustment ();
            assert (vadj.get_upper () <= vadj.get_page_size ());
            pop.popdown ();

            var issues = new Gee.ArrayList<string> ();
            audit_widget_tree ("log_window_live", win, issues);
            assert (issues.size == 0);

            win.close ();
            win.destroy ();
            drain_a11y (10);
        } finally {
            services.shutdown ();
            nav.services = orig_services;
            TestHelpers.remove_tree (cfg);
            rb.cleanup ();
        }
    }

    private static void test_keyboard_working_tree_workflow () {
        ensure_theme ();
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("a11y-wt");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Test User" });
        rb.git (repo, { "config", "user.email", "test@example.com" });
        rb.commit_file (repo, "file.txt", "base\n", "Initial commit");
        rb.write_text (repo, "file.txt", "modified line\n");

        string cfg = make_a11y_cfg ();
        var app = make_a11y_app ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;
        try {
            var session = open_repo_sync (services, repo);
            var ctx = new ViewContext (services, session, false);
            Gtk.Window win;
            try {
                win = nav.build_window_for ("working_tree_window", app, ctx);
            } catch (GLib.Error e) {
                error (e.message);
            }
            win.present ();
            var view = View.for_window (win) as MainWindowView;
            assert (view != null && view.working_tree_vm != null && view.commit_box_vm != null);
            wait_a11y ("unstaged row", () => view.working_tree_vm.unstaged.get_n_items () == 1);
            drain_a11y (15);

            var filter = view.builder.get_object ("wt_file_filter_entry") as Gtk.SearchEntry;
            assert (filter != null);
            assert (dispatch_key_or_shortcut (win, win, Gdk.Key.f, Gdk.ModifierType.CONTROL_MASK));
            drain_a11y (5);
            assert (win.get_focus () != null && (win.get_focus () == filter || win.get_focus ().is_ancestor (filter)));
            // Inside the Branches panel, Ctrl+F goes to the panel's own filter.
            var branches = view.builder.get_object ("wt_branches_list") as Gtk.ListView;
            var branch_filter = view.builder.get_object ("wt_branches_filter") as Gtk.SearchEntry;
            assert (branches != null && branch_filter != null);
            branches.grab_focus ();
            drain_a11y (3);
            assert (dispatch_key_or_shortcut (win, win, Gdk.Key.f, Gdk.ModifierType.CONTROL_MASK));
            drain_a11y (5);
            assert (win.get_focus () != null
                    && (win.get_focus () == branch_filter || win.get_focus ().is_ancestor (branch_filter)));

            var unstaged = view.builder.get_object ("wt_files_list") as Gtk.ListView;
            assert (unstaged != null);
            unstaged.grab_focus ();
            Widgets.select_listview_item (unstaged, 0);
            drain_a11y (5);
            assert (dispatch_key_or_shortcut (unstaged, win, Gdk.Key.s, Gdk.ModifierType.CONTROL_MASK));
            wait_a11y ("staged file via Ctrl+S", () =>
                view.working_tree_vm.staged.get_n_items () == 1
                && view.working_tree_vm.unstaged.get_n_items () == 0);

            var tv = view.builder.get_object ("wt_commit_text") as Gtk.TextView;
            assert (tv != null);
            tv.grab_focus ();
            tv.get_buffer ().set_text ("Keyboard commit via Ctrl+Enter", -1);
            drain_a11y (5);
            assert (view.commit_box_vm.can_commit);
            assert (dispatch_key_or_shortcut (tv, win, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
            wait_a11y ("commit completed via Ctrl+Return", () =>
                view.working_tree_vm.staged.get_n_items () == 0
                && view.working_tree_vm.unstaged.get_n_items () == 0);

            string head_subj = rb.git (repo, { "log", "-1", "--format=%s" }).strip ();
            assert (head_subj == "Keyboard commit via Ctrl+Enter");

            win.close ();
            win.destroy ();
            drain_a11y (10);
        } finally {
            services.shutdown ();
            nav.services = orig_services;
            TestHelpers.remove_tree (cfg);
            rb.cleanup ();
        }
    }

    private static void test_keyboard_conflict_solver_workflow () {
        ensure_theme ();
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("a11y-cs");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Test User" });
        rb.git (repo, { "config", "user.email", "test@example.com" });
        rb.commit_file (repo, "conf.txt", "line1\n", "base");
        string base_branch = rb.git (repo, { "rev-parse", "--abbrev-ref", "HEAD" }).strip ();
        rb.git (repo, { "checkout", "-b", "side" });
        rb.commit_file (repo, "conf.txt", "theirs\n", "theirs change");
        rb.git (repo, { "checkout", base_branch });
        rb.commit_file (repo, "conf.txt", "ours\n", "ours change");
        rb.git (repo, { "merge", "side" }, null, null, true);

        string cfg = make_a11y_cfg ();
        var app = make_a11y_app ();
        var settings = new SettingsService (
            GLib.Environment.get_variable ("NOGIT_SCHEMA_DIR"),
            GLib.SettingsBackend.memory_settings_backend_new ()
        );
        var services = new AppServices (new CliBackend (), settings, cfg, 0, false, false);
        var nav = Navigator.get_default ();
        var orig_services = nav.services;
        nav.services = services;
        try {
            var session = open_repo_sync (services, repo);
            var ctx = new ViewContext (services, session, false);
            ctx.target = new FileTarget ("conf.txt");
            Gtk.Window win;
            try {
                win = nav.build_window_for ("conflict_solver", app, ctx);
            } catch (GLib.Error e) {
                error (e.message);
            }
            win.present ();
            var view = View.for_window (win) as ConflictSolverView;
            assert (view != null && view.view_model != null);
            wait_a11y ("conflict loaded", () => !view.is_loading && view.view_model.document != null);
            drain_a11y (15);

            assert (dispatch_key_or_shortcut (win, win, Gdk.Key.F8));
            drain_a11y (5);
            assert (dispatch_key_or_shortcut (win, win, Gdk.Key.Left,
                Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK));
            drain_a11y (5);
            assert (dispatch_key_or_shortcut (win, win, Gdk.Key.s, Gdk.ModifierType.CONTROL_MASK));
            wait_a11y ("conflict resolved and saved", () => view.view_model.all_conflicts_resolved && !view.view_model.dirty);

            string disk = "";
            try {
                FileUtils.get_contents (GLib.Path.build_filename (repo, "conf.txt"), out disk);
            } catch (GLib.FileError e) {
                error (e.message);
            }
            assert (!disk.contains ("<<<<<<<"));
            assert (disk.contains ("ours"));

            win.close ();
            win.destroy ();
            drain_a11y (10);
        } finally {
            services.shutdown ();
            nav.services = orig_services;
            TestHelpers.remove_tree (cfg);
            rb.cleanup ();
        }
    }

    private static void test_toolbar_tooltips_when_icon_only () {
        ensure_theme ();
        var app = make_a11y_app ();
        var nav = Navigator.get_default ();
        var demo = nav.demo_services ();
        var settings = demo.settings;
        string[] orig_classic = settings.get_toolbar_layout ("classic");
        bool orig_show_text = settings.toolbar_show_text;

        try {
            settings.set_toolbar_layout ("classic", { "pull", "commit", "submodules" });
            settings.toolbar_show_text = false;

            var win = Navigator.build_window ("log_window", app);
            drain_a11y (15);
            var b = View.builder_of (win);
            var box = b.get_object ("chrome_toolbar_box") as Gtk.Box;
            assert (box != null);
            for (var ch = box.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
                if (ch is Gtk.Button || ch is Gtk.MenuButton) {
                    string? tip = ch.get_tooltip_text ();
                    assert (tip != null && tip.strip () != "");
                }
            }
            assert (ShortcutRegistry.find_conflicts ().size == 0);
            win.close ();
            drain_a11y (5);
        } catch (GLib.Error e) {
            error ("Unexpected error in toolbar tooltip test: %s", e.message);
        } finally {
            settings.set_toolbar_layout ("classic", orig_classic);
            settings.toolbar_show_text = orig_show_text;
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Gtk.init ();
        Test.add_func ("/accessibility/shortcut_registry_no_conflicts", test_shortcut_registry_no_conflicts);
        Test.add_func ("/accessibility/shortcuts_window_filter", test_shortcuts_window_filter);
        Test.add_func ("/accessibility/audit_all_ui_screens", test_audit_all_ui_screens);
        Test.add_func ("/accessibility/keyboard_log_workflow", test_keyboard_log_workflow);
        Test.add_func ("/accessibility/keyboard_working_tree_workflow", test_keyboard_working_tree_workflow);
        Test.add_func ("/accessibility/keyboard_conflict_solver_workflow", test_keyboard_conflict_solver_workflow);
        Test.add_func ("/accessibility/toolbar_tooltips_when_icon_only", test_toolbar_tooltips_when_icon_only);
        return Test.run ();
    }
}
