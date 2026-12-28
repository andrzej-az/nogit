using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    /* Stage 11.4: a main window is re-hosted for another repository without being replaced. */

    /* Runs Navigator.switch_repository to completion on the main loop. */
    private static void switch_to (Gtk.Window win, string path) {
        bool done = false;
        GLib.Error? failure = null;
        var nav = Navigator.get_default ();
        nav.switch_repository.begin (win, GLib.File.new_for_path (path), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.Error e) {
                failure = e;
            }
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        if (failure != null) {
            error ("switch to %s failed: %s", path, failure.message);
        }
    }

    /* Two sample repositories of the demo data (the first is the demo main repository). */
    private static string repo_a () {
        return NoGit.App.DemoServices.main_repository_path ();
    }

    private static string repo_b () {
        return SampleData.repositories ().get (1).path.replace ("~", GLib.Environment.get_home_dir ());
    }

    private static string shown_path (Gtk.Window win) {
        var v = View.for_window (win);
        var info = v.context.session.info;
        var root = info.work_tree ?? info.git_dir;
        return root.get_path ();
    }

    private static int count_app_windows () {
        return (int) make_test_app ("dev.nogit.NoGit.RepositorySwitchTest").get_windows ().length ();
    }

    /* Log window on the demo repository, shared by the tests below. */
    private static Gtk.Window open_log (string path) {
        var nav = Navigator.get_default ();
        Gtk.Window? result = null;
        bool done = false;
        nav.open_repository_window.begin ("log_window", GLib.File.new_for_path (path), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                result = nav.open_repository_window.end (res);
            } catch (GLib.Error e) {
                error ("open %s failed: %s", path, e.message);
            }
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        result.present ();
        // Wait until the window is mapped: a frame clock only exists after that (GDK criticals otherwise).
        pump_until (() => result.get_mapped ());
        pump (150);
        return result;
    }

    private static void test_switch_keeps_window_and_changes_repository () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        var view_before = View.for_window (win);
        assert (view_before != null);
        assert (shown_path (win) == repo_a ());

        switch_to (win, repo_b ());
        pump (100);

        assert (View.for_window (win) != view_before);             // a new view for the new repository
        assert (View.for_window (win).screen_id == "log_window");
        assert (shown_path (win) == repo_b ());
        assert (count_app_windows () == windows);                  // no second window
        win.close ();
        pump (50);
    }

    private static void test_switch_to_same_repository_is_a_no_op () {
        var win = open_log (repo_a ());
        var view = View.for_window (win);
        switch_to (win, repo_a ());
        pump (50);
        assert (View.for_window (win) == view);
        win.close ();
        pump (50);
    }

    private static void test_switch_refused_while_dialog_open () {
        var win = open_log (repo_a ());
        var dialog = new Gtk.Window ();
        dialog.set_transient_for (win);
        dialog.set_modal (true);
        dialog.present ();
        pump (50);

        bool failed = false;
        var nav = Navigator.get_default ();
        bool done = false;
        nav.switch_repository.begin (win, GLib.File.new_for_path (repo_b ()), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.IOError e) {
                failed = (e.code == GLib.IOError.BUSY);
            } catch (GLib.Error e) {
            }
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        assert (failed);
        assert (shown_path (win) == repo_a ());
        dialog.close ();
        win.close ();
        pump (50);
    }

    /* Attachments, the old view and its builder go away; the counts stay the same after 20 switches. */
    private static void test_twenty_switches_leave_no_residue () {
        var win = open_log (repo_a ());
        switch_to (win, repo_b ());
        pump (50);
        var attachments = WindowAttachments.of (win);
        int handlers = attachments.handler_count;
        int controllers = attachments.controller_count;
        int actions = attachments.action_count;
        int data = attachments.data_count;

        var old_view_ref = GLib.WeakRef (View.for_window (win));
        int i = 0;
        for (i = 0; i < 20; i++) {
            switch_to (win, (i % 2 == 0) ? repo_a () : repo_b ());
            pump (20);
        }
        pump (100);

        var after = WindowAttachments.of (win);
        assert (after == attachments);
        assert (after.handler_count == handlers);
        assert (after.controller_count == controllers);
        assert (after.action_count == actions);
        assert (after.data_count == data);
        assert (old_view_ref.get () == null);   // the first switched-away view has been finalized
        win.close ();
        pump (50);
    }

    /*
     * A Standard window on its Agents page binds the agent pane again after a repository switch,
     * and the old pane (wired to the disposed view model) is released.
     */
    private static void test_agents_page_rebinds_after_switch () {
        const string PANE_KEY = "nogit-agent-pane-std_agents";
        var win = open_screen ("standard_agents", repo_a ());
        pump (50);
        var old_pane_ref = GLib.WeakRef (win.get_data<GLib.Object> (PANE_KEY));
        assert (old_pane_ref.get () != null);

        switch_to (win, repo_b ());
        pump (100);

        unowned GLib.Object? new_pane = win.get_data<GLib.Object> (PANE_KEY);
        assert (new_pane != null);
        assert (old_pane_ref.get () == null);   // released, not kept alongside the new one
        var view = View.for_window (win) as MainWindowView;
        assert (view != null && view.agents_tab_vm != null);
        win.close ();
        pump (50);
    }

    /* Number of handlers connected to `signal_name` on `obj` (block + unblock: counts without disconnecting). */
    private static uint count_signal_handlers (GLib.Object obj, string signal_name) {
        uint sig_id = GLib.Signal.lookup (signal_name, obj.get_type ());
        uint n = GLib.SignalHandler.block_matched (obj, GLib.SignalMatchType.ID, sig_id, 0, null, null, null);
        GLib.SignalHandler.unblock_matched (obj, GLib.SignalMatchType.ID, sig_id, 0, null, null, null);
        return n;
    }

    /* Repeated switches of a Working Tree window (commit box with an AI button) leave no settings handlers behind. */
    private static void test_switches_leave_no_settings_handlers () {
        var win = open_screen ("working_tree_window", repo_a ());
        switch_to (win, repo_b ());
        pump (50);
        var settings = View.for_window (win).context.services.settings;
        uint handlers = count_signal_handlers (settings, "changed");
        for (int i = 0; i < 6; i++) {
            switch_to (win, (i % 2 == 0) ? repo_a () : repo_b ());
            pump (20);
        }
        pump (100);
        assert (count_signal_handlers (settings, "changed") == handlers);
        win.close ();
        pump (50);
    }

    private static Gtk.Builder builder_or_fail (Gtk.Window win) {
        var b = View.builder_of (win);
        assert (b != null);
        return b;
    }

    /* Runs RepositorySwitch.request to completion; returns its result. */
    private static bool request_sync (Gtk.Window win, string path, bool new_window) {
        bool done = false;
        bool result = false;
        RepositorySwitch.request.begin (win, GLib.File.new_for_path (path), new_window, (o, res) => {
            result = RepositorySwitch.request.end (res);
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        pump (30);
        return result;
    }

    private static Gtk.Window open_screen (string screen_id, string path) {
        var nav = Navigator.get_default ();
        Gtk.Window? result = null;
        bool done = false;
        nav.open_repository_window.begin (screen_id, GLib.File.new_for_path (path), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                result = nav.open_repository_window.end (res);
            } catch (GLib.Error e) {
                error ("open %s failed: %s", screen_id, e.message);
            }
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        result.present ();
        pump (150);
        return result;
    }

    /* The entry point: same window, carry-over of the mode page and filter, the amend guard. */
    private static void test_entry_point_carries_state_and_guards_amend () {
        var std = open_screen ("standard_local_files", repo_a ());
        var stack = builder_or_fail (std).get_object ("main_mode_stack") as Gtk.Stack;
        assert (stack != null && stack.get_visible_child_name () == "page_local_files");
        assert (request_sync (std, repo_b (), false));
        pump (100);
        assert (shown_path (std) == repo_b ());
        var stack2 = builder_or_fail (std).get_object ("main_mode_stack") as Gtk.Stack;
        assert (stack2 != null && stack2.get_visible_child_name () == "page_local_files");
        std.close ();
        pump (50);

        var log = open_log (repo_a ());
        var filter = builder_or_fail (log).get_object ("log_repos_filter") as Gtk.SearchEntry;
        assert (filter != null);
        filter.set_text ("odys");
        assert (request_sync (log, repo_b (), false));
        pump (100);
        var filter2 = builder_or_fail (log).get_object ("log_repos_filter") as Gtk.SearchEntry;
        assert (filter2 != null && filter2.get_text () == "odys");
        log.close ();
        pump (50);

        // An edited amend message asks first; Cancel keeps the repository.
        var wt = open_screen ("working_tree_window", repo_a ());
        var wtv = View.for_window (wt) as MainWindowView;
        assert (wtv != null);
        var box = wtv.commit_box_vm;
        assert (box != null);
        box.amend = true;
        pump (300);
        box.message = "edited message that is not the head message";
        assert (View.for_window (wt).has_unsaved_edits ());
        bool asked = false;
        Confirm.set_test_handler ((title, body, dl, ol, ref opt) => {
            asked = true;
            return false;
        });
        bool moved = request_sync (wt, repo_b (), false);
        Confirm.set_test_handler (null);
        assert (asked && !moved);
        assert (shown_path (wt) == repo_a ());
        wt.close ();
        pump (50);
    }

    /* Review finding 6: the Standard window's commit box asks before losing an edited amend message. */
    private static void test_standard_amend_guard () {
        var std = open_screen ("standard_local_files", repo_a ());
        var std_view = View.for_window (std) as MainWindowView;
        assert (std_view != null && std_view.commit_box_vm != null);
        std_view.commit_box_vm.amend = true;
        pump (300);
        std_view.commit_box_vm.message = "edited amend text for the standard guard";
        assert (std_view.has_unsaved_edits ());
        bool asked = false;
        Confirm.set_test_handler ((title, body, dl, ol, ref opt) => {
            asked = true;
            return false;
        });
        bool moved = request_sync (std, repo_b (), false);
        Confirm.set_test_handler (null);
        assert (asked && !moved);
        assert (shown_path (std) == repo_a ());
        std.close ();
        pump (50);
    }

    /* The panel's "open in new window" path of the same entry point. */
    private static void test_entry_point_new_window () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        assert (request_sync (win, repo_b (), true));
        pump (100);
        assert (count_app_windows () == windows + 1);
        assert (shown_path (win) == repo_a ());
        win.close ();
        pump (50);
    }

    /* Finds the first row for `path` in the panel tree (groups are searched too). */
    private static NoGit.ViewModels.RepoTreeRow? find_panel_row (GLib.ListStore items, string path) {
        for (uint i = 0; i < items.get_n_items (); i++) {
            var row = (NoGit.ViewModels.RepoTreeRow) items.get_item (i);
            if (row.path == path && row.kind == NoGit.ViewModels.RepoTreeRowKind.REPOSITORY) {
                return row;
            }
            var found = find_panel_row (row.children, path);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    /* Stage 11.6: panel activation, Ctrl/new window, the Standard switcher and the origin window. */
    private static void test_panel_and_switcher_entry_points () {
        var log = open_log (repo_a ());
        var log_view = View.for_window (log) as MainWindowView;
        assert (log_view != null);
        var panel = log_view.repositories_vm;
        assert (panel != null);
        var target = find_panel_row (panel.root_items, repo_b ());
        assert (target != null);
        panel.activate_row (target);
        pump_until (() => shown_path (log) == repo_b ());
        assert (shown_path (log) == repo_b ());

        // The switch replaced the view and its panel: take the new panel, as the window now has it.
        var log_view_after = View.for_window (log) as MainWindowView;
        assert (log_view_after != null);
        panel = log_view_after.repositories_vm;
        assert (panel != null);

        // Ctrl / "Open in New Window" in the panel: a second window, this one unchanged.
        int windows = count_app_windows ();
        var other = find_panel_row (panel.root_items, repo_a ());
        assert (other != null);
        panel.activate_row (other, RepoOpenMode.NEW_WINDOW);
        pump_until (() => count_app_windows () == windows + 1);
        assert (count_app_windows () == windows + 1);
        assert (shown_path (log) == repo_b ());

        // The Standard window's switcher: a label with the repository name, and no current repository in its list.
        var std = open_screen ("standard_history", repo_a ());
        var std_view = View.for_window (std) as MainWindowView;
        assert (std_view != null);
        var sw = std_view.repo_switcher_vm;
        assert (sw != null);
        assert (sw.label.has_prefix (GLib.Path.get_basename (repo_a ())));
        foreach (var item in RepositorySwitcherViewModel.recent_for (sw.services.registry, sw.current_path)) {
            assert (item.path != repo_a ());
        }
        std.close ();
        log.close ();
        pump (50);
    }

    /* Repository → Open… from a main window shows the chosen repository in that window (no new window). */
    private static void test_open_from_main_window_switches_in_place () {
        var log = open_log (repo_a ());
        int windows = count_app_windows ();
        bool done = false;
        var svc = Navigator.get_default ().current_services ();
        NoGit.UI.RepositoryActions.open_path.begin (log, repo_b (), svc, false, (o, r) => {
            NoGit.UI.RepositoryActions.open_path.end (r);
            done = true;
        });
        pump_until (() => done && shown_path (log) == repo_b ());
        assert (shown_path (log) == repo_b ());
        assert (count_app_windows () == windows);
        log.close ();
        pump (50);
    }

    /* Stage 11.5 window details: tool window titles name the file and the repository. */
    private static void test_tool_titles_name_repository () {
        var log = open_log (repo_a ());
        var nav = Navigator.get_default ();
        // Tool window titles name the file and the repository.
        Gtk.Window? compare = null;
        try {
            compare = nav.build_window_for ("compare_editor", make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), null);
        } catch (GLib.Error e) {
            error ("build compare failed: %s", e.message);
        }
        assert (compare != null && compare.get_title ().contains (GLib.Path.get_basename (repo_a ())));
        compare.close ();
        log.close ();
        pump (50);
    }

    private static int count_screen (NoGit.App.Application app, string screen_id) {
        int n = 0;
        foreach (var w in app.get_windows ()) {
            var v = View.for_window (w);
            if (v != null && v.screen_id == screen_id) {
                n++;
            }
        }
        return n;
    }

    private static void close_all_windows (NoGit.App.Application app) {
        // Copy first: closing a window changes the application's window list.
        var copy = new Gee.ArrayList<Gtk.Window> ();
        foreach (var w in app.get_windows ()) {
            copy.add (w);
        }
        foreach (var w in copy) {
            w.close ();
        }
        pump (100);
    }

    /* Stage 11.1: closing the wizard by its close button counts as done, and the next start skips it. */
    private static void test_wizard_close_button_completes () {
        var settings = Navigator.get_default ().current_services ().settings;
        settings.first_run_completed = false;
        Gtk.Window wiz;
        try {
            wiz = Navigator.build_window ("welcome_wizard", make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"));
        } catch (GLib.Error e) {
            error ("build wizard failed: %s", e.message);
        }
        wiz.present ();
        pump (100);
        wiz.close ();
        pump (50);
        assert (settings.first_run_completed);

        // Run Setup Again: the revisit screen closes without changing the first-run result, and
        // closing it cancels its changes (review finding 4).
        settings.main_window_style = NoGit.Services.MainWindowStyle.STANDARD;
        Gtk.Window revisit;
        try {
            revisit = Navigator.build_window ("welcome_wizard_revisit", make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"));
        } catch (GLib.Error e) {
            error ("build revisit wizard failed: %s", e.message);
        }
        revisit.present ();
        pump (100);
        var revisit_view = View.for_window (revisit) as WelcomeWizardView;
        assert (revisit_view != null && revisit_view.view_model != null);
        revisit_view.view_model.style = NoGit.Services.MainWindowStyle.LOG;
        revisit.close ();
        pump (50);
        assert (settings.first_run_completed);
        assert (settings.main_window_style == NoGit.Services.MainWindowStyle.STANDARD);
    }

    /* Stage 5.2 start-up cases, through the real Application.activate in demo mode. */
    private static void test_startup_decisions () {
        var app = new NoGit.App.Application (null, true);
        try {
            ((GLib.Application) app).register (null);
        } catch (GLib.Error e) {
            error ("register failed: %s", e.message);
        }
        var services = app.services;
        var settings = services.settings;

        // 1. First run: the wizard.
        settings.first_run_completed = false;
        ((GLib.Application) app).activate ();
        pump (150);
        assert (count_screen (app, "welcome_wizard") == 1);
        close_all_windows (app);

        // 2. After the first run, with a last repository: it opens directly, in the main window style.
        settings.first_run_completed = true;
        var demo_path = NoGit.App.DemoServices.main_repository_path ();
        var entry = services.registry.find_by_path (demo_path);
        if (entry == null) {
            entry = services.registry.add (demo_path);
        }
        services.registry.touch_opened (entry);
        ((GLib.Application) app).activate ();
        pump_until (() => count_screen (app, "standard_history") == 1);
        pump (100);
        assert (count_screen (app, "standard_history") == 1);
        var open_v = View.for_window (app.get_windows ().data);
        assert (open_v != null && open_v.context != null && open_v.context.session != null);
        close_all_windows (app);

        // 3. No repository to open: empty main window (no session, Repository menu + switcher).
        var listed = new Gee.ArrayList<string> ();
        for (uint i = 0; i < services.registry.entries.get_n_items (); i++) {
            listed.add (((NoGit.Services.RepositoryEntry) services.registry.entries.get_item (i)).path);
        }
        foreach (string path in listed) {
            services.registry.remove (path);
        }
        assert (services.registry.recent (1).size == 0);
        ((GLib.Application) app).activate ();
        pump_until (() => count_screen (app, "standard_history") == 1);
        pump (100);
        assert (count_screen (app, "standard_history") == 1);
        var empty_win = app.get_windows ().data;
        var empty_v = View.for_window (empty_win);
        assert (empty_v != null && empty_v.context != null && empty_v.context.session == null);
        assert (empty_win.get_title () == "NoGit");

        // An empty main window can switch its chrome type in-place (Standard -> Log -> Working Tree).
        try {
            Navigator.get_default ().switch_screen (empty_win, "log_window");
            pump (80);
            var empty_log = View.for_window (empty_win);
            assert (empty_log != null && empty_log.screen_id == "log_window");
            assert (empty_log.context != null && empty_log.context.session == null);
            assert (empty_win.get_title () == "NoGit");

            Navigator.get_default ().switch_screen (empty_win, "working_tree_window");
            pump (80);
            var empty_wt = View.for_window (empty_win);
            assert (empty_wt != null && empty_wt.screen_id == "working_tree_window");
            assert (empty_wt.context != null && empty_wt.context.session == null);
            assert (empty_win.get_title () == "NoGit");
        } catch (GLib.Error e) {
            error ("empty window switch_screen failed: %s", e.message);
        }
        close_all_windows (app);
        // The demo registry is shared by the other cases of this process: put the entries back.
        foreach (string path in listed) {
            services.registry.add (path);
        }

        // Edit > Preferences (app.preferences) opens Preferences. Its screen was registered under an
        // ID the menu did not use, so it silently never opened.
        ((GLib.Application) app).activate_action ("preferences", null);
        pump (150);
        assert (count_screen (app, "prefs_window") == 1);
        // The Main window control: choosing Working Tree and applying saves the style.
        var prefs_win = null as Gtk.Window;
        foreach (var w in app.get_windows ()) {
            if (View.screen_id_of (w) == "prefs_window") {
                prefs_win = w;
            }
        }
        assert (prefs_win != null);
        var prefs_view = View.for_window (prefs_win) as PrefsView;
        assert (prefs_view != null && prefs_view.view_model != null);
        prefs_view.view_model.main_window_index = 2;
        bool applied = false;
        prefs_view.view_model.apply_async.begin (null, (o, res) => {
            applied = prefs_view.view_model.apply_async.end (res);
        });
        pump_until (() => applied);
        assert (applied);
        assert (settings.main_window_style == NoGit.Services.MainWindowStyle.WORKING_TREE);
        settings.main_window_style = NoGit.Services.MainWindowStyle.STANDARD;
        close_all_windows (app);

        settings.first_run_completed = true;
    }

    /* Runs switch_repository and returns the error it raised (null on success). */
    private static GLib.Error? switch_expect (Gtk.Window win, string path) {
        bool done = false;
        GLib.Error? failure = null;
        var nav = Navigator.get_default ();
        nav.switch_repository.begin (win, GLib.File.new_for_path (path), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.Error e) {
                failure = e;
            }
            done = true;
        });
        var ctx = GLib.MainContext.default ();
        while (!done) {
            ctx.iteration (true);
        }
        return failure;
    }

    /* Stage 11.4: a switch whose new view fails to load leaves the window on the old repository. */
    private static void test_rollback_after_scripted_load_failure () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        var old_view = View.for_window (win);

        Navigator.test_fail_next_load = true;
        var err = switch_expect (win, repo_b ());
        Navigator.test_fail_next_load = false;
        assert (err != null);
        pump (50);

        // The window is still there, shows the old repository again, with a live view.
        assert (count_app_windows () == windows);
        assert (View.for_window (win) != null);
        assert (View.for_window (win) != old_view);      // rebuilt by the rollback
        assert (View.for_window (win).screen_id == "log_window");
        assert (shown_path (win) == repo_a ());

        // And the window can still switch afterwards.
        switch_to (win, repo_b ());
        pump (50);
        assert (shown_path (win) == repo_b ());
        win.close ();
        pump (50);
    }

    /* Stage 11.8: a window changes its type (Standard, Log, Working Tree) in place. */
    private static void switch_screen_to (Gtk.Window win, string screen_id) {
        try {
            Navigator.get_default ().switch_screen (win, screen_id);
        } catch (GLib.Error e) {
            error ("switch to %s failed: %s", screen_id, e.message);
        }
        pump (80);
    }

    private static void test_type_switch_same_window () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        var session = View.for_window (win).context.session;

        switch_screen_to (win, "working_tree_window");
        assert (View.for_window (win).screen_id == "working_tree_window");
        assert (win.get_title ().contains ("Working Tree"));
        assert (shown_path (win) == repo_a ());

        switch_screen_to (win, "standard_history");
        assert (View.for_window (win).screen_id == "standard_history");
        switch_screen_to (win, "log_window");
        assert (View.for_window (win).screen_id == "log_window");

        assert (count_app_windows () == windows);                  // same window, no second one
        assert (View.for_window (win).context.session == session); // same session: nothing reopened
        assert (!session.closed);
        win.close ();
        pump (50);
    }

    /* Leaving Standard on Local Files and coming back returns to Local Files, with its title. */
    private static void test_type_switch_standard_page_round_trip () {
        var win = open_log (repo_a ());
        switch_screen_to (win, "standard_local_files");
        assert (View.for_window (win).screen_id == "standard_local_files");
        assert (View.for_window (win).carried_mode_page () == "page_local_files");

        switch_screen_to (win, "log_window");
        switch_screen_to (win, "standard_history");   // what the Window menu asks for
        assert (View.for_window (win).screen_id == "standard_local_files");
        assert (View.for_window (win).carried_mode_page () == "page_local_files");
        assert (win.get_title ().contains ("Local Files"));
        win.close ();
        pump (50);
    }

    /* The Log repositories filter survives a trip through Working Tree and back. */
    private static void test_type_switch_filter_round_trip () {
        var win = open_log (repo_a ());
        var entry = View.builder_of (win).get_object ("log_repos_filter") as Gtk.SearchEntry;
        assert (entry != null);
        entry.set_text ("core");

        switch_screen_to (win, "working_tree_window");
        switch_screen_to (win, "log_window");
        var back = View.builder_of (win).get_object ("log_repos_filter") as Gtk.SearchEntry;
        assert (back != null);
        assert (back.get_text () == "core");
        win.close ();
        pump (50);
    }

    /* A failed load leaves the window on its old type, on the same repository, and it can switch again. */
    private static void test_type_switch_rollback () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        var old_view = View.for_window (win);

        Navigator.test_fail_next_load = true;
        bool failed = false;
        try {
            Navigator.get_default ().switch_screen (win, "working_tree_window");
        } catch (GLib.Error e) {
            failed = true;
        }
        Navigator.test_fail_next_load = false;
        assert (failed);
        pump (50);

        assert (count_app_windows () == windows);
        assert (View.for_window (win) != null && View.for_window (win) != old_view);
        assert (View.for_window (win).screen_id == "log_window");
        assert (shown_path (win) == repo_a ());

        switch_screen_to (win, "working_tree_window");
        assert (View.for_window (win).screen_id == "working_tree_window");
        win.close ();
        pump (50);
    }

    /* The window keeps its type when it switches repository afterwards. */
    private static void test_type_switch_then_repository_switch () {
        var win = open_log (repo_a ());
        switch_screen_to (win, "working_tree_window");
        switch_to (win, repo_b ());
        pump (80);
        assert (View.for_window (win).screen_id == "working_tree_window");
        assert (shown_path (win) == repo_b ());
        win.close ();
        pump (50);
    }

    /* Window → New Window: a second window of the same type on the same session. */
    private static void test_type_new_window_opens_second () {
        var win = open_log (repo_a ());
        int windows = count_app_windows ();
        var session = View.for_window (win).context.session;

        var second = View.open_from (win, "log_window", false, false);
        pump (150);
        assert (second != null && second != win);
        assert (count_app_windows () == windows + 1);
        assert (View.for_window (second).screen_id == "log_window");
        assert (View.for_window (second).context.session == session);
        second.close ();
        win.close ();
        pump (50);
    }

    /* A job still running on the repository blocks a type switch, and the verdict has no "new window" choice. */
    private static void test_type_switch_guard_blocks_without_new_window () {
        var blocked = RepositorySwitchGuard.check ("odyssey", true, false, "Push", false, true);
        assert (blocked.kind == SwitchVerdictKind.BLOCKED);
        assert (!blocked.message.contains ("new window"));
        var repo = RepositorySwitchGuard.check ("odyssey", true, false, "Push", false, false);
        assert (repo.message.contains ("new window"));
        var amend = RepositorySwitchGuard.check ("odyssey", false, false, null, true, true);
        assert (amend.kind == SwitchVerdictKind.CONFIRM);
    }

    /* Stage 11.4: the dock layout of the window survives a switch. */
    private static void test_dock_layout_survives_switch () {
        var win = open_log (repo_a ());
        var ws = View.workspace_of (win);
        assert (ws != null);
        assert (ws.state.is_visible ("changes"));
        ws.set_panel_visible ("changes", false);
        assert (!ws.state.is_visible ("changes"));

        switch_to (win, repo_b ());
        pump (100);
        var ws2 = View.workspace_of (win);
        assert (ws2 != null && ws2 != ws);
        assert (!ws2.state.is_visible ("changes"));
        ws2.set_panel_visible ("changes", true);
        win.close ();
        pump (50);
    }

    /* Stage 11.5: the commit message in a Working Tree window comes back after switching away and back. */
    private static void test_commit_draft_round_trip () {
        var wt = open_screen ("working_tree_window", repo_a ());
        var wtv = View.for_window (wt) as MainWindowView;
        assert (wtv != null && wtv.commit_box_vm != null);
        wtv.commit_box_vm.message = "stage 11 draft text";
        pump (400);            // the debounced draft save

        switch_to (wt, repo_b ());   // the old box flushes its draft when it is disposed
        pump (100);
        switch_to (wt, repo_a ());
        pump (400);

        var back = View.for_window (wt) as MainWindowView;
        assert (back != null && back.commit_box_vm != null);
        assert (back.commit_box_vm.message == "stage 11 draft text");
        back.commit_box_vm.message = "";   // leave no draft behind for other tests
        pump (100);
        wt.close ();
        pump (50);
    }

    /* Stage 11.5: a running operation blocks the switch; the choice is offered and Cancel keeps the window. */
    private static void test_running_job_blocks_switch () {
        var win = open_log (repo_a ());
        var ops = View.for_window (win).context.session.operations;
        assert (ops != null);
        var fake = Navigator.get_default ().current_services ().raw_backend as FakeGitBackend;
        assert (fake != null);

        fake.set_delay ("stash_push", 800);
        bool started_done = false;
        ops.stash_push.begin ("stage 11 busy", false, false, true, (o, res) => {
            ops.stash_push.end (res);
            started_done = true;
        });
        assert (ops.busy);

        int offered = 0;
        Confirm.set_choose_test_handler ((title, body, buttons, def, cancel) => {
            offered++;
            assert (buttons.length == 2);
            return 1;   // Cancel
        });
        bool moved = request_sync (win, repo_b (), false);
        Confirm.set_choose_test_handler (null);
        assert (offered == 1);
        assert (!moved);
        assert (shown_path (win) == repo_a ());

        pump_until (() => started_done && !ops.busy);
        fake.set_delay ("stash_push", 0);
        win.close ();
        pump (50);
    }

    /* Stage 11.5: one window's "Ignore" on the submodule banner holds for another window on the same repository. */
    private static void test_banner_ignores_shared_per_session () {
        var session = Navigator.get_default ().demo_session_sync ();
        var settings = Navigator.get_default ().current_services ().settings;
        session.banner_ignores.keys.clear ();
        session.banner_ignores.uninit_paths.clear ();

        var first = new NoGit.ViewModels.SubmoduleSyncBannerViewModel (session, settings);
        assert (first.visible);
        // The demo repository has an out-of-sync and an uninitialised submodule: two notices to ignore.
        int rounds = 0;
        while (first.visible && rounds < 3) {
            first.ignore_current ();
            rounds++;
        }
        assert (!first.visible);

        var second = new NoGit.ViewModels.SubmoduleSyncBannerViewModel (session, settings);
        assert (!second.visible);      // a second window on the same repository sees the same choices
        assert (session.banner_ignores.keys.size > 0);

        first.dispose_vm ();
        second.dispose_vm ();
        session.banner_ignores.keys.clear ();
        session.banner_ignores.uninit_paths.clear ();
    }

    /* Stage 11.4: a switch completes quickly on the demo repository (a loose guard, not the 150 ms target). */
    private static void test_switch_is_not_slow () {
        var win = open_log (repo_a ());
        int64 t0 = GLib.get_monotonic_time ();
        switch_to (win, repo_b ());
        int64 elapsed_us = GLib.get_monotonic_time () - t0;
        assert (elapsed_us < 2000000);
        win.close ();
        pump (50);
    }

    /* Review finding 1: closing the window while its switch is still opening releases the new session. */
    private static void test_close_during_slow_switch_releases_session () {
        var nav = Navigator.get_default ();
        var svc = nav.current_services ();
        var fake = svc.raw_backend as FakeGitBackend;
        assert (fake != null);
        // Windows left by earlier cases would keep their repositories open; start from none.
        var leftovers = new Gee.ArrayList<Gtk.Window> ();
        foreach (var w in make_test_app ("dev.nogit.NoGit.RepositorySwitchTest").get_windows ()) {
            leftovers.add (w);
        }
        foreach (var w in leftovers) {
            w.close ();
        }
        pump (100);
        var win = open_log (repo_a ());
        uint old_grace = svc.sessions.release_grace_ms;
        svc.sessions.release_grace_ms = 0;
        fake.set_delay ("open", 400);

        bool done = false;
        nav.switch_repository.begin (win, GLib.File.new_for_path (repo_b ()), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.Error e) {
            }
            done = true;
        });
        win.close ();
        pump_until (() => done);
        pump (100);

        var left = svc.sessions.lookup (repo_b ());
        assert (left == null || left.closed);   // no session stays open for a window that is gone
        fake.set_delay ("open", 0);
        svc.sessions.release_grace_ms = old_grace;
    }

    /* Review finding 2: the latest click wins when two switches are in flight. */
    private static void test_latest_switch_wins () {
        var nav = Navigator.get_default ();
        var svc = nav.current_services ();
        var fake = svc.raw_backend as FakeGitBackend;
        var win = open_log (repo_a ());
        fake.set_delay ("open", 300);

        int finished = 0;
        nav.switch_repository.begin (win, GLib.File.new_for_path (repo_b ()), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.Error e) {
            }
            finished++;
        });
        nav.switch_repository.begin (win, GLib.File.new_for_path (repo_a ()), make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), (o, res) => {
            try {
                nav.switch_repository.end (res);
            } catch (GLib.Error e) {
            }
            finished++;
        });
        pump_until (() => finished == 2);
        pump (150);
        assert (shown_path (win) == repo_a ());   // the second request (A) is the last one
        fake.set_delay ("open", 0);
        win.close ();
        pump (50);
    }

    /* The UI tree row for `path` in a window's Repositories panel, or null when it isn't shown. */
    private static Gtk.TreeListRow? ui_tree_row (Gtk.Window win, string path) {
        var list = builder_or_fail (win).get_object ("log_repos_list") as Gtk.ListView;
        assert (list != null);
        var tree = list.get_data<Gtk.TreeListModel> ("nogit-repo-tree-model");
        assert (tree != null);
        for (uint i = 0; i < tree.get_n_items (); i++) {
            var trow = tree.get_item (i) as Gtk.TreeListRow;
            var row = trow != null ? trow.get_item () as RepoTreeRow : null;
            if (row != null && !row.is_placeholder && row.kind != RepoTreeRowKind.GROUP && row.path == path) {
                return trow;
            }
        }
        return null;
    }

    /*
     * Switching to a submodule and back keeps the panel's tree as the user left it: the expanded
     * submodule stays expanded, and the path to the current submodule is open (user report).
     */
    private static void test_panel_expansion_survives_submodule_switch () {
        string core = Path.build_filename (repo_a (), "libs", "core");
        string nested = Path.build_filename (core, "third-party");
        var win = open_log (repo_a ());
        pump_until (() => ui_tree_row (win, core) != null);
        var core_row = ui_tree_row (win, core);
        assert (core_row != null);
        core_row.set_expanded (true);                 // the user opens libs/core
        pump (100);
        assert (ui_tree_row (win, nested) != null);   // its nested submodule is shown

        // As on a real machine: the parent's submodule list is not cached yet when the window
        // switches, so its rows arrive after the tree is built.
        var svc = Navigator.get_default ().current_services ();
        var fake = svc.raw_backend as FakeGitBackend;
        var cached = svc.summary_cache.get_or_create (repo_a ());
        cached.submodules = null;
        cached.submodules_loaded = false;
        fake.set_delay ("submodules", 300);

        switch_to (win, core);                        // show the submodule in this window
        pump_until (() => ui_tree_row (win, nested) != null, 3000);
        pump (200);
        var parent_ui = ui_tree_row (win, repo_a ());
        var core_ui = ui_tree_row (win, core);
        assert (parent_ui != null && parent_ui.get_expanded ());
        assert (core_ui != null && core_ui.get_expanded ());
        assert (ui_tree_row (win, nested) != null);

        // From submodule to nested submodule, then to a sibling submodule: libs/core stays open.
        string ui_sub = Path.build_filename (repo_a (), "libs", "ui");
        switch_to (win, nested);
        pump (300);
        var parent_n = ui_tree_row (win, repo_a ());
        var core_n = ui_tree_row (win, core);
        assert (parent_n != null && parent_n.get_expanded ());
        assert (core_n != null && core_n.get_expanded ());
        assert (ui_tree_row (win, nested) != null);   // the current (nested) submodule is visible
        switch_to (win, ui_sub);
        pump (300);
        var core_s = ui_tree_row (win, core);
        assert (core_s != null && core_s.get_expanded ());

        switch_to (win, repo_a ());                   // and back to the parent
        pump_until (() => ui_tree_row (win, nested) != null, 3000);
        pump (200);
        var core_back = ui_tree_row (win, core);
        assert (core_back != null && core_back.get_expanded ());
        fake.set_delay ("submodules", 0);
        win.close ();
        pump (50);
    }

    /*
     * Opening a repository from an empty main window switches the same window in place; a failed
     * open keeps the window empty and shows an error dialog.
     */
    private static void test_open_from_empty_main_window () {
        var nav = Navigator.get_default ();
        var svc = nav.current_services ();
        Gtk.Window win;
        try {
            win = nav.build_window_for ("standard_history", make_test_app ("dev.nogit.NoGit.RepositorySwitchTest"), new ViewContext (svc, null, false));
        } catch (GLib.Error e) {
            error ("build empty main window failed: %s", e.message);
        }
        win.present ();
        pump (100);
        assert (count_screen_of_window (win) == "standard_history");
        var v_before = View.for_window (win);
        assert (v_before != null && v_before.context != null && v_before.context.session == null);
        assert (win.get_title () == "NoGit");

        Gtk.Window? err_dlg = null;
        string err_title = "";
        NoGit.UI.ErrorPresenter.set_test_hook ((pres, dlg) => {
            err_title = pres.title;
            err_dlg = dlg;
        });
        Navigator.test_fail_next_load = true;
        bool fail_done = false;
        NoGit.UI.RepositoryActions.open_path.begin (win, repo_b (), svc, false, (o, r) => {
            NoGit.UI.RepositoryActions.open_path.end (r);
            fail_done = true;
        });
        pump_until (() => fail_done);
        Navigator.test_fail_next_load = false;
        NoGit.UI.ErrorPresenter.set_test_hook (null);
        assert (err_dlg != null && err_title != "");
        err_dlg.close ();
        pump (50);
        var v_still = View.for_window (win);
        assert (v_still != null && v_still.context != null && v_still.context.session == null);

        bool done = false;
        NoGit.UI.RepositoryActions.open_path.begin (win, repo_b (), svc, false, (o, r) => {
            NoGit.UI.RepositoryActions.open_path.end (r);
            done = true;
        });
        pump_until (() => done && find_window_showing (repo_b ()) != null);
        assert (find_window_showing (repo_b ()) == win);
        var v_after = View.for_window (win);
        assert (v_after != null && v_after.context != null && v_after.context.session != null);
        win.close ();
        pump (50);
    }

    /* Stage 12: Repository → Add Group… creates a top-level group in the registry. */
    private static void test_add_group_creates_group () {
        var svc = Navigator.get_default ().current_services ();
        int before = (int) svc.registry.groups.get_n_items ();
        NoGit.UI.InputDialogView.set_test_handler ((ivm) => {
            ivm.value = "Stage 12 group";
            return true;
        });
        NoGit.UI.RepositoryActions.add_group (null, svc);
        pump_until (() => svc.registry.groups.get_n_items () > before);
        NoGit.UI.InputDialogView.set_test_handler (null);
        assert (svc.registry.groups.get_n_items () == before + 1);
        var last = (NoGit.Services.RepositoryGroup) svc.registry.groups.get_item (svc.registry.groups.get_n_items () - 1);
        assert (last.name == "Stage 12 group");
    }

    private static GLib.MenuModel? find_move_to_submenu (GLib.MenuModel root) {
        for (int i = 0; i < root.get_n_items (); i++) {
            var sec = root.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null) {
                var sub = find_move_to_submenu (sec);
                if (sub != null) {
                    return sub;
                }
            }
            string? lbl = null;
            root.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl);
            if (lbl == "Move to") {
                return root.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            }
        }
        return null;
    }

    private static Gee.ArrayList<string> menu_labels (GLib.MenuModel menu) {
        var labels = new Gee.ArrayList<string> ();
        for (int i = 0; i < menu.get_n_items (); i++) {
            string? lbl = null;
            menu.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl);
            if (lbl != null) {
                labels.add (lbl);
            }
        }
        return labels;
    }

    private static void test_repositories_panel_move_to_and_top_drop () {
        var svc = Navigator.get_default ().current_services ();
        string canon_a = NoGit.Core.PathUtil.canonical_path (repo_a ());
        var orig_entry = svc.registry.find_by_path (repo_a ());
        string? orig_gid = orig_entry != null ? orig_entry.group_id : null;

        var g1 = svc.registry.create_group ("client_x");
        var g2 = svc.registry.create_group ("DestGroup");

        var win = open_log (repo_a ());
        var b = builder_or_fail (win);
        var list = b.get_object ("log_repos_list") as Gtk.ListView;
        var top_rev = b.get_object ("log_repos_top_drop_revealer") as Gtk.Revealer;
        var top_drop = b.get_object ("log_repos_top_drop") as Gtk.Box;
        var main_view = View.for_window (win) as MainWindowView;
        assert (list != null && top_rev != null && top_drop != null && main_view != null && main_view.repositories_vm != null);
        var vm = main_view.repositories_vm;
        var tree = list.get_data<Gtk.TreeListModel> ("nogit-repo-tree-model");
        assert (tree != null);

        // Ensure repo_a starts at Top Level for deterministic checks.
        svc.registry.move_repository (repo_a (), null);
        pump (50);
        assert (!top_rev.get_reveal_child () && !top_rev.get_can_target ());
        // The strip sits below the list, not over it, so no row can hide under it.
        assert (top_rev.get_parent () is Gtk.Box);

        // Top-level row drag keeps revealer hidden; grouped row drag shows revealer & enables targeting.
        vm.active_drag_node_key = "repo:%s".printf (canon_a);
        assert (!top_rev.get_reveal_child () && !top_rev.get_can_target ());
        vm.active_drag_node_key = "grp:%s".printf (g1.id);
        assert (!top_rev.get_reveal_child () && !top_rev.get_can_target ());
        vm.active_drag_node_key = null;

        // Context menu "Move to" for top-level repo escapes underscores and omits "Top Level".
        var menu = new GLib.Menu ();
        var repo_row = vm.find_row ("repo:%s".printf (canon_a));
        assert (repo_row != null);
        PanelRows.populate_repo_context_menu (menu, vm, repo_row);
        var repo_sub = find_move_to_submenu (menu);
        assert (repo_sub != null);
        var repo_labels = menu_labels (repo_sub);
        assert (!("Top Level" in repo_labels));
        assert ("client__x" in repo_labels);
        assert ("DestGroup" in repo_labels);

        // Activate repopanel.move_to to move repo_a into g1 ("client_x").
        list.activate_action_variant ("repopanel.move_to", new GLib.Variant.tuple ({
            new GLib.Variant.string ("repo:%s".printf (canon_a)),
            new GLib.Variant.string (g1.id)
        }));
        pump (50);
        assert (svc.registry.find_by_path (repo_a ()).group_id == g1.id);
        assert (ui_tree_row (win, repo_a ()) != null);

        // Dragging a grouped repository reveals the Top-Level drop strip.
        vm.active_drag_node_key = "repo:%s".printf (canon_a);
        assert (top_rev.get_reveal_child () && top_rev.get_can_target ());
        vm.active_drag_node_key = null;
        assert (!top_rev.get_reveal_child () && !top_rev.get_can_target ());

        // Context menu for grouped repo now includes "Top Level" and excludes current parent ("client__x").
        repo_row = vm.find_row ("repo:%s".printf (canon_a));
        PanelRows.populate_repo_context_menu (menu, vm, repo_row);
        repo_sub = find_move_to_submenu (menu);
        assert (repo_sub != null);
        repo_labels = menu_labels (repo_sub);
        assert ("Top Level" in repo_labels);
        assert (!("client__x" in repo_labels));
        assert ("DestGroup" in repo_labels);

        // Move group g1 into g2 via repopanel.move_to.
        list.activate_action_variant ("repopanel.move_to", new GLib.Variant.tuple ({
            new GLib.Variant.string ("grp:%s".printf (g1.id)),
            new GLib.Variant.string (g2.id)
        }));
        pump (50);
        assert (g1.parent_id == g2.id);

        // Dragging a nested group reveals the Top-Level drop strip.
        vm.active_drag_node_key = "grp:%s".printf (g1.id);
        assert (top_rev.get_reveal_child () && top_rev.get_can_target ());
        vm.active_drag_node_key = null;

        // Context menu for g2 excludes g2 and its descendant g1; context menu for g1 has "Top Level".
        var g2_row = vm.find_row ("grp:%s".printf (g2.id));
        PanelRows.populate_repo_context_menu (menu, vm, g2_row);
        var g2_sub = find_move_to_submenu (menu);
        if (g2_sub != null) {
            var g2_labels = menu_labels (g2_sub);
            assert (!("DestGroup" in g2_labels));
            assert (!("client__x" in g2_labels));
            assert (!("DestGroup / client__x" in g2_labels));
        }

        var g1_row = vm.find_row ("grp:%s".printf (g1.id));
        PanelRows.populate_repo_context_menu (menu, vm, g1_row);
        var g1_sub = find_move_to_submenu (menu);
        assert (g1_sub != null);
        assert ("Top Level" in menu_labels (g1_sub));

        // Move g1 and repo_a back to Top Level via repopanel.move_to.
        list.activate_action_variant ("repopanel.move_to", new GLib.Variant.tuple ({
            new GLib.Variant.string ("grp:%s".printf (g1.id)),
            new GLib.Variant.string ("")
        }));
        list.activate_action_variant ("repopanel.move_to", new GLib.Variant.tuple ({
            new GLib.Variant.string ("repo:%s".printf (canon_a)),
            new GLib.Variant.string ("")
        }));
        pump (50);
        assert (g1.parent_id == null);
        assert (svc.registry.find_by_path (repo_a ()).group_id == null);

        // Restore registry state.
        svc.registry.move_repository (repo_a (), orig_gid);
        svc.registry.remove_group (g1.id);
        svc.registry.remove_group (g2.id);
        win.close ();
        pump (50);
    }

    private static Gee.ArrayList<string> all_menu_labels (GLib.MenuModel menu) {
        var labels = new Gee.ArrayList<string> ();
        for (int i = 0; i < menu.get_n_items (); i++) {
            string? lbl = null;
            menu.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out lbl);
            if (lbl != null) {
                labels.add (lbl);
            }
            var sec = menu.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null) {
                labels.add_all (all_menu_labels (sec));
            }
        }
        return labels;
    }

    /* Worktrees under the repository in the panel: rows on screen, menus, the grouping toggle. */
    private static void test_repositories_panel_worktrees () {
        var win = open_log (repo_a ());
        var b = builder_or_fail (win);
        var main_view = View.for_window (win) as MainWindowView;
        assert (main_view != null && main_view.repositories_vm != null);
        var vm = main_view.repositories_vm;
        var session = main_view.context.session;
        var fake = (FakeGitBackend) main_view.context.services.raw_backend;
        string wt_path = "/demo/features-odyssey-panel";

        NoGit.Services.OpOutcome? added = null;
        session.operations.worktree_add.begin (
            new NoGit.Git.WorktreeAddRequest.new_branch (File.new_for_path (wt_path), "panel-wt"), null, "teal", false,
            (o, r) => { added = session.operations.worktree_add.end (r); });
        pump_until (() => added != null);
        assert (added.ok);
        pump_until (() => vm.home_row () != null && vm.home_row ().worktree_count == 2);
        pump (100);

        // Rows on screen: the worktrees under the repository, then "New worktree…".
        var wt_trow = ui_tree_row (win, wt_path);
        assert (wt_trow != null);
        var wt_row = (RepoTreeRow) wt_trow.get_item ();
        assert (wt_row.kind == RepoTreeRowKind.WORKTREE && wt_row.label == "panel-wt" && wt_row.worktree.color == "teal");
        assert (ui_tree_row (win, repo_a ()) != null);

        // The window's own worktrees get the Worktrees panel's menu.
        var menu = new GLib.Menu ();
        PanelRows.populate_repo_context_menu (menu, vm, wt_row);
        var labels = all_menu_labels (menu);
        foreach (unowned string want in new string[] { "Switch Here", "Open in New Window", "Reveal in File Manager",
                                                       "Rename / Move…", "Change Color", "Lock…", "Remove Worktree…" }) {
            if (!(want in labels)) {
                error ("worktree menu lacks %s: %s", want, string.joinv (", ", labels.to_array ()));
            }
        }
        PanelRows.populate_repo_context_menu (menu, vm, vm.home_row ());
        labels = all_menu_labels (menu);
        assert ("New Worktree…" in labels && !("Open" in labels));
        var new_row = vm.find_row ("wtnew:%s".printf (NoGit.Core.PathUtil.canonical_path (repo_a ())));
        assert (new_row != null);
        PanelRows.populate_repo_context_menu (menu, vm, new_row);
        assert ("New Worktree…" in all_menu_labels (menu));

        // The toggle: off shows no worktree rows and saves the setting; on brings them back.
        var toggle = b.get_object ("log_repos_group_wt") as Gtk.ToggleButton;
        assert (toggle != null && toggle.active && vm.group_by_worktree);
        toggle.active = false;
        pump (50);
        assert (!vm.group_by_worktree && !main_view.context.services.settings.repos_group_by_worktree);
        assert (ui_tree_row (win, wt_path) == null);
        toggle.active = true;
        pump (50);
        assert (vm.group_by_worktree && ui_tree_row (win, wt_path) != null);

        // Leave the demo repository with only its main worktree (shared by the tests).
        var keep = new Gee.ArrayList<NoGit.Core.WorktreeInfo> ();
        foreach (var w in fake.primary_state.worktrees) {
            if (w.is_main) {
                keep.add (w);
            }
        }
        fake.primary_state.worktrees.clear ();
        fake.primary_state.worktrees.add_all (keep);
        for (int i = fake.primary_state.refs.size - 1; i >= 0; i--) {
            if (fake.primary_state.refs[i].full_name == "refs/heads/panel-wt") {
                fake.primary_state.refs.remove_at (i);
            }
        }
        bool refreshed = false;
        session.worktrees.refresh.begin ((o, r) => { session.worktrees.refresh.end (r); refreshed = true; });
        pump_until (() => refreshed);
        assert (vm.home_row ().worktree_count == 0 && ui_tree_row (win, wt_path) == null);
        win.close ();
        pump (50);
    }

    /*
     * Opening a window scrolls the Repositories panel to the window's repository when the list is
     * longer than the panel (user request): the current row starts out of view, at the bottom.
     */
    private static void test_repositories_panel_scrolls_to_current () {
        var svc = Navigator.get_default ().current_services ();
        var fillers = new Gee.ArrayList<string> ();
        for (int i = 0; i < 60; i++) {
            string p = "/nonexistent/nogit-scroll-test/filler-%02d".printf (i);
            svc.registry.add (p);
            fillers.add (p);
        }
        // Put the window's repository after all fillers.
        var entry = svc.registry.find_by_path (repo_a ());
        string? gid = entry != null ? entry.group_id : null;
        svc.registry.remove (repo_a ());
        svc.registry.add (repo_a (), null, null);

        var win = open_log (repo_a ());
        var list = builder_or_fail (win).get_object ("log_repos_list") as Gtk.ListView;
        assert (list != null);
        var vadj = list.get_vadjustment ();
        assert (vadj != null);
        pump_until (() => vadj.get_value () > 0, 2000);
        assert (vadj.get_upper () > vadj.get_page_size ());   // the list overflows
        assert (vadj.get_value () > 0);                        // and was scrolled down to the row

        win.close ();
        pump (50);
        foreach (string p in fillers) {
            svc.registry.remove (p);
        }
        if (gid != null) {
            svc.registry.add (repo_a (), null, gid);
        }
    }

    private static string? count_screen_of_window (Gtk.Window w) {
        var v = View.for_window (w);
        return v != null ? v.screen_id : null;
    }

    private static Gtk.Window? find_window_showing (string path) {
        string want = NoGit.Core.PathUtil.canonical_path (path);
        foreach (var w in Gtk.Window.list_toplevels ()) {
            var v = View.for_window (w);
            if (v == null || v.context == null || v.context.session == null) {
                continue;
            }
            var root = v.context.session.info.work_tree ?? v.context.session.info.git_dir;
            if (root.get_path () != null && NoGit.Core.PathUtil.canonical_path (root.get_path ()) == want) {
                return w;
            }
        }
        return null;
    }

    public static int main (string[] args) {
        Gtk.init ();
        Test.init (ref args);
        Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
        // Dock layouts go to a temporary folder, never the user's saved layouts.
        try {
            string layout_dir = DirUtils.make_tmp ("nogit-switch-layout-XXXXXX");
            Environment.set_variable ("NOGIT_LAYOUT_DIR", layout_dir, true);
            Environment.set_variable ("NOGIT_LOG_LAYOUT_PATH", Path.build_filename (layout_dir, "log_layout.json"), true);
        } catch (GLib.FileError e) {
            error ("layout temp dir failed: %s", e.message);
        }
        Test.add_func ("/repository_switching/same_window_new_repository", test_switch_keeps_window_and_changes_repository);
        Test.add_func ("/repository_switching/same_repository_no_op", test_switch_to_same_repository_is_a_no_op);
        Test.add_func ("/repository_switching/refused_with_modal_dialog", test_switch_refused_while_dialog_open);
        Test.add_func ("/repository_switching/twenty_switches_no_residue", test_twenty_switches_leave_no_residue);
        Test.add_func ("/repository_switching/agents_page_rebinds_after_switch", test_agents_page_rebinds_after_switch);
        Test.add_func ("/repository_switching/switches_leave_no_settings_handlers", test_switches_leave_no_settings_handlers);
        Test.add_func ("/repository_switching/entry_point_carry_over_and_amend_guard", test_entry_point_carries_state_and_guards_amend);
        Test.add_func ("/repository_switching/entry_point_new_window", test_entry_point_new_window);
        Test.add_func ("/repository_switching/standard_amend_guard", test_standard_amend_guard);
        Test.add_func ("/repository_switching/panel_and_switcher", test_panel_and_switcher_entry_points);
        Test.add_func ("/repository_switching/open_from_main_window_switches_in_place", test_open_from_main_window_switches_in_place);
        Test.add_func ("/repository_switching/tool_titles_name_repository", test_tool_titles_name_repository);
        Test.add_func ("/repository_switching/open_from_empty_main_window", test_open_from_empty_main_window);
        Test.add_func ("/repository_switching/add_group", test_add_group_creates_group);
        Test.add_func ("/repository_switching/repositories_panel_move_to_and_top_drop", test_repositories_panel_move_to_and_top_drop);
        Test.add_func ("/repository_switching/wizard_close_button_completes", test_wizard_close_button_completes);
        Test.add_func ("/repository_switching/startup_decisions", test_startup_decisions);
        Test.add_func ("/repository_switching/rollback_after_scripted_load_failure", test_rollback_after_scripted_load_failure);
        Test.add_func ("/repository_switching/dock_layout_survives_switch", test_dock_layout_survives_switch);
        Test.add_func ("/repository_switching/commit_draft_round_trip", test_commit_draft_round_trip);
        Test.add_func ("/repository_switching/running_job_blocks_switch", test_running_job_blocks_switch);
        Test.add_func ("/repository_switching/banner_ignores_shared_per_session", test_banner_ignores_shared_per_session);
        Test.add_func ("/repository_switching/switch_is_not_slow", test_switch_is_not_slow);
        Test.add_func ("/repository_switching/close_during_slow_switch_releases_session", test_close_during_slow_switch_releases_session);
        Test.add_func ("/repository_switching/latest_switch_wins", test_latest_switch_wins);
        Test.add_func ("/repository_switching/panel_expansion_survives_submodule_switch", test_panel_expansion_survives_submodule_switch);
        Test.add_func ("/repository_switching/repositories_panel_worktrees", test_repositories_panel_worktrees);
        Test.add_func ("/repository_switching/type_switch_same_window", test_type_switch_same_window);
        Test.add_func ("/repository_switching/type_switch_standard_page_round_trip", test_type_switch_standard_page_round_trip);
        Test.add_func ("/repository_switching/type_switch_filter_round_trip", test_type_switch_filter_round_trip);
        Test.add_func ("/repository_switching/type_switch_rollback", test_type_switch_rollback);
        Test.add_func ("/repository_switching/type_switch_then_repository_switch", test_type_switch_then_repository_switch);
        Test.add_func ("/repository_switching/type_new_window_opens_second", test_type_new_window_opens_second);
        Test.add_func ("/repository_switching/type_switch_guard_blocks_without_new_window", test_type_switch_guard_blocks_without_new_window);
        Test.add_func ("/repository_switching/repositories_panel_scrolls_to_current", test_repositories_panel_scrolls_to_current);
        return Test.run ();
    }
}
