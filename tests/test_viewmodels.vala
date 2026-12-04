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

    private static void test_commit_files_changes () {
        var services = demo_like_services ();
        var session = open_demo_session (services);
        var graph = new GraphPanelViewModel (session, services.settings);
        pump_until (() => !graph.loading && graph.row_count > 0);
        var head = graph.commit_at (0);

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
        files.filter_text = "";
        assert (files.selected != null && files.selected.path == first.path);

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

        // Scoped log: only commits touching the file, parents rewritten so the graph connects.
        var graph = new GraphPanelViewModel (session, services.settings, target.path);
        pump_until (() => !graph.loading && graph.row_count > 0);
        assert (graph.row_count == 6);
        var listed = new Gee.HashSet<string> ();
        for (int i = 0; i < graph.row_count; i++) {
            listed.add (graph.commit_at (i).oid.hex);
        }
        for (int i = 0; i < graph.row_count; i++) {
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

    private static RepositorySession open_fake_session (AppServices services, string path) {
        RepositorySession? session = null;
        services.open_repository.begin (File.new_for_path (path), null, (o, r) => {
            try { session = services.open_repository.end (r); } catch (GLib.Error e) { error (e.message); }
        });
        pump_until (() => session != null && session.status != null && !session.is_refreshing);
        return session;
    }

    private static WorkingFileRow? find_row (GLib.ListStore store, string path) {
        for (uint i = 0; i < store.get_n_items (); i++) {
            var r = (WorkingFileRow) store.get_item (i);
            if (r.path == path) {
                return r;
            }
        }
        return null;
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
        Test.add_func ("/viewmodels/repo_selection", test_repo_selection);
        Test.add_func ("/viewmodels/commit_dialog_local_mode_uses_index_status",
            test_commit_dialog_local_mode_uses_index_status);
        Test.add_func ("/viewmodels/status_vm_operation_feedback", test_status_vm_operation_feedback);
        Test.add_func ("/viewmodels/working_tree_stage_unstage_discard",
            test_working_tree_stage_unstage_discard_and_selection);
        Test.add_func ("/viewmodels/stage_dialog_vm", test_stage_dialog_view_model);
        Test.add_func ("/viewmodels/discard_trash_fallback_and_refusals", test_discard_trash_fallback_and_refusals);
        Test.add_func ("/viewmodels/changes_panel_hunk_and_row_patching", test_changes_panel_hunk_and_row_patching);
        Test.add_func ("/viewmodels/hunk_stage_reloads_diff_once", test_hunk_stage_reloads_diff_once);
        return Test.run ();
    }
}
