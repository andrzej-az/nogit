using NoGit.Core;
using NoGit.Services;
using NoGit.Fixtures;
using NoGit.ViewModels;

namespace NoGitTests {

    private static CommitFileItem item_at (CommitDialogViewModel vm, uint i) {
        return (CommitFileItem) vm.files.get_item (i);
    }

    /* Regression: in Local Changes mode a file changed only in the index (e.g. newly added)
       showed as "unmodified" (so the view drew the modified icon) instead of its index status. */
    private static void test_commit_dialog_local_mode_uses_index_status () {
        var local = new Gee.ArrayList<StatusEntry> ();
        local.add (new StatusEntry ("new.txt", null, FileStatus.ADDED, FileStatus.UNMODIFIED));
        local.add (new StatusEntry ("src/mod.txt", null, FileStatus.UNMODIFIED, FileStatus.MODIFIED));
        local.add (new StatusEntry ("both.txt", null, FileStatus.ADDED, FileStatus.MODIFIED));
        var staged = new Gee.ArrayList<StatusEntry> ();
        staged.add (local.get (0));
        staged.add (local.get (2));

        var vm = new CommitDialogViewModel (local, staged);
        assert (vm.files.get_n_items () == 3);
        assert (item_at (vm, 0).status == FileStatus.ADDED);
        assert (item_at (vm, 1).status == FileStatus.MODIFIED);
        assert (item_at (vm, 1).name == "mod.txt" && item_at (vm, 1).relative_dir == "src");
        assert (item_at (vm, 2).status == FileStatus.MODIFIED);
        assert (vm.summary_text == "3 files (~3)");

        vm.staged_mode = true;
        assert (vm.files.get_n_items () == 2);
        assert (item_at (vm, 0).status == FileStatus.ADDED);
        assert (item_at (vm, 1).status == FileStatus.ADDED);

        vm.message = "msg";
        assert (vm.can_commit);
        vm.set_all_checked (false);
        assert (!vm.can_commit && vm.summary_text == "0 of 2 files selected");
        vm.dispose_vm ();
    }

    private static AppServices demo_like_services () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new FakeGitBackend (), settings, null, 0, false, false);
        var orbital = services.registry.create_group ("Orbital Systems");
        var e1 = services.registry.add ("/demo/features-odyssey", "features-odyssey", orbital.id);
        services.registry.set_favorite (e1, true);
        services.registry.add ("/demo/odyssey", "odyssey", orbital.id);
        services.registry.add ("/demo/ground-control-ui", "ground-control-ui", null);
        return services;
    }

    private static void test_format_helpers () {
        var now = new GLib.DateTime.local (2026, 12, 3, 15, 0, 0);
        assert (Format.relative_date (new GLib.DateTime.local (2026, 12, 3, 14, 22, 0), now) == "Today 14:22");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 12, 2, 9, 5, 0), now) == "Yesterday 09:05");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 11, 30, 9, 5, 0), now) == "3d ago");
        assert (Format.relative_date (new GLib.DateTime.local (2026, 11, 12, 9, 5, 0), now) == "12 Nov");
        assert (Format.relative_date (new GLib.DateTime.local (2024, 11, 12, 9, 5, 0), now) == "12 Nov 2024");
        assert (Format.initials ("Maya Singh") == "MS");
        assert (Format.initials ("maya") == "M");
        assert (Format.initials ("") == "?");
        assert (Format.ahead_behind (3, 1) == "+3-1");
        assert (Format.ahead_behind (2, 0) == "+2");
        assert (Format.ahead_behind (0, 2) == "-2");
        assert (Format.ahead_behind (0, 0) == "");
        assert (Format.file_state (FileStatus.ADDED) == "added");
        assert (Format.file_state (FileStatus.UNMERGED) == "conflict");
        assert (Format.change_summary (0) == "Clean");
        assert (Format.change_summary (1) == "1 uncommitted change");
        assert (Format.display_path (GLib.Environment.get_home_dir () + "/x") == "~/x");
    }

    private static void pump_until (owned LoopCondition cond, uint timeout_ms = 3000) {
        int64 deadline = GLib.get_monotonic_time () + (int64) timeout_ms * 1000;
        var ctx = GLib.MainContext.default ();
        while (!cond () && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
    }

    public delegate bool LoopCondition ();

    private static void test_welcome_wizard () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        assert (!settings.first_run_completed);
        var vm = new WelcomeWizardViewModel (settings);
        assert (vm.style == MainWindowStyle.STANDARD && vm.theme_index == 0);
        bool finished = false;
        vm.finished.connect (() => { finished = true; });
        vm.style = MainWindowStyle.LOG;
        vm.theme_index = 2;
        vm.actions.activate_action ("finish", null);
        assert (finished);
        assert (settings.first_run_completed);
        assert (settings.main_window_style == MainWindowStyle.LOG);
        assert (settings.window_theme == "system");
        assert (MainWindowStyle.LOG.screen_id () == "log_window");
    }

    private static void test_repo_selection () {
        var services = demo_like_services ();
        var vm = new RepoSelectionViewModel (services);
        // Groups: All, Favorites, Orbital Systems — with counts.
        assert (vm.groups.get_n_items () == 3);
        assert (((RepoGroupRow) vm.groups.get_item (0)).count == 3);
        assert (((RepoGroupRow) vm.groups.get_item (1)).count == 1);
        assert (((RepoGroupRow) vm.groups.get_item (2)).count == 2);
        assert (vm.repositories.get_n_items () == 3);
        assert (vm.selected != null && vm.can_open);

        // Summaries load lazily from the backend (per-repository answers of the fake backend).
        pump_until (() => {
            for (uint i = 0; i < vm.repositories.get_n_items (); i++) {
                if (!((RepoRow) vm.repositories.get_item (i)).summary_loaded) return false;
            }
            return true;
        });
        var odyssey = (RepoRow) vm.repositories.get_item (1);
        assert (odyssey.name == "odyssey" && odyssey.branch == "develop" && odyssey.summary == "Clean");
        var ground = (RepoRow) vm.repositories.get_item (2);
        assert (ground.ahead_behind == "-2");
        var main_repo = (RepoRow) vm.repositories.get_item (0);
        assert (main_repo.summary.has_suffix ("uncommitted changes"));

        // Group filter, text filter.
        vm.selected_group = 1;
        assert (vm.repositories.get_n_items () == 1);
        vm.selected_group = 0;
        vm.filter_text = "GROUND";
        assert (vm.repositories.get_n_items () == 1 && vm.selected == ground);
        vm.filter_text = "";

        // Favourite toggling updates counts and the entry.
        vm.selected = odyssey;
        vm.actions.activate_action ("toggle_favorite", null);
        assert (odyssey.favorite && odyssey.entry.favorite);
        assert (((RepoGroupRow) vm.groups.get_item (1)).count == 2);

        // Open emits the path and records it as opened.
        string? opened = null;
        vm.open_requested.connect ((p) => { opened = p; });
        vm.actions.activate_action ("open", null);
        assert (opened == "/demo/odyssey");
        assert (odyssey.entry.last_opened != null);

        // Removing updates the list.
        vm.actions.activate_action ("remove", null);
        assert (vm.repositories.get_n_items () == 2);
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static RepositorySession open_demo_session (AppServices services) {
        RepositorySession? session = null;
        bool done = false;
        services.open_repository.begin (GLib.File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try {
                session = services.open_repository.end (r);
            } catch (GLib.Error e) {
                error (e.message);
            }
            done = true;
        });
        pump_until (() => done);
        bool loaded = false;
        session.refresh_now.begin (RefreshScope.ALL, (o, r) => { session.refresh_now.end (r); loaded = true; });
        pump_until (() => loaded);
        return session;
    }

    private static void test_branches_panel () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new BranchesPanelViewModel (session);
        assert (vm.local_branches.get_n_items () == 4);
        var head = (BranchRow) vm.local_branches.get_item (0);
        assert (head.is_head && vm.head_position == 0);
        assert (head.display_name == "▶ feature/2284-keyboard-command-shortcuts");
        assert (head.ahead_behind == "+3-1" && head.tracking_text == "");
        var develop = (BranchRow) vm.local_branches.get_item (1);
        assert (develop.name == "develop" && develop.tracking_text == "= origin" && develop.ahead_behind == "");
        assert (vm.remote_branches.get_n_items () == 5);
        assert (vm.tags.get_n_items () == 5);
        assert (vm.stashes.get_n_items () == 2);

        int visibility_changes = 0;
        vm.graph_visibility_changed.connect (() => { visibility_changes++; });
        develop.visible_in_graph = false;
        assert (visibility_changes == 1 && vm.hidden_branches ().contains ("refs/heads/develop"));
        // Hidden state survives a rebuild (refs refreshed).
        session.request_refresh (RefreshScope.REFS);
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        pump_until (() => refreshed);
        var develop_again = (BranchRow) vm.local_branches.get_item (1);
        assert (!develop_again.visible_in_graph);
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_repositories_panel () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new RepositoriesPanelViewModel (services, session);
        var current = (RepoListRow) vm.repositories.get_item (0);
        assert (current.is_current && current.name == "features-odyssey");
        assert (current.branch == "feature/2284-keyboard-command-shortcuts");
        // The current repository is not listed twice; the others follow.
        assert (vm.repositories.get_n_items () == 3);
        string? requested = null;
        vm.open_requested.connect ((p) => { requested = p; });
        vm.activate (0);
        assert (requested == null);
        vm.activate (1);
        assert (requested != null && requested != current.path);
        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_graph_panel () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var fake = (FakeGitBackend) services.raw_backend;
        var vm = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !vm.loading && vm.row_count > 0);
        int total = vm.row_count;
        assert (total >= 10 && vm.commit_count == total);
        assert (vm.head_row () == 0 && vm.selected_index == 0);
        assert (vm.max_lanes >= 2);
        // Every row has a graph row for the same commit.
        for (int i = 0; i < total; i++) {
            assert (Oid.equal (vm.commit_at (i).oid, vm.graph_at (i).oid));
        }
        string[] labels;
        string[] kinds;
        vm.pills_at (0, out labels, out kinds);
        assert (labels.length >= 2 && labels[0] == "▶ feature/2284-keyboard-command-shortcuts" && kinds[0] == "head");
        bool saw_other = false;
        foreach (var l in labels) {
            if (l == "review/keyboard-ready") saw_other = true;
        }
        assert (saw_other);

        // Text filter: subset, selection kept when it matches, lanes hidden.
        vm.selected_index = 2;
        string kept = vm.selected_commit.oid.hex;
        vm.filter_text = vm.commit_at (2).subject.substring (0, 12).up ();
        assert (vm.filter_active && vm.row_count >= 1 && vm.row_count < total);
        assert (vm.selected_commit.oid.hex == kept);
        vm.filter_text = "";
        assert (vm.row_count == total && vm.selected_commit.oid.hex == kept);

        // Hiding a branch reloads the walk; refs changes reload too and keep the selection.
        int calls = fake.log_calls;
        var hidden = new Gee.HashSet<string> ();
        hidden.add ("refs/heads/develop");
        vm.set_hidden_branches (hidden);
        pump_until (() => fake.log_calls > calls && !vm.loading);
        assert (fake.log_calls == calls + 1);
        assert (vm.selected_commit != null && vm.selected_commit.oid.hex == kept);
        vm.dispose_vm ();
        services.shutdown ();
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/viewmodels/graph_panel", test_graph_panel);
        Test.add_func ("/viewmodels/branches_panel", test_branches_panel);
        Test.add_func ("/viewmodels/repositories_panel", test_repositories_panel);
        Test.add_func ("/viewmodels/format_helpers", test_format_helpers);
        Test.add_func ("/viewmodels/welcome_wizard", test_welcome_wizard);
        Test.add_func ("/viewmodels/repo_selection", test_repo_selection);
        Test.add_func ("/viewmodels/commit_dialog_local_mode_uses_index_status",
            test_commit_dialog_local_mode_uses_index_status);
        return Test.run ();
    }
}
