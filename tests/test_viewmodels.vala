using NoGit.Core;
using NoGit.Git;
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

    private static void test_welcome_wizard_dismiss () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var vm = new WelcomeWizardViewModel (settings);
        bool finished = false;
        vm.finished.connect (() => { finished = true; });
        vm.style = MainWindowStyle.WORKING_TREE;
        vm.dismiss ();
        assert (vm.completed);
        assert (settings.first_run_completed);
        assert (settings.main_window_style == MainWindowStyle.WORKING_TREE);
        assert (!finished);  // dismiss opens nothing else
        vm.finish ();        // a later finish is a no-op
        assert (!finished);

        var revisit = new WelcomeWizardViewModel (settings, true);
        bool revisit_finished = false;
        revisit.finished.connect (() => { revisit_finished = true; });
        revisit.finish ();
        assert (revisit_finished && revisit.revisit);
    }

    private static void test_startup_plan_table () {
        // first_run, show_on_startup, has_last -> action
        // first_run_completed, has_last_repository -> action
        assert (StartupPlan.decide (false, true) == StartupAction.WIZARD);
        assert (StartupPlan.decide (false, false) == StartupAction.WIZARD);
        assert (StartupPlan.decide (true, true) == StartupAction.OPEN_LAST);
        assert (StartupPlan.decide (true, false) == StartupAction.EMPTY_MAIN_WINDOW);
    }

    private static void test_switch_guard_table () {
        // busy, network, title, amend dirty -> verdict
        assert (RepositorySwitchGuard.check ("r", false, false, null, false).kind == SwitchVerdictKind.OK);
        assert (RepositorySwitchGuard.check ("r", true, false, "Push", false).kind == SwitchVerdictKind.BLOCKED);
        assert (RepositorySwitchGuard.check ("r", false, true, "Fetch", true).kind == SwitchVerdictKind.BLOCKED);
        assert (RepositorySwitchGuard.check ("r", true, false, null, false).message.contains ("An operation"));
        assert (RepositorySwitchGuard.check ("r", false, false, null, true).kind == SwitchVerdictKind.CONFIRM);
        // A running job wins over an unsaved amend message: the switch is blocked, not confirmed.
        assert (RepositorySwitchGuard.check ("r", true, false, "Commit", true).kind == SwitchVerdictKind.BLOCKED);
    }

    private static void test_repository_switcher_vm () {
        var reg = new RepositoryRegistry (null, 0, true);
        var a = reg.add ("/t/alpha", "alpha");
        var b = reg.add ("/t/beta", "beta");
        var c = reg.add ("/t/gamma", "gamma");
        var now = new GLib.DateTime.now_utc ();
        a.last_opened = now;
        b.last_opened = now.add_seconds (-60);
        c.last_opened = now.add_seconds (-120);

        var recent = RepositorySwitcherViewModel.recent_for (reg, "/t/alpha");
        assert (recent.size == 2);
        assert (recent.get (0).path == "/t/beta");
        assert (recent.get (1).path == "/t/gamma");
        assert (RepositorySwitcherViewModel.recent_for (reg, "/t/alpha", 1).size == 1);

        assert (RepositorySwitcherViewModel.label_for ("odyssey", "main") == "odyssey \u00b7 main");
        assert (RepositorySwitcherViewModel.label_for ("odyssey", null) == "odyssey");
        assert (RepositorySwitcherViewModel.label_for ("odyssey", "") == "odyssey");
    }

    /* Review finding 5: an executable that failed the check is not saved when the wizard is dismissed. */
    private static void test_welcome_wizard_dismiss_skips_invalid_git () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        settings.git_path = "";
        var vm = new WelcomeWizardViewModel (settings);
        vm.git_path = "/nonexistent/nogit-review-git";
        bool checked = false;
        vm.check_git_async.begin (null, (o, res) => {
            vm.check_git_async.end (res);
            checked = true;
        });
        var ctx = GLib.MainContext.default ();
        int64 deadline = GLib.get_monotonic_time () + 5000000;
        while (!checked && GLib.get_monotonic_time () < deadline) {
            ctx.iteration (true);
        }
        assert (checked && !vm.git_valid);

        vm.style = MainWindowStyle.LOG;
        vm.dismiss ();
        assert (settings.git_path == "");                       // the bad path is not saved
        assert (settings.main_window_style == MainWindowStyle.LOG);  // the other choices are
        assert (settings.first_run_completed);
    }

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

    private static void test_branches_panel () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new BranchesPanelViewModel (session);
        assert (vm.local_branches.get_n_items () == 4);
        var head = (BranchRow) vm.local_branches.get_item (0);
        assert (head.is_head && vm.head_position == 0);
        assert (head.display_name == "▶ feature/2284-keyboard-command-shortcuts");
        // Counted from the sample graph: three own commits plus two merged from docs/thermal-readiness.
        assert (head.ahead_behind == "+5-1" && head.tracking_text == "");
        var develop = (BranchRow) vm.local_branches.get_item (1);
        assert (develop.name == "develop" && develop.tracking_text == "= origin" && develop.ahead_behind == "");
        assert (vm.remote_branches.get_n_items () == 5);
        assert (vm.tags.get_n_items () == 5);
        assert (vm.stashes.get_n_items () == 2);
        assert (vm.group_summaries.get_n_items () == 2);
        assert (((BranchGroupRow) vm.group_summaries.get_item (0)).label == "origin (5)");
        assert (((BranchGroupRow) vm.group_summaries.get_item (1)).label == "Tags (5)");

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
        ((FakeGitBackend) services.raw_backend).primary_state.seed_demo_submodules ();
        var session = open_demo_session (services);
        var vm = new RepositoriesPanelViewModel (services, session);
        assert (vm.root_items.get_n_items () == 2);
        var grp = (RepoTreeRow) vm.root_items.get_item (0);
        assert (grp.kind == RepoTreeRowKind.GROUP && grp.name == "Orbital Systems" && grp.expanded);
        assert (grp.children.get_n_items () == 2);
        var current = (RepoTreeRow) grp.children.get_item (0);
        assert (current.is_current && current.name == "features-odyssey");
        assert (current.label == "feature/2284-keyboard-command-shortcuts");
        // Seeded demo submodules: 4 total, 3 top-level with 1 nested under libs/core.
        assert (current.children.get_n_items () == 3);
        var core_sub = vm.find_submodule_row ("libs/core");
        assert (core_sub != null && core_sub.children.get_n_items () == 1 && core_sub.bold);
        var nested_tp = vm.find_submodule_row ("libs/core/third-party");
        assert (nested_tp != null && !nested_tp.uninitialised && nested_tp.label == "v2.8.0");
        var sdk_sub = vm.find_submodule_row ("vendor/sdk");
        assert (sdk_sub != null && sdk_sub.uninitialised && sdk_sub.label == "not initialised");
        var ui_sub = vm.find_submodule_row ("libs/ui");
        assert (ui_sub != null && ui_sub.out_of_sync);

        // Activate current repo -> no-op; another repo switches this window; Ctrl/new window opens one.
        string? requested = null;
        string? new_window_req = null;
        vm.switch_requested.connect ((p) => { requested = p; });
        vm.open_in_new_window_requested.connect ((p) => { new_window_req = p; });
        vm.activate_row (current);
        assert (requested == null);
        vm.activate_row (current, RepoOpenMode.NEW_WINDOW);   // the current repository is already here
        assert (new_window_req == null);
        var second = (RepoTreeRow) vm.root_items.get_item (1);
        vm.activate_row (second);
        assert (requested != null && requested != current.path);
        assert (new_window_req == null);
        vm.activate_row (second, RepoOpenMode.NEW_WINDOW);
        assert (new_window_req == second.path);

        // Descriptions name the state in words; a plain row has none.
        var desc_row = new RepoTreeRow (RepoTreeRowKind.REPOSITORY, "d", "d", "/x");
        assert (desc_row.accessible_description == "");
        var cur_row = new RepoTreeRow (RepoTreeRowKind.REPOSITORY, "d", "d", "/x", true);
        cur_row.bold = true;
        assert (cur_row.accessible_description == "Current repository, Uncommitted changes");

        // Nested groups.
        var root_grp = vm.create_group ("Apps");
        var sub_grp = vm.create_group ("Core", root_grp.id);
        assert (sub_grp.parent_id == root_grp.id);
        var root_grp_row = vm.find_row ("grp:%s".printf (root_grp.id));
        assert (root_grp_row != null && root_grp_row.children.get_n_items () == 1);

        // Filter keeps matching submodule with ancestor group & repo expanded.
        vm.filter_text = "third-party";
        assert (vm.root_items.get_n_items () == 1);
        var filtered_grp = (RepoTreeRow) vm.root_items.get_item (0);
        assert (filtered_grp.kind == RepoTreeRowKind.GROUP && filtered_grp.expanded);
        assert (filtered_grp.children.get_n_items () == 1);
        var filtered_cur = (RepoTreeRow) filtered_grp.children.get_item (0);
        assert (filtered_cur.is_current && filtered_cur.expanded);
        assert (filtered_cur.children.get_n_items () == 1);
        var filtered_core = (RepoTreeRow) filtered_cur.children.get_item (0);
        assert (filtered_core.submodule_path == "libs/core" && filtered_core.children.get_n_items () == 1);
        vm.filter_text = "";
        assert (vm.root_items.get_n_items () >= 3);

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
        assert (vm.has_working_tree_row);
        assert (total >= 11 && vm.commit_count == total - 1);
        assert (vm.head_row () == 1 && vm.selected_index == 1);
        assert (vm.max_lanes >= 2);
        // Every row has a graph row (Working Tree placeholder at 0, real commits from 1).
        assert (vm.is_working_tree_at (0) && vm.commit_at (0) == null);
        assert (vm.graph_at (0).oid.hex == vm.working_tree_oid_hex);
        for (int i = 1; i < total; i++) {
            assert (Oid.equal (vm.commit_at (i).oid, vm.graph_at (i).oid));
        }
        string[] labels;
        string[] kinds;
        vm.pills_at (vm.head_row (), out labels, out kinds);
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

        // Go-to-commit: loaded hit selects row, unknown OID returns NOT_IN_HISTORY,
        // and cancel_search resolves a suspended search while log is still loading.
        var target_commit = vm.commit_at (3);
        assert (target_commit != null);
        GoToCommitOutcome? hit_out = null;
        vm.go_to_commit_async.begin (target_commit.oid, null, (o, r) => {
            hit_out = vm.go_to_commit_async.end (r);
        });
        pump_until (() => hit_out != null);
        assert (hit_out == GoToCommitOutcome.FOUND);
        assert (vm.selected_commit != null && Oid.equal (vm.selected_commit.oid, target_commit.oid));

        GoToCommitOutcome? miss_out = null;
        vm.go_to_commit_async.begin (Oid (string.nfill (40, 'e')), null, (o, r) => {
            miss_out = vm.go_to_commit_async.end (r);
        });
        pump_until (() => miss_out != null);
        assert (miss_out == GoToCommitOutcome.NOT_IN_HISTORY);

        fake.set_delay ("log", 120);
        vm.reload ();
        assert (vm.loading);
        GoToCommitOutcome? cancel_out = null;
        vm.go_to_commit_async.begin (target_commit.oid, null, (o, r) => {
            cancel_out = vm.go_to_commit_async.end (r);
        });
        pump_until (() => vm.searching_unloaded);
        vm.cancel_search ();
        pump_until (() => cancel_out != null);
        assert (cancel_out == GoToCommitOutcome.CANCELLED && !vm.searching_unloaded);
        fake.set_delay ("log", 0);
        pump_until (() => !vm.loading);

        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_commit_files_changes () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var graph = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !graph.loading && graph.row_count > 0);
        var head = graph.commit_at (graph.head_row ());

        var details = new CommitDetailsViewModel (session);
        int header_signals = 0;
        details.header_changed.connect (() => { header_signals++; });
        bool loaded = false;
        details.load_now.begin (head, (o, r) => { details.load_now.end (r); loaded = true; });
        pump_until (() => loaded);
        assert (details.has_commit && details.short_id == head.oid.short_hex ());
        assert (details.parents_text.has_prefix ("parent "));
        assert (details.message.has_prefix (head.subject) && details.message.length > head.subject.length);
        assert (details.details != null && details.details.changes.size >= 1);
        assert (header_signals >= 2);

        var files = new FilesPanelViewModel ();
        files.show_changes (head.oid, details.details.changes);
        assert (files.files.get_n_items () == details.details.changes.size);
        assert (files.selected == files.files.get_item (0));
        var first = (FileRow) files.files.get_item (0);
        assert (first.state_text == "Modified" && first.name == GLib.Path.get_basename (first.path));
        files.filter_text = "no-such-file";
        assert (files.files.get_n_items () == 0 && files.selected == null);
        assert (files.hidden_count == 0 && files.hidden_text == "");
        files.filter_text = "";
        assert (files.selected != null && files.selected.path == first.path);

        // Large change list renders all rows without a hard row cap; filter still narrows cleanly.
        var many = new Gee.ArrayList<FileChange> ();
        for (int i = 1; i <= 250; i++) {
            many.add (new FileChange (ChangeKind.MODIFIED, "dir/f%03d.txt".printf (i), null, 0, 1, 1, false, "100644", "100644"));
        }
        files.show_changes (head.oid, many);
        assert (files.total_count == 250);
        assert (files.files.get_n_items () == 250);
        assert (files.hidden_count == 0);
        assert (files.hidden_text == "");
        files.filter_text = "f250";
        assert (files.files.get_n_items () == 1);
        assert (files.hidden_count == 0 && files.hidden_text == "");
        assert (files.selected != null && files.selected.path == "dir/f250.txt");
        files.filter_text = "";
        files.show_changes (head.oid, details.details.changes);

        var changes = new ChangesPanelViewModel (session, services.settings);
        int diff_signals = 0;
        changes.diff_changed.connect (() => { diff_signals++; });
        changes.show_file (head.oid, files.selected);
        pump_until (() => !changes.busy && changes.rows.size > 0);
        assert (changes.title == "%s (Modified)".printf (first.path));
        assert (changes.notice == null && changes.blocks.size >= 1);
        assert (changes.unified_text.has_prefix ("@@ "));
        int modified = 0;
        foreach (var r in changes.rows) {
            if (r.kind == DiffRowKind.MODIFIED) {
                assert (r.left_text != null && r.right_text != null);
                modified++;
            }
            if (r.kind == DiffRowKind.ADDED) {
                assert (r.left_text == null && r.left_no == -1 && r.right_no > 0);
            }
        }
        assert (modified >= 1);
        int scrolled_to = -1;
        changes.scroll_to_row.connect ((row) => { scrolled_to = row; });
        changes.next_change ();
        assert (scrolled_to == changes.blocks.get (0).first_row && changes.current_block == 0);
        changes.prev_change ();
        assert (changes.current_block == 0);

        // Ignore whitespace goes to the settings and reloads.
        int before = diff_signals;
        changes.ignore_whitespace = true;
        assert (services.settings.diff_whitespace == NoGit.Git.DiffWhitespace.IGNORE_ALL);
        pump_until (() => diff_signals > before);
        changes.dispose_vm ();
        details.dispose_vm ();
        graph.dispose_vm ();
        services.shutdown ();
    }

    /* Stage 4.6: Working Tree lists, filter, selection and the working-file diff. */
    private static void test_working_tree () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new WorkingTreeViewModel (session);
        assert (vm.unstaged.get_n_items () == 6);
        assert (vm.staged.get_n_items () == 4);
        assert (vm.changed_count == 10 && vm.staged_count == 4);
        assert (vm.summary_text == "10 changed files");
        var first = (WorkingFileRow) vm.unstaged.get_item (0);
        assert (vm.selected == first && first.path == "console/web/templates/propulsion.html");
        assert (first.state_text == "Modified" && first.relative_dir == "console/web/templates");
        var readme = (WorkingFileRow) vm.unstaged.get_item (1);
        assert (readme.is_conflict && readme.state_text == "Conflict" && readme.relative_dir == ".");
        assert (((WorkingFileRow) vm.unstaged.get_item (3)).state_text == "Untracked");
        var staged = (WorkingFileRow) vm.staged.get_item (0);
        assert (staged.staged && staged.state_text == "Staged");

        // Selection survives a filter that keeps the file, falls back to the first row otherwise.
        vm.selected = (WorkingFileRow) vm.staged.get_item (1);
        string kept = vm.selected.path;
        vm.filter_text = "docs/";
        assert (vm.selected != null && vm.selected.staged && vm.selected.path == kept);
        assert (vm.unstaged.get_n_items () == 2 && vm.staged.get_n_items () == 3);
        assert (vm.changed_count == 10);   // counts ignore the filter
        vm.filter_text = "no-such-file";
        assert (vm.selected == null && vm.unstaged.get_n_items () == 0 && vm.staged.get_n_items () == 0);
        vm.filter_text = "";
        assert (vm.selected == vm.unstaged.get_item (0));

        // A status refresh rebuilds the rows and keeps the selected file.
        vm.selected = (WorkingFileRow) vm.unstaged.get_item (2);
        string selected_path = vm.selected.path;
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        session.request_refresh (RefreshScope.STATUS);
        pump_until (() => refreshed);
        assert (vm.selected != null && !vm.selected.staged && vm.selected.path == selected_path);

        var changes = new ChangesPanelViewModel (session, services.settings);
        changes.show_working_file ((WorkingFileRow) vm.unstaged.get_item (0));
        pump_until (() => !changes.busy && changes.rows.size > 0);
        assert (changes.title == "Index vs. Working Tree — console/web/templates/propulsion.html");
        assert (changes.notice == null && changes.blocks.size >= 1);
        changes.show_working_file (staged);
        assert (changes.title == "HEAD vs. Index — " + staged.path);
        changes.show_working_file (null);
        assert (!changes.has_file && changes.title == "" && changes.rows.size == 0);
        changes.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }

    /* Stage 4.6: the journal of the checked-out branch against its upstream (sample graph). */
    private static void test_journal_panel () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new JournalPanelViewModel (session);
        pump_until (() => !vm.loading && vm.rows.get_n_items () > 0);
        assert (vm.branch_label == "▶ feature/2284-keyboard-command-shortcuts");
        assert (vm.ahead == 5 && vm.incoming == 1);
        assert (vm.tracking_text == "+5 ahead · 1 incoming");
        var head = (JournalRow) vm.rows.get_item (0);
        assert (head.is_head && head.state == "ahead");
        int ahead = 0;
        int incoming = 0;
        int common = 0;
        JournalRow? incoming_row = null;
        for (uint i = 0; i < vm.rows.get_n_items (); i++) {
            var row = (JournalRow) vm.rows.get_item (i);
            switch (row.state) {
                case "ahead": ahead++; break;
                case "incoming": incoming++; incoming_row = row; break;
                default: common++; break;
            }
        }
        assert (ahead == 5 && incoming == 1 && common >= 1);
        assert (incoming_row.commit.oid.short_hex () == "b720f91a");
        string[] labels;
        string[] kinds;
        vm.pills_for (head, out labels, out kinds);
        assert (labels.length >= 1 && kinds[0] == "head");
        vm.dispose_vm ();
        services.shutdown ();
    }

    /* Stage 4.7: Standard window header, reflog list, directories and diff stats (sample data). */
    private static void test_standard_window () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var vm = new StandardWindowViewModel (session);
        assert (vm.head_pill_text == "▶ feature/2284-keyboard-command-shortcuts");
        assert (vm.ahead_behind == "+5-1" && vm.push_count_text == "5");
        assert (vm.commit_branch == "feature/2284-keyboard-command-shortcuts");
        assert (vm.status_text.has_suffix (" · HEAD 4e1167f1 · 5 ahead, 1 behind"));

        var reflog = new ReflogListViewModel (session);
        pump_until (() => !reflog.loading && reflog.rows.get_n_items () > 0);
        var first = (ReflogRow) reflog.rows.get_item (0);
        assert (reflog.rows.get_n_items () == 3 && first.selector == "HEAD@{0}");
        assert (first.message.has_prefix ("commit: "));

        var wt = new WorkingTreeViewModel (session);
        assert (wt.directories.get_n_items () == 5);
        var root = (DirectoryRow) wt.directories.get_item (0);
        assert (root.path == "" && root.label.has_prefix (". ("));
        assert (((DirectoryRow) wt.directories.get_item (1)).path == "console/docs");
        wt.directory = "docs";
        assert (wt.unstaged.get_n_items () == 1 && wt.staged.get_n_items () == 3);
        assert (wt.directories.get_n_items () == 5);   // the directory list ignores the filter
        wt.directory = "console";                       // a parent directory includes its children
        assert (wt.unstaged.get_n_items () == 2 && wt.staged.get_n_items () == 0);
        wt.directory = "";
        assert (wt.unstaged.get_n_items () == 6);

        var changes = new ChangesPanelViewModel (session, services.settings);
        changes.show_working_file ((WorkingFileRow) wt.unstaged.get_item (0));
        pump_until (() => !changes.busy && changes.rows.size > 0);
        assert (changes.stats_text != "" && ("~" in changes.stats_text));
        changes.show_working_file (null);
        assert (changes.stats_text == "");

        changes.dispose_vm ();
        wt.dispose_vm ();
        reflog.dispose_vm ();
        vm.dispose_vm ();
        services.shutdown ();
    }

    /* Stage 4.8: tool window view models on the sample repository. */
    private static void test_tool_windows () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var target = new FileTarget ("console/web/templates/propulsion.html");

        // Compare: HEAD vs. working tree.
        var compare = new CompareViewModel (session, services.settings, target);
        pump_until (() => !compare.changes.busy && compare.changes.rows.size > 0);
        assert (compare.window_title == "Compare — propulsion.html");
        assert (compare.left_title == "HEAD: 4e1167f1" && compare.right_title == "Working Tree");
        assert (compare.summary_text == "3 changes (+3 ~3)");
        assert (compare.status_text == "propulsion.html · HEAD (4e1167f1) vs. Working Tree");
        compare.dispose_vm ();

        // Index Editor: nothing staged, three unstaged blocks; HEAD and index aligned with the working tree.
        var index = new IndexEditorViewModel (session, services.settings, target);
        pump_until (() => !index.busy && index.rows.size > 0);
        assert (index.notice == null && index.staged_blocks.size == 0 && index.unstaged_blocks.size == 3);
        assert (index.summary_text == "0 staged · 3 unstaged hunks");
        int wt_only = 0;
        foreach (var r in index.rows) {
            assert (r.head_text == r.index_text);   // unstaged change: index = HEAD
            if (r.index_text == null) {
                assert (r.wt_text != null && r.unstaged_kind == DiffRowKind.ADDED);
                wt_only++;
            }
        }
        assert (wt_only == 3 && index.rows.size == 17);
        index.dispose_vm ();
        var untracked = new IndexEditorViewModel (session, services.settings,
                                                  new FileTarget ("docs/ground-station-notes.md", null, null, false, true));
        assert (untracked.notice != null && ("untracked" in untracked.notice));
        untracked.dispose_vm ();

        // Blame: lines, authors, change navigation, highlight.
        var blame = new BlameViewModel (session, target);
        pump_until (() => !blame.loading && blame.lines.get_n_items () > 0);
        assert (blame.lines.get_n_items () == 16 && blame.selected_line == 1);
        assert (blame.summary_text == "16 lines · 5 authors");
        assert (blame.revision_label == "Working Tree" && blame.window_title == "Blame — propulsion.html");
        var first = (BlameLineRow) blame.lines.get_item (0);
        assert (first.short_id == "21d0c4a7" && blame.selected_commit_id == "21d0c4a7");
        assert (blame.current_line_text.has_prefix ("Line 1 · Daria Novak"));
        blame.next_change ();
        assert (blame.selected_line == 2);
        blame.selected_line = 11;   // 52a7d91c block is lines 10-12
        blame.prev_change ();
        assert (blame.selected_line == 9);
        blame.selected_line = 11;
        blame.next_change ();
        assert (blame.selected_line == 13);
        double newest = 1.0;
        for (uint i = 0; i < blame.lines.get_n_items (); i++) {
            newest = double.min (newest, ((BlameLineRow) blame.lines.get_item (i)).age);
        }
        assert (newest == 0.0);
        blame.highlight = BlameHighlight.AUTHOR;
        assert (blame.status_text.has_suffix ("Highlight: Author"));
        pump_until (() => blame.line_history.get_n_items () > 0);
        blame.dispose_vm ();

        // Scoped log: Working Tree row at 0 when dirty + commits touching the file, parents rewritten.
        var graph = new GraphPanelViewModel (session, services.settings, target.path);
        pump_until (() => !graph.loading && graph.row_count > 0);
        assert (graph.has_working_tree_row && graph.commit_count == 6 && graph.row_count == 7);
        assert (graph.is_working_tree_at (0) && graph.commit_at (0) == null);
        var listed = new Gee.HashSet<string> ();
        for (int i = 1; i < graph.row_count; i++) {
            listed.add (graph.commit_at (i).oid.hex);
        }
        for (int i = 1; i < graph.row_count; i++) {
            foreach (var p in graph.commit_at (i).parents) {
                assert (listed.contains (p.hex));
            }
        }
        graph.dispose_vm ();

        // The files list prefers the scoped file.
        var files = new FilesPanelViewModel ();
        files.preferred_path = "console/docs/console.md";
        var changes = new Gee.ArrayList<FileChange> ();
        changes.add (new FileChange (ChangeKind.MODIFIED, "console/web/templates/propulsion.html", null, 0, 1, 1, false, "100644", "100644"));
        changes.add (new FileChange (ChangeKind.MODIFIED, "console/docs/console.md", null, 0, 1, 1, false, "100644", "100644"));
        files.show_changes (null, changes);
        assert (files.selected != null && files.selected.path == "console/docs/console.md");
        services.shutdown ();
    }

    /* Stage 4.8: Index Editor alignment of HEAD→index and index→working tree rows. */
    private static void test_index_merge () {
        var staged = new Gee.ArrayList<DiffRow> ();
        staged.add (new DiffRow (DiffRowKind.CONTEXT, 1, "a", 1, "a"));
        staged.add (new DiffRow (DiffRowKind.MODIFIED, 2, "b", 2, "B"));
        staged.add (new DiffRow (DiffRowKind.REMOVED, 3, "c", -1, null));
        staged.add (new DiffRow (DiffRowKind.CONTEXT, 4, "d", 3, "d"));
        var unstaged = new Gee.ArrayList<DiffRow> ();
        unstaged.add (new DiffRow (DiffRowKind.CONTEXT, 1, "a", 1, "a"));
        unstaged.add (new DiffRow (DiffRowKind.CONTEXT, 2, "B", 2, "B"));
        unstaged.add (new DiffRow (DiffRowKind.ADDED, -1, null, 3, "new"));
        unstaged.add (new DiffRow (DiffRowKind.MODIFIED, 3, "d", 4, "D"));
        var rows = IndexEditorViewModel.merge (staged, unstaged);
        assert (rows.size == 5);
        assert (rows[1].head_text == "b" && rows[1].index_text == "B" && rows[1].wt_text == "B");
        assert (rows[1].staged_kind == DiffRowKind.MODIFIED && rows[1].unstaged_kind == DiffRowKind.CONTEXT);
        assert (rows[2].head_text == "c" && rows[2].index_text == null && rows[2].wt_text == null);
        assert (rows[3].head_text == null && rows[3].index_text == null && rows[3].wt_text == "new");
        assert (rows[4].head_no == 4 && rows[4].index_no == 3 && rows[4].wt_no == 4 && rows[4].wt_text == "D");
    }

    private static void test_status_vm_operation_feedback () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        fake.set_delay ("refresh_index", 30);
        var services = new AppServices (fake, settings, null, 0, false, false);

        RepositorySession? session = null;
        var loop = new MainLoop ();
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            loop.quit ();
        });
        loop.run ();
        pump_until (() => !session.is_refreshing);

        var status_vm = new RepositoryStatusViewModel (session);
        assert (status_vm.activity_text == "Ready");

        bool saw_busy_text = false;
        status_vm.notify["activity-text"].connect (() => {
            if (status_vm.activity_text == "Refreshing index…") {
                saw_busy_text = true;
            }
        });

        bool done = false;
        session.operations.refresh_index.begin ((o, r) => {
            var outcome = session.operations.refresh_index.end (r);
            assert (outcome.ok);
            done = true;
        });
        pump_until (() => done);

        assert (saw_busy_text);
        assert (status_vm.activity_text == "Index refreshed");
        status_vm.dispose_vm ();
        services.shutdown ();
    }

    private class SpyTrashService : GLib.Object, TrashService {
        public FakeGitBackend fake;
        public Gee.ArrayList<string> trashed = new Gee.ArrayList<string> ();
        public Gee.ArrayList<string> deleted = new Gee.ArrayList<string> ();
        public bool trash_unsupported = false;

        public SpyTrashService (FakeGitBackend fake) {
            this.fake = fake;
        }

        /* Refuses everything (trash_unsupported) or only the files named in `refuse`. */
        public Gee.HashSet<string> refuse = new Gee.HashSet<string> ();
        public GLib.Error? fail_with = null;

        public async void trash (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            if (fail_with != null) {
                throw fail_with;
            }
            if (trash_unsupported || refuse.contains (rel_path (file))) {
                throw new GLib.IOError.NOT_SUPPORTED ("No trash on filesystem");
            }
            string rel = rel_path (file);
            trashed.add (rel);
            fake.primary_state.trash_worktree_path (rel);
        }

        public async void delete_permanently (GLib.File file, GLib.Cancellable? c = null) throws GLib.Error {
            string rel = rel_path (file);
            deleted.add (rel);
            fake.primary_state.trash_worktree_path (rel);
        }

        private string rel_path (GLib.File file) {
            var root = fake.primary_state.info.work_tree;
            return (root != null ? root.get_relative_path (file) : null) ?? (file.get_path () ?? "");
        }
    }

    /* Phase 2 review R4: a regex filter that does not compile matches as plain text, not "nothing". */
    private static void test_working_tree_invalid_regex_falls_back_to_text () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        var session = open_fake_session (services, "/demo/features-odyssey");
        var wt = new WorkingTreeViewModel (session);
        fake.primary_state.worktree_files.set ("notes/a[1].txt", new Bytes ("a\n".data));
        fake.primary_state.rebuild_status ();
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        session.request_refresh (RefreshScope.STATUS);
        pump_until (() => refreshed);
        assert (find_row (wt.unstaged, "notes/a[1].txt") != null);

        wt.regex_filter = true;
        wt.filter_text = "a[1";   // unbalanced bracket: not a valid regex yet
        assert (wt.filter_regex_invalid);
        assert (wt.unstaged.get_n_items () == 1);
        assert (find_row (wt.unstaged, "notes/a[1].txt") != null);

        wt.filter_text = "a\\[1\\]";   // the same file, as a valid regex
        assert (!wt.filter_regex_invalid);
        assert (wt.unstaged.get_n_items () == 1);
        assert (find_row (wt.unstaged, "notes/a[1].txt") != null);

        wt.regex_filter = false;   // plain text never reports an invalid regex
        wt.filter_text = "a[1";
        assert (!wt.filter_regex_invalid);
        wt.dispose_vm ();
        services.shutdown ();
    }

    /* Review fixes (5.2): only files the trash refused are offered for permanent deletion. */
    private static void test_discard_trash_fallback_and_refusals () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var spy = new SpyTrashService (fake);
        var services = new AppServices (fake, settings, null, 0, false, false, null, spy);
        var session = open_fake_session (services, "/demo/features-odyssey");
        var wt = new WorkingTreeViewModel (session);

        // Two untracked files, the trash refuses one: the other is trashed, nothing is deleted.
        fake.primary_state.worktree_files.set ("notes/a.txt", new Bytes ("a\n".data));
        fake.primary_state.worktree_files.set ("notes/b.txt", new Bytes ("b\n".data));
        fake.primary_state.rebuild_status ();
        bool refreshed = false;
        session.refreshed.connect (() => { refreshed = true; });
        session.request_refresh (RefreshScope.STATUS);
        pump_until (() => refreshed);
        var a = find_row (wt.unstaged, "notes/a.txt");
        var b = find_row (wt.unstaged, "notes/b.txt");
        var rows = new Gee.ArrayList<WorkingFileRow> ();
        rows.add (a);
        rows.add (b);
        wt.select_rows (rows, a);
        spy.refuse.add ("notes/a.txt");
        DiscardResult? res = null;
        wt.discard_selected.begin (true, false, (o, r) => { res = wt.discard_selected.end (r); });
        pump_until (() => res != null);
        assert (res.outcome == DiscardOutcome.NEEDS_PERMANENT_CONFIRM);
        assert (res.refused_paths.size == 1 && res.refused_paths[0] == "notes/a.txt");
        assert (spy.trashed.size == 1 && spy.trashed[0] == "notes/b.txt");
        assert (spy.deleted.size == 0);
        // Agreeing deletes exactly the refused file.
        DiscardResult? del = null;
        wt.delete_refused.begin (res.refused_paths, (o, r) => { del = wt.delete_refused.end (r); });
        pump_until (() => del != null);
        assert (del.outcome == DiscardOutcome.DONE);
        assert (spy.deleted.size == 1 && spy.deleted[0] == "notes/a.txt");
        assert (find_row (wt.unstaged, "notes/a.txt") == null && find_row (wt.unstaged, "notes/b.txt") == null);

        // A trash failure that is not "unsupported" fails with a message (shown by the view).
        spy.refuse.clear ();
        spy.fail_with = new IOError.PERMISSION_DENIED ("Permission denied");
        var u = find_row (wt.unstaged, "docs/ground-station-notes.md");
        wt.selected = u;
        res = null;
        wt.discard_selected.begin (true, false, (o, r) => { res = wt.discard_selected.end (r); });
        pump_until (() => res != null);
        assert (res.outcome == DiscardOutcome.FAILED && !res.already_reported);
        assert ("Permission denied" in res.message && wt.error_message != null);
        spy.fail_with = null;

        // Staging a conflicted file that still has markers is refused with an explanation.
        var conflict = find_row (wt.unstaged, "README.md");
        assert (conflict != null && conflict.is_conflict);
        string? refusal = null;
        wt.refused.connect ((title, message) => { refusal = message; });
        OpOutcome? staged = null;
        bool stage_done = false;
        wt.toggle_row.begin (conflict, (o, r) => { staged = wt.toggle_row.end (r); stage_done = true; });
        pump_until (() => stage_done);
        assert (staged == null && refusal != null && "README.md" in refusal);
        assert (find_row (wt.unstaged, "README.md").is_conflict);   // still conflicted
        uint8[] marked = "a\n<<<<<<< HEAD\nb\n=======\nc\n>>>>>>> topic\n".data;
        uint8[] clean = "a\n<<<<<<<< not a marker\n  >>>>>>> indented\n".data;
        assert (ConflictMarkers.has_markers (new Bytes (marked)));
        assert (!ConflictMarkers.has_markers (new Bytes (clean)));

        // "Delete" moves a tracked file to the trash; it then shows as deleted.
        var tracked = find_row (wt.unstaged, "console/docs/console.md");
        wt.selected = tracked;
        DiscardResult? trashed = null;
        wt.trash_selected.begin (true, (o, r) => { trashed = wt.trash_selected.end (r); });
        pump_until (() => trashed != null);
        assert (trashed.outcome == DiscardOutcome.DONE && "console/docs/console.md" in spy.trashed);
        var after = find_row (wt.unstaged, "console/docs/console.md");
        assert (after != null && after.state_text == "Deleted");

        wt.dispose_vm ();
        services.shutdown ();
    }

    private static void test_working_tree_stage_unstage_discard_and_selection () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var spy_trash = new SpyTrashService (fake);
        var services = new AppServices (fake, settings, null, 0, false, false, null, spy_trash);

        RepositorySession? session = null;
        var loop = new MainLoop ();
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            loop.quit ();
        });
        loop.run ();
        pump_until (() => session.status != null && !session.is_refreshing);

        var wt = new WorkingTreeViewModel (session);
        assert (wt.unstaged.get_n_items () == 6);
        assert (wt.staged.get_n_items () == 4);

        // Multi-selection & can_* flags
        var r0 = (WorkingFileRow) wt.unstaged.get_item (0);
        var r2 = (WorkingFileRow) wt.unstaged.get_item (2);
        var multi = new Gee.ArrayList<WorkingFileRow> ();
        multi.add (r0);
        multi.add (r2);
        wt.select_rows (multi, r0);
        assert (wt.can_stage && !wt.can_unstage && wt.can_discard);
        assert (wt.selection.size == 2);

        // Selection survives unrelated refresh
        var cur = fake.current_status;
        fake.current_status = new StatusSnapshot (cur.branch, cur.entries);
        bool refreshed = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        pump_until (() => refreshed);
        assert (wt.selection.size == 2);
        assert (wt.selection.contains (r0.row_key) && wt.selection.contains (r2.row_key));

        // Stage selected -> both move to staged
        bool staged_done = false;
        wt.stage_selected.begin ((o, r) => {
            var outc = wt.stage_selected.end (r);
            assert (outc != null && outc.ok);
            staged_done = true;
        });
        pump_until (() => staged_done);
        assert (wt.unstaged.get_n_items () == 4);
        assert (wt.staged.get_n_items () == 6);

        // Select staged item -> can_unstage true, can_stage false; toggle_row unstages it
        WorkingFileRow? s_row = null;
        for (uint i = 0; i < wt.staged.get_n_items (); i++) {
            var candidate = (WorkingFileRow) wt.staged.get_item (i);
            if (candidate.path == r0.path) {
                s_row = candidate;
                break;
            }
        }
        assert (s_row != null);
        wt.selected = s_row;
        assert (!wt.can_stage && wt.can_unstage && wt.can_discard);

        bool toggled = false;
        wt.toggle_row.begin (s_row, (o, r) => {
            wt.toggle_row.end (r);
            toggled = true;
        });
        pump_until (() => toggled);
        assert (wt.unstaged.get_n_items () == 5);
        assert (wt.staged.get_n_items () == 5);

        // Discard without confirmation does nothing
        WorkingFileRow? untracked_row = null;
        for (uint i = 0; i < wt.unstaged.get_n_items (); i++) {
            var cand = (WorkingFileRow) wt.unstaged.get_item (i);
            if (cand.is_untracked) {
                untracked_row = cand;
                break;
            }
        }
        assert (untracked_row != null);
        wt.selected = untracked_row;
        DiscardOutcome d_cancel = DiscardOutcome.DONE;
        bool d_done = false;
        wt.discard_selected.begin (false, false, (o, r) => {
            d_cancel = wt.discard_selected.end (r).outcome;
            d_done = true;
        });
        pump_until (() => d_done);
        assert (d_cancel == DiscardOutcome.CANCELLED);
        assert (spy_trash.trashed.size == 0);

        // Discard untracked with trash unsupported -> NEEDS_PERMANENT_CONFIRM -> delete_permanently
        spy_trash.trash_unsupported = true;
        DiscardResult? d_res = null;
        d_done = false;
        wt.discard_selected.begin (true, false, (o, r) => {
            d_res = wt.discard_selected.end (r);
            d_done = true;
        });
        pump_until (() => d_done);
        DiscardOutcome d_perm = d_res.outcome;
        assert (d_perm == DiscardOutcome.NEEDS_PERMANENT_CONFIRM);
        assert (d_res.refused_paths.size == 1 && d_res.refused_paths[0] == untracked_row.path);
        assert (spy_trash.deleted.size == 0);

        d_done = false;
        wt.delete_refused.begin (d_res.refused_paths, (o, r) => {
            d_perm = wt.delete_refused.end (r).outcome;
            d_done = true;
        });
        pump_until (() => d_done);
        assert (d_perm == DiscardOutcome.DONE);
        assert (spy_trash.deleted.size == 1 && spy_trash.deleted.get (0) == untracked_row.path);

        // Discard summary caps at 10 paths + "... and N more"
        var many_entries = new Gee.ArrayList<StatusEntry> ();
        for (int i = 0; i < 12; i++) {
            many_entries.add (new StatusEntry ("f-%02d.txt".printf (i), null, FileStatus.UNMODIFIED, FileStatus.MODIFIED));
        }
        fake.current_status = new StatusSnapshot (cur.branch, many_entries);
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        pump_until (() => refreshed);
        var all_rows = new Gee.ArrayList<WorkingFileRow> ();
        for (uint i = 0; i < wt.unstaged.get_n_items (); i++) {
            all_rows.add ((WorkingFileRow) wt.unstaged.get_item (i));
        }
        wt.select_rows (all_rows);
        var preview = wt.describe_discard ();
        assert (preview != null && preview.paths.size == 12);
        assert ("… and 2 more" in preview.summary_body ());

        wt.dispose_vm ();
        services.shutdown ();
    }

    private static void test_stage_dialog_view_model () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);

        RepositorySession? session = null;
        var loop = new MainLoop ();
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            loop.quit ();
        });
        loop.run ();
        pump_until (() => session.status != null && !session.is_refreshing);

        var vm = new StageDialogViewModel (session);
        assert (vm.total_count == 6);
        assert (vm.checked_count == 4);   // untracked + conflict unchecked by default
        assert (vm.count_text == "4 of 6 files selected");
        assert (vm.can_stage);
        pump_until (() => vm.preview_diff != "");
        assert ("@@" in vm.preview_diff);

        vm.check_all (false);
        assert (vm.checked_count == 0 && !vm.can_stage);
        vm.set_row_checked ((StageFileRow) vm.files.get_item (0), true);
        assert (vm.checked_count == 1 && vm.can_stage);

        bool done = false;
        vm.stage_checked.begin ((o, r) => {
            var outcome = vm.stage_checked.end (r);
            assert (outcome != null && outcome.ok);
            done = true;
        });
        pump_until (() => done);
        assert (vm.total_count == 5);

        vm.dispose_vm ();
        services.shutdown ();
    }

    /* Review fix (5.3): one diff reload per hunk operation (not one from the view model plus one from the refresh). */
    private static void test_hunk_stage_reloads_diff_once () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        var session = open_fake_session (services, "/demo/features-odyssey");
        var wt = new WorkingTreeViewModel (session);
        var changes = new ChangesPanelViewModel (session, settings);
        changes.show_working_file (find_row (wt.unstaged, "console/web/templates/propulsion.html"));
        pump_until (() => !changes.busy && changes.blocks.size > 1);
        assert (changes.can_stage_hunk);
        int before = fake.diff_calls;
        OpOutcome? outcome = null;
        changes.stage_block.begin (0, (o, r) => { outcome = changes.stage_block.end (r); });
        pump_until (() => outcome != null && !changes.busy);
        // Let any late reload show up (a timer wakes the blocking loop iteration).
        bool settled = false;
        GLib.Timeout.add (200, () => { settled = true; return GLib.Source.REMOVE; });
        pump_until (() => settled);
        assert (outcome.ok);
        assert (fake.diff_calls - before == 1);
        changes.dispose_vm ();
        wt.dispose_vm ();
        services.shutdown ();
    }

    private static void test_changes_panel_hunk_and_row_patching () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);

        RepositorySession? session = null;
        var loop = new MainLoop ();
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            loop.quit ();
        });
        loop.run ();
        pump_until (() => session.status != null && !session.is_refreshing);

        var wt = new WorkingTreeViewModel (session);
        var changes = new ChangesPanelViewModel (session, settings);

        // Commit diff cannot patch
        changes.show_file (session.head.oid, new FileRow (
            new FileChange (ChangeKind.MODIFIED, "console/web/templates/propulsion.html", null, -1, 1, 1, false, "100644", "100644")
        ));
        pump_until (() => !changes.busy);
        assert (changes.patch_source == PatchSource.NONE);
        assert (!changes.can_stage_hunk && !changes.can_unstage_hunk && !changes.can_revert_hunk);

        // Untracked file cannot patch
        WorkingFileRow? untracked = null;
        for (uint i = 0; i < wt.unstaged.get_n_items (); i++) {
            var r = (WorkingFileRow) wt.unstaged.get_item (i);
            if (r.is_untracked) {
                untracked = r;
                break;
            }
        }
        assert (untracked != null);
        changes.show_working_file (untracked);
        pump_until (() => !changes.busy);
        assert (changes.patch_source == PatchSource.NONE);

        // Unstaged propulsion.html: stage, revert enabled; blocks > 1
        var prop_unstaged = (WorkingFileRow) wt.unstaged.get_item (0);
        assert (prop_unstaged.path == "console/web/templates/propulsion.html");
        changes.show_working_file (prop_unstaged);
        pump_until (() => !changes.busy);
        assert (changes.patch_source == PatchSource.UNSTAGED);
        assert (changes.can_stage_hunk && changes.can_revert_hunk && !changes.can_unstage_hunk);
        int orig_blocks = changes.blocks.size;
        assert (orig_blocks >= 2);
        assert (changes.rows.get (changes.blocks.get (0).first_row).refs.size >= 1);

        // Stage block 0 -> file has both staged and unstaged changes, remaining blocks reduced
        OpOutcome? out_stage = null;
        bool op_done = false;
        changes.stage_block.begin (0, (o, r) => {
            out_stage = changes.stage_block.end (r);
            op_done = true;
        });
        pump_until (() => op_done && !changes.busy);
        assert (out_stage != null && out_stage.ok);
        assert (changes.blocks.size == orig_blocks - 1);

        // Select staged propulsion.html -> UNSTAGED switches to STAGED, unstage block 0 removes it from staged
        WorkingFileRow? prop_staged = null;
        for (uint i = 0; i < wt.staged.get_n_items (); i++) {
            var r = (WorkingFileRow) wt.staged.get_item (i);
            if (r.path == prop_unstaged.path) {
                prop_staged = r;
                break;
            }
        }
        assert (prop_staged != null);
        changes.show_working_file (prop_staged);
        pump_until (() => !changes.busy);
        assert (changes.patch_source == PatchSource.STAGED);
        assert (changes.can_unstage_hunk && !changes.can_stage_hunk && !changes.can_revert_hunk);

        op_done = false;
        changes.unstage_block.begin (0, (o, r) => {
            var res = changes.unstage_block.end (r);
            assert (res != null && res.ok);
            op_done = true;
        });
        pump_until (() => op_done && !changes.busy);

        // Propulsion now only unstaged again with orig_blocks; revert first block
        changes.show_working_file ((WorkingFileRow) wt.unstaged.get_item (0));
        pump_until (() => !changes.busy);
        assert (changes.blocks.size == orig_blocks);

        var b0 = changes.blocks.get (0);
        op_done = false;
        changes.revert_rows.begin (b0.first_row, b0.last_row, (o, r) => {
            var res = changes.revert_rows.end (r);
            assert (res != null && res.ok);
            op_done = true;
        });
        pump_until (() => op_done && !changes.busy);
        assert (changes.blocks.size == orig_blocks - 1);

        changes.dispose_vm ();
        wt.dispose_vm ();
        services.shutdown ();
    }

    private static void test_commit_box_vm_drafts_amend_identity_and_commit () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);
        fake.primary_state.git_files.set ("MERGE_MSG", "Merge branch 'feature'\n");
        // The demo's conflicted README.md would block committing (as git does): resolve it.
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        bool resolved = false;
        session.refreshed.connect (() => { resolved = true; });
        session.request_refresh (RefreshScope.STATUS);
        pump_until (() => resolved);

        var vm = new CommitBoxViewModel (session, settings);
        pump_until (() => vm.message == "Merge branch 'feature'");

        // Draft persistence per repository
        vm.message = "Draft commit msg";
        // Drafts are written after typing pauses (CommitDraftHelper.DRAFT_SAVE_DELAY_MS), not per keystroke.
        assert (settings.get_commit_draft (session.repo_key) != "Draft commit msg");
        pump_until (() => settings.get_commit_draft (session.repo_key) == "Draft commit msg");
        assert (settings.get_commit_draft (session.repo_key) == "Draft commit msg");
        assert (vm.can_amend);
        assert (vm.can_commit);

        // Amend prefill + note, then restore draft on uncheck
        vm.amend = true;
        assert (vm.amend_note != null && vm.amend_note.has_prefix ("Amending "));
        pump_until (() => vm.message != "Draft commit msg" && vm.message != "");
        vm.amend = false;
        assert (vm.amend_note == null);
        assert (vm.message == "Draft commit msg");

        // Only a commit clears the box: another operation (staging) finishing keeps the message.
        var stage_paths = new Gee.ArrayList<string> ();
        stage_paths.add ("console/web/templates/propulsion.html");
        bool staged = false;
        session.operations.stage.begin (stage_paths, (o, r) => {
            session.operations.stage.end (r);
            staged = true;
        });
        pump_until (() => staged && !session.operations.busy);
        assert (vm.message == "Draft commit msg");

        // Identity missing disables commit
        fake.primary_state.config_entries.clear ();
        fake.primary_state.rebuild_config ();
        bool refreshed = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.identity_missing);
        assert (!vm.can_commit);

        // Restore identity & commit
        fake.primary_state.config_entries.add (new ConfigEntry (ConfigScope.GLOBAL, "git", "user.name", "Stuart Corrans"));
        fake.primary_state.config_entries.add (new ConfigEntry (ConfigScope.GLOBAL, "git", "user.email", "stuart.corrans@orbital.example"));
        fake.primary_state.rebuild_config ();
        refreshed = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => {
            session.refresh_now.end (r);
            refreshed = true;
        });
        pump_until (() => refreshed && !vm.identity_missing);
        assert (vm.can_commit);

        Oid? before_head = session.head.oid;
        bool ok = false;
        bool done = false;
        vm.commit.begin ((o, r) => {
            ok = vm.commit.end (r);
            done = true;
        });
        pump_until (() => done);
        assert (ok);
        assert (vm.message == "");
        assert (settings.get_commit_draft (session.repo_key) == "");
        assert (!Oid.equal (session.head.oid, before_head));

        // A pending draft is written when the box goes away (no lost text on close).
        vm.message = "Typed just before closing";
        vm.dispose_vm ();
        assert (settings.get_commit_draft (session.repo_key) == "Typed just before closing");
        services.shutdown ();
    }

    private static void test_commit_dialog_vm_session_options_validation_and_only () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        var vm = new CommitDialogViewModel.for_session (session, services.settings);
        pump_until (() => vm.message_history.size > 0);
        assert (!vm.identity_missing);
        vm.message = "Commit selected paths only";
        // The demo's conflicted README.md blocks committing, with a note (git refuses too).
        assert (vm.conflict_count == 1 && !vm.can_commit && "Resolve" in vm.state_note);
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        bool resolved = false;
        session.refreshed.connect (() => { resolved = true; });
        session.request_refresh (RefreshScope.STATUS);
        pump_until (() => resolved);
        assert (vm.conflict_count == 0 && vm.state_note == null);
        assert (vm.can_commit);

        // Author validation
        vm.author = "not-an-author";
        assert (vm.author_error != null);
        assert (!vm.can_commit);
        vm.author = "Alice Dev <alice@example.com>";
        assert (vm.author_error == null);
        assert (vm.can_commit);

        // Failing hook keeps message & sets commit_error
        fake.fail_next (new GitError.HOOK_FAILED ("pre-commit rejected"), "commit");
        bool ok = true;
        bool done = false;
        vm.commit.begin ((o, r) => {
            ok = vm.commit.end (r);
            done = true;
        });
        pump_until (() => done);
        assert (!ok);
        assert (vm.commit_error != null && "pre-commit" in vm.commit_error);
        assert (vm.message == "Commit selected paths only");

        // Uncheck all staged items in local mode except one unstaged item, then commit
        vm.set_all_checked (false);
        for (uint i = 0; i < vm.files.get_n_items (); i++) {
            var item = (CommitFileItem) vm.files.get_item (i);
            if (item.path == "console/web/templates/propulsion.html") {
                item.checked = true;
                break;
            }
        }
        done = false;
        vm.commit.begin ((o, r) => {
            ok = vm.commit.end (r);
            done = true;
        });
        pump_until (() => done);
        assert (ok);
        assert (vm.message == "");

        // Concluding a merge commits the whole index (git refuses partial commits then).
        fake.current_state = RepoState.MERGING;
        bool state_refreshed = false;
        session.refreshed.connect (() => { state_refreshed = true; });
        session.request_refresh (RefreshScope.STATE);
        pump_until (() => state_refreshed);
        assert (vm.concluding_operation && "merge" in vm.state_note);

        vm.dispose_vm ();
        services.shutdown ();
    }

    /* Review A (5.5): the recorded index oid belongs to the content in the buffer. */
    private static void test_index_editor_edit_reads_consistent_oid () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        string path = "console/web/templates/propulsion.html";
        var ie = new IndexEditorViewModel (session, settings, new FileTarget (path));
        pump_until (() => !ie.busy && ie.rows.size > 0);
        assert (ie.can_edit);

        // Another tool stages new content right after the editor read the blob.
        bool blob_read = false;
        bool changed = false;
        ulong hid = fake.method_entered.connect ((m) => {
            if (m == "read_blob") {
                blob_read = true;
            } else if (m == "index_entry_oid" && blob_read && !changed) {
                changed = true;
                fake.primary_state.index_files.set (path, new GLib.Bytes ("staged elsewhere\n".data));
            }
        });
        bool began = false;
        ie.begin_edit.begin ((o, r) => { assert (ie.begin_edit.end (r)); began = true; });
        pump_until (() => began);
        fake.disconnect (hid);
        assert (changed);
        assert (ie.editable_text == "staged elsewhere\n");

        // The guard holds that version: saving an edit of it succeeds (no false conflict).
        ie.editable_text = "edited\n";
        ie.set_buffer_dirty (true);
        OpOutcome? outcome = null;
        ie.save.begin ((o, r) => { outcome = ie.save.end (r); });
        pump_until (() => outcome != null);
        assert (outcome.ok);
        assert ((string) fake.primary_state.index_files.get (path).get_data () == "edited\n");

        ie.dispose_vm ();
        services.shutdown ();
    }

    private static void test_index_editor_vm_edit_save_and_hunk_actions () {
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake = new FakeGitBackend ();
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        string path = "console/web/templates/propulsion.html";
        var changes = new ChangesPanelViewModel (session, settings);
        changes.show_working_file (new WorkingFileRow (
            new StatusEntry (path, null, FileStatus.UNMODIFIED, FileStatus.MODIFIED), false
        ));
        pump_until (() => !changes.busy && changes.blocks.size >= 2);
        bool staged_one = false;
        changes.stage_block.begin (0, (o, r) => {
            var res = changes.stage_block.end (r);
            assert (res != null && res.ok);
            staged_one = true;
        });
        pump_until (() => staged_one && !changes.busy);
        changes.dispose_vm ();

        var ie = new IndexEditorViewModel (session, settings, new FileTarget (path));
        pump_until (() => !ie.busy && ie.rows.size > 0);
        assert (ie.can_edit && !ie.editing && !ie.dirty && !ie.can_save);
        assert (ie.can_stage_hunk && ie.can_unstage_hunk && ie.can_revert_hunk);
        int initial_staged = ie.staged_blocks.size;
        int initial_unstaged = ie.unstaged_blocks.size;
        assert (initial_staged >= 1 && initial_unstaged >= 1);

        // Plain-text editing of index entry, dirty title bullet, save via write_index_entry
        bool began = false;
        ie.begin_edit.begin ((o, r) => {
            assert (ie.begin_edit.end (r));
            began = true;
        });
        pump_until (() => began);
        assert (ie.editing && !ie.dirty && !ie.can_save && !ie.can_stage_hunk);
        assert (!ie.editable_text.has_prefix ("  1  "));

        ie.editable_text = ie.editable_text + "// index-edit-marker\n";
        assert (ie.dirty && ie.can_save);
        assert (ie.window_title.has_prefix ("• "));

        OpOutcome? save_out = null;
        ie.save.begin ((o, r) => {
            save_out = ie.save.end (r);
        });
        pump_until (() => save_out != null && !ie.busy);
        assert (save_out.ok);
        assert (!ie.dirty && !ie.can_save && !ie.window_title.has_prefix ("• "));
        assert ("index-edit-marker" in (string) fake.primary_state.index_files.get (path).get_data ());

        // Exiting edit mode realigns rows
        ie.stop_editing ();
        pump_until (() => !ie.busy && !ie.editing);
        assert (ie.can_unstage_hunk);

        // Stage / unstage hunk directly through IndexEditorViewModel
        if (ie.unstaged_blocks.size > 0) {
            OpOutcome? h_out = null;
            ie.stage_block.begin (0, (o, r) => { h_out = ie.stage_block.end (r); });
            pump_until (() => h_out != null && !ie.busy);
            assert (h_out.ok);
        }
        if (ie.staged_blocks.size > 0) {
            int before_s = ie.staged_blocks.size;
            OpOutcome? u_out = null;
            ie.unstage_block.begin (0, (o, r) => { u_out = ie.unstage_block.end (r); });
            pump_until (() => u_out != null && !ie.busy);
            assert (u_out.ok && ie.staged_blocks.size < before_s);
        }

        ie.dispose_vm ();
        services.shutdown ();
    }

    private static void run_git_sync (string dir, string argv_cmd) {
        try {
            string out_s, err_s;
            int st;
            bool ok = Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), argv_cmd),
                                                       out out_s, out err_s, out st);
            assert (ok && st == 0);
        } catch (GLib.Error e) {
            error ("git command failed: %s", e.message);
        }
    }

    private static void test_compare_vm_edit_save_conflict_and_permissions () {
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-compare-vm-XXXXXX");
            run_git_sync (tmp, "init -q -b main");
            run_git_sync (tmp, "config user.name 'Test User'");
            run_git_sync (tmp, "config user.email 'test@example.com'");
            string fpath = Path.build_filename (tmp, "run.sh");
            FileUtils.set_contents (fpath, "#!/bin/sh\necho base\n");
            FileUtils.chmod (fpath, 0755);
            run_git_sync (tmp, "add run.sh");
            run_git_sync (tmp, "commit -q -m 'init'");
            FileUtils.set_contents (fpath, "#!/bin/sh\necho edited-wt\n");
            FileUtils.chmod (fpath, 0755);

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new AppServices (cli, settings, null, 0, false, false);
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => session != null && session.status != null && !session.is_refreshing);

            // 1. Commit target is read-only
            var commit_cmp = new CompareViewModel (session, settings, new FileTarget ("run.sh", null, session.head.oid));
            pump_until (() => !commit_cmp.changes.busy);
            assert (!commit_cmp.can_edit);
            commit_cmp.dispose_vm ();

            // 2. Working-tree target can edit, marks dirty with "•", saves preserving 0755 mode
            var cmp = new CompareViewModel (session, settings, new FileTarget ("run.sh"));
            pump_until (() => !cmp.changes.busy);
            assert (cmp.can_edit && !cmp.editing && !cmp.dirty && !cmp.can_save);

            bool began = false;
            cmp.begin_edit.begin ((o, r) => {
                assert (cmp.begin_edit.end (r));
                began = true;
            });
            pump_until (() => began);
            assert (cmp.editing && !cmp.dirty && !cmp.can_save);

            cmp.editable_text = "#!/bin/sh\necho saved-from-compare\n";
            assert (cmp.dirty && cmp.can_save && cmp.window_title.has_prefix ("• "));

            bool? saved_ok = null;
            cmp.save.begin ((o, r) => {
                saved_ok = cmp.save.end (r);
            });
            pump_until (() => saved_ok != null);
            assert (saved_ok == true);
            assert (!cmp.dirty && !cmp.can_save && !cmp.window_title.has_prefix ("• "));

            string disk_text;
            FileUtils.get_contents (fpath, out disk_text);
            assert (disk_text == "#!/bin/sh\necho saved-from-compare\n");
            var finfo = File.new_for_path (fpath).query_info (FileAttribute.UNIX_MODE, FileQueryInfoFlags.NONE);
            assert ((finfo.get_attribute_uint32 (FileAttribute.UNIX_MODE) & 0777) == 0755);

            // 3. External change on disk (content + bumped mtime) causes save refusal
            FileUtils.set_contents (fpath, "#!/bin/sh\necho external-writer\n");
            var touch_info = File.new_for_path (fpath).query_info (FileAttribute.TIME_MODIFIED, FileQueryInfoFlags.NONE);
            uint64 cur_mt = touch_info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
            var bump = new FileInfo ();
            bump.set_attribute_uint64 (FileAttribute.TIME_MODIFIED, cur_mt + 5);
            File.new_for_path (fpath).set_attributes_from_info (bump, FileQueryInfoFlags.NONE);

            cmp.editable_text = "#!/bin/sh\necho stale-editor-overwrite\n";
            assert (cmp.dirty && cmp.can_save);
            bool failed_emitted = false;
            cmp.save_failed.connect ((t, m) => { failed_emitted = true; });
            saved_ok = null;
            cmp.save.begin ((o, r) => {
                saved_ok = cmp.save.end (r);
            });
            pump_until (() => saved_ok != null);
            assert (saved_ok == false);
            assert (failed_emitted && cmp.save_error != null && "changed on disk" in cmp.save_error);
            assert (cmp.dirty);
            FileUtils.get_contents (fpath, out disk_text);
            assert (disk_text == "#!/bin/sh\necho external-writer\n");

            cmp.dispose_vm ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Compare VM test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try {
                    Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp));
                } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_index_editor_vm_conflict_deleted_utf8_lost_update_and_unstage_rename () {
        // 1. Demo conflicted README.md: can_edit == false with Conflict Solver note
        var fake = new FakeGitBackend ();
        var fake_settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var fake_services = new AppServices (fake, fake_settings, null, 0, false, false);
        RepositorySession? fake_session = null;
        fake_services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { fake_session = fake_services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => fake_session != null && fake_session.status != null && !fake_session.is_refreshing);
        var ie_conf = new IndexEditorViewModel (fake_session, fake_settings, new FileTarget ("README.md"));
        pump_until (() => !ie_conf.busy);
        assert (!ie_conf.can_edit);
        assert (ie_conf.notice == "Resolve the conflict first (Conflict Solver)");
        bool conf_res = true;
        bool conf_done = false;
        ie_conf.begin_edit.begin ((o, r) => { conf_res = ie_conf.begin_edit.end (r); conf_done = true; });
        pump_until (() => conf_done);
        assert (!conf_res && !ie_conf.editing);
        ie_conf.dispose_vm ();
        fake_services.shutdown ();

        // 2. Real git repo: staged-deleted, non-UTF-8 (0xE9), lost-update conflict, and unstage_all rename
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-ie-review-XXXXXX");
            run_git_sync (tmp, "init -q -b main");
            run_git_sync (tmp, "config user.name 'Test User'");
            run_git_sync (tmp, "config user.email 'test@example.com'");

            FileUtils.set_contents (Path.build_filename (tmp, "del.txt"), "bye\n");
            uint8[] latin_idx = { 'c', 'a', 'f', 0xe9, '\n' };
            FileUtils.set_data (Path.build_filename (tmp, "latin.txt"), latin_idx);
            FileUtils.set_contents (Path.build_filename (tmp, "edit.txt"), "v1\n");
            FileUtils.set_contents (Path.build_filename (tmp, "old_r.txt"), "rename body\n");
            run_git_sync (tmp, "add del.txt latin.txt edit.txt old_r.txt");
            run_git_sync (tmp, "commit -q -m 'base'");

            run_git_sync (tmp, "rm -q del.txt");
            uint8[] latin_wt = { 'c', 'a', 'f', 0xe9, '!', '\n' };
            FileUtils.set_data (Path.build_filename (tmp, "latin.txt"), latin_wt);
            FileUtils.set_contents (Path.build_filename (tmp, "edit.txt"), "v1-wt\n");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli = new NoGit.Git.CliBackend ();
            var services = new AppServices (cli, settings, null, 0, false, false);
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => session != null && session.status != null && !session.is_refreshing);

            // Staged-deleted entry
            var ie_del = new IndexEditorViewModel (session, settings, new FileTarget ("del.txt"));
            pump_until (() => !ie_del.busy);
            assert (!ie_del.can_edit);
            assert (ie_del.notice == "Deleted in the index");
            bool del_res = true;
            bool del_done = false;
            ie_del.begin_edit.begin ((o, r) => { del_res = ie_del.begin_edit.end (r); del_done = true; });
            pump_until (() => del_done);
            assert (!del_res && !ie_del.editing);
            ie_del.dispose_vm ();

            // Non-UTF-8 (0xE9): both IndexEditorViewModel and CompareViewModel refuse editing cleanly
            var ie_lat = new IndexEditorViewModel (session, settings, new FileTarget ("latin.txt"));
            pump_until (() => !ie_lat.busy);
            bool lat_res = true;
            bool lat_done = false;
            ie_lat.begin_edit.begin ((o, r) => { lat_res = ie_lat.begin_edit.end (r); lat_done = true; });
            pump_until (() => lat_done);
            assert (!lat_res && !ie_lat.editing);
            assert (ie_lat.edit_error == "Only UTF-8 text files can be edited");
            ie_lat.dispose_vm ();

            var cmp_lat = new CompareViewModel (session, settings, new FileTarget ("latin.txt"));
            pump_until (() => !cmp_lat.changes.busy && !cmp_lat.probing_file);
            lat_res = true;
            lat_done = false;
            cmp_lat.begin_edit.begin ((o, r) => { lat_res = cmp_lat.begin_edit.end (r); lat_done = true; });
            pump_until (() => lat_done);
            assert (!lat_res && !cmp_lat.editing);
            assert (cmp_lat.save_error == "Only UTF-8 text files can be edited");
            cmp_lat.dispose_vm ();

            uint8[] wt_after;
            FileUtils.get_data (Path.build_filename (tmp, "latin.txt"), out wt_after);
            assert (wt_after.length == latin_wt.length && Memory.cmp (wt_after, latin_wt, latin_wt.length) == 0);
            Bytes? idx_after = null;
            bool idx_done = false;
            cli.read_blob.begin (session.info, new NoGit.Git.BlobSpec (NoGit.Git.BlobKind.INDEX, "latin.txt"), null, (o, r) => {
                try { idx_after = cli.read_blob.end (r); } catch (GLib.Error e) { error (e.message); }
                idx_done = true;
            });
            pump_until (() => idx_done);
            assert (idx_after.compare (new Bytes (latin_idx)) == 0);

            // Lost-update guard in IndexEditorViewModel + reload_edit_from_index
            var ie = new IndexEditorViewModel (session, settings, new FileTarget ("edit.txt"));
            pump_until (() => !ie.busy);
            bool began = false;
            ie.begin_edit.begin ((o, r) => { assert (ie.begin_edit.end (r)); began = true; });
            pump_until (() => began);

            OpOutcome? conc_out = null;
            session.operations.write_index_entry.begin ("edit.txt", new Bytes ("v1-concurrent\n".data), null, false, (o, r) => {
                conc_out = session.operations.write_index_entry.end (r);
            });
            pump_until (() => conc_out != null && conc_out.ok);

            ie.editable_text = "v1-stale\n";
            OpOutcome? stale_out = null;
            ie.save.begin ((o, r) => { stale_out = ie.save.end (r); });
            pump_until (() => stale_out != null);
            assert (!stale_out.ok && stale_out.error is GitError.CONFLICT);
            assert (ie.edit_error != null && "changed since editing started" in ie.edit_error);

            string idx_show = "";
            string err_s = "";
            int st = 0;
            Process.spawn_command_line_sync ("git -C %s show :edit.txt".printf (Shell.quote (tmp)), out idx_show, out err_s, out st);
            assert (idx_show == "v1-concurrent\n");

            bool rel_ok = false;
            bool rel_done = false;
            ie.reload_edit_from_index.begin ((o, r) => { rel_ok = ie.reload_edit_from_index.end (r); rel_done = true; });
            pump_until (() => rel_done);
            assert (rel_ok && !ie.dirty && ie.editable_text == "v1-concurrent\n");
            ie.dispose_vm ();

            // unstage_all with staged rename leaves nothing staged
            run_git_sync (tmp, "mv old_r.txt new_r.txt");
            bool ref_done = false;
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                ref_done = true;
            });
            pump_until (() => ref_done);
            OpOutcome? uns_out = null;
            session.operations.unstage_all.begin ((o, r) => { uns_out = session.operations.unstage_all.end (r); });
            pump_until (() => uns_out != null && uns_out.ok);
            Process.spawn_command_line_sync ("git -C %s diff --cached --name-only".printf (Shell.quote (tmp)), out idx_show, out err_s, out st);
            assert (idx_show.strip () == "");

            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Index Editor review VM test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp)); } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_compare_vm_symlink_and_size_limit () {
        string? tmp = null;
        string? outside_dir = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-cmp-sym-XXXXXX");
            outside_dir = DirUtils.make_tmp ("nogit-cmp-out-XXXXXX");
            string outside_file = Path.build_filename (outside_dir, "secret.txt");
            FileUtils.set_contents (outside_file, "outside-secret\n");

            run_git_sync (tmp, "init -q -b main");
            run_git_sync (tmp, "config user.name 'Test User'");
            run_git_sync (tmp, "config user.email 'test@example.com'");
            FileUtils.set_contents (Path.build_filename (tmp, "big.txt"), "small\n");
            FileUtils.symlink ("initial-target", Path.build_filename (tmp, "ext_link.txt"));
            run_git_sync (tmp, "add ext_link.txt big.txt");
            run_git_sync (tmp, "commit -q -m 'base'");
            FileUtils.unlink (Path.build_filename (tmp, "ext_link.txt"));
            FileUtils.symlink (outside_file, Path.build_filename (tmp, "ext_link.txt"));
            FileUtils.set_contents (Path.build_filename (tmp, "big.txt"), string.nfill (1200, 'x') + "\n");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            settings.max_diff_bytes = 1024;
            var cli = new NoGit.Git.CliBackend ();
            var services = new AppServices (cli, settings, null, 0, false, false);
            RepositorySession? session = null;
            services.open_repository.begin (File.new_for_path (tmp), null, (o, r) => {
                try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => session != null && session.status != null && !session.is_refreshing);

            // Symlink in work tree to outside file: can_edit == false, forced begin_edit refused
            var cmp_link = new CompareViewModel (session, settings, new FileTarget ("ext_link.txt"));
            pump_until (() => !cmp_link.changes.busy && !cmp_link.probing_file);
            assert (!cmp_link.can_edit);
            assert (cmp_link.right_note == "Symbolic link — read-only");
            bool link_ok = true;
            bool link_done = false;
            cmp_link.begin_edit.begin ((o, r) => { link_ok = cmp_link.begin_edit.end (r); link_done = true; });
            pump_until (() => link_done);
            assert (!link_ok && !cmp_link.editing && cmp_link.save_error != null);
            string ext_after;
            FileUtils.get_contents (outside_file, out ext_after);
            assert (ext_after == "outside-secret\n");
            cmp_link.dispose_vm ();

            // File above settings.max_diff_bytes refuses editing cleanly
            var cmp_big = new CompareViewModel (session, settings, new FileTarget ("big.txt"));
            pump_until (() => !cmp_big.changes.busy && !cmp_big.probing_file);
            bool big_ok = true;
            bool big_done = false;
            cmp_big.begin_edit.begin ((o, r) => { big_ok = cmp_big.begin_edit.end (r); big_done = true; });
            pump_until (() => big_done);
            assert (!big_ok && !cmp_big.editing && cmp_big.save_error != null);
            cmp_big.dispose_vm ();

            services.shutdown ();
        } catch (GLib.Error e) {
            error ("Compare symlink/size VM test failed: %s", e.message);
        } finally {
            if (tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp)); } catch (GLib.Error _e) {}
            }
            if (outside_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (outside_dir)); } catch (GLib.Error _e) {}
            }
        }
    }

    private static void test_add_branch_and_input_dialog_view_models () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        // AddBranchViewModel validation & dynamic suggestions from repo refs
        var vm = new AddBranchViewModel (session);
        assert (vm.start_point == "HEAD");
        assert (session.head.branch in vm.banner_title && session.head.oid.short_hex () in vm.banner_title);
        assert (!vm.can_create && !vm.has_error);
        assert (vm.suggestions.size > 0 && vm.suggestions.contains ("feature/"));

        foreach (unowned string bad in new string[] {
            "-leading", "HEAD", "@", "a..b", "a@{b}", "a//b", "/lead", "trail/",
            "bad space", "tilde~1", "caret^", "col:on", "q?mark", "star*", "br[ack",
            ".hidden", "foo/.bar", "foo.lock", "foo.lock/bar", "end."
        }) {
            vm.branch_name = bad;
            assert (!vm.can_create);
            assert (vm.has_error && vm.error_message != "");
        }

        // Duplicate local branch
        vm.branch_name = "develop";
        assert (!vm.can_create);
        assert (vm.has_error && "already exists" in vm.error_message);

        // Valid branch name
        vm.branch_name = "feature/step56-vm";
        assert (vm.can_create && !vm.has_error && vm.error_message == "");
        vm.dispose_vm ();

        // Explicit start commit & label
        var oid = fake.primary_state.head.oid;
        var vm_at = new AddBranchViewModel (session, oid, "release-tag");
        assert (vm_at.start_point == oid.hex);
        assert ("release-tag" in vm_at.banner_title && oid.short_hex () in vm_at.banner_title);
        vm_at.dispose_vm ();

        // Finding 9: HEAD banner names branch & short commit id when start_commit == null
        var vm_head = new AddBranchViewModel (session);
        assert (!vm_head.is_unborn);
        assert (session.head.branch in vm_head.banner_title && session.head.oid.short_hex () in vm_head.banner_title);
        vm_head.dispose_vm ();

        // Finding 4: Branch-vs-folder path collision checks in Add Branch & Rename
        var vm_col = new AddBranchViewModel (session);
        vm_col.branch_name = "develop/nested";
        assert (!vm_col.can_create && vm_col.has_error && "can't be both a branch and a folder" in vm_col.error_message);
        // Existing feature/ branch in demo repo -> creating plain 'feature' is rejected
        string? nested_prefix_branch = null;
        foreach (var rf in session.refs) {
            if (rf.kind == RefKind.LOCAL_BRANCH && "/" in rf.short_name) {
                nested_prefix_branch = rf.short_name.substring (0, rf.short_name.index_of_char ('/'));
                break;
            }
        }
        assert (nested_prefix_branch != null);
        vm_col.branch_name = nested_prefix_branch;
        assert (!vm_col.can_create && vm_col.has_error && "can't be both a branch and a folder" in vm_col.error_message);
        vm_col.dispose_vm ();

        // InputDialogViewModel for rename and remote tracking conflict (incl. folder collision)
        var ren = InputDialogViewModel.for_rename_branch (session, "develop");
        assert (!ren.can_accept);
        assert (ren.has_error);
        ren.value = "bad..branch";
        assert (!ren.can_accept && ren.has_error);
        ren.value = "develop/sub";
        assert (ren.can_accept && !ren.has_error);   // R1: renaming branch into its own subfolder is valid
        ren.value = nested_prefix_branch;
        assert (!ren.can_accept && ren.has_error && "can't be both a branch and a folder" in ren.error_message);
        ren.value = "develop-renamed";
        assert (ren.can_accept && !ren.has_error);

        // R1 reverse direction: renaming unique nested branch "alone/sub" -> "alone" ignores old name
        fake.primary_state.refs.add (new Ref (
            "refs/heads/alone/sub", "alone/sub", RefKind.LOCAL_BRANCH, oid, oid, false
        ));
        bool alone_refreshed = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => {
            session.refresh_now.end (r);
            alone_refreshed = true;
        });
        pump_until (() => alone_refreshed);
        var ren_rev = InputDialogViewModel.for_rename_branch (session, "alone/sub");
        ren_rev.value = "alone";
        assert (ren_rev.can_accept && !ren_rev.has_error);

        var trk = InputDialogViewModel.for_local_branch_name (session, "origin/develop", "develop");
        assert (!trk.can_accept && trk.has_error);
        trk.value = "develop-local";
        assert (trk.can_accept && !trk.has_error);

        // Finding 5: Unborn repository disables Create, keeps Create and switch working
        fake.primary_state.head = new HeadInfo ("main", null, false, true);
        fake.primary_state.refs.clear ();
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        bool unborn_refreshed = false;
        session.refresh_now.begin (RefreshScope.HEAD | RefreshScope.REFS, (o, r) => {
            session.refresh_now.end (r);
            unborn_refreshed = true;
        });
        pump_until (() => unborn_refreshed);
        var vm_unborn = new AddBranchViewModel (session);
        assert (vm_unborn.is_unborn);
        assert ("No commits yet" in vm_unborn.banner_subtitle);
        vm_unborn.branch_name = "feature/unborn";
        assert (!vm_unborn.can_create_only && vm_unborn.can_create);
        OpOutcome? unborn_create_out = null;
        vm_unborn.create.begin (true, false, (o, r) => {
            unborn_create_out = vm_unborn.create.end (r);
        });
        pump_until (() => unborn_create_out != null);
        assert (unborn_create_out.ok && session.head.unborn && session.head.branch == "feature/unborn");
        vm_unborn.dispose_vm ();

        services.shutdown ();
    }

    private static void test_tags_and_stashes_view_models () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var branches = new BranchesPanelViewModel (session);
        assert (branches.has_stashes);
        assert (branches.stash_at (0) != null);

        // Add Tag InputDialogViewModel checks invalid, existing, folder-collision (Finding 7), target display & optional message
        var oid = fake.primary_state.head.oid;
        fake.primary_state.refs.add (new Ref ("refs/tags/v1", "v1", RefKind.TAG, oid, oid, false));
        fake.primary_state.refs.add (new Ref ("refs/tags/v2/rc1", "v2/rc1", RefKind.TAG, oid, oid, false));
        bool tag_ref_sync = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => {
            session.refresh_now.end (r);
            tag_ref_sync = true;
        });
        pump_until (() => tag_ref_sync);

        var tag_vm = InputDialogViewModel.for_add_tag (session, oid, "HEAD");
        assert (tag_vm.show_message && !tag_vm.can_accept);
        assert (oid.short_hex () in tag_vm.banner_subtitle);
        tag_vm.value = "bad..tag";
        assert (!tag_vm.can_accept && tag_vm.has_error);
        tag_vm.value = "v1/rc1";
        assert (!tag_vm.can_accept && tag_vm.has_error && "can't be both a tag and a folder" in tag_vm.error_message);
        tag_vm.value = "v2";
        assert (!tag_vm.can_accept && tag_vm.has_error && "can't be both a tag and a folder" in tag_vm.error_message);
        if (branches.tags.get_n_items () > 0) {
            var existing_tag = branches.tags.get_item (0) as BranchRow;
            tag_vm.value = existing_tag.name;
            assert (!tag_vm.can_accept && "already exists" in tag_vm.error_message);
        }
        tag_vm.value = "v9.9.9";
        tag_vm.message = "Release note";
        assert (tag_vm.can_accept && !tag_vm.has_error);

        // Save Stash InputDialogViewModel allows empty message and shows both checkboxes
        var stash_vm = InputDialogViewModel.for_save_stash (session);
        assert (stash_vm.allow_empty_entry && stash_vm.can_accept);
        assert (stash_vm.show_check1 && stash_vm.check1_label == "Include untracked files");
        assert (stash_vm.show_check2 && stash_vm.check2_label == "Keep staged changes");

        // BranchesPanelViewModel.has_local_changes tracks clean vs dirty status (Finding 3)
        assert (branches.has_local_changes);
        var st_fake = fake.primary_state;
        st_fake.conflict_by_path.clear ();
        st_fake.index_files.clear ();
        st_fake.worktree_files.clear ();
        foreach (var he in st_fake.head_files.entries) {
            st_fake.index_files.set (he.key, he.value);
            st_fake.worktree_files.set (he.key, he.value);
        }
        st_fake.rebuild_status ();
        bool clean_sync = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r);
            clean_sync = true;
        });
        pump_until (() => clean_sync);
        assert (!branches.has_local_changes);

        // Dropping all stashes flips BranchesPanelViewModel.has_stashes to false
        while (branches.has_stashes) {
            OpOutcome? drop_out = null;
            session.operations.stash_drop.begin (0, branches.stash_at (0).oid, (o, r) => {
                drop_out = session.operations.stash_drop.end (r);
            });
            pump_until (() => drop_out != null && drop_out.ok);
        }
        assert (!branches.has_stashes && branches.stash_at (0) == null);

        branches.dispose_vm ();
        services.shutdown ();
    }

    private static void test_reset_revert_undo_and_recyclable_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.rebuild_status ();

        var status_vm = new RepositoryStatusViewModel (session);
        var graph = new GraphPanelViewModel (session, settings);
        var box_vm = new CommitBoxViewModel (session, settings);
        pump_until (() => !graph.loading);

        // Push a new local commit so branch ahead > 0 -> can_undo_commit becomes true
        st.worktree_files.set ("vm58.txt", new GLib.Bytes ("hello\n".data));
        st.index_files.set ("vm58.txt", new GLib.Bytes ("hello\n".data));
        st.rebuild_status ();
        Oid base_oid = st.head.oid;
        OpOutcome? cm_out = null;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "Undo target commit" }, (o, r) => {
            cm_out = session.operations.commit.end (r);
        });
        pump_until (() => cm_out != null && cm_out.ok && !graph.loading && graph.row_of_oid (cm_out.commit_oid.hex) >= 0);
        Oid created_oid = cm_out.commit_oid;
        assert (graph.row_of_oid (created_oid.hex) >= 0);

        // Set upstream ahead == 0 -> can_undo_commit false, ahead == 1 -> true
        var orig_br = st.status.branch;
        st.status = new StatusSnapshot (
            new BranchStatus (orig_br.oid, orig_br.head, "origin/main", 0, 0, orig_br.stash_count),
            st.status.entries
        );
        bool ref0 = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); ref0 = true; });
        pump_until (() => ref0);
        // FakeGitBackend status keeps its own BranchStatus? Test both Ref.upstream and ahead > 0 via state:
        // Replace current local ref upstream directly to simulate ahead == 0 vs ahead == 1
        for (int i = 0; i < st.refs.size; i++) {
            var rf = st.refs.get (i);
            if (rf.is_head && rf.kind == RefKind.LOCAL_BRANCH) {
                st.refs.set (i, new Ref (
                    rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, true,
                    rf.symref_target, new UpstreamTrack ("origin/" + rf.short_name, 0, 0, false), "origin"
                ));
            }
        }
        bool ref_up0 = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => { session.refresh_now.end (r); ref_up0 = true; });
        pump_until (() => ref_up0);
        assert (!status_vm.can_undo_commit);

        for (int i = 0; i < st.refs.size; i++) {
            var rf = st.refs.get (i);
            if (rf.is_head && rf.kind == RefKind.LOCAL_BRANCH) {
                st.refs.set (i, new Ref (
                    rf.full_name, rf.short_name, rf.kind, rf.target, rf.peeled, true,
                    rf.symref_target, new UpstreamTrack ("origin/" + rf.short_name, 1, 0, false), "origin"
                ));
            }
        }
        bool ref_up1 = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => { session.refresh_now.end (r); ref_up1 = true; });
        pump_until (() => ref_up1);
        pump_until (() => status_vm.can_undo_commit);

        // Soft reset + draft propagation updates CommitBoxViewModel.message
        OpOutcome? rst_out = null;
        session.operations.reset.begin (base_oid, NoGit.Git.ResetMode.SOFT, (o, r) => {
            rst_out = session.operations.reset.end (r);
        });
        pump_until (() => rst_out != null && rst_out.ok && !graph.loading && graph.row_of_oid (created_oid.hex) < 0);
        settings.set_commit_draft (session.repo_key, "Undo target commit");
        assert (box_vm.message == "Undo target commit");

        // After reset away, created_oid is gone when show_recyclable == false, visible & recyclable when true;
        // a live stash does not appear as a recyclable commit in GraphPanelViewModel
        assert (graph.row_of_oid (created_oid.hex) < 0);
        st.worktree_files.set ("vm_stash58.txt", new GLib.Bytes ("stashed\n".data));
        st.rebuild_status ();
        OpOutcome? st_out = null;
        session.operations.stash_push.begin ("vm live stash", true, false, false, (o, r) => {
            st_out = session.operations.stash_push.end (r);
        });
        pump_until (() => st_out != null && st_out.ok);
        assert (st.stashes.size >= 1);
        Oid stash_oid = st.stashes.get (0).oid;

        graph.show_recyclable = true;
        pump_until (() => !graph.loading && graph.row_of_oid (created_oid.hex) >= 0);
        int rec_row = graph.row_of_oid (created_oid.hex);
        assert (graph.is_recyclable_at (rec_row));
        assert (graph.row_of_oid (stash_oid.hex) < 0);

        // Recovering via creating a branch at created_oid removes it from recyclable set
        OpOutcome? br_out = null;
        session.operations.create_branch.begin ("recovered-58", created_oid.hex, false, false, false, (o, r) => {
            br_out = session.operations.create_branch.end (r);
        });
        pump_until (() => br_out != null && br_out.ok && !graph.loading && graph.row_of_oid (created_oid.hex) >= 0 && !graph.is_recyclable_at (graph.row_of_oid (created_oid.hex)));
        int rec_after = graph.row_of_oid (created_oid.hex);
        assert (rec_after >= 0 && !graph.is_recyclable_at (rec_after));

        // Merge commit at HEAD -> can_undo_commit == false (Finding 3), REBASING -> can_reset == false (Finding 6)
        var merge_parents = new Gee.ArrayList<Oid?> ();
        merge_parents.add (base_oid);
        merge_parents.add (created_oid);
        Oid merge_oid = Oid.parse ("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
        var sig_m = new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_local ());
        var merge_cm = new Commit (merge_oid, merge_parents, sig_m, sig_m, "Merge branch 'side'");
        st.commits.insert (0, merge_cm);
        st.details_by_oid.set (merge_oid.hex, new CommitDetails (merge_cm, "Merge branch 'side'", "", new Gee.ArrayList<FileChange> ()));
        st.head = new HeadInfo (st.head.branch, merge_oid, false, false);
        bool ref_merge = false;
        session.refresh_now.begin (RefreshScope.HEAD | RefreshScope.REFS, (o, r) => {
            session.refresh_now.end (r);
            ref_merge = true;
        });
        pump_until (() => ref_merge);
        for (int k = 0; k < 20; k++) {
            GLib.MainContext.default ().iteration (false);
        }
        assert (!status_vm.can_undo_commit);

        st.state = RepoState.REBASING;
        bool ref_reb = false;
        session.refresh_now.begin (RefreshScope.STATE, (o, r) => { session.refresh_now.end (r); ref_reb = true; });
        pump_until (() => ref_reb && status_vm.in_abortable_state);
        assert (status_vm.abort_label == "Abort Rebase");
        assert (!status_vm.can_reset);
        st.state = RepoState.CLEAN;
        bool ref_clean = false;
        session.refresh_now.begin (RefreshScope.STATE, (o, r) => { session.refresh_now.end (r); ref_clean = true; });
        pump_until (() => ref_clean && !status_vm.in_abortable_state);
        assert (status_vm.can_reset);

        box_vm.dispose_vm ();
        graph.dispose_vm ();
        status_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_repo_settings_and_init_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.config != null && !session.is_refreshing);

        var vm = new RepoSettingsViewModel (session);
        assert (vm.user_name == "" && vm.user_email == "");
        assert ("Stuart Corrans" in vm.effective_identity_hint);
        assert (vm.remotes.get_n_items () == 1);
        assert (vm.selected_remote != null && vm.selected_remote.name == "origin");

        // Identity save sets local overrides; empty save unsets back to global
        vm.user_name = "Local Author";
        vm.user_email = "local@example.com";
        bool id_saved = false;
        vm.save_identity.begin ((o, r) => { id_saved = vm.save_identity.end (r); });
        pump_until (() => id_saved);
        assert (session.config.get_string ("user.name") == "Local Author");
        assert (session.config.get_string ("user.email") == "local@example.com");

        vm.user_name = "";
        vm.user_email = "";
        bool id_cleared = false;
        vm.save_identity.begin ((o, r) => { id_cleared = vm.save_identity.end (r); });
        pump_until (() => id_cleared);
        assert (session.config.get_string ("user.name") == "Stuart Corrans");

        // Syntactic URL validation + add / rename / set-url / remove
        assert (NoGit.Git.RefNameRules.validate_remote_url ("https://example.com/org/repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("git@github.com:org/repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("/tmp/bare-repo.git") == null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("not a url") != null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("https://") != null);
        assert (NoGit.Git.RefNameRules.validate_remote_url ("-opt") != null);

        assert (!vm.has_unsaved_remote_edits ());
        vm.begin_add_remote ();
        assert (!vm.has_unsaved_remote_edits ());
        vm.remote_name_input = "upstream";
        assert (vm.has_unsaved_remote_edits ());
        vm.remote_url_input = "bad url";
        assert (!vm.can_apply_remote && vm.remote_validation_error != null);

        vm.remote_url_input = "https://example.com/upstream.git";
        assert (vm.can_apply_remote && vm.remote_validation_error == null);
        bool added = false;
        vm.apply_remote_form.begin ((o, r) => { added = vm.apply_remote_form.end (r); });
        pump_until (() => added && session.config.get_string ("remote.upstream.url") != null);
        assert (vm.remotes.get_n_items () == 2);
        assert (!vm.has_unsaved_remote_edits ());

        vm.select_remote_by_name ("upstream");
        vm.remote_name_input = "mirror";
        vm.remote_url_input = "git@example.com:team/mirror.git";
        assert (vm.can_apply_remote);
        bool updated = false;
        vm.apply_remote_form.begin ((o, r) => { updated = vm.apply_remote_form.end (r); });
        pump_until (() => updated && session.config.get_string ("remote.mirror.url") == "git@example.com:team/mirror.git");
        assert (session.config.get_string ("remote.upstream.url") == null);

        vm.select_remote_by_name ("mirror");
        bool removed = false;
        vm.remove_selected_remote.begin ((o, r) => { removed = vm.remove_selected_remote.end (r); });
        pump_until (() => removed && vm.remotes.get_n_items () == 1);

        // Performance toggles: untrackedCache & fsmonitor config updates
        bool uc_ok = false;
        vm.set_untracked_cache_async.begin (true, (o, r) => { uc_ok = vm.set_untracked_cache_async.end (r); });
        pump_until (() => uc_ok && vm.untracked_cache_enabled);
        assert (session.config.get_string ("core.untrackedCache") == "true");

        bool fsm_ok = false;
        vm.set_fsmonitor_async.begin (true, (o, r) => { fsm_ok = vm.set_fsmonitor_async.end (r); });
        pump_until (() => fsm_ok && vm.fsmonitor_enabled);
        assert (session.config.get_string ("core.fsmonitor") == "true");

        // Repository intake: init, and the nested refusal on disk (RepositoryIntake)
        string? tmp = null;
        try {
            tmp = DirUtils.make_tmp ("nogit-vm-init-XXXXXX");
            string repo_dir = Path.build_filename (tmp, "fresh-repo");
            DirUtils.create_with_parents (repo_dir, 0755);
            string? inited = null;
            RepositoryIntake.init_repository.begin (services, repo_dir, null, false, null, (o, r) => {
                try { inited = RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => inited != null);
            assert (RepositoryIntake.is_same_path (repo_dir, repo_dir + "/"));
            assert (!RepositoryIntake.is_same_path (repo_dir, Path.build_filename (repo_dir, "nested")));
            assert (inited == NoGit.Core.PathUtil.canonical_path (repo_dir));

            // Real .git folder inside repo_dir/sub triggers nested refusal unless allow_nested == true
            string sub = Path.build_filename (repo_dir, "nested");
            DirUtils.create_with_parents (Path.build_filename (repo_dir, ".git"), 0755);
            DirUtils.create_with_parents (sub, 0755);
            GLib.Error? nested_err = null;
            bool nested_done = false;
            RepositoryIntake.init_repository.begin (services, sub, "main", false, null, (o, r) => {
                try { RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { nested_err = e; }
                nested_done = true;
            });
            pump_until (() => nested_done);
            assert (nested_err != null && "already inside" in nested_err.message);

            string? nested_ok = null;
            RepositoryIntake.init_repository.begin (services, sub, "main", true, null, (o, r) => {
                try { nested_ok = RepositoryIntake.init_repository.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            pump_until (() => nested_ok != null);
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (tmp != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (tmp)); } catch (GLib.Error _e) {}
            }
        }

        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_branch_commands_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var st = fake.primary_state;
        // Clean tree first for deterministic branch / delete / switch tests
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.rebuild_status ();
        bool clean_synced = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r);
            clean_synced = true;
        });
        pump_until (() => clean_synced);

        var branches = new BranchesPanelViewModel (session);
        string current = session.head.branch;
        Oid start_oid = session.head.oid;

        // 1. Delete branch: current -> BLOCKED; merged -> DONE; unmerged -> NEEDS_FORCE -> force DONE
        var blocked = BranchCommands.precheck_delete_branch (session, current);
        assert (blocked != null && blocked.status == DeleteBranchStatus.BLOCKED);
        assert ("currently checked out" in blocked.prompt_body);

        OpOutcome? create_merged = null;
        session.operations.create_branch.begin ("merged-br", start_oid.hex, false, false, false, (o, r) => {
            create_merged = session.operations.create_branch.end (r);
        });
        pump_until (() => create_merged != null && create_merged.ok);

        DeleteBranchStepResult? del_merged = null;
        BranchCommands.try_delete_branch.begin (session, "merged-br", false, (o, r) => {
            del_merged = BranchCommands.try_delete_branch.end (r);
        });
        pump_until (() => del_merged != null);
        assert (del_merged.status == DeleteBranchStatus.DONE && del_merged.outcome.ok);
        assert (!branches.has_local_branch ("merged-br"));

        // Create unmerged branch by making an extra commit on it, then switch back to current
        OpOutcome? create_unmerged = null;
        session.operations.create_branch.begin ("unmerged-br", start_oid.hex, true, false, false, (o, r) => {
            create_unmerged = session.operations.create_branch.end (r);
        });
        pump_until (() => create_unmerged != null && create_unmerged.ok && session.head.branch == "unmerged-br");
        st.worktree_files.set ("unmerged_cmd.txt", new GLib.Bytes ("u\n".data));
        st.index_files.set ("unmerged_cmd.txt", new GLib.Bytes ("u\n".data));
        st.rebuild_status ();
        OpOutcome? cm_unmerged = null;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "Unmerged tip" }, (o, r) => {
            cm_unmerged = session.operations.commit.end (r);
        });
        pump_until (() => cm_unmerged != null && cm_unmerged.ok);

        OpOutcome? sw_back = null;
        BranchCommands.switch_local_branch.begin (session, current, (o, r) => {
            sw_back = BranchCommands.switch_local_branch.end (r);
        });
        pump_until (() => sw_back != null && sw_back.ok && session.head.branch == current);

        int unsuppressed_failures = 0;
        ulong alert_sig = session.operations.operation_finished.connect ((outc) => {
            if (!outc.ok && !outc.is_error_suppressed ()) {
                unsuppressed_failures++;
            }
        });
        DeleteBranchStepResult? del_unmerged = null;
        BranchCommands.try_delete_branch.begin (session, "unmerged-br", false, (o, r) => {
            del_unmerged = BranchCommands.try_delete_branch.end (r);
        });
        pump_until (() => del_unmerged != null);
        assert (del_unmerged.status == DeleteBranchStatus.NEEDS_FORCE);
        assert ("not fully merged" in del_unmerged.prompt_body);
        assert (del_unmerged.outcome != null && del_unmerged.outcome.is_error_suppressed ());
        assert (unsuppressed_failures == 0);
        session.operations.disconnect (alert_sig);

        DeleteBranchStepResult? force_del = null;
        BranchCommands.try_delete_branch.begin (session, "unmerged-br", true, (o, r) => {
            force_del = BranchCommands.try_delete_branch.end (r);
        });
        pump_until (() => force_del != null);
        assert (force_del.status == DeleteBranchStatus.DONE && force_del.outcome.ok);
        assert (!branches.has_local_branch ("unmerged-br"));

        // 2. Rename branch and detached HEAD checkout
        OpOutcome? ren_out = null;
        session.operations.rename_branch.begin (current, "renamed-current", (o, r) => {
            ren_out = session.operations.rename_branch.end (r);
        });
        pump_until (() => ren_out != null && ren_out.ok && session.head.branch == "renamed-current");
        OpOutcome? ren_back = null;
        session.operations.rename_branch.begin ("renamed-current", current, (o, r) => {
            ren_back = session.operations.rename_branch.end (r);
        });
        pump_until (() => ren_back != null && ren_back.ok && session.head.branch == current);

        OpOutcome? det_out = null;
        session.operations.switch_to.begin (new SwitchTarget.detached (start_oid), false, false, (o, r) => {
            det_out = session.operations.switch_to.end (r);
        });
        pump_until (() => det_out != null && det_out.ok && session.head.detached);
        OpOutcome? sw_main = null;
        BranchCommands.switch_local_branch.begin (session, current, (o, r) => {
            sw_main = BranchCommands.switch_local_branch.end (r);
        });
        pump_until (() => sw_main != null && sw_main.ok && !session.head.detached);

        // 3. prepare_remote_switch classification: READY, TRACKING_EXISTS, NAME_COLLISION
        st.refs.add (new Ref ("refs/remotes/origin/brand-new", "origin/brand-new", RefKind.REMOTE_BRANCH, start_oid, start_oid, false));
        st.refs.add (new Ref ("refs/remotes/origin/colliding", "origin/colliding", RefKind.REMOTE_BRANCH, start_oid, start_oid, false));
        st.refs.add (new Ref ("refs/heads/colliding", "colliding", RefKind.LOCAL_BRANCH, start_oid, start_oid, false));
        st.refs.add (new Ref ("refs/remotes/origin/tracked-br", "origin/tracked-br", RefKind.REMOTE_BRANCH, start_oid, start_oid, false));
        st.refs.add (new Ref (
            "refs/heads/tracked-br", "tracked-br", RefKind.LOCAL_BRANCH, start_oid, start_oid, false,
            null, new UpstreamTrack ("refs/remotes/origin/tracked-br", 0, 0, false), "origin"
        ));
        bool refs_synced = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => { session.refresh_now.end (r); refs_synced = true; });
        pump_until (() => refs_synced && branches.has_local_branch ("tracked-br"));

        var plan_ready = BranchCommands.prepare_remote_switch (session, branches, "origin/brand-new");
        assert (plan_ready.kind == RemoteSwitchKind.READY && plan_ready.default_local == "brand-new");
        var plan_track = BranchCommands.prepare_remote_switch (session, branches, "origin/tracked-br");
        assert (plan_track.kind == RemoteSwitchKind.TRACKING_EXISTS && plan_track.default_local == "tracked-br");
        var plan_coll = BranchCommands.prepare_remote_switch (session, branches, "origin/colliding");
        assert (plan_coll.kind == RemoteSwitchKind.NAME_COLLISION && plan_coll.default_local == "colliding");

        // 4. stash_and_retry: tracked+untracked success, NOTHING_TO_COMMIT retry, STASH_FAILED, RETRY_FAILED
        OpOutcome? target_br = null;
        session.operations.create_branch.begin ("target-sw", start_oid.hex, false, false, false, (o, r) => {
            target_br = session.operations.create_branch.end (r);
        });
        pump_until (() => target_br != null && target_br.ok);

        st.worktree_files.set ("tracked_dirty.txt", new GLib.Bytes ("dirty\n".data));
        st.worktree_files.set ("untracked_dirty.txt", new GLib.Bytes ("untracked\n".data));
        st.rebuild_status ();
        bool dirty_sync = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); dirty_sync = true; });
        pump_until (() => dirty_sync);

        int stashes_before = session.stashes.size;
        StashRetryResult? res_ok = null;
        BranchCommands.stash_and_retry.begin (session, true, new NoGit.Git.SwitchTarget.local ("target-sw"), null, null, (o, r) => {
            res_ok = BranchCommands.stash_and_retry.end (r);
        });
        pump_until (() => res_ok != null);
        assert (res_ok.status == StashRetryStatus.DONE && res_ok.stash_saved);
        assert (session.head.branch == "target-sw");
        assert (session.stashes.size == stashes_before + 1);

        // NOTHING_TO_COMMIT during stash -> still retries switch cleanly with stash_saved == false
        fake.fail_next (new GitError.NOTHING_TO_COMMIT ("nothing to commit"), "stash_push");
        StashRetryResult? res_ntc = null;
        BranchCommands.stash_and_retry.begin (session, false, new NoGit.Git.SwitchTarget.local (current), null, null, (o, r) => {
            res_ntc = BranchCommands.stash_and_retry.end (r);
        });
        pump_until (() => res_ntc != null);
        assert (res_ntc.status == StashRetryStatus.DONE && !res_ntc.stash_saved);
        assert (session.head.branch == current);

        // Stash fails -> STASH_FAILED, HEAD unchanged
        fake.fail_next (new GitError.FAILED ("stash lock held"), "stash_push");
        StashRetryResult? res_st_fail = null;
        BranchCommands.stash_and_retry.begin (session, false, new NoGit.Git.SwitchTarget.local ("target-sw"), null, null, (o, r) => {
            res_st_fail = BranchCommands.stash_and_retry.end (r);
        });
        pump_until (() => res_st_fail != null);
        assert (res_st_fail.status == StashRetryStatus.STASH_FAILED);
        assert (res_st_fail.alert_title == "Saving stash Failed");
        assert (session.head.branch == current);

        // Stash succeeds, switch fails -> RETRY_FAILED with stash@{0} notice
        st.worktree_files.set ("dirty2.txt", new GLib.Bytes ("d2\n".data));
        st.rebuild_status ();
        fake.fail_next (new GitError.FAILED ("checkout blocked"), "switch_to");
        StashRetryResult? res_ret_fail = null;
        BranchCommands.stash_and_retry.begin (session, true, new NoGit.Git.SwitchTarget.local ("target-sw"), null, null, (o, r) => {
            res_ret_fail = BranchCommands.stash_and_retry.end (r);
        });
        pump_until (() => res_ret_fail != null);
        assert (res_ret_fail.status == StashRetryStatus.RETRY_FAILED && res_ret_fail.stash_saved);
        assert (res_ret_fail.alert_title == "Switch Failed After Stash");
        assert ("stash@{0}" in res_ret_fail.alert_summary);

        assert ("\n\n• a\n• b" == BranchCommands.format_bullet_paths (
            new Gee.ArrayList<string>.wrap ({ "a", "b" })));
        assert ("x, y" == BranchCommands.format_inline_paths (
            new Gee.ArrayList<string>.wrap ({ "x", "y" })));

        branches.dispose_vm ();
        services.shutdown ();
    }

    private static void test_tag_stash_commands_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var branches = new BranchesPanelViewModel (session);
        Oid head_oid = fake.primary_state.head.oid;

        // Parse stash target + format_stash_detail stale OID guard
        int parsed_idx = -1;
        Oid? parsed_oid = null;
        assert (TagStashCommands.parse_stash_target ("2|" + head_oid.hex, out parsed_idx, out parsed_oid));
        assert (parsed_idx == 2 && parsed_oid != null && Oid.equal (parsed_oid, head_oid));
        assert (TagStashCommands.parse_stash_target ("0", out parsed_idx, out parsed_oid));
        assert (parsed_idx == 0 && parsed_oid == null);
        assert (!TagStashCommands.parse_stash_target ("-1", out parsed_idx, out parsed_oid));
        assert (!TagStashCommands.parse_stash_target ("0|invalid", out parsed_idx, out parsed_oid));

        var s0 = branches.stash_at (0);
        assert (s0 != null);
        assert (s0.message in TagStashCommands.format_stash_detail (branches, 0, s0.oid));
        Oid stale_oid = Oid.parse ("0123456789012345678901234567890123456789");
        assert (TagStashCommands.format_stash_detail (branches, 0, stale_oid) == "stash@{0}");

        // Create & delete tag via TagStashCommands
        OpOutcome? ct = null;
        TagStashCommands.create_tag.begin (session, head_oid, "cmd-tag-1", "Annotated body", (o, r) => {
            ct = TagStashCommands.create_tag.end (r);
        });
        pump_until (() => ct != null && ct.ok);
        OpOutcome? dt = null;
        session.operations.delete_tag.begin ("cmd-tag-1", (o, r) => {
            dt = session.operations.delete_tag.end (r);
        });
        pump_until (() => dt != null && dt.ok);

        // Save, inspect, apply, pop, and drop stash with stale-OID guard
        fake.primary_state.worktree_files.set ("cmd_stash.txt", new GLib.Bytes ("s\n".data));
        fake.primary_state.rebuild_status ();
        int n_before = session.stashes.size;
        OpOutcome? ss = null;
        TagStashCommands.save_stash.begin (session, "cmd saved stash", true, false, (o, r) => {
            ss = TagStashCommands.save_stash.end (r);
        });
        pump_until (() => ss != null && ss.ok && session.stashes.size == n_before + 1);
        Oid top_oid = session.stashes.get (0).oid;

        StashInspectResult? inspect_ok = null;
        TagStashCommands.load_stash_commit.begin (session, top_oid, (o, r) => {
            inspect_ok = TagStashCommands.load_stash_commit.end (r);
        });
        pump_until (() => inspect_ok != null);
        assert (inspect_ok.commit != null && inspect_ok.error_message == null);

        StashInspectResult? inspect_missing = null;
        TagStashCommands.load_stash_commit.begin (session, stale_oid, (o, r) => {
            inspect_missing = TagStashCommands.load_stash_commit.end (r);
        });
        pump_until (() => inspect_missing != null);
        assert (inspect_missing.commit == null && inspect_missing.error_message != null);

        // Stale OID apply and drop fail safely without removing top stash
        OpOutcome? stale_apply = null;
        session.operations.stash_apply.begin (0, true, stale_oid, (o, r) => {
            stale_apply = session.operations.stash_apply.end (r);
        });
        pump_until (() => stale_apply != null);
        assert (!stale_apply.ok && Oid.equal (session.stashes.get (0).oid, top_oid));

        OpOutcome? stale_drop = null;
        session.operations.stash_drop.begin (0, stale_oid, (o, r) => {
            stale_drop = session.operations.stash_drop.end (r);
        });
        pump_until (() => stale_drop != null);
        assert (!stale_drop.ok && Oid.equal (session.stashes.get (0).oid, top_oid));

        // Valid apply (pop=false keeps), then valid drop removes
        OpOutcome? valid_apply = null;
        session.operations.stash_apply.begin (0, false, top_oid, (o, r) => {
            valid_apply = session.operations.stash_apply.end (r);
        });
        pump_until (() => valid_apply != null);
        assert (valid_apply.ok && session.stashes.size == n_before + 1);

        OpOutcome? valid_drop = null;
        session.operations.stash_drop.begin (0, top_oid, (o, r) => {
            valid_drop = session.operations.stash_drop.end (r);
        });
        pump_until (() => valid_drop != null);
        assert (valid_drop.ok && session.stashes.size == n_before);

        branches.dispose_vm ();
        services.shutdown ();
    }

    private static void test_history_commands_vm () {
        var fake = new NoGit.Fixtures.FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);

        var st = fake.primary_state;
        var status_vm = new RepositoryStatusViewModel (session);

        // parse_reset_target
        NoGit.Git.ResetMode parsed_mode;
        Oid? parsed_target;
        Oid head0 = st.head.oid;
        assert (HistoryCommands.parse_reset_target ("hard|" + head0.hex, out parsed_mode, out parsed_target));
        assert (parsed_mode == NoGit.Git.ResetMode.HARD && Oid.equal (parsed_target, head0));
        assert (HistoryCommands.parse_reset_target ("soft|" + head0.hex, out parsed_mode, out parsed_target));
        assert (parsed_mode == NoGit.Git.ResetMode.SOFT);
        assert (!HistoryCommands.parse_reset_target ("bad|" + head0.hex, out parsed_mode, out parsed_target));
        assert (!HistoryCommands.parse_reset_target ("mixed|badoid", out parsed_mode, out parsed_target));

        // Clean repo -> add 1 tracked change + 1 untracked -> count_discardable_changes == 1
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.worktree_files.set ("hc_tracked.txt", new GLib.Bytes ("v1\n".data));
        st.index_files.set ("hc_tracked.txt", new GLib.Bytes ("v1\n".data));
        st.rebuild_status ();
        Oid base_oid = st.head.oid;
        OpOutcome? c1 = null;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "Cmd commit body\n\nSecond paragraph" }, (o, r) => {
            c1 = session.operations.commit.end (r);
        });
        pump_until (() => c1 != null && c1.ok);
        Oid c1_oid = c1.commit_oid;

        st.worktree_files.set ("hc_tracked.txt", new GLib.Bytes ("v2 dirty\n".data));
        st.worktree_files.set ("hc_untracked.txt", new GLib.Bytes ("untracked ignored by discard count\n".data));
        st.rebuild_status ();
        bool s_ref = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); s_ref = true; });
        pump_until (() => s_ref);
        assert (HistoryCommands.count_discardable_changes (session.status) == 1);

        // Reset blocked while in abortable state
        st.state = RepoState.MERGING;
        bool reb_ref = false;
        session.refresh_now.begin (RefreshScope.STATE, (o, r) => { session.refresh_now.end (r); reb_ref = true; });
        pump_until (() => reb_ref && status_vm.in_abortable_state);

        ResetPlan? blk_plan = null;
        HistoryCommands.plan_reset.begin (session, base_oid, NoGit.Git.ResetMode.HARD, status_vm, "parent", (o, r) => {
            blk_plan = HistoryCommands.plan_reset.end (r);
        });
        pump_until (() => blk_plan != null);
        assert (blk_plan.blocked && "Abort Merge" in blk_plan.blocked_body);

        // Abort operation plan & execution restores CLEAN
        var abort_plan = HistoryCommands.plan_abort_operation (status_vm);
        assert (abort_plan.confirm_label == "Abort Merge" && abort_plan.confirm_title == "Abort Merge?");
        OpOutcome? ab_out = null;
        session.operations.abort_operation.begin ((o, r) => {
            ab_out = session.operations.abort_operation.end (r);
        });
        pump_until (() => ab_out != null && ab_out.ok && !status_vm.in_abortable_state);

        // Re-dirty tracked file and verify MIXED + HARD reset plans
        st.worktree_files.set ("hc_tracked.txt", new GLib.Bytes ("v2 dirty\n".data));
        st.rebuild_status ();
        bool d2 = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); d2 = true; });
        pump_until (() => d2);

        ResetPlan? mixed_plan = null;
        HistoryCommands.plan_reset.begin (session, base_oid, NoGit.Git.ResetMode.MIXED, status_vm, "base", (o, r) => {
            mixed_plan = HistoryCommands.plan_reset.end (r);
        });
        pump_until (() => mixed_plan != null);
        assert (!mixed_plan.blocked && !mixed_plan.needs_confirm && mixed_plan.leaving_count >= 1);
        assert (mixed_plan.summary_override != null && "Recyclable Commits" in mixed_plan.summary_override);

        ResetPlan? hard_plan = null;
        HistoryCommands.plan_reset.begin (session, base_oid, NoGit.Git.ResetMode.HARD, status_vm, "base subj", (o, r) => {
            hard_plan = HistoryCommands.plan_reset.end (r);
        });
        pump_until (() => hard_plan != null);
        assert (!hard_plan.blocked && hard_plan.needs_confirm);
        assert (hard_plan.dirty_count == 1 && hard_plan.leaving_count >= 1);
        assert ("1 uncommitted change" in hard_plan.confirm_body && "(base subj)" in hard_plan.confirm_body);

        // Undo Last Commit: draft merge (empty draft, identical draft, non-empty draft -> prepend), execute, merge/root refusal
        UndoCommitPlan? undo_same = null;
        HistoryCommands.prepare_undo_commit.begin (session, "Cmd commit body\n\nSecond paragraph", (o, r) => {
            undo_same = HistoryCommands.prepare_undo_commit.end (r);
        });
        pump_until (() => undo_same != null);
        assert (undo_same.allowed && undo_same.combined_draft == "Cmd commit body\n\nSecond paragraph");
        assert ("placed in commit box" in undo_same.summary);

        UndoCommitPlan? undo_prepend = null;
        HistoryCommands.prepare_undo_commit.begin (session, "Existing WIP draft", (o, r) => {
            undo_prepend = HistoryCommands.prepare_undo_commit.end (r);
        });
        pump_until (() => undo_prepend != null);
        assert (undo_prepend.allowed);
        assert (undo_prepend.combined_draft == "Cmd commit body\n\nSecond paragraph\n\nExisting WIP draft");
        assert ("prepended to draft" in undo_prepend.summary);

        OpOutcome? undo_exec = null;
        HistoryCommands.execute_undo_commit.begin (session, undo_prepend, settings, (o, r) => {
            undo_exec = HistoryCommands.execute_undo_commit.end (r);
        });
        pump_until (() => undo_exec != null && undo_exec.ok && Oid.equal (session.head.oid, base_oid));
        assert (settings.get_commit_draft (session.repo_key) == undo_prepend.combined_draft);

        // load_commit_message (hit + fallback on unknown OID) & revert_commit
        string? loaded_msg = null;
        HistoryCommands.load_commit_message.begin (session, c1_oid, "fallback", (o, r) => {
            loaded_msg = HistoryCommands.load_commit_message.end (r);
        });
        pump_until (() => loaded_msg != null);
        assert (loaded_msg == "Cmd commit body\n\nSecond paragraph");

        Oid missing_oid = Oid.parse ("9999999999999999999999999999999999999999");
        string? fallback_msg = null;
        HistoryCommands.load_commit_message.begin (session, missing_oid, "fallback subj", (o, r) => {
            fallback_msg = HistoryCommands.load_commit_message.end (r);
        });
        pump_until (() => fallback_msg != null);
        assert (fallback_msg == "fallback subj");

        // Clean working tree, commit a tracked change, and verify revert_commit creates a revert commit cleanly
        st.worktree_files.clear ();
        st.index_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.worktree_files.set ("hc_revert.txt", new GLib.Bytes ("rev\n".data));
        st.index_files.set ("hc_revert.txt", new GLib.Bytes ("rev\n".data));
        st.rebuild_status ();
        OpOutcome? c2 = null;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "To revert" }, (o, r) => {
            c2 = session.operations.commit.end (r);
        });
        pump_until (() => c2 != null && c2.ok);
        OpOutcome? rev_out = null;
        session.operations.revert.begin (c2.commit_oid, (o, r) => {
            rev_out = session.operations.revert.end (r);
        });
        pump_until (() => rev_out != null && rev_out.ok);

        // Root commit refusal & Merge commit refusal & Unborn refusal
        Oid root_oid = Oid.parse ("cccccccccccccccccccccccccccccccccccccccc");
        var sig_r = new Signature ("Fake User", "fake@example.com", new GLib.DateTime.now_local ());
        var root_cm = new Commit (root_oid, new Gee.ArrayList<Oid?> (), sig_r, sig_r, "Root commit");
        st.details_by_oid.set (root_oid.hex, new CommitDetails (root_cm, "Root commit", "", new Gee.ArrayList<FileChange> ()));
        st.head = new HeadInfo (st.head.branch, root_oid, false, false);
        bool ref_root = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_root = true; });
        pump_until (() => ref_root && Oid.equal (session.head.oid, root_oid));
        UndoCommitPlan? undo_root = null;
        HistoryCommands.prepare_undo_commit.begin (session, "", (o, r) => {
            undo_root = HistoryCommands.prepare_undo_commit.end (r);
        });
        pump_until (() => undo_root != null);
        assert (!undo_root.allowed && "root commit" in undo_root.refuse_body);

        var merge_parents = new Gee.ArrayList<Oid?> ();
        merge_parents.add (base_oid);
        merge_parents.add (c1_oid);
        Oid merge_oid = Oid.parse ("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");
        var merge_cm = new Commit (merge_oid, merge_parents, sig_r, sig_r, "Merge side");
        st.details_by_oid.set (merge_oid.hex, new CommitDetails (merge_cm, "Merge side", "", new Gee.ArrayList<FileChange> ()));
        st.head = new HeadInfo (st.head.branch, merge_oid, false, false);
        bool ref_m = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_m = true; });
        pump_until (() => ref_m && Oid.equal (session.head.oid, merge_oid));
        UndoCommitPlan? undo_merge = null;
        HistoryCommands.prepare_undo_commit.begin (session, "", (o, r) => {
            undo_merge = HistoryCommands.prepare_undo_commit.end (r);
        });
        pump_until (() => undo_merge != null);
        assert (!undo_merge.allowed && undo_merge.refuse_title == "Cannot Undo Merge Commit");

        st.head = new HeadInfo ("main", null, false, true);
        bool ref_unborn = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_unborn = true; });
        pump_until (() => ref_unborn && session.head.unborn);
        UndoCommitPlan? undo_unborn = null;
        HistoryCommands.prepare_undo_commit.begin (session, "", (o, r) => {
            undo_unborn = HistoryCommands.prepare_undo_commit.end (r);
        });
        pump_until (() => undo_unborn != null);
        assert (!undo_unborn.allowed && "no commit" in undo_unborn.refuse_body);

        status_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_remote_fetch_vm_and_status () {
        var fake = new FakeGitBackend ();
        fake.set_delay ("fetch", 40);
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var status_vm = new RepositoryStatusViewModel (session);
        var branches_vm = new BranchesPanelViewModel (session);

        // Verify BranchGroupRow exposes remote_name for remote groups and null for Tags
        bool saw_origin_group = false;
        for (uint i = 0; i < branches_vm.group_summaries.get_n_items (); i++) {
            var g = (BranchGroupRow) branches_vm.group_summaries.get_item (i);
            if (g.label.has_prefix ("origin ")) {
                assert (g.remote_name == "origin");
                saw_origin_group = true;
            }
            if (g.label.has_prefix ("Tags ")) {
                assert (g.remote_name == null);
            }
        }
        assert (saw_origin_group);

        // Add remote commit and fetch through RemoteCommands.fetch
        fake.primary_state.add_remote_commit ("origin", "main", "Remote VM commit");
        bool saw_net_job = false;
        status_vm.notify["network-job"].connect (() => {
            if (status_vm.network_job != null) saw_net_job = true;
        });

        OpOutcome? out_res = null;
        RemoteCommands.fetch.begin (session, "origin", false, false, (o, r) => {
            out_res = RemoteCommands.fetch.end (r);
        });
        pump_until (() => out_res != null);
        assert (out_res.ok);
        assert (saw_net_job);
        assert (status_vm.network_job == null);
        assert (out_res.summary != null && "origin: 1 branch updated" in out_res.summary);

        // Second fetch with no changes -> "Already up to date"
        OpOutcome? out2 = null;
        RemoteCommands.fetch.begin (session, "origin", false, false, (o, r) => {
            out2 = RemoteCommands.fetch.end (r);
        });
        pump_until (() => out2 != null);
        assert (out2.ok && out2.summary == "Already up to date");

        // background_note mirrors session.background_note; without active flash it drives activity_text
        session.background_note = "Auto-fetch failed: authentication required";
        assert (status_vm.background_note == "Auto-fetch failed: authentication required");

        var status_vm2 = new RepositoryStatusViewModel (session);
        assert (status_vm2.background_note == "Auto-fetch failed: authentication required");
        assert (status_vm2.activity_text == "Auto-fetch failed: authentication required");
        status_vm2.dispose_vm ();

        branches_vm.dispose_vm ();
        status_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_push_commands_dialog_commit_push_and_server_messages () {
        var fake = new FakeGitBackend ();
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var status_vm = new RepositoryStatusViewModel (session);

        // 1. plan_push with upstream & ahead > 0 -> READY
        var p1 = RemoteCommands.plan_push (session);
        assert (p1.kind == PushPlanKind.READY);
        assert (p1.remote == "origin");
        assert (p1.ahead_count == 5);
        assert (!p1.set_upstream);

        // 2. Demo branch is diverged (5 ahead, 1 behind) -> non-forced push fails with REJECTED_NON_FF;
        //    switching to a clean fast-forward branch and pushing 1 commit succeeds and updates ahead to 0.
        OpOutcome? rej_out = null;
        RemoteCommands.execute_push.begin (session, p1, PushTagMode.NONE, null, null, (o, r) => {
            rej_out = RemoteCommands.execute_push.end (r);
        });
        pump_until (() => rej_out != null);
        assert (!rej_out.ok && rej_out.error is GitError.REJECTED_NON_FF);

        // Create branch 'feat/ff-up', push with -u to create upstream with ahead==0, check NOTHING_TO_PUSH,
        // then make 1 commit and push -> "Pushed 1 commit to origin/feat/ff-up" -> NOTHING_TO_PUSH
        bool br_ff = false;
        session.operations.create_branch.begin ("feat/ff-up", "HEAD", true, false, false, (o, r) => {
            session.operations.create_branch.end (r);
            br_ff = true;
        });
        pump_until (() => br_ff);
        OpOutcome? init_push = null;
        RemoteCommands.execute_push.begin (session, RemoteCommands.plan_push (session),
            PushTagMode.NONE, null, null, (o, r) => {
                init_push = RemoteCommands.execute_push.end (r);
            });
        pump_until (() => init_push != null);
        assert (init_push.ok && init_push.summary == "Created origin/feat/ff-up");
        assert (RemoteCommands.plan_push (session).kind == PushPlanKind.NOTHING_TO_PUSH);

        var stg_main = false;
        session.operations.stage_all.begin ((o, r) => { session.operations.stage_all.end (r); stg_main = true; });
        pump_until (() => stg_main);
        bool cm_main = false;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "Main FF commit" }, (o, r) => {
            session.operations.commit.end (r);
            cm_main = true;
        });
        pump_until (() => cm_main);
        var p_main = RemoteCommands.plan_push (session);
        assert (p_main.kind == PushPlanKind.READY && p_main.ahead_count == 1);
        OpOutcome? push_out = null;
        RemoteCommands.execute_push.begin (session, p_main, PushTagMode.NONE, null, null, (o, r) => {
            push_out = RemoteCommands.execute_push.end (r);
        });
        pump_until (() => push_out != null);
        assert (push_out.ok && push_out.summary == "Pushed 1 commit to origin/feat/ff-up");

        var p_none = RemoteCommands.plan_push (session);
        assert (p_none.kind == PushPlanKind.NOTHING_TO_PUSH && p_none.message == "Nothing to push");

        // 3. No upstream + 1 remote -> READY with set_upstream=true
        var br_done = false;
        session.operations.create_branch.begin ("feat/no-up-push", "HEAD", true, false, false, (o, r) => {
            session.operations.create_branch.end (r);
            br_done = true;
        });
        pump_until (() => br_done);
        var p_single = RemoteCommands.plan_push (session);
        assert (p_single.kind == PushPlanKind.READY);
        assert (p_single.remote == "origin");
        assert (p_single.remote_branch == "feat/no-up-push");
        assert (p_single.set_upstream);

        // 4. Add second remote (no pushDefault) -> NEEDS_CHOICE
        var r_done = false;
        session.operations.remote_add.begin ("fork", "https://example.org/fork/repo.git", (o, r) => {
            session.operations.remote_add.end (r);
            r_done = true;
        });
        pump_until (() => r_done);
        var p_multi = RemoteCommands.plan_push (session);
        assert (p_multi.kind == PushPlanKind.NEEDS_CHOICE);

        // 5. Detached HEAD -> DETACHED_HEAD ("Create a branch first")
        Oid head_oid = session.head.oid;
        var det_done = false;
        session.operations.switch_to.begin (new NoGit.Git.SwitchTarget.detached (head_oid), false, false, (o, r) => {
            session.operations.switch_to.end (r);
            det_done = true;
        });
        pump_until (() => det_done);
        var p_det = RemoteCommands.plan_push (session);
        assert (p_det.kind == PushPlanKind.DETACHED_HEAD && p_det.message == "Create a branch first");

        // Switch back to feat/no-up-push, test PushDialogViewModel + force-push drops + server messages
        var sw_done = false;
        session.operations.switch_to.begin (new NoGit.Git.SwitchTarget.local ("feat/no-up-push"), false, false, (o, r) => {
            session.operations.switch_to.end (r);
            sw_done = true;
        });
        pump_until (() => sw_done);

        var pvm = new PushDialogViewModel (session);
        assert (pvm.remotes.size == 2);
        pvm.selected_remote = "origin";
        pvm.remote_branch = "feat/no-up-push";
        assert (!pvm.show_lease_warning);
        pvm.force_with_lease = true;
        assert (pvm.show_lease_warning);

        OpOutcome? dlg_push_out = null;
        pvm.push.begin ((o, r) => { dlg_push_out = pvm.push.end (r); });
        pump_until (() => dlg_push_out != null);
        assert (dlg_push_out.ok && dlg_push_out.summary == "Created origin/feat/no-up-push");

        // Remote adds 2 commits ahead of local -> inspect_force_push_drops counts 2 commits
        fake.primary_state.add_remote_commit ("origin", "feat/no-up-push", "Remote extra 1");
        fake.primary_state.add_remote_commit ("origin", "feat/no-up-push", "Remote extra 2");
        OpOutcome? fetch_out = null;
        RemoteCommands.fetch.begin (session, "origin", false, false, (o, r) => {
            fetch_out = RemoteCommands.fetch.end (r);
        });
        pump_until (() => fetch_out != null);
        DroppedCommitsInfo? drops = null;
        pvm.inspect_force_push_drops.begin ((o, r) => {
            drops = pvm.inspect_force_push_drops.end (r);
        });
        pump_until (() => drops != null);
        assert (drops.total_count == 2 && drops.lines.size == 2);
        assert ("Force-pushing will drop 2 commits from origin/feat/no-up-push:" in
            drops.format_confirmation ("origin", "feat/no-up-push"));

        // 6. Push summary helpers
        var refs_list = new Gee.ArrayList<NoGit.Git.PushRefResult> ();
        refs_list.add (new NoGit.Git.PushRefResult (
            NoGit.Git.PushRefFlag.FAST_FORWARD, "HEAD", "refs/heads/main", "abc..def"));
        var msgs_list = new Gee.ArrayList<string> ();
        msgs_list.add ("https://example.org/mr/42");
        var res_with_msgs = new NoGit.Git.PushResult (refs_list, msgs_list);
        assert ("Pushed 2 commits to origin/main" == RemoteCommands.format_push_summary (res_with_msgs, "origin", 2));
        var del_list = new Gee.ArrayList<NoGit.Git.PushRefResult> ();
        del_list.add (new NoGit.Git.PushRefResult (
            NoGit.Git.PushRefFlag.DELETED, "", "refs/heads/old", "[deleted]"));
        assert ("Deleted origin/old" == RemoteCommands.format_push_summary (new NoGit.Git.PushResult (del_list), "origin"));

        // Exercise CommitBoxViewModel.push_after_commit signal
        fake.primary_state.worktree_files.set ("cbox_push.txt", new GLib.Bytes ("hello\n".data));
        fake.primary_state.rebuild_status ();
        var ref_st = false;
        session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); ref_st = true; });
        pump_until (() => ref_st);
        var cbox = new CommitBoxViewModel (session, settings);
        cbox.push_after_commit = true;
        Oid? req_oid = null;
        cbox.commit_and_push_requested.connect ((oid) => { req_oid = oid; });
        var stg_done = false;
        session.operations.stage_all.begin ((o, r) => {
            session.operations.stage_all.end (r);
            stg_done = true;
        });
        pump_until (() => stg_done);
        cbox.message = "Commit and push box test";
        bool cbox_ok = false;
        cbox.commit.begin ((o, r) => { cbox_ok = cbox.commit.end (r); });
        pump_until (() => req_oid != null);
        assert (cbox_ok && req_oid != null);

        pvm.dispose_vm ();
        cbox.dispose_vm ();
        status_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_pull_commands_dialog_and_sync_vm () {
        var fake = new FakeGitBackend ();
        fake.primary_state.conflict_by_path.clear ();
        fake.primary_state.rebuild_status ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        // 1. plan_pull config combinations + dirty tree autostash check
        var p_default = RemoteCommands.plan_pull (session, settings);
        assert (p_default.kind == PullPlanKind.READY);
        assert (p_default.remote == "origin");
        assert (p_default.mode == NoGit.Git.PullMode.MERGE);
        assert (!p_default.autostash);
        assert (p_default.needs_autostash_confirm); // demo working tree has modified files

        // Clear dirty files and test config precedence
        var stg_done = false;
        session.operations.stage_all.begin ((o, r) => { session.operations.stage_all.end (r); stg_done = true; });
        pump_until (() => stg_done);
        bool cm_done = false;
        session.operations.commit.begin (new NoGit.Git.CommitRequest () { message = "Clean tree" }, (o, r) => {
            session.operations.commit.end (r);
            cm_done = true;
        });
        pump_until (() => cm_done);

        bool c1 = false;
        session.operations.set_config.begin ("pull.rebase", "merges", (o, r) => { session.operations.set_config.end (r); c1 = true; });
        pump_until (() => c1);
        var p_rebase = RemoteCommands.plan_pull (session, settings);
        assert (p_rebase.mode == NoGit.Git.PullMode.REBASE && !p_rebase.needs_autostash_confirm);

        bool c2 = false;
        session.operations.set_config.begin ("rebase.autoStash", "true", (o, r) => { session.operations.set_config.end (r); c2 = true; });
        pump_until (() => c2);
        var p_auto = RemoteCommands.plan_pull (session, settings);
        assert (p_auto.autostash && !p_auto.needs_autostash_confirm);

        bool c3 = false;
        session.operations.set_config.begin ("pull.rebase", "false", (o, r) => { session.operations.set_config.end (r); c3 = true; });
        pump_until (() => c3);
        bool c4 = false;
        session.operations.set_config.begin ("pull.ff", "only", (o, r) => { session.operations.set_config.end (r); c4 = true; });
        pump_until (() => c4);
        assert (RemoteCommands.plan_pull (session, settings).mode == NoGit.Git.PullMode.FF_ONLY);

        bool c5 = false;
        session.operations.set_config.begin ("pull.ff", "", (o, r) => { session.operations.set_config.end (r); c5 = true; });
        pump_until (() => c5);
        settings.pull_strategy = PullStrategy.FF_ONLY;
        assert (RemoteCommands.plan_pull (session, settings).mode == NoGit.Git.PullMode.FF_ONLY);
        settings.pull_strategy = PullStrategy.MERGE;

        // 2. PullDialogViewModel
        var pvm = new PullDialogViewModel (session, settings);
        pump_until (() => "as of last fetch" in pvm.incoming_text);
        assert (pvm.can_pull && "as of last fetch" in pvm.incoming_text);
        pvm.mode_index = 1;
        assert (pvm.selected_mode () == NoGit.Git.PullMode.REBASE);
        pvm.mode_index = 2;
        assert (pvm.selected_mode () == NoGit.Git.PullMode.FF_ONLY);
        pvm.mode_index = 0;

        // 3. Sync pulls (fetch + integrate) then pushes cleanly
        fake.primary_state.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Upstream sync commit");
        int prev_push = fake.push_calls;
        int prev_fetch = fake.fetch_calls;
        OpOutcome? sync_out = null;
        RemoteCommands.sync.begin (session, settings, false, (o, r) => {
            sync_out = RemoteCommands.sync.end (r);
        });
        pump_until (() => sync_out != null);
        assert (sync_out.ok);
        assert (fake.fetch_calls >= prev_fetch + 1);
        assert (fake.push_calls == prev_push + 1);

        // No upstream -> NO_UPSTREAM
        bool br_done = false;
        session.operations.create_branch.begin ("feat/no-upstream-pull", "HEAD", true, false, false, (o, r) => {
            session.operations.create_branch.end (r);
            br_done = true;
        });
        pump_until (() => br_done);
        var p_noup = RemoteCommands.plan_pull (session, settings);
        assert (p_noup.kind == PullPlanKind.NO_UPSTREAM);

        pvm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_clone_view_model () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);

        string? base_dir = null;
        try {
            base_dir = DirUtils.make_tmp ("nogit-clonevm-XXXXXX");
            var vm = new CloneViewModel (services, base_dir);
            assert (!vm.can_clone);
            assert (vm.url_error != null);

            // Suggested target directory from URL formats
            assert (CloneViewModel.repo_name_from_url ("https://github.com/org/my-app.git/") == "my-app");
            assert (CloneViewModel.repo_name_from_url ("git@host:org/tool.git") == "tool");
            vm.url = "https://git.orbital.example/org/telemetry.git";
            assert (vm.url_error == null);
            assert (vm.target_dir == Path.build_filename (base_dir, "telemetry"));
            assert (vm.can_clone);

            // Invalid remote URL refused
            vm.url = "-oProxyCommand=evil";
            assert (!vm.can_clone && vm.url_error != null);
            vm.url = "https://git.orbital.example/org/telemetry.git";

            // Non-empty target refused
            string non_empty = Path.build_filename (base_dir, "busy");
            DirUtils.create (non_empty, 0755);
            FileUtils.set_contents (Path.build_filename (non_empty, "existing.txt"), "1");
            vm.set_target_dir_from_browse (non_empty);
            assert (!vm.can_clone && vm.target_error != null);

            // Valid target clones via global NETWORK job, adds to registry, and sets local credential.helper
            string clean_target = Path.build_filename (base_dir, "clean-clone");
            vm.set_target_dir_from_browse (clean_target);
            vm.configure_credential_helper = true;
            assert (vm.can_clone);

            RepoInfo? cloned = null;
            vm.clone_succeeded.connect ((info) => { cloned = info; });
            vm.start_clone.begin ();
            pump_until (() => cloned != null && !vm.cloning);
            assert (cloned != null && cloned.work_tree.get_path () == clean_target);
            assert (fake.clone_calls == 1);
            assert (services.registry.find_by_path (clean_target) != null);

            vm.dispose_vm ();
        } catch (GLib.Error e) {
            error ("CloneViewModel test failed: %s", e.message);
        } finally {
            if (base_dir != null) {
                try { Process.spawn_command_line_sync ("rm -rf " + Shell.quote (base_dir)); } catch (GLib.Error _e) {}
            }
            services.shutdown ();
        }
    }

    private static void test_remote_error_explain_failure () {
        // 1. AUTH_FAILED -> extracts host from URL and offers "Try Again"
        var auth_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Fetching origin",
            NoGit.Git.OpStatus.OK,
            new GitError.AUTH_FAILED ("remote: Invalid username or token. fatal: Authentication failed for 'https://github.com/org/app.git/'")
        );
        auth_out.remote_name = "origin";
        auth_out.remote_url = "https://github.com/org/app.git";
        var e1 = RemoteCommands.explain_failure (auth_out);
        assert (e1 != null);
        assert (e1.message == "Authentication to github.com failed.");
        assert (e1.actions.size == 1 && e1.actions.get (0).kind == RemoteErrorActionKind.TRY_AGAIN);
        assert (e1.actions.get (0).label == "Try Again");

        // 2a. HOST_KEY untrusted -> no action button
        var hk_untrusted = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Fetching origin",
            NoGit.Git.OpStatus.OK,
            new GitError.HOST_KEY ("Host key verification failed.\nfatal: Could not read from remote repository.")
        );
        hk_untrusted.remote_url = "git@code.example.org:team/repo.git";
        var e2a = RemoteCommands.explain_failure (hk_untrusted);
        assert (e2a != null);
        assert ("code.example.org" in e2a.message && "isn't trusted" in e2a.message);
        assert (e2a.actions.size == 0);

        // 2b. HOST_KEY changed -> explicitly warns and points to ~/.ssh/known_hosts, still NO action button
        var hk_changed = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Pushing to origin",
            NoGit.Git.OpStatus.OK,
            new GitError.HOST_KEY ("@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@\n@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @\nHost key verification failed.")
        );
        hk_changed.remote_url = "ssh://git@git.example.net/team/repo.git";
        var e2b = RemoteCommands.explain_failure (hk_changed);
        assert (e2b != null);
        assert ("git.example.net" in e2b.message && "has changed" in e2b.message && "~/.ssh/known_hosts" in e2b.message);
        assert (e2b.actions.size == 0);

        // 3a. REJECTED_NON_FF normal -> Pull and Push + Force Push...
        var nff_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Pushing to origin",
            NoGit.Git.OpStatus.OK,
            new GitError.REJECTED_NON_FF ("! [rejected] main -> main (fetch first)")
        );
        nff_out.remote_name = "origin";
        nff_out.branch_name = "main";
        var e3a = RemoteCommands.explain_failure (nff_out);
        assert (e3a != null && e3a.message == "origin/main has commits you don't have.");
        assert (e3a.actions.size == 2);
        assert (e3a.actions.get (0).kind == RemoteErrorActionKind.PULL_AND_PUSH);
        assert (e3a.actions.get (0).label == "Pull and Push");
        assert (e3a.actions.get (1).kind == RemoteErrorActionKind.FORCE_PUSH);
        assert (e3a.actions.get (1).label == "Force Push…");

        // 3b. REJECTED_NON_FF stale lease -> Fetch
        var stale_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Pushing to origin",
            NoGit.Git.OpStatus.OK,
            new GitError.REJECTED_NON_FF ("! [rejected] main -> main (stale info)")
        );
        stale_out.remote_name = "origin";
        stale_out.branch_name = "main";
        stale_out.force_with_lease_used = true;
        var e3b = RemoteCommands.explain_failure (stale_out);
        assert (e3b != null && "--force-with-lease" in e3b.message);
        assert (e3b.actions.size == 1 && e3b.actions.get (0).kind == RemoteErrorActionKind.FETCH);
        assert (e3b.actions.get (0).label == "Fetch");

        // 4. REMOTE_REJECTED -> reason + server messages, no actions
        var rrej_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Pushing to origin",
            NoGit.Git.OpStatus.OK,
            new GitError.REMOTE_REJECTED ("! [remote rejected] main -> main (pre-receive hook declined)")
        );
        rrej_out.remote_name = "origin";
        var smsgs = new Gee.ArrayList<string> ();
        smsgs.add ("Protected branch: review required");
        rrej_out.server_messages = smsgs;
        var e4 = RemoteCommands.explain_failure (rrej_out);
        assert (e4 != null && e4.message.has_prefix ("origin rejected the push:"));
        assert (e4.details_note != null && "Protected branch" in e4.details_note);
        assert (e4.actions.size == 0);

        // 5. NETWORK -> Can't reach host + Retry
        var net_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Fetching origin",
            NoGit.Git.OpStatus.OK,
            new GitError.NETWORK ("fatal: unable to access 'https://github.com/org/repo.git/': Could not resolve host: github.com")
        );
        net_out.remote_url = "https://github.com/org/repo.git";
        var e5 = RemoteCommands.explain_failure (net_out);
        assert (e5 != null && e5.message == "Can't reach github.com: Could not resolve host: github.com");
        assert (e5.actions.size == 1 && e5.actions.get (0).kind == RemoteErrorActionKind.RETRY);
        assert (e5.actions.get (0).label == "Retry");

        // 6. REMOTE_NOT_FOUND -> Edit Remote...
        var nf_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Fetching origin",
            NoGit.Git.OpStatus.OK,
            new GitError.REMOTE_NOT_FOUND ("fatal: repository 'https://github.com/org/missing.git/' not found")
        );
        nf_out.remote_url = "https://github.com/org/missing.git";
        var e6 = RemoteCommands.explain_failure (nf_out);
        assert (e6 != null && e6.message == "Repository not found at https://github.com/org/missing.git (or no access).");
        assert (e6.actions.size == 1 && e6.actions.get (0).kind == RemoteErrorActionKind.EDIT_REMOTE);
        assert (e6.actions.get (0).label == "Edit Remote…");

        // 7. NO_UPSTREAM -> Push and Set Upstream
        var nu_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Pushing",
            NoGit.Git.OpStatus.OK,
            new GitError.NO_UPSTREAM ("fatal: The current branch main has no upstream branch.")
        );
        nu_out.branch_name = "main";
        var e7 = RemoteCommands.explain_failure (nu_out);
        assert (e7 != null && e7.message == "main has no upstream branch.");
        assert (e7.actions.size == 1 && e7.actions.get (0).kind == RemoteErrorActionKind.PUSH_SET_UPSTREAM);
        assert (e7.actions.get (0).label == "Push and Set Upstream");

        // Non-remote error -> returns null (handled by normal local error mapping)
        var local_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Commit",
            NoGit.Git.OpStatus.OK,
            new GitError.HOOK_FAILED ("pre-commit failed")
        );
        assert (RemoteCommands.explain_failure (local_out) == null);

        // REMOTE_NOT_FOUND redacts embedded credentials
        var token_out = new OpOutcome (
            OpOutcomeKind.FAILED,
            "Fetching origin",
            NoGit.Git.OpStatus.OK,
            new GitError.REMOTE_NOT_FOUND ("fatal: repository 'https://alice:tok_secret123@github.com/org/app.git/' not found")
        );
        token_out.remote_url = "https://alice:tok_secret123@github.com/org/app.git";
        var token_expl = RemoteCommands.explain_failure (token_out);
        assert (token_expl != null);
        assert (!("tok_secret123" in token_expl.message));
        assert ("https://github.com/org/app.git" in token_expl.message);
    }

    private static void test_push_lease_stale_oid_and_upstream_preserve () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        // 1. commits_dropped_by_force_push captures lease_oid before remote/tracking moves -> stale info rejection
        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.rebuild_status ();

        var pvm_lease = new PushDialogViewModel (session);
        pvm_lease.force_with_lease = true;
        DroppedCommitsInfo? drops = null;
        pvm_lease.inspect_force_push_drops.begin ((o, r) => {
            drops = pvm_lease.inspect_force_push_drops.end (r);
        });
        pump_until (() => drops != null);
        string? captured_oid = drops.lease_oid;
        assert (captured_oid != null && captured_oid != "");

        // Move the remote tip + fetch after confirmation opened: captured_oid must reject with stale info!
        fake.primary_state.add_remote_commit ("origin", "feature/2284-keyboard-command-shortcuts", "Concurrent remote move");
        OpOutcome? f_out = null;
        session.operations.fetch.begin (new NoGit.Git.FetchRequest () { remote = "origin" }, null, true, false, true, (o, r) => {
            f_out = session.operations.fetch.end (r);
        });
        pump_until (() => f_out != null && f_out.ok && !session.is_refreshing);

        OpOutcome? stale_push = null;
        pvm_lease.push_with_lease_oid.begin (captured_oid, (o, r) => {
            stale_push = pvm_lease.push_with_lease_oid.end (r);
        });
        pump_until (() => stale_push != null);
        assert (stale_push.failed && stale_push.error is GitError.REJECTED_NON_FF);
        assert ("stale info" in stale_push.error.message);
        pvm_lease.dispose_vm ();

        // 2. UpstreamTrack.gone triggers push with -u rather than "Nothing to push"
        for (int i = 0; i < st.refs.size; i++) {
            var rf = st.refs.get (i);
            if (rf.full_name == "refs/remotes/origin/feature/2284-keyboard-command-shortcuts") {
                st.refs.remove_at (i);
                break;
            }
        }
        st.recompute_upstream_counts ();
        bool ref_done3 = false;
        session.refresh_now.begin (RefreshScope.REFS, (o, r) => {
            session.refresh_now.end (r);
            ref_done3 = true;
        });
        pump_until (() => ref_done3);
        var gone_plan = RemoteCommands.plan_push (session);
        assert (gone_plan.kind == PushPlanKind.READY && gone_plan.set_upstream);

        // 3. PushDialogViewModel preserves user's untick of Set upstream across session refreshes
        OpOutcome? cb_out = null;
        session.operations.create_branch.begin ("topic/no-upstream", session.head.oid.hex, true, false, false, (o, r) => {
            cb_out = session.operations.create_branch.end (r);
        });
        pump_until (() => cb_out != null && cb_out.ok && session.head.branch == "topic/no-upstream");

        var pvm = new PushDialogViewModel (session);
        assert (pvm.set_upstream);
        pvm.set_upstream = false;
        assert (!pvm.set_upstream);
        bool ref_done = false;
        session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
            session.refresh_now.end (r);
            ref_done = true;
        });
        pump_until (() => ref_done);
        assert (!pvm.set_upstream);
        pvm.dispose_vm ();

        services.shutdown ();
    }

    private static void test_remote_split_branch_with_slash () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        var session = open_fake_session (services);

        // split_remote_branch honors remotes containing '/'
        OpOutcome? add_slash_rem = null;
        session.operations.remote_add.begin ("team/upstream", "https://example.org/team/app.git", (o, r) => {
            add_slash_rem = session.operations.remote_add.end (r);
        });
        pump_until (() => add_slash_rem != null && add_slash_rem.ok);
        string rem_part;
        string br_part;
        assert (RemoteCommands.split_remote_branch (session, "refs/remotes/team/upstream/feature/ui", out rem_part, out br_part));
        assert (rem_part == "team/upstream" && br_part == "feature/ui");

        services.shutdown ();
    }

    private static void test_graph_working_tree_node () {
        var rb = new RepoBuilder ();
        string repo = rb.build_linear ();
        rb.git (repo, { "checkout", "-b", "other" });
        rb.commit_file (repo, "other.txt", "x\n", "Newer on other branch");
        rb.git (repo, { "checkout", "main" });
        rb.commit_file (repo, "sub/deep.txt", "d1\n", "Add sub/deep.txt");

        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? session = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (GLib.File.new_for_path (repo), null, (o, r) => {
                try { session = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (WatchHelpers.wait_until (() => session.refs != null && session.status != null, 3000));

        var graph = new GraphPanelViewModel (session, settings);
        pump_until (() => !graph.loading && graph.row_count > 0);
        // Clean initially: no Working Tree row, HEAD selected.
        assert (!graph.has_working_tree_row);
        int clean_commits = graph.commit_count;
        assert (graph.row_count == clean_commits);
        assert (graph.selected_index == graph.head_row ());

        // Make dirty: Working Tree/Index appears at row 0 connected down to HEAD, even below newer branch commit.
        rb.write_text (repo, "file.txt", "dirty edit\n");
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
        });
        pump_until (() => graph.has_working_tree_row && !graph.loading);
        assert (graph.row_count == clean_commits + 1);
        assert (graph.commit_count == clean_commits);
        assert (graph.is_working_tree_at (0));
        assert (graph.working_tree_changed_count == 1);
        assert ("Working Tree/Index (1 changed)" == graph.working_tree_label);
        // HEAD selection shifted by +1 cleanly, and GraphLayout kept a continuous edge from lane 0 to HEAD.
        assert (graph.selected_index == graph.head_row ());
        assert (graph.graph_at (0).edges.size == 1);
        assert (graph.working_tree_lane == graph.graph_at (0).lane);

        // Text filter with zero matching commits still keeps working-tree row at index 0.
        graph.filter_text = "zzznonexistentmatchzzz";
        assert (graph.filter_active);
        assert (graph.row_count == 1);
        assert (graph.is_working_tree_at (0));
        graph.filter_text = "";
        assert (!graph.filter_active && graph.row_count == clean_commits + 1);

        // Selecting row 0 leaves selected_commit null and disables revert.
        graph.selected_index = 0;
        assert (graph.selected_is_working_tree);
        assert (graph.selected_commit == null);
        assert (graph.has_selection);
        assert (!graph.can_revert_selection);

        // Adding a second dirty file in sub/ keeps row 0 selected and updates count without full reload.
        rb.write_text (repo, "sub/deep.txt", "d2\n");
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
        });
        assert (graph.selected_index == 0);
        assert (graph.working_tree_changed_count == 2);

        // Scoped graph on directory `sub` counts and displays sub/deep.txt.
        var scoped = new GraphPanelViewModel (session, settings, "sub");
        pump_until (() => !scoped.loading && scoped.row_count > 0);
        assert (scoped.has_working_tree_row);
        assert (scoped.working_tree_changed_count == 1);
        assert (scoped.is_working_tree_at (0));
        scoped.dispose_vm ();

        // Clean again removes row 0 and returns selection to HEAD.
        rb.git (repo, { "checkout", "--", "file.txt", "sub/deep.txt" });
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
        });
        pump_until (() => !graph.has_working_tree_row && !graph.loading);
        assert (graph.row_count == clean_commits);
        assert (graph.selected_index == graph.head_row ());

        // Non-HEAD selection must not jump by +-1 across clean <-> dirty transitions.
        int non_head_row = graph.head_row () + 1;
        assert (non_head_row < graph.row_count);
        graph.selected_index = non_head_row;
        Oid non_head_oid = graph.selected_commit.oid;
        rb.write_text (repo, "file.txt", "keep selection dirty\n");
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
        });
        pump_until (() => graph.has_working_tree_row && !graph.loading);
        assert (graph.selected_commit != null && Oid.equal (graph.selected_commit.oid, non_head_oid));

        rb.git (repo, { "checkout", "--", "file.txt" });
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.STATUS, (o, r) => { session.refresh_now.end (r); done (); });
        });
        pump_until (() => !graph.has_working_tree_row && !graph.loading);
        assert (graph.selected_commit != null && Oid.equal (graph.selected_commit.oid, non_head_oid));

        // Scoped graph when HEAD did not touch the scoped file: WT placeholder connects to newest scoped commit in lane 0.
        rb.commit_file (repo, "other_only.txt", "only\n", "HEAD touches other_only.txt");
        rb.write_text (repo, "file.txt", "scoped dirty edit\n");
        TestAsync.run ((done) => {
            session.refresh_now.begin (RefreshScope.HEAD | RefreshScope.REFS | RefreshScope.STATUS, (o, r) => {
                session.refresh_now.end (r);
                done ();
            });
        });
        pump_until (() => graph.has_working_tree_row && !graph.loading);
        var scoped_file = new GraphPanelViewModel (session, settings, "file.txt");
        pump_until (() => !scoped_file.loading && scoped_file.row_count > 1);
        assert (scoped_file.has_working_tree_row);
        assert (scoped_file.head_row () == -1);
        assert (scoped_file.working_tree_target_row () == 1);
        assert (scoped_file.graph_at (1).lane == 0);
        assert (scoped_file.max_lanes == 1);
        scoped_file.dispose_vm ();

        // Hiding the current branch drops WT parent so there is no dangling lane.
        var hide_main = new Gee.HashSet<string> ();
        hide_main.add ("refs/heads/main");
        graph.set_hidden_branches (hide_main);
        pump_until (() => graph.working_tree_parent_oid == null && !graph.loading);
        assert (graph.has_working_tree_row);
        assert (graph.working_tree_target_row () == -1);
        assert (graph.working_tree_parent_oid == null);
        assert (graph.graph_at (0).edges.size == 0);

        graph.dispose_vm ();
        services.shutdown ();
        rb.cleanup ();

        // Dirty -> clean transition while a reload is provably still running (FakeGitBackend log delay).
        var fake_services = demo_like_services ();
        var fake_session = open_demo_session (fake_services);
        var fake = (FakeGitBackend) fake_services.raw_backend;
        var mid_graph = new GraphPanelViewModel (fake_session, fake_services.settings);
        pump_until (() => !mid_graph.loading && mid_graph.row_count > 0);
        assert (mid_graph.has_working_tree_row);

        fake.set_delay ("log", 120);
        mid_graph.reload ();
        assert (mid_graph.loading);

        var st = fake.primary_state;
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.worktree_files.clear ();
        foreach (var he in st.head_files.entries) {
            st.index_files.set (he.key, he.value);
            st.worktree_files.set (he.key, he.value);
        }
        st.rebuild_status ();

        bool status_refreshed = false;
        fake_session.refresh_now.begin (RefreshScope.STATUS, (o, r) => {
            fake_session.refresh_now.end (r);
            status_refreshed = true;
        });
        pump_until (() => status_refreshed);
        assert (mid_graph.loading);

        fake.set_delay ("log", 0);
        pump_until (() => !mid_graph.loading);
        assert (!mid_graph.has_working_tree_row);
        assert (mid_graph.row_count == mid_graph.commit_count);
        assert (mid_graph.commit_at (0) != null);

        mid_graph.dispose_vm ();
        fake_services.shutdown ();
    }

    private static void test_working_tree_details_and_files_vm () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var details = new CommitDetailsViewModel (session);
        int header_signals = 0;
        details.header_changed.connect (() => { header_signals++; });

        var entries = new Gee.ArrayList<StatusEntry> ();
        entries.add (new StatusEntry ("src/app.vala", null, FileStatus.MODIFIED, FileStatus.MODIFIED));
        entries.add (new StatusEntry ("README.md", null, FileStatus.ADDED, FileStatus.UNMODIFIED));
        entries.add (new StatusEntry ("deleted.txt", null, FileStatus.DELETED, FileStatus.UNMODIFIED));
        entries.add (new StatusEntry ("renamed.txt", "old_name.txt", FileStatus.RENAMED, FileStatus.UNMODIFIED));
        entries.add (new StatusEntry ("notes.tmp", null, FileStatus.UNTRACKED, FileStatus.UNTRACKED));
        entries.add (new StatusEntry ("ignored.log", null, FileStatus.IGNORED, FileStatus.IGNORED));
        var snap = new StatusSnapshot (
            new BranchStatus (null, "main", null, 0, 0, 0),
            entries
        );

        var branch_head = new HeadInfo ("main", Oid.parse ("0123456789abcdef0123456789abcdef01234567"), false, false);
        details.show_working_tree (snap, branch_head);
        assert (details.is_working_tree && !details.has_commit);
        assert (details.short_id == "WT" && details.initials == "WT");
        assert (details.parents_text == "on branch main");
        assert (details.subject == "Working Tree / Index");
        assert (details.message == "5 changed (2 unstaged, 4 staged)");
        assert (header_signals >= 1);

        var detached_head = new HeadInfo (null, Oid.parse ("abcdef0123456789abcdef0123456789abcdef01"), true, false);
        details.show_working_tree (snap, detached_head);
        assert (details.parents_text == "on abcdef01");

        var unborn_head = new HeadInfo (null, null, false, true);
        details.show_working_tree (snap, unborn_head);
        assert (details.parents_text == "unborn HEAD");

        details.show_commit (null);
        assert (!details.is_working_tree);

        var files = new FilesPanelViewModel ();
        files.show_working_status (snap);
        assert (files.is_working_tree);
        assert (files.commit_oid == null);
        // src/app.vala has both staged & unstaged rows, README.md/deleted.txt/renamed.txt staged, notes.tmp untracked -> 6 rows
        assert (files.total_count == 6);
        assert (files.files.get_n_items () == 6);

        FileRow? staged_app = null;
        FileRow? staged_readme = null;
        FileRow? staged_deleted = null;
        FileRow? staged_renamed = null;
        FileRow? unstaged_app = null;
        FileRow? untracked_row = null;
        for (uint i = 0; i < files.files.get_n_items (); i++) {
            var r = (FileRow) files.files.get_item (i);
            assert (r.working_row != null);
            if (r.path == "src/app.vala" && r.working_row.staged) {
                staged_app = r;
            } else if (r.path == "src/app.vala" && !r.working_row.staged) {
                unstaged_app = r;
            } else if (r.path == "README.md") {
                staged_readme = r;
            } else if (r.path == "deleted.txt") {
                staged_deleted = r;
            } else if (r.path == "renamed.txt") {
                staged_renamed = r;
            } else if (r.path == "notes.tmp") {
                untracked_row = r;
            }
        }
        assert (staged_app != null && staged_readme != null && staged_deleted != null
                && staged_renamed != null && unstaged_app != null && untracked_row != null);
        assert (staged_app.state_text == "Staged" && staged_app.state_key == "modified");
        assert (staged_readme.state_text == "Staged" && staged_readme.state_key == "added");
        assert (staged_deleted.state_text == "Staged" && staged_deleted.state_key == "removed");
        assert (staged_renamed.state_text == "Staged" && staged_renamed.state_key == "renamed");
        assert (unstaged_app.state_text == "Modified" && unstaged_app.state_key == "modified");
        assert (untracked_row.state_text == "Untracked" && untracked_row.state_key == "untracked");

        // Selecting staged row preserves S:src/app.vala across live status refreshes.
        files.selected = staged_app;
        assert (files.selected.row_key == "S:src/app.vala");
        files.show_working_status (snap);
        assert (files.selected != null && files.selected.row_key == "S:src/app.vala");

        // Directory scope filtering on src/ keeps only src/app.vala rows.
        files.show_working_status (snap, "src");
        assert (files.total_count == 2);

        // Switching back to commit changes clears working-tree backing.
        files.show_changes (null, null);
        assert (!files.is_working_tree && files.total_count == 0);

        details.dispose_vm ();
        services.shutdown ();
    }

    private static void test_operation_banner_view_model () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (fake.primary_state.info.work_tree, null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null);

        var st = fake.state_for (session.info);
        st.conflict_by_path.clear ();
        st.index_files.clear ();
        st.index_files.set_all (st.head_files);
        st.worktree_files.clear ();
        st.worktree_files.set_all (st.head_files);
        st.state = RepoState.CLEAN;
        st.rebuild_status ();
        bool refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);

        var vm = new OperationBannerViewModel (session);
        assert (!vm.visible);
        assert (!vm.can_continue && !vm.can_skip && !vm.can_abort);

        // 1. Conflicting merge -> banner visible, commit disabled while conflicts > 0
        SequenceResult? m_res = null;
        session.operations.merge.begin (new MergeRequest () { target = "develop" }, (o, r) => {
            m_res = session.operations.merge.end (r).sequence_result;
        });
        pump_until (() => m_res != null && !session.operations.busy);
        assert (vm.visible && vm.has_conflicts && vm.conflict_count == 2);
        assert (vm.show_commit && !vm.can_commit && vm.can_abort && !vm.can_continue);
        assert (vm.abort_label == "Abort Merge");
        assert (vm.conflicted.get_n_items () == 2);

        // Resolve both conflicts -> can_commit becomes true
        bool r1 = false;
        session.operations.resolve_conflict.begin ("config/telemetry.toml", ConflictResolution.use_current (), (o, r) => {
            session.operations.resolve_conflict.end (r); r1 = true;
        });
        pump_until (() => r1);
        bool r2 = false;
        session.operations.resolve_conflict.begin ("config/shortcuts.json", ConflictResolution.use_incoming (), (o, r) => {
            session.operations.resolve_conflict.end (r); r2 = true;
        });
        pump_until (() => r2);
        assert (!vm.has_conflicts && vm.can_commit && vm.conflicted.get_n_items () == 0);

        // Abort merge -> returns to CLEAN and hides banner
        bool ab = false;
        session.operations.abort_operation.begin ((o, r) => {
            session.operations.abort_operation.end (r); ab = true;
        });
        pump_until (() => ab);
        assert (!vm.visible);

        // 2. Rebase conflict -> step/total, disabled Continue with tooltip
        SequenceResult? rb_res = null;
        session.operations.rebase.begin (new RebaseRequest () { upstream = "develop" }, (o, r) => {
            rb_res = session.operations.rebase.end (r).sequence_result;
        });
        pump_until (() => rb_res != null && !session.operations.busy);
        assert (vm.visible && "Rebasing" in vm.title && "step " in vm.title);
        assert (vm.show_continue && !vm.can_continue && "Resolve 2 conflicted files first" == vm.continue_tooltip);
        assert (vm.abort_label == "Abort Rebase");

        // 3. Edit stop, cherry-pick autostash note, UNMERGED state
        st.conflict_by_path.clear ();
        st.rebuild_status ();
        st.state = RepoState.REBASE_INTERACTIVE;
        st.seq_stop_reason = OperationStopReason.EDIT;
        st.seq_stopped_oid = st.commits.get (0).oid;
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.can_amend && vm.can_continue && !vm.can_skip && "Stopped for editing" in vm.detail);

        st.state = RepoState.CHERRY_PICKING;
        st.seq_stop_reason = OperationStopReason.EMPTY;
        st.seq_autostash_ref = st.commits.get (0).oid.hex;
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.can_skip && "stash@{0}" in vm.stash_note && "already applied" in vm.detail);

        st.seq_autostash_ref = null;
        st.state = RepoState.UNMERGED;
        st.conflict_by_path.set ("config/telemetry.toml", ConflictKind.BOTH_MODIFIED);
        st.rebuild_status ();
        refreshed = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); refreshed = true;
        });
        pump_until (() => refreshed);
        assert (vm.visible && vm.abort_label == "Reset Conflicted Files…" && !vm.can_continue);

        // HistoryCommands skip & abort plans
        var abort_rb = HistoryCommands.plan_abort_operation (null,
            new OperationState (RepoState.REBASING), "1a2b3c4");
        assert ("returns to 1a2b3c4" in abort_rb.confirm_body);
        var skip_pl = HistoryCommands.plan_skip_operation (
            new OperationState (RepoState.CHERRY_PICKING, 0, null, null, null, st.commits.get (0).oid));
        assert ("Skip commit" in skip_pl.confirm_body);

        vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_merge_rebase_cherrypick_plans_and_vm () {
        var fake = new FakeGitBackend ();
        var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
        var services = new AppServices (fake, settings, null, 0, false, false);
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path ("/demo/features-odyssey"), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.refs != null && !session.is_refreshing);

        var st = fake.primary_state;
        string head_br = st.head.branch ?? "feature/2284";
        string other_br = "";
        foreach (var r in st.refs) {
            if (r.kind == RefKind.LOCAL_BRANCH && r.short_name != head_br) {
                other_br = r.short_name;
                break;
            }
        }
        assert (other_br != "");

        // 1. plan_merge from default / merge.ff config / self refusal / dirty count
        var mp = HistoryCommands.plan_merge (session, other_br);
        assert (mp.allowed && mp.source == other_br);
        assert (mp.default_message == "Merge branch '%s' into %s".printf (other_br, head_br));
        assert (mp.default_mode == MergeMode.DEFAULT);
        assert (mp.dirty_count > 0);

        var mp_self = HistoryCommands.plan_merge (session, head_br);
        assert (!mp_self.allowed);

        // Configure merge.ff = only / false
        bool cfg_done = false;
        fake.set_config.begin (session.info, "merge.ff", "only", null, (o, r) => {
            try { fake.set_config.end (r); cfg_done = true; } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => cfg_done);
        bool ref_cfg = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => { session.refresh_now.end (r); ref_cfg = true; });
        pump_until (() => ref_cfg);
        var mp_only = HistoryCommands.plan_merge (session, other_br);
        assert (mp_only.allowed && mp_only.default_mode == MergeMode.FF_ONLY);

        cfg_done = false;
        fake.set_config.begin (session.info, "merge.ff", "false", null, (o, r) => {
            try { fake.set_config.end (r); cfg_done = true; } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => cfg_done);
        ref_cfg = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => { session.refresh_now.end (r); ref_cfg = true; });
        pump_until (() => ref_cfg);
        var mp_noff = HistoryCommands.plan_merge (session, other_br);
        assert (mp_noff.allowed && mp_noff.default_mode == MergeMode.NO_FF);

        // 2. plan_rebase: detached HEAD refusal + attached ready
        var orig_head = st.head;
        st.head = new HeadInfo (null, st.commits.get (0).oid, true, false);
        bool ref_hd = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_hd = true; });
        pump_until (() => ref_hd);
        var rp_det = HistoryCommands.plan_rebase (session, other_br);
        assert (!rp_det.allowed && "Check out a branch" in (rp_det.refuse_body ?? ""));

        st.head = orig_head;
        ref_hd = false;
        session.refresh_now.begin (RefreshScope.HEAD, (o, r) => { session.refresh_now.end (r); ref_hd = true; });
        pump_until (() => ref_hd);
        var rp_ok = HistoryCommands.plan_rebase (session, other_br);
        assert (rp_ok.allowed && rp_ok.current_branch == head_br);

        // 3. plan_cherry_pick: reachable HEAD refused, merge commit mainline prompt, multi-commit oldest first
        var head_commit = st.commits.get (0);
        foreach (var c in st.commits) {
            if (st.head.oid != null && Oid.equal (c.oid, st.head.oid)) {
                head_commit = c;
                break;
            }
        }
        var cp_head_list = new Gee.ArrayList<Commit> ();
        cp_head_list.add (head_commit);
        CherryPickPlan? cp_reach = null;
        HistoryCommands.plan_cherry_pick.begin (session, cp_head_list, null, (o, r) => {
            cp_reach = HistoryCommands.plan_cherry_pick.end (r);
        });
        pump_until (() => cp_reach != null);
        assert (!cp_reach.allowed && "reachable" in (cp_reach.refuse_body ?? "").ascii_down ());

        // Merge commit detection + ordering on unreachable commits (pick a merge or create two synthetic unreachable commits)
        var non_head_commits = new Gee.ArrayList<Commit> ();
        foreach (var c in st.commits) {
            if (c.parents.size > 1) {
                var lst = new Gee.ArrayList<Commit> ();
                lst.add (c);
                // Ensure not ancestor of HEAD by testing any merge commit not in HEAD
                CommitRangePreview? test_prev = null;
                HistoryCommands.load_range_preview.begin (
                    session, "HEAD..%s".printf (c.oid.hex), 10, null, (o, r) => {
                        test_prev = HistoryCommands.load_range_preview.end (r);
                    }
                );
                pump_until (() => test_prev != null);
                if (test_prev.total_count > 0) {
                    non_head_commits.add (c);
                    break;
                }
            }
        }
        if (non_head_commits.size > 0) {
            CherryPickPlan? cp_merge = null;
            HistoryCommands.plan_cherry_pick.begin (session, non_head_commits, null, (o, r) => {
                cp_merge = HistoryCommands.plan_cherry_pick.end (r);
            });
            pump_until (() => cp_merge != null);
            assert (cp_merge.allowed && cp_merge.needs_mainline && cp_merge.parent_subjects.size >= 2);
        }

        // 4. GraphPanelViewModel multi-select (toggle_select / select_range / selected_oids)
        var graph_vm = new GraphPanelViewModel (session, settings);
        pump_until (() => !graph_vm.loading && graph_vm.commit_count >= 5);
        int first_commit_row = graph_vm.has_working_tree_row ? 1 : 0;
        graph_vm.select_single (first_commit_row);
        assert (graph_vm.selected_oids.size == 1);
        graph_vm.toggle_select (first_commit_row + 2);
        assert (graph_vm.selected_oids.size == 2 && graph_vm.can_cherry_pick_selection);
        assert (graph_vm.is_row_selected (first_commit_row) && graph_vm.is_row_selected (first_commit_row + 2));
        var oldest = graph_vm.selected_commits_oldest_first ();
        assert (oldest.size == 2);
        assert (Oid.equal (oldest.get (0).oid, graph_vm.commit_at (first_commit_row + 2).oid));
        assert (Oid.equal (oldest.get (1).oid, graph_vm.commit_at (first_commit_row).oid));

        graph_vm.select_single (first_commit_row);
        graph_vm.select_range (first_commit_row + 2);
        assert (graph_vm.selected_oids.size == 3);

        // 5. MergeRebaseCherryPickViewModel across all 3 modes
        var mrc_vm = new MergeRebaseCherryPickViewModel (
            session, MergeRebaseCherryPickViewModel.MODE_MERGE, oldest
        );
        assert (mrc_vm.action_label == "Merge");
        assert (mrc_vm.show_merge_options && mrc_vm.show_source_row);
        assert (mrc_vm.merge_mode == MergeMode.NO_FF && mrc_vm.show_merge_message);
        assert ("Merge branch" in mrc_vm.merge_message);
        mrc_vm.mode = MergeRebaseCherryPickViewModel.MODE_REBASE;
        assert (mrc_vm.action_label == "Rebase" && !mrc_vm.show_merge_options && mrc_vm.show_source_row);
        mrc_vm.mode = MergeRebaseCherryPickViewModel.MODE_CHERRYPICK;
        assert (mrc_vm.action_label == "Cherry-Pick" && !mrc_vm.show_source_row && !mrc_vm.show_merge_options);
        assert (mrc_vm.can_execute && mrc_vm.preview_rows.get_n_items () == 2);

        // Mirror active operation
        st.state = RepoState.MERGING;
        st.ignore_sample_unmerged = false;
        st.conflict_by_path.set ("README.md", ConflictKind.BOTH_MODIFIED);
        st.rebuild_status ();
        bool op_ref = false;
        session.refresh_now.begin (RefreshScope.STATE | RefreshScope.STATUS, (o, r) => {
            session.refresh_now.end (r); op_ref = true;
        });
        pump_until (() => op_ref);
        assert (mrc_vm.op_active && mrc_vm.op_has_conflicts && mrc_vm.op_can_abort && !mrc_vm.op_can_continue);

        mrc_vm.dispose_vm ();
        graph_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_conflict_document_and_classification () {
        string txt = "top\r\n"
            + "<<<<<<< HEAD\r\ncur-a\r\n=======\r\ninc-a\r\n>>>>>>> topic\r\n"
            + "mid\r\n"
            + "<<<<<<< HEAD\r\ncur-b\r\n=======\r\ninc-b\r\n>>>>>>> topic\r\n";
        var parsed = ConflictRegionParser.parse_bytes (new GLib.Bytes (txt.data), 7);
        var doc = new ConflictDocument (parsed);
        assert (doc.region_count == 2 && doc.unresolved_count == 2);
        assert (!doc.can_undo && !doc.can_redo);

        // Apply base regions alignment
        var bases = new Gee.ArrayList<Gee.ArrayList<string>?> ();
        var b0 = new Gee.ArrayList<string> (); b0.add ("base-a");
        var b1 = new Gee.ArrayList<string> (); b1.add ("base-b");
        bases.add (b0);
        bases.add (b1);
        doc.apply_base_regions (bases);
        assert (doc.base_available && doc.regions.get (0).aligned_base_lines.get (0) == "base-a");

        // Resolve region 0 with CURRENT, region 1 with CURRENT_THEN_INCOMING
        doc.resolve_region (0, ConflictChoice.CURRENT);
        assert (doc.unresolved_count == 1 && doc.can_undo);
        assert (doc.next_conflict (-1) == doc.first_line_of_region (1));
        assert (doc.next_change (-1) == doc.first_line_of_region (0));

        doc.resolve_region (1, ConflictChoice.INCOMING_THEN_CURRENT);
        assert (doc.unresolved_count == 0);
        string rendered = doc.render ();
        assert (rendered == "top\r\ncur-a\r\nmid\r\ninc-b\r\ncur-b\r\n");

        // Undo & Redo
        assert (doc.undo ());
        assert (doc.unresolved_count == 1 && "<<<<<<< HEAD" in doc.render ());
        assert (doc.can_redo && doc.redo ());
        assert (doc.unresolved_count == 0);

        // Classifications
        var oid = Oid.parse ("1111111111111111111111111111111111111111");
        var sub_entry = new ConflictEntry ("sub", null, new IndexStageEntry ("160000", oid), new IndexStageEntry ("160000", oid));
        var c_sub = ConflictClassification.classify (sub_entry, ConflictKind.BOTH_MODIFIED, null, null, null, null);
        assert (c_sub.mode == ConflictFileMode.SUBMODULE && "Submodule" in c_sub.reason);

        var sym_entry = new ConflictEntry ("link", null, new IndexStageEntry ("120000", oid), new IndexStageEntry ("100644", oid));
        var c_sym = ConflictClassification.classify (sym_entry, ConflictKind.BOTH_MODIFIED, null, null, null, null);
        assert (c_sym.mode == ConflictFileMode.FILE_LEVEL);

        var du_entry = new ConflictEntry ("del.txt", new IndexStageEntry ("100644", oid), null, new IndexStageEntry ("100644", oid));
        var c_du = ConflictClassification.classify (du_entry, ConflictKind.DELETED_BY_US, null, null, null, null);
        assert (c_du.mode == ConflictFileMode.FILE_LEVEL && c_du.incoming_button_label == "Keep (Modified by Incoming)");

        uint8[] bin = { 0x89, 0x50, 0x00, 0x47 };
        var bm_entry = new ConflictEntry ("img.png", null, new IndexStageEntry ("100644", oid), new IndexStageEntry ("100644", oid));
        var c_bin = ConflictClassification.classify (bm_entry, ConflictKind.BOTH_MODIFIED, new GLib.Bytes (bin), null, null, null);
        assert (c_bin.mode == ConflictFileMode.FILE_LEVEL && "Binary" in c_bin.reason);
    }

    private static void test_conflict_solver_vm () {
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            var a_base = "header\nline-base-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-base-2\nfooter\n";
            rb.write_text (tmp, "a.txt", a_base);
            rb.write_text (tmp, "del.txt", "base del\n");
            rb.git (tmp, { "add", "a.txt", "del.txt" });
            rb.git (tmp, { "commit", "-m", "base commit" });
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();

            rb.git (tmp, { "checkout", "-b", "incoming", base_oid });
            rb.write_text (
                tmp, "a.txt",
                "header\nline-inc-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-inc-2\nfooter\n"
            );
            rb.write_text (tmp, "del.txt", "incoming modified\n");
            rb.git (tmp, { "add", "a.txt", "del.txt" });
            rb.git (tmp, { "commit", "-m", "incoming commit" });

            rb.git (tmp, { "checkout", "main" });
            rb.write_text (
                tmp, "a.txt",
                "header\nline-cur-1\nm1\nm2\nm3\nm4\nm5\nm6\nm7\nm8\nline-cur-2\nfooter\n"
            );
            rb.git (tmp, { "rm", "del.txt" });
            rb.git (tmp, { "add", "a.txt" });
            rb.git (tmp, { "commit", "-m", "ours commit" });

            // Start a merge that conflicts in both a.txt (2 regions) and del.txt (DELETED_BY_US)
            rb.git (tmp, { "merge", "incoming" }, null, null, true);

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (
                () => session != null && session.status != null && session.operation.kind == RepoState.MERGING,
                3000
            ));

            var vm = new ConflictSolverViewModel (session, settings, new FileTarget ("a.txt"));
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.document != null, 3000));
            assert (vm.current_path == "a.txt");
            assert (vm.file_count == 2);
            assert (!vm.file_level_only);
            assert (vm.document != null && vm.document.region_count == 2);
            assert (vm.document.unresolved_count == 2);

            // Resolve region 0 -> ours, region 1 -> theirs
            vm.take_region (0, ConflictChoice.CURRENT);
            vm.take_region (1, ConflictChoice.INCOMING);
            assert (vm.dirty);
            assert (vm.document.unresolved_count == 0);

            // Simulate external modification to trigger changed-on-disk detection
            string a_path = GLib.Path.build_filename (tmp, "a.txt");
            string disk_before;
            GLib.FileUtils.get_contents (a_path, out disk_before);
            GLib.Thread.usleep (20000);
            GLib.FileUtils.set_contents (a_path, disk_before + "# external edit\n");

            bool saw_disk_conflict = false;
            vm.disk_conflict_detected.connect ((p) => {
                if (p == "a.txt") saw_disk_conflict = true;
            });

            bool saved_first = false;
            TestAsync.run ((done) => {
                vm.save.begin (false, (o, res) => {
                    saved_first = vm.save.end (res);
                    done ();
                });
            });
            assert (!saved_first && saw_disk_conflict);

            // Force overwrite: saves, stages a.txt, and auto-advances to del.txt
            bool saved_force = false;
            TestAsync.run ((done) => {
                vm.save.begin (true, (o, res) => {
                    saved_force = vm.save.end (res);
                    done ();
                });
            });
            assert (saved_force);
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.current_path == "del.txt", 3000));
            assert (vm.file_level_only);
            assert (vm.classification != null);

            string a_after;
            GLib.FileUtils.get_contents (a_path, out a_after);
            assert ("line-cur-1" in a_after && "line-inc-2" in a_after && !("<<<<<<<" in a_after));

            // Resolve file-level conflict -> Keep incoming -> all conflicts resolved
            TestAsync.run ((done) => {
                vm.resolve_file_level.begin (ConflictResolutionKind.USE_INCOMING, (o, res) => {
                    vm.resolve_file_level.end (res);
                    done ();
                });
            });
            assert (WatchHelpers.wait_until (() => vm.file_count == 0 && vm.all_conflicts_resolved, 3000));
            assert ("All conflicts resolved" in vm.all_resolved_prompt);

            vm.dispose_vm ();
            app.shutdown ();
        } catch (GLib.Error e) {
            error ("Unexpected error in conflict solver VM test: %s", e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_rebase_plan_vm () {
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            rb.commit_file (tmp, "base.txt", "b\n", "Base");
            string base_oid = rb.git (tmp, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (tmp, "c1.txt", "1\n", "First Commit", "Alice");
            rb.commit_file (tmp, "c2.txt", "2\n", "Second Commit", "Bob");
            rb.commit_file (tmp, "c3.txt", "3\n", "Third Commit", "Alice");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => session != null && session.refs != null, 3000));

            var vm = new RebasePlanViewModel (session, base_oid);
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.rows.size == 3, 3000));
            assert (vm.can_start && !vm.all_dropped);
            assert (vm.rows.get (0).subject == "First Commit");
            assert (vm.rows.get (2).subject == "Third Commit");

            // Validation: first row cannot be Squash or Fixup
            vm.set_action (0, RebaseAction.SQUASH);
            assert (!vm.can_start && vm.validation_error != null);
            vm.set_action (0, RebaseAction.PICK);
            assert (vm.can_start);

            // Validation: empty Reword refused
            vm.selected_index = 0;
            vm.set_action (0, RebaseAction.REWORD);
            vm.update_selected_message ("   ");
            assert (!vm.can_start && vm.validation_error != null);
            vm.update_selected_message ("Updated First");
            assert (vm.can_start);

            // Squash group + credit_contributors trailer toggle
            vm.set_action (1, RebaseAction.SQUASH);
            vm.selected_index = 1;
            string with_credit = vm.effective_message_for_leader (0);
            assert ("Co-authored-by: Bob <" in with_credit);
            vm.credit_contributors = false;
            string without_credit = vm.effective_message_for_leader (0);
            assert (!("Co-authored-by:" in without_credit));

            // All dropped triggers all_dropped flag
            vm.set_action (0, RebaseAction.DROP);
            vm.set_action (1, RebaseAction.DROP);
            vm.set_action (2, RebaseAction.DROP);
            assert (vm.all_dropped && vm.can_start);

            // Detached HEAD refused
            rb.git (tmp, { "checkout", "--detach", "HEAD" });
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            assert (session.head.detached);
            var vm2 = new RebasePlanViewModel (session, base_oid);
            assert (WatchHelpers.wait_until (() => !vm2.loading, 3000));
            assert (!vm2.can_start && vm2.validation_error != null && "Detached HEAD" in vm2.validation_error);

            vm.dispose_vm ();
            vm2.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_git_flow_cli_and_fake () {
        // 1. CLI: fresh repo init + feature start/finish + release finish + conflicting finish resumed
        var rb = new RepoBuilder ();
        string tmp = rb.build_empty ();
        try {
            rb.commit_file (tmp, "app.txt", "v0\n", "Initial main");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? session = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (tmp), null, (o, r) => {
                    try { session = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => session != null && session.refs != null && session.config != null, 3000));

            // Save config on fresh repo -> creates develop from main + writes gitflow.* keys
            var gf_vm = new GitFlowDialogViewModel (session);
            gf_vm.versiontag_prefix = "v";
            bool saved = false;
            TestAsync.run ((done) => {
                gf_vm.save.begin ((o, r) => {
                    saved = gf_vm.save.end (r);
                    done ();
                });
            });
            assert (saved);
            var cfg = GitFlowConfig.load (session);
            assert (cfg.is_initialized && cfg.develop_exists && cfg.prefix_versiontag == "v");
            gf_vm.dispose_vm ();

            // Feature start + commit + finish
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.FEATURE, "login", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            assert (session.head.branch == "feature/login");
            rb.commit_file (tmp, "login.txt", "auth\n", "Add login");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var f_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.FEATURE, "feature/login", "login", "", false, false
            );
            GitFlowFinishResult? f_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, f_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (session.head.branch == "develop");
            assert (FileUtils.test (Path.build_filename (tmp, "login.txt"), FileTest.EXISTS));

            // Release finish with tag v1.0 and back-merge
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.RELEASE, "1.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            assert (session.head.branch == "release/1.0");
            rb.commit_file (tmp, "ver.txt", "1.0\n", "Bump 1.0");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var r_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/1.0", "1.0", "Release 1.0", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, r_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            string tags_out = rb.git (tmp, { "tag", "-l", "v1.0" }).strip ();
            assert (tags_out == "v1.0");
            assert (GitFlowCommands.read_paused_finish (session) == null);

            // Conflicting release finish -> paused on conflicts -> conclude merge -> resume finishes cleanly
            rb.git (tmp, { "checkout", "main" });
            rb.commit_file (tmp, "app.txt", "main-conflict-line\n", "Main diverge app");
            rb.git (tmp, { "checkout", "develop" });
            rb.commit_file (tmp, "app.txt", "develop-line\n", "Dev change app");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (session, cfg, GitFlowKind.RELEASE, "2.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r);
                    done ();
                });
            });
            rb.commit_file (tmp, "app.txt", "release-2.0\n", "Rel 2.0 app");
            TestAsync.run ((done) => {
                session.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    session.refresh_now.end (r);
                    done ();
                });
            });
            var c_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/2.0", "2.0", "Release 2.0", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (session, c_state, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (session.operation.kind == RepoState.MERGING);
            var paused = GitFlowCommands.read_paused_finish (session);
            assert (paused != null && paused.steps.size == 4 && paused.steps.get (0) == "merge_master");

            var banner_vm = new OperationBannerViewModel (session);
            assert (banner_vm.visible && banner_vm.git_flow_note != null
                && "3 steps left" in banner_vm.git_flow_note);

            // Resolve conflict & conclude merge -> banner shows Finish Remaining Steps
            TestAsync.run ((done) => {
                session.operations.resolve_conflict.begin (
                    "app.txt", ConflictResolution.with_content (new GLib.Bytes ("merged-2.0\n".data)),
                    (o, r) => { session.operations.resolve_conflict.end (r); done (); }
                );
            });
            TestAsync.run ((done) => {
                session.operations.commit.begin (
                    new CommitRequest () { message = "Merge release/2.0" },
                    (o, r) => { session.operations.commit.end (r); done (); }
                );
            });
            assert (session.operation.kind == RepoState.CLEAN);
            assert (banner_vm.visible && banner_vm.show_git_flow_finish);

            TestAsync.run ((done) => {
                GitFlowCommands.resume_finish.begin (session, (o, r) => {
                    f_res = GitFlowCommands.resume_finish.end (r);
                    done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (GitFlowCommands.read_paused_finish (session) == null);
            assert (rb.git (tmp, { "tag", "-l", "v2.0" }).strip () == "v2.0");
            banner_vm.dispose_vm ();
            app.shutdown ();

            // 2. AVH pre-configured repo detected cleanly
            string avh = rb.build_empty ();
            rb.commit_file (avh, "init.txt", "i\n", "Init");
            rb.git (avh, { "checkout", "-b", "dev" });
            rb.git (avh, { "config", "gitflow.branch.master", "main" });
            rb.git (avh, { "config", "gitflow.branch.develop", "dev" });
            rb.git (avh, { "config", "gitflow.prefix.feature", "feat/" });
            var avh_app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? avh_s = null;
            TestAsync.run ((done) => {
                avh_app.open_repository.begin (GLib.File.new_for_path (avh), null, (o, r) => {
                    try { avh_s = avh_app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => avh_s != null && avh_s.config != null && avh_s.refs != null, 3000));
            var avh_cfg = GitFlowConfig.load (avh_s);
            assert (avh_cfg.is_initialized && avh_cfg.develop_branch == "dev" && avh_cfg.prefix_feature == "feat/");
            avh_app.shutdown ();

            // 3. Fake backend: init + feature start & finish
            var fake = new FakeGitBackend ();
            var fst = fake.primary_state;
            fst.conflict_by_path.clear ();
            fst.stage1_files.clear ();
            fst.stage2_files.clear ();
            fst.stage3_files.clear ();
            fst.index_files.clear ();
            fst.index_files.set_all (fst.head_files);
            fst.worktree_files.clear ();
            fst.worktree_files.set_all (fst.head_files);
            fst.state = RepoState.CLEAN;
            fst.rebuild_status ();
            var fapp = new AppServices (fake, settings, null, 0, false, false);
            RepositorySession? fs = null;
            TestAsync.run ((done) => {
                fapp.open_repository.begin (fake.primary_state.info.work_tree, null, (o, r) => {
                    try { fs = fapp.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => fs != null && fs.refs != null && fs.config != null, 3000));
            var fgf = new GitFlowDialogViewModel (fs);
            bool fsaved = false;
            TestAsync.run ((done) => {
                fgf.save.begin ((o, r) => { fsaved = fgf.save.end (r); done (); });
            });
            assert (fsaved);
            var fcfg = GitFlowConfig.load (fs);
            assert (fcfg.is_initialized);
            OpOutcome? fst_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (fs, fcfg, GitFlowKind.FEATURE, "fake-feat", (o, r) => {
                    fst_res = GitFlowCommands.start_branch.end (r); done ();
                });
            });
            assert (fst_res != null && fst_res.status == OpStatus.OK);
            assert (fs.head.branch == "feature/fake-feat");
            var f_fin = GitFlowCommands.build_finish_state (
                fcfg, GitFlowKind.FEATURE, "feature/fake-feat", "fake-feat", "", false, false
            );
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (fs, f_fin, (o, r) => {
                    f_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (f_res != null && f_res.status == GitFlowFinishStatus.COMPLETED);
            assert (fs.head.branch == "develop");
            fgf.dispose_vm ();
            fapp.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_conflict_marker_refusal_and_cherry_pick_commit_offer () {
        // 1. ConflictMarkers refusal points to Conflict Solver
        var mpaths = new Gee.ArrayList<string> ();
        mpaths.add ("src/a.txt");
        assert ("Conflict Solver" in ConflictMarkers.refusal_text (mpaths));

        // 2. CommitDialogViewModel offers continuing cherry-pick after committing conflict #1 of 2
        var rb = new RepoBuilder ();
        try {
            string dir = rb.build_empty ();
            rb.commit_file (dir, "f.txt", "base\n", "Base");
            rb.git (dir, { "checkout", "-b", "topic" });
            rb.commit_file (dir, "f.txt", "topic1\n", "Topic 1");
            string c1 = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir, "g.txt", "topic2\n", "Topic 2");
            string c2 = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.git (dir, { "checkout", "main" });
            rb.commit_file (dir, "f.txt", "main1\n", "Main diverges");

            var settings = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (dir), null, (o, r) => {
                    try { sess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => sess != null && sess.head != null && sess.config != null, 3000));

            var cp_req = new CherryPickRequest ();
            cp_req.commits.add (Oid (c1));
            cp_req.commits.add (Oid (c2));
            TestAsync.run ((done) => {
                sess.operations.cherry_pick.begin (cp_req, (o, r) => {
                    sess.operations.cherry_pick.end (r); done ();
                });
            });
            assert (sess.operation.kind == RepoState.CHERRY_PICKING);
            assert (sess.operation.stop_reason == OperationStopReason.CONFLICTS);

            rb.write_text (dir, "f.txt", "resolved\n");
            rb.git (dir, { "add", "f.txt" });
            TestAsync.run ((done) => {
                sess.refresh_now.begin (RefreshScope.ALL, (o, r) => {
                    sess.refresh_now.end (r); done ();
                });
            });

            var cd_vm = new CommitDialogViewModel.for_session (sess, settings);
            string? offered_word = null;
            int offered_left = -1;
            cd_vm.continue_sequence_offered.connect ((w, l) => {
                offered_word = w;
                offered_left = l;
            });
            cd_vm.message = "Resolved Topic 1";
            bool ok = false;
            TestAsync.run ((done) => {
                cd_vm.commit.begin ((o, r) => { ok = cd_vm.commit.end (r); done (); });
            });
            assert (ok);
            assert (offered_word == "cherry-pick");
            assert (offered_left == 1);

            cd_vm.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_revert_many_newest_first_order () {
        var rb = new RepoBuilder ();
        try {
            // plan_revert orders commits newest-first for linear multi-commit revert
            string rev_dir = rb.build_empty ();
            rb.commit_file (rev_dir, "seq.txt", "base\n", "Base");
            rb.commit_file (rev_dir, "r.txt", "first\n", "C1 add");
            string c1_oid = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (rev_dir, "r.txt", "second\n", "C2 edit");
            string c2_oid = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? rsess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (rev_dir), null, (o, r) => {
                    try { rsess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => rsess != null && rsess.head != null, 3000));
            var sel = new Gee.ArrayList<Commit> ();
            var dt = new GLib.DateTime.now_utc ();
            var sig1 = new Signature ("A", "a@a", dt);
            var sig2 = new Signature ("A", "a@a", dt);
            var cm1 = new Commit (Oid (c1_oid), new Gee.ArrayList<Oid?> (), sig1, sig1, "C1 add");
            var cm2 = new Commit (Oid (c2_oid), new Gee.ArrayList<Oid?> (), sig2, sig2, "C2 edit");
            // Pass chronological [oldest, newest] order -> plan_revert MUST schedule [C2, C1] newest-first!
            sel.add (cm1);
            sel.add (cm2);
            var rev_plan = HistoryCommands.plan_revert (rsess, sel);
            assert (rev_plan.allowed && rev_plan.commits.size == 2);
            assert (rev_plan.commits.get (0).hex == c2_oid);
            assert (rev_plan.commits.get (1).hex == c1_oid);
            var r_req = new RevertRequest ();
            r_req.commits.add_all (rev_plan.commits);
            OpOutcome? rev_out = null;
            TestAsync.run ((done) => {
                rsess.operations.revert_many.begin (r_req, (o, r) => {
                    rev_out = rsess.operations.revert_many.end (r);
                    done ();
                });
            });
            assert (rev_out != null && rev_out.ok && rsess.state == RepoState.CLEAN);
            assert (!GLib.FileUtils.test (GLib.Path.build_filename (rev_dir, "r.txt"), GLib.FileTest.EXISTS));
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_rebase_plan_survives_refresh () {
        var rb = new RepoBuilder ();
        try {
            // RebasePlanViewModel.build_request () survives session.refresh_now (CLEAN) before rebase starts
            string rev_dir = rb.build_empty ();
            rb.commit_file (rev_dir, "seq.txt", "base\n", "Base");
            rb.git (rev_dir, { "checkout", "-b", "rb-race" });
            string base_rb = rb.git (rev_dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (rev_dir, "p1.txt", "1\n", "P1");
            rb.commit_file (rev_dir, "p2.txt", "2\n", "P2");

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? rsess = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (rev_dir), null, (o, r) => {
                    try { rsess = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => rsess != null && rsess.head != null, 3000));
            var rp_vm = new RebasePlanViewModel (rsess, base_rb);
            assert (WatchHelpers.wait_until (() => !rp_vm.loading && rp_vm.rows.size == 2, 3000));
            rp_vm.set_action (0, RebaseAction.REWORD);
            rp_vm.update_selected_message ("Race Safe Reword\n");
            RebaseRequest? rreq = null;
            try {
                rreq = rp_vm.build_request ();
            } catch (GLib.Error e) {
                error ("build_request failed: %s", e.message);
            }
            // Refresh before starting rebase -> must NOT break rreq
            TestAsync.run ((done) => {
                rsess.refresh_now.begin (RefreshScope.ALL, (o, r) => { rsess.refresh_now.end (r); done (); });
            });
            OpOutcome? rb_race_out = null;
            TestAsync.run ((done) => {
                rsess.operations.rebase.begin (rreq, (o, r) => {
                    rb_race_out = rsess.operations.rebase.end (r);
                    done ();
                });
            });
            assert (rb_race_out != null && rb_race_out.ok);
            assert ("Race Safe Reword" in rb.git (rev_dir, { "log", "--format=%s", base_rb + "..HEAD" }));
            rp_vm.dispose_vm ();
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_git_flow_aborted_resume_and_published_finish () {
        var rb = new RepoBuilder ();
        try {
            // Git-Flow paused finish where user manually aborted merge ->
            // zero-commit branch switches to target & retries merge instead of deleting unmerged branch
            string gf_dir = rb.build_empty ();
            rb.commit_file (gf_dir, "app.txt", "v0\n", "Init");
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? gfs = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (gf_dir), null, (o, r) => {
                    try { gfs = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => gfs != null && gfs.refs != null && gfs.config != null, 3000));
            var gf_dlg = new GitFlowDialogViewModel (gfs);
            TestAsync.run ((done) => { gf_dlg.save.begin ((o, r) => { gf_dlg.save.end (r); done (); }); });
            var cfg = GitFlowConfig.load (gfs);
            gf_dlg.dispose_vm ();

            // Advance main independently so feature/rel conflict can occur
            rb.git (gf_dir, { "checkout", "main" });
            rb.commit_file (gf_dir, "app.txt", "main-div\n", "Main diverge");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (gfs, cfg, GitFlowKind.RELEASE, "3.0", (o, r) => {
                    GitFlowCommands.start_branch.end (r); done ();
                });
            });
            rb.commit_file (gf_dir, "app.txt", "rel-3.0\n", "Release 3.0 commit");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            var rel_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.RELEASE, "release/3.0", "3.0", "Rel 3.0", false, false
            );
            GitFlowFinishResult? gf_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (gfs, rel_state, (o, r) => {
                    gf_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (gf_res != null && gf_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (rb.git (gf_dir, { "tag", "-l", "v3.0" }).strip () == "");

            // User aborts the conflicted merge -> state returns to CLEAN on main without tag or deleting branch
            rb.git (gf_dir, { "merge", "--abort" });
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            assert (gfs.state == RepoState.CLEAN);
            var gfb = new OperationBannerViewModel (gfs);
            assert (WatchHelpers.wait_until (
                () => gfb.detail != "" && "aborted" in gfb.detail.ascii_down (),
                3000
            ));
            // Resuming now retries the merge into main -> pauses on conflict again, no premature tag or delete
            TestAsync.run ((done) => {
                GitFlowCommands.resume_finish.begin (gfs, (o, r) => {
                    gf_res = GitFlowCommands.resume_finish.end (r); done ();
                });
            });
            assert (gf_res != null && gf_res.status == GitFlowFinishStatus.PAUSED_CONFLICTS);
            assert (rb.git (gf_dir, { "tag", "-l", "v3.0" }).strip () == "");
            assert (rb.git (gf_dir, { "branch", "--list", "release/3.0" }).strip () != "");
            rb.git (gf_dir, { "merge", "--abort" });
            TestAsync.run ((done) => {
                GitFlowCommands.cancel_finish.begin (gfs, (o, r) => {
                    GitFlowCommands.cancel_finish.end (r); done ();
                });
            });
            gfb.dispose_vm ();

            // Published feature branch with unpushed local commit deletes cleanly once merged into develop
            string gf_remote = rb.new_dir ("gf_bare_remote");
            rb.git (gf_remote, { "init", "--bare" });
            rb.git (gf_dir, { "remote", "add", "origin", gf_remote });
            TestAsync.run ((done) => {
                GitFlowCommands.start_branch.begin (gfs, cfg, GitFlowKind.FEATURE, "pub", (o, r) => {
                    GitFlowCommands.start_branch.end (r); done ();
                });
            });
            rb.commit_file (gf_dir, "pub1.txt", "1\n", "Pub 1");
            rb.git (gf_dir, { "push", "-u", "origin", "feature/pub" });
            rb.commit_file (gf_dir, "pub2.txt", "2\n", "Pub 2 local unpushed");
            TestAsync.run ((done) => {
                gfs.refresh_now.begin (RefreshScope.ALL, (o, r) => { gfs.refresh_now.end (r); done (); });
            });
            var pub_state = GitFlowCommands.build_finish_state (
                cfg, GitFlowKind.FEATURE, "feature/pub", "pub", "", false, false
            );
            GitFlowFinishResult? pub_res = null;
            TestAsync.run ((done) => {
                GitFlowCommands.finish_branch.begin (gfs, pub_state, (o, r) => {
                    pub_res = GitFlowCommands.finish_branch.end (r); done ();
                });
            });
            assert (pub_res != null && pub_res.status == GitFlowFinishStatus.COMPLETED);
            assert (rb.git (gf_dir, { "branch", "--list", "feature/pub" }).strip () == "");
            app.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_conflict_solver_binary_deleted_and_titles () {
        var rb = new RepoBuilder ();
        try {
            // Non-UTF-8 FILE_LEVEL + BOTH_DELETED Restore from Base + Operation-aware titles
            string cs_dir = rb.build_empty ();
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n' });
            rb.write_text (cs_dir, "bothdel.txt", "valuable-base\n");
            rb.write_text (cs_dir, "c.txt", "base\n");
            rb.git (cs_dir, { "add", "nu.dat", "bothdel.txt", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Base" });
            rb.git (cs_dir, { "checkout", "-b", "topic" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFF, 0xFE, '\n' });
            rb.git (cs_dir, { "rm", "bothdel.txt" });
            rb.write_text (cs_dir, "c.txt", "topic\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Topic" });
            rb.git (cs_dir, { "checkout", "main" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFD, '\n' });
            rb.git (cs_dir, { "rm", "bothdel.txt" });
            rb.write_text (cs_dir, "c.txt", "main\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Main" });
            rb.git (cs_dir, { "merge", "topic" }, null, null, true);
            // Force a DD (stage 1 only) unmerged entry for bothdel.txt to exercise BOTH_DELETED + Restore from Base
            string base_blob = rb.git (cs_dir, { "rev-parse", "HEAD~1:bothdel.txt" }).strip ();
            var ui_launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDOUT_SILENCE
            );
            ui_launcher.set_cwd (cs_dir);
            var ui_proc = ui_launcher.spawnv ({ "git", "update-index", "--index-info" });
            ui_proc.communicate_utf8 (
                "0 %s\t%s\n100644 %s 1\t%s\n".printf (
                    string.nfill (40, '0'), "bothdel.txt", base_blob, "bothdel.txt"
                ),
                null, null, null
            );
            assert (ui_proc.get_successful ());

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css != null && css.operation.kind == RepoState.MERGING, 3000));
            var cs_vm = new ConflictSolverViewModel (css, settings, new FileTarget ("c.txt"));
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "c.txt", 3000));
            // Operation-aware titles avoid ours/theirs labels
            assert ("Current (" in cs_vm.ours_title && "Incoming (" in cs_vm.theirs_title);
            assert (!("ours" in cs_vm.ours_title.ascii_down ()) && !("theirs" in cs_vm.theirs_title.ascii_down ()));

            // Invalid UTF-8 classifies as FILE_LEVEL
            cs_vm.select_file.begin ("nu.dat");
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "nu.dat", 3000));
            assert (cs_vm.file_level_only && cs_vm.classification != null
                && "UTF-8" in cs_vm.classification.reason);

            // BOTH_DELETED offers CONTENT "Restore from Base"
            cs_vm.select_file.begin ("bothdel.txt");
            assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.current_path == "bothdel.txt", 3000));
            assert (cs_vm.file_level_only && cs_vm.classification != null
                && cs_vm.classification.incoming_resolution == ConflictResolutionKind.CONTENT);
            TestAsync.run ((done) => {
                cs_vm.resolve_file_level.begin (ConflictResolutionKind.CONTENT, (o, r) => {
                    cs_vm.resolve_file_level.end (r); done ();
                });
            });
            string restored_bd;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (cs_dir, "bothdel.txt"), out restored_bd);
            assert (restored_bd == "valuable-base\n");
            cs_vm.dispose_vm ();
            app.shutdown ();
        } catch (GLib.Error e) {
            GLib.warning ("Unexpected error in conflict solver VM test: %s", e.message);
            assert_not_reached ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_autostash_orphan_banner_and_restart_resume () {
        var rb = new RepoBuilder ();
        try {
            // 1. Orphan nogit-autostash on CLEAN surfaces Restore banner
            string cs_dir = rb.build_empty ();
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n' });
            rb.write_text (cs_dir, "c.txt", "base\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Base" });
            rb.git (cs_dir, { "checkout", "-b", "topic" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFF, 0xFE, '\n' });
            rb.write_text (cs_dir, "c.txt", "topic\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Topic" });
            rb.git (cs_dir, { "checkout", "main" });
            rb.write_bytes (cs_dir, "nu.dat", { 'h', 'e', 'a', 'd', '\n', 0xFD, '\n' });
            rb.write_text (cs_dir, "c.txt", "main\n");
            rb.git (cs_dir, { "add", "nu.dat", "c.txt" });
            rb.git (cs_dir, { "commit", "-m", "Main" });

            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var app = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css = null;
            TestAsync.run ((done) => {
                app.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css = app.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css != null && css.head != null, 3000));

            rb.write_text (cs_dir, "c.txt", "dirty-stash\n");
            rb.git (cs_dir, { "stash", "push", "-m", "NoGit autostash" });
            string stash_oid = rb.git (cs_dir, { "rev-parse", "stash@{0}" }).strip ();
            GLib.FileUtils.set_contents (
                GLib.Path.build_filename (cs_dir, ".git", "nogit-autostash"),
                "%s|cherry_pick\n".printf (stash_oid)
            );
            TestAsync.run ((done) => {
                css.refresh_now.begin (RefreshScope.ALL, (o, r) => { css.refresh_now.end (r); done (); });
            });
            assert (css.state == RepoState.CLEAN && css.operation.autostash_ref == stash_oid
                && css.operation.autostash_op == "cherry_pick");
            var as_banner = new OperationBannerViewModel (css);
            assert (as_banner.visible && as_banner.show_restore_autostash
                && "stash@{0}" in as_banner.detail);
            as_banner.dispose_vm ();

            // 2. Restart mid-autostash cherry-pick -> reopen session -> Continue restores uncommitted changes
            rb.git (cs_dir, { "stash", "drop" });
            GLib.FileUtils.unlink (GLib.Path.build_filename (cs_dir, ".git", "nogit-autostash"));
            rb.write_text (cs_dir, "keep-dirty.txt", "unsaved-work\n");
            rb.git (cs_dir, { "add", "keep-dirty.txt" });
            string cp_target = rb.git (cs_dir, { "rev-parse", "topic" }).strip ();
            TestAsync.run ((done) => {
                css.refresh_now.begin (RefreshScope.ALL, (o, r) => { css.refresh_now.end (r); done (); });
            });
            var cp_req = new CherryPickRequest () { autostash = true };
            cp_req.commits.add (Oid (cp_target));
            OpOutcome? cp_out = null;
            TestAsync.run ((done) => {
                css.operations.cherry_pick.begin (cp_req, (o, r) => {
                    cp_out = css.operations.cherry_pick.end (r); done ();
                });
            });
            assert (cp_out != null && cp_out.status == OpStatus.CONFLICTS
                && css.state == RepoState.CHERRY_PICKING && css.operation.autostash_ref != null);
            app.shutdown ();

            // Reopen in brand new AppServices
            var app2 = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? css2 = null;
            TestAsync.run ((done) => {
                app2.open_repository.begin (GLib.File.new_for_path (cs_dir), null, (o, r) => {
                    try { css2 = app2.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (WatchHelpers.wait_until (() => css2 != null && css2.state == RepoState.CHERRY_PICKING, 3000));
            assert (css2.operation.autostash_ref != null);
            var rb_ban = new OperationBannerViewModel (css2);
            assert (rb_ban.visible && "stash" in rb_ban.stash_note.ascii_down ());
            rb_ban.dispose_vm ();

            TestAsync.run ((done) => {
                css2.operations.resolve_conflict.begin (
                    "c.txt", ConflictResolution.with_content (new GLib.Bytes ("resolved\n".data)),
                    (o, r) => { css2.operations.resolve_conflict.end (r); done (); }
                );
            });
            TestAsync.run ((done) => {
                css2.operations.resolve_conflict.begin ("nu.dat", ConflictResolution.use_current (),
                    (o, r) => { css2.operations.resolve_conflict.end (r); done (); });
            });
            OpOutcome? cp_cont = null;
            TestAsync.run ((done) => {
                css2.operations.continue_operation.begin ((o, r) => {
                    cp_cont = css2.operations.continue_operation.end (r); done ();
                });
            });
            assert (cp_cont != null && cp_cont.ok && css2.state == RepoState.CLEAN);
            string restored_dirty;
            GLib.FileUtils.get_contents (GLib.Path.build_filename (cs_dir, "keep-dirty.txt"), out restored_dirty);
            assert (restored_dirty == "unsaved-work\n");
            app2.shutdown ();
        } catch (GLib.Error e) {
            error ("Unexpected error in autostash banner/resume VM test: %s", e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_investigate_vm_and_perf () {
        var rb = new RepoBuilder ();
        string dir = rb.new_dir ("investigate-vm");
        try {
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (
                dir,
                "legacy.vala",
                "// top\npublic int investigate_calc (int x, int y) {\n    return (x * 3) + y;\n}\n// bottom\n",
                "Add investigate_calc in legacy.vala"
            );
            rb.git (dir, { "mv", "legacy.vala", "modern.vala" });
            rb.git (dir, { "commit", "-m", "Move legacy.vala to modern.vala" });
            rb.commit_file (
                dir,
                "modern.vala",
                "// top\npublic   int   investigate_calc (int x, int y) {\n    return (x * 3) + y;\n}\n// extra\n",
                "Reformat whitespace in modern.vala"
            );

            var settings = new SettingsService ("/nonexistent-schema-dir");
            var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);

            var vm = new InvestigateViewModel (sess, settings, new FileTarget ("modern.vala", null, null, false, false, 2, 3));
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.hits.get_n_items () > 0 && vm.diff_text != "", 5000));
            assert (vm.frame_count () == 1);
            assert (!vm.can_go_back);
            assert (vm.can_go_deeper);

            // Ignore whitespace toggle persists to settings and re-runs
            vm.ignore_whitespace = true;
            assert (settings.investigate_ignore_ws == true);
            assert (WatchHelpers.wait_until (() => !vm.loading, 5000));

            // Step deeper pushes breadcrumb; Go back pops cleanly
            vm.select_hit (0);
            vm.go_deeper ();
            assert (WatchHelpers.wait_until (() => !vm.loading && vm.frame_count () == 2, 5000));
            assert (vm.can_go_back);
            vm.go_back ();
            assert (vm.frame_count () == 1);
            assert (!vm.can_go_back);

            // Blame-origin candidates must use BLAME_ORIGIN (not LINE_HISTORY) and not spoof 1.0 when unreadable
            var inv_b_svc = new InvestigateService (sess, settings);
            var fake_sig = new Signature ("Dev", "dev@example.com", new GLib.DateTime.now_utc ());
            var missing_cm = new BlameCommit (
                Oid.parse ("deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"),
                fake_sig, fake_sig, "Synthetic missing origin"
            );
            var hunks = new Gee.ArrayList<BlameHunk> ();
            hunks.add (new BlameHunk (missing_cm, "nonexistent/orig.vala", 1, 2, 2));
            var fake_blame = new BlameResult (hunks, new Gee.ArrayList<string> ());
            Gee.ArrayList<InvestigateHit>? b_hits = null;
            TestAsync.run ((done) => {
                inv_b_svc.investigate_range_with_blame.begin (
                    "modern.vala", null,
                    { "// top", "public   int   investigate_calc (int x, int y) {", "    return (x * 3) + y;", "}" },
                    2, 3, true, false, 50, fake_blame, null,
                    (o, r) => {
                        try { b_hits = inv_b_svc.investigate_range_with_blame.end (r); done (); }
                        catch (GLib.Error e) { done (e); }
                    }
                );
            });
            assert (b_hits != null);
            foreach (var h in b_hits) {
                assert (h.path != "nonexistent/orig.vala");
            }

            // 10x sanity guard for rapid cancel responsiveness; tight 100 ms budget runs in tests/test_perf_budgets.vala (/perf/investigate_20k_and_reflog_5k_vm).
            int64 t_can = GLib.get_monotonic_time ();
            vm.select_lines (1, 1);
            vm.cancel_active ();
            int64 can_ms = (GLib.get_monotonic_time () - t_can) / 1000;
            assert (can_ms < 1000);
            vm.dispose_vm ();

            // 10x sanity guards; tight 500 ms / 3000 ms budgets run in tests/test_perf_budgets.vala (/perf/investigate_20k_and_reflog_5k_vm).
            var big_sb = new GLib.StringBuilder ();
            for (int i = 1; i <= 20000; i++) {
                if (i == 12345) {
                    big_sb.append ("    public int unique_perf_token_probe_20k (int n) { return n + 42; }\n");
                } else {
                    big_sb.append_printf ("    int line_padding_value_%d = %d;\n", i, i);
                }
            }
            rb.commit_file (dir, "big_20k.vala", big_sb.str, "Add 20k line file");

            var inv_svc = new InvestigateService (sess, settings);
            InvestigateBlameData? bdata = null;
            int64 t_blame = GLib.get_monotonic_time ();
            TestAsync.run ((done) => {
                inv_svc.load_file_blame.begin ("big_20k.vala", null, true, false, null, (o, r) => {
                    try { bdata = inv_svc.load_file_blame.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            int64 blame_ms = (GLib.get_monotonic_time () - t_blame) / 1000;
            assert (bdata != null && bdata.lines.length == 20000);
            assert (blame_ms < 5000);

            int64 t_search = GLib.get_monotonic_time ();
            Gee.ArrayList<InvestigateHit>? big_hits = null;
            TestAsync.run ((done) => {
                inv_svc.investigate_range.begin (
                    "big_20k.vala", null, bdata.lines, 12345, 12345, true, false, 50, null,
                    (o, r) => {
                        try { big_hits = inv_svc.investigate_range.end (r); done (); } catch (GLib.Error e) { done (e); }
                    }
                );
            });
            int64 search_ms = (GLib.get_monotonic_time () - t_search) / 1000;
            assert (big_hits != null && big_hits.size >= 1 && big_hits.size <= 50);
            assert (search_ms < 30000);

            services.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_reflog_and_recyclable_tips_vm_and_5k_perf () {
        var rb = new RepoBuilder ();
        string dir = rb.new_dir ("reflog-tips");
        try {
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "f.txt", "v1\n", "Base commit");
            string base_oid = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir, "f.txt", "v2\n", "Orphan child 1");
            rb.commit_file (dir, "f.txt", "v3\n", "Orphan tip");
            string orphan_tip = rb.git (dir, { "rev-parse", "HEAD" }).strip ();
            // Hard reset back to base_oid so orphan child 1 + orphan tip become recyclable!
            rb.git (dir, { "reset", "--hard", base_oid });

            var settings = new SettingsService ("/nonexistent-schema-dir");
            var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);

            var rlm = new ReflogListViewModel (sess);
            assert (WatchHelpers.wait_until (() => !rlm.loading && rlm.rows.get_n_items () >= 4, 5000));
            assert (rlm.recyclable_total == 2);
            assert (rlm.recyclable_tips.get_n_items () == 1);
            var tip = (RecyclableTip) rlm.recyclable_tips.get_item (0);
            assert (tip.commit.oid.hex == orphan_tip);
            assert (tip.commits_below == 1);

            // GraphPanelViewModel reflog mode walks 5,000 reflog entries under 300 ms.
            string dir5k = rb.new_dir ("reflog-5k");
            rb.git (dir5k, { "init", "-b", "main" });
            rb.commit_file (dir5k, "k.txt", "0\n", "Zero");
            string c0 = rb.git (dir5k, { "rev-parse", "HEAD" }).strip ();
            rb.commit_file (dir5k, "k.txt", "1\n", "One");
            string c1 = rb.git (dir5k, { "rev-parse", "HEAD" }).strip ();
            // Append 5000 synthetic reflog records directly to .git/logs/HEAD cleanly.
            var rsb = new GLib.StringBuilder ();
            string zero = "0000000000000000000000000000000000000000";
            for (int i = 0; i < 5000; i++) {
                string from_h = (i == 0) ? zero : c0;
                rsb.append_printf ("%s %s Test <t@e> 170000%04d +0000\tcheckout: step %d\n", from_h, c1, i, i);
            }
            GLib.FileUtils.set_contents (GLib.Path.build_filename (dir5k, ".git", "logs", "HEAD"), rsb.str);

            RepositorySession? sess5k = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir5k), null, (o, r) => {
                    try { sess5k = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess5k != null);

            int64 t0 = GLib.get_monotonic_time ();
            var g5k = new GraphPanelViewModel (sess5k, settings, null, "HEAD");
            assert (WatchHelpers.wait_until (() => !g5k.loading && g5k.row_count == 5000, 5000));
            int64 elapsed_ms = (GLib.get_monotonic_time () - t0) / 1000;
            // 10x sanity guard; tight 300 ms budget runs in tests/test_perf_budgets.vala (/perf/investigate_20k_and_reflog_5k_vm).
            assert (elapsed_ms < 3000);
            var first_cm = g5k.commit_at (0);
            assert (first_cm != null && first_cm.reflog_selector == "HEAD@{0}");
            assert (first_cm.reflog_message != null);

            rlm.dispose_vm ();
            g5k.dispose_vm ();
            services.shutdown ();
        } catch (GLib.FileError e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_agent_vm_and_prompt_presets () {
        var rb = new RepoBuilder ();
        try {
            string dir = rb.new_dir ("agent-vm-repo");
            rb.git (dir, { "init", "-b", "main" });
            rb.commit_file (dir, "a.txt", "hello\n", "Initial");

            string data_dir = rb.new_dir ("agent-vm-xdg");
            var settings = new SettingsService (
                null, GLib.SettingsBackend.memory_settings_backend_new ()
            );
            var services = new AppServices (
                new CliBackend (), settings, data_dir, 0, false, false
            );
            services.agents.use_fake_provider = true;
            settings.set_provider_enabled ("claude", true);

            RepositorySession? sess = null;
            TestAsync.run ((done) => {
                services.open_repository.begin (File.new_for_path (dir), null, (o, r) => {
                    try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (sess != null);

            var wvm = new AgentWindowViewModel (services.agents, settings, sess);
            var tab = wvm.selected_tab;
            assert (tab != null);
            assert (tab.claude_enabled && !tab.codex_enabled);
            var svm = tab.create_draft (AgentProviderId.CLAUDE_CODE);
            assert (svm.is_draft);

            // Draft persistence
            svm.draft_prompt = "Check `foo & bar`";
            assert (WatchHelpers.wait_until (() => svm.session.composer_text == "Check `foo & bar`", 1000));
            svm.rename ("My custom title");
            assert (svm.title_text == "My custom title");

            // Folding consecutive Bash / Tool uses + deltas + simple markdown
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "b1", "git status"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Bash", "b2", "git diff"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Read", "t1", "a.txt"));
            svm.apply_event (new AgentEvent (AgentEventKind.TOOL_USE, null, "Edit", "t2", "b.txt"));
            svm.apply_event (new AgentEvent (AgentEventKind.TEXT_DELTA, "Part 1 "));
            svm.apply_event (new AgentEvent (AgentEventKind.TEXT_DELTA, "Part 2"));
            bool saw_bash_2 = false;
            bool saw_tool_2 = false;
            bool saw_msg = false;
            for (uint i = 0; i < svm.rows.get_n_items (); i++) {
                var row = svm.rows.get_item (i) as AgentRow;
                if (row.kind == AgentRowKind.BASH_GROUP && row.count == 2) saw_bash_2 = true;
                if (row.kind == AgentRowKind.TOOL_GROUP && row.count == 2) saw_tool_2 = true;
                if (row.kind == AgentRowKind.ASSISTANT_MESSAGE && row.body == "Part 1 Part 2") saw_msg = true;
            }
            assert (saw_bash_2 && saw_tool_2 && saw_msg);

            string mk = AgentSessionViewModel.format_simple_markdown_pango ("- item `x & y`\n# Header");
            assert (mk.contains ("• item <tt>x &amp; y</tt>"));
            assert (mk.contains ("# Header"));

            // 5,000-row cap check
            for (int i = 0; i < 5020; i++) {
                svm.apply_event (new AgentEvent (AgentEventKind.TEXT_MESSAGE, "row %d".printf (i)));
            }
            assert (svm.rows.get_n_items () == AgentSessionViewModel.MAX_ROWS);

            // PromptPresets diff cap (200 KiB) & binary omission
            var big_lines = new Gee.ArrayList<NoGit.Core.DiffLine> ();
            for (int i = 0; i < 4000; i++) {
                big_lines.add (new NoGit.Core.DiffLine (DiffLineKind.ADDED, -1, i + 1, "line content payload 01234567890123456789012345678901234567890123456789"));
            }
            var hunks = new Gee.ArrayList<NoGit.Core.Hunk> ();
            hunks.add (new NoGit.Core.Hunk (1, 0, 1, 4000, "@@ -0,0 +1,4000 @@", big_lines));
            var fdiffs = new Gee.ArrayList<NoGit.Core.FileDiff> ();
            fdiffs.add (new NoGit.Core.FileDiff ("big.bin", "big.bin", ChangeKind.MODIFIED, "100644", "100644", 0, true, false, new Gee.ArrayList<NoGit.Core.Hunk> ()));
            fdiffs.add (new NoGit.Core.FileDiff ("big.txt", "big.txt", ChangeKind.MODIFIED, "100644", "100644", 0, false, false, hunks));
            int fc;
            int sz;
            bool trunc;
            string diff_txt = PromptPresets.build_diff_text (fdiffs, out fc, out sz, out trunc);
            assert (fc == 2 && trunc && sz <= PromptPresets.MAX_DIFF_BYTES);
            assert (diff_txt.contains ("big.bin (binary file)"));

            // CommitDialogViewModel.generate_message_async + user-edit preservation
            GLib.FileUtils.set_contents (GLib.Path.build_filename (dir, "a.txt"), "changed\n");
            rb.git (dir, { "add", "a.txt" });
            var cvm = new CommitDialogViewModel.for_session (sess, settings);
            PromptPresetPreview? preview = null;
            TestAsync.run ((done) => {
                PromptPresets.build_commit_message_preview.begin (sess, settings, null, (o, r) => {
                    try { preview = PromptPresets.build_commit_message_preview.end (r); done (); } catch (GLib.Error e) { done (e); }
                });
            });
            assert (preview != null && preview.file_count >= 1);
            bool gen_done = false;
            cvm.generate_message_async.begin (services.agents, AgentProviderId.CLAUDE_CODE, preview.prompt, (o, r) => {
                cvm.generate_message_async.end (r);
                gen_done = true;
            });
            assert (WatchHelpers.wait_until (() => gen_done, 5000));
            assert (cvm.message == "feat: update workspace implementation");
            assert (cvm.pending_generated_message == null);

            cvm.dispose_vm ();
            wvm.dispose_vm ();
            services.shutdown ();
        } catch (GLib.FileError e) {
            error (e.message);
        } finally {
            rb.cleanup ();
        }
    }

    private static void test_prefs_welcome_and_tag_grouping () {
        var rb = new RepoBuilder ();
        string? prev_global_cfg = Environment.get_variable ("GIT_CONFIG_GLOBAL");
        try {
            string tmp_dir = rb.new_dir ("prefs-vm");
            string global_cfg = Path.build_filename (tmp_dir, "gitconfig");
            GLib.FileUtils.set_contents (global_cfg, "[user]\n\tname = Old Name\n\temail = old@example.com\n");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", global_cfg, true);

            var backend = new NoGit.Git.CliBackend ();
            var settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var services = new AppServices (backend, settings, null, 0, false, false);

            // 1. PrefsViewModel draft buffering, validation, global config write, privacy & low-level reset
            var prefs = new PrefsViewModel (services);
            assert (prefs.categories.get_n_items () == 9);
            assert (!settings.is_provider_enabled ("claude") && !settings.is_provider_enabled ("codex"));

            bool loaded = false;
            prefs.load_external_state_async.begin (null, (o, r) => {
                prefs.load_external_state_async.end (r);
                loaded = true;
            });
            assert (WatchHelpers.wait_until (() => loaded, 8000));
            assert (prefs.global_user_name == "Old Name");
            assert (prefs.global_user_email == "old@example.com");

            // Search filtering
            prefs.search_query = "AI";
            assert (prefs.categories.get_n_items () == 2);
            prefs.search_query = "Codex";
            assert (prefs.categories.get_n_items () == 1);
            assert (((PrefCategoryItem) prefs.categories.get_item (0)).id == "ai");
            prefs.search_query = "";
            assert (prefs.categories.get_n_items () == 9);

            // Discard leaves SettingsService and global config untouched
            prefs.tab_width = 8;
            prefs.global_user_name = "Discarded";
            prefs.discard ();
            assert (prefs.tab_width == 4 && settings.tab_width == 4);
            assert (prefs.global_user_name == "Old Name");

            // Validation blocks bad email and out-of-range tab width
            prefs.global_user_email = "not-an-email";
            assert (!prefs.can_apply && prefs.validation_error != null);
            prefs.global_user_email = "new@example.com";
            prefs.tab_width = 99;
            assert (!prefs.can_apply && prefs.validation_error != null);
            prefs.tab_width = 2;
            assert (prefs.can_apply && prefs.validation_error == null);

            // Apply persists GSettings + global git config via AppServices.set_global_config
            prefs.global_user_name = "New User";
            prefs.claude_enabled = true;
            bool applied = false;
            bool apply_ok = false;
            prefs.apply_async.begin (null, (o, r) => {
                apply_ok = prefs.apply_async.end (r);
                applied = true;
            });
            assert (WatchHelpers.wait_until (() => applied, 8000));
            assert (apply_ok);
            assert (settings.tab_width == 2);
            assert (settings.is_provider_enabled ("claude"));

            string disk_cfg = "";
            GLib.FileUtils.get_contents (global_cfg, out disk_cfg);
            assert ("New User" in disk_cfg && "new@example.com" in disk_cfg);

            // Privacy actions & low-level reset
            settings.mark_preset_confirmed ("commit");
            assert (settings.is_preset_confirmed ("commit"));
            prefs.forget_confirmed_presets ();
            assert (!settings.is_preset_confirmed ("commit"));
            prefs.reset_low_level_key ("tab-width");
            assert (settings.tab_width == 4);

            // 2. CredentialService test listing & ssh-agent status check
            var cred = new CredentialService ();
            var items = new Gee.ArrayList<StoredCredential> ();
            items.add (new StoredCredential ("https", "github.com", "", "alice", ""));
            cred.set_test_saved_credentials (items);
            Gee.ArrayList<StoredCredential>? listed = null;
            cred.list_saved.begin (null, (o, r) => {
                try { listed = cred.list_saved.end (r); } catch (GLib.Error e) { error (e.message); }
            });
            assert (WatchHelpers.wait_until (() => listed != null, 3000));
            assert (listed.size == 1 && listed.get (0).host == "github.com");
            string? ssh_status = null;
            CredentialService.check_ssh_agent_status.begin (null, (o, r) => {
                ssh_status = CredentialService.check_ssh_agent_status.end (r);
            });
            assert (WatchHelpers.wait_until (() => ssh_status != null, 3000));
            assert (ssh_status.length > 0);
            cred.set_test_saved_credentials (null);

            // 3. WelcomeWizardViewModel Steps 1 & 3
            var empty_cfg = Path.build_filename (tmp_dir, "empty_gitconfig");
            GLib.FileUtils.set_contents (empty_cfg, "");
            Environment.set_variable ("GIT_CONFIG_GLOBAL", empty_cfg, true);

            var wizard = new WelcomeWizardViewModel (settings);
            bool probed = false;
            wizard.probe_environment_async.begin (services, null, (o, r) => {
                wizard.probe_environment_async.end (r);
                probed = true;
            });
            assert (WatchHelpers.wait_until (() => probed, 8000));
            assert (wizard.git_valid);
            assert (wizard.needs_identity_step);
            assert (!wizard.save_global_identity);

            wizard.git_path = "/nonexistent/nogit-missing-git";
            bool bad_git_done = false;
            bool bad_git_ok = true;
            wizard.check_git_async.begin (null, (o, r) => {
                bad_git_ok = wizard.check_git_async.end (r);
                bad_git_done = true;
            });
            assert (WatchHelpers.wait_until (() => bad_git_done, 5000));
            assert (!bad_git_ok && !wizard.git_valid && wizard.git_error != null);

            wizard.global_user_name = "Wizard User";
            wizard.global_user_email = "wiz@example.com";
            assert ("Wizard User" in wizard.identity_confirm_message ());
            bool id_written = false;
            wizard.write_global_identity_async.begin (services, null, (o, r) => {
                wizard.write_global_identity_async.end (r);
                id_written = true;
            });
            assert (WatchHelpers.wait_until (() => id_written, 5000));
            string wiz_cfg = "";
            GLib.FileUtils.get_contents (empty_cfg, out wiz_cfg);
            assert ("Wizard User" in wiz_cfg && "wiz@example.com" in wiz_cfg);

            // 4. Tag-Grouping classification in BranchesPanelViewModel
            var dummy_oid = Oid ("0123456789abcdef0123456789abcdef01234567");
            var tag_store = new GLib.ListStore (typeof (BranchRow));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/v1.0.0", "v1.0.0", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 0, 0));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/milestone-alpha", "milestone-alpha", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 1, 1));
            tag_store.append (new BranchRow (new NoGit.Core.Ref (
                "refs/tags/misc-snap", "misc-snap", RefKind.TAG, dummy_oid, dummy_oid, false
            ), 2, 2));
            var groups = BranchesPanelViewModel.compute_tag_groups (tag_store, "v*", "milestone-*", "Other");
            assert (groups.size == 3);
            assert (groups.get (0).label == "Release (1)");
            assert (groups.get (1).label == "Milestone (1)");
            assert (groups.get (2).label == "Other (1)");

            wizard.dispose_vm ();
            prefs.dispose_vm ();
            services.shutdown ();
        } catch (GLib.Error e) {
            error (e.message);
        } finally {
            if (prev_global_cfg != null) {
                Environment.set_variable ("GIT_CONFIG_GLOBAL", prev_global_cfg, true);
            } else {
                Environment.unset_variable ("GIT_CONFIG_GLOBAL");
            }
            rb.cleanup ();
        }
    }

    private static void test_commit_store_and_graph_row_store () {
        // SHA-1 CommitStore: raw fields, parent index resolution, timezone, ASCII & UTF-8 filter
        var store = new CommitStore (false);
        string oid1 = "1111111111111111111111111111111111111111";
        string oid0 = "0000000000000000000000000000000000000000";
        string[] f1 = {
            oid1, oid0,
            "Ada Lovelace", "ada@example.com", "1700000000", "2023-11-14T23:13:20+01:00",
            "Ada Lovelace", "ada@example.com", "1700000000", "Fix café parser"
        };
        string[] f0 = {
            oid0, "",
            "Grace Hopper", "grace@example.com", "1699990000", "2023-11-14T19:26:40Z",
            "Grace Hopper", "grace@example.com", "1699990000", "Initial commit"
        };
        try {
            int i1 = store.append_raw_fields (f1, 0, 10);
            int i0 = store.append_raw_fields (f0, 0, 10);
            assert (i1 == 0 && i0 == 1 && store.count == 2);
            assert (store.index_of_hex (oid1) == 0);
            assert (store.index_of_hex (oid0) == 1);
            assert (store.parent_index_at (0, 0) == 1);
            var c1 = store.commit_at (0);
            assert (c1.oid.hex == oid1);
            assert (c1.parents.size == 1 && c1.parents.get (0).hex == oid0);
            assert (c1.author.name == "Ada Lovelace");
            assert (c1.author.when.get_utc_offset () == (int64) 3600 * 1000000);
            assert (c1.subject == "Fix café parser");
            assert (store.matches_filter (0, "café", false));
            assert (store.matches_filter (0, "lovelace", true));
            assert (!store.matches_filter (0, "initial", true));
            assert (store.matches_filter (1, "initial", true));
        } catch (GLib.Error e) {
            error (e.message);
        }

        // SHA-256 CommitStore + GraphRowStore round-trip
        var store256 = new CommitStore (true);
        string s256 = string.nfill (64, 'b');
        var c256 = new Commit (
            Oid (s256),
            new Gee.ArrayList<Oid?> (),
            new Signature ("Linus", "linus@example.com", new GLib.DateTime.now_utc ()),
            new Signature ("Linus", "linus@example.com", new GLib.DateTime.now_utc ()),
            "SHA-256 root"
        );
        int idx256 = store256.append_commit (c256);
        assert (idx256 == 0 && store256.index_of_hex (s256) == 0);
        assert (store256.commit_at (0).oid.hex == s256);

        var grow_store = new GraphRowStore ();
        GraphEdge[] edges = { GraphEdge (0, 1, 2, EdgeKind.FROM_NODE) };
        grow_store.append_raw (0, 2, 2, true, false, edges, 1);
        var gr = grow_store.row_at (0, Oid (oid1));
        assert (gr.lane == 0 && gr.color == 2 && gr.lane_count == 2 && gr.is_merge && !gr.is_root);
        assert (gr.edges.size == 1 && gr.edges.get (0).to_lane == 1);
    }

    private static void test_graph_filter_and_goto_cancel () {
        var rb = new RepoBuilder ();
        string repo = rb.new_dir ("p1-p2-graph");
        rb.git (rb.root_tmp, { "init", repo });
        rb.git (repo, { "config", "user.name", "Probe Author" });
        rb.git (repo, { "config", "user.email", "probe@example.com" });

        // Import 25,000 commits: oldest #1 ("needle early") and #2 ("target oid"), newest #24900 ("needle recent").
        // GraphPanelViewModel pauses around READ_AHEAD=20000, placing #24900 before pause and #1/#2 after pause.
        var fi = new StringBuilder ();
        int base_epoch = 1700000000;
        for (int idx = 1; idx <= 25000; idx++) {
            string msg;
            if (idx == 1) {
                msg = "needle early commit";
            } else if (idx == 2) {
                msg = "deep target commit for cancel test";
            } else if (idx == 24900) {
                msg = "needle recent commit";
            } else {
                msg = "fill commit %d".printf (idx);
            }
            fi.append_printf ("commit refs/heads/main\nmark :%d\ncommitter Probe Author <probe@example.com> %d +0000\n",
                idx, base_epoch + idx);
            fi.append_printf ("data %d\n%s\n", msg.length, msg);
            if (idx > 1) {
                fi.append_printf ("from :%d\n", idx - 1);
            }
            fi.append_printf ("M 100644 inline f.txt\ndata 2\nx\n");
        }
        try {
            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDIN_PIPE | GLib.SubprocessFlags.STDERR_PIPE
            );
            launcher.set_cwd (repo);
            var proc = launcher.spawnv ({ "git", "fast-import", "--quiet" });
            string stderr_buf;
            proc.communicate_utf8 (fi.str, null, null, out stderr_buf);
            assert (proc.get_successful ());
            rb.git (repo, { "checkout", "-f", "main" });
        } catch (GLib.Error e) {
            error (e.message);
        }

        string deep_target_hex = rb.git (repo, { "rev-parse", "main~24998" }).strip ();
        var deep_oid = Oid.parse (deep_target_hex);
        assert (deep_oid != null);

        var settings = new SettingsService ("/nonexistent-schema-dir");
        var services = new AppServices (new CliBackend (), settings, null, 0, false, false);
        RepositorySession? sess = null;
        TestAsync.run ((done) => {
            services.open_repository.begin (File.new_for_path (repo), null, (o, r) => {
                try { sess = services.open_repository.end (r); done (); } catch (GLib.Error e) { done (e); }
            });
        });
        assert (sess != null);

        var gvm = new GraphPanelViewModel (sess, settings);
        try {
            // Wait until initial stream pauses (~20,200 commits loaded, < 25,000 total).
            assert (WatchHelpers.wait_until (() => gvm.stream_paused && gvm.commit_count >= 20000, 15000));
            assert (gvm.commit_count < 25000);

            // 1. Filter matches before pause point without losing tail notification.
            gvm.filter_text = "needle";
            assert (gvm.filter_active);
            assert (gvm.row_count == 1);
            assert (gvm.stream_paused);
            assert (!gvm.searching_unloaded);
            assert (gvm.search_banner_visible);
            assert (gvm.can_search_all);
            assert ("1 match in the first" in gvm.search_status_text);

            // Scrolling to the end of filtered matches resumes and finds the older "needle early commit".
            gvm.set_visible_end (gvm.row_count + 1);
            assert (WatchHelpers.wait_until (() => gvm.row_count >= 2, 15000));
            assert (gvm.row_count == 2);

            // Wait/pause check or Search All scans to stream_completed cleanly.
            if (gvm.stream_paused) {
                gvm.search_all_filtered ();
            }
            assert (WatchHelpers.wait_until (() => gvm.stream_completed && !gvm.searching_unloaded, 15000));

            // 2. Reload to re-enter paused state and verify cancel_search returns CANCELLED (Finding #5).
            gvm.filter_text = "";
            gvm.reload ();
            assert (WatchHelpers.wait_until (() => gvm.stream_paused && !gvm.stream_completed, 15000));

            GoToCommitOutcome? outcome = null;
            gvm.go_to_commit_async.begin (deep_oid, null, (o, r) => {
                outcome = gvm.go_to_commit_async.end (r);
            });
            assert (WatchHelpers.wait_until (() => gvm.searching_unloaded && gvm.can_cancel_search, 10000));
            gvm.cancel_search ();
            assert (WatchHelpers.wait_until (() => outcome != null, 10000));
            assert (outcome == GoToCommitOutcome.CANCELLED);
        } finally {
            gvm.dispose_vm ();
            services.sessions.release (sess);
            services.shutdown ();
            rb.cleanup ();
        }
    }

    private static void test_submodule_pointer_changes_and_card () {
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        fake.primary_state.seed_demo_submodules ();

        Oid old_oid = SampleRepository.expand_oid ("1111aaaa");
        Oid new_oid = SampleRepository.expand_oid ("2222bbbb");
        var commits = new Gee.ArrayList<Commit> ();
        var sig = new Signature ("Dev", "dev@example.com", new GLib.DateTime.now_utc ());
        for (int i = 0; i < 105; i++) {
            Oid cid = SampleRepository.expand_oid ("c%07x".printf (i + 1));
            commits.add (new Commit (cid, new Gee.ArrayList<Oid?> (), sig, sig, "Submodule commit %d".printf (i)));
        }
        fake.primary_state.scripted_submodule_logs.set ("libs/ui", commits);

        var sub_entry = new StatusEntry (
            "libs/ui",
            null,
            FileStatus.UNMODIFIED,
            FileStatus.MODIFIED,
            ConflictKind.NONE,
            true,
            -1,
            null,
            null,
            new SubmoduleFlags (true, true, false)
        );
        var next_entries = new Gee.ArrayList<StatusEntry> ();
        next_entries.add_all (fake.primary_state.status.entries);
        next_entries.add (sub_entry);
        fake.primary_state.status = new StatusSnapshot (fake.primary_state.status.branch, next_entries);

        var h_lines = new Gee.ArrayList<NoGit.Core.DiffLine> ();
        h_lines.add (new NoGit.Core.DiffLine (DiffLineKind.REMOVED, 1, -1, "Subproject commit " + old_oid.hex));
        h_lines.add (new NoGit.Core.DiffLine (DiffLineKind.ADDED, -1, 1, "Subproject commit " + new_oid.hex + "-dirty"));
        var hunks = new Gee.ArrayList<Hunk> ();
        hunks.add (new Hunk (1, 1, 1, 1, "", h_lines));
        var fd = new FileDiff (
            "libs/ui",
            "libs/ui",
            ChangeKind.MODIFIED,
            "160000",
            "160000",
            0,
            false,
            false,
            hunks
        );
        fake.primary_state.sample_diffs.add (fd);

        var session = open_demo_session (services);
        var wvm = new WorkingTreeViewModel (session);
        WorkingFileRow? wt_sub = null;
        for (uint i = 0; i < wvm.unstaged.get_n_items (); i++) {
            var r = (WorkingFileRow) wvm.unstaged.get_item (i);
            if (r.path == "libs/ui") {
                wt_sub = r;
                break;
            }
        }
        assert (wt_sub != null && wt_sub.is_submodule && wt_sub.is_out_of_sync);
        assert ("new commits" in wt_sub.state_text && "modified content" in wt_sub.state_text);

        var cvm = new ChangesPanelViewModel (session, services.settings);
        cvm.show_working_file (wt_sub);
        pump_until (() => !cvm.busy && cvm.submodule_change != null);
        assert (cvm.is_submodule_change);
        assert (!cvm.can_stage_hunk && !cvm.can_unstage_hunk && !cvm.can_revert_hunk);
        var sc = cvm.submodule_change;
        assert (sc != null);
        assert (sc.from_oid != null && Oid.equal ((Oid) sc.from_oid, old_oid));
        assert (sc.to_oid != null && Oid.equal ((Oid) sc.to_oid, new_oid));
        assert (sc.has_dirty_content);
        assert (sc.brings_in_count == SubmoduleChangeViewModel.MAX_COMMITS);
        assert (sc.brings_in_capped);
        assert (sc.range_spec == "%s..%s".printf (old_oid.hex, new_oid.hex));
        assert (sc.can_open && sc.can_update_to_recorded);

        // Uninitialised submodule shows helpful hint + Initialise action.
        var uninit_sc = new SubmoduleChangeViewModel (session, "vendor/sdk", true, false);
        bool loaded_uninit = false;
        uninit_sc.load.begin (null, null, null, null, (o, r) => {
            uninit_sc.load.end (r);
            loaded_uninit = true;
        });
        pump_until (() => loaded_uninit);
        assert (uninit_sc.is_uninitialised && uninit_sc.can_initialise && !uninit_sc.can_open);
        assert (uninit_sc.missing_hint != null && "not initialised" in uninit_sc.missing_hint);

        // FileRow recognizes 160000 mode as submodule.
        var fr = new FileRow (new FileChange (ChangeKind.MODIFIED, "libs/ui", null, 0, 1, 1, false, "160000", "160000"));
        assert (fr.is_submodule);

        cvm.dispose_vm ();
        wvm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_submodule_commands_and_add_dialog_vm () {
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        fake.primary_state.seed_demo_submodules ();
        var session = open_demo_session (services);

        // AddSubmoduleViewModel: URL auto-path suggestion, validation, and add_async.
        var add_vm = new AddSubmoduleViewModel (session);
        add_vm.url = "https://example.org/team/meta-layer.git";
        assert (add_vm.sub_path == "meta-layer");
        assert (add_vm.can_add);
        add_vm.sub_path = "../escape";
        assert (!add_vm.can_add && add_vm.validation_error != null);
        add_vm.sub_path = "libs/ui";
        assert (!add_vm.can_add && add_vm.validation_error != null); // duplicate
        add_vm.sub_path = "vendor/layer";
        assert (add_vm.can_add && add_vm.validation_error == null);
        add_vm.branch = "scarthgap";
        bool added = false;
        bool add_ok = false;
        add_vm.add_async.begin ((o, r) => {
            add_ok = add_vm.add_async.end (r);
            added = true;
        });
        pump_until (() => added);
        assert (add_ok);
        add_vm.dispose_vm ();

        // SubmoduleCommands.plan_guard with detached commits + modified files.
        var dc = new Gee.ArrayList<string> ();
        dc.add ("deadbeef WIP hack on submodule");
        var risk = new SubmoduleRisk ("libs/ui", "libs/ui", "/tmp/fake-wt/libs/ui", 2, 1, 1, dc);
        fake.primary_state.scripted_risks.set ("libs/ui", risk);
        SubmoduleGuardPlan? plan = null;
        SubmoduleCommands.plan_guard.begin (session, SubmoduleGuardActionKind.UPDATE, { "libs/ui" }, (o, r) => {
            plan = SubmoduleCommands.plan_guard.end (r);
        });
        pump_until (() => plan != null);
        assert (plan.has_risk);
        assert (plan.first_detached_risk != null);
        assert (plan.first_at_risk_worktree == "/tmp/fake-wt/libs/ui");
        string body = plan.summary_body ();
        assert ("1 detached commit" in body && "2 modified files" in body && "1 untracked file" in body);

        // Two-step remove plan: step 1 keeps .git/modules/<name>, step 2 removes only if asked.
        OpOutcome? rm_out = null;
        session.operations.submodule_remove.begin ("vendor/layer", false, false, (o, r) => {
            rm_out = session.operations.submodule_remove.end (r);
        });
        pump_until (() => rm_out != null);
        assert (rm_out.ok);

        // RepoSettingsViewModel submodules tab rows + set_branch.
        var rsvm = new RepoSettingsViewModel (session);
        bool loaded_subs = false;
        rsvm.load_submodules_async.begin ((o, r) => {
            rsvm.load_submodules_async.end (r);
            loaded_subs = true;
        });
        pump_until (() => loaded_subs);
        assert (rsvm.submodules.get_n_items () >= 3);
        var row0 = (SubmoduleConfigRow) rsvm.submodules.get_item (0);
        assert (row0.name != "" && row0.url != "");
        bool set_br = false;
        bool set_br_ok = false;
        rsvm.submodule_set_branch_async.begin ("libs/ui", "main", (o, r) => {
            set_br_ok = rsvm.submodule_set_branch_async.end (r);
            set_br = true;
        });
        pump_until (() => set_br);
        assert (set_br_ok);

        // Verify Finding #1, #3 & Nit #3, #6 in FakeGitBackend: explicit flags & mode, card init, guard filtering, .gitignore check
        bool rem_upd_done = false;
        rsvm.submodule_update_async.begin ("libs/ui", true, (o, r) => {
            assert (rsvm.submodule_update_async.end (r));
            rem_upd_done = true;
        });
        pump_until (() => rem_upd_done);
        bool init_all_done = false;
        SubmoduleCommands.run_init_update.begin (session, null, true, true, SubmoduleUpdateMode.RECORDED, (o, r) => {
            assert (SubmoduleCommands.run_init_update.end (r).ok);
            init_all_done = true;
        });
        pump_until (() => init_all_done);

        var card_vm = new SubmoduleChangeViewModel (session, "vendor/sdk", true, false);
        bool card_init_done = false;
        card_vm.init_submodule.begin ((o, r) => {
            assert (card_vm.init_submodule.end (r).ok);
            card_init_done = true;
        });
        pump_until (() => card_init_done);
        string mcalls = string.joinv (",", fake.maintenance_calls.to_array ());
        assert ("submodule_init_update:libs/ui:init=true:recursive=true:mode=remote" in mcalls);
        assert ("submodule_init_update:*:init=true:recursive=true:mode=recorded" in mcalls);
        assert ("submodule_init_update:vendor/sdk:init=true:recursive=true:mode=recorded" in mcalls);

        // Plan guard with Update All (paths=null) skips SYNCED dirty submodules when only libs/ui is OUT_OF_DATE.
        fake.primary_state.seed_demo_submodules ();
        fake.primary_state.scripted_risks.set ("libs/core",
            new SubmoduleRisk ("libs/core", "libs/core", "/tmp/fake-wt/libs/core", 1, 0, 0, null));
        SubmoduleGuardPlan? upd_plan = null;
        SubmoduleCommands.plan_guard.begin (session, SubmoduleGuardActionKind.UPDATE, null, (o, r) => {
            upd_plan = SubmoduleCommands.plan_guard.end (r);
        });
        pump_until (() => upd_plan != null);
        // libs/core is SYNCED, only libs/ui is OUT_OF_DATE so no false positive for libs/core!
        bool saw_core_risk = false;
        foreach (var rk in upd_plan.risks) {
            if (rk.path == "libs/core") saw_core_risk = true;
        }
        assert (!saw_core_risk);

        // AddSubmoduleViewModel rejects .gitignore-matched path cleanly
        fake.fake_ignored_paths.add ("vendor/ignored");
        var add_ign_vm = new AddSubmoduleViewModel (session);
        add_ign_vm.url = "https://example.invalid/ignored.git";
        add_ign_vm.sub_path = "vendor/ignored";
        pump_until (() => add_ign_vm.validation_error != null);
        assert (".gitignore" in add_ign_vm.validation_error && !add_ign_vm.can_add);
        add_ign_vm.dispose_vm ();

        rsvm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_submodule_sync_banner_and_prefs () {
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        fake.primary_state.seed_demo_submodules ();

        // Default is ASK; OUT_OF_DATE from parent shows the banner.
        assert (services.settings.submodule_auto_update == SubmoduleAutoUpdate.ASK);
        var session = open_demo_session (services);
        var banner_vm = new SubmoduleSyncBannerViewModel (session, services.settings);
        assert (banner_vm.visible);
        assert (banner_vm.count == 1);
        assert ("libs/ui" in banner_vm.title);

        // Ignore suppresses out-of-sync banner (revealing uninitialised notice while vendor/sdk is uninit),
        // then ignoring the uninitialised notice hides the banner completely.
        banner_vm.ignore_current ();
        assert (banner_vm.visible && banner_vm.is_uninitialised_notice);
        banner_vm.ignore_current ();
        assert (!banner_vm.visible);

        // New recorded commit re-surfaces banner.
        Oid next_rec = SampleRepository.expand_oid ("9999aaaa");
        Oid cur_head = SampleRepository.expand_oid ("u1444444");
        var replacement = new SubmoduleInfo (
            "libs/ui", "libs/ui", "https://example.invalid/ui.git", null, next_rec, cur_head, SubmoduleState.OUT_OF_DATE
        );
        var next_list = new Gee.ArrayList<SubmoduleInfo> ();
        foreach (var sm in fake.primary_state.submodules_list) {
            next_list.add (sm.path == "libs/ui" ? replacement : sm);
        }
        fake.primary_state.submodules_list.clear ();
        fake.primary_state.submodules_list.add_all (next_list);
        session.request_refresh (RefreshScope.SUBMODULES);
        assert (WatchHelpers.wait_until (() => banner_vm.visible, 5000));
        assert (banner_vm.visible && banner_vm.count == 1);

        // Self-move inside submodule (head moves, recorded stays) suppresses banner.
        Oid moved_head = SampleRepository.expand_oid ("u1555555");
        var self_moved = new SubmoduleInfo (
            "libs/ui", "libs/ui", "https://example.invalid/ui.git", null, next_rec, moved_head, SubmoduleState.OUT_OF_DATE
        );
        fake.primary_state.submodules_list.clear ();
        fake.primary_state.submodules_list.add (self_moved);
        session.request_refresh (RefreshScope.SUBMODULES);
        assert (WatchHelpers.wait_until (() => !banner_vm.visible, 5000));
        assert (!banner_vm.visible);

        // NEVER hides; ALWAYS emits auto_update_requested on new recorded pointer.
        Oid rec3 = SampleRepository.expand_oid ("aaaabbbb");
        fake.primary_state.submodules_list.clear ();
        fake.primary_state.submodules_list.add (new SubmoduleInfo (
            "libs/ui", "libs/ui", "https://example.invalid/ui.git", null, rec3, moved_head, SubmoduleState.OUT_OF_DATE
        ));
        services.settings.submodule_auto_update = SubmoduleAutoUpdate.ALWAYS;
        var banner_vm2 = new SubmoduleSyncBannerViewModel (session, services.settings);
        int auto_count = 0;
        string[]? auto_paths = null;
        banner_vm.auto_update_requested.connect ((ps) => { auto_count++; auto_paths = ps; });
        banner_vm2.auto_update_requested.connect ((ps) => { auto_count++; auto_paths = ps; });
        session.request_refresh (RefreshScope.SUBMODULES);
        assert (WatchHelpers.wait_until (() => auto_paths != null, 5000));
        assert (auto_count == 1);
        assert (auto_paths.length == 1 && auto_paths[0] == "libs/ui");
        banner_vm.mark_auto_update_finished ();
        assert (banner_vm.visible); // falls back to banner if not resolved
        banner_vm2.dispose_vm ();

        // When only UNINITIALIZED submodules exist, show the uninitialised notice regardless of NEVER.
        fake.primary_state.submodules_list.clear ();
        fake.primary_state.submodules_list.add (new SubmoduleInfo (
            "vendor/a", "vendor/a", "https://example.invalid/a.git", null, rec3, null, SubmoduleState.UNINITIALIZED
        ));
        fake.primary_state.submodules_list.add (new SubmoduleInfo (
            "vendor/b", "vendor/b", "https://example.invalid/b.git", null, rec3, null, SubmoduleState.UNINITIALIZED
        ));
        services.settings.submodule_auto_update = SubmoduleAutoUpdate.NEVER;
        session.request_refresh (RefreshScope.SUBMODULES);
        assert (WatchHelpers.wait_until (() => banner_vm.visible && banner_vm.is_uninitialised_notice, 5000));
        assert (banner_vm.uninitialised_count == 2 && banner_vm.action_label == "Initialise");
        assert ("2 submodules" in banner_vm.title);
        banner_vm.ignore_current ();
        assert (!banner_vm.visible);

        // PrefsViewModel saves submodule_auto_update_index & PullDialogViewModel defaults include_submodules.
        var pvm = new PrefsViewModel (services);
        pvm.submodule_auto_update_index = 1;
        bool prefs_done = false;
        bool prefs_ok = false;
        pvm.apply_async.begin (null, (o, r) => {
            prefs_ok = pvm.apply_async.end (r);
            prefs_done = true;
        });
        assert (WatchHelpers.wait_until (() => prefs_done, 5000));
        assert (prefs_ok);
        assert (services.settings.submodule_auto_update == SubmoduleAutoUpdate.ALWAYS);

        fake.primary_state.config_entries.add (new ConfigEntry (ConfigScope.LOCAL, "", "submodule.recurse", "true"));
        fake.primary_state.rebuild_config ();
        bool cfg_refreshed = false;
        session.refresh_now.begin (RefreshScope.CONFIG, (o, r) => {
            session.refresh_now.end (r);
            cfg_refreshed = true;
        });
        assert (WatchHelpers.wait_until (() => cfg_refreshed, 5000));
        var pull_vm = new PullDialogViewModel (session, services.settings);
        assert (pull_vm.include_submodules);
        assert (pull_vm.build_plan ().to_request ().recurse_submodules);

        pull_vm.dispose_vm ();
        pvm.dispose_vm ();
        banner_vm.dispose_vm ();
        services.shutdown ();
    }

    private static void test_submodule_conflict_solver_vm () {
        // 1. FakeGitBackend + OperationBannerViewModel + ConflictSolverViewModel
        var services = demo_like_services ();
        var fake = (FakeGitBackend) services.raw_backend;
        fake.primary_state.seed_demo_submodules ();

        Oid base_oid = SampleRepository.expand_oid ("b0001111");
        Oid ours_oid = SampleRepository.expand_oid ("c0002222");
        Oid theirs_oid = SampleRepository.expand_oid ("d0003333");
        var sig = new Signature ("Tester", "tester@example.invalid", SampleRepository.reference_now ());
        var empty_parents = new Gee.ArrayList<Oid?> ();
        var commits = new Gee.ArrayList<Commit> ();
        commits.add (new Commit (base_oid, empty_parents, sig, sig, "Base submodule release"));
        commits.add (new Commit (ours_oid, empty_parents, sig, sig, "Current hotfix bump"));
        commits.add (new Commit (theirs_oid, empty_parents, sig, sig, "Incoming upstream release"));
        fake.primary_state.scripted_submodule_logs.set ("libs/ui", commits);

        var conflicted_entries = new Gee.ArrayList<ConflictEntry> ();
        conflicted_entries.add (new ConflictEntry (
            "libs/ui",
            new IndexStageEntry ("160000", base_oid),
            new IndexStageEntry ("160000", ours_oid),
            new IndexStageEntry ("160000", theirs_oid)
        ));
        fake.primary_state.file_modes.set ("libs/ui", "160000");
        fake.primary_state.state = RepoState.MERGING;
        fake.primary_state.conflict_by_path.set ("libs/ui", ConflictKind.BOTH_MODIFIED);
        fake.primary_state.rebuild_status ();
        fake.primary_state.conflicts = new ConflictSet (conflicted_entries);

        var session = open_demo_session (services);
        var banner_vm = new OperationBannerViewModel (session);
        assert (WatchHelpers.wait_until (() => banner_vm.visible && banner_vm.conflicted.get_n_items () >= 1, 5000));
        bool found_sub_row = false;
        for (uint i = 0; i < banner_vm.conflicted.get_n_items (); i++) {
            var crow = (ConflictedFileRow) banner_vm.conflicted.get_item (i);
            if (crow.path == "libs/ui") {
                assert (crow.is_submodule);
                found_sub_row = true;
            }
        }
        assert (found_sub_row);

        var cs_vm = new ConflictSolverViewModel (session, services.settings, new FileTarget ("libs/ui"));
        assert (WatchHelpers.wait_until (() => !cs_vm.loading && cs_vm.is_submodule_conflict, 5000));
        assert (cs_vm.submodule_state != null);
        assert (cs_vm.submodule_state.base_commit != null && cs_vm.submodule_state.base_commit.subject == "Base submodule release");
        assert (cs_vm.submodule_state.ours_commit != null && cs_vm.submodule_state.ours_commit.subject == "Current hotfix bump");
        assert (cs_vm.submodule_state.theirs_commit != null && cs_vm.submodule_state.theirs_commit.subject == "Incoming upstream release");
        assert (cs_vm.submodule_state.recent_commits.size == 3);
        assert (cs_vm.submodule_checkout);
        assert ("Submodule Conflict" in cs_vm.conflict_badge_text);

        bool resolved = false;
        OpOutcome? res_out = null;
        cs_vm.resolve_submodule_commit.begin (theirs_oid, true, (o, r) => {
            res_out = cs_vm.resolve_submodule_commit.end (r);
            resolved = true;
        });
        assert (WatchHelpers.wait_until (() => resolved, 5000));
        assert (res_out != null && res_out.ok);
        assert ("resolve_submodule_conflict:libs/ui" in fake.maintenance_calls);

        cs_vm.dispose_vm ();
        banner_vm.dispose_vm ();
        services.shutdown ();

        // 2. Real git submodule pointer conflict end-to-end with ConflictSolverViewModel
        var rb = new RepoBuilder ();
        string up_sub = rb.build_empty ();
        try {
            rb.write_text (up_sub, "ver.txt", "1\n");
            rb.git (up_sub, { "add", "ver.txt" });
            rb.git (up_sub, { "commit", "-m", "sub base commit" });
            string sub_def = rb.git (up_sub, { "symbolic-ref", "--short", "HEAD" }).strip ();
            string base_hex = rb.git (up_sub, { "rev-parse", "HEAD" }).strip ();

            rb.git (up_sub, { "checkout", "-b", "branch-a" });
            rb.write_text (up_sub, "ver.txt", "2a\n");
            rb.git (up_sub, { "commit", "-am", "sub commit A" });
            string a_hex = rb.git (up_sub, { "rev-parse", "HEAD" }).strip ();

            rb.git (up_sub, { "checkout", sub_def });
            rb.write_text (up_sub, "ver.txt", "2b\n");
            rb.git (up_sub, { "commit", "-am", "sub commit B" });
            string b_hex = rb.git (up_sub, { "rev-parse", "HEAD" }).strip ();

            string parent_dir = rb.build_empty ();
            rb.write_text (parent_dir, "README.md", "root\n");
            rb.git (parent_dir, { "add", "README.md" });
            rb.git (parent_dir, { "commit", "-m", "root init" });
            string parent_def = rb.git (parent_dir, { "symbolic-ref", "--short", "HEAD" }).strip ();
            rb.git (parent_dir, { "-c", "protocol.file.allow=always", "submodule", "add", up_sub, "mods/sub" });
            rb.git (parent_dir, { "commit", "-m", "add sub at base" });
            rb.git (parent_dir, { "-C", "mods/sub", "checkout", base_hex });
            rb.git (parent_dir, { "commit", "-am", "pin sub base" });

            rb.git (parent_dir, { "checkout", "-b", "incoming" });
            rb.git (parent_dir, { "-C", "mods/sub", "checkout", b_hex });
            rb.git (parent_dir, { "commit", "-am", "move sub to B" });

            rb.git (parent_dir, { "checkout", parent_def });
            rb.git (parent_dir, { "-C", "mods/sub", "checkout", a_hex });
            rb.git (parent_dir, { "commit", "-am", "move sub to A" });

            // Merge incoming into default branch (conflicts on mods/sub, exit status 1 expected)
            rb.git (parent_dir, { "merge", "--no-ff", "incoming" }, null, null, true);

            var cli_settings = new SettingsService (null, GLib.SettingsBackend.memory_settings_backend_new ());
            var cli_services = new AppServices (new CliBackend (), cli_settings, null, 0, false, false);
            RepositorySession? cli_session = null;
            TestAsync.run ((done) => {
                cli_services.open_repository.begin (GLib.File.new_for_path (parent_dir), null, (o, r) => {
                    try {
                        cli_session = cli_services.open_repository.end (r);
                        done ();
                    } catch (GLib.Error e) {
                        done (e);
                    }
                });
            });
            assert (WatchHelpers.wait_until (() => cli_session != null && cli_session.operation.kind == RepoState.MERGING, 5000));

            var real_cs = new ConflictSolverViewModel (cli_session, cli_settings, new FileTarget ("mods/sub"));
            assert (WatchHelpers.wait_until (() => !real_cs.loading && real_cs.is_submodule_conflict, 5000));
            assert (real_cs.submodule_state != null);
            assert (real_cs.submodule_state.base_commit != null);
            assert (real_cs.submodule_state.ours_commit != null && real_cs.submodule_state.ours_commit.subject == "sub commit A");
            assert (real_cs.submodule_state.theirs_commit != null && real_cs.submodule_state.theirs_commit.subject == "sub commit B");

            bool real_resolved = false;
            OpOutcome? real_out = null;
            Oid? parsed_b = Oid.parse (b_hex);
            assert (parsed_b != null);
            Oid b_oid = (Oid) parsed_b;
            real_cs.resolve_submodule_commit.begin (b_oid, true, (o, r) => {
                real_out = real_cs.resolve_submodule_commit.end (r);
                real_resolved = true;
            });
            assert (WatchHelpers.wait_until (() => real_resolved, 5000));
            assert (real_out != null && real_out.ok);
            assert (real_cs.all_conflicts_resolved);
            string sub_head = rb.git (Path.build_filename (parent_dir, "mods/sub"), { "rev-parse", "HEAD" }).strip ();
            assert (sub_head == b_hex);

            real_cs.dispose_vm ();
            cli_services.shutdown ();
        } finally {
            rb.cleanup ();
        }
    }

    public static int main (string[] args) {
        Test.init (ref args);
        Test.add_func ("/viewmodels/commit_files_changes", test_commit_files_changes);
        Test.add_func ("/viewmodels/working_tree", test_working_tree);
        Test.add_func ("/viewmodels/journal_panel", test_journal_panel);
        Test.add_func ("/viewmodels/standard_window", test_standard_window);
        Test.add_func ("/viewmodels/tool_windows", test_tool_windows);
        Test.add_func ("/viewmodels/index_merge", test_index_merge);
        Test.add_func ("/viewmodels/graph_panel", test_graph_panel);
        Test.add_func ("/viewmodels/branches_panel", test_branches_panel);
        Test.add_func ("/viewmodels/repositories_panel", test_repositories_panel);
        Test.add_func ("/viewmodels/format_helpers", test_format_helpers);
        Test.add_func ("/viewmodels/welcome_wizard", test_welcome_wizard);
        Test.add_func ("/viewmodels/welcome_wizard/dismiss", test_welcome_wizard_dismiss);
        Test.add_func ("/viewmodels/welcome_wizard/dismiss_skips_invalid_git", test_welcome_wizard_dismiss_skips_invalid_git);
        Test.add_func ("/viewmodels/startup_plan/table", test_startup_plan_table);
        Test.add_func ("/viewmodels/switch_guard/table", test_switch_guard_table);
        Test.add_func ("/viewmodels/repository_switcher/recent_and_label", test_repository_switcher_vm);
        Test.add_func ("/viewmodels/commit_dialog_local_mode_uses_index_status",
            test_commit_dialog_local_mode_uses_index_status);
        Test.add_func ("/viewmodels/status_vm_operation_feedback", test_status_vm_operation_feedback);
        Test.add_func ("/viewmodels/working_tree_stage_unstage_discard",
            test_working_tree_stage_unstage_discard_and_selection);
        Test.add_func ("/viewmodels/stage_dialog_vm", test_stage_dialog_view_model);
        Test.add_func ("/viewmodels/discard_trash_fallback_and_refusals", test_discard_trash_fallback_and_refusals);
        Test.add_func ("/viewmodels/working_tree_invalid_regex_falls_back_to_text", test_working_tree_invalid_regex_falls_back_to_text);
        Test.add_func ("/viewmodels/changes_panel_hunk_and_row_patching", test_changes_panel_hunk_and_row_patching);
        Test.add_func ("/viewmodels/hunk_stage_reloads_diff_once", test_hunk_stage_reloads_diff_once);
        Test.add_func ("/viewmodels/commit_box_vm_drafts_amend_identity_and_commit",
            test_commit_box_vm_drafts_amend_identity_and_commit);
        Test.add_func ("/viewmodels/commit_dialog_vm_session_options_validation_and_only",
            test_commit_dialog_vm_session_options_validation_and_only);
        Test.add_func ("/viewmodels/index_editor_vm_edit_save_and_hunk_actions",
            test_index_editor_vm_edit_save_and_hunk_actions);
        Test.add_func ("/viewmodels/compare_vm_edit_save_conflict_and_permissions",
            test_compare_vm_edit_save_conflict_and_permissions);
        Test.add_func ("/viewmodels/index_editor_vm_conflict_deleted_utf8_lost_update_and_unstage_rename",
            test_index_editor_vm_conflict_deleted_utf8_lost_update_and_unstage_rename);
        Test.add_func ("/viewmodels/index_editor_edit_reads_consistent_oid",
            test_index_editor_edit_reads_consistent_oid);
        Test.add_func ("/viewmodels/compare_vm_symlink_and_size_limit",
            test_compare_vm_symlink_and_size_limit);
        Test.add_func ("/viewmodels/add_branch_and_input_dialog_vm",
            test_add_branch_and_input_dialog_view_models);
        Test.add_func ("/viewmodels/tags_and_stashes_vm",
            test_tags_and_stashes_view_models);
        Test.add_func ("/viewmodels/reset_revert_undo_and_recyclable_vm",
            test_reset_revert_undo_and_recyclable_vm);
        Test.add_func ("/viewmodels/repo_settings_and_init_vm", test_repo_settings_and_init_vm);
        Test.add_func ("/viewmodels/branch_commands", test_branch_commands_vm);
        Test.add_func ("/viewmodels/tag_stash_commands", test_tag_stash_commands_vm);
        Test.add_func ("/viewmodels/history_commands", test_history_commands_vm);
        Test.add_func ("/viewmodels/remote_fetch_vm_and_status", test_remote_fetch_vm_and_status);
        Test.add_func ("/viewmodels/push_commands_dialog_and_commit_push",
            test_push_commands_dialog_commit_push_and_server_messages);
        Test.add_func ("/viewmodels/pull_commands_dialog_and_sync",
            test_pull_commands_dialog_and_sync_vm);
        Test.add_func ("/viewmodels/clone_wizard_vm", test_clone_view_model);
        Test.add_func ("/viewmodels/remote_error_explain_failure", test_remote_error_explain_failure);
        Test.add_func ("/viewmodels/push_lease_stale_oid_and_upstream_preserve",
            test_push_lease_stale_oid_and_upstream_preserve);
        Test.add_func ("/viewmodels/remote_split_branch_with_slash", test_remote_split_branch_with_slash);
        Test.add_func ("/viewmodels/graph_working_tree_node", test_graph_working_tree_node);
        Test.add_func ("/viewmodels/working_tree_details_and_files", test_working_tree_details_and_files_vm);
        Test.add_func ("/viewmodels/operation_banner", test_operation_banner_view_model);
        Test.add_func ("/viewmodels/merge_rebase_cherrypick_plans_and_vm",
            test_merge_rebase_cherrypick_plans_and_vm);
        Test.add_func ("/viewmodels/conflict_document_and_classification",
            test_conflict_document_and_classification);
        Test.add_func ("/viewmodels/conflict_solver_vm",
            test_conflict_solver_vm);
        Test.add_func ("/viewmodels/rebase_plan_vm",
            test_rebase_plan_vm);
        Test.add_func ("/viewmodels/git_flow_cli_and_fake",
            test_git_flow_cli_and_fake);
        Test.add_func ("/viewmodels/conflict_marker_refusal_and_cherry_pick_commit_offer",
            test_conflict_marker_refusal_and_cherry_pick_commit_offer);
        Test.add_func ("/viewmodels/revert_many_newest_first_order",
            test_revert_many_newest_first_order);
        Test.add_func ("/viewmodels/rebase_plan_survives_refresh",
            test_rebase_plan_survives_refresh);
        Test.add_func ("/viewmodels/git_flow_aborted_resume_and_published_finish",
            test_git_flow_aborted_resume_and_published_finish);
        Test.add_func ("/viewmodels/conflict_solver_binary_deleted_and_titles",
            test_conflict_solver_binary_deleted_and_titles);
        Test.add_func ("/viewmodels/autostash_orphan_banner_and_restart_resume",
            test_autostash_orphan_banner_and_restart_resume);
        Test.add_func ("/viewmodels/investigate_vm_and_perf",
            test_investigate_vm_and_perf);
        Test.add_func ("/viewmodels/reflog_and_recyclable_tips_5k",
            test_reflog_and_recyclable_tips_vm_and_5k_perf);
        Test.add_func ("/viewmodels/agent_vm_and_prompt_presets",
            test_agent_vm_and_prompt_presets);
        Test.add_func ("/viewmodels/prefs_welcome_and_tag_grouping",
            test_prefs_welcome_and_tag_grouping);
        Test.add_func ("/viewmodels/commit_store_and_graph_row_store",
            test_commit_store_and_graph_row_store);
        Test.add_func ("/viewmodels/graph_filter_and_goto_cancel",
            test_graph_filter_and_goto_cancel);
        Test.add_func ("/viewmodels/submodule_pointer_changes_and_card",
            test_submodule_pointer_changes_and_card);
        Test.add_func ("/viewmodels/submodule_commands_and_add_dialog_vm",
            test_submodule_commands_and_add_dialog_vm);
        Test.add_func ("/viewmodels/submodule_sync_banner_and_prefs",
            test_submodule_sync_banner_and_prefs);
        Test.add_func ("/viewmodels/submodule_conflict_solver_vm",
            test_submodule_conflict_solver_vm);
        return Test.run ();
    }
}
